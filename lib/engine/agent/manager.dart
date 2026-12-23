// Ghost — Agent Manager

import 'dart:async';
import 'dart:convert';
import 'package:cron/cron.dart';
import 'package:hive_ce/hive.dart';
import 'package:logging/logging.dart';

import '../config/config.dart';
import '../coding/coding_ontology_seeder.dart';
import '../coding/coding_runtime.dart';
import '../customizations/hook_runner.dart';
import '../customizations/plugin_manager.dart';
import '../customizations/rules_loader.dart';
import '../config/io.dart';
import '../config/secure_storage.dart';
import '../models/message.dart';
import '../models/skill.dart';
import '../sessions/manager.dart';
import '../sessions/session.dart';
import '../tools/registry.dart';
import 'agent.dart';
import 'active_run_tracker.dart';
import 'memory.dart';
import 'rag_memory.dart';
import 'ontology/ontology_store_service.dart';
import 'providers/factory.dart';
import 'providers/http_client_pool.dart';
import 'providers/openai.dart';
import 'session_title_generator.dart';
import 'skills.dart';
import 'slash_commands.dart';
import 'design_system_manager.dart';
import 'memory_system.dart';
import '../models/provider.dart';
import '../tasks/task.dart';
import '../tasks/task_manager.dart';
import '../system1/system1_service.dart';
import '../workspace/workspace_manager.dart';
import '../channels/security_channel_bridge.dart';

final _log = Logger('Ghost.AgentManager');

/// Callback when a session is updated by an agent.
typedef SessionUpdateCallback = void Function(
    String sessionId, Message message);

/// Callback for streaming agent responses.
typedef SessionStreamCallback = void Function(String sessionId, String chunk);

/// Callback when a session is renamed.
typedef SessionRenameCallback = void Function(String sessionId, String title);

/// Callback for agent activity updates.
typedef SessionActivityCallback = void Function(
    String sessionId, String activity);

/// Manages multiple agents (the default one + custom cron agents)
class AgentManager {
  AgentManager({
    required this.config,
    required this.sessionManager,
    required this.toolRegistry,
    required this.storage,
    required this.workspaceDir,
    required this.stateDir,
    this.configPath,
    this.taskManager,
  }) {
    skillManager = SkillManager(stateDir: stateDir, storage: storage);
    pluginManager = PluginManager(
      stateDir: stateDir,
      disabledPlugins: config.plugins.disabled,
    );
    hookRunner = HookRunner(
      stateDir: stateDir,
      enabled: config.plugins.hooksEnabled,
      trustedWorkspaceHooks: config.plugins.trustedWorkspaceHooks,
    );
    rulesLoader = RulesLoader(
      enabled: config.plugins.loadWorkspaceRules,
    );
    skillManager.pluginSkillsResolver = pluginManager.getActivePluginSkillRoots;
    hookRunner.pluginHookFilesResolver = pluginManager.getActivePluginHookFiles;
    rulesLoader.pluginRuleFilesResolver = pluginManager.getActivePluginRuleFiles;
    designSystemManager = DesignSystemManager(stateDir: stateDir);
    memoryEngine = MemoryEngine(
      config: config.memory,
      storage: storage,
      stateDir: stateDir,
    );
    ragMemoryEngine = RAGMemoryEngine(
      config: config.memory,
      storage: storage,
      stateDir: stateDir,
    );
    ontologyStoreService = OntologyStoreService(
      config: config.memory,
      stateDir: stateDir,
    );
    memorySystem = MemorySystem(
      standard: memoryEngine,
      rag: ragMemoryEngine,
      ontology: ontologyStoreService,
    );
    workspaceManager = WorkspaceManager(stateDir: stateDir);
    codingRuntime = CodingRuntime(
      config: config,
      storage: storage,
      ontology: ontologyStoreService,
      skillManager: skillManager,
      pluginMcpFilesResolver: pluginManager.getActivePluginMcpFiles,
      workspaceDir: workspaceDir,
    );
  }

  GhostConfig config;
  late final CodingRuntime codingRuntime;
  final SessionManager sessionManager;
  final ToolRegistry toolRegistry;
  final SecureStorage storage;
  String workspaceDir;
  final String stateDir;
  final String? configPath;
  final TaskManager? taskManager;
  dynamic channelManager;
  ChannelSecurityBridge? securityBridge;
  bool _defaultAgentReady = false;

  void attachSecurityBridge(ChannelSecurityBridge bridge) {
    securityBridge = bridge;
    if (_defaultAgentReady) {
      defaultAgent.securityBridge = bridge;
    }
    for (final agent in _customAgents.values) {
      agent.securityBridge = bridge;
    }
  }

  final _configChangedController = StreamController<void>.broadcast();
  Stream<void> get onConfigChanged => _configChangedController.stream;
  
  void notifyConfigChanged() {
    _configChangedController.add(null);
  }

  /// Callbacks for notifications
  SessionUpdateCallback? onSessionUpdated;
  SessionStreamCallback? onSessionStream;
  SessionRenameCallback? onSessionRenamed;
  SessionActivityCallback? onSessionActivity;

  late Agent defaultAgent;
  late final SkillManager skillManager;
  late final PluginManager pluginManager;
  late final HookRunner hookRunner;
  late final RulesLoader rulesLoader;
  late final DesignSystemManager designSystemManager;
  late final MemoryEngine memoryEngine;
  late final RAGMemoryEngine ragMemoryEngine;
  late final OntologyStoreService ontologyStoreService;
  late final MemorySystem memorySystem;
  late final WorkspaceManager workspaceManager;
  final ActiveRunTracker activeRunTracker = ActiveRunTracker();
  final Map<String, Agent> _customAgents = {};
  final Map<String, ScheduledTask> _cronTasks = {};
  final Set<String> _renamingSessionIds = {};
  StreamSubscription<void>? _skillsSubscription;
  StreamSubscription<String>? _skillInstalledSubscription;
  StreamSubscription<String>? _skillDeletedSubscription;

  static const String _migrationsBoxName = 'ghost_migrations';
  static const String _skillsOptOutMigrationKey =
      'skills_optout_migration_v1_done';

  final _cron = Cron();

