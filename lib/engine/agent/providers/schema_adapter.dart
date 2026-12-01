// Ghost — Tool JSON-Schema enforcement adapter.
//
// Translates the JSON schemas of the currently activated Ghost + MCP tools into
// the schema dialect of the selected endpoint (`native_tools`, `json_schema`,
// `gbnf`) and normalizes constrained-decoding answers back into [ToolCall]s.
//
// The constrained modes share one envelope:
//   {"tool_calls":[{"name":"read_file","arguments":{"path":"lib/a.dart"}}],
//    "content":"optional natural language"}
// so a small local model only has to emit valid JSON, not provider-specific
// function-call syntax.

import 'dart:convert';

import '../../coding/gbnf.dart';
import '../../coding/inference_endpoint.dart';
import '../../models/provider.dart';

/// Request-level schema enforcement for a single provider call.
class SchemaEnforcement {
  const SchemaEnforcement({
    required this.mode,
    this.nativeTools = const [],
    this.jsonSchema,
    this.gbnf,
    this.fellBack = false,
  });

  final SchemaMode mode;

  /// OpenAI-style `tools` array (native function calling).
  final List<Map<String, dynamic>> nativeTools;

  /// JSON schema for constrained decoding (`format` / `response_format`).
  final Map<String, dynamic>? jsonSchema;

  /// GBNF grammar for llama.cpp.
  final String? gbnf;

  /// True when the requested mode had to be downgraded.
  final bool fellBack;

  bool get isEmpty => nativeTools.isEmpty && jsonSchema == null && gbnf == null;
}

/// Result of parsing a constrained model answer.
class EnvelopeParseResult {
  const EnvelopeParseResult({
    this.toolCalls = const [],
    this.content = '',
    this.valid = true,
    this.error,
  });

  final List<ToolCall> toolCalls;
  final String content;
  final bool valid;
  final String? error;

  bool get hasToolCalls => toolCalls.isNotEmpty;
}

/// Builds schema enforcement payloads and parses tool-call envelopes.
class ToolSchemaAdapter {
  const ToolSchemaAdapter({this.maxGrammarBytes = 8192});

  /// Grammars larger than this fall back to `json_schema` (small CPU models and
  /// llama.cpp reject oversized grammars).
  final int maxGrammarBytes;

  /// Upper bound of `tool_calls` items per answer. Local endpoints use fewer
  /// (see `ProviderFactory.createFromEndpoint`) so a 3B model cannot emit
  /// four-way tool batches.
  static const int defaultMaxToolCalls = 4;

  /// Builds the enforcement payload for [tools] in [mode].
  ///
  /// Falls back `gbnf -> json_schema -> native_tools -> none` when a mode cannot
  /// be expressed (e.g. grammar too large, model without tool support).
  SchemaEnforcement build({
    required List<ToolDefinition> tools,
    required SchemaMode mode,
    bool supportsTools = true,
    int maxToolCalls = defaultMaxToolCalls,
  }) {
    if (tools.isEmpty) {
      return SchemaEnforcement(mode: mode);
    }

    if (mode == SchemaMode.nativeTools) {
      if (!supportsTools) {
        return build(
          tools: tools,
          mode: SchemaMode.jsonSchema,
          maxToolCalls: maxToolCalls,
        );
      }
      return SchemaEnforcement(
        mode: SchemaMode.nativeTools,
        nativeTools: tools.map(_nativeTool).toList(),
      );
    }

    final envelope = envelopeSchema(tools, maxToolCalls: maxToolCalls);

    if (mode == SchemaMode.gbnf) {
      final grammar = buildGbnf(tools, maxToolCalls: maxToolCalls);
      if (grammar.length <= maxGrammarBytes) {
        return SchemaEnforcement(
          mode: SchemaMode.gbnf,
          jsonSchema: envelope,
          gbnf: grammar,
        );
      }
      return SchemaEnforcement(
        mode: SchemaMode.jsonSchema,
        jsonSchema: envelope,
        fellBack: true,
      );
    }

    return SchemaEnforcement(
      mode: SchemaMode.jsonSchema,
      jsonSchema: envelope,
    );
  }

