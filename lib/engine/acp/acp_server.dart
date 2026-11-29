// Ghost — ACP (Agent Client Protocol) Server Implementation.
// Coordinates ACP requests, sessions, streaming deltas, slash modes,
// ontology routing, Kanban task lifecycle, and review-gated execution.

import 'dart:async';
import 'dart:io';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../agent/active_run_tracker.dart';
import '../agent/manager.dart';
import '../agent/multi_agent_orchestrator.dart';
import '../agent/slash_commands.dart';
import '../gateway/protocol.dart';
import '../infra/errors.dart';
import '../swarm/swarm_manager.dart';
import '../tasks/task.dart';
import '../tasks/task_manager.dart';
import '../tasks/task_orchestrator.dart';
import 'acp_context_provider.dart';
import 'protocol.dart';

final _log = Logger('Ghost.AcpServer');
const _uuid = Uuid();

/// State tracked for each ACP session.
class AcpSession {
  AcpSession({
    required this.sessionId,
    required this.workspaceRoot,
    this.autopilotMode = AutopilotMode.reviewMode,
    this.agentId,
    this.model,
    this.provider,
  });

  final String sessionId;
  String workspaceRoot;
  AutopilotMode autopilotMode;
  String? agentId;
  String? model;
  String? provider;
  final Map<String, Completer<bool>> pendingReviews = {};
}

/// Core ACP server implementation.
class AcpServer {
  AcpServer({
    required this.agentManager,
    this.taskManager,
    this.orchestrator,
    this.swarmManager,
    this.contextProvider,
    this.defaultAutopilotMode = AutopilotMode.reviewMode,
    this.onNotification,
  }) {
    _registerMethods();
  }

  final AgentManager agentManager;
  final TaskManager? taskManager;
  final TaskOrchestrator? orchestrator;
  final SwarmManager? swarmManager;
  final AcpContextProvider? contextProvider;
  final AutopilotMode defaultAutopilotMode;

  /// Optional single-callback notification hook (kept for backward compatibility
  /// with STDIO transport and tests). Prefer [addNotificationListener] for
  /// multi-client transports.
  void Function(RpcRequest notification)? onNotification;

  final Set<void Function(RpcRequest notification)> _notificationListeners = {};
  final Map<String, AcpSession> _sessions = {};
  final RpcRegistry rpcRegistry = RpcRegistry();
  AcpClientInfo? _clientInfo;

  AcpClientInfo? get clientInfo => _clientInfo;
  List<String> get activeSessionIds => _sessions.keys.toList();

  AcpSession? getSession(String sessionId) => _sessions[sessionId];

  /// Registers an additional notification listener (e.g. per WebSocket client).
  void addNotificationListener(
    void Function(RpcRequest notification) listener,
  ) {
    _notificationListeners.add(listener);
  }

  /// Removes a previously registered notification listener.
  void removeNotificationListener(
    void Function(RpcRequest notification) listener,
  ) {
    _notificationListeners.remove(listener);
  }

  String _resolveInitialWorkspaceRoot(String? requested) {
    final trimmed = requested?.trim() ?? '';
    if (trimmed.isEmpty || trimmed == '.') {
      final fallback = agentManager.workspaceDir.trim();
      return fallback.isNotEmpty ? fallback : '.';
    }
    return p.canonicalize(trimmed);
  }

  String? _resolveTurnWorkspaceDir(AcpSession session) {
    final raw = session.workspaceRoot.trim();
    if (raw.isEmpty || raw == '.') {
      final fallback = agentManager.workspaceDir.trim();
      return fallback.isNotEmpty ? fallback : null;
    }
    final canonical = p.canonicalize(raw);
    if (Directory(canonical).existsSync()) {
      return canonical;
    }
    _log.warning(
      'ACP session ${session.sessionId} workspaceRoot "$canonical" does not exist; '
      'falling back to agent default workspace.',
    );
    return agentManager.workspaceDir.trim().isNotEmpty
        ? agentManager.workspaceDir
        : null;
  }