  /// Initialize default agent and all custom agents.
  Future<void> initialize() async {
    // Launch System-1 Python/ONNX daemon early so it warms up in parallel
    // with provider, store, and skill initialization.
    if (config.security.system1Middleware) {
      unawaited(System1Service.instance.start());
    }

    // Initialize independent subsystems concurrently.
    final defaultProviderFuture = ProviderFactory.create(
      model: config.agent.model,
      provider: config.agent.provider,
      storage: storage,
    );
    final memoryFuture = memoryEngine.initialize(
      agentModel: config.agent.model,
      agentProvider: config.agent.provider,
    );
    final ragAndOntologyFuture = ragMemoryEngine.initialize().then((_) async {
      await ontologyStoreService.initialize(sharedStore: ragMemoryEngine.store);
      await ontologyStoreService.syncUserProfile(config.user);
    });
    final skillsFuture = pluginManager
        .initialize()
        .then((_) => skillManager.initialize())
        .then((_) => skillManager.loadSkillsWithContent());
    final designSystemFuture = designSystemManager.initialize().then((_) async {
      if (config.agent.designSystem.isEmpty) return '';
      final ds =
          await designSystemManager.getDesignSystem(config.agent.designSystem);
      return ds?.content ?? '';
    });

    final defaultProvider = await defaultProviderFuture;
    await Future.wait([memoryFuture, ragAndOntologyFuture]);

    if (config.memory.ragEnabled && config.memory.workspaceRagEnabled) {
      unawaited(ragMemoryEngine.syncWorkspaceRag(workspaceDir));
    }

    final skillEntries = await skillsFuture;
    unawaited(codingRuntime.refreshPluginMcpServers());
    final allInstalledSlugs = skillEntries.map((e) => e.skill.slug).toList();

    // Run one-time idempotent opt-out migration for existing agents
    await _runSkillsOptOutMigrationIfNeeded(allInstalledSlugs);

    final defaultAllowedSkills =
        config.agent.resolveAllowedSkills(allInstalledSlugs);
    final defaultDesignSystemContent = await designSystemFuture;

    defaultAgent = Agent(
      id: 'default-agent',
      name: 'Ghost',
      provider: defaultProvider,
      sessionManager: sessionManager,
      toolRegistry: toolRegistry,
      storage: storage,
      memory: memorySystem,
      skills: defaultAllowedSkills,
      systemPrompt: config.buildSystemPrompt(
        workspaceDir: workspaceDir,
        designSystemContent: defaultDesignSystemContent,
      ),
      workspaceDir: workspaceDir,
      stateDir: stateDir,
      browserHeadless: config.tools.browserHeadless,
      security: config.security,
      userConfig: config.user,
      autonomousPayments: config.billing.autonomous,
      thinkingMode: config.agent.thinkingMode,
      coding: codingRuntime,
      securityBridge: securityBridge,
      hookRunner: hookRunner,
      rulesLoader: rulesLoader,
    );
    _defaultAgentReady = true;

    // Initialize custom agents & sync ontology concurrently-safe
    await reloadCustomAgents(
      config.customAgents,
      preloadedSkillSlugs: allInstalledSlugs,
    );

    // Synchronize all installed skills & agent permissions into the Ontology Graph
    await syncOntologySkillsAndPermissions(preloadedEntries: skillEntries);

    // 4. Listen for skill changes to sync ontology & rebuild prompts
    _skillsSubscription = skillManager.onSkillsChanged.listen((_) async {
      _log.info('Skills changed, syncing ontology and rebuilding system prompts...');
      await syncOntologySkillsAndPermissions();
      await updateConfig(config);
    });

    _skillInstalledSubscription = skillManager.onSkillInstalled.listen((slug) async {
      _log.info('New skill installed: $slug. Syncing ontology and opt-out agent permissions.');
      await _handleNewSkillInstalled(slug);
    });

    _skillDeletedSubscription = skillManager.onSkillDeleted.listen((slug) async {
      _log.info('Skill deleted: $slug. Removing from ontology graph.');
      await ontologyStoreService.removeSkillNode(slug);
      await syncOntologySkillsAndPermissions();
    });
  }

