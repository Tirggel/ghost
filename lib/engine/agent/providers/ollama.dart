// Ghost — Native Ollama provider (`/api/chat`, `/api/generate`, `/api/embed`).
//
// The generic [OpenAIProvider] talks to Ollama's OpenAI-compatible endpoint,
// which ignores Ollama-specific options such as `num_ctx` and cannot do FIM.
// This provider uses the native API:
//  * chat:     POST /api/chat      (streaming NDJSON, `tools`, `format`, options)
//  * FIM:      POST /api/generate  (`prompt` + `suffix`, `raw: true`)
//  * embed:    POST /api/embed     (fallback /api/embeddings)

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import '../../infra/errors.dart';
import '../../models/message.dart';
import '../../models/provider.dart';
import '../../coding/inference_endpoint.dart';
import 'envelope_stream_extractor.dart';
import 'http_client_pool.dart';
import 'schema_adapter.dart';
import 'model_capability_resolver.dart';
import 'model_catalog_filter.dart';
import 'stream_chunk_coalescer.dart';

final _log = Logger('Ghost.OllamaProvider');

/// Ollama native API provider.
class OllamaProvider implements AIModelProvider, FimCapable {
  OllamaProvider({
    required this.baseUrl,
    required this.model,
    this.apiKey = 'ollama',
    this.numCtx = 8192,
    this.schemaMode = SchemaMode.nativeTools,
    this.timeoutMs = 120000,
    this.defaultTemperature = 0.1,
    this.defaultMaxTokens = 2048,
    this.supportsTools = true,
    this.maxToolCalls = ToolSchemaAdapter.defaultMaxToolCalls,
    String? displayName,
    String? providerId,
    this.adapter = const ToolSchemaAdapter(),
    http.Client? httpClient,
  })  : _displayName = displayName,
        _providerId = providerId ?? 'ollama',
        _httpClient = httpClient;

  final String baseUrl;
  final String apiKey;
  final int numCtx;
  final SchemaMode schemaMode;
  final int timeoutMs;
  final double defaultTemperature;
  final int defaultMaxTokens;
  final bool supportsTools;

  /// Upper bound of tool calls per answer (2 for local endpoints).
  final int maxToolCalls;
  final ToolSchemaAdapter adapter;
  final String? _displayName;
  final String _providerId;
  final http.Client? _httpClient;

  http.Client get _client => _httpClient ?? ProviderHttpPool.shared;

  final String model;

  @override
  String get providerId => _providerId;

  @override
  String get modelId => model;

  @override
  String get displayName => _displayName ?? 'Ollama ($model)';

  @override
  bool get supportsChat => true;

  @override
  ModelCapabilities get capabilities =>
      ModelCapabilityResolver.curated(providerId, modelId) ??
      ModelCapabilities.textOnly();

  /// Ollama's `images` array only carries images.
  @override
  Set<AttachmentKind> get supportedAttachmentKinds =>
      const {AttachmentKind.image};

