// Ghost — MCP server definition parsed from `McpServer` ontology nodes.
//
// Servers are never hard-coded: the ontology decides which language tooling is
// available, and this class turns the node metadata into a validated config.

import '../../agent/ontology/ontology_models.dart';
import '../coding_constants.dart';

/// MCP transport kinds supported by the lazy client manager.
enum McpTransport {
  /// Child process speaking newline-delimited JSON-RPC on stdin/stdout.
  stdio,

  /// Streamable HTTP(S) endpoint.
  http,
}

/// Origin of an [McpServerConfig].
enum McpServerSource {
  ontology,
  plugin,
  skill,
}

/// Parsed `McpServer` definition.
class McpServerConfig {
  const McpServerConfig({
    required this.canonicalKey,
    required this.label,
    required this.transport,
    this.command = '',
    this.args = const [],
    this.cwd,
    this.url = '',
    this.envKeys = const [],
    this.envTemplates = const {},
    this.headerTemplates = const {},
    this.languages = const {},
    this.categories = const [],
    this.lookupTools = const [],
    this.verifyTools = const [],
    this.readOnlyTools = const [],
    this.allowedTools = const [],
    this.idleTimeoutSeconds = 120,
    this.startupTimeoutMs = 20000,
    this.callTimeoutMs = 60000,
    this.maxTools = 40,
    this.enabled = true,
    this.forwardVaultEnv = false,
    this.source = McpServerSource.ontology,
    this.pluginName,
    this.authRef,
    this.oauthClientId,
    this.oauthScopes = const [],
  });

  factory McpServerConfig.fromNode(OntologyNode node) {
    final meta = node.metadata;
    final transport = _parseTransport(meta['transport'], meta['url']);
    final command = (meta['command'] as String?)?.trim() ?? '';
    final url = (meta['url'] as String?)?.trim() ?? '';

    if (transport == McpTransport.stdio && command.isEmpty) {
      throw FormatException(
        'McpServer "${node.canonicalKey}" (stdio) has no metadata.command.',
      );
    }
    if (transport == McpTransport.http && url.isEmpty) {
      throw FormatException(
        'McpServer "${node.canonicalKey}" (http) has no metadata.url.',
      );
    }

    final cwd = (meta['cwd'] as String?)?.trim();

    final authRef = (meta['authRef'] as String?)?.trim();
    final oauthClientId = (meta['oauthClientId'] as String?)?.trim();

    return McpServerConfig(
      canonicalKey: node.canonicalKey,
      label: node.label,
      transport: transport,
      command: command,
      args: _asStringList(meta['args']),
      cwd: cwd == null || cwd.isEmpty ? null : cwd,
      url: url,
      envKeys: _asStringList(meta['envKeys']),
      languages: _asStringList(meta['languages'])
          .map((l) => l.trim().toLowerCase())
          .where((l) => l.isNotEmpty)
          .toSet(),
      lookupTools: _asStringList(meta['lookupTools']),
      verifyTools: _asStringList(meta['verifyTools']),
      readOnlyTools: _asStringList(meta['readOnlyTools']),
      allowedTools: _asStringList(meta['allowedTools']),
      idleTimeoutSeconds:
          _asInt(meta['idleTimeoutSeconds'], 120, min: 10, max: 3600),
      startupTimeoutMs:
          _asInt(meta['startupTimeoutMs'], 20000, min: 1000, max: 120000),
      callTimeoutMs:
          _asInt(meta['callTimeoutMs'], 60000, min: 1000, max: 900000),
      maxTools: _asInt(meta['maxTools'], 40, min: 1, max: 200),
      enabled: meta['enabled'] as bool? ?? true,
      authRef: authRef == null || authRef.isEmpty ? null : authRef,
      oauthClientId:
          oauthClientId == null || oauthClientId.isEmpty ? null : oauthClientId,
      oauthScopes: _asStringList(meta['oauthScopes']),
    );
  }

  final String canonicalKey;
  final String label;
  final McpTransport transport;

  /// Executable for [McpTransport.stdio].
  final String command;
  final List<String> args;

  /// Working directory: `workspace` (active project), an absolute path, or null.
  final String? cwd;

  /// Streamable HTTP endpoint for [McpTransport.http].
  final String url;

  /// Vault keys that are forwarded as environment variables to the child
  /// process. Nothing else from the vault leaks into MCP servers.
  final List<String> envKeys;

  /// Literal env vars or `${VAULT:KEY}` templates for stdio servers.
  final Map<String, String> envTemplates;

  /// Literal HTTP headers or `${VAULT:KEY}` templates for HTTP servers.
  final Map<String, String> headerTemplates;

  final Set<String> languages;
  final List<String> categories;
  final List<String> lookupTools;
  final List<String> verifyTools;
  final List<String> readOnlyTools;
  final List<String> allowedTools;

  final int idleTimeoutSeconds;
  final int startupTimeoutMs;
  final int callTimeoutMs;
  final int maxTools;
  final bool enabled;