  /// Reload the list of custom agents (stops old crons, starts new ones)
  Future<void> reloadCustomAgents(
    List<CustomAgentConfig> agentConfigs, {
    List<String>? preloadedSkillSlugs,
  }) async {
    // Stop all current tasks
    for (final task in _cronTasks.values) {
      await task.cancel();
    }
    _cronTasks.clear();
    _customAgents.clear();

    if (taskManager != null) {
      final activeCronSessionIds = agentConfigs.map((a) => 'cron_${a.id}').toSet();
      final activeAgentIds = agentConfigs.map((a) => a.id).toSet();
      for (final t in List<KanbanTask>.from(taskManager!.tasks)) {
        bool shouldDelete = false;

        // 1. Cron task of a deleted agent
        if (t.sessionId != null &&
            t.sessionId!.startsWith('cron_') &&
            !activeCronSessionIds.contains(t.sessionId)) {
          shouldDelete = true;
        }

        // 2. Manual run task of a deleted agent
        if (t.sessionId != null && t.sessionId!.startsWith('run_')) {
          final parts = t.sessionId!.split('_');
          if (parts.length >= 2) {
            final agentId = parts[1];
            if (!activeAgentIds.contains(agentId)) {
              shouldDelete = true;
            }
          }
        }

        // 3. Task assigned to a deleted custom agent
        if (t.assignedAgentId != null &&
            t.assignedAgentId != 'default-agent' &&
            t.assignedAgentId != KanbanTask.autoAgentId &&
            !activeAgentIds.contains(t.assignedAgentId)) {
          shouldDelete = true;
        }

        if (shouldDelete) {
          await taskManager!.deleteTask(t.id);
        }
      }
    }

    final allInstalledSlugs = preloadedSkillSlugs ??
        (await skillManager.loadSkills()).map((s) => s.slug).toList();

    final preparedAgents = await Future.wait(
      agentConfigs.map((agentConfig) async {
        try {
          final providerFuture = ProviderFactory.create(
            model: agentConfig.model ?? config.agent.model,
            provider: agentConfig.provider ?? config.agent.provider,
            storage: storage,
          );
          final dsFuture = agentConfig.designSystem.isNotEmpty
              ? designSystemManager
                  .getDesignSystem(agentConfig.designSystem)
                  .then((ds) => ds?.content ?? '')
              : Future<String>.value('');
          final provider = await providerFuture;
          final dsContent = await dsFuture;
          return (config: agentConfig, provider: provider, dsContent: dsContent);
        } catch (e) {
          _log.severe('Failed to prepare custom agent ${agentConfig.name}: $e');
          return null;
        }
      }),
    );

    for (final prepared in preparedAgents) {
      if (prepared == null) continue;
      final agentConfig = prepared.config;
      try {
        final allowedSkills =
            agentConfig.resolveAllowedSkills(allInstalledSlugs);

        final finalPrompt = config.buildSystemPrompt(
          workspaceDir: workspaceDir,
          designSystemContent: prepared.dsContent,
        );

        final agent = Agent(
          id: agentConfig.id,
          name: agentConfig.name,
          provider: prepared.provider,
          sessionManager: sessionManager,
          toolRegistry: toolRegistry,
          storage: storage,
          memory: memorySystem,
          skills: allowedSkills,
          systemPrompt: agentConfig.systemPrompt.isNotEmpty
              ? '${agentConfig.systemPrompt}\n\n$finalPrompt'
              : finalPrompt,
          workspaceDir: workspaceDir,
          stateDir: stateDir,
          browserHeadless: config.tools.browserHeadless,
          shouldSendChatHistory: agentConfig.shouldSendChatHistory,
          security: config.security,
          userConfig: config.user,
          autonomousPayments: config.billing.autonomous,
          thinkingMode: agentConfig.thinkingMode,
          coding: codingRuntime,
          securityBridge: securityBridge,
          hookRunner: hookRunner,
          rulesLoader: rulesLoader,
        );

        _customAgents[agentConfig.id] = agent;
        _log.info(
            'Initialized custom agent ${agentConfig.name} (${agentConfig.id})');

        // Sync scheduled agents to Kanban board
        if (taskManager != null &&
            agentConfig.cronSchedule != null &&
            agentConfig.cronSchedule!.isNotEmpty) {
          final sessionId = 'cron_${agentConfig.id}';
          KanbanTask? kanbanTask;
          for (final t in taskManager!.tasks) {
            if (t.sessionId == sessionId) {
              kanbanTask = t;
              break;
            }
          }

          if (kanbanTask == null) {
            kanbanTask = await taskManager!.createTask(
              title: '🤖 ${agentConfig.name}',
              description: 'Geplante Aufgabe: ${agentConfig.cronMessage}\nZeitplan: ${agentConfig.cronSchedule}',
              status: agentConfig.enabled ? TaskStatus.inProgress : TaskStatus.backlog,
              assignedAgentId: agentConfig.id,
              assignedAgentName: agentConfig.name,
            );
            final updated = kanbanTask.copyWith(sessionId: sessionId);
            await taskManager!.updateTask(updated);
          } else {
            // Update existing task title/description/status
            final updated = kanbanTask.copyWith(
              title: '🤖 ${agentConfig.name}',
              description: 'Geplante Aufgabe: ${agentConfig.cronMessage}\nZeitplan: ${agentConfig.cronSchedule}',
              status: agentConfig.enabled ? kanbanTask.status : TaskStatus.cancelled,
              assignedAgentId: agentConfig.id,
              assignedAgentName: agentConfig.name,
            );
            if (updated != kanbanTask) {
              await taskManager!.updateTask(updated);
            }
          }
        }

        // Schedule cron if provided and enabled
        if (agentConfig.enabled &&
            agentConfig.cronSchedule != null &&
            agentConfig.cronSchedule!.isNotEmpty) {
          try {
            final task = _cron
                .schedule(Schedule.parse(agentConfig.cronSchedule!), () async {
              _log.info('Running scheduled task for agent ${agentConfig.name}');
              await _runCronTask(agent, agentConfig);
            });
            _cronTasks[agentConfig.id] = task;
            _log.info(
                'Scheduled cron for ${agentConfig.name} at ${agentConfig.cronSchedule}');
          } catch (e) {
            _log.severe('Failed to schedule cron for ${agentConfig.name}: $e');
          }
        }
      } catch (e) {
        _log.severe(
            'Failed to initialize custom agent ${agentConfig.name}: $e');
      }
    }
  }

  /// Manually trigger a custom agent execution immediately.
  Future<void> runAgent(String agentId, {String? customMessage}) async {
    final agentConfig = config.customAgents.firstWhere((a) => a.id == agentId);
    final agent = _customAgents[agentId];
    if (agent == null) {
      throw Exception('Agent $agentId not initialized');
    }

    final sessionId = 'run_${agentId}_${DateTime.now().millisecondsSinceEpoch}';
    KanbanTask? kanbanTask;

    if (taskManager != null) {
      kanbanTask = await taskManager!.createTask(
        title: '🤖 ${agentConfig.name}',
        description: customMessage ?? agentConfig.cronMessage,
        status: TaskStatus.inProgress,
        assignedAgentId: agentConfig.id,
        assignedAgentName: agentConfig.name,
      );
      final updated = kanbanTask.copyWith(sessionId: sessionId);
      await taskManager!.updateTask(updated);
      kanbanTask = updated;

      await taskManager!.addComment(
        kanbanTask.id,
        authorId: 'system',
        authorName: 'Ghost System',
        content: 'Ausführung gestartet.',
      );
    }

    try {
      final Session session = sessionManager.createSession(
        id: sessionId,
        channelType: 'system',
        peerId: 'trigger',
      );
      session.agentName = '${agentConfig.name} Agent';

      final runMessage = customMessage ?? agentConfig.cronMessage;

      await sessionManager.addMessage(
        sessionId: session.id,
        role: 'user',
        content: runMessage,
        metadata: {
          'channelType': 'system',
          'senderId': 'trigger',
          'agentId': agentConfig.id,
          'agentName': '${agentConfig.name} Agent',
        },
      );

      // Trigger agent processing in the background
      await agent.processMessage(
        sessionId: session.id,
        content: runMessage,
        onPartialResponse: (chunk) {
          onSessionStream?.call(session.id, chunk);
        },
        onActivityUpdate: (activity) {
          onSessionActivity?.call(session.id, activity);
        },
      );

      // Auto-rename in background AFTER agent run
      unawaited(autoRenameSession(session, agent));

      // Notify completion
      if (onSessionUpdated != null && session.history.isNotEmpty) {
        onSessionUpdated!(session.id, session.history.last);
      }

      if (taskManager != null && kanbanTask != null) {
        await taskManager!.moveTask(kanbanTask.id, TaskStatus.done);
        String summary = '';
        if (session.history.isNotEmpty) {
          summary = session.history.last.content;
          if (summary.length > 500) {
            summary = '${summary.substring(0, 500)}...';
          }
        }
        await taskManager!.addComment(
          kanbanTask.id,
          authorId: agentConfig.id,
          authorName: agentConfig.name,
          content: 'Ausführung erfolgreich beendet.\n\nZusammenfassung:\n$summary',
        );
      }
    } catch (e) {
      _log.severe('Error running custom agent ${agentConfig.name}: $e');
      
      if (taskManager != null && kanbanTask != null) {
        await taskManager!.moveTask(kanbanTask.id, TaskStatus.review);
        await taskManager!.addComment(
          kanbanTask.id,
          authorId: 'system',
          authorName: 'Ghost System',
          content: 'Ausführung fehlgeschlagen: $e',
        );
      }

      try {
        await sessionManager.addMessage(
          sessionId: sessionId,
          role: 'error',
          content: '⚠️ Agent failed: $e',
          metadata: {'is_error': true},
        );
        final session = sessionManager.getSession(sessionId);
        if (onSessionUpdated != null && session != null && session.history.isNotEmpty) {
          onSessionUpdated!(sessionId, session.history.last);
        }
      } catch (innerErr) {
        _log.severe('Failed to log error to session: $innerErr');
      }
    }
  }

