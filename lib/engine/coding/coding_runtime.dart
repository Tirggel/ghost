// Ghost — Coding runtime: single collaborator that wires routing, inference
// endpoints, lazy MCP servers, patch verification and FIM together.
//
// `Agent` receives one optional [CodingRuntime]; it exposes only the small
// `CodingToolHooks` surface to tools (see `coding_tool_hooks.dart`).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../agent/ontology/ontology_models.dart';
import '../agent/ontology/ontology_store_service.dart';
import '../agent/providers/factory.dart';
import '../agent/skills.dart';
import '../models/skill.dart';
import '../config/config.dart';
import '../config/secure_storage.dart';
import '../models/provider.dart';
import 'coding_constants.dart';
import 'coding_router.dart';
import 'coding_tool_hooks.dart';
import 'coding_verifier.dart';
import 'endpoint_probe.dart';
import 'fim_service.dart';
import 'inference_endpoint.dart';
import 'mcp/mcp_client_manager.dart';
import 'mcp/mcp_server_config.dart';
import 'mcp/mcp_tool_bridge.dart';
import '../tools/registry.dart';

final _log = Logger('Ghost.Coding.Runtime');

/// Lifecycle state of a language MCP server, surfaced in the UI.
enum McpLifecycleState { disabled, idle, running, cooldown }

/// Coordinates all coding features for one Ghost instance.
class CodingRuntime implements CodingToolHooks {
  CodingRuntime({
    required this.config,
    required this.storage,
    required this.ontology,
    this.skillManager,
    McpClientManager? mcpManager,
    McpToolBridge? bridge,
    EndpointProbe? probe,
    this.workspaceDir = '.',
  }) {
    _probe = probe ?? EndpointProbe();
    _router = CodingRouter(ontology: ontology, storage: storage, probe: _probe);
    _mcpManager = mcpManager ??
        McpClientManager(
          storage: storage,
          maxServers: config.coding.maxConcurrentMcpServers,
        );
    _bridge = bridge ?? McpToolBridge(manager: _mcpManager);
    _verifier = CodingVerifier(
      mcpVerify: _mcpVerify,
    );
    _fim = FimService(storage: storage);
    _tracker = VerifyAttemptTracker(
      maxAttempts: config.coding.maxVerifyAttempts,
    );
  }

  GhostConfig config;
  final SecureStorage storage;
  final OntologyStoreService ontology;
  final SkillManager? skillManager;

  late final EndpointProbe _probe;
  late final CodingRouter _router;
  late final McpClientManager _mcpManager;
  late final McpToolBridge _bridge;
  late final CodingVerifier _verifier;
  late final FimService _fim;
  VerifyAttemptTracker _tracker = VerifyAttemptTracker(maxAttempts: 2);

  String workspaceDir;

  CodingRouter get router => _router;
  McpClientManager get mcpManager => _mcpManager;
  McpToolBridge get bridge => _bridge;
  FimService get fim => _fim;

  bool get isEnabled => config.coding.enabled;

  /// Updates the runtime when the Ghost config changed.
  void updateConfig(GhostConfig newConfig, {String? workspaceDir}) {
    config = newConfig;
    if (workspaceDir != null) this.workspaceDir = workspaceDir;
    _tracker = VerifyAttemptTracker(
      maxAttempts: newConfig.coding.maxVerifyAttempts,
    );
    _router.invalidateWorkspace(this.workspaceDir);
  }

  // ---------------------------------------------------------------------------
  // Routing
  // ---------------------------------------------------------------------------

  /// Resolves a route for the current turn (null keeps the default provider).
  Future<CodingRoute?> routeFor({
    required String prompt,
    required String workspaceDir,
    String? modeHint,
    bool allowRemote = true,
    String? forcedCapability,
  }) async {
    if (!config.coding.enabled || !config.coding.autoRoute) return null;
    this.workspaceDir = workspaceDir;
    await _mcpManager.notifyWorkspaceChanged(workspaceDir);
    return _router.resolve(
      prompt: prompt,
      workspaceDir: workspaceDir,
      modeHint: modeHint,
      allowRemote: allowRemote && !config.security.restrictNetwork,
      forcedCapability: forcedCapability,
    );
  }

