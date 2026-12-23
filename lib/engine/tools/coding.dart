// Ghost — Coding & MCP tools (ontology routing preview, doc lookup,
// progressive MCP server discovery, and explicit MCP tool calls).
//
// These tools are the agent-facing surface of the coding & MCP subsystem:
//  * `ghost_coding_route`  previews the `Auto (Ontology)` route,
//  * `ghost_lookup_docs`   loads documentation/signatures on demand from the
//                          language MCP server (never preloads all schemas),
//  * `mcp_list_servers`    lists ontology, plugin & authorized skill MCP servers
//                          as a compact index (progressive disclosure),
//  * `mcp_describe_server` lazy-loads compact tool specs for one MCP server,
//  * `mcp_call`            explicit escape hatch for an allowlisted MCP tool.
//
// System-1 payload scoring and HITL are enforced by the Agent before these
// tools execute (see `Agent._executeToolWithHITL`).

import 'dart:convert';

import '../coding/coding_runtime.dart';
import '../coding/mcp/mcp_server_config.dart';
import 'registry.dart';

/// Registers the coding and MCP tools into a [ToolRegistry].
class CodingTools {
  static void registerAll(ToolRegistry registry, CodingRuntime runtime) {
    registry.register(CodingRouteTool(runtime));
    registry.register(LookupDocsTool(runtime));
    registry.register(McpListServersTool(runtime));
    registry.register(McpDescribeServerTool(runtime));
    registry.register(McpCallTool(runtime));
  }
}

/// Previews the ontology coding route for a prompt/workspace.
class CodingRouteTool extends Tool {
  CodingRouteTool(this.runtime);

  final CodingRuntime runtime;

  @override
  String get name => 'ghost_coding_route';

  @override
  String get label => 'Coding Route (Ontology)';

  @override
  String get description =>
      'Resolve which local/online coding agent and inference endpoint the '
      'Ontology would use for this task (workspace language detection + '
      'System-1 intent), including the language MCP servers that would be '
      'activated. Read-only preview; pass a capability to force one.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'prompt': {
            'type': 'string',
            'description':
                'The coding task to classify (defaults to a generic coding task).',
          },
          'capability': {
            'type': 'string',
            'enum': [
              'inline_fim',
              'single_file_patch',
              'unit_test_gen',
              'multi_file_architecture',
            ],
            'description': 'Optional explicit capability override.',
          },
        },
      };

  @override
  Future<ToolResult> execute(
      Map<String, dynamic> input, ToolContext context) async {
    final prompt = (input['prompt'] as String?)?.trim() ?? '';
    final capability = (input['capability'] as String?)?.trim();
    try {
      final route = await runtime.routeFor(
        prompt: prompt.isEmpty ? 'coding task' : prompt,
        workspaceDir: context.workspaceDir,
        forcedCapability:
            capability == null || capability.isEmpty ? null : capability,
      );
      if (route == null) {
        return ToolResult(
          output: 'No coding route available: the ontology has no usable '
              'CodingAgent/InferenzEndpunkt for this workspace. The default '
              'provider will be used.',
          metadata: {'route': null},
        );
      }

      final lines = <String>[
        'Coding route:',
        '- capability: ${route.capability}',
        '- agent: ${route.agentKey}',
        '- endpoint: ${route.endpoint.describe()}',
        '- endpoint key: ${route.endpoint.canonicalKey}',
        '- cost tier: ${route.endpoint.costTier.name}'
            '${route.escalated ? ' (escalated)' : ''}',
        '- languages: ${route.languages.join(', ')}',
        '- MCP servers: ${route.mcpServers.isEmpty ? 'none' : route.mcpServers.join(', ')}',
        '- reason: ${route.reason}',
      ];
      return ToolResult(
        output: lines.join('\n'),
        metadata: {'route': route.toJson()},
      );
    } catch (e) {
      return ToolResult.error('Coding route resolution failed: $e');
    }
  }
}

/// On-demand documentation/signature lookup via the language MCP server.
class LookupDocsTool extends Tool {
  LookupDocsTool(this.runtime);

