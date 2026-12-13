// Ghost — OpenVINO AI (`openvino-genai`) provider.
//
// Custom `openvino-genai` FastAPI servers expose an OpenAI-compatible
// `/v1/chat/completions` endpoint, but often stream raw model-specific markup
// in `content` instead of structured OpenAI `tool_calls`, and may leak stop /
// turn tokens:
//   - Gemma 4: `<|tool_call>call:fn{key:<|"|>val<|"|>}<tool_call|>`,
//              `<|thought>...<thought|>`, `<turn|>`, `<|tool_response>`
//   - Qwen 3 / 3.5: `<tool_call><function=fn><parameter=k>v</parameter></function></tool_call>`,
//                   `<tool_call>{"name":"fn","arguments":{...}}</tool_call>`,
//                   `<think>...</think>`, `<|im_end|>`
//
// This provider extends [OpenAIProvider] with:
//   1. A streaming tag filter ([OpenVinoStreamFilter]) so raw markup never
//      flashes into the chat UI while normal text still streams live.
//   2. A post-response parser ([OpenVinoResponseParser]) that extracts inline
//      tool calls and reasoning blocks and strips leaked control tokens.

import 'dart:convert';

import '../../models/message.dart';
import '../../models/provider.dart';
import 'openai.dart';

/// OpenVINO AI provider with Gemma 4 & Qwen 3.5 inline tool-call and
/// control-token handling.
class OpenVinoProvider extends OpenAIProvider {
  OpenVinoProvider({
    required super.baseUrl,
    required super.model,
    super.apiKey = 'openvino',
    String? displayName,
    String? providerId,
    super.numCtx,
    super.httpClient,
  }) : super(
          displayName: displayName ?? 'OpenVINO AI (Local)',
          providerId: providerId ?? 'openvino',
        );

  @override
  Future<AIResponse> chat({
    required List<Message> messages,
    String? systemPrompt,
    int maxTokens = 4096,
    double temperature = 0.7,
    List<ToolDefinition>? tools,
    int? numCtx,
    ThinkingEffort? thinkingEffort,
    void Function(String chunk)? onPartialResponse,
  }) async {
    final filter = onPartialResponse != null
        ? OpenVinoStreamFilter(onPartialResponse)
        : null;
    try {
      final raw = await super.chat(
        messages: messages,
        systemPrompt: systemPrompt,
        maxTokens: maxTokens,
        temperature: temperature,
        tools: tools,
        numCtx: numCtx,
        thinkingEffort: thinkingEffort,
        onPartialResponse: filter != null ? filter.add : null,
      );
      filter?.flush();
      return OpenVinoResponseParser.normalize(raw);
    } finally {
      filter?.flush();
    }
  }
}

/// Filters Gemma 4 and Qwen 3/3.5 special tags out of live streamed text chunks
/// without delaying normal prose or breaking non-special `<...>` text (HTML,
/// comparisons).
class OpenVinoStreamFilter {
  OpenVinoStreamFilter(this._onText);

  final void Function(String chunk) _onText;

  static const Map<String, String> _blockTags = {
    '<|tool_call>': '<tool_call|>',
    '<tool_call>': '</tool_call>',
    '<|thought>': '<thought|>',
    '<think>': '</think>',
    '<|tool_response>': '<tool_response|>',
  };

  static const List<String> _standaloneTokens = [
    '<turn|>',
    '<|turn>',
    '<|im_end|>',
    '<|im_start|>',
    '<|endoftext|>',
    '<end_of_turn>',
    '<start_of_turn>',
    '<tool_call|>',
    '</tool_call>',
    '<tool_response|>',
    '<thought|>',
    '</think>',
  ];

  static final List<String> _allTags = [
    ..._blockTags.keys,
    ..._standaloneTokens,
  ];

  String _pending = '';
  String? _suppressUntil;
  bool _flushed = false;

  /// Feeds the next streamed chunk into the filter.
  void add(String chunk) {
    if (chunk.isEmpty) return;
    _flushed = false;
    _pending += chunk;
    _drain();
  }

  /// Flushes any trailing non-tag buffered text at stream completion.
  void flush() {
    if (_flushed) return;
    _flushed = true;
    if (_suppressUntil == null && _pending.isNotEmpty) {
      // Only emit if it isn't an incomplete special tag tail.
      if (!_isPrefixOfAnyTag(_pending)) {
        _onText(_pending);
      } else if (_pending == '<') {
        _onText(_pending);
      }
    }
    _pending = '';
  }

