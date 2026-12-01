// Ghost — Tool policy for local coding turns.
//
// Small local models (e.g. a 3B model on llama.cpp) cannot reliably choose from
// the full ~75 tool catalogue. A local coding route therefore exposes only the
// file-editing tools plus the language MCP tools, and deliberately omits
// `bash`/`terminal`: otherwise models try `sed -i`/`python - <<EOF` for edits,
// which HITL blocks instead of using `apply_patch`.

import '../models/provider.dart';
import 'coding_router.dart';
import 'inference_endpoint.dart';

/// Tool filtering rules for local coding routes.
class CodingToolPolicy {
  CodingToolPolicy._();

  /// Tools available to a local (CPU) coding model.
  ///
  /// Deliberately without `ghost_lookup_docs`: a 3B model spams documentation
  /// lookups instead of reading and patching the files in front of it. Docs are
  /// looked up by online models (or explicitly by the user).
  static const Set<String> localCodingTools = {
    'read_file',
    'apply_patch',
    'edit_file',
    'list_dir',
  };

  /// Prefix of injected language MCP tools (`mcp__<server>__<tool>`).
  static const String mcpToolPrefix = 'mcp__';

  /// Local 3B models work strictly one tool call at a time: parallel calls make
  /// them invent file contents before `read_file` has returned.
  static const int maxToolCallsPerStepLocal = 1;

  /// True when [route] runs on a local endpoint (CPU models, local servers).
  static bool isLocalRoute(CodingRoute? route) =>
      route != null && route.endpoint.costTier == EndpointCostTier.local;

  /// Filters [tools] down to the local coding set (MCP tools pass through).
  static List<ToolDefinition> filterLocalCodingTools(
    List<ToolDefinition> tools,
  ) {
    return tools
        .where(
          (tool) =>
              localCodingTools.contains(tool.name) ||
              tool.name.startsWith(mcpToolPrefix),
        )
        .toList();
  }

  /// True when [toolName] is allowed for a local coding turn.
  static bool isAllowedForLocalCoding(String toolName) =>
      localCodingTools.contains(toolName) ||
      toolName.startsWith(mcpToolPrefix);
}