  String get _base {
    var url = baseUrl.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  Duration get _timeout => Duration(milliseconds: timeoutMs);

  @override
  Future<AIResponse> chat({
    required List<Message> messages,
    String? systemPrompt,
    int maxTokens = 4096,
    double temperature = 0.7,
    List<ToolDefinition>? tools,
    ThinkingEffort? thinkingEffort,
    void Function(String chunk)? onPartialResponse,
  }) async {
    final toolDefs = tools ?? const <ToolDefinition>[];
    final enforcement = adapter.build(
      tools: toolDefs,
      mode: schemaMode,
      supportsTools: supportsTools,
      maxToolCalls: maxToolCalls,
    );

    final apiMessages = <Map<String, dynamic>>[];
    if (systemPrompt != null && systemPrompt.trim().isNotEmpty) {
      apiMessages.add({'role': 'system', 'content': systemPrompt});
    }
    apiMessages.addAll(_convertMessages(messages));

    final options = <String, dynamic>{
      'temperature': temperature == 0.7 ? defaultTemperature : temperature,
      'num_ctx': numCtx,
    };
    if (maxTokens > 0) {
      options['num_predict'] = maxTokens == 4096 ? defaultMaxTokens : maxTokens;
    }

    final thinkingSupport =
        ThinkingSupportResolver.resolve(_providerId, modelId);
    final effectiveEffort =
        (thinkingEffort != null && thinkingEffort != ThinkingEffort.auto)
            ? thinkingSupport.clamp(thinkingEffort)
            : null;
    dynamic ollamaThinkParam;
    if (effectiveEffort == ThinkingEffort.off) {
      ollamaThinkParam = false;
    } else if (effectiveEffort != null &&
        effectiveEffort != ThinkingEffort.auto &&
        thinkingSupport.supported) {
      ollamaThinkParam = model.toLowerCase().contains('gpt-oss')
          ? effectiveEffort.openaiApiValue
          : true;
    }

    final body = <String, dynamic>{
      'model': model,
      'messages': apiMessages,
      'stream': onPartialResponse != null,
      'options': options,
      if (ollamaThinkParam != null) 'think': ollamaThinkParam,
      if (enforcement.mode == SchemaMode.nativeTools &&
          enforcement.nativeTools.isNotEmpty)
        'tools': enforcement.nativeTools,
      if (enforcement.mode == SchemaMode.jsonSchema &&
          enforcement.jsonSchema != null)
        'format': enforcement.jsonSchema,
    };

    _log.fine(
      'Ollama chat ($model, ctx $numCtx, mode ${enforcement.mode.name})',
    );

    if (onPartialResponse == null) {
      final data = await _postJson('/api/chat', body);
      return _parseChatResponse(data, enforcement.mode);
    }

    return _streamChat(body, onPartialResponse, enforcement.mode);
  }

  Future<AIResponse> _streamChat(
    Map<String, dynamic> body,
    void Function(String chunk) onPartialResponse,
    SchemaMode mode,
  ) async {
    final client = _client;
    final coalescer = StreamChunkCoalescer(onPartialResponse);
    final extractor = EnvelopeContentStreamExtractor();
    final contentBuffer = StringBuffer();
    final reasoningBuffer = StringBuffer();
    final toolCalls = <ToolCall>[];
    TokenUsage? usage;
    String? finishReason;

    try {
      final request = http.Request('POST', Uri.parse('$_base/api/chat'))
        ..headers.addAll({
          'content-type': 'application/json',
          'Accept': 'application/x-ndjson',
          if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
        })
        ..body = jsonEncode(body);

      final streamedResponse = await client.send(request).timeout(
            _timeout,
            onTimeout: () => throw TimeoutException(
              'Ollama (/api/chat) timed out after ${timeoutMs}ms',
            ),
          );

      if (streamedResponse.statusCode != 200) {
        final errorBody = await streamedResponse.stream.bytesToString();
        throw ProviderError(
          'Ollama error (${streamedResponse.statusCode}): $errorBody',
          provider: _providerId,
        );
      }

      await for (final line in streamedResponse.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())) {
        final trimmed = line.trim();
        if (trimmed.isEmpty) continue;
        Map<String, dynamic> data;
        try {
          data = jsonDecode(trimmed) as Map<String, dynamic>;
        } catch (_) {
          continue;
        }

        if (data['error'] != null) {
          throw ProviderError(
            'Ollama error: ${data['error']}',
            provider: _providerId,
          );
        }

        final message = data['message'];
        if (message is Map) {
          final calls = message['tool_calls'];
          if (calls is List) {
            for (final call in calls) {
              final parsed = _parseToolCall(call);
              if (parsed != null) toolCalls.add(parsed);
            }
          }
          final content = message['content'];
          if (content is String && content.isNotEmpty) {
            contentBuffer.write(content);
            if (mode == SchemaMode.nativeTools || toolCalls.isNotEmpty) {
              coalescer.add(content);
            } else {
              final visibleDelta = extractor.addChunk(content);
              if (visibleDelta.isNotEmpty) {
                coalescer.add(visibleDelta);
              }
            }
          }
          final thinking = message['thinking'];
          if (thinking is String && thinking.isNotEmpty) {
            reasoningBuffer.write(thinking);
          }
        }

        if (data['done'] == true) {
          finishReason = data['done_reason']?.toString();
          final promptCount = data['prompt_eval_count'];
          final evalCount = data['eval_count'];
          if (promptCount is num || evalCount is num) {
            usage = TokenUsage(
              inputTokens: (promptCount as num?)?.toInt() ?? 0,
              outputTokens: (evalCount as num?)?.toInt() ?? 0,
            );
          }
        }
      }

      final rawContent = contentBuffer.toString();
      final envelope = (mode == SchemaMode.nativeTools || toolCalls.isNotEmpty)
          ? EnvelopeParseResult(content: rawContent)
          : adapter.parseEnvelope(rawContent);

      return AIResponse(
        content: mode == SchemaMode.nativeTools
            ? rawContent
            : (envelope.content.isNotEmpty ? envelope.content : rawContent),
        reasoningContent:
            reasoningBuffer.isEmpty ? null : reasoningBuffer.toString(),
        toolCalls: toolCalls.isNotEmpty ? toolCalls : envelope.toolCalls,
        usage: usage,
        stopReason: finishReason,
      );
    } finally {
      coalescer.close();
    }
  }

