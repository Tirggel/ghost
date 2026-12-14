// Ghost — Agent RPC Router.

import 'dart:async';
import 'dart:io';
import 'package:logging/logging.dart';

import '../infra/errors.dart';
import '../gateway/server.dart';
import '../agent/active_run_tracker.dart';
import '../agent/agent.dart';
import '../agent/manager.dart';
import '../agent/multi_agent_orchestrator.dart';
import '../agent/slash_commands.dart';
import '../agent/ontology/ontology_dataset_exporter.dart';
import '../agent/ontology/ontology_store_service.dart';
import '../swarm/swarm_manager.dart';

import '../models/message.dart';
import '../sessions/manager.dart';
import '../sessions/session.dart';
import '../tasks/task.dart';
import '../tasks/task_orchestrator.dart';


final _log = Logger('Ghost.AgentRouter');

/// Routes RPC requests from the Gateway to the Agent runtime.
class AgentRouter {
  AgentRouter({
    required this.agentManager,
    required this.gateway,
    required this.sessionManager,
    this.orchestrator,
    this.swarmManager,
  });

  final AgentManager agentManager;
  final GatewayServer gateway;
  final SessionManager sessionManager;
  final TaskOrchestrator? orchestrator;
  final SwarmManager? swarmManager;
  StreamSubscription<void>? _runsSubscription;
  StreamSubscription<String>? _approvalsSubscription;

