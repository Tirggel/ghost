// Ghost — Bridge between MCP tools and Ghost tool definitions.
//
// Only the tools of the MCP servers relevant for the detected workspace
// languages are injected into a turn (progressive disclosure). Unknown packages
// or symbols are looked up on demand through `ghost_lookup_docs` instead of
// loading every MCP schema into the system prompt.

import 'package:mcp_dart/mcp_dart.dart' as mcp;

import '../../models/provider.dart';
import '../../tools/registry.dart';
import '../coding_verifier.dart';
import 'mcp_client_manager.dart';
import 'mcp_server_config.dart';

/// Maps MCP tools to `mcp__<server>__<tool>` Ghost tools and executes them.
class McpToolBridge {
  McpToolBridge({required this.manager});

  final McpClientManager manager;

  static const String prefix = 'mcp__';

  /// `ghost_lookup_docs` caps its output so local 8k/16k contexts never
  /// overflow because of a documentation dump.
  static const int maxLookupChars = 2500;

  final Map<String, McpToolInfo> _toolsByName = {};
  final Map<String, McpServerConfig> _serversByKey = {};

  bool isMcpTool(String toolName) =>
      toolName.startsWith(prefix) || _toolsByName.containsKey(toolName);

  /// Whether [ghostToolName] maps to a read-only MCP tool (analyzer/docs).
  bool isReadOnlyTool(String ghostToolName) {
    final info = _toolsByName[ghostToolName];
    if (info == null) return false;
    final server = _serversByKey[info.serverKey];
    if (server == null) return false;
    return server.isToolReadOnly(info.name);
  }

  String toolNameFor(String serverKey, String tool) =>
      '$prefix${_sanitize(serverKey)}__${_sanitize(tool)}';

  /// Builds `ToolDefinition`s for [servers] (lazy-starts them).
  Future<List<ToolDefinition>> definitionsFor({
    required List<McpServerConfig> servers,
    required String workspaceDir,
    int maxToolsPerServer = 12,
  }) async {
    final definitions = <ToolDefinition>[];
    for (final server in servers) {
      if (!server.enabled) continue;
      _serversByKey[server.canonicalKey] = server;
      final tools = await manager.listTools(
        server,
        workspaceDir: workspaceDir,
      );
      if (tools.isEmpty) continue;

      managerToolCache[server.canonicalKey] = tools;
      final selected = tools.take(maxToolsPerServer).toList();
      for (final tool in selected) {
        final name = toolNameFor(server.canonicalKey, tool.name);
        final schema = _schemaMap(tool);
        _toolsByName[name] = McpToolInfo(
          serverKey: server.canonicalKey,
          name: tool.name,
          description: tool.description ?? tool.title ?? tool.name,
          inputSchema: schema,
        );
        definitions.add(
          ToolDefinition(
            name: name,
            description:
                '[MCP ${server.label}] ${tool.description ?? tool.name}',
            inputSchema: schema,
          ),
        );
      }
    }
    return definitions;
  }

  /// Executes an injected MCP tool by its Ghost tool name.
  Future<ToolResult> call({
    required String toolName,
    required Map<String, dynamic> arguments,
    required String workspaceDir,
    required String sessionId,
  }) async {
    final info = _toolsByName[toolName];
    if (info == null) {
      return ToolResult.error('Unknown MCP tool "$toolName".');
    }
    final server = _serversByKey[info.serverKey];
    if (server == null) {
      return ToolResult.error(
        'MCP server "${info.serverKey}" is not registered for this turn.',
      );
    }

    final outcome = await manager.callTool(
      config: server,
      tool: info.name,
      arguments: arguments,
      workspaceDir: workspaceDir,
    );

    return ToolResult(
      output: outcome.text,
      isError: outcome.isError,
      metadata: {
        'mcp_server': server.canonicalKey,
        'mcp_tool': info.name,
        if (outcome.structured != null) 'mcp_structured': outcome.structured,
      },
    );
  }

  /// On-demand documentation/signature lookup (used by `ghost_lookup_docs`).
  Future<McpCallOutcome?> lookupDocs({
    required Set<String> languages,
    required String query,
    String? package,
    String? symbol,
    required String workspaceDir,
  }) async {
    final server = _pickServer(languages, (config, tools) {
      for (final preferred in config.lookupTools) {
        final match = tools.where((t) => t.name == preferred);
        if (match.isNotEmpty) return match.first;
      }
      for (final tool in tools) {
        final lower = tool.name.toLowerCase();
        if (lower.contains('doc') ||
            lower.contains('search') ||
            lower.contains('lookup') ||
            lower.contains('symbol')) {
          return tool;
        }
      }
      return null;
    });
    if (server == null) return null;

    final tool = server.$2;
    final arguments = _adaptArguments(
      _schemaMap(tool),
      values: {
        'query': query,
        'package': package ?? query,
        'symbol': symbol ?? query,
      },
    );

    final outcome = await manager.callTool(
      config: server.$1,
      tool: tool.name,
      arguments: arguments,
      workspaceDir: workspaceDir,
    );
    if (outcome.text.length > maxLookupChars) {
      return McpCallOutcome(
        text: '${outcome.text.substring(0, maxLookupChars)}\n\n'
            '(--- TRUNCATED: only the most relevant part is shown ---)',
        isError: outcome.isError,
      );
    }
    return outcome;
  }

