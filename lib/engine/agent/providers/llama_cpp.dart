// Ghost — llama.cpp (`llama-server`) provider.
//
// llama.cpp is OpenAI-compatible for chat (`/v1/chat/completions`) but adds
// GBNF grammars and native FIM (`/infill`). In `native_tools` mode this provider
// delegates to [OpenAIProvider]; in `json_schema`/`gbnf` mode it uses the shared
// tool-call envelope with constrained decoding.

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import '../../infra/errors.dart';
import '../../models/message.dart';
import '../../models/provider.dart';
import '../../coding/inference_endpoint.dart';
import 'envelope_stream_extractor.dart';
import 'openai.dart';
import 'schema_adapter.dart';
import 'model_capability_resolver.dart';
import 'stream_chunk_coalescer.dart';

final _log = Logger('Ghost.LlamaCppProvider');

/// llama.cpp `llama-server` provider (chat, constrained decoding, `/infill`).
class LlamaCppProvider extends OpenAIProvider implements FimCapable {
  LlamaCppProvider({
    required String baseUrl,
    required String model,
    this.schemaMode = SchemaMode.nativeTools,
    this.timeoutMs = 180000,
    this.defaultTemperature = 0.1,
    this.defaultMaxTokens = 2048,
    int? numCtx,
    this.maxToolCalls = ToolSchemaAdapter.defaultMaxToolCalls,
    this.adapter = const ToolSchemaAdapter(),
    String? providerId,
    String? displayName,
    http.Client? httpClient,
  }) : super(
          apiKey: 'llama.cpp',
          model: model,
          baseUrl: baseUrl,
          providerId: providerId ?? 'llama_cpp',
          displayName: displayName ?? 'llama.cpp ($model)',
          numCtx: numCtx,
          httpClient: httpClient,
        );

  final SchemaMode schemaMode;
  final int timeoutMs;
  final double defaultTemperature;
  final int defaultMaxTokens;
  final ToolSchemaAdapter adapter;

  /// Upper bound of tool calls per answer (2 for local endpoints).
  final int maxToolCalls;

  Duration get _timeout => Duration(milliseconds: timeoutMs);

  /// llama.cpp serves exactly one loaded model, so its vision support is a
  /// property of the server — not of the model id. The curated table is the
  /// conservative fallback; `ProviderFactory.capabilitiesFor` additionally
  /// queries `llama-server /props`.
  @override
  ModelCapabilities get capabilities =>
      ModelCapabilityResolver.curated('llama_cpp', modelId) ??
      ModelCapabilities.textOnly();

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
    final toolDefs = tools ?? const <ToolDefinition>[];
    if (schemaMode == SchemaMode.nativeTools) {
      return super.chat(
        messages: messages,
        systemPrompt: systemPrompt,
        maxTokens: maxTokens,
        temperature: temperature,
        tools: toolDefs,
        numCtx: numCtx,
        thinkingEffort: thinkingEffort,
        onPartialResponse: onPartialResponse,
      );
    }