  /// Register all standard ACP methods.
  void _registerMethods() {
    // 1. initialize
    rpcRegistry.register('initialize', (params, context) async {
      final clientJson = params?['clientInfo'] as Map<String, dynamic>?;
      if (clientJson != null) {
        _clientInfo = AcpClientInfo.fromJson(clientJson);
        _log.info(
          'ACP Client connected: ${_clientInfo!.name} v${_clientInfo!.version}',
        );
      }

      return {
        'protocolVersion': 1,
        'agentInfo': const AcpAgentInfo().toJson(),
        'capabilities': const AcpCapabilities().toJson(),
      };
    });

    // 2. authenticate
    rpcRegistry.register('authenticate', (params, context) async {
      return {'authenticated': true};
    });

    // 3. session/new
    rpcRegistry.register('session/new', (params, context) async {
      final workspaceRoot = _resolveInitialWorkspaceRoot(
        params?['workspaceRoot'] as String?,
      );
      final modeStr = params?['autopilotMode'] as String?;
      final requestedId = params?['sessionId'] as String? ?? 'acp_${_uuid.v4()}';
      final agentId = (params?['agentId'] as String?)?.trim();
      final model = (params?['model'] as String?)?.trim();
      final provider = (params?['provider'] as String?)?.trim();

      final mode = modeStr == 'autoAccept'
          ? AutopilotMode.autoAccept
          : (modeStr == 'reviewMode'
              ? AutopilotMode.reviewMode
              : defaultAutopilotMode);

      // Create engine session
      var engineSession = agentManager.sessionManager.getSession(requestedId);
      engineSession ??= agentManager.sessionManager.createSession(
        id: requestedId,
        channelType: 'acp',
        peerId: _clientInfo?.name ?? 'acp-client',
      );
      if (agentId != null && agentId.isNotEmpty) {
        engineSession.agentId = agentId;
      }
      if (model != null && model.isNotEmpty) {
        engineSession.model = model;
      }
      if (provider != null && provider.isNotEmpty) {
        engineSession.provider = provider;
      }

      final session = AcpSession(
        sessionId: requestedId,
        workspaceRoot: workspaceRoot,
        autopilotMode: mode,
        agentId: (agentId != null && agentId.isNotEmpty) ? agentId : null,
        model: (model != null && model.isNotEmpty) ? model : null,
        provider: (provider != null && provider.isNotEmpty) ? provider : null,
      );
      _sessions[requestedId] = session;

      // Trigger workspace RAG indexing in the background if contextProvider is attached
      if (contextProvider != null && workspaceRoot != '.') {
        unawaited(contextProvider!.syncWorkspace(workspaceRoot));
      }

      _log.info(
        'New ACP session created: $requestedId (Workspace: $workspaceRoot, Mode: ${mode.name})',
      );
      return {
        'sessionId': requestedId,
        'workspaceRoot': workspaceRoot,
        'autopilotMode': mode.name,
      };
    });

    // 4. session/load
    rpcRegistry.register('session/load', (params, context) async {
      final sessionId = params?['sessionId'] as String?;
      if (sessionId == null) {
        throw ProtocolError('Missing required parameter: sessionId');
      }

      final history = await agentManager.sessionManager.getHistory(sessionId);
      final session = _sessions[sessionId];
      final engineSession = agentManager.sessionManager.getSession(sessionId);

      return {
        'sessionId': sessionId,
        'workspaceRoot': session?.workspaceRoot ?? agentManager.workspaceDir,
        'autopilotMode':
            session?.autopilotMode.name ?? defaultAutopilotMode.name,
        if (session?.agentId != null || engineSession?.agentId != null)
          'agentId': session?.agentId ?? engineSession?.agentId,
        if (session?.model != null || engineSession?.model != null)
          'model': session?.model ?? engineSession?.model,
        if (session?.provider != null || engineSession?.provider != null)
          'provider': session?.provider ?? engineSession?.provider,
        'messages': history.map((m) => m.toJson()).toList(),
      };
    });

    // 5. session/prompt
    rpcRegistry.register('session/prompt', (params, context) async {
      final sessionId = params?['sessionId'] as String?;
      final promptText = params?['prompt'] as String?;
      final agentId = params?['agentId'] as String?;
      final model = params?['model'] as String?;
      final provider = params?['provider'] as String?;

      if (sessionId == null || promptText == null) {
        throw ProtocolError('Missing required parameters: sessionId and prompt');
      }

      final session = _sessions[sessionId];
      if (session == null) {
        throw ProtocolError(
          'Session not found: $sessionId',
          rpcCode: AcpErrorCodes.sessionNotFound,
        );
      }

      // Start processing in background and stream updates
      unawaited(
        _executePrompt(
          session,
          promptText,
          agentId: agentId,
          model: model,
          provider: provider,
        ),
      );

      return {
        'sessionId': sessionId,
        'status': 'processing',
      };
    });

    // 6. session/cancel
    rpcRegistry.register('session/cancel', (params, context) async {
      final sessionId = params?['sessionId'] as String?;
      if (sessionId == null) {
        throw ProtocolError('Missing required parameter: sessionId');
      }

      agentManager.stopSessionRun(sessionId);

      final session = _sessions[sessionId];
      if (session != null) {
        for (final completer in session.pendingReviews.values) {
          if (!completer.isCompleted) {
            completer.complete(false);
          }
        }
        session.pendingReviews.clear();
      }

      emitUpdate(
        AcpSessionUpdate(
          sessionId: sessionId,
          type: AcpUpdateType.state,
          data: {'status': 'cancelled'},
        ),
      );

      _log.info('ACP session cancelled: $sessionId');
      return {'sessionId': sessionId, 'status': 'cancelled'};
    });

    // 7. session/review_response
    rpcRegistry.register('session/review_response', (params, context) async {
      final reviewId = params?['reviewId'] as String?;
      final approved = params?['approved'] as bool? ?? false;
      final sessionId = params?['sessionId'] as String?;

      if (reviewId == null) {
        throw ProtocolError('Missing required parameter: reviewId');
      }

      bool found = false;
      for (final s in _sessions.values) {
        if (sessionId != null && s.sessionId != sessionId) continue;
        final completer = s.pendingReviews[reviewId];
        if (completer != null && !completer.isCompleted) {
          completer.complete(approved);
          s.pendingReviews.remove(reviewId);
          found = true;
          break;
        }
      }

      if (!found) {
        _log.warning('No pending review found for reviewId: $reviewId');
      }

      return {'reviewId': reviewId, 'processed': found};
    });

    // 8. context/providers
    rpcRegistry.register('context/providers', (params, context) async {
      final providers = <Map<String, dynamic>>[];
      if (contextProvider != null) {
        providers.add(contextProvider!.getProviderMetadata());
      }
      return {'providers': providers};
    });

    // 9. context/query
    rpcRegistry.register('context/query', (params, context) async {
      final query = params?['query'] as String?;
      final sessionId = params?['sessionId'] as String?;
      final rawWorkspacePath = params?['workspacePath'] as String?;
      final effectiveWorkspacePath =
          (rawWorkspacePath != null && rawWorkspacePath.trim().isNotEmpty)
              ? rawWorkspacePath.trim()
              : (sessionId != null
                  ? _sessions[sessionId]?.workspaceRoot
                  : agentManager.workspaceDir);
      if (query == null || contextProvider == null) {
        return {'items': []};
      }

      final items = await contextProvider!.query(
        query,
        workspacePath: effectiveWorkspacePath,
      );
      return {'items': items.map((i) => i.toJson()).toList()};
    });

    // 10. session/set_autopilot_mode
    rpcRegistry.register('session/set_autopilot_mode', (params, context) async {
      final sessionId = params?['sessionId'] as String?;
      final modeStr = params?['mode'] as String?;
      if (sessionId == null || modeStr == null) {
        throw ProtocolError('Missing sessionId or mode');
      }
      final session = _sessions[sessionId];
      if (session == null) {
        throw ProtocolError('Session not found: $sessionId');
      }

      session.autopilotMode = modeStr == 'autoAccept'
          ? AutopilotMode.autoAccept
          : AutopilotMode.reviewMode;

      return {
        'sessionId': sessionId,
        'autopilotMode': session.autopilotMode.name,
      };
    });

    // 11. session/set_workspace
    rpcRegistry.register('session/set_workspace', (params, context) async {
      final sessionId = params?['sessionId'] as String?;
      final workspaceRoot = params?['workspaceRoot'] as String?;
      if (sessionId == null ||
          workspaceRoot == null ||
          workspaceRoot.trim().isEmpty) {
        throw ProtocolError('Missing required parameters: sessionId and workspaceRoot');
      }
      final session = _sessions[sessionId];
      if (session == null) {
        throw ProtocolError(
          'Session not found: $sessionId',
          rpcCode: AcpErrorCodes.sessionNotFound,
        );
      }
      final canonical = p.canonicalize(workspaceRoot.trim());
      if (!Directory(canonical).existsSync()) {
        throw ProtocolError('Workspace directory does not exist: $canonical');
      }

      session.workspaceRoot = canonical;
      if (contextProvider != null) {
        unawaited(contextProvider!.syncWorkspace(canonical));
      }

      return {
        'sessionId': sessionId,
        'workspaceRoot': canonical,
      };
    });

    // 12. workspace/list
    rpcRegistry.register('workspace/list', (params, context) async {
      final wm = agentManager.workspaceManager;
      final cfg = agentManager.config;
      final items = wm.listWorkspaces(cfg);
      final active = wm.resolveActiveProject(cfg);
      return {
        'activeWorkspaceId': active.id,
        'activePath': agentManager.workspaceDir,
        'defaultWorkspacePath': wm.defaultWorkspaceDir,
        'workspaces': items.map((w) => w.toJson(includeRuntime: true)).toList(),
      };
    });
  }