  void _drain() {
    while (_pending.isNotEmpty) {
      if (_suppressUntil != null) {
        final closeTag = _suppressUntil!;
        final closeIdx = _pending.indexOf(closeTag);
        if (closeIdx >= 0) {
          _pending = _pending.substring(closeIdx + closeTag.length);
          _suppressUntil = null;
          continue;
        }
        // Keep only the longest possible prefix of `closeTag` across chunks.
        final keep = closeTag.length - 1;
        if (_pending.length > keep) {
          _pending = _pending.substring(_pending.length - keep);
        }
        return;
      }

      final lt = _pending.indexOf('<');
      if (lt < 0) {
        _onText(_pending);
        _pending = '';
        return;
      }
      if (lt > 0) {
        _onText(_pending.substring(0, lt));
        _pending = _pending.substring(lt);
      }

      // Now `_pending` starts with '<'. Check for exact block openings first.
      String? matchedBlock;
      for (final openTag in _blockTags.keys) {
        if (_pending.startsWith(openTag)) {
          matchedBlock = openTag;
          break;
        }
      }
      if (matchedBlock != null) {
        _pending = _pending.substring(matchedBlock.length);
        _suppressUntil = _blockTags[matchedBlock];
        continue;
      }

      // Check standalone control tokens.
      String? matchedStandalone;
      for (final token in _standaloneTokens) {
        if (_pending.startsWith(token)) {
          matchedStandalone = token;
          break;
        }
      }
      if (matchedStandalone != null) {
        _pending = _pending.substring(matchedStandalone.length);
        continue;
      }

      // Wait for more characters if `_pending` could still become a known tag.
      if (_isPrefixOfAnyTag(_pending)) {
        return;
      }

      // Not a special tag: emit '<' and continue scanning the remainder.
      _onText('<');
      _pending = _pending.substring(1);
    }
  }

  static bool _isPrefixOfAnyTag(String candidate) {
    for (final tag in _allTags) {
      if (tag.startsWith(candidate)) return true;
    }
    return false;
  }
}

/// Parses raw OpenVINO (Gemma 4 / Qwen 3 & 3.5) model output into structured
/// [AIResponse] fields.
class OpenVinoResponseParser {
  OpenVinoResponseParser._();

  static final RegExp _gemmaThoughtRe = RegExp(
    r'<\|thought>([\s\S]*?)(?:<thought\|>|$)',
  );
  static final RegExp _qwenThinkRe = RegExp(
    r'<think>([\s\S]*?)(?:</think>|$)',
  );
  static final RegExp _gemmaToolCallRe = RegExp(
    r'<\|tool_call>([\s\S]*?)(?:<tool_call\|>|$)',
  );
  static final RegExp _qwenToolCallRe = RegExp(
    r'<tool_call>([\s\S]*?)(?:</tool_call>|$)',
  );
  static final RegExp _toolResponseRe = RegExp(
    r'<\|tool_response>[\s\S]*?(?:<tool_response\|>|$)',
  );
  static final RegExp _qwenFunctionRe = RegExp(
    r'<function=([^>\s]+)\s*>([\s\S]*?)</function>',
  );
  static final RegExp _qwenParamRe = RegExp(
    r'<parameter=([^>\s]+)\s*>([\s\S]*?)</parameter>',
  );
  static final RegExp _controlTokensRe = RegExp(
    r'(<turn\|>|<\|turn>|<\|im_end\|>|<\|im_start\|>|<\|endoftext\|>|<end_of_turn>|<start_of_turn>|<tool_call\|>|</tool_call>|<tool_response\|>|<thought\|>|</think>)',
  );

  /// Normalizes [response] by extracting inline tool calls (when the server
  /// did not return structured `tool_calls`), extracting thought/think blocks
  /// into `reasoningContent`, and stripping leaked special tokens.
  static AIResponse normalize(AIResponse response) {
    var working = response.content;
    final reasoningParts = <String>[
      if (response.reasoningContent != null &&
          response.reasoningContent!.trim().isNotEmpty)
        response.reasoningContent!.trim(),
    ];

    working = working.replaceAllMapped(_gemmaThoughtRe, (m) {
      final thought = (m.group(1) ?? '').trim();
      if (thought.isNotEmpty) reasoningParts.add(thought);
      return '';
    });

    working = working.replaceAllMapped(_qwenThinkRe, (m) {
      final thought = (m.group(1) ?? '').trim();
      if (thought.isNotEmpty) reasoningParts.add(thought);
      return '';
    });

    final extractedCalls = <ToolCall>[];
    var callIndex = 0;

    if (response.toolCalls.isEmpty) {
      working = working.replaceAllMapped(_gemmaToolCallRe, (m) {
        final rawBody = (m.group(1) ?? '').trim();
        final parsed = _parseGemmaToolCall(rawBody, callIndex);
        if (parsed != null) {
          extractedCalls.add(parsed);
          callIndex++;
        }
        return '';
      });

      working = working.replaceAllMapped(_qwenToolCallRe, (m) {
        final rawBody = (m.group(1) ?? '').trim();
        final parsedList = _parseQwenToolCalls(rawBody, callIndex);
        if (parsedList.isNotEmpty) {
          extractedCalls.addAll(parsedList);
          callIndex += parsedList.length;
        }
        return '';
      });
    } else {
      // Structured tool_calls are already present: still clean leaked tags.
      working = working
          .replaceAll(_gemmaToolCallRe, '')
          .replaceAll(_qwenToolCallRe, '');
    }

    working = working
        .replaceAll(_toolResponseRe, '')
        .replaceAll(_controlTokensRe, '')
        .trim();

    final finalToolCalls =
        response.toolCalls.isNotEmpty ? response.toolCalls : extractedCalls;
    final finalReasoning =
        reasoningParts.isNotEmpty ? reasoningParts.join('\n\n') : null;
    final finalStopReason =
        extractedCalls.isNotEmpty ? 'tool_calls' : response.stopReason;

    return AIResponse(
      content: working,
      reasoningContent: finalReasoning,
      toolCalls: finalToolCalls,
      stopReason: finalStopReason,
      usage: response.usage,
    );
  }