  /// Builds the provider for a resolved route.
  Future<AIModelProvider?> providerFor(CodingRoute route) async {
    try {
      return await ProviderFactory.createFromEndpoint(
        endpoint: route.endpoint,
        storage: storage,
      );
    } catch (e) {
      _log.warning(
        'Could not create provider for endpoint ${route.endpoint.canonicalKey}: $e',
      );
      return null;
    }
  }

  /// MCP tool definitions for the turn (lazy-starts the relevant servers).
  Future<List<ToolDefinition>> turnTools({
    required CodingRoute route,
    required String workspaceDir,
    int maxTools = 24,
  }) async {
    if (!config.coding.enabled || !config.coding.mcpEnabled) return const [];
    if (route.mcpServers.isEmpty) return const [];
    try {
      final definitions = await _bridge.definitionsFor(
        servers: route.mcpServers,
        workspaceDir: workspaceDir,
      );
      return definitions.take(maxTools).toList();
    } catch (e) {
      _log.warning('Could not load MCP tools: $e');
      return const [];
    }
  }

  bool isMcpTool(String toolName) => _bridge.isMcpTool(toolName);

  /// Read-only MCP tools (analyzer/lint/docs) skip the mandatory HITL gate but
  /// are still scored by System-1.
  bool isReadOnlyMcpTool(String toolName) =>
      _bridge.isReadOnlyTool(toolName);

  /// Executes an injected MCP tool (System-1/HITL already applied by Agent).
  Future<ToolResult> callMcpTool({
    required String toolName,
    required Map<String, dynamic> arguments,
    required String workspaceDir,
    required String sessionId,
  }) {
    return _bridge.call(
      toolName: toolName,
      arguments: arguments,
      workspaceDir: workspaceDir,
      sessionId: sessionId,
    );
  }

  // ---------------------------------------------------------------------------
  // Management API (used by the "Coding & MCP" toolbox tab)
  // ---------------------------------------------------------------------------

  /// All configured inference endpoints (ontology order by priority).
  List<InferenceEndpoint> endpoints() => _router.endpoints();

  /// Cached health of an endpoint, or null when it was never probed.
  EndpointHealth? endpointHealth(String canonicalKey) =>
      _probe.cachedHealth(canonicalKey);

  /// Re-probes one endpoint (bypassing the cache) and returns its status.
  Future<bool> probeEndpoint(String canonicalKey) async {
    for (final endpoint in endpoints()) {
      if (endpoint.canonicalKey != canonicalKey) continue;
      _probe.invalidate(canonicalKey);
      return _probe.isOnline(endpoint, storage: storage);
    }
    return false;
  }

  /// Re-probes all endpoints and returns key -> online map.
  Future<Map<String, bool>> probeAllEndpoints() async {
    final result = <String, bool>{};
    _probe.invalidate();
    for (final endpoint in endpoints()) {
      result[endpoint.canonicalKey] =
          await _probe.isOnline(endpoint, storage: storage);
    }
    return result;
  }

  /// Merges [metadataPatch] into the `InferenzEndpunkt` node and validates it.
  ///
  /// The canonical metadata is written back to the ontology node so
  /// `ontology_backup.json` stays up to date.
  Future<InferenceEndpoint> updateEndpoint({
    required String canonicalKey,
    required Map<String, dynamic> metadataPatch,
  }) async {
    final node = ontology.getNodeByKey(canonicalKey);
    if (node == null) {
      throw StateError('Unknown inference endpoint "$canonicalKey".');
    }
    final merged = <String, dynamic>{...node.metadata, ...metadataPatch};
    final validationNode = OntologyNode(
      canonicalKey: node.canonicalKey,
      label: node.label,
      entityType: CodingEntityTypes.endpoint,
      metadataJson: jsonEncode(merged),
    );
    final endpoint = InferenceEndpoint.fromNode(validationNode);

    await ontology.upsertInfrastructureNode(
      canonicalKey: canonicalKey,
      label: endpoint.label,
      entityType: CodingEntityTypes.endpoint,
      metadata: endpoint.toMetadataJson(),
    );
    _probe.invalidate(canonicalKey);
    _router.invalidateWorkspace();
    return endpoint;
  }

  /// All configured MCP servers (including disabled ones).
  List<McpServerConfig> mcpServers() {
    final servers = <McpServerConfig>[];
    for (final node in ontology.getNodesByType(CodingEntityTypes.mcpServer)) {
      try {
        servers.add(McpServerConfig.fromNode(node));
      } catch (_) {}
    }
    servers.sort((a, b) => a.canonicalKey.compareTo(b.canonicalKey));
    return servers;
  }

