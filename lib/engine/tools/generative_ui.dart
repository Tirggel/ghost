// Ghost — Tools for Sandboxed Generative UI & MCP App Resources (Pure Dart).

import 'dart:convert';

import '../coding/coding_runtime.dart';
import '../generative_ui/generative_ui.dart';
import 'registry.dart';

class GenerativeUiTools {
  static void registerAll(
    ToolRegistry registry, {
    CodingRuntime? codingRuntime,
  }) {
    registry.register(RenderWidgetTool());
    if (codingRuntime != null) {
      registry.register(McpListResourcesTool(codingRuntime));
      registry.register(McpReadResourceTool(codingRuntime));
    }
  }
}

class RenderWidgetTool extends Tool {
  @override
  String get name => 'ghost_render_widget';

  @override
  String get description =>
      'Saves and validates a CSP-sandboxed interactive HTML/SVG widget artifact '
      '(max 64 KB, no external network calls). Include the returned '
      '```ghost-artifact block verbatim in your reply to render it inline.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'title': {'type': 'string', 'description': 'Short widget title.'},
          'html': {
            'type': 'string',
            'description': 'Self-contained HTML/CSS/SVG/JS fragment (<= 64 KB).',
          },
          'kind': {
            'type': 'string',
            'enum': ['widget', 'diagram', 'chart', 'dashboard'],
          },
          'height': {
            'type': 'integer',
            'description': 'Preferred preview height in px (120-900).',
          },
        },
        'required': ['title', 'html'],
      };

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> input,
    ToolContext context,
  ) async {
    final title = (input['title'] as String? ?? 'Interactive Widget').trim();
    final html = input['html'] as String? ?? '';
    final kind = (input['kind'] as String? ?? 'widget').trim();
    final height = (input['height'] as num?)?.toInt() ?? 320;

    try {
      final artifact = await GenerativeUiArtifactStore.save(
        workspaceDir: context.workspaceDir,
        title: title,
        html: html,
        kind: kind,
        height: height,
      );
      return ToolResult(
        output: artifact.toFenceBlock(),
        metadata: {
          'artifactId': artifact.id,
          'filePath': artifact.filePath,
        },
      );
    } catch (e) {
      return ToolResult.error('Failed to render widget: $e');
    }
  }
}

class McpListResourcesTool extends Tool {
  McpListResourcesTool(this.codingRuntime);
  final CodingRuntime codingRuntime;

  @override
  String get name => 'ghost_mcp_list_resources';

  @override
  String get description =>
      'List available resources (including ui:// MCP App views) from a configured lazy MCP server.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'server': {
            'type': 'string',
            'description': 'MCP server canonical key or label.',
          },
        },
        'required': ['server'],
      };

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> input,
    ToolContext context,
  ) async {
    final serverKey = (input['server'] as String? ?? '').trim();
    if (serverKey.isEmpty) {
      return const ToolResult.error('Parameter "server" is required.');
    }
    final match = await codingRuntime.resolveMcpServer(
      serverKey,
      agentId: context.agentId,
    );
    if (match == null) {
      return ToolResult.error('MCP server "$serverKey" not found.');
    }
    if (!codingRuntime.config.coding.mcpEnabled) {
      return const ToolResult.error(
        'MCP servers are globally disabled (coding.mcpEnabled = false).',
      );
    }
    if (!match.enabled) {
      return ToolResult.error(
        'MCP server "${match.label}" (${match.canonicalKey}) is disabled.',
      );
    }

    final resources = await codingRuntime.mcpManager.listResources(
      match,
      workspaceDir: context.workspaceDir,
    );
    return ToolResult(
      output: jsonEncode(
        resources
            .map(
              (r) => {
                'uri': r.uri,
                'name': r.name,
                if (r.mimeType != null) 'mimeType': r.mimeType,
                'isUiApp':
                    r.uri.startsWith('ui://') || (r.mimeType ?? '').contains('html'),
              },
            )
            .toList(),
      ),
    );
  }
}

class McpReadResourceTool extends Tool {
  McpReadResourceTool(this.codingRuntime);
  final CodingRuntime codingRuntime;

  @override
  String get name => 'ghost_mcp_read_resource';

  @override
  String get description =>
      'Read a resource (such as a ui:// HTML MCP App view) from a configured lazy MCP server. '
      'HTML resources are wrapped in Ghost\'s strict CSP sandbox and emitted as a ```ghost-artifact block.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'server': {'type': 'string'},
          'uri': {'type': 'string', 'description': 'Resource URI (e.g. ui://server/view).'},
        },
        'required': ['server', 'uri'],
      };

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> input,
    ToolContext context,
  ) async {
    final serverKey = (input['server'] as String? ?? '').trim();
    final uri = (input['uri'] as String? ?? '').trim();
    if (serverKey.isEmpty || uri.isEmpty) {
      return const ToolResult.error('Parameters "server" and "uri" are required.');
    }
    final match = await codingRuntime.resolveMcpServer(
      serverKey,
      agentId: context.agentId,
    );
    if (match == null) {
      return ToolResult.error('MCP server "$serverKey" not found.');
    }
    if (!codingRuntime.config.coding.mcpEnabled) {
      return const ToolResult.error(
        'MCP servers are globally disabled (coding.mcpEnabled = false).',
      );
    }
    if (!match.enabled) {
      return ToolResult.error(
        'MCP server "${match.label}" (${match.canonicalKey}) is disabled.',
      );
    }

    final outcome = await codingRuntime.mcpManager.readResource(
      config: match,
      uri: uri,
      workspaceDir: context.workspaceDir,
    );
    if (outcome.isError) {
      return ToolResult.error(outcome.text);
    }

    final mime = (outcome.mimeType ?? '').toLowerCase();
    if (uri.startsWith('ui://') || mime.contains('html')) {
      final artifact = await GenerativeUiArtifactStore.save(
        workspaceDir: context.workspaceDir,
        title: '${match.label} — $uri',
        html: outcome.text,
        kind: 'mcp_app',
        source: 'mcp',
        resourceUri: uri,
      );
      return ToolResult(
        output: artifact.toFenceBlock(),
        metadata: {
          'artifactId': artifact.id,
          'resourceUri': uri,
          'filePath': artifact.filePath,
        },
      );
    }

    return ToolResult(output: outcome.text);
  }
}
