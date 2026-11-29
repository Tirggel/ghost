// Ghost — Headless ACP CLI configuration & state resolution (Pure Dart).

import 'dart:convert';
import 'dart:io';
import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import '../config/config.dart';
import '../config/secure_storage.dart';
import '../infra/env.dart';
import 'protocol.dart';

/// Parsed CLI options and resolved filesystem paths for `bin/ghost_acp.dart`.
class AcpCliOptions {
  const AcpCliOptions({
    required this.workspaceDir,
    required this.stateDir,
    required this.configPath,
    required this.isIsolated,
    required this.guardrailMode,
    required this.runAsWebSocket,
    required this.wsPort,
    required this.enableBrowser,
    required this.enableAutomations,
    required this.showHelp,
  });

  final String workspaceDir;
  final String stateDir;
  final String configPath;
  final bool isIsolated;
  final AutopilotMode guardrailMode;
  final bool runAsWebSocket;
  final int wsPort;
  final bool enableBrowser;
  final bool enableAutomations;
  final bool showHelp;

  /// Builds the CLI [ArgParser] for `bin/ghost_acp.dart`.
  static ArgParser buildArgParser() {
    return ArgParser()
      ..addOption(
        'workspace',
        abbr: 'w',
        defaultsTo: '.',
        help: 'Workspace root directory (default: current directory)',
      )
      ..addOption(
        'state-dir',
        abbr: 's',
        help: 'Override Ghost state directory (default: ~/.ghost, or <workspace>/.ghost with --isolated)',
      )
      ..addFlag(
        'isolated',
        defaultsTo: false,
        negatable: false,
        help: 'Use project-local <workspace>/.ghost state instead of shared ~/.ghost',
      )
      ..addOption(
        'config',
        abbr: 'c',
        help: 'Override config JSON file path (default: <state-dir>/ghost.json)',
      )
      ..addOption(
        'guardrails',
        abbr: 'g',
        defaultsTo: 'reviewMode',
        allowed: ['reviewMode', 'autoAccept'],
        help: 'Autopilot execution mode (reviewMode or autoAccept)',
      )
      ..addFlag(
        'ws',
        defaultsTo: false,
        help: 'Run as a WebSocket server instead of STDIO',
      )
      ..addOption(
        'port',
        abbr: 'p',
        defaultsTo: '3001',
        help: 'Port for WebSocket server',
      )
      ..addFlag(
        'no-browser',
        defaultsTo: false,
        negatable: false,
        help: 'Disable headless Puppeteer browser tool registration',
      )
      ..addFlag(
        'no-automations',
        defaultsTo: false,
        negatable: false,
        help: 'Disable Automations background scheduler and manage_automations tool',
      )
      ..addFlag(
        'help',
        abbr: 'h',
        negatable: false,
        help: 'Show usage help',
      );
  }