  /// Parses Gemma 4 inline tool call body:
  /// `call:fn_name{key:<|"|>val<|"|>, count:2}` or `call:default_api:fn_name{}`.
  static ToolCall? _parseGemmaToolCall(String body, int index) {
    var trimmed = body.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('call:')) {
      trimmed = trimmed.substring(5).trim();
    }
    if (trimmed.isEmpty) return null;

    final braceIdx = trimmed.indexOf('{');
    String rawName;
    Map<String, dynamic> arguments = {};

    if (braceIdx < 0) {
      rawName = trimmed.trim();
    } else {
      rawName = trimmed.substring(0, braceIdx).trim();
      final argsText = trimmed.substring(braceIdx).trim();
      final parsed = _GemmaValueParser(argsText).parseObject();
      if (parsed != null) {
        arguments = parsed;
      }
    }

    // Strip standard Gemma namespace prefix `default_api:` when present.
    if (rawName.startsWith('default_api:')) {
      rawName = rawName.substring('default_api:'.length);
    }
    rawName = rawName.trim();
    if (rawName.isEmpty) return null;

    return ToolCall(
      id: 'call_ov_$index',
      name: rawName,
      arguments: arguments,
    );
  }

  /// Parses Qwen 3.5 XML (`<function=name><parameter=k>v</parameter></function>`)
  /// or Qwen/Hermes JSON (`{"name": "...", "arguments": {...}}`) tool calls.
  static List<ToolCall> _parseQwenToolCalls(String body, int startIndex) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return const [];

    final fnMatches = _qwenFunctionRe.allMatches(trimmed).toList();
    if (fnMatches.isNotEmpty) {
      final calls = <ToolCall>[];
      var idx = startIndex;
      for (final match in fnMatches) {
        final name = (match.group(1) ?? '').trim();
        if (name.isEmpty) continue;
        final inner = match.group(2) ?? '';
        final args = <String, dynamic>{};
        for (final param in _qwenParamRe.allMatches(inner)) {
          final key = (param.group(1) ?? '').trim();
          if (key.isEmpty) continue;
          final rawVal = (param.group(2) ?? '').trim();
          args[key] = _coerceParameterValue(rawVal);
        }
        calls.add(ToolCall(id: 'call_ov_$idx', name: name, arguments: args));
        idx++;
      }
      return calls;
    }

    // Fallback: JSON-encoded tool call inside `<tool_call>...</tool_call>`.
    try {
      final decoded = jsonDecode(trimmed);
      final items = decoded is List ? decoded : [decoded];
      final calls = <ToolCall>[];
      var idx = startIndex;
      for (final item in items) {
        if (item is! Map) continue;
        final name = (item['name'] ?? '').toString().trim();
        if (name.isEmpty) continue;
        final rawArgs = item['arguments'] ?? item['parameters'];
        Map<String, dynamic> args = {};
        if (rawArgs is Map) {
          args = Map<String, dynamic>.from(rawArgs);
        } else if (rawArgs is String && rawArgs.trim().isNotEmpty) {
          try {
            final parsedArgs = jsonDecode(rawArgs);
            if (parsedArgs is Map) {
              args = Map<String, dynamic>.from(parsedArgs);
            }
          } catch (_) {}
        }
        calls.add(ToolCall(id: 'call_ov_$idx', name: name, arguments: args));
        idx++;
      }
      return calls;
    } catch (_) {
      return const [];
    }
  }

  static dynamic _coerceParameterValue(String raw) {
    if (raw.isEmpty) return '';
    if (raw == 'true') return true;
    if (raw == 'false') return false;
    if (raw == 'null') return null;
    if ((raw.startsWith('{') && raw.endsWith('}')) ||
        (raw.startsWith('[') && raw.endsWith(']'))) {
      try {
        return jsonDecode(raw);
      } catch (_) {
        return raw;
      }
    }
    final asInt = int.tryParse(raw);
    if (asInt != null && asInt.toString() == raw) return asInt;
    final asDouble = double.tryParse(raw);
    if (asDouble != null && RegExp(r'^-?\d+\.\d+$').hasMatch(raw)) {
      return asDouble;
    }
    return raw;
  }
}