  /// When `true` (used for authorized installed skill MCP servers), forwards
  /// the full Ghost vault environment (API keys, PATH, etc.) instead of only
  /// [envKeys].
  final bool forwardVaultEnv;

  final McpServerSource source;
  final String? pluginName;

  /// Optional OAuth 2.1 token identifier stored in Vault as `mcp_oauth_<authRef>`.
  final String? authRef;
  final String? oauthClientId;
  final List<String> oauthScopes;

  bool get usesOAuth => authRef != null && authRef!.isNotEmpty;

  McpServerConfig copyWith({
    bool? enabled,
  }) {
    return McpServerConfig(
      canonicalKey: canonicalKey,
      label: label,
      transport: transport,
      command: command,
      args: args,
      cwd: cwd,
      url: url,
      envKeys: envKeys,
      envTemplates: envTemplates,
      headerTemplates: headerTemplates,
      languages: languages,
      categories: categories,
      lookupTools: lookupTools,
      verifyTools: verifyTools,
      readOnlyTools: readOnlyTools,
      allowedTools: allowedTools,
      idleTimeoutSeconds: idleTimeoutSeconds,
      startupTimeoutMs: startupTimeoutMs,
      callTimeoutMs: callTimeoutMs,
      maxTools: maxTools,
      enabled: enabled ?? this.enabled,
      forwardVaultEnv: forwardVaultEnv,
      source: source,
      pluginName: pluginName,
      authRef: authRef,
      oauthClientId: oauthClientId,
      oauthScopes: oauthScopes,
    );
  }

  bool get isStdio => transport == McpTransport.stdio;

  bool supportsLanguage(String language) {
    if (languages.isEmpty) return true;
    final family = CodingLanguage.family(language);
    return languages.contains(language) || languages.contains(family);
  }

  /// Lookup/verify tools are read-only by definition.
  bool isToolReadOnly(String tool) =>
      readOnlyTools.contains(tool) ||
      lookupTools.contains(tool) ||
      verifyTools.contains(tool);

  /// Empty [allowedTools] means: no restriction for injected tools (HITL still
  /// applies). The generic `mcp_call` tool additionally requires
  /// [isToolReadOnly] unless a tool is explicitly allowlisted (or `['*']` is
  /// configured for an authorized skill MCP server).
  bool isToolAllowed(String tool) {
    if (allowedTools.contains('*')) return true;
    if (allowedTools.isEmpty) return isToolReadOnly(tool);
    return allowedTools.contains(tool);
  }

  Map<String, dynamic> toMetadataJson() => {
        'transport': transport.name,
        if (command.isNotEmpty) 'command': command,
        if (args.isNotEmpty) 'args': args,
        if (cwd != null) 'cwd': cwd,
        if (url.isNotEmpty) 'url': url,
        if (envKeys.isNotEmpty) 'envKeys': envKeys,
        if (categories.isNotEmpty) 'categories': categories,
        'languages': languages.toList(),
        if (lookupTools.isNotEmpty) 'lookupTools': lookupTools,
        if (verifyTools.isNotEmpty) 'verifyTools': verifyTools,
        if (readOnlyTools.isNotEmpty) 'readOnlyTools': readOnlyTools,
        if (allowedTools.isNotEmpty) 'allowedTools': allowedTools,
        if (authRef != null) 'authRef': authRef,
        if (oauthClientId != null) 'oauthClientId': oauthClientId,
        if (oauthScopes.isNotEmpty) 'oauthScopes': oauthScopes,
        'idleTimeoutSeconds': idleTimeoutSeconds,
        'startupTimeoutMs': startupTimeoutMs,
        'callTimeoutMs': callTimeoutMs,
        'maxTools': maxTools,
        'enabled': enabled,
      };

  String describe() {
    final where = isStdio ? '$command ${args.join(' ')}'.trim() : url;
    return '$label ($where)';
  }

  static McpTransport _parseTransport(Object? raw, Object? url) {
    final value = raw?.toString().trim().toLowerCase() ?? '';
    if (value == 'http' || value == 'streamable_http' || value == 'streamable-http') {
      return McpTransport.http;
    }
    if (value == 'stdio') return McpTransport.stdio;
    return (url?.toString().trim().isNotEmpty ?? false)
        ? McpTransport.http
        : McpTransport.stdio;
  }

  static List<String> _asStringList(Object? raw) {
    if (raw is List) {
      return raw
          .map((e) => e?.toString().trim() ?? '')
          .where((e) => e.isNotEmpty)
          .toList();
    }
    if (raw is String && raw.trim().isNotEmpty) {
      return raw
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return const [];
  }

  static int _asInt(Object? raw, int fallback, {int? min, int? max}) {
    final value = raw is num
        ? raw.toInt()
        : int.tryParse(raw?.toString() ?? '') ?? fallback;
    var result = value;
    if (min != null && result < min) result = min;
    if (max != null && result > max) result = max;
    return result;
  }
}