  /// Sends an ACP update notification to all registered listeners.
  void emitUpdate(AcpSessionUpdate update) {
    final rpc = update.toRpcNotification();
    onNotification?.call(rpc);
    for (final listener
        in List<void Function(RpcRequest)>.from(_notificationListeners)) {
      try {
        listener(rpc);
      } catch (e) {
        _log.warning('ACP notification listener failed: $e');
      }
    }
  }

  /// Requests a user review when running in Review-Mode (Guarded Autopilot).
  Future<bool> requestReview(
    String sessionId, {
    required String actionType,
    required Map<String, dynamic> details,
    Duration timeout = const Duration(minutes: 5),
  }) async {
    final session = _sessions[sessionId];
    if (session == null || session.autopilotMode == AutopilotMode.autoAccept) {
      // Auto-Accept: immediately approved
      return true;
    }

    final reviewId = 'rev_${_uuid.v4()}';
    final completer = Completer<bool>();
    session.pendingReviews[reviewId] = completer;

    _log.info(
      'Emitting review request $reviewId for $actionType in session $sessionId',
    );

    emitUpdate(
      AcpSessionUpdate(
        sessionId: sessionId,
        type: AcpUpdateType.reviewRequest,
        data: {
          'reviewId': reviewId,
          'actionType': actionType,
          'details': details,
        },
      ),
    );

    emitUpdate(
      AcpSessionUpdate(
        sessionId: sessionId,
        type: AcpUpdateType.state,
        data: {'status': 'review_required', 'reviewId': reviewId},
      ),
    );

    try {
      final approved = await completer.future.timeout(
        timeout,
        onTimeout: () {
          session.pendingReviews.remove(reviewId);
          _log.warning(
            'Review $reviewId timed out after ${timeout.inSeconds}s',
          );
          return false;
        },
      );
      return approved;
    } catch (e) {
      session.pendingReviews.remove(reviewId);
      return false;
    }
  }