  /// Register all agent-related RPC methods to the gateway's registry.
  void register() {
    // 1. Send a message to the agent
      gateway.rpcRegistry.register('agent.chat', (params, context) async {
        final content = params?['content'] as String?;
        if (content == null) {
          throw ProtocolError('Missing required parameter: content');
        }
        final rawAttachments = params?['attachments'] as List<dynamic>?;
        final attachments = rawAttachments
                ?.map((a) =>
                    MessageAttachment.fromJson(a as Map<String, dynamic>))
                .toList() ??
            [];

        final channelType = params?['channelType'] as String? ?? 'gateway';
        final String peerId =
            (params?['peerId'] as String?) ?? (context.clientId ?? 'unknown');
        final groupId = params?['groupId'] as String?;
        final rawModel = params?['model'] as String?;
        final rawProvider = params?['provider'] as String?;
        // "auto"/empty means: let Ghost decide (Auto (Ontology) / default).
        final model = (rawModel == null ||
                rawModel.trim().isEmpty ||
                rawModel.trim().toLowerCase() == 'auto')
            ? null
            : rawModel;
        final provider = (rawProvider == null || rawProvider.trim().isEmpty)
            ? null
            : rawProvider;
        // Provider/model echoed by the UI are NOT an explicit override; only an
        // explicit flag (or `agent.setSessionModel`) pins the model and thus
        // disables `Auto (Ontology)` coding routing for this session.
        final overrideModel = params?['overrideModel'] as bool? ?? false;
        final targetAgentId = params?['agentId'] as String?;
        final workspaceId = params?['workspaceId'] as String?;
        final workspaceDir = params?['workspaceDir'] as String?;
        final hitlConfirmed = params?['hitlConfirmed'] as bool? ?? false;

        // Resolve session
        final reqSessionId = params?['sessionId'] as String?;
        late Session session;

        if (reqSessionId != null) {
          session = sessionManager.getSession(reqSessionId) ??
              sessionManager.createSession(
                id: reqSessionId,
                channelType: channelType,
                peerId: peerId,
                groupId: groupId,
              );
        } else {
          session = await sessionManager.resolveSession(
            channelType: channelType,
            peerId: peerId,
            groupId: groupId,
          );
        }

        // Update session agentId if a specific agent was targeted
        if (targetAgentId != null) {
          session.agentId = targetAgentId;
        }
        // Only an explicit override pins the session. The UI also echoes the
        // currently effective values on every message; persisting those would
        // freeze the agent default (e.g. Ollama) into the session and make
        // later agent/provider changes ineffective.
        if (overrideModel) {
          if (model != null) {
            session.model = model;
          }
          if (provider != null) {
            session.provider = provider;
          }
          session.modelExplicit = true;
        }
        final resolvedWsMeta = _resolveWorkspaceMetadata(workspaceId);
        if (resolvedWsMeta != null) {
          session.workspaceId = resolvedWsMeta.id;
          session.workspaceName = resolvedWsMeta.name;
        }

        // Add user message to history (skip internal HITL decline sentinel — agent handles it)
        if (content.trim() == '__HITL_DECLINED__') {
          agentManager.securityBridge
              ?.markResolvedExternally(session.id, approved: false);
          // Persist the decline sentinel synchronously before returning so a
          // rapid chat switch or follow-up message can never race ahead of it.
          await _processInAgent(
            session.id,
            content,
            targetAgentId,
            attachments: attachments,
            workspaceId: workspaceId,
            workspaceDir: workspaceDir,
          );
          return {
            'sessionId': session.id,
            'status': 'declined',
          };
        } else {
          if (hitlConfirmed) {
            agentManager.securityBridge
                ?.markResolvedExternally(session.id, approved: true);
          }
          await sessionManager.addMessage(
            sessionId: session.id,
            role: 'user',
            content: content,
            attachments: attachments,
            metadata: {
              'channelType': channelType,
              'senderId': peerId,
              'groupId': ?groupId,
              'model': ?model,
              'provider': ?provider,
              'agentId': ?targetAgentId,
              if (hitlConfirmed) 'hitl_confirmed': true,
              if (session.workspaceId != null)
                'workspaceId': session.workspaceId,
              if (session.workspaceName != null)
                'workspaceName': session.workspaceName,
            },
          );
          gateway.broadcast('agent.session_updated', {
            'sessionId': session.id,
            if (session.title != null) 'title': session.title,
            if (session.isTitleManual) 'isTitleManual': true,
            if (session.workspaceId != null) 'workspaceId': session.workspaceId,
            if (session.workspaceName != null)
              'workspaceName': session.workspaceName,
          });
        }


        // Trigger agent processing in the background
        unawaited(_processInAgent(
          session.id,
          content,
          targetAgentId,
          attachments: attachments,
          workspaceId: workspaceId,
          workspaceDir: workspaceDir,
        ));

        return {
          'sessionId': session.id,
          'status': 'processing',
        };
      });

    // 1b. Edit a previous user message, truncate subsequent history, and re-run
    gateway.rpcRegistry.register('agent.editMessage', (params, context) async {
      final sessionId = params?['sessionId'] as String?;
      final content = params?['content'] as String?;
      if (sessionId == null || content == null) {
        throw ProtocolError('Missing required parameter: sessionId or content');
      }

      final userMessageIndex = (params?['userMessageIndex'] as num?)?.toInt() ?? -1;
      final rawAttachments = params?['attachments'] as List<dynamic>?;
      final attachments = rawAttachments
              ?.map((a) => MessageAttachment.fromJson(a as Map<String, dynamic>))
              .toList() ??
          [];

      final channelType = params?['channelType'] as String? ?? 'gateway';
      final String peerId =
          (params?['peerId'] as String?) ?? (context.clientId ?? 'unknown');
      final groupId = params?['groupId'] as String?;
      final model = params?['model'] as String?;
      final provider = params?['provider'] as String?;
      final targetAgentId = params?['agentId'] as String?;
      final workspaceId = params?['workspaceId'] as String?;
      final workspaceDir = params?['workspaceDir'] as String?;

      // Stop any active generation for this session before truncating
      agentManager.stop(sessionId);

      final session = sessionManager.getSession(sessionId) ??
          sessionManager.createSession(
            id: sessionId,
            channelType: channelType,
            peerId: peerId,
            groupId: groupId,
          );

      if (targetAgentId != null) {
        session.agentId = targetAgentId;
      }
      if (model != null) {
        session.model = model;
      }
      if (provider != null) {
        session.provider = provider;
      }
      final resolvedWsMeta = _resolveWorkspaceMetadata(workspaceId);
      if (resolvedWsMeta != null) {
        session.workspaceId = resolvedWsMeta.id;
        session.workspaceName = resolvedWsMeta.name;
      }

      // Truncate history from the edited user message onwards
      await sessionManager.truncateFromUserMessage(session.id, userMessageIndex);

      // Add the edited user message (preserve session metadata in case index 0 was replaced)
      await sessionManager.addMessage(
        sessionId: session.id,
        role: 'user',
        content: content,
        attachments: attachments,
        metadata: {
          'channelType': session.channelType,
          'senderId': session.peerId,
          'groupId': ?session.groupId,
          'model': ?session.model,
          'provider': ?session.provider,
          'agentId': session.agentId,
          if (session.workspaceId != null) 'workspaceId': session.workspaceId,
          if (session.workspaceName != null)
            'workspaceName': session.workspaceName,
          'title': ?session.title,
          if (session.isTitleManual) 'manual': true,
          'edited': true,
        },
      );

      // Notify connected clients that session history was updated
      gateway.broadcast('agent.session_updated', {
        'sessionId': session.id,
        if (session.title != null) 'title': session.title,
        if (session.isTitleManual) 'isTitleManual': true,
        if (session.workspaceId != null) 'workspaceId': session.workspaceId,
        if (session.workspaceName != null)
          'workspaceName': session.workspaceName,
        'approvedHitlSkills': session.approvedHitlSkills.values
            .map((a) => a.toUiSummaryJson())
            .toList(),
        'edited': true,
      });

      // Trigger agent processing in the background
      unawaited(_processInAgent(
        session.id,
        content,
        targetAgentId,
        attachments: attachments,
        workspaceId: workspaceId,
        workspaceDir: workspaceDir,
      ));

      return {
        'sessionId': session.id,
        'status': 'processing',
      };
    });

    // 2. Query session history
    gateway.rpcRegistry.register('agent.history', (params, context) async {
      final sessionId = params?['sessionId'] as String?;
      if (sessionId == null) {
        throw ProtocolError('Missing required parameter: sessionId');
      }
      final maxMessages = params?['maxMessages'] as int? ?? 50;

      final history =
          await sessionManager.getHistory(sessionId, maxMessages: maxMessages);
      return {
        'sessionId': sessionId,
        'messages': history.map((m) => m.toJson()).toList(),
      };
    });

    // 3. List active sessions
    gateway.rpcRegistry.register('agent.sessions', (params, context) async {
      return {'sessions': sessionManager.listSessions()};
    });

    // 3b. Full-text search across session titles and message transcripts
    gateway.rpcRegistry.register('agent.searchSessions',
        (params, context) async {
      final query = (params?['query'] as String? ?? '').trim();
      final limit = (params?['limit'] as num?)?.toInt() ?? 100;
      if (query.isEmpty) {
        return {'sessionIds': <String>[]};
      }
      final ids = await sessionManager.searchSessions(query, limit: limit);
      return {'sessionIds': ids};
    });

    // 4. Delete a session (single, batch, or all)
    gateway.rpcRegistry.register('agent.deleteSession',
        (params, context) async {
      final all = params?['all'] as bool? ?? false;
      final sessionId = params?['sessionId'] as String?;
      final sessionIds = (params?['sessionIds'] as List<dynamic>?)
          ?.map((e) => e.toString())
          .toList();

      if (all) {
        for (final s in sessionManager.listSessions()) {
          final id = s['id'] as String?;
          if (id != null) agentManager.stop(id);
        }
        await sessionManager.deleteAllSessions();
        gateway.broadcast('agent.sessions_cleared', {});
        return {'status': 'ok', 'all': true};
      } else if (sessionIds != null && sessionIds.isNotEmpty) {
        for (final id in sessionIds) {
          agentManager.stop(id);
        }
        await sessionManager.deleteSessions(sessionIds);
        for (final id in sessionIds) {
          gateway.broadcast('agent.session_deleted', {'sessionId': id});
        }
        return {'status': 'ok', 'count': sessionIds.length};
      } else if (sessionId != null) {
        agentManager.stop(sessionId);
        await sessionManager.deleteSession(sessionId);
        gateway.broadcast('agent.session_deleted', {'sessionId': sessionId});
        return {'status': 'ok', 'sessionId': sessionId};
      } else {
        throw ProtocolError(
            'Missing required parameter: sessionId, sessionIds, or all: true');
      }
    });

    gateway.rpcRegistry.register('agent.deleteAllSessions',
        (params, context) async {
      await sessionManager.deleteAllSessions();
      gateway.broadcast('agent.sessions_cleared', {});
      return {'status': 'ok', 'all': true};
    });

    // 5. Set model for a specific session
    gateway.rpcRegistry.register('agent.setSessionModel',
        (params, context) async {
      final sessionId = params?['sessionId'] as String?;
      final model = params?['model'] as String?;
      final provider = params?['provider'] as String?;
      final rawEffort = params?['thinkingEffort'] as String?;
      if (sessionId == null || model == null) {
        throw ProtocolError('Missing required parameter: sessionId or model');
      }
      // A brand-new chat pins its model before the first message exists, so
      // the session is created here instead of silently dropping the pin.
      final session = sessionManager.getSession(sessionId) ??
          sessionManager.createSession(
            id: sessionId,
            channelType: 'gateway',
            peerId: context.clientId ?? 'ui',
          );
      final clearing = model.trim().isEmpty || model.trim() == 'auto';
      final normalizedEffort = (clearing ||
              rawEffort == null ||
              rawEffort.trim().isEmpty ||
              rawEffort.trim() == 'auto')
          ? null
          : rawEffort.trim();
      session.model = clearing ? null : model;
      session.provider = clearing ? null : provider;
      session.thinkingEffort = normalizedEffort;
      // A user choice pins the model; clearing restores Auto (Ontology).
      session.modelExplicit = !clearing;
      await sessionManager.addMessage(
        sessionId: sessionId,
        role: 'system',
        content: 'session_config_update',
        metadata: {
          'model': model,
          'provider': ?provider,
          if (normalizedEffort != null) 'thinkingEffort': normalizedEffort,
          // Restored on the next app start by the session hydration, so a
          // pinned model keeps `Auto (Ontology)` routing disabled.
          'modelExplicit': session.modelExplicit,
        },
      );
      return {
        'status': 'ok',
        'sessionId': sessionId,
        'model': model,
        if (normalizedEffort != null) 'thinkingEffort': normalizedEffort,
      };
    });

    // 5b. Set title for a specific session (manual user rename)
    gateway.rpcRegistry.register('agent.setSessionTitle',
        (params, context) async {
      final sessionId = params?['sessionId'] as String?;
      final title = params?['title'] as String?;
      if (sessionId == null || title == null) {
        throw ProtocolError('Missing required parameter: sessionId or title');
      }
      final trimmedTitle = title.trim();
      if (trimmedTitle.isEmpty) {
        throw ProtocolError('Title must not be empty');
      }
      final session = sessionManager.getSession(sessionId) ??
          sessionManager.createSession(
            id: sessionId,
            channelType: 'gateway',
            peerId: context.clientId ?? 'ui',
          );
      session.title = trimmedTitle;
      session.isTitleManual = true;
      await sessionManager.addMessage(
        sessionId: sessionId,
        role: 'system',
        content: 'session_rename',
        metadata: {
          'title': trimmedTitle,
          'manual': true,
        },
      );
      // Broadcast update
      gateway.broadcast('agent.session_updated', {
        'sessionId': sessionId,
        'title': trimmedTitle,
        'isTitleManual': true,
      });
      return {
        'status': 'ok',
        'sessionId': sessionId,
        'title': trimmedTitle,
        'isTitleManual': true,
      };
    });

    // 5c. Listen for renames in the manager and broadcast
    agentManager.onSessionRenamed = (sessionId, title) {
      final session = sessionManager.getSession(sessionId);
      gateway.broadcast('agent.session_updated', {
        'sessionId': sessionId,
        'title': title,
        if (session != null && session.agentId.isNotEmpty)
          'agentId': session.agentId,
        if (session?.agentName != null) 'agentName': session!.agentName,
        if (session?.isTitleManual == true) 'isTitleManual': true,
      });
    };

    // 6. Stop/Interrupt processing for a session
    gateway.rpcRegistry.register('agent.stop', (params, context) async {
      final sessionId = params?['sessionId'] as String?;
      if (sessionId == null) {
        throw ProtocolError('Missing required parameter: sessionId');
      }
      agentManager.stopSessionRun(sessionId);
      return {'status': 'ok', 'sessionId': sessionId};
    });

    // 6b. Active agent & subagent runs (used by /agents manager)
    _runsSubscription?.cancel();
    _runsSubscription = agentManager.activeRunTracker.onChanged.listen((_) {
      gateway.broadcast('agent.runs_changed', {
        'activeCount': agentManager.activeRunTracker.activeRuns.length,
      });
    });

    // 6c. Session-scoped HITL skill approvals (Option A)
    _approvalsSubscription?.cancel();
    _approvalsSubscription =
        sessionManager.onSessionApprovalsChanged.listen((sessionId) {
      final session = sessionManager.getSession(sessionId);
      if (session == null) return;
      gateway.broadcast('agent.session_updated', {
        'sessionId': sessionId,
        'approvedHitlSkills': session.approvedHitlSkills.values
            .map((a) => a.toUiSummaryJson())
            .toList(),
      });
    });

    gateway.rpcRegistry.register('agent.revokeSessionSkillApproval',
        (params, context) async {
      final sessionId = params?['sessionId'] as String?;
      final skillSlug = params?['skillSlug'] as String?;
      if (sessionId == null ||
          sessionId.isEmpty ||
          skillSlug == null ||
          skillSlug.isEmpty) {
        throw ProtocolError(
            'Missing required parameter: sessionId or skillSlug');
      }
      final revoked =
          await sessionManager.revokeSessionSkill(sessionId, skillSlug);
      final current = await sessionManager.getApprovedHitlSkills(sessionId);
      return {
        'status': 'ok',
        'sessionId': sessionId,
        'skillSlug': skillSlug,
        'revoked': revoked,
        'approvedHitlSkills':
            current.values.map((a) => a.toUiSummaryJson()).toList(),
      };
    });

    gateway.rpcRegistry.register('agent.activeRuns', (params, context) async {
      final runs = agentManager.activeRunTracker.allRuns
          .map((r) => r.toJson())
          .toList();
      return {
        'status': 'ok',
        'runs': runs,
        'activeCount': agentManager.activeRunTracker.activeRuns.length,
      };
    });

    gateway.rpcRegistry.register('agent.stopRun', (params, context) async {
      final sessionId = params?['sessionId'] as String?;
      if (sessionId == null || sessionId.isEmpty) {
        throw ProtocolError('Missing required parameter: sessionId');
      }
      agentManager.stopSessionRun(sessionId);
      return {'status': 'ok', 'sessionId': sessionId, 'stopped': true};
    });

    // 7. Memory backup and restore
    gateway.rpcRegistry.register('memory.backup', (params, context) async {
      return {'status': 'ok', 'data': await agentManager.memoryEngine.backup()};
    });

    gateway.rpcRegistry.register('memory.restore', (params, context) async {
      final data = params?['data'] as String?;
      if (data == null) throw ProtocolError('Missing required parameter: data');
      await agentManager.memoryEngine.restore(data);
      return {'status': 'ok'};
    });

    gateway.rpcRegistry.register('memory.rag.backup', (params, context) async {
      return {'status': 'ok', 'data': await agentManager.ragMemoryEngine.backup()};
    });

    gateway.rpcRegistry.register('memory.rag.restore', (params, context) async {
      final data = params?['data'] as String?;
      if (data == null) throw ProtocolError('Missing required parameter: data');
      await agentManager.ragMemoryEngine.restore(data);
      return {'status': 'ok'};
    });

    gateway.rpcRegistry.register('memory.ontology.backup', (params, context) async {
      return {
        'status': 'ok',
        'data': await agentManager.ontologyStoreService.exportJson(),
      };
    });

    gateway.rpcRegistry.register('memory.ontology.restore', (params, context) async {
      final data = params?['data'] as String?;
      if (data == null) throw ProtocolError('Missing required parameter: data');
      await agentManager.ontologyStoreService.importJson(data);
      gateway.broadcast('ontology.changed', {});
      return {'status': 'ok'};
    });

    gateway.rpcRegistry.register('memory.ontology.stats', (params, context) async {
      return {
        'status': 'ok',
        'stats': agentManager.ontologyStoreService.getStats().toJson(),
      };
    });

    gateway.rpcRegistry.register('memory.ontology.list', (params, context) async {
      final category = (params?['category'] as String?)?.trim().toLowerCase() ?? 'all';
      final query = (params?['query'] as String?)?.trim() ?? '';
      final limit = (params?['limit'] as num?)?.toInt() ?? 200;
      final offset = (params?['offset'] as num?)?.toInt() ?? 0;

      final ontology = agentManager.ontologyStoreService;
      final factCategory = category == 'rules' ? 'all' : category;
      final factsRes = ontology.listFacts(
        category: factCategory,
        query: query,
        limit: limit,
        offset: offset,
      );
      final nodes = ontology.listNodes(
        category: factCategory,
        query: query,
      );

      final queryLower = query.toLowerCase();
      final allRelations = ontology.getAllRelationDefs();
      final relations = queryLower.isEmpty
          ? allRelations
          : allRelations
              .where(
                (r) =>
                    r.predicate.toLowerCase().contains(queryLower) ||
                    r.domainType.toLowerCase().contains(queryLower) ||
                    r.rangeType.toLowerCase().contains(queryLower),
              )
              .toList();

      return {
        'status': 'ok',
        'stats': ontology.getStats().toJson(),
        'facts': factsRes.facts.map((f) => f.toJson()).toList(),
        'totalFacts': factsRes.totalCount,
        'nodes': nodes.map((n) => n.toJson()).toList(),
        'relations': relations.map((r) => r.toJson()).toList(),
      };
    });

    gateway.rpcRegistry.register('memory.ontology.assert', (params, context) async {
      final subject = (params?['subject'] as String?)?.trim() ?? '';
      final predicate = (params?['predicate'] as String?)?.trim() ?? '';
      final object = (params?['object'] as String?)?.trim() ?? '';
      if (subject.isEmpty || predicate.isEmpty || object.isEmpty) {
        throw ProtocolError(
          'Missing required parameters: subject, predicate, and object must be non-empty',
        );
      }

      final subjectType = (params?['subjectType'] as String?)?.trim() ?? 'Entity';
      final objectType = (params?['objectType'] as String?)?.trim() ?? 'Entity';
      final explicitSubjectKey = (params?['subjectKey'] as String?)?.trim();
      final confidence = (params?['confidence'] as num?)?.toDouble() ?? 1.0;

      final lowerSubj = subject.toLowerCase();
      final isPrimaryUser = explicitSubjectKey == OntologyStoreService.primaryUserKey ||
          lowerSubj == 'user:primary' ||
          lowerSubj == 'user' ||
          lowerSubj == 'ich' ||
          lowerSubj == 'me';
      final configuredUserName = agentManager.config.user.name.trim();
      final effectiveSubjectLabel = isPrimaryUser
          ? (configuredUserName.isNotEmpty ? configuredUserName : 'User')
          : subject;

      final ontology = agentManager.ontologyStoreService;
      final result = await ontology.assertFact(
        subjectLabel: effectiveSubjectLabel,
        subjectType: isPrimaryUser ? 'Person' : subjectType,
        subjectKey: isPrimaryUser ? OntologyStoreService.primaryUserKey : explicitSubjectKey,
        predicate: predicate,
        objectLabel: object,
        objectType: objectType,
        confidence: confidence,
      );

      gateway.broadcast('ontology.changed', {});
      return {
        'status': 'ok',
        'result': result.toJson(),
        'stats': ontology.getStats().toJson(),
      };
    });

    gateway.rpcRegistry.register('memory.ontology.deleteEdge', (params, context) async {
      final edgeId = (params?['edgeId'] as num?)?.toInt();
      if (edgeId == null || edgeId <= 0) {
        throw ProtocolError('Missing or invalid required parameter: edgeId');
      }
      final ontology = agentManager.ontologyStoreService;
      final deleted = await ontology.deleteEdge(edgeId);
      if (deleted) {
        gateway.broadcast('ontology.changed', {});
      }
      return {
        'status': 'ok',
        'deleted': deleted,
        'stats': ontology.getStats().toJson(),
      };
    });

    gateway.rpcRegistry.register('memory.ontology.deleteNode', (params, context) async {
      final canonicalKey = (params?['canonicalKey'] as String?)?.trim() ?? '';
      if (canonicalKey.isEmpty) {
        throw ProtocolError('Missing required parameter: canonicalKey');
      }
      final ontology = agentManager.ontologyStoreService;
      final deleted = await ontology.deleteNode(canonicalKey);
      if (deleted) {
        gateway.broadcast('ontology.changed', {});
      }
      return {
        'status': 'ok',
        'deleted': deleted,
        'stats': ontology.getStats().toJson(),
      };
    });

    gateway.rpcRegistry.register('memory.ontology.query', (params, context) async {
      final entity = (params?['entity'] as String?)?.trim() ?? '';
      if (entity.isEmpty) {
        throw ProtocolError('Missing required parameter: entity');
      }
      final maxDepth = (params?['maxDepth'] as num?)?.toInt() ?? 2;
      final maxResults = (params?['maxResults'] as num?)?.toInt() ?? 30;
      final includeIncoming = params?['includeIncoming'] as bool? ?? true;

      final result = await agentManager.ontologyStoreService.queryFactsForEntity(
        entity,
        maxDepth: maxDepth,
        maxResults: maxResults,
        includeIncoming: includeIncoming,
      );

      return {
        'status': 'ok',
        'result': result.toJson(),
        'promptPreview': result.toCompactPromptString(),
      };
    });

    gateway.rpcRegistry.register('memory.ontology.exportDataset', (params, context) async {
      final rawOptions = params?['options'] is Map
          ? Map<String, dynamic>.from(params!['options'] as Map)
          : (params ?? const <String, dynamic>{});
      final options = OntologyDatasetExportOptions.fromJson(rawOptions);
      final exporter = OntologyDatasetExporter(agentManager.ontologyStoreService);
      final exportResult = exporter.exportDataset(options: options);
      return {
        'status': 'ok',
        ...exportResult.toJson(),
      };
    });

    gateway.rpcRegistry.register('memory.ontology.importDataset', (params, context) async {
      final jsonl = params?['jsonl'];
      if (jsonl is! String || jsonl.trim().isEmpty) {
        throw ProtocolError('Missing required parameter: jsonl');
      }
      final exporter = OntologyDatasetExporter(agentManager.ontologyStoreService);
      try {
        final importResult = await exporter.importDatasetFromJsonl(jsonl);
        if (importResult.importedFacts > 0 || importResult.replacedFacts > 0) {
          gateway.broadcast('ontology.changed', {});
        }
        return {
          'status': 'ok',
          'result': importResult.toJson(),
          'stats': agentManager.ontologyStoreService.getStats().toJson(),
        };
      } on FormatException catch (e) {
        throw ProtocolError(e.message);
      }
    });
  }