  Future<void> _runCronTask(Agent agent, CustomAgentConfig agentConfig) async {
    final sessionId = 'cron_${agentConfig.id}';
    KanbanTask? kanbanTask;
    
    if (taskManager != null) {
      for (final t in taskManager!.tasks) {
        if (t.sessionId == sessionId) {
          kanbanTask = t;
          break;
        }
      }
      
      if (kanbanTask == null) {
        kanbanTask = await taskManager!.createTask(
          title: '🤖 ${agentConfig.name}',
          description: 'Geplante Aufgabe: ${agentConfig.cronMessage}\nZeitplan: ${agentConfig.cronSchedule}',
          status: TaskStatus.inProgress,
          assignedAgentId: agentConfig.id,
          assignedAgentName: agentConfig.name,
        );
        final updated = kanbanTask.copyWith(sessionId: sessionId);
        await taskManager!.updateTask(updated);
        kanbanTask = updated;
      } else {
        await taskManager!.moveTask(kanbanTask.id, TaskStatus.inProgress);
      }
      
      await taskManager!.addComment(
        kanbanTask.id,
        authorId: 'system',
        authorName: 'Ghost System',
        content: 'Ausführung gestartet.',
      );
    }

    try {
      // Create or get a system session for this cron job
      final Session session = sessionManager.getSession(sessionId) ??
          sessionManager.createSession(
            id: sessionId,
            channelType: 'system',
            peerId: 'cron',
          );
      session.agentName = '${agentConfig.name} Agent';
      
      // Build cron task message with skill reminder if skills are present
      String cronMessage = agentConfig.cronMessage;
      if (agentConfig.skills.isNotEmpty) {
        cronMessage +=
            '\n\nIMPORTANT: Use your available skills to complete this task.';
      }

      // Add user message to history
      await sessionManager.addMessage(
        sessionId: session.id,
        role: 'user',
        content: cronMessage,
        metadata: {
          'channelType': 'system',
          'senderId': 'cron',
          'agentId': agentConfig.id,
          'agentName': '${agentConfig.name} Agent',
        },
      );

      // Trigger agent processing in the background
      await agent.processMessage(
        sessionId: session.id,
        content: cronMessage,
        onPartialResponse: (chunk) {
          onSessionStream?.call(session.id, chunk);
        },
        onActivityUpdate: (activity) {
          onSessionActivity?.call(session.id, activity);
        },
      );

      // Auto-rename if this is a cron session with no fitting title yet (after response)
      if (!session.isTitleManual &&
          (session.title == null ||
              session.title!.isEmpty ||
              session.title!.contains('cron_') ||
              session.title == agentConfig.cronMessage)) {
        unawaited(autoRenameSession(session, agent, forceCronOverwrite: true));
      }

      // Notify completion
      if (onSessionUpdated != null && session.history.isNotEmpty) {
        onSessionUpdated!(session.id, session.history.last);
      }

      if (taskManager != null && kanbanTask != null) {
        await taskManager!.moveTask(kanbanTask.id, TaskStatus.done);
        String summary = '';
        if (session.history.isNotEmpty) {
          summary = session.history.last.content;
          if (summary.length > 500) {
            summary = '${summary.substring(0, 500)}...';
          }
        }
        await taskManager!.addComment(
          kanbanTask.id,
          authorId: agentConfig.id,
          authorName: agentConfig.name,
          content: 'Ausführung erfolgreich beendet.\n\nZusammenfassung:\n$summary',
        );
      }
    } catch (e) {
      _log.severe('Error running cron task for ${agentConfig.name}: $e');
      
      final errorStr = e.toString().toLowerCase();
      String errorMessage = '⚠️ Agent failed: $e';
      
      if (errorStr.contains('429') || errorStr.contains('too many requests') || errorStr.contains('rate limit')) {
        errorMessage = '⚠️ Rate limit exceeded: $e\n\n💡 Tipp: Versuche einen anderen Provider oder ein anderes Modell zu wählen.\n\n🚦 Agent wurde automatisch pausiert, um wiederholte Fehler zu vermeiden.';
        
        // Auto-pause the custom agent
        final agentsList = List<CustomAgentConfig>.from(config.customAgents);
        final index = agentsList.indexWhere((a) => a.id == agentConfig.id);
        if (index != -1) {
          agentsList[index] = agentConfig.copyWith(enabled: false);
          // Fire and forget save so we don't block
          unawaited(saveCustomAgents(agentsList));
          _log.info('Auto-paused custom agent ${agentConfig.name} due to rate limits.');
        }
      }

      if (taskManager != null && kanbanTask != null) {
        await taskManager!.moveTask(kanbanTask.id, TaskStatus.review);
        await taskManager!.addComment(
          kanbanTask.id,
          authorId: 'system',
          authorName: 'Ghost System',
          content: 'Ausführung fehlgeschlagen: $errorMessage',
        );
      }

      try {
        final sessionId = 'cron_${agentConfig.id}';
        await sessionManager.addMessage(
          sessionId: sessionId,
          role: 'error',
          content: errorMessage,
          metadata: {
            'is_error': true,
          },
        );
        
        final session = sessionManager.getSession(sessionId);
        if (onSessionUpdated != null && session != null && session.history.isNotEmpty) {
          onSessionUpdated!(sessionId, session.history.last);
        }
      } catch (innerErr) {
        _log.severe('Failed to log cron error to session: $innerErr');
      }
    }
  }

