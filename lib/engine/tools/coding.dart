// Ghost — Coding tools (ontology routing preview, MCP doc lookup, MCP call).
//
// These tools are the agent-facing surface of the coding subsystem:
//  * `ghost_coding_route`  previews the `Auto (Ontology)` route,
//  * `ghost_lookup_docs`   loads documentation/signatures on demand from the
//                          language MCP server (never preloads all schemas),
//  * `mcp_call`            explicit escape hatch for an allowlisted MCP tool.
//
// System-1 payload scoring and HITL are enforced by the Agent before these
// tools execute (see `Agent._executeToolWithHITL`).

import '../coding/coding_runtime.dart';
import 'registry.dart';

/// Registers the coding tools into a [ToolRegistry].
class CodingTools {
  static void registerAll(ToolRegistry registry, CodingRuntime runtime) {
    registry.register(CodingRouteTool(runtime));
    registry.register(LookupDocsTool(runtime));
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
      '"mcpserver:dart" or installed MCP skills by slug like '
      '"yahoo-finance-aktien-analyst" / "binance"). Use `ghost_lookup_docs` '
      'for documentation. Calls are scored by System-1 and require user '
      'confirmation when HITL is active.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'server': {
            'type': 'string',
            'description':
                'MCP server key, label, or installed MCP skill slug (e.g. '
                    '"mcpserver:dart" or "yahoo-finance-aktien-analyst").',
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
        'Unknown MCP server "$serverQuery". Check installed MCP skills '
        '(by slug) or configured McpServer nodes in the Ontology Explorer.',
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