  AIResponse _parseChatResponse(Map<String, dynamic> data, SchemaMode mode) {
    if (data['error'] != null) {
      throw ProviderError(
        'Ollama error: ${data['error']}',
        provider: _providerId,
      );
    }
    final message = (data['message'] is Map)
        ? Map<String, dynamic>.from(data['message'] as Map)
        : <String, dynamic>{};
    final rawContent = (message['content'] as String?) ?? '';
    final toolCalls = <ToolCall>[];
    final calls = message['tool_calls'];
    if (calls is List) {
      for (final call in calls) {
        final parsed = _parseToolCall(call);
        if (parsed != null) toolCalls.add(parsed);
      }
    }

    final envelope = (mode == SchemaMode.nativeTools || toolCalls.isNotEmpty)
        ? EnvelopeParseResult(content: rawContent)
        : adapter.parseEnvelope(rawContent);

    final promptCount = data['prompt_eval_count'];
    final evalCount = data['eval_count'];

    return AIResponse(
      content: mode == SchemaMode.nativeTools
          ? rawContent
          : (envelope.content.isNotEmpty ? envelope.content : rawContent),
      reasoningContent: message['thinking'] as String?,
      toolCalls: toolCalls.isNotEmpty ? toolCalls : envelope.toolCalls,
      usage: (promptCount is num || evalCount is num)
          ? TokenUsage(
              inputTokens: (promptCount as num?)?.toInt() ?? 0,
              outputTokens: (evalCount as num?)?.toInt() ?? 0,
            )
          : null,
      stopReason: data['done_reason']?.toString(),
    );
  }