  final CodingRuntime runtime;

  @override
  String get name => 'ghost_lookup_docs';

  @override
  String get label => 'Lookup Docs (MCP)';

  @override
  String get description =>
      'Look up documentation, signatures or package information for an '
      'unknown library/symbol/API through the language MCP server (e.g. the '
      'Dart SDK server). Use this instead of guessing APIs; only the relevant '
      'result is loaded, not the whole documentation index.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'query': {
            'type': 'string',
            'description':
                'What to look up (e.g. "WidgetTester.pumpWidget", "http post", '
                '"pytest fixtures").',
          },
          'language': {
            'type': 'string',
            'enum': ['auto', 'dart', 'flutter', 'python', 'typescript'],
            'description':
                'Target language; "auto" uses the workspace profile.',
            'default': 'auto',
          },
          'package': {
            'type': 'string',
            'description': 'Optional package/library name.',
          },
          'symbol': {
            'type': 'string',
            'description': 'Optional symbol/class/method name.',
          },
        },
        'required': ['query'],
      };

  @override
  String getLogSummary(Map<String, dynamic> input) =>
      'Lookup "${input['query']}"';

  @override
  Future<ToolResult> execute(
      Map<String, dynamic> input, ToolContext context) async {
    final query = (input['query'] as String?)?.trim() ?? '';
    if (query.isEmpty) {
      return const ToolResult.error('Parameter "query" is required.');
    }
    final language = (input['language'] as String?)?.trim() ?? 'auto';

    try {
      Set<String> languages;
      if (language.isEmpty || language == 'auto') {
        final profile =
            await runtime.router.detectLanguages(context.workspaceDir);
        languages = profile.languages;
        if (languages.isEmpty) {
          languages = {'dart'};
        }
      } else {
        languages = {language};
      }

      final outcome = await runtime.lookupDocs(
        languages: languages,
        query: query,
        package: (input['package'] as String?)?.trim(),
        symbol: (input['symbol'] as String?)?.trim(),
        workspaceDir: context.workspaceDir,
      );

      if (outcome == null) {
        return ToolResult.error(
          'No documentation MCP server is available for '
          '${languages.join('/')}. Configure an McpServer node (lookupTools) '
          'for this language or install a matching server.',
        );
      }

      return ToolResult(
        output: outcome.text,
        isError: outcome.isError,
        metadata: {
          'lookup_languages': languages.toList(),
          'query': query,
        },
      );
    } catch (e) {
      return ToolResult.error('Documentation lookup failed: $e');
    }
  }
}

/// Read-only compact index of configured MCP servers (progressive disclosure).
class McpListServersTool extends Tool {
  McpListServersTool(this.runtime);

  final CodingRuntime runtime;

  @override
  String get name => 'mcp_list_servers';

  @override
  String get label => 'List MCP Servers';

  @override
  String get description =>
      'List all configured MCP servers (ontology coding servers, enabled '
      'plugin bundles, and authorized MCP skills) as a compact index without '
      'loading tool schemas. Follow up with `mcp_describe_server` for one '
      'server before calling `mcp_call`.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'category': {
            'type': 'string',
            'description':
                'Optional category or language filter (e.g. "database", "dart", "comms").',
          },
          'only_enabled': {
            'type': 'boolean',
            'description': 'When true, omit disabled servers.',
            'default': false,
          },
        },
      };

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> input,
    ToolContext context,
  ) async {
    final filter = (input['category'] as String?)?.trim().toLowerCase() ?? '';
    final onlyEnabled = input['only_enabled'] as bool? ?? false;

    final servers = await runtime.listAllMcpServers(
      agentId: context.agentId,
      includeSkills: true,
    );
    final entries = <Map<String, dynamic>>[];
    for (final server in servers) {
      if (onlyEnabled && !server.enabled) continue;
      if (filter.isNotEmpty) {
        final inCategories =
            server.categories.any((c) => c.toLowerCase().contains(filter));
        final inLanguages =
            server.languages.any((l) => l.toLowerCase().contains(filter));
        final inName = server.label.toLowerCase().contains(filter) ||
            server.canonicalKey.toLowerCase().contains(filter);
        if (!inCategories && !inLanguages && !inName) continue;
      }
      final missing = await runtime.missingVaultKeys(server);
      entries.add({
        'key': server.canonicalKey,
        'label': server.label,
        'source': server.source.name,
        if (server.pluginName != null) 'plugin': server.pluginName,
        'transport': server.transport.name,
        'enabled': server.enabled,
        'state': runtime.mcpState(server.canonicalKey).name,
        if (server.languages.isNotEmpty) 'languages': server.languages.toList(),
        if (server.categories.isNotEmpty) 'categories': server.categories,
        if (missing.isNotEmpty) 'missingVaultKeys': missing,
      });
    }

    return ToolResult(
      output: jsonEncode({
        'mcpEnabled': runtime.config.coding.mcpEnabled,
        'servers': entries,
      }),
      metadata: {'count': entries.length},
    );
  }
}