  /// Executes prompt in agent runtime with ACP event streaming, slash modes,
  /// ontology routing, Kanban lifecycle, and isolated per-turn workspace scoping.
  Future<void> _executePrompt(
    AcpSession session,
    String promptText, {
    String? agentId,
    String? model,
    String? provider,
  }) async {
    final sessionId = session.sessionId;
    final trimmed = promptText.trim();
    final parsedCommand = SlashCommandParser.parse(trimmed);
    final commandType = parsedCommand?.type;
    final effectiveTaskManager = taskManager ?? agentManager.taskManager;
    KanbanTask? kanbanTask;
    AgentRoutingDecision? routingDecision;

    final engineSession = agentManager.sessionManager.getSession(sessionId);
    final candidateAgentId = agentId ?? session.agentId ?? engineSession?.agentId;
    final explicitAgentId = (candidateAgentId != null &&
            candidateAgentId.isNotEmpty &&
            candidateAgentId != 'default' &&
            candidateAgentId != 'default-agent' &&
            candidateAgentId != KanbanTask.autoAgentId)
        ? candidateAgentId
        : null;

    var effectiveAgentId = explicitAgentId ?? 'default-agent';
    final effectiveModel = model ?? session.model ?? engineSession?.model;
    final effectiveProvider =
        provider ?? session.provider ?? engineSession?.provider;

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

    // 1. Slash-command Kanban task creation + Ontology Routing
    if (parsedCommand != null &&
        parsedCommand.createsKanbanTask &&
        effectiveTaskManager != null) {
      final rawCommandText = parsedCommand.argument.isNotEmpty
          ? parsedCommand.argument
          : parsedCommand.defaultTitle;
      final prefix = parsedCommand.kanbanPrefix;
      final shortTitle = rawCommandText.length > 60
          ? '$prefix ${rawCommandText.substring(0, 60)}...'
          : '$prefix $rawCommandText';

      final initialAgentId = explicitAgentId ??
          (orchestrator != null ? KanbanTask.autoAgentId : 'default-agent');
      final initialAgentName = explicitAgentId != null
          ? resolveDisplayName(explicitAgentId)
          : (orchestrator != null
              ? 'Auto (Ontologie)'
              : resolveDisplayName('default-agent'));

      kanbanTask = await effectiveTaskManager.createTask(
        title: shortTitle,
        description: trimmed,
        status: TaskStatus.inProgress,
        labels: parsedCommand.routingDomainLabels,
        assignedAgentId: initialAgentId,
        assignedAgentName: initialAgentName,
        sessionId: sessionId,
      );

      if (explicitAgentId == null && orchestrator != null) {
        routingDecision =
            await orchestrator!.routeTask(kanbanTask.id, force: true);
        kanbanTask = effectiveTaskManager.getTask(kanbanTask.id) ?? kanbanTask;
        if (routingDecision != null) {
          effectiveAgentId = routingDecision.selectedAgentId;
        }
      }
      _log.info(
        'ACP ${parsedCommand.command} task created: ${kanbanTask.id} -> $effectiveAgentId',
      );
    } else if (parsedCommand != null &&
        explicitAgentId == null &&
        orchestrator != null) {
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

    final agent = agentManager.getAgent(effectiveAgentId);
    final effectiveAgentName = agent.id == 'default-agent'
        ? resolveDisplayName('default-agent')
        : '${resolveDisplayName(agent.id)} Agent';
    if (engineSession != null) {
      engineSession.agentId = agent.id;
      engineSession.agentName = effectiveAgentName;
    }

    // 2. Per-turn workspace resolution (never mutate shared agent.workspaceDir)
    final turnWorkspaceDir = _resolveTurnWorkspaceDir(session);

    // 3. Persist clean user prompt in history
    await agentManager.sessionManager.addMessage(
      sessionId: sessionId,
      role: 'user',
      content: promptText,
    );

    if (routingDecision != null && parsedCommand != null) {
      emitUpdate(
        AcpSessionUpdate(
          sessionId: sessionId,
          type: AcpUpdateType.thoughtDelta,
          data: {
            'delta':
                '🧭 Routed to ${routingDecision.selectedAgentName} (${routingDecision.reason})',
          },
        ),
      );
    }

    emitUpdate(
      AcpSessionUpdate(
        sessionId: sessionId,
        type: AcpUpdateType.state,
        data: {'status': 'thinking', 'agentId': agent.id},
      ),
    );

    Future<void> emitFinalAssistantText(
      String text, {
      Map<String, dynamic> extraMetadata = const {},
    }) async {
      emitUpdate(
        AcpSessionUpdate(
          sessionId: sessionId,
          type: AcpUpdateType.textDelta,
          data: {'delta': text},
        ),
      );
      await agentManager.sessionManager.addMessage(
        sessionId: sessionId,
        role: 'assistant',
        content: text,
        metadata: {'agentId': agent.id, ...extraMetadata},
      );
      emitUpdate(
        AcpSessionUpdate(
          sessionId: sessionId,
          type: AcpUpdateType.state,
          data: {'status': 'idle'},
        ),
      );
    }

    try {
      // --- UI-only commands fallback for headless ACP ---
      if (commandType == SlashCommandType.agents ||
          commandType == SlashCommandType.swarmBoard) {
        final hint = commandType == SlashCommandType.agents
            ? 'Der visuelle Agent Manager ist in der Ghost Desktop App unter Einstellungen → Agenten & Profile (`/agents`) verfügbar.'
            : 'Das visuelle Swarm Board ist in der Ghost Desktop App über `Alt + S` (`/swarm board`) verfügbar.';
        await emitFinalAssistantText(hint);
        return;
      }

      // --- /swarm <task> ---
      if (commandType == SlashCommandType.swarm && swarmManager != null) {
        final swarmRun = await swarmManager!.startSwarm(
          goal: parsedCommand!.argument.isNotEmpty
              ? parsedCommand.argument
              : parsedCommand.defaultTitle,
          coordinatorSessionId: sessionId,
          model: effectiveModel,
          providerHint: effectiveProvider,
          workspaceDirOverride: turnWorkspaceDir,
          onActivityUpdate: (activity) {
            emitUpdate(
              AcpSessionUpdate(
                sessionId: sessionId,
                type: AcpUpdateType.thoughtDelta,
                data: {'delta': activity},
              ),
            );
          },
        );
        final summary = swarmRun.finalSummary.isNotEmpty
            ? swarmRun.finalSummary
            : 'Swarm `${swarmRun.id}` finished (${swarmRun.status.name}).';
        await emitFinalAssistantText(
          summary,
          extraMetadata: {'swarmId': swarmRun.id},
        );
        return;
      }

      // --- /teamwork <task> ---
      if (commandType == SlashCommandType.teamwork &&
          effectiveTaskManager != null) {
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
          await effectiveTaskManager.moveTask(kanbanTask.id, TaskStatus.done);
          await effectiveTaskManager.addComment(
            kanbanTask.id,
            authorId: agent.id,
            authorName: resolveDisplayName(agent.id),
            content:
                'Teamwork-Pipeline gestartet 🤝 (${result.tasks.length} Phasen)',
          );
        }
        await emitFinalAssistantText(result.summary);
        return;
      }

      // --- /browser <task> (Isolated Browser Subagent) ---
      if (commandType == SlashCommandType.browser) {
        final subSessionId =
            'browser_${DateTime.now().millisecondsSinceEpoch}';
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
          if (agentManager.sessionManager.getSession(subSessionId) == null) {
            agentManager.sessionManager.createSession(
              id: subSessionId,
              channelType: 'browser',
              peerId: 'subagent',
            );
          }
          await agentManager.sessionManager.addMessage(
            sessionId: subSessionId,
            role: 'user',
            content: promptText,
          );
          await agent.processMessage(
            sessionId: subSessionId,
            content: promptText,
            model: effectiveModel,
            providerHint: effectiveProvider,
            workspaceDirOverride: turnWorkspaceDir,
            onPartialResponse: (chunk) {
              emitUpdate(
                AcpSessionUpdate(
                  sessionId: sessionId,
                  type: AcpUpdateType.textDelta,
                  data: {'delta': chunk},
                ),
              );
            },
            onActivityUpdate: (activity) {
              agentManager.activeRunTracker.updateActivity(runId, activity);
              emitUpdate(
                AcpSessionUpdate(
                  sessionId: sessionId,
                  type: AcpUpdateType.thoughtDelta,
                  data: {'delta': activity},
                ),
              );
            },
          );
          final subSession =
              agentManager.sessionManager.getSession(subSessionId);
          final report = (subSession != null && subSession.history.isNotEmpty)
              ? subSession.history.last.content
              : 'Browser-Subagent hat keine Ausgabe erzeugt.';
          agentManager.activeRunTracker.finishRun(runId);

          await agentManager.sessionManager.addMessage(
            sessionId: sessionId,
            role: 'assistant',
            content: report,
            metadata: {
              'agentId': agent.id,
              'subagentSessionId': subSessionId,
            },
          );
          emitUpdate(
            AcpSessionUpdate(
              sessionId: sessionId,
              type: AcpUpdateType.state,
              data: {'status': 'idle'},
            ),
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

      // --- /boost <task> ---
      final extraMetadata = <String, dynamic>{};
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
          model: effectiveModel,
          providerHint: effectiveProvider,
          workspaceDirOverride: turnWorkspaceDir,
          onActivityUpdate: (activity) {
            emitUpdate(
              AcpSessionUpdate(
                sessionId: sessionId,
                type: AcpUpdateType.thoughtDelta,
                data: {'delta': activity},
              ),
            );
          },
        );
        extraMetadata['boost_perspectives'] = perspectives;
      }

      // 4. Context enrichment via Context Provider (passed via metadata so
      // SlashCommandParser & System-1 evaluate the clean promptText)
      if (contextProvider != null) {
        final contextBlock = await contextProvider!.buildEnrichedPromptContext(
          promptText,
          workspacePath: turnWorkspaceDir ?? session.workspaceRoot,
        );
        if (contextBlock.isNotEmpty) {
          extraMetadata['acp_context'] = contextBlock;
        }
      }

      await agent.processMessage(
        sessionId: sessionId,
        content: promptText,
        model: effectiveModel,
        providerHint: effectiveProvider,
        workspaceDirOverride: turnWorkspaceDir,
        metadata: extraMetadata,
        onPartialResponse: (chunk) {
          emitUpdate(
            AcpSessionUpdate(
              sessionId: sessionId,
              type: AcpUpdateType.textDelta,
              data: {'delta': chunk},
            ),
          );
        },
        onActivityUpdate: (activity) {
          emitUpdate(
            AcpSessionUpdate(
              sessionId: sessionId,
              type: AcpUpdateType.thoughtDelta,
              data: {'delta': activity},
            ),
          );
        },
      );

      // 5. Update Kanban task lifecycle upon completion
      if ((commandType == SlashCommandType.goal ||
              commandType == SlashCommandType.fix ||
              commandType == SlashCommandType.boost ||
              commandType == SlashCommandType.teamwork) &&
          kanbanTask != null &&
          effectiveTaskManager != null) {
        await effectiveTaskManager.moveTask(kanbanTask.id, TaskStatus.done);
        final currentSess = agentManager.sessionManager.getSession(sessionId);
        var summary = (currentSess != null && currentSess.history.isNotEmpty)
            ? currentSess.history.last.content
            : '';
        if (summary.length > 500) {
          summary = '${summary.substring(0, 500)}...';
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
        await effectiveTaskManager.addComment(
          kanbanTask.id,
          authorId: agent.id,
          authorName: resolveDisplayName(agent.id),
          content: doneComment,
        );
      } else if (commandType == SlashCommandType.plan &&
          kanbanTask != null &&
          effectiveTaskManager != null) {
        await effectiveTaskManager.moveTask(kanbanTask.id, TaskStatus.review);
        final currentSess = agentManager.sessionManager.getSession(sessionId);
        var summary = (currentSess != null && currentSess.history.isNotEmpty)
            ? currentSess.history.last.content
            : '';
        if (summary.length > 500) {
          summary = '${summary.substring(0, 500)}...';
        }
        await effectiveTaskManager.addComment(
          kanbanTask.id,
          authorId: agent.id,
          authorName: resolveDisplayName(agent.id),
          content:
              'Plan ausgearbeitet 📋 (Bereit zum Review)\n\nZusammenfassung:\n$summary',
        );
      }

      emitUpdate(
        AcpSessionUpdate(
          sessionId: sessionId,
          type: AcpUpdateType.state,
          data: {'status': 'idle'},
        ),
      );
    } catch (e) {
      _log.severe('Error processing ACP prompt in session $sessionId: $e');
      if (parsedCommand != null &&
          parsedCommand.createsKanbanTask &&
          kanbanTask != null &&
          effectiveTaskManager != null) {
        await effectiveTaskManager.moveTask(kanbanTask.id, TaskStatus.review);
        await effectiveTaskManager.addComment(
          kanbanTask.id,
          authorId: 'system',
          authorName: 'Ghost System',
          content: 'Fehler bei der Ausführung: $e',
        );
      }
      emitUpdate(
        AcpSessionUpdate(
          sessionId: sessionId,
          type: AcpUpdateType.state,
          data: {'status': 'error', 'error': e.toString()},
        ),
      );
    }
  }

  /// Process an incoming JSON-RPC raw string from any transport.
  Future<String?> handleRawMessage(String raw) async {
    const context = RpcContext(isAuthenticated: true);
    return rpcRegistry.handleRequest(raw, context);
  }
}