  /// Lifecycle state of [canonicalKey] for the UI.
  McpLifecycleState mcpState(String canonicalKey) {
    if (_mcpManager.isRunning(canonicalKey)) return McpLifecycleState.running;
    if (_mcpManager.isInCooldown(canonicalKey)) {
      return McpLifecycleState.cooldown;
    }
    final server = mcpServers()
        .where((s) => s.canonicalKey == canonicalKey)
        .toList();
    if (server.isEmpty || !server.first.enabled) {
      return McpLifecycleState.disabled;
    }
    return McpLifecycleState.idle;
  }

  /// Enables/disables an `McpServer` node and stops it when disabled.
  Future<void> setMcpServerEnabled(String canonicalKey, bool enabled) async {
    final node = ontology.getNodeByKey(canonicalKey);
    if (node == null) {
      throw StateError('Unknown MCP server "$canonicalKey".');
    }
    final metadata = <String, dynamic>{
      ...node.metadata,
      'enabled': enabled,
    };
    await ontology.upsertInfrastructureNode(
      canonicalKey: canonicalKey,
      label: node.label,
      entityType: CodingEntityTypes.mcpServer,
      metadata: metadata,
    );
    if (!enabled) {
      await _mcpManager.closeServer(canonicalKey);
    }
  }

  /// Stops a running MCP server immediately (idle timeout is otherwise used).
  Future<void> stopMcpServer(String canonicalKey) async {
    await _mcpManager.closeServer(canonicalKey);
  }

  /// Resolves an MCP server by canonical key, suffix, label, or installed
  /// skill slug/name (respecting per-agent `DARF_NUTZEN` permissions).
  Future<McpServerConfig?> resolveMcpServer(
    String query, {
    String? agentId,
  }) async {
    final clean = query.trim().toLowerCase();
    if (clean.isEmpty) return null;
    for (final node in ontology.getNodesByType(CodingEntityTypes.mcpServer)) {
      try {
        final config = McpServerConfig.fromNode(node);
        if (config.canonicalKey.toLowerCase() == clean ||
            config.label.toLowerCase() == clean ||
            config.canonicalKey.toLowerCase().endsWith(':$clean')) {
          return config;
        }
      } catch (_) {}
    }

    if (skillManager != null) {
      final skills = await skillManager!.loadSkills();
      for (final skill in skills) {
        if (!skill.hasMcp || (skill.mcpCommand?.trim().isEmpty ?? true)) {
          continue;
        }
        final slugLower = skill.slug.toLowerCase();
        final nameLower = skill.name.trim().toLowerCase();
        if (slugLower == clean ||
            nameLower == clean ||
            'skillmcp:$slugLower' == clean) {
          if (agentId != null &&
              agentId.isNotEmpty &&
              ontology.isInitialized &&
              ontology.resolveAuthorizedSkill(agentId, skill.slug) == null) {
            return null;
          }
          return _mcpConfigForSkill(skill);
        }
      }
    }
    return null;
  }

  McpServerConfig? _mcpConfigForSkill(Skill skill) {
    final raw = skill.mcpCommand?.trim() ?? '';
    if (raw.isEmpty || skillManager == null) return null;
    final parts = raw.split(RegExp(r'\s+'));
    final executable = parts.first;
    final args = parts.sublist(1);
    final skillDir = p.join(skillManager!.skillsDir, skill.slug);
    final localExec = File(p.join(skillDir, executable));
    final command = localExec.existsSync() ? localExec.path : executable;
    return McpServerConfig(
      canonicalKey: 'skillmcp:${skill.slug}',
      label: skill.name,
      transport: McpTransport.stdio,
      command: command,
      args: args,
      cwd: skillDir,
      allowedTools: const ['*'],
      forwardVaultEnv: true,
    );
  }