  /// The JSON schema of the tool-call envelope.
  static Map<String, dynamic> envelopeSchema(
    List<ToolDefinition> tools, {
    int maxToolCalls = defaultMaxToolCalls,
  }) {
    final names = tools.map((t) => t.name).toList()..sort();
    final limit = maxToolCalls < 1 ? 1 : maxToolCalls;
    return {
      'type': 'object',
      'properties': {
        'tool_calls': {
          'type': 'array',
          'maxItems': limit,
          'items': {
            'type': 'object',
            'properties': {
              'name': {
                'type': 'string',
                'enum': names,
              },
              'arguments': {'type': 'object'},
            },
            'required': ['name', 'arguments'],
          },
        },
        'content': {'type': 'string'},
      },
      'required': ['tool_calls'],
      'additionalProperties': false,
    };
  }

  /// GBNF grammar for the envelope (llama.cpp `grammar`).
  static String buildGbnf(
    List<ToolDefinition> tools, {
    int maxToolCalls = defaultMaxToolCalls,
  }) {
    return GbnfBuilder().build(
      envelopeSchema(tools, maxToolCalls: maxToolCalls),
    );
  }

  /// Normalizes a constrained answer into tool calls.
  ///
  /// [nativeCalls] (provider-native function calls) always win; otherwise the
  /// textual answer is parsed as the envelope.
  List<ToolCall> parseToolCalls({
    required SchemaMode mode,
    required String content,
    List<ToolCall> nativeCalls = const [],
  }) {
    if (nativeCalls.isNotEmpty) return nativeCalls;
    if (mode == SchemaMode.nativeTools) return const [];
    return parseEnvelope(content).toolCalls;
  }

  /// Parses the envelope from a model answer (tolerant of fences/prefixes).
  EnvelopeParseResult parseEnvelope(String raw) {
    final json = _extractJson(raw);
    if (json == null) {
      return EnvelopeParseResult(
        valid: false,
        error: 'No JSON object found in constrained answer.',
      );
    }

    Object? decoded;
    try {
      decoded = jsonDecode(json);
    } catch (e) {
      return EnvelopeParseResult(
        valid: false,
        error: 'Invalid JSON in constrained answer: $e',
      );
    }

    final calls = <ToolCall>[];
    String text = '';

    void addCall(Object? node) {
      if (node is! Map) return;
      final map = Map<String, dynamic>.from(node);
      final name = (map['name'] ?? map['tool'] ?? '').toString().trim();
      if (name.isEmpty) return;
      var args = map['arguments'] ?? map['args'] ?? map['input'];
      if (args is String) {
        try {
          args = jsonDecode(args);
        } catch (_) {
          args = <String, dynamic>{};
        }
      }
      // The envelope has no ids; models sometimes send `"id": null`. Never
      // cast: fall back to a deterministic per-answer index.
      final rawId = (map['id'] ?? map['tool_call_id'])?.toString().trim();
      final id = (rawId == null || rawId.isEmpty)
          ? 'call_${calls.length}'
          : rawId;
      calls.add(
        ToolCall(
          id: id,
          name: name,
          arguments: args is Map
              ? Map<String, dynamic>.from(args)
              : <String, dynamic>{},
        ),
      );
    }

    if (decoded is Map) {
      final map = Map<String, dynamic>.from(decoded);
      final list = map['tool_calls'] ?? map['toolCalls'] ?? map['calls'];
      if (list is List) {
        for (final item in list) {
          addCall(item);
        }
      } else {
        addCall(map);
      }
      final content = map['content'];
      if (content is String) text = content;
    } else if (decoded is List) {
      for (final item in decoded) {
        addCall(item);
      }
    }

    return EnvelopeParseResult(toolCalls: calls, content: text);
  }

  Map<String, dynamic> _nativeTool(ToolDefinition tool) => {
        'type': 'function',
        'function': {
          'name': tool.name,
          'description': tool.description,
          'parameters': tool.inputSchema,
        },
      };

  /// Extracts the outermost JSON object/array from [raw].
  static String? _extractJson(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    text = text
        .replaceAll(RegExp(r'^```(?:json)?\s*', multiLine: true), '')
        .replaceAll(RegExp(r'```\s*$', multiLine: true), '')
        .trim();

    final objectStart = text.indexOf('{');
    final arrayStart = text.indexOf('[');
    int start;
    if (objectStart == -1 && arrayStart == -1) return null;
    if (objectStart == -1) {
      start = arrayStart;
    } else if (arrayStart == -1) {
      start = objectStart;
    } else {
      start = objectStart < arrayStart ? objectStart : arrayStart;
    }

    final open = text[start];
    final close = open == '{' ? '}' : ']';
    final end = text.lastIndexOf(close);
    if (end <= start) return null;
    return text.substring(start, end + 1);
  }
}