  /// Updates the config and refreshes the system prompts of all managed agents.
  Future<void> updateConfig(GhostConfig newConfig) async {
    config = newConfig;

    // 1. Refresh default agent provider
    defaultAgent.provider = await ProviderFactory.create(
      model: config.agent.model,
      provider: config.agent.provider,
      storage: storage,
    );

    String defaultDesignSystemContent = '';
    if (config.agent.designSystem.isNotEmpty) {
      final ds = await designSystemManager.getDesignSystem(config.agent.designSystem);
      defaultDesignSystemContent = ds?.content ?? '';
    }

    final resolvedWs = workspaceManager.resolveActiveWorkspacePath(config);
    final allInstalledSlugs =
        (await skillManager.loadSkills()).map((s) => s.slug).toList();
    defaultAgent.workspaceDir = resolvedWs;
    workspaceDir = defaultAgent.workspaceDir;
    defaultAgent.skills = config.agent.resolveAllowedSkills(allInstalledSlugs);
    defaultAgent.systemPrompt = config.buildSystemPrompt(
      workspaceDir: workspaceDir,
      designSystemContent: defaultDesignSystemContent,
    );
    defaultAgent.browserHeadless = config.tools.browserHeadless;
    defaultAgent.security = config.security;
    defaultAgent.userConfig = config.user;
    codingRuntime.updateConfig(config, workspaceDir: workspaceDir);
    pluginManager.updateDisabledPlugins(config.plugins.disabled);
    unawaited(pluginManager.listPlugins());
    hookRunner.enabled = config.plugins.hooksEnabled;
    hookRunner.trustedWorkspaceHooks = config.plugins.trustedWorkspaceHooks;
    rulesLoader.enabled = config.plugins.loadWorkspaceRules;
    defaultAgent.autonomousPayments = config.billing.autonomous;
    defaultAgent.thinkingMode = config.agent.thinkingMode;

    // 1.5 Update System-1 Middleware state
    if (config.security.system1Middleware) {
      unawaited(System1Service.instance.start());
    } else {
      unawaited(System1Service.instance.stop());
    }

    // 2. Refresh memory engine config
    memoryEngine.config = config.memory;
    await memoryEngine.initialize(
      agentModel: config.agent.model,
      agentProvider: config.agent.provider,
    );
    ragMemoryEngine.updateConfig(config.memory);
    await ragMemoryEngine.initialize();
    ontologyStoreService.updateConfig(config.memory);
    await ontologyStoreService.initialize(sharedStore: ragMemoryEngine.store);
    await ontologyStoreService.syncUserProfile(config.user);
    if (config.memory.ragEnabled && config.memory.workspaceRagEnabled) {
      unawaited(ragMemoryEngine.syncWorkspaceRag(workspaceDir));
    }

    // 3. Refresh custom agents (prompts & providers)
    for (final agentConfig in config.customAgents) {
      final agent = _customAgents[agentConfig.id];
      if (agent != null) {
        // Refresh provider for custom agent as well
        agent.provider = await ProviderFactory.create(
          model: agentConfig.model ?? config.agent.model,
          provider: agentConfig.provider,
          storage: storage,
        );

        String dsContent = '';
        if (agentConfig.designSystem.isNotEmpty) {
          final ds = await designSystemManager.getDesignSystem(agentConfig.designSystem);
          dsContent = ds?.content ?? '';
        }

        final finalPrompt = config.buildSystemPrompt(
          workspaceDir: workspaceDir,
          designSystemContent: dsContent,
        );

        agent.workspaceDir = workspaceDir;
        agent.skills = agentConfig.resolveAllowedSkills(allInstalledSlugs);
        agent.systemPrompt = agentConfig.systemPrompt.isNotEmpty
            ? '${agentConfig.systemPrompt}\n\n$finalPrompt'
            : finalPrompt;
        agent.browserHeadless = config.tools.browserHeadless;
        agent.shouldSendChatHistory = agentConfig.shouldSendChatHistory;
        agent.security = config.security;
        agent.userConfig = config.user;
        agent.autonomousPayments = config.billing.autonomous;
        agent.thinkingMode = agentConfig.thinkingMode;
      }
    }
    await syncOntologySkillsAndPermissions();
    _log.info('Updated config, providers, and system prompts for all agents');
  }

  /// Lightweight workspace switch that updates [workspaceDir] and rebuilds
  /// system prompts for default and custom agents without reinitializing LLM
  /// providers or ObjectBox stores.
  Future<void> updateActiveWorkspace(
    GhostConfig newConfig, {
    String? resolvedWorkspacePath,
  }) async {
    config = newConfig;
    final resolvedWs = resolvedWorkspacePath ??
        workspaceManager.resolveActiveWorkspacePath(config);

    workspaceDir = resolvedWs;
    defaultAgent.workspaceDir = resolvedWs;

    String defaultDesignSystemContent = '';
    if (config.agent.designSystem.isNotEmpty) {
      final ds = await designSystemManager.getDesignSystem(config.agent.designSystem);
      defaultDesignSystemContent = ds?.content ?? '';
    }
    defaultAgent.systemPrompt = config.buildSystemPrompt(
      workspaceDir: resolvedWs,
      designSystemContent: defaultDesignSystemContent,
    );

    for (final agentConfig in config.customAgents) {
      final agent = _customAgents[agentConfig.id];
      if (agent == null) continue;
      String dsContent = '';
      if (agentConfig.designSystem.isNotEmpty) {
        final ds = await designSystemManager.getDesignSystem(agentConfig.designSystem);
        dsContent = ds?.content ?? '';
      }
      final finalPrompt = config.buildSystemPrompt(
        workspaceDir: resolvedWs,
        designSystemContent: dsContent,
      );
      agent.workspaceDir = resolvedWs;
      agent.systemPrompt = agentConfig.systemPrompt.isNotEmpty
          ? '${agentConfig.systemPrompt}\n\n$finalPrompt'
          : finalPrompt;
    }

    if (config.memory.ragEnabled && config.memory.workspaceRagEnabled) {
      unawaited(ragMemoryEngine.syncWorkspaceRag(workspaceDir));
    }
    _log.info('Switched active workspace to: $workspaceDir');
  }
  
  /// Persist custom agents to secure storage and ghost.json
  Future<void> saveCustomAgents(List<CustomAgentConfig> agents) async {
    final jsonList = agents.map((a) => a.toJson()).toList();
    await storage.set('custom_agents_config', jsonEncode(jsonList));
    
    if (configPath != null) {
      final currentConfig = await loadConfig(configPath!);
      await saveConfig(currentConfig.copyWith(customAgents: agents), configPath!);
    }
    
    // Refresh local config and reload crons
    config = config.copyWith(customAgents: agents);
    await reloadCustomAgents(agents);
    await syncOntologySkillsAndPermissions();
    
    notifyConfigChanged();
  }

  /// Get all managed agents (default + custom)
  List<Agent> get agents => [defaultAgent, ..._customAgents.values];

