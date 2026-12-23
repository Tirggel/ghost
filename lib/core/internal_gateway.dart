import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import '../engine.dart';
import 'package:hive_ce/hive.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'platform_storage.dart';
import 'secure_storage_impl.dart';
import 'migration_service.dart';

final _log = Logger('Ghost.InternalGateway');

class InternalGatewayManager {
  factory InternalGatewayManager() => _instance;
  InternalGatewayManager._internal();
  static final InternalGatewayManager _instance =
      InternalGatewayManager._internal();

  AgentManager? _agentManager;
  GatewayServer? _server;
  TaskOrchestrator? _orchestrator;
  SwarmManager? _swarmManager;
  SwarmRouter? _swarmRouter;
  AutomationManager? _automationManager;
  StreamSubscription<TaskEvent>? _taskSubscription;
  EmailManager? _emailManager;
  EmailPoller? _emailPoller;
  bool _isRunning = false;

  bool get isRunning => _isRunning;
  int? get port => _server?.port;

  static const _enabledKey = 'internal_gateway_enabled';

  Future<void> initialize() async {
    // 1. Run migration first
    final migration = MigrationService();
    await migration.run();
  }

  Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_enabledKey) ?? true; // Default to enabled
  }

  Future<void> setEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, enabled);

    if (enabled && !_isRunning) {
      await start();
    } else if (!enabled && _isRunning) {
      await stop();
    }
  }

  Future<void> start() async {
    if (_isRunning) return;

    try {
      final stateDir = await PlatformStorage.getGhostDir();
      final configPath = await PlatformStorage.getConfigPath();

      _log.info('Starting internal gateway...');
      _log.info('State Dir: $stateDir');
      _log.info('Config Path: $configPath');

      // 1. Initialize Storage
      final storage = FlutterSecureStorageImpl();
      Hive.init(stateDir);
      _emailManager = EmailManager(secureStorage: storage, stateDir: stateDir);
      await _emailManager!.init();

      // 2. Load Config (Merge JSON with Vault)
      final configFile = File(configPath);
      final isFreshStart = !await configFile.exists();
      var config = await loadConfig(configPath);

      // Load overrides from Vault
      final userJson = await storage.get('user_config');
      if (userJson != null) {
        config = config.copyWith(
          user: UserConfig.fromJson(
            jsonDecode(userJson) as Map<String, dynamic>,
          ),
        );
      }

      final identityJson = await storage.get('identity_config');
      if (identityJson != null) {
        config = config.copyWith(
          identity: IdentityConfig.fromJson(
            jsonDecode(identityJson) as Map<String, dynamic>,
          ),
        );
      }

      final agentJson = await storage.get('agent_config');
      if (agentJson != null) {
        config = config.copyWith(
          agent: AgentConfig.fromJson(
            jsonDecode(agentJson) as Map<String, dynamic>,
          ),
        );
      }

      final channelsJson = await storage.get('channels_config');
      if (channelsJson != null) {
        config = config.copyWith(
          channels: ChannelsConfig.fromJson(
            jsonDecode(channelsJson) as Map<String, dynamic>,
          ),
        );
      }

      final customAgentsJson = await storage.get('custom_agents_config');
      if (customAgentsJson != null) {
        final List<dynamic> list =
            jsonDecode(customAgentsJson) as List<dynamic>;
        config = config.copyWith(
          customAgents: list
              .map((e) => CustomAgentConfig.fromJson(e as Map<String, dynamic>))
              .toList(),
        );
      }

      final toolsJson = await storage.get('tools_config');
      if (toolsJson != null) {
        config = config.copyWith(
          tools: ToolsConfig.fromJson(
            jsonDecode(toolsJson) as Map<String, dynamic>,
          ),
        );
      }

      final billingJson = await storage.get('billing_config');
      if (billingJson != null) {
        config = config.copyWith(
          billing: BillingConfig.fromJson(
            jsonDecode(billingJson) as Map<String, dynamic>,
          ),
        );
      }

      final integrationsJson = await storage.get('integrations_config');
      if (integrationsJson != null) {
        config = config.copyWith(
          integrations: IntegrationsConfig.fromJson(
            jsonDecode(integrationsJson) as Map<String, dynamic>,
          ),
        );
      }

      final memoryJson = await storage.get('memory_config');
      if (memoryJson != null) {
        config = config.copyWith(
          memory: MemoryConfig.fromJson(
            jsonDecode(memoryJson) as Map<String, dynamic>,
          ),
        );
      }

      final sessionJson = await storage.get('session_config');
      if (sessionJson != null) {
        config = config.copyWith(
          session: SessionConfig.fromJson(
            jsonDecode(sessionJson) as Map<String, dynamic>,
          ),
        );
      }

      // 3. Auto-provision token and handle fresh start (Monolith UX)
      if (isFreshStart || config.gateway.auth.tokenHash == null) {
        _log.info(
          'Detected fresh start or missing auth — ensuring clean slate...',
        );

        if (isFreshStart) {
          // If ghost.json was deleted, wipe the vault completely to guarantee
          // a true clean-slate start with no leftover keys or profiles.
          await storage.deleteVault();
          _log.info('Cleared vault for fresh start.');
        }

        final tokenData = GatewayAuth.generateAuthToken();

        config = config.copyWith(
          gateway: config.gateway.copyWith(
            auth: config.gateway.auth.copyWith(
              tokenHash: tokenData.hash,
              mode: AuthMode.token,
            ),
          ),
        );

        // Save back to file
        await saveConfig(config, configPath);

        // Sync raw token to secure storage so UI can find it
        await storage.set('auth_token', tokenData.raw);
        // Also sync as client_token so /client-token endpoint returns it
        await storage.set('client_token', tokenData.raw);
        _log.info('Fresh auth token generated and synced to vault.');
      } else {
        // Existing config (e.g. after a backup restore): ensure client_token
        // is in sync with auth_token so the /client-token endpoint always
        // returns the correct token without requiring manual input.
        final existingToken = await storage.get('auth_token');
        if (existingToken != null && existingToken.isNotEmpty) {
          await storage.set('client_token', existingToken);
          _log.info('Synced existing auth_token to client_token after start.');
        } else if (config.gateway.auth.mode == AuthMode.token) {
          // e.g. config restored without vault — provision a local token so UI isn't locked out.
          final tokenData = GatewayAuth.generateAuthToken();
          config = config.copyWith(
            gateway: config.gateway.copyWith(
              auth: config.gateway.auth.copyWith(tokenHash: tokenData.hash),
            ),
          );
          await saveConfig(config, configPath);
          await storage.set('auth_token', tokenData.raw);
          await storage.set('client_token', tokenData.raw);
          _log.info('Provisioned fresh local auth_token for restored config.');
        }
      }

      // 4. Setup Session Key
      final tokenHash = config.gateway.auth.tokenHash;
      final passwordHash = config.gateway.auth.passwordHash;
      final seedString =
          tokenHash ?? passwordHash ?? 'ghost-default-session-key';
      final sessionKey = Uint8List.fromList(
        sha256.convert(utf8.encode(seedString)).bytes,
      );

      // 4. Initialize Core Components
      final sessionStore = SessionStore(
        encryptionKey: sessionKey,
        stateDir: stateDir,
      );
      final sessionManager = SessionManager(store: sessionStore);
      await sessionManager.loadAll();

      final toolRegistry = ToolRegistry(
        profile: config.tools.profile,
        allow: config.tools.allow,
        deny: config.tools.deny,
      );

      // Register tools (Replicating bin/ghost.dart registration)
      SearchTools.registerAll(toolRegistry);
      SessionTools.registerAll(
        toolRegistry,
        sessionStore,
        sessionManager: sessionManager,
      );
      ExecTools.registerAll(toolRegistry, storage);
      FileSystemTools.registerAll(toolRegistry);
      GithubTools.registerAll(toolRegistry);
      GoogleWorkspaceTools.registerAll(toolRegistry, storage);
      MicrosoftGraphTools.registerAll(toolRegistry, storage);
      VaultTools.registerAll(toolRegistry, storage);

      // Browser tools might be disabled on some platforms (e.g. mobile)
      if (!kIsWeb && (p.extension(Platform.resolvedExecutable) != '.js')) {
        BrowserTools.registerAll(toolRegistry);
      }

      // Kanban Task Manager
      final taskStore = TaskStore(stateDir: stateDir);
      final taskManager = TaskManager(store: taskStore);
      await taskManager.initialize();

      // 5. Initialize Agent Manager & Workspace
      if (!kIsWeb &&
          (Platform.isWindows ||
              Platform.isMacOS ||
              Platform.isIOS ||
              Platform.isAndroid ||
              Platform.isLinux)) {
        try {
          final downloadsPath = await PlatformStorage.getDownloadsDir();
          Env.setPlatformDownloadsDir(downloadsPath);
        } catch (_) {}
      }
      if (Env.workspaceDir == null || Env.workspaceDir!.trim().isEmpty) {
        if (!kIsWeb &&
            (Platform.isWindows ||
                Platform.isMacOS ||
                Platform.isIOS ||
                Platform.isAndroid)) {
          try {
            final docDir = await getApplicationDocumentsDirectory();
            final docPath = p.canonicalize(docDir.path);
            final homePath = p.canonicalize(Env.homeDir);
            if (docPath.isNotEmpty &&
                docPath != homePath &&
                docPath != p.rootPrefix(docPath)) {
              Env.setPlatformDocumentsDir(docPath);
            }
          } catch (e) {
            _log.fine(
              'Could not resolve OS documents directory via path_provider: $e',
            );
          }
        }
      }
      final workspaceManager = WorkspaceManager(stateDir: stateDir);
      config = workspaceManager.migrateLegacyWorkspaceIfNeeded(config);
      final resolvedWorkspaceDir =
          workspaceManager.resolveActiveWorkspacePath(config);

      _agentManager = AgentManager(
        config: config,
        sessionManager: sessionManager,
        toolRegistry: toolRegistry,
        storage: storage,
        workspaceDir: resolvedWorkspaceDir,
        stateDir: stateDir,
        configPath: configPath,
        taskManager: taskManager,
      );

      // Orchestrator & Swarm Manager (created before AcpServer so ACP inherits
      // full ontology routing and /swarm capabilities)
      _orchestrator = TaskOrchestrator(
        taskManager: taskManager,
        agentManager: _agentManager!,
      );
      _orchestrator!.initialize();

      _swarmManager = SwarmManager(
        agentManager: _agentManager!,
        orchestrator: _orchestrator,
      );
      unawaited(_swarmManager!.initialize());

      // Setup ACP (Agent Client Protocol) for Antigravity & Zed
      final contextProvider = AcpContextProvider(
        ragEngine: _agentManager!.memorySystem.rag,
        ontologyStore: _agentManager!.ontologyStoreService,
      );
      final acpServer = AcpServer(
        agentManager: _agentManager!,
        taskManager: taskManager,
        orchestrator: _orchestrator,
        swarmManager: _swarmManager,
        contextProvider: contextProvider,
      );

      // 6. Initialize Server
      _server = GatewayServer(
        config: config.gateway,
        stateDir: stateDir,
        storage: storage,
        acpServer: acpServer,
        onRestart: () async {
          _log.info('Full system restart triggered via Gateway RPC...');
          await stop();
          await Future<void>.delayed(const Duration(milliseconds: 1000));
          await start();
        },
      );

      MemoryTools.registerAll(toolRegistry, _agentManager!.memorySystem);
      OntologyTools.registerAll(
        toolRegistry,
        _agentManager!.ontologyStoreService,
      );
      SkillsTools.registerAll(
        toolRegistry,
        _agentManager!.skillManager,
        ontology: _agentManager!.ontologyStoreService,
      );
      CodingTools.registerAll(toolRegistry, _agentManager!.codingRuntime);
      GenerativeUiTools.registerAll(
        toolRegistry,
        codingRuntime: _agentManager!.codingRuntime,
      );
      SwarmTools.registerAll(toolRegistry, _swarmManager!);
      BillingTools.registerAll(toolRegistry, storage, _agentManager!);
      BlockchainTools.registerAll(toolRegistry, storage, _agentManager!);
      BinanceTools.registerAll(toolRegistry, storage);

      // Antigravity Kanban Bridge (Phase 3)
      final automationStore = AutomationStore(stateDir: stateDir);
      _automationManager = AutomationManager(
        store: automationStore,
        agentManager: _agentManager!,
        sessionManager: sessionManager,
        orchestrator: _orchestrator,
        onChanged: (automationId, action) {
          _server?.broadcast('automations.changed', {
            if (automationId != null) 'automationId': automationId,
            'action': action,
          });
        },
        onRunUpdated: (automationId, run) {
          _server?.broadcast('automations.run_updated', {
            'automationId': automationId,
            'run': run.toJson(),
          });
        },
        onSessionDeleted: (sessionId) {
          _server?.broadcast('agent.session_deleted', {
            'sessionId': sessionId,
          });
        },
      );

      AgentsTools.registerAll(
        toolRegistry,
        _agentManager!,
        automationManager: _automationManager,
      );
      AutomationTools.registerAll(toolRegistry, _automationManager!);
      KanbanTools.registerAll(toolRegistry, taskManager, orchestrator: _orchestrator);

      AntigravityKanbanBridge(
        taskManager: taskManager,
        orchestrator: _orchestrator!,
      );

      // 6. Wire up events
      _agentManager!.onSessionUpdated = (sessionId, message) {
        _server?.broadcast('agent.response', {
          'sessionId': sessionId,
          'message': message.toJson(),
        });
      };
      _agentManager!.onSessionStream = (sessionId, chunk) {
        _server?.broadcast('agent.stream', {
          'sessionId': sessionId,
          'chunk': chunk,
        });
      };
      _agentManager!.onSessionActivity = (sessionId, activity) {
        _server?.broadcast('agent.activity', {
          'sessionId': sessionId,
          'activity': activity,
        });
      };

      _agentManager!.skillManager.onSkillsChanged.listen((_) {
        _server?.broadcast('skills.changed');
      });

      _agentManager!.onConfigChanged.listen((_) {
        _server?.broadcast('config.changed');
      });

      // 7. Routers
      _swarmRouter = SwarmRouter(
        gateway: _server!,
        swarmManager: _swarmManager!,
      )..register();

      PluginRouter(
        gateway: _server!,
        agentManager: _agentManager!,
        pluginManager: _agentManager!.pluginManager,
        configPath: configPath,
      ).register();

      AgentRouter(
        agentManager: _agentManager!,
        gateway: _server!,
        sessionManager: sessionManager,
        orchestrator: _orchestrator,
        swarmManager: _swarmManager,
      ).register();

      final channelManager = ChannelManager(
        agentManager: _agentManager!,
        sessionManager: sessionManager,
        storage: storage,
        configPath: configPath,
        gateway: _server!,
      );
      _agentManager!.channelManager = channelManager;

      final securityBridge = ChannelSecurityBridge(
        agentManager: _agentManager!,
        sessionManager: sessionManager,
        channelManager: channelManager,
        gateway: _server!,
      );
      channelManager.securityBridge = securityBridge;
      _agentManager!.attachSecurityBridge(securityBridge);

      ConfigRouter(
        gateway: _server!,
        storage: storage,
        configPath: configPath,
        agentManager: _agentManager!,
        channelManager: channelManager,
        automationManager: _automationManager,
        onBeforeSystemWipe: () async {
          _emailPoller?.stop();
          await _emailManager?.close();
        },
      ).register();

      WorkspaceRouter(
        gateway: _server!,
        configPath: configPath,
        agentManager: _agentManager!,
        storage: storage,
      ).register();

      CodingRpcRouter(
        gateway: _server!,
        runtime: _agentManager!.codingRuntime,
        onSaveEnabledPluginMcpServers: (enabledServers) async {
          final nextConfig = _agentManager!.config.copyWith(
            plugins: _agentManager!.config.plugins.copyWith(
              enabledMcpServers: enabledServers,
            ),
          );
          await saveConfig(nextConfig, configPath);
          await _agentManager!.updateConfig(nextConfig);
        },
      ).register();

      AutomationRouter(
        gateway: _server!,
        automationManager: _automationManager!,
      ).register();

      KanbanRouter(
        gateway: _server!,
        taskManager: taskManager,
        orchestrator: _orchestrator,
      ).register();
      _taskSubscription?.cancel();
      _taskSubscription = taskManager.onTaskChanged.listen((_) {
        _server?.broadcast('kanban.changed');
      });
      EmailRouter(
        gateway: _server!,
        emailManager: _emailManager!,
        agentManager: _agentManager!,
      ).register();

      // 8. Start
      await _server!.start();
      unawaited(
        _agentManager!.initialize().then((_) async {
          await _automationManager?.initialize();
        }),
      );
      unawaited(channelManager.initialize()); // Start enabled channels

      _emailPoller = EmailPoller(
        emailManager: _emailManager!,
        agentManager: _agentManager!,
        onEmailChanged: (accountId) {
          _server?.broadcast('email.changed', {'accountId': accountId});
        },
      );
      _emailPoller!.start();

      _isRunning = true;
      _log.info('Internal gateway started on ws://localhost:${_server!.port}');
    } catch (e, stack) {
      _log.severe('Failed to start internal gateway: $e', e, stack);
      _isRunning = false;
      rethrow;
    }
  }

  Future<void> stop() async {
    if (!_isRunning) return;

    _log.info('Stopping internal gateway...');
    try {
      _emailPoller?.stop();
      await _emailManager?.close();
      _emailPoller = null;
      _emailManager = null;

      await _taskSubscription?.cancel();
      _taskSubscription = null;
      await _automationManager?.shutdown();
      _automationManager = null;
      _swarmRouter?.dispose();
      _swarmRouter = null;
      _swarmManager?.dispose();
      _swarmManager = null;
      _orchestrator?.dispose();
      _orchestrator = null;

      await _server?.stop();
      await _agentManager?.shutdown();
      _server = null;
      _agentManager = null;
      _isRunning = false;
      _log.info('Internal gateway stopped.');
    } catch (e) {
      _log.severe('Error stopping internal gateway: $e');
    }
  }
}