  /// Parses CLI [arguments] into [AcpCliOptions] with deterministic path resolution.
  ///
  /// Resolution priority for `stateDir`:
  /// 1. Explicit `--state-dir`
  /// 2. `--isolated` -> `<workspace>/.ghost`
  /// 3. Shared default -> `FLUTTERGHOST_STATE_DIR` or `~/.ghost`
  static AcpCliOptions parse(
    List<String> arguments, {
    Map<String, String>? env,
    String? workingDirectory,
  }) {
    final parser = buildArgParser();
    final results = parser.parse(arguments);
    final effectiveEnv = env ?? Platform.environment;

    final rawWorkspace = (results['workspace'] as String).trim();
    final workspaceBase = rawWorkspace.isEmpty ? '.' : rawWorkspace;
    final workspaceDir = workingDirectory != null && !p.isAbsolute(workspaceBase)
        ? p.canonicalize(p.join(workingDirectory, workspaceBase))
        : p.canonicalize(workspaceBase);

    final rawStateDir = (results['state-dir'] as String?)?.trim();
    final isolatedFlag = results['isolated'] as bool;
    final String stateDir;
    final bool isIsolated;
    if (rawStateDir != null && rawStateDir.isNotEmpty) {
      stateDir = workingDirectory != null && !p.isAbsolute(rawStateDir)
          ? p.canonicalize(p.join(workingDirectory, rawStateDir))
          : p.canonicalize(rawStateDir);
      isIsolated = isolatedFlag;
    } else if (isolatedFlag) {
      stateDir = p.join(workspaceDir, '.ghost');
      isIsolated = true;
    } else {
      final envStateDir = effectiveEnv['${Env.prefix}STATE_DIR']?.trim();
      if (envStateDir != null && envStateDir.isNotEmpty) {
        stateDir = p.canonicalize(envStateDir);
      } else {
        final home = effectiveEnv['HOME'] ??
            effectiveEnv['USERPROFILE'] ??
            Env.homeDir;
        stateDir = p.canonicalize(p.join(home, '.ghost'));
      }
      isIsolated = false;
    }

    final rawConfigPath = (results['config'] as String?)?.trim();
    final String configPath;
    if (rawConfigPath != null && rawConfigPath.isNotEmpty) {
      configPath = workingDirectory != null && !p.isAbsolute(rawConfigPath)
          ? p.canonicalize(p.join(workingDirectory, rawConfigPath))
          : p.canonicalize(rawConfigPath);
    } else {
      final primaryConfig = p.join(stateDir, 'ghost.json');
      final legacyConfig = p.join(stateDir, 'config.json');
      if (!File(primaryConfig).existsSync() &&
          File(legacyConfig).existsSync()) {
        configPath = legacyConfig;
      } else {
        configPath = primaryConfig;
      }
    }

    final guardrailMode = (results['guardrails'] as String) == 'autoAccept'
        ? AutopilotMode.autoAccept
        : AutopilotMode.reviewMode;
    final wsPort = int.tryParse(results['port'] as String) ?? 3001;

    return AcpCliOptions(
      workspaceDir: workspaceDir,
      stateDir: stateDir,
      configPath: configPath,
      isIsolated: isIsolated,
      guardrailMode: guardrailMode,
      runAsWebSocket: results['ws'] as bool,
      wsPort: wsPort,
      enableBrowser: !(results['no-browser'] as bool),
      enableAutomations: !(results['no-automations'] as bool),
      showHelp: results['help'] as bool,
    );
  }

  /// Applies optional section overrides persisted in [storage] (matching
  /// `InternalGatewayManager.start()` vault consolidation) onto [baseConfig].
  static Future<GhostConfig> mergeVaultOverrides(
    GhostConfig baseConfig,
    SecureStorage storage,
  ) async {
    var config = baseConfig;

    Future<T?> readSection<T>(
      String key,
      T Function(Map<String, dynamic>) fromJson,
    ) async {
      final raw = await storage.get(key);
      if (raw == null || raw.trim().isEmpty) return null;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          return fromJson(decoded);
        }
      } catch (_) {}
      return null;
    }

    final user = await readSection('user_config', UserConfig.fromJson);
    if (user != null) config = config.copyWith(user: user);

    final identity =
        await readSection('identity_config', IdentityConfig.fromJson);
    if (identity != null) config = config.copyWith(identity: identity);

    final agent = await readSection('agent_config', AgentConfig.fromJson);
    if (agent != null) config = config.copyWith(agent: agent);

    final channels =
        await readSection('channels_config', ChannelsConfig.fromJson);
    if (channels != null) config = config.copyWith(channels: channels);

    final tools = await readSection('tools_config', ToolsConfig.fromJson);
    if (tools != null) config = config.copyWith(tools: tools);

    final billing = await readSection('billing_config', BillingConfig.fromJson);
    if (billing != null) config = config.copyWith(billing: billing);

    final integrations =
        await readSection('integrations_config', IntegrationsConfig.fromJson);
    if (integrations != null) {
      config = config.copyWith(integrations: integrations);
    }

    final rawCustomAgents = await storage.get('custom_agents_config');
    if (rawCustomAgents != null && rawCustomAgents.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawCustomAgents);
        if (decoded is List) {
          config = config.copyWith(
            customAgents: decoded
                .whereType<Map<String, dynamic>>()
                .map(CustomAgentConfig.fromJson)
                .toList(),
          );
        }
      } catch (_) {}
    }

    return config;
  }
}