  /// Get a specific agent, or the default one
  Agent getAgent(String? agentId) {
    if (agentId == null || agentId == 'default-agent') {
      return defaultAgent;
    }
    return _customAgents[agentId] ?? defaultAgent;
  }

  Future<void> shutdown() async {
    await _skillsSubscription?.cancel();
    await _skillInstalledSubscription?.cancel();
    await _skillDeletedSubscription?.cancel();
    skillManager.dispose();
    for (final task in _cronTasks.values) {
      await task.cancel();
    }
    await _cron.close();
    await codingRuntime.dispose();
    await memoryEngine.close();
    await ontologyStoreService.close();
    await ragMemoryEngine.close();
  }

  /// Stop processing for a session.
  void stop(String sessionId) {
    defaultAgent.stop(sessionId);
    for (final agent in _customAgents.values) {
      agent.stop(sessionId);
    }
  }

  /// Returns `true` when [session] should be auto-titled after a user turn.
  bool shouldAutoTitleSession(Session session) {
    if (session.isTitleManual) return false;
    final hasUserTurn = session.history.any(
      (m) =>
          m.role == 'user' &&
          m.isVisible &&
          m.content.trim().isNotEmpty &&
          m.content.trim() != '__HITL_DECLINED__',
    );
    if (!hasUserTurn) return false;
    return SessionTitleGenerator.isGenericSessionTitle(session, config: config);
  }

  /// Automatically generate a concise, meaningful title (4-6 words max) for a
  /// session after the first user turn, unless manually renamed.
  Future<void> autoRenameSession(
    Session session,
    Agent agent, {
    bool forceCronOverwrite = false,
  }) async {
    if (session.isTitleManual) return;
    if (!forceCronOverwrite &&
        !SessionTitleGenerator.isGenericSessionTitle(session, config: config)) {
      return;
    }
    if (!_renamingSessionIds.add(session.id)) return;

    final lang = config.user.language.split('_').first.toLowerCase();
    final firstUserMsg = session.history
        .where(
          (m) =>
              m.role == 'user' &&
              m.isVisible &&
              m.content.trim().isNotEmpty &&
              m.content.trim() != '__HITL_DECLINED__',
        )
        .firstOrNull;
    if (firstUserMsg == null) {
      _renamingSessionIds.remove(session.id);
      return;
    }
    final rawPrompt = firstUserMsg.content.trim();

    try {
      _log.info('Auto-renaming session ${session.id}...');

      // Fast deterministic path for bare slash commands (e.g. /review) and short greetings
      final immediateTitle = SessionTitleGenerator.tryImmediateTitle(
        rawPrompt,
        language: lang,
      );
      if (immediateTitle != null) {
        await _applyAutoSessionTitle(
          session,
          immediateTitle,
          forceCronOverwrite: forceCronOverwrite,
        );
        return;
      }

      // Resolve the session-specific provider only if it differs from agent.provider
      AIModelProvider activeProvider = agent.provider;
      final wantsDifferentModel = session.model != null &&
          session.model!.isNotEmpty &&
          session.model != agent.provider.modelId;
      final wantsDifferentProvider = session.provider != null &&
          session.provider!.isNotEmpty &&
          session.provider != agent.provider.providerId;
      if (wantsDifferentModel || wantsDifferentProvider) {
        activeProvider = await ProviderFactory.create(
          model: session.model ?? agent.provider.modelId,
          provider: session.provider ?? agent.provider.providerId,
          storage: agent.storage,
        );
      }

      final parsedCommand = SlashCommandParser.parse(rawPrompt);
      final topicText =
          parsedCommand != null ? parsedCommand.argument : rawPrompt;
      final prompts = {
        'de': {
          'system': parsedCommand != null
              ? 'Du bist ein Assistent für ultrakurze Sitzungstitel. Antworte AUSSCHLIESSLICH auf Deutsch mit einem Kurztitel von 2 bis 4 Wörtern (ohne Präfix, ohne Anführungszeichen, ohne Satzzeichen).\nBeispiele:\n"Implementiere automatische Session-Titel" -> Automatische Session-Titel\n"Recherchiere aktuelle Flutter Benchmark-Studien" -> Flutter Benchmark-Studien'
              : 'Du bist ein Assistent für Sitzungstitel. Antworte AUSSCHLIESSLICH auf Deutsch mit einem präzisen Kurztitel von maximal 5 Wörtern (ohne Anführungszeichen, ohne Satzzeichen).\nBeispiele:\n"Wie ist das Wetter?" -> Wetterabfrage\n"Schreibe Python Code zum CSV-Parsing" -> Python CSV-Parsing',
          'user': parsedCommand != null
              ? 'Fasse das Thema dieses Auftrags in 2 bis 4 deutschen Wörtern zusammen. Antworte NUR mit dem Kurztitel.'
              : 'Erstelle einen sehr kurzen, prägnanten deutschen Titel (max. 5 Wörter) für dieses Gespräch. Antworte NUR mit dem Titel.',
        },
        'fr': {
          'system':
              'Vous êtes un assistant de titrage. Répondez EXCLUSIVEMENT en français (max. 5 mots, sans guillemets).\nExemples:\n"Quel temps fait-il ?" -> Météo\n"Écris du code Python" -> Programmation Python',
          'user':
              'Créez un titre très court en français (max. 5 mots). Répondez UNIQUEMENT avec le titre en FRANÇAIS.',
        },
        'es': {
          'system':
              'Eres un asistente de titulación. Responde EXCLUSIVAMENTE en español (máximo 5 palabras, sin comillas).\nEjemplos:\n"¿Cómo está el clima?" -> Consulta del clima\n"Escribe código Python" -> Programación Python',
          'user':
              'Crea un título muy corto en español (máximo 5 palabras). Responde SOLO con el título en ESPAÑOL.',
        },
        'en': {
          'system': parsedCommand != null
              ? 'You generate ultra-short session topics in English (2 to 4 words, no prefix, no quotes, no punctuation).\nExamples:\n"Implement automatic session titles" -> Automatic Session Titles\n"Research Flutter benchmark studies" -> Flutter Benchmark Studies'
              : 'You are a session titling assistant. Respond ONLY in English with a concise title (max 5 words, no quotes).\nExamples:\n"How is the weather?" -> Weather inquiry\n"Write Python code" -> Python programming',
          'user': parsedCommand != null
              ? 'Summarize this task topic in 2 to 4 English words. Respond ONLY with the short topic.'
              : 'Create a very short, descriptive title (max 5 words). Respond ONLY with the title in ENGLISH.',
        },
      };

      final selectedPrompt = prompts[lang] ?? prompts['en']!;
      final summaryPrompt = selectedPrompt['user']!;
      final titlingSystemPrompt = selectedPrompt['system']!;

      // Build clean input from first user prompt + optional first assistant response
      final firstAssistantMsg = session.history
          .where(
            (m) =>
                m.role == 'assistant' &&
                m.isVisible &&
                m.content.trim().isNotEmpty,
          )
          .firstOrNull;
      final messages = <Message>[
        Message(
          role: 'user',
          content: topicText.length > 350
              ? topicText.substring(0, 350)
              : topicText,
          timestamp: firstUserMsg.timestamp,
        ),
        if (firstAssistantMsg != null)
          Message(
            role: 'assistant',
            content: firstAssistantMsg.content.length > 250
                ? firstAssistantMsg.content.substring(0, 250)
                : firstAssistantMsg.content,
            timestamp: firstAssistantMsg.timestamp,
          ),
        Message(
          role: 'user',
          content: summaryPrompt,
          timestamp: DateTime.now(),
        ),
      ];

      final isReasoningProvider =
          activeProvider is OpenAIProvider && activeProvider.isReasoningModel;
      final response = await activeProvider
          .chat(
            messages: messages,
            systemPrompt: titlingSystemPrompt,
            maxTokens: isReasoningProvider ? 256 : 128,
          )
          .timeout(const Duration(seconds: 8));

      // Re-check manual rename lock after async LLM call
      if (session.isTitleManual) return;

      var title = SessionTitleGenerator.sanitizeGeneratedTitle(
        response.content,
        commandType: parsedCommand?.type,
        maxWords: 6,
      );

      if (title.isNotEmpty) {
        final probe = Session(
          id: session.id,
          agentId: session.agentId,
          agentName: session.agentName,
          channelType: session.channelType,
          peerId: session.peerId,
          title: title,
        );
        if (SessionTitleGenerator.isGenericSessionTitle(probe, config: config)) {
          title = '';
        }
      }

      if (title.isEmpty) {
        title = SessionTitleGenerator.buildFallbackTitle(
          rawPrompt,
          language: lang,
          maxWords: 6,
        );
      }

      await _applyAutoSessionTitle(
        session,
        title,
        forceCronOverwrite: forceCronOverwrite,
      );
    } catch (e) {
      _log.warning('Auto-rename failed for session ${session.id}: $e');

      try {
        if (session.isTitleManual) return;
        final fallbackTitle = SessionTitleGenerator.buildFallbackTitle(
          rawPrompt,
          language: lang,
          maxWords: 6,
        );
        if (fallbackTitle.isNotEmpty) {
          await _applyAutoSessionTitle(
            session,
            fallbackTitle,
            forceCronOverwrite: forceCronOverwrite,
          );
        }
      } catch (fallbackError) {
        _log.warning('Fallback auto-rename also failed: $fallbackError');
      }
    } finally {
      _renamingSessionIds.remove(session.id);
    }
  }

