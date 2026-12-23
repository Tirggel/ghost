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
import 'mcp/mcp_config_parser.dart';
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
    this.pluginMcpFilesResolver,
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

  /// Optional resolver returning active plugin `mcp_config.json` files
  /// (wired to `PluginManager.getActivePluginMcpFiles`).
  List<({String pluginName, String filePath})> Function()?
      pluginMcpFilesResolver;

  List<McpServerConfig> _pluginMcpServers = const [];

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
    final enabledSet = newConfig.plugins.enabledMcpServers.toSet();
    _pluginMcpServers = _pluginMcpServers
        .map((s) => s.copyWith(enabled: enabledSet.contains(s.canonicalKey)))
        .toList();
    unawaited(refreshPluginMcpServers());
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

  /// Read-only check covering both injected `mcp__*` tools and explicit
  /// `mcp_call(server, tool, arguments)` invocations (fail-closed).
  bool isReadOnlyMcpInvocation(
    String toolName,
    Map<String, dynamic> arguments,
  ) {
    if (toolName.startsWith(McpToolBridge.prefix)) {
      return _bridge.isReadOnlyTool(toolName);
    }
    if (toolName == 'mcp_call') {
      final serverQuery =
          arguments['server']?.toString().trim().toLowerCase() ?? '';
      final innerTool = arguments['tool']?.toString().trim() ?? '';
      if (serverQuery.isEmpty || innerTool.isEmpty) return false;
      final match = _matchServerInList(mcpServers(), serverQuery);
      if (match == null) return false;
      return match.isToolReadOnly(innerTool);
    }
    return false;
  }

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

  /// Reloads plugin `mcp_config.json` definitions from active plugin bundles.
  ///
  /// Newly discovered plugin MCP servers stay disabled (`enabled: false`) until
  /// explicitly listed in `config.plugins.enabledMcpServers`.
  Future<List<McpServerConfig>> refreshPluginMcpServers() async {
    final resolver = pluginMcpFilesResolver;
    if (resolver == null) {
      _pluginMcpServers = const [];
      return _pluginMcpServers;
    }
    final enabledSet = config.plugins.enabledMcpServers
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
    final loaded = <McpServerConfig>[];
    for (final entry in resolver()) {
      final servers = await parsePluginMcpFile(
        pluginName: entry.pluginName,
        filePath: entry.filePath,
        enabledServerKeys: enabledSet,
      );
      loaded.addAll(servers);
    }
    loaded.sort((a, b) => a.canonicalKey.compareTo(b.canonicalKey));
    _pluginMcpServers = loaded;
    for (final server in loaded) {
      _bridge.registerServer(server);
    }
    return _pluginMcpServers;
  }

  /// All configured MCP servers (ontology + cached active plugin servers).
  List<McpServerConfig> mcpServers() {
    final servers = <McpServerConfig>[];
    for (final node in ontology.getNodesByType(CodingEntityTypes.mcpServer)) {
      try {
        servers.add(McpServerConfig.fromNode(node));
      } catch (_) {}
    }
    servers.addAll(_pluginMcpServers);
    servers.sort((a, b) => a.canonicalKey.compareTo(b.canonicalKey));
    return servers;
  }

  /// Refreshes plugin MCP definitions and returns ontology, plugin, and
  /// optionally authorized skill MCP servers.
  Future<List<McpServerConfig>> listAllMcpServers({
    String? agentId,
    bool includeSkills = true,
  }) async {
    await refreshPluginMcpServers();
    final servers = <McpServerConfig>[...mcpServers()];
    if (includeSkills && skillManager != null) {
      final skills = await skillManager!.loadSkills();
      for (final skill in skills) {
        if (!skill.hasMcp || (skill.mcpCommand?.trim().isEmpty ?? true)) {
          continue;
        }
        if (agentId != null &&
            agentId.isNotEmpty &&
            ontology.isInitialized &&
            ontology.resolveAuthorizedSkill(agentId, skill.slug) == null) {
          continue;
        }
        final skillCfg = _mcpConfigForSkill(skill);
        if (skillCfg != null) servers.add(skillCfg);
      }
    }
    servers.sort((a, b) => a.canonicalKey.compareTo(b.canonicalKey));
    return servers;
  }

  /// Returns vault key names referenced by [server] that are missing or empty
  /// (never returns secret values).
  Future<List<String>> missingVaultKeys(McpServerConfig server) async {
    final refs = referencedVaultKeys(server);
    if (refs.isEmpty) return const [];
    final missing = <String>[];
    for (final key in refs) {
      if (isBlockedMcpVaultKey(key)) {
        missing.add('$key (blocked)');
        continue;
      }
      final clean = key.startsWith('vault_') ? key.substring(6) : key;
      final upper =
          clean.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_').toUpperCase();
      String? found;
      for (final candidate in <String>[
        key,
        if (clean != key) clean,
        upper,
        clean.toLowerCase(),
      ]) {
        final v = await storage.get(candidate);
        if (v != null && v.isNotEmpty) {
          found = v;
          break;
        }
      }
      if (found == null) missing.add(key);
    }
    missing.sort();
    return missing;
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

  /// Enables/disables an ontology or plugin MCP server and stops it when
  /// disabled. Returns the updated `plugins.enabledMcpServers` list when a
  /// plugin server was toggled (so the caller can persist `ghost.json`), or
  /// `null` for ontology-backed servers.
  Future<List<String>?> setMcpServerEnabled(
    String canonicalKey,
    bool enabled,
  ) async {
    if (canonicalKey.startsWith('pluginmcp:')) {
      await refreshPluginMcpServers();
      final match = _pluginMcpServers
          .where((s) => s.canonicalKey == canonicalKey)
          .firstOrNull;
      if (match == null) {
        throw StateError('Unknown plugin MCP server "$canonicalKey".');
      }
      final nextEnabled = Set<String>.from(
        config.plugins.enabledMcpServers.map((e) => e.trim().toLowerCase()),
      );
      if (enabled) {
        nextEnabled.add(canonicalKey.toLowerCase());
      } else {
        nextEnabled.remove(canonicalKey.toLowerCase());
      }
      final sorted = nextEnabled.toList()..sort();
      config = config.copyWith(
        plugins: config.plugins.copyWith(enabledMcpServers: sorted),
      );
      _pluginMcpServers = _pluginMcpServers
          .map(
            (s) => s.canonicalKey == canonicalKey
                ? s.copyWith(enabled: enabled)
                : s,
          )
          .toList();
      final updated = _pluginMcpServers
          .where((s) => s.canonicalKey == canonicalKey)
          .first;
      _bridge.registerServer(updated);
      if (!enabled) {
        await _mcpManager.closeServer(canonicalKey);
      }
      return sorted;
    }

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
    return null;
  }

  /// Stops a running MCP server immediately (idle timeout is otherwise used).
  Future<void> stopMcpServer(String canonicalKey) async {
    await _mcpManager.closeServer(canonicalKey);
  }

  /// Stops all running MCP servers belonging to plugin [pluginName].
  Future<void> closePluginServers(String pluginName) async {
    final clean = pluginName.trim().toLowerCase();
    if (clean.isEmpty) return;
    await _mcpManager.closeByPrefix('pluginmcp:$clean:');
  }

  /// Lazy-loads the tool catalog for a single enabled MCP server.
  Future<List<McpToolInfo>> describeServerTools(
    McpServerConfig server, {
    required String workspaceDir,
  }) async {
    if (!config.coding.mcpEnabled || !server.enabled) return const [];
    _bridge.registerServer(server);
    final tools = await _bridge.loadToolsFor(server, workspaceDir);
    return tools
        .take(server.maxTools)
        .map(
          (tool) => McpToolInfo(
            serverKey: server.canonicalKey,
            name: tool.name,
            description: tool.description ?? tool.title ?? tool.name,
            inputSchema: _toolSchemaToMap(tool),
          ),
        )
        .toList();
  }

  Map<String, dynamic> _toolSchemaToMap(dynamic tool) {
    try {
      return Map<String, dynamic>.from(tool.inputSchema.toJson() as Map);
    } catch (_) {
      return const {'type': 'object', 'properties': <String, dynamic>{}};
    }
  }

  /// Resolves an MCP server by canonical key, `plugin:server` suffix, label,
  /// short suffix, or installed skill slug/name (respecting per-agent
  /// `DARF_NUTZEN` permissions).
  Future<McpServerConfig?> resolveMcpServer(
    String query, {
    String? agentId,
  }) async {
    final clean = query.trim().toLowerCase();
    if (clean.isEmpty) return null;

    await refreshPluginMcpServers();
    final matched = _matchServerInList(mcpServers(), clean);
    if (matched != null) return matched;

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

  McpServerConfig? _matchServerInList(
    List<McpServerConfig> servers,
    String cleanQuery,
  ) {
    for (final s in servers) {
      if (s.canonicalKey.toLowerCase() == cleanQuery) return s;
    }
    for (final s in servers) {
      final key = s.canonicalKey.toLowerCase();
      if (key.startsWith('pluginmcp:') &&
          key.substring('pluginmcp:'.length) == cleanQuery) {
        return s;
      }
    }
    for (final s in servers) {
      if (s.label.toLowerCase() == cleanQuery) return s;
    }
    for (final s in servers) {
      if (s.canonicalKey.toLowerCase().endsWith(':$cleanQuery')) return s;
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
      source: McpServerSource.skill,
    );
  }

  /// Direct `mcp_call` execution against a configured server.
  Future<ToolResult> callServerTool({
    required McpServerConfig config,
    required String tool,
    required Map<String, dynamic> arguments,
    required String workspaceDir,
  }) async {
    if (!this.config.coding.mcpEnabled) {
      return const ToolResult.error(
        'MCP servers are globally disabled (coding.mcpEnabled = false).',
      );
    }
    if (!config.enabled) {
      return ToolResult.error(
        'MCP server "${config.label}" (${config.canonicalKey}) is disabled. '
        'Enable it in Settings → Toolbox → Coding & MCP.',
      );
    }
    if (!config.isToolAllowed(tool)) {
      return ToolResult.error(
        'MCP tool "$tool" is not allowlisted for server ${config.label}.',
      );
    }
    _bridge.registerServer(config);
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

  /// Non-secret OAuth status for [server] (null when server does not use OAuth).
  Future<Map<String, dynamic>?> oauthStatus(McpServerConfig server) async {
    if (!server.usesOAuth || _mcpManager.oauthClient == null) return null;
    return _mcpManager.oauthClient!.getStatus(server.authRef!);
  }

  /// Starts an OAuth 2.1 PKCE loopback flow for [serverKey].
  Future<({String authRef, String authorizationUrl, String redirectUri})>
      startOAuthFlow({
    required String serverKey,
    String? clientId,
    String? clientSecret,
    List<String>? scopes,
  }) async {
    final server = await resolveMcpServer(serverKey);
    if (server == null) {
      throw StateError('Unknown MCP server "$serverKey".');
    }
    if (server.transport != McpTransport.http || server.url.isEmpty) {
      throw StateError('Server "${server.label}" is not an HTTP MCP server.');
    }
    if (!server.usesOAuth) {
      throw StateError('Server "${server.label}" is not configured for OAuth.');
    }
    final client = _mcpManager.oauthClient;
    if (client == null) {
      throw StateError('OAuth client is not available without Vault storage.');
    }
    return client.startAuthorizationFlow(
      serverKey: server.canonicalKey,
      authRef: server.authRef!,
      resourceUrl: Uri.parse(server.url),
      clientId: clientId ?? server.oauthClientId,
      clientSecret: clientSecret,
      scopes: (scopes != null && scopes.isNotEmpty)
          ? scopes
          : server.oauthScopes,
    );
  }

  /// Disconnects OAuth for [serverKey] and closes any active connection.
  Future<void> disconnectOAuth(String serverKey) async {
    final server = await resolveMcpServer(serverKey);
    if (server == null || !server.usesOAuth) return;
    await _mcpManager.closeServer(server.canonicalKey);
    await _mcpManager.oauthClient?.disconnect(server.authRef!);
  }

  /// Closes all MCP servers.
  Future<void> dispose() async {
    await _mcpManager.dispose();
  }
}