/// Minimal recursive-descent parser for Gemma 4 tool-call argument objects:
/// `{location:<|"|>Zürich<|"|>, days:3, nested:{unit:<|"|>C<|"|>}}`.
class _GemmaValueParser {
  _GemmaValueParser(this._src);

  static const String _gemmaQuote = '<|"|>';

  final String _src;
  int _pos = 0;

  Map<String, dynamic>? parseObject() {
    _skipWs();
    if (!_consume('{')) return null;
    final result = <String, dynamic>{};
    _skipWs();
    if (_consume('}')) return result;

    while (_pos < _src.length) {
      _skipWs();
      final key = _parseKey();
      if (key == null || key.isEmpty) break;
      _skipWs();
      if (!_consume(':')) break;
      _skipWs();
      final value = _parseValue();
      result[key] = value;
      _skipWs();
      if (_consume(',')) continue;
      _consume('}');
      break;
    }
    return result;
  }

  List<dynamic> _parseArray() {
    _consume('[');
    final result = <dynamic>[];
    _skipWs();
    if (_consume(']')) return result;

    while (_pos < _src.length) {
      _skipWs();
      result.add(_parseValue());
      _skipWs();
      if (_consume(',')) continue;
      _consume(']');
      break;
    }
    return result;
  }

  String? _parseKey() {
    if (_startsWith(_gemmaQuote)) return _parseGemmaString();
    if (_startsWith('"')) return _parseJsonString();
    final start = _pos;
    while (_pos < _src.length) {
      final ch = _src[_pos];
      if (ch == ':' || ch == '}' || ch == ',' || ch.trim().isEmpty) break;
      _pos++;
    }
    return _src.substring(start, _pos).trim();
  }

  dynamic _parseValue() {
    _skipWs();
    if (_pos >= _src.length) return null;
    if (_startsWith(_gemmaQuote)) return _parseGemmaString();
    if (_startsWith('"')) return _parseJsonString();
    if (_startsWith('{')) return parseObject() ?? <String, dynamic>{};
    if (_startsWith('[')) return _parseArray();

    final start = _pos;
    while (_pos < _src.length) {
      final ch = _src[_pos];
      if (ch == ',' || ch == '}' || ch == ']') break;
      _pos++;
    }
    final token = _src.substring(start, _pos).trim();
    if (token == 'true') return true;
    if (token == 'false') return false;
    if (token == 'null') return null;
    final asInt = int.tryParse(token);
    if (asInt != null) return asInt;
    final asDouble = double.tryParse(token);
    if (asDouble != null) return asDouble;
    return token;
  }

  String _parseGemmaString() {
    _pos += _gemmaQuote.length;
    final end = _src.indexOf(_gemmaQuote, _pos);
    if (end < 0) {
      final rest = _src.substring(_pos);
      _pos = _src.length;
      return rest;
    }
    final value = _src.substring(_pos, end);
    _pos = end + _gemmaQuote.length;
    return value;
  }

  String _parseJsonString() {
    final start = _pos;
    _pos++; // opening '"'
    final buf = StringBuffer();
    while (_pos < _src.length) {
      final ch = _src[_pos++];
      if (ch == r'\' && _pos < _src.length) {
        final esc = _src[_pos++];
        switch (esc) {
          case 'n':
            buf.write('\n');
          case 'r':
            buf.write('\r');
          case 't':
            buf.write('\t');
          case '"':
            buf.write('"');
          case r'\':
            buf.write(r'\');
          default:
            buf.write(esc);
        }
      } else if (ch == '"') {
        return buf.toString();
      } else {
        buf.write(ch);
      }
    }
    return _src.substring(start + 1);
  }

  void _skipWs() {
    while (_pos < _src.length && _src[_pos].trim().isEmpty) {
      _pos++;
    }
  }

  bool _startsWith(String prefix) =>
      _pos + prefix.length <= _src.length &&
      _src.substring(_pos, _pos + prefix.length) == prefix;

  bool _consume(String token) {
    if (!_startsWith(token)) return false;
    _pos += token.length;
    return true;
  }
}