  /// Direct `mcp_call` execution against a configured server.
  Future<ToolResult> callServerTool({
    required McpServerConfig config,
    required String tool,
    required Map<String, dynamic> arguments,
    required String workspaceDir,
  }) async {
    if (!config.isToolAllowed(tool)) {
      return ToolResult.error(
        'MCP tool "$tool" is not allowlisted for server ${config.label}.',
      );
    }
    final outcome = await _mcpManager.callTool(
      config: config,
      tool: tool,
      arguments: arguments,
      workspaceDir: workspaceDir,
    );
    return ToolResult(
      output: outcome.text,
      isError: outcome.isError,
      metadata: {
        'mcp_server': config.canonicalKey,
        'mcp_tool': tool,
        if (outcome.structured != null) 'mcp_structured': outcome.structured,
      },
    );
  }

  /// On-demand documentation/symbol lookup for `ghost_lookup_docs`.
  Future<McpCallOutcome?> lookupDocs({
    required Set<String> languages,
    required String query,
    String? package,
    String? symbol,
    required String workspaceDir,
  }) async {
    if (!config.coding.mcpEnabled) return null;
    await _ensureServers(languages, workspaceDir);
    return _bridge.lookupDocs(
      languages: languages,
      query: query,
      package: package,
      symbol: symbol,
      workspaceDir: workspaceDir,
    );
  }

  /// Registers and (lazily) starts the servers for [languages].
  Future<void> _ensureServers(Set<String> languages, String workspaceDir) async {
    final servers = await _router.mcpServersFor(languages);
    for (final server in servers) {
      _bridge.registerServer(server);
    }
  }

  /// MCP verifier callback (only when a language server is already running, so
  /// patches never block on a cold server start).
  Future<VerificationReport?> _mcpVerify({
    required String workspaceDir,
    required Set<String> languages,
    String? changedFile,
  }) async {
    if (!config.coding.mcpEnabled) return null;
    final servers = await _router.mcpServersFor(languages);
    final running = servers.where(
      (s) => _mcpManager.isRunning(s.canonicalKey),
    );
    if (running.isEmpty) return null;
    for (final server in servers) {
      _bridge.registerServer(server);
    }
    return _bridge.verifyWithMcp(
      languages: languages,
      workspaceDir: workspaceDir,
      changedFile: changedFile,
    );
  }

  // ---------------------------------------------------------------------------
  // CodingToolHooks
  // ---------------------------------------------------------------------------

  @override
  bool get verifyAfterEdit => config.coding.enabled && config.coding.verifyAfterEdit;

  @override
  int get maxVerifyAttempts => config.coding.maxVerifyAttempts;

  @override
  Future<VerificationReport?> verifyEdit({
    required String sessionId,
    required String workspaceDir,
    required String relativePath,
  }) async {
    if (!verifyAfterEdit) return null;
    final languages = await _detectLanguages(workspaceDir, relativePath);
    if (languages.isEmpty) return null;
    return _verifier.verify(
      workspaceDir: workspaceDir,
      languages: languages,
      changedFile: relativePath,
    );
  }

  Future<Set<String>> _detectLanguages(
    String workspaceDir,
    String relativePath,
  ) async {
    final extension = relativePath.contains('.')
        ? relativePath.substring(relativePath.lastIndexOf('.'))
        : '';
    final direct = CodingLanguage.fromExtension(extension);
    if (direct != null) {
      if (direct == CodingLanguage.dart) {
        final profile = await _router.detectLanguages(workspaceDir);
        if (profile.languages.contains(CodingLanguage.flutter)) {
          return {CodingLanguage.dart, CodingLanguage.flutter};
        }
      }
      return {direct};
    }
    try {
      final profile = await _router
          .detectLanguages(workspaceDir)
          .timeout(const Duration(seconds: 2));
      return profile.languages;
    } catch (_) {
      return const {};
    }
  }

  @override
  bool canApplyPatch(String sessionId, String relativePath) =>
      _tracker.canAttempt(sessionId, relativePath);

  @override
  void recordPatchVerification(
    String sessionId,
    String relativePath, {
    required bool ok,
  }) {
    if (ok) {
      _tracker.reset(sessionId, relativePath);
    } else {
      final attempts = _tracker.record(sessionId, relativePath);
      _log.info(
        'Verification failed for $relativePath — correction attempt '
        '$attempts/${_tracker.maxAttempts}',
      );
    }
  }

  /// Resets the correction budget for a session (new user turn).
  void resetSessionBudget(String sessionId) => _tracker.resetSession(sessionId);

  /// Closes all MCP servers.
  Future<void> dispose() async {
    await _mcpManager.closeAll();
  }
}