/// Read-only on-demand tool discovery for a single enabled MCP server.
class McpDescribeServerTool extends Tool {
  McpDescribeServerTool(this.runtime);

  final CodingRuntime runtime;

  static const int maxOutputChars = 6000;
  static const int maxDescriptionChars = 180;

  @override
  String get name => 'mcp_describe_server';

  @override
  String get label => 'Describe MCP Server';

  @override
  String get description =>
      'Lazy-load the compact tool list and parameter hints for a single '
      'enabled MCP server (by key, plugin:server id, label, or skill slug). '
      'Use `mcp_list_servers` first to discover available server keys.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'server': {
            'type': 'string',
            'description':
                'MCP server key (e.g. "pluginmcp:team:slack", "mcpserver:dart", '
                    'or skill slug).',
          },
        },
        'required': ['server'],
      };

  @override
  String getLogSummary(Map<String, dynamic> input) =>
      'Describe MCP server "${input['server']}"';

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> input,
    ToolContext context,
  ) async {
    if (!runtime.config.coding.mcpEnabled) {
      return const ToolResult.error(
        'MCP servers are globally disabled (coding.mcpEnabled = false).',
      );
    }
    final serverQuery = (input['server'] as String?)?.trim() ?? '';
    if (serverQuery.isEmpty) {
      return const ToolResult.error('Parameter "server" is required.');
    }

    final config = await runtime.resolveMcpServer(
      serverQuery,
      agentId: context.agentId,
    );
    if (config == null) {
      return ToolResult.error(
        'Unknown MCP server "$serverQuery". Call `mcp_list_servers` first.',
      );
    }
    if (!config.enabled) {
      final missing = await runtime.missingVaultKeys(config);
      final missingHint = missing.isEmpty
          ? ''
          : ' Missing vault keys: ${missing.join(', ')}.';
      return ToolResult.error(
        'MCP server "${config.label}" (${config.canonicalKey}) is disabled. '
        'Enable it in Settings → Toolbox → Coding & MCP.$missingHint',
      );
    }

    final tools = await runtime.describeServerTools(
      config,
      workspaceDir: context.workspaceDir,
    );
    if (tools.isEmpty) {
      return ToolResult(
        output: jsonEncode({
          'server': config.canonicalKey,
          'label': config.label,
          'tools': const <dynamic>[],
          'note': 'Server returned no tools or is currently unavailable.',
        }),
      );
    }

    final items = <Map<String, dynamic>>[];
    for (final tool in tools) {
      var desc = tool.description.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (desc.length > maxDescriptionChars) {
        desc = '${desc.substring(0, maxDescriptionChars)}…';
      }
      items.add({
        'name': tool.name,
        'description': desc,
        'readOnly': config.isToolReadOnly(tool.name),
        'allowed': config.isToolAllowed(tool.name),
        'params': _compactParams(tool.inputSchema),
      });
    }

    var rendered = jsonEncode({
      'server': config.canonicalKey,
      'label': config.label,
      'source': config.source.name,
      'tools': items,
    });
    if (rendered.length > maxOutputChars) {
      rendered =
          '${rendered.substring(0, maxOutputChars)}\n...(truncated at $maxOutputChars chars)';
    }

    return ToolResult(
      output: rendered,
      metadata: {'server': config.canonicalKey, 'toolCount': tools.length},
    );
  }

  Map<String, dynamic> _compactParams(Map<String, dynamic> schema) {
    final properties = schema['properties'];
    final required = (schema['required'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toSet() ??
        const <String>{};
    if (properties is! Map || properties.isEmpty) return const {};
    final params = <String, String>{};
    for (final entry in properties.entries) {
      final key = entry.key.toString();
      final meta = entry.value is Map ? entry.value as Map : const {};
      final type = meta['type']?.toString() ?? 'any';
      params[key] = required.contains(key) ? '$type (required)' : type;
    }
    return params;
  }
}

/// Explicit MCP tool call (allowlisted servers/tools only).
class McpCallTool extends Tool {
  McpCallTool(this.runtime);

  final CodingRuntime runtime;

  @override
  String get name => 'mcp_call';

  @override
  String get label => 'MCP Call';

  @override
  String get description =>
      'Call a specific tool on a configured MCP server (coding servers like '
      '"mcpserver:dart", plugin servers like "pluginmcp:team:slack", or '
      'installed MCP skills by slug). Discover servers/tools on demand via '
      '`mcp_list_servers` and `mcp_describe_server`; use `ghost_lookup_docs` '
      'for language docs. Calls are scored by System-1 and require user '
      'confirmation unless marked read-only.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'server': {
            'type': 'string',
            'description':
                'MCP server key, plugin:server id, label, or installed MCP skill slug '
                    '(e.g. "mcpserver:dart" or "pluginmcp:team:slack").',
          },
          'tool': {
            'type': 'string',
            'description': 'Tool name on that server.',
          },
          'arguments': {
            'type': 'object',
            'description': 'Arguments object for the MCP tool.',
            'additionalProperties': true,
          },
        },
        'required': ['server', 'tool'],
      };

  @override
  String getLogSummary(Map<String, dynamic> input) =>
      '${input['server']}/${input['tool']}';

  @override
  Future<ToolResult> execute(
      Map<String, dynamic> input, ToolContext context) async {
    if (!runtime.config.coding.mcpEnabled) {
      return const ToolResult.error(
        'MCP servers are globally disabled (coding.mcpEnabled = false).',
      );
    }
    final serverQuery = (input['server'] as String?)?.trim() ?? '';
    final tool = (input['tool'] as String?)?.trim() ?? '';
    final rawArgs = input['arguments'];
    if (serverQuery.isEmpty || tool.isEmpty) {
      return const ToolResult.error(
        'Parameters "server" and "tool" are required.',
      );
    }

    final config = await runtime.resolveMcpServer(
      serverQuery,
      agentId: context.agentId,
    );
    if (config == null) {
      return ToolResult.error(
        'Unknown MCP server "$serverQuery". Call `mcp_list_servers` to check '
        'configured ontology, plugin, and skill MCP servers.',
      );
    }
    if (!config.enabled) {
      final missing = config.source == McpServerSource.plugin
          ? await runtime.missingVaultKeys(config)
          : const <String>[];
      final missingHint = missing.isEmpty
          ? ''
          : ' Missing vault keys: ${missing.join(', ')}.';
      return ToolResult.error(
        'MCP server "${config.label}" (${config.canonicalKey}) is disabled. '
        'Enable it in Settings → Toolbox → Coding & MCP.$missingHint',
      );
    }

    try {
      return await runtime.callServerTool(
        config: config,
        tool: tool,
        arguments: rawArgs is Map
            ? Map<String, dynamic>.from(rawArgs)
            : <String, dynamic>{},
        workspaceDir: context.workspaceDir,
      );
    } catch (e) {
      return ToolResult.error('MCP call failed: $e');
    }
  }
}