  Future<void> _processInAgent(
      String sessionId, String content, String? agentId,
      {List<MessageAttachment> attachments = const [],
      String? workspaceId,
      String? workspaceDir}) async {
    // --- Slash-command Kanban tracking + ontology routing ---
    final trimmed = content.trim();
    final parsedCommand = SlashCommandParser.parse(trimmed);
    final commandType = parsedCommand?.type;
    final taskManager = agentManager.taskManager;
    KanbanTask? kanbanTask;
    AgentRoutingDecision? routingDecision;

    final session = sessionManager.getSession(sessionId);
    final explicitAgentId = (agentId != null && agentId.isNotEmpty && agentId != KanbanTask.autoAgentId)
        ? agentId
        : (session != null &&
                session.agentId.isNotEmpty &&
                session.agentId != 'default' &&
                session.agentId != 'default-agent' &&
                session.agentId != KanbanTask.autoAgentId
            ? session.agentId
            : null);

    String effectiveAgentId = explicitAgentId ?? 'default-agent';
    String resolveDisplayName(String id) {
      if (id == 'default-agent') {
        final name = agentManager.config.identity.name.trim();
        return name.isNotEmpty ? name : 'Ghost';
      }
      return agentManager.config.customAgents
              .where((a) => a.id == id)
              .firstOrNull
              ?.name ??
          id;
    }

    if (parsedCommand != null && parsedCommand.createsKanbanTask && taskManager != null) {
      final rawCommandText = parsedCommand.argument.isNotEmpty
          ? parsedCommand.argument
          : parsedCommand.defaultTitle;
      final prefix = parsedCommand.kanbanPrefix;
      final shortTitle = rawCommandText.length > 60
          ? '$prefix ${rawCommandText.substring(0, 60)}...'
          : '$prefix $rawCommandText';

      final initialAgentId =
          explicitAgentId ?? (orchestrator != null ? KanbanTask.autoAgentId : 'default-agent');
      final initialAgentName = explicitAgentId != null
          ? resolveDisplayName(explicitAgentId)
          : (orchestrator != null ? 'Auto (Ontologie)' : resolveDisplayName('default-agent'));

      kanbanTask = await taskManager.createTask(
        title: shortTitle,
        description: trimmed,
        status: TaskStatus.inProgress,
        labels: parsedCommand.routingDomainLabels,
        assignedAgentId: initialAgentId,
        assignedAgentName: initialAgentName,
        sessionId: sessionId,
      );

      if (explicitAgentId == null && orchestrator != null) {
        routingDecision = await orchestrator!.routeTask(kanbanTask.id, force: true);
        kanbanTask = taskManager.getTask(kanbanTask.id) ?? kanbanTask;
        if (routingDecision != null) {
          effectiveAgentId = routingDecision.selectedAgentId;
        }
      }

      gateway.broadcast('kanban.changed');
      _log.info('${parsedCommand.command} task created: ${kanbanTask.id} -> $effectiveAgentId');
    } else if (parsedCommand != null && explicitAgentId == null && orchestrator != null) {
      final routingTitle = parsedCommand.argument.isNotEmpty
          ? parsedCommand.argument
          : parsedCommand.defaultTitle;
      routingDecision = await orchestrator!.evaluateRoutingForRequest(
        title: routingTitle,
        description: trimmed,
        labels: parsedCommand.routingDomainLabels,
      );
      effectiveAgentId = routingDecision.selectedAgentId;
    }

    try {
      final agent = agentManager.getAgent(effectiveAgentId);
      final effectiveAgentName = agent.id == 'default-agent'
          ? resolveDisplayName('default-agent')
          : '${resolveDisplayName(agent.id)} Agent';

      if (session != null) {
        session.agentId = agent.id;
        session.agentName = effectiveAgentName;
      }

      if (routingDecision != null && parsedCommand != null) {
        await sessionManager.addMessage(
          sessionId: sessionId,
          role: 'system',
          content: 'session_agent_routed',
          metadata: {
            'agentId': agent.id,
            'agentName': effectiveAgentName,
            'routingReason': routingDecision.reason,
          },
        );
        gateway.broadcast('agent.session_updated', {
          'sessionId': sessionId,
          'agentId': agent.id,
          'agentName': effectiveAgentName,
          'routingReason': routingDecision.reason,
          if (session?.title != null) 'title': session!.title,
        });
      }

      final turnWorkspaceDir = _resolveTurnWorkspaceDir(
        workspaceId: workspaceId ?? session?.workspaceId,
        workspaceDir: workspaceDir,
      );

      Future<void> postAndBroadcastAssistant(
        String text, {
        Map<String, dynamic> extraMetadata = const {},
      }) async {
        final meta = {'agentId': agent.id, ...extraMetadata};
        await sessionManager.addMessage(
          sessionId: sessionId,
          role: 'assistant',
          content: text,
          metadata: meta,
        );
        final saved = (session != null && session.history.isNotEmpty)
            ? session.history.last
            : Message(
                role: 'assistant',
                content: text,
                timestamp: DateTime.now(),
                metadata: meta,
              );
        gateway.broadcast('agent.response', {
          'sessionId': sessionId,
          'message': saved.toJson(),
        });
        _scheduleAutoTitle(session, agent);
      }

      // --- UI-only commands fallback (if sent via RPC instead of Flutter UI) ---
      if (commandType == SlashCommandType.agents ||
          commandType == SlashCommandType.swarmBoard) {
        final hint = commandType == SlashCommandType.agents
            ? 'Öffne den Agent Manager über Einstellungen → Agenten & Profile (oder direkt über `/agents` im Chat).'
            : 'Öffne das Swarm Board über die Seitenleiste oder per Tastenkombination `Alt + S`.';
        await postAndBroadcastAssistant(hint);
        return;
      }

      // --- /swarm <task> (Shared Swarm Board + Parallel Workers + Verifier) ---
      if (commandType == SlashCommandType.swarm && swarmManager != null) {
        final swarmRun = await swarmManager!.startSwarm(
          goal: parsedCommand!.argument.isNotEmpty
              ? parsedCommand.argument
              : parsedCommand.defaultTitle,
          coordinatorSessionId: sessionId,
          model: session?.model,
          providerHint: session?.provider,
          onActivityUpdate: (activity) {
            gateway.broadcast('agent.activity', {
              'sessionId': sessionId,
              'activity': activity,
            });
          },
        );
        gateway.broadcast('agent.activity', {
          'sessionId': sessionId,
          'activity': '',
        });
        await postAndBroadcastAssistant(
          swarmRun.finalSummary.isNotEmpty
              ? swarmRun.finalSummary
              : 'Swarm `${swarmRun.id}` finished (${swarmRun.status.name}).',
          extraMetadata: {'swarmId': swarmRun.id},
        );
        return;
      }

      // --- /teamwork <task> (Collaborative Multi-Agent Kanban Pipeline) ---
      if (commandType == SlashCommandType.teamwork && taskManager != null) {
        final multiOrch = MultiAgentOrchestrator(
          agentManager: agentManager,
          orchestrator: orchestrator,
        );
        final result = await multiOrch.launchTeamworkPipeline(
          goal: parsedCommand!.argument.isNotEmpty
              ? parsedCommand.argument
              : parsedCommand.defaultTitle,
          sessionId: sessionId,
          explicitAgentId: explicitAgentId,
        );
        if (kanbanTask != null) {
          await taskManager.moveTask(kanbanTask.id, TaskStatus.done);
          await taskManager.addComment(
            kanbanTask.id,
            authorId: agent.id,
            authorName: resolveDisplayName(agent.id),
            content: 'Teamwork-Pipeline gestartet 🤝 (${result.tasks.length} Phasen)',
          );
        }
        gateway.broadcast('kanban.changed');
        await postAndBroadcastAssistant(result.summary);
        return;
      }

      // --- /browser <task> (Isolated Browser Subagent Delegation) ---
      if (commandType == SlashCommandType.browser) {
        final subSessionId = 'browser_${DateTime.now().millisecondsSinceEpoch}';
        final runId = subSessionId;
        agentManager.activeRunTracker.startRun(
          runId: runId,
          sessionId: subSessionId,
          agentId: agent.id,
          agentName: effectiveAgentName,
          kind: ActiveRunKind.browser,
          label: 'Browser: ${parsedCommand!.argument}',
          parentSessionId: sessionId,
        );
        try {
          if (sessionManager.getSession(subSessionId) == null) {
            sessionManager.createSession(
              id: subSessionId,
              channelType: 'browser',
              peerId: 'subagent',
            );
          }
          await sessionManager.addMessage(
            sessionId: subSessionId,
            role: 'user',
            content: content,
          );
          await agent.processMessage(
            sessionId: subSessionId,
            content: content,
            attachments: attachments,
            model: session?.model,
            providerHint: session?.provider,
            allowCodingRoute: false,
            workspaceDirOverride: turnWorkspaceDir,
            onPartialResponse: (chunk) {
              gateway.broadcast('agent.stream', {
                'sessionId': sessionId,
                'chunk': chunk,
              });
            },
            onActivityUpdate: (activity) {
              agentManager.activeRunTracker.updateActivity(runId, activity);
              gateway.broadcast('agent.activity', {
                'sessionId': sessionId,
                'activity': activity,
              });
            },
          );
          final subSession = sessionManager.getSession(subSessionId);
          final report = (subSession != null && subSession.history.isNotEmpty)
              ? subSession.history.last.content
              : 'Browser-Subagent hat keine Ausgabe erzeugt.';
          agentManager.activeRunTracker.finishRun(runId);

          await postAndBroadcastAssistant(
            report,
            extraMetadata: {'subagentSessionId': subSessionId},
          );
        } catch (e) {
          agentManager.activeRunTracker.finishRun(
            runId,
            status: ActiveRunStatus.failed,
            activity: '$e',
          );
          rethrow;
        }
        return;
      }

      // --- /boost <task> (Parallel Multi-Perspective Reasoning + Synthesis) ---
      Map<String, dynamic> extraMetadata = const {};
      if (commandType == SlashCommandType.boost) {
        final multiOrch = MultiAgentOrchestrator(
          agentManager: agentManager,
          orchestrator: orchestrator,
        );
        final perspectives = await multiOrch.runBoostPerspectives(
          topic: parsedCommand!.argument.isNotEmpty
              ? parsedCommand.argument
              : parsedCommand.defaultTitle,
          parentSessionId: sessionId,
          model: session?.model,
          providerHint: session?.provider,
          onActivityUpdate: (activity) {
            gateway.broadcast('agent.activity', {
              'sessionId': sessionId,
              'activity': activity,
            });
          },
        );
        extraMetadata = {'boost_perspectives': perspectives};
      }

      final expectedRunId = agent.currentRunId(sessionId) + 1;
      await agent.processMessage(
        sessionId: sessionId,
        content: content,
        attachments: attachments,
        model: session?.model,
        providerHint: session?.provider,
        thinkingEffortOverride: session?.thinkingEffort,
        allowCodingRoute: !(session?.modelExplicit ?? false),
        workspaceDirOverride: turnWorkspaceDir,
        metadata: extraMetadata,
        onPartialResponse: (chunk) {
          // Stream partial response to all authenticated gateway clients
          gateway.broadcast('agent.stream', {
            'sessionId': sessionId,
            'chunk': chunk,
          });
        },
        onActivityUpdate: (activity) {
          gateway.broadcast('agent.activity', {
            'sessionId': sessionId,
            'activity': activity,
          });
        },
      );

      // If this turn was stopped or superseded (e.g. by editMessage or deleteSession), do not broadcast completion
      if (agent.currentRunId(sessionId) != expectedRunId) {
        return;
      }

      // Notify completion
      if (session != null && session.history.isNotEmpty) {
        final lastMsg = session.history.last;
        // Don't broadcast sentinel messages or non-assistant messages
        if (lastMsg.content.trim() == '__HITL_DECLINED__' ||
            lastMsg.role != 'assistant') {
          return;
        }
        gateway.broadcast('agent.response', {
          'sessionId': sessionId,
          'message': lastMsg.toJson(),
        });
      }

      // Auto-rename in background AFTER response is delivered so chat is never blocked
      _scheduleAutoTitle(session, agent);

      // --- /goal, /fix, /boost, or /teamwork abgeschlossen → Task auf "done" ---
      if ((commandType == SlashCommandType.goal ||
              commandType == SlashCommandType.fix ||
              commandType == SlashCommandType.boost ||
              commandType == SlashCommandType.teamwork) &&
          kanbanTask != null &&
          taskManager != null) {
        await taskManager.moveTask(kanbanTask.id, TaskStatus.done);
        final session = sessionManager.getSession(sessionId);
        String summary = '';
        if (session != null && session.history.isNotEmpty) {
          summary = session.history.last.content;
          if (summary.length > 500) summary = '${summary.substring(0, 500)}...';
        }
        final doneComment = switch (commandType) {
          SlashCommandType.fix =>
            'Fix abgeschlossen & verifiziert 🔧✅\n\nZusammenfassung:\n$summary',
          SlashCommandType.boost =>
            'Multi-Agent Deep Reasoning abgeschlossen ⚡✅\n\nZusammenfassung:\n$summary',
          SlashCommandType.teamwork =>
            'Teamwork-Projekt abgeschlossen 🤝✅\n\nZusammenfassung:\n$summary',
          _ => 'Ziel erreicht ✅\n\nZusammenfassung:\n$summary',
        };
        await taskManager.addComment(
          kanbanTask.id,
          authorId: agent.id,
          authorName: resolveDisplayName(agent.id),
          content: doneComment,
        );
        gateway.broadcast('kanban.changed');
        _log.info('${parsedCommand!.command} task ${kanbanTask.id} marked as done.');
      }

      // --- /plan abgeschlossen → Task auf "review" (wartet auf User-Feedback) ---
      if (commandType == SlashCommandType.plan &&
          kanbanTask != null &&
          taskManager != null) {
        await taskManager.moveTask(kanbanTask.id, TaskStatus.review);
        final session = sessionManager.getSession(sessionId);
        String summary = '';
        if (session != null && session.history.isNotEmpty) {
          summary = session.history.last.content;
          if (summary.length > 500) summary = '${summary.substring(0, 500)}...';
        }
        await taskManager.addComment(
          kanbanTask.id,
          authorId: agent.id,
          authorName: resolveDisplayName(agent.id),
          content: 'Plan ausgearbeitet 📋 (Bereit zum Review)\n\nZusammenfassung:\n$summary',
        );
        gateway.broadcast('kanban.changed');
        _log.info('/plan task ${kanbanTask.id} marked as review.');
      }
    } catch (e) {
      _log.severe('Agent routing error: $e');
      gateway.broadcast('agent.error', {
        'sessionId': sessionId,
        'error': e.toString(),
      });

      // --- /goal, /plan oder /fix Fehler → Task auf "review" ---
      if (parsedCommand != null &&
          parsedCommand.createsKanbanTask &&
          kanbanTask != null &&
          taskManager != null) {
        await taskManager.moveTask(kanbanTask.id, TaskStatus.review);
        await taskManager.addComment(
          kanbanTask.id,
          authorId: 'system',
          authorName: 'Ghost System',
          content: 'Fehler bei der Ausführung: $e',
        );
        gateway.broadcast('kanban.changed');
        _log.info('${parsedCommand.command} task ${kanbanTask.id} moved to review due to error.');
      }
    }
  }

