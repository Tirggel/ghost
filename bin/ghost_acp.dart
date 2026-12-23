#!/usr/bin/env dart
// Ghost — Standalone ACP (Agent Client Protocol) Entrypoint.
// Can be spawned by Google Antigravity CLI (agy), Zed, and IDEs as a subprocess.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:hive_ce/hive.dart';
import 'package:logging/logging.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_web_socket/shelf_web_socket.dart';

import 'package:ghost/engine.dart';

Future<void> main(List<String> arguments) async {
  // Direct all logs to stderr so stdout remains strictly valid JSON-RPC
  Logger.root.level = Level.INFO;
  Logger.root.onRecord.listen((record) {
    stderr.writeln('[${record.level.name}] ${record.loggerName}: ${record.message}');
  });

  final parser = AcpCliOptions.buildArgParser();
  late final AcpCliOptions options;
  try {
    options = AcpCliOptions.parse(arguments);
  } on FormatException catch (e) {
    stderr.writeln('Argument error: ${e.message}');
    stderr.writeln(parser.usage);
    exit(64);
  }

  if (options.showHelp) {
    stderr.writeln('Ghost ACP Server (Agent Client Protocol for Antigravity & Zed)');
    stderr.writeln(parser.usage);
    exit(0);
  }

  final workspace = options.workspaceDir;
  final stateDir = options.stateDir;
  final configPath = options.configPath;

  stderr.writeln(
    'Initializing Ghost ACP engine in: $workspace '
    '(StateDir: $stateDir, Isolated: ${options.isIsolated}, '
    'Guardrails: ${options.guardrailMode.name})...',
  );

  // 1. Resolve State Dir & Storage
  await Directory(stateDir).create(recursive: true);
  Hive.init(stateDir);

  // 2. Load Config (shared ~/.ghost/ghost.json by default, or --isolated / --state-dir)
  var config = await loadConfig(configPath);

  // 3. Setup Session Key & Multi-Provider Vault Storage (Hive + Env fallback)
  final seedString =
      config.gateway.auth.tokenHash ??
      config.gateway.auth.passwordHash ??
      'ghost-default-session-key';
  final sessionKey =
      Uint8List.fromList(sha256.convert(utf8.encode(seedString)).bytes);
  final storage = await CliSecureStorage.openSafe(encryptionKey: sessionKey);

  // Merge optional vault section overrides if present
  config = await AcpCliOptions.mergeVaultOverrides(config, storage);

  // 4. Setup Session Manager
  final sessionStore = SessionStore(encryptionKey: sessionKey);
  final sessionManager = SessionManager(store: sessionStore);
  await sessionManager.loadAll();

  // 5. Setup Tool Registry (full engine parity)
  final toolRegistry = ToolRegistry(
    profile: config.tools.profile,
    allow: config.tools.allow,
    deny: config.tools.deny,
  );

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
  if (options.enableBrowser) {
    BrowserTools.registerAll(toolRegistry);
  }

  // 6. Setup Task Manager
  final taskStore = TaskStore(stateDir: stateDir);
  final taskManager = TaskManager(store: taskStore);
  await taskManager.initialize();

  // 7. Setup WorkspaceManager & Agent Manager
  final workspaceManager = WorkspaceManager(
    stateDir: stateDir,
  );
  config = workspaceManager.migrateLegacyWorkspaceIfNeeded(config);

  final agentManager = AgentManager(
    config: config,
    sessionManager: sessionManager,
    toolRegistry: toolRegistry,
    storage: storage,
    workspaceDir: workspace,
    stateDir: stateDir,
    configPath: configPath,
    taskManager: taskManager,
  );
  await agentManager.initialize();

  // Register Memory, Ontology, Progressive-Disclosure Skill & Financial tools
  MemoryTools.registerAll(toolRegistry, agentManager.memorySystem);
  OntologyTools.registerAll(toolRegistry, agentManager.ontologyStoreService);
  CodingTools.registerAll(toolRegistry, agentManager.codingRuntime);
  GenerativeUiTools.registerAll(
    toolRegistry,
    codingRuntime: agentManager.codingRuntime,
  );
  SkillsTools.registerAll(
    toolRegistry,
    agentManager.skillManager,
    ontology: agentManager.ontologyStoreService,
  );
  BillingTools.registerAll(toolRegistry, storage, agentManager);
  BlockchainTools.registerAll(toolRegistry, storage, agentManager);
  BinanceTools.registerAll(toolRegistry, storage);

  // 8. Setup Orchestrator, Kanban Bridge, Swarm & Automations
  final orchestrator = TaskOrchestrator(
    taskManager: taskManager,
    agentManager: agentManager,
  )..initialize();

  AntigravityKanbanBridge(
    taskManager: taskManager,
    orchestrator: orchestrator,
  );

  final swarmManager = SwarmManager(
    agentManager: agentManager,
    orchestrator: orchestrator,
  );
  await swarmManager.initialize();
  SwarmTools.registerAll(toolRegistry, swarmManager);

  AutomationManager? automationManager;
  if (options.enableAutomations) {
    final automationStore = AutomationStore(stateDir: stateDir);
    automationManager = AutomationManager(
      store: automationStore,
      agentManager: agentManager,
      sessionManager: sessionManager,
      orchestrator: orchestrator,
    );
    await automationManager.initialize();
    AutomationTools.registerAll(toolRegistry, automationManager);
  }

  AgentsTools.registerAll(
    toolRegistry,
    agentManager,
    automationManager: automationManager,
  );
  KanbanTools.registerAll(
    toolRegistry,
    taskManager,
    orchestrator: orchestrator,
  );

  // 9. Setup Context Provider (Workspace RAG + Knowledge Graph Ontology)
  final contextProvider = AcpContextProvider(
    ragEngine: agentManager.memorySystem.rag,
    ontologyStore: agentManager.ontologyStoreService,
  );

  // 10. Instantiate ACP Server
  final acpServer = AcpServer(
    agentManager: agentManager,
    taskManager: taskManager,
    orchestrator: orchestrator,
    swarmManager: swarmManager,
    contextProvider: contextProvider,
    defaultAutopilotMode: options.guardrailMode,
  );

  bool shuttingDown = false;
  HttpServer? httpServer;
  AcpStdioTransport? stdioTransport;
  final List<StreamSubscription<ProcessSignal>> signalSubs = [];

  Future<void> shutdownAll() async {
    if (shuttingDown) return;
    shuttingDown = true;
    for (final sub in signalSubs) {
      await sub.cancel();
    }
    await stdioTransport?.stop();
    await httpServer?.close(force: true);
    await automationManager?.shutdown();
    swarmManager.dispose();
    orchestrator.dispose();
    agentManager.dispose();
    await agentManager.shutdown();
    await storage.close();
  }

  void attachSignals(VoidCallbackOrFuture onSignal) {
    signalSubs.add(
      ProcessSignal.sigint.watch().listen((_) => onSignal()),
    );
    if (!Platform.isWindows) {
      signalSubs.add(
        ProcessSignal.sigterm.watch().listen((_) => onSignal()),
      );
    }
  }

  if (options.runAsWebSocket) {
    final activeClients = <AcpWebSocketClient>{};
    final wsHandler = webSocketHandler((webSocket, protocol) {
      final client = AcpWebSocketClient(
        server: acpServer,
        channel: webSocket,
        clientId: 'ws_${DateTime.now().millisecondsSinceEpoch}',
      );
      activeClients.add(client);
      unawaited(
        webSocket.sink.done.whenComplete(() => activeClients.remove(client)),
      );
    });

    httpServer = await shelf_io.serve(wsHandler, '127.0.0.1', options.wsPort);
    stderr.writeln(
      'Ghost ACP WebSocket server running at ws://127.0.0.1:${httpServer.port}',
    );

    final exitCompleter = Completer<void>();
    attachSignals(() async {
      for (final client in activeClients.toList()) {
        client.dispose();
      }
      await shutdownAll();
      if (!exitCompleter.isCompleted) {
        exitCompleter.complete();
      }
    });

    await exitCompleter.future;
    exit(0);
  } else {
    stdioTransport = AcpStdioTransport(server: acpServer);
    stdioTransport.start();

    attachSignals(() async {
      await shutdownAll();
      exit(0);
    });

    await stdioTransport.done;
    await shutdownAll();
    exit(0);
  }
}

typedef VoidCallbackOrFuture = Future<void> Function();