    return _constrainedChat(
      messages: messages,
      systemPrompt: systemPrompt,
      tools: toolDefs,
      maxTokens: maxTokens == 4096 ? defaultMaxTokens : maxTokens,
      temperature: temperature == 0.7 ? defaultTemperature : temperature,
      onPartialResponse: onPartialResponse,
    );
  }

  Future<AIResponse> _constrainedChat({
    required List<Message> messages,
    required String? systemPrompt,
    required List<ToolDefinition> tools,
    required int maxTokens,
    required double temperature,
    void Function(String chunk)? onPartialResponse,
  }) async {
    final enforcement = adapter.build(
      tools: tools,
      mode: schemaMode,
      maxToolCalls: maxToolCalls,
    );

    final apiMessages = <Map<String, dynamic>>[];
    if (systemPrompt != null && systemPrompt.trim().isNotEmpty) {
      apiMessages.add({'role': 'system', 'content': systemPrompt});
    }
    apiMessages.addAll(_convertMessages(messages));

    final baseBody = <String, dynamic>{
      'model': model,
      'messages': apiMessages,
      'max_tokens': maxTokens,
      'temperature': temperature,
      'stream': onPartialResponse != null,
    };

    // gbnf -> json_schema -> plain, each retried once on HTTP 400.
    final attempts = <SchemaMode>[
      enforcement.mode,
      if (enforcement.mode == SchemaMode.gbnf) SchemaMode.jsonSchema,
      SchemaMode.nativeTools,
    ];

    if (onPartialResponse != null) {
      return _streamConstrainedChat(
        baseBody: baseBody,
        attempts: attempts,
        enforcement: enforcement,
        onPartialResponse: onPartialResponse,
      );
    }

    SchemaMode usedMode = enforcement.mode;
    Map<String, dynamic>? data;

    for (final attempt in attempts) {
      final body = _applySchemaMode(baseBody, attempt, enforcement);
      final result = await _postChat(body);
      if (result != null) {
        data = result;
        usedMode = attempt;
        break;
      }
      _log.warning('llama.cpp rejected schema mode ${attempt.name}; retrying.');
    }

    if (data == null) {
      throw ProviderError(
        'llama.cpp chat failed (schema modes exhausted)',
        provider: providerId,
      );
    }

    final choices = data['choices'] as List<dynamic>?;
    final choice = (choices == null || choices.isEmpty) ? null : choices.first;
    final message = (choice is Map && choice['message'] is Map)
        ? Map<String, dynamic>.from(choice['message'] as Map)
        : <String, dynamic>{};
    final rawContent = (message['content'] as String?) ?? '';

    final envelope = usedMode == SchemaMode.nativeTools
        ? EnvelopeParseResult(content: rawContent)
        : adapter.parseEnvelope(rawContent);
    final content =
        envelope.content.isNotEmpty ? envelope.content : rawContent;

    final usage = data['usage'];
    return AIResponse(
      content: usedMode == SchemaMode.nativeTools ? rawContent : content,
      reasoningContent: (message['reasoning_content'] as String?) ??
          (message['reasoning'] as String?),
      toolCalls: envelope.toolCalls,
      usage: usage is Map
          ? TokenUsage(
              inputTokens: (usage['prompt_tokens'] as num?)?.toInt() ?? 0,
              outputTokens: (usage['completion_tokens'] as num?)?.toInt() ?? 0,
            )
          : null,
      stopReason: choice is Map ? choice['finish_reason']?.toString() : null,
    );
  }

  Map<String, dynamic> _applySchemaMode(
    Map<String, dynamic> baseBody,
    SchemaMode attempt,
    SchemaEnforcement enforcement,
  ) {
    final body = Map<String, dynamic>.from(baseBody);
    if (attempt == SchemaMode.gbnf && enforcement.gbnf != null) {
      body['grammar'] = enforcement.gbnf;
    } else if (attempt == SchemaMode.jsonSchema &&
        enforcement.jsonSchema != null) {
      body['response_format'] = {
        'type': 'json_schema',
        'json_schema': {
          'name': 'ghost_tools',
          'schema': enforcement.jsonSchema,
          'strict': false,
        },
      };
    }
    return body;
  }

  void _throwIfContextOverflow(String body) {
    final lower = body.toLowerCase();
    // A prompt overflow is not a schema-mode problem: stop immediately so the
    // agent can prune history instead of trying every fallback mode.
    if (lower.contains('exceeds the available context size') ||
        lower.contains('context size') ||
        lower.contains('n_ctx')) {
      throw ProviderError(
        'llama.cpp context_length_exceeded: the prompt exceeds the available '
        'context size ($body)',
        provider: providerId,
        code: 'context_length_exceeded',
      );
    }
  }

  Future<AIResponse> _streamConstrainedChat({
    required Map<String, dynamic> baseBody,
    required List<SchemaMode> attempts,
    required SchemaEnforcement enforcement,
    required void Function(String chunk) onPartialResponse,
  }) async {
    for (final attempt in attempts) {
      final body = _applySchemaMode(baseBody, attempt, enforcement);
      final request = http.Request('POST', Uri.parse('$baseUrl/chat/completions'))
        ..headers.addAll({
          'content-type': 'application/json',
          'Accept': 'text/event-stream',
        })
        ..body = jsonEncode(body);

      final streamedResponse = await httpClient.send(request).timeout(
        _timeout,
        onTimeout: () => throw TimeoutException(
          'llama.cpp chat timed out after ${timeoutMs}ms',
        ),
      );

      if (streamedResponse.statusCode == 400) {
        final errorBody = await streamedResponse.stream.bytesToString();
        _throwIfContextOverflow(errorBody);
        _log.fine('llama.cpp 400: $errorBody');
        _log.warning(
          'llama.cpp rejected schema mode ${attempt.name}; retrying.',
        );
        continue;
      }

      if (streamedResponse.statusCode != 200) {
        final errorBody = await streamedResponse.stream.bytesToString();
        throw ProviderError(
          'llama.cpp error (${streamedResponse.statusCode}): $errorBody',
          provider: providerId,
        );
      }

      final coalescer = StreamChunkCoalescer(onPartialResponse);
      final extractor = EnvelopeContentStreamExtractor();
      final rawContentBuffer = StringBuffer();
      final reasoningBuffer = StringBuffer();
      TokenUsage? tokenUsage;
      String? finishReason;

      try {
        await for (final line in streamedResponse.stream
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
          final trimmed = line.trim();
          if (!trimmed.startsWith('data:')) continue;
          final payload = trimmed.substring(5).trim();
          if (payload.isEmpty) continue;
          if (payload == '[DONE]') break;

          Map<String, dynamic> data;
          try {
            final decoded = jsonDecode(payload);
            if (decoded is! Map<String, dynamic>) continue;
            data = decoded;
          } catch (_) {
            continue;
          }

          final choices = data['choices'] as List<dynamic>?;
          if (choices != null && choices.isNotEmpty) {
            final choice = choices.first;
            if (choice is Map) {
              if (choice['finish_reason'] != null) {
                finishReason = choice['finish_reason']?.toString();
              }
              final delta = choice['delta'];
              if (delta is Map) {
                final chunk = delta['content'] as String?;
                if (chunk != null && chunk.isNotEmpty) {
                  rawContentBuffer.write(chunk);
                  if (attempt == SchemaMode.nativeTools) {
                    coalescer.add(chunk);
                  } else {
                    final visibleDelta = extractor.addChunk(chunk);
                    if (visibleDelta.isNotEmpty) {
                      coalescer.add(visibleDelta);
                    }
                  }
                }
                final reasoningChunk = (delta['reasoning_content'] as String?) ??
                    (delta['reasoning'] as String?);
                if (reasoningChunk != null && reasoningChunk.isNotEmpty) {
                  reasoningBuffer.write(reasoningChunk);
                }
              }
            }
          }

          final u = data['usage'];
          if (u is Map) {
            tokenUsage = TokenUsage(
              inputTokens: (u['prompt_tokens'] as num?)?.toInt() ?? 0,
              outputTokens: (u['completion_tokens'] as num?)?.toInt() ?? 0,
            );
          }
        }
      } finally {
        coalescer.close();
      }

      final rawContent = rawContentBuffer.toString();
      final envelope = attempt == SchemaMode.nativeTools
          ? EnvelopeParseResult(content: rawContent)
          : adapter.parseEnvelope(rawContent);
      final content =
          envelope.content.isNotEmpty ? envelope.content : rawContent;

      return AIResponse(
        content: attempt == SchemaMode.nativeTools ? rawContent : content,
        reasoningContent:
            reasoningBuffer.isNotEmpty ? reasoningBuffer.toString() : null,
        toolCalls: envelope.toolCalls,
        usage: tokenUsage,
        stopReason: finishReason,
      );
    }

    throw ProviderError(
      'llama.cpp chat failed (schema modes exhausted)',
      provider: providerId,
    );
  }

  /// Returns the response body, or null on HTTP 400 (unsupported field).
  Future<Map<String, dynamic>?> _postChat(Map<String, dynamic> body) async {
    final response = await httpClient
        .post(
          Uri.parse('$baseUrl/chat/completions'),
          headers: {
            'content-type': 'application/json',
            'Accept': 'application/json',
          },
          body: jsonEncode(body),
        )
        .timeout(
          _timeout,
          onTimeout: () => throw TimeoutException(
            'llama.cpp chat timed out after ${timeoutMs}ms',
          ),
        );

    if (response.statusCode == 400) {
      final body = response.body;
      _throwIfContextOverflow(body);
      _log.fine('llama.cpp 400: $body');
      return null;
    }
    if (response.statusCode != 200) {
      throw ProviderError(
        'llama.cpp error (${response.statusCode}): ${response.body}',
        provider: providerId,
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw ProviderError(
        'llama.cpp returned an unexpected payload',
        provider: providerId,
      );
    }
    return decoded;
  }

  List<Map<String, dynamic>> _convertMessages(List<Message> messages) {
    final result = <Map<String, dynamic>>[];
    for (final m in messages) {
      if (m.role == 'system') {
        if (m.content.trim().isNotEmpty) {
          result.add({'role': 'system', 'content': m.content});
        }
        continue;
      }
      if (m.role == 'tool') {
        result.add({
          'role': 'user',
          'content':
              '[TOOL RESULT ${m.metadata['tool_name'] ?? ''}]\n${m.content}',
        });
        continue;
      }
      if (m.role == 'assistant' && m.metadata.containsKey('tool_calls')) {
        final calls = m.metadata['tool_calls'] as List<dynamic>;
        result.add({
          'role': 'assistant',
          'content': m.content,
          'tool_calls': calls
              .whereType<Map>()
              .map((c) {
                final map = Map<String, dynamic>.from(c);
                return {
                  'id': map['id'] ?? 'call_0',
                  'type': 'function',
                  'function': {
                    'name': map['name'],
                    'arguments': jsonEncode(map['arguments'] ?? {}),
                  },
                };
              })
              .toList(),
        });
        continue;
      }
      result.add({'role': m.role, 'content': m.content});
    }
    return result;
  }

  /// llama.cpp root URL (strips a trailing `/v1`).
  String get _rootBase {
    var url = baseUrl.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    if (url.endsWith('/v1')) {
      url = url.substring(0, url.length - 3);
    }
    return url;
  }

  @override
  Future<FimResult> fim({
    required String prefix,
    String? suffix,
    int maxTokens = 256,
    double temperature = 0.1,
    Duration? timeout,
  }) async {
    final stopwatch = Stopwatch()..start();
    final response = await httpClient
        .post(
          Uri.parse('$_rootBase/infill'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode({
            'input_prefix': prefix,
            'input_suffix': suffix ?? '',
            'n_predict': maxTokens,
            'temperature': temperature,
            'stop': const [
              '<|fim_pad|>',
              '<|file_sep|>',
              '<|endoftext|>',
              '<|im_end|>',
            ],
          }),
        )
        .timeout(
          timeout ?? _timeout,
          onTimeout: () => throw TimeoutException(
            'llama.cpp /infill timed out',
          ),
        );

    if (response.statusCode != 200) {
      throw ProviderError(
        'llama.cpp /infill error (${response.statusCode}): ${response.body}',
        provider: providerId,
      );
    }

    final data = jsonDecode(response.body);
    final content = data is Map
        ? (data['content'] ?? data['choices']?[0]?['text'] ?? '').toString()
        : '';
    stopwatch.stop();
    return FimResult(
      text: content,
      modelId: modelId,
      providerId: providerId,
      elapsedMs: stopwatch.elapsedMilliseconds,
    );
  }

  @override
  Future<void> testConnection() async {
    final response = await httpClient
        .get(Uri.parse('$_rootBase/health'))
        .timeout(const Duration(seconds: 5));
    if (response.statusCode >= 400) {
      throw ProviderError(
        'llama.cpp health check failed (${response.statusCode})',
        provider: providerId,
      );
    }
  }

  @override
  Future<bool> isAvailable() async {
    try {
      final response = await httpClient
          .get(Uri.parse('$_rootBase/health'))
          .timeout(const Duration(milliseconds: 500));
      return response.statusCode < 500;
    } catch (_) {
      return false;
    }
  }
}