  ToolCall? _parseToolCall(Object? raw) {
    if (raw is! Map) return null;
    final fn = raw['function'] is Map ? raw['function'] as Map : raw;
    final name = (fn['name'] ?? '').toString().trim();
    if (name.isEmpty) return null;
    var args = fn['arguments'];
    if (args is String) {
      try {
        args = jsonDecode(args);
      } catch (_) {
        args = <String, dynamic>{};
      }
    }
    return ToolCall(
      id: 'call_${DateTime.now().microsecondsSinceEpoch}_${name.hashCode}',
      name: name,
      arguments: args is Map
          ? Map<String, dynamic>.from(args)
          : <String, dynamic>{},
    );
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
                  'function': {
                    'name': map['name'],
                    'arguments': map['arguments'] ?? <String, dynamic>{},
                  },
                };
              })
              .toList(),
        });
        continue;
      }

      if (m.role == 'tool') {
        result.add({
          'role': 'tool',
          'content': m.content,
          if (m.metadata['tool_name'] != null)
            'tool_name': m.metadata['tool_name'],
        });
        continue;
      }

      final message = <String, dynamic>{
        'role': m.role,
        'content': m.content,
      };
      if (m.role == 'user' && m.attachments.isNotEmpty) {
        final images = m.attachments
            .where((a) => a.mimeType.startsWith('image/'))
            .map((a) => a.data)
            .toList();
        if (images.isNotEmpty) message['images'] = images;
      }
      result.add(message);
    }
    return result;
  }

  @override
  Future<List<double>> embed(String text, {String? model}) async {
    final embedModel = model ?? this.model;
    try {
      final data = await _postJson('/api/embed', {
        'model': embedModel,
        'input': text,
      });
      final embeddings = data['embeddings'];
      if (embeddings is List && embeddings.isNotEmpty) {
        final first = embeddings.first;
        if (first is List) {
          return first.map((e) => (e as num).toDouble()).toList();
        }
      }
      return const [];
    } on ProviderError {
      // Older Ollama servers only expose /api/embeddings.
      final data = await _postJson('/api/embeddings', {
        'model': embedModel,
        'prompt': text,
      });
      final embedding = data['embedding'];
      if (embedding is List) {
        return embedding.map((e) => (e as num).toDouble()).toList();
      }
      return const [];
    }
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
    final data = await _postJson(
      '/api/generate',
      {
        'model': model,
        'prompt': prefix,
        if (suffix != null && suffix.isNotEmpty) 'suffix': suffix,
        'raw': true,
        'stream': false,
        'options': {
          'temperature': temperature,
          'num_predict': maxTokens,
          'num_ctx': numCtx,
        },
      },
      timeout: timeout,
    );
    stopwatch.stop();
    return FimResult(
      text: (data['response'] as String?) ?? '',
      modelId: model,
      providerId: _providerId,
      elapsedMs: stopwatch.elapsedMilliseconds,
    );
  }

  Future<Map<String, dynamic>> _postJson(
    String path,
    Map<String, dynamic> body, {
    Duration? timeout,
  }) async {
    final uri = Uri.parse('$_base$path');
    final response = await _client
        .post(
          uri,
          headers: {
            'content-type': 'application/json',
            'Accept': 'application/json',
            if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
          },
          body: jsonEncode(body),
        )
        .timeout(
          timeout ?? _timeout,
          onTimeout: () => throw TimeoutException(
            'Ollama ($path) timed out after ${(timeout ?? _timeout).inMilliseconds}ms',
          ),
        );

    if (response.statusCode != 200) {
      throw ProviderError(
        'Ollama error (${response.statusCode}): ${response.body}',
        provider: _providerId,
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw ProviderError(
        'Ollama returned an unexpected payload for $path',
        provider: _providerId,
      );
    }
    return decoded;
  }

  @override
  Future<bool> isAvailable() async {
    if (baseUrl.trim().isEmpty) return false;
    try {
      final response = await _client
          .get(Uri.parse('$_base/api/tags'))
          .timeout(const Duration(milliseconds: 500));
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> testConnection() async {
    final response = await _client
        .get(Uri.parse('$_base/api/tags'))
        .timeout(const Duration(seconds: 5));
    if (response.statusCode != 200) {
      throw ProviderError(
        'Ollama connection failed (${response.statusCode}): ${response.body}',
        provider: _providerId,
      );
    }
  }

  /// Lists installed model entries via `/api/tags`.
  static Future<List<ModelCatalogEntry>> listModelEntries({
    String baseUrl = 'http://localhost:11434',
    http.Client? httpClient,
  }) async {
    var url = baseUrl.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    if (url.endsWith('/v1')) {
      url = url.substring(0, url.length - 3);
    }
    final client = httpClient ?? ProviderHttpPool.shared;
    final response = await client
        .get(Uri.parse('$url/api/tags'))
        .timeout(const Duration(seconds: 5));
    if (response.statusCode != 200) return const [];
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final models = data['models'];
    if (models is! List) return const [];
    return models
        .whereType<Map>()
        .map((m) => (m['name'] ?? m['model'] ?? '').toString())
        .where((name) => name.isNotEmpty)
        .map((name) => ModelCatalogEntry(id: name))
        .toList();
  }

  /// Lists installed models via `/api/tags`.
  static Future<List<String>> listModels({
    String baseUrl = 'http://localhost:11434',
    http.Client? httpClient,
    ModelListPurpose purpose = ModelListPurpose.chat,
  }) async {
    final entries = await listModelEntries(
      baseUrl: baseUrl,
      httpClient: httpClient,
    );
    return ModelCatalogFilter.filterAndSort(
      provider: 'ollama',
      entries: entries,
      purpose: purpose,
    );
  }
}