  Future<void> _applyAutoSessionTitle(
    Session session,
    String title, {
    bool forceCronOverwrite = false,
  }) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    if (session.isTitleManual) return;
    if (!forceCronOverwrite &&
        !SessionTitleGenerator.isGenericSessionTitle(session, config: config)) {
      return;
    }

    await sessionManager.addMessage(
      sessionId: session.id,
      role: 'system',
      content: 'session_rename',
      metadata: {
        'title': trimmed,
        'auto': true,
      },
    );

    if (session.isTitleManual) return;
    session.title = trimmed;
    _log.info('Session ${session.id} auto-titled: $trimmed');

    onSessionRenamed?.call(session.id, trimmed);
  }

  /// Clears the specified memory type and returns a summary map.
  Future<Map<String, dynamic>> clearMemory(String type) async {
    if (type == 'standard') {
      await memoryEngine.clear();
      return {'type': 'standard'};
    } else if (type == 'rag') {
      await ragMemoryEngine.clear();
      return {'type': 'rag'};
    } else if (type == 'ontology') {
      final beforeStats = ontologyStoreService.getStats();
      final beforePersonalNodes =
          ontologyStoreService.listNodes(category: 'personal').length;
      await ontologyStoreService.clear(reseedDefaults: true);
      await syncOntologySkillsAndPermissions();
      final afterStats = ontologyStoreService.getStats();
      return {
        'type': 'ontology',
        'clearedPersonalEdges': beforeStats.personalEdgeCount,
        'clearedPersonalNodes': beforePersonalNodes,
        'remainingGovernanceEdges': afterStats.governanceEdgeCount,
        'remainingRelations': afterStats.relationCount,
        'remainingNodes': afterStats.nodeCount,
        'remainingEdges': afterStats.edgeCount,
      };
    } else {
      _log.warning('Unknown memory type to clear: $type');
      return {'type': type};
    }
  }

  /// Synchronizes all installed skills, metadata, HITL policies, and per-agent
  /// `DARF_NUTZEN` permission edges into [ontologyStoreService].
  Future<void> syncOntologySkillsAndPermissions({
    List<({Skill skill, String markdownContent})>? preloadedEntries,
  }) async {
    if (!ontologyStoreService.isInitialized) return;

    final entries = preloadedEntries ?? await skillManager.loadSkillsWithContent();

    final skills = entries.map((e) => e.skill).toList();
    final shortDescriptions = <String, String>{
      for (final entry in entries)
        entry.skill.slug: SkillManager.extractShortDescription(
          entry.skill,
          entry.markdownContent,
        ),
    };
    final allSlugs = skills.map((s) => s.slug).toList();

    await ontologyStoreService.syncSkills(
      skills,
      shortDescriptions: shortDescriptions,
    );

    final defaultAllowed = config.agent.resolveAllowedSkills(allSlugs);
    await ontologyStoreService.syncAgentSkillPermissions(
      agentId: 'default-agent',
      agentName: config.identity.name,
      allowedSkillSlugs: defaultAllowed,
    );
    await ontologyStoreService.syncAgentCompetencies(
      agentId: 'default-agent',
      agentName: config.identity.name,
      explicitCompetencies: config.agent.competencies,
      notes: '${config.identity.vibe} ${config.identity.notes}'.trim(),
      totalInstalledSkills: allSlugs.length,
      languageCode: config.user.language,
    );
    defaultAgent.skills = defaultAllowed;

    final activeAgentIds = <String>{'default-agent'};
    for (final ca in config.customAgents) {
      activeAgentIds.add(ca.id);
      final allowed = ca.resolveAllowedSkills(allSlugs);
      await ontologyStoreService.syncAgentSkillPermissions(
        agentId: ca.id,
        agentName: ca.name,
        allowedSkillSlugs: allowed,
      );
      await ontologyStoreService.syncAgentCompetencies(
        agentId: ca.id,
        agentName: ca.name,
        explicitCompetencies: ca.competencies,
        systemPrompt: ca.systemPrompt,
        cronMessage: ca.cronMessage,
        totalInstalledSkills: allSlugs.length,
        languageCode: config.user.language,
      );
      final liveAgent = _customAgents[ca.id];
      if (liveAgent != null) {
        liveAgent.skills = allowed;
      }
    }

    await ontologyStoreService.pruneOrphanAgentNodes(activeAgentIds);

    // Coding infrastructure (endpoints, coding agents, MCP servers). Also runs
    // after a config restore so `ontology_backup.json` hot-restores keep them.
    await CodingOntologySeeder(ontology: ontologyStoreService)
        .ensureSeeded(config: config);
  }

  /// Runs a one-time, idempotent migration unlocking all installed skills for
  /// all existing agents (opt-out model). Persists the completion flag in both
  /// a dedicated Hive box (`ghost_migrations` in `stateDir`) and `SecureStorage`
  /// so subsequent manual opt-outs are never overwritten on restart.
  Future<void> _runSkillsOptOutMigrationIfNeeded(
    List<String> allInstalledSlugs,
  ) async {
    Box<dynamic>? migrationsBox;
    try {
      try {
        migrationsBox = Hive.isBoxOpen(_migrationsBoxName)
            ? Hive.box<dynamic>(_migrationsBoxName)
            : await Hive.openBox<dynamic>(_migrationsBoxName);
      } catch (_) {
        Hive.init(stateDir);
        migrationsBox = await Hive.openBox<dynamic>(_migrationsBoxName);
      }

      final hiveDone = migrationsBox.get(_skillsOptOutMigrationKey) == true;
      final vaultDone = await storage.get(_skillsOptOutMigrationKey) == 'true';

      if (hiveDone || vaultDone) {
        if (!hiveDone) {
          await migrationsBox.put(_skillsOptOutMigrationKey, true);
        }
        if (!vaultDone) {
          await storage.set(_skillsOptOutMigrationKey, 'true');
        }
        return;
      }

      _log.info(
        'Running one-time opt-out skills migration for default and '
        '${config.customAgents.length} custom agent(s)...',
      );

      final updatedDefaultAgent = config.agent.copyWith(
        disabledSkills: const [],
        skills: List<String>.from(allInstalledSlugs),
      );

      final updatedCustomAgents = config.customAgents
          .map(
            (ca) => ca.copyWith(
              disabledSkills: const [],
              skills: List<String>.from(allInstalledSlugs),
            ),
          )
          .toList();

      config = config.copyWith(
        agent: updatedDefaultAgent,
        customAgents: updatedCustomAgents,
      );

      await storage.set(
        'agent_config',
        jsonEncode(updatedDefaultAgent.toJson()),
      );
      await storage.set(
        'custom_agents_config',
        jsonEncode(updatedCustomAgents.map((a) => a.toJson()).toList()),
      );

      if (configPath != null) {
        try {
          await saveConfig(config, configPath!);
        } catch (e) {
          _log.warning('Could not persist migrated config to $configPath: $e');
        }
      }

      await migrationsBox.put(_skillsOptOutMigrationKey, true);
      await storage.set(_skillsOptOutMigrationKey, 'true');
      _log.info('One-time opt-out skills migration completed.');
    } catch (e, stack) {
      _log.severe('Opt-out skills migration failed: $e', e, stack);
    } finally {
      try {
        await migrationsBox?.close();
      } catch (_) {}
    }
  }

  /// Syncs a newly installed skill into the ontology and enables it for all
  /// agents that have not explicitly opted out of [slug].
  Future<void> _handleNewSkillInstalled(String slug) async {
    final allSlugs =
        (await skillManager.loadSkills()).map((s) => s.slug).toList();
    if (!allSlugs.contains(slug)) {
      allSlugs.add(slug);
    }

    var changed = false;
    var nextAgent = config.agent;
    if (!nextAgent.disabledSkills.contains(slug) &&
        !nextAgent.skills.contains(slug)) {
      nextAgent = nextAgent.copyWith(
        skills: nextAgent.resolveAllowedSkills(allSlugs),
      );
      changed = true;
    }

    final nextCustomAgents = <CustomAgentConfig>[];
    var customChanged = false;
    for (final ca in config.customAgents) {
      if (!ca.disabledSkills.contains(slug) && !ca.skills.contains(slug)) {
        nextCustomAgents.add(
          ca.copyWith(skills: ca.resolveAllowedSkills(allSlugs)),
        );
        customChanged = true;
        changed = true;
      } else {
        nextCustomAgents.add(ca);
      }
    }

    if (changed) {
      final newConfig = config.copyWith(
        agent: nextAgent,
        customAgents: nextCustomAgents,
      );

      if (configPath != null) {
        try {
          await saveConfig(newConfig, configPath!);
        } catch (e) {
          _log.severe('Failed to save config to $configPath: $e');
        }
      }
      try {
        await storage.set('agent_config', jsonEncode(nextAgent.toJson()));
        if (customChanged) {
          await storage.set(
            'custom_agents_config',
            jsonEncode(nextCustomAgents.map((a) => a.toJson()).toList()),
          );
        }
      } catch (e) {
        _log.severe('Failed to save agent configs to secure storage: $e');
      }

      await updateConfig(newConfig);
      notifyConfigChanged();
    } else {
      await syncOntologySkillsAndPermissions();
    }
  }

  // (Deleted _resolveDesignSystem since it is now in DesignSystemManager)

  /// Stops an active execution for [sessionId] across default and custom agents.
  void stopSessionRun(String sessionId) {
    try {
      defaultAgent.stop(sessionId);
    } catch (_) {
      // defaultAgent might not be initialized in lightweight unit tests
    }
    for (final agent in _customAgents.values) {
      agent.stop(sessionId);
    }
    activeRunTracker.markCancelledBySession(sessionId);
  }

  /// Clean up subscriptions and release background processes.
  void dispose() {
    _skillsSubscription?.cancel();
    _skillInstalledSubscription?.cancel();
    _skillDeletedSubscription?.cancel();
    pluginManager.dispose();
    _configChangedController.close();
    activeRunTracker.dispose();
    System1Service.instance.dispose();
    ProviderHttpPool.close();
  }
}