  /// Verifies the workspace via the language MCP analyzer/linter.
  Future<VerificationReport?> verifyWithMcp({
    required Set<String> languages,
    required String workspaceDir,
    String? changedFile,
  }) async {
    final server = _pickServer(languages, (config, tools) {
      for (final preferred in config.verifyTools) {
        final match = tools.where((t) => t.name == preferred);
        if (match.isNotEmpty) return match.first;
      }
      for (final tool in tools) {
        final lower = tool.name.toLowerCase();
        if (lower.contains('analy') ||
            lower.contains('diagnos') ||
            lower.contains('lint') ||
            lower.contains('typecheck') ||
            lower.contains('type_check')) {
          return tool;
        }
      }
      return null;
    });
    if (server == null) return null;

    final tool = server.$2;
    final arguments = _adaptArguments(
      _schemaMap(tool),
      values: {
        'query': changedFile ?? '.',
        'path': changedFile ?? '.',
        'language': languages.isEmpty ? null : languages.first,
      },
    );

    final outcome = await manager.callTool(
      config: server.$1,
      tool: tool.name,
      arguments: arguments,
      workspaceDir: workspaceDir,
    );

    final diagnostics = _parseDiagnostics(outcome.text);
    final hasErrors = outcome.isError ||
        diagnostics.any((d) => d.severity.toLowerCase() == 'error');
    return VerificationReport(
      ok: !hasErrors,
      source: 'mcp:${server.$1.canonicalKey}/${tool.name}',
      diagnostics: diagnostics,
      detail: outcome.isError ? outcome.text : null,
    );
  }

  /// Picks the best server/tool for the detected languages.
  (McpServerConfig, mcp.Tool)? _pickServer(
    Set<String> languages,
    mcp.Tool? Function(McpServerConfig config, List<mcp.Tool> tools) selector,
  ) {
    final candidates = _serversByKey.values
        .where((s) => s.enabled)
        .where(
          (s) =>
              languages.isEmpty ||
              languages.any((l) => s.supportsLanguage(l)),
        )
        .toList();
    if (candidates.isEmpty) return null;

    for (final config in candidates) {
      final tools = managerToolCache[config.canonicalKey];
      if (tools == null || tools.isEmpty) continue;
      final tool = selector(config, tools);
      if (tool != null) return (config, tool);
    }
    return null;
  }

  /// Cache populated by [definitionsFor] (serverKey -> MCP tools).
  final Map<String, List<mcp.Tool>> managerToolCache = {};

  Future<List<mcp.Tool>> loadToolsFor(
    McpServerConfig config,
    String workspaceDir,
  ) async {
    final tools = await manager.listTools(config, workspaceDir: workspaceDir);
    managerToolCache[config.canonicalKey] = tools;
    return tools;
  }

  /// Registers a server config without starting it (tool lookup fallback).
  void registerServer(McpServerConfig config) {
    _serversByKey[config.canonicalKey] = config;
  }

  Map<String, dynamic> _schemaMap(mcp.Tool tool) {
    try {
      return Map<String, dynamic>.from(tool.inputSchema.toJson());
    } catch (_) {}
    return <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{},
    };
  }

  /// Maps generic lookup/verify values onto the tool's declared schema keys.
  Map<String, dynamic> _adaptArguments(
    Map<String, dynamic> schema, {
    required Map<String, String?> values,
  }) {
    final result = <String, dynamic>{};
    final properties = schema['properties'];
    if (properties is Map) {
      for (final entry in properties.entries) {
        final key = entry.key.toString();
        final lower = key.toLowerCase();
        String? value;
        if (lower.contains('query') ||
            lower == 'q' ||
            lower.contains('term') ||
            lower.contains('search')) {
          value = values['query'];
        } else if (lower.contains('symbol') ||
            lower.contains('name') ||
            lower == 'id') {
          value = values['symbol'] ?? values['query'];
        } else if (lower.contains('package') ||
            lower.contains('library') ||
            lower.contains('module')) {
          value = values['package'] ?? values['query'];
        } else if (lower.contains('path') ||
            lower.contains('file') ||
            lower.contains('uri') ||
            lower.contains('directory')) {
          value = values['path'];
        } else if (lower.contains('language') || lower == 'lang') {
          value = values['language'];
        }
        if (value != null && value.isNotEmpty) result[key] = value;
      }
    }

    if (result.isEmpty) {
      final required =
          (schema['required'] as List<dynamic>?)?.map((e) => e.toString()) ??
              const <String>[];
      for (final key in required) {
        result[key] = values['query'] ?? values['path'] ?? '';
      }
    }
    return result;
  }

  List<VerificationDiagnostic> _parseDiagnostics(String text) {
    if (text.trim().isEmpty) return const [];
    final diagnostics = <VerificationDiagnostic>[];
    for (final line in text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final lower = trimmed.toLowerCase();
      final isError = lower.contains('error');
      final isWarning = lower.contains('warning') || lower.contains('lint');
      if (!isError && !isWarning) continue;
      diagnostics.add(
        VerificationDiagnostic(
          severity: isError ? 'error' : 'warning',
          message: trimmed.length > 500
              ? '${trimmed.substring(0, 500)}…'
              : trimmed,
        ),
      );
      if (diagnostics.length >= 20) break;
    }
    if (diagnostics.isEmpty && text.trim().isNotEmpty) {
      diagnostics.add(
        VerificationDiagnostic(
          severity: 'info',
          message: text.trim().length > 500
              ? '${text.trim().substring(0, 500)}…'
              : text.trim(),
        ),
      );
    }
    return diagnostics;
  }

  String _sanitize(String raw) =>
      raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
}