  ({String id, String name})? _resolveWorkspaceMetadata(String? workspaceId) {
    if (workspaceId == null || workspaceId.trim().isEmpty) return null;
    final trimmed = workspaceId.trim();
    if (trimmed == 'default') {
      return (id: 'default', name: 'Default Workspace');
    }
    final match = agentManager.config.workspaces.projects
        .where((p) => p.id == trimmed)
        .firstOrNull;
    if (match != null) {
      return (id: match.id, name: match.name);
    }
    return null;
  }

  /// Resolves a trusted per-turn workspace override without mutating shared
  /// agent state. Rejects unregistered arbitrary directory overrides.
  String? _resolveTurnWorkspaceDir({
    String? workspaceId,
    String? workspaceDir,
  }) {
    final wm = agentManager.workspaceManager;
    final cfg = agentManager.config;

    if (workspaceId != null && workspaceId.trim().isNotEmpty) {
      final trimmedId = workspaceId.trim();
      if (trimmedId == 'default') {
        return wm.defaultWorkspaceDir;
      }
      final project = cfg.workspaces.projects
          .where((p) => p.id == trimmedId)
          .firstOrNull;
      if (project != null && Directory(project.rootPath).existsSync()) {
        return project.rootPath;
      }
      _log.warning(
        'Requested workspaceId "$trimmedId" not found or missing; falling back to active workspace.',
      );
      return null;
    }

    if (workspaceDir != null && workspaceDir.trim().isNotEmpty) {
      final candidate = workspaceDir.trim();
      if (wm.isTrustedWorkspacePath(cfg, candidate)) {
        return candidate;
      }
      _log.warning(
        'Rejected untrusted workspaceDir override "$candidate"; using active workspace.',
      );
    }
    // No explicit workspace on the message/session: default to the active
    // project workspace (not the default Documents workspace), so local coding tools operate
    // inside the project the user is looking at.
    final activePath = wm.resolveActiveWorkspacePath(cfg);
    _log.info('No workspace override; using active workspace: $activePath');
    return activePath;
  }

  void _scheduleAutoTitle(Session? session, Agent agent) {
    if (session == null) return;
    if (SlashCommandParser.isInternalSessionId(session.id)) return;
    if (!agentManager.shouldAutoTitleSession(session)) return;
    unawaited(agentManager.autoRenameSession(session, agent));
  }
}
