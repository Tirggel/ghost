// Ghost — Anthropic AI Provider implementation.

import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import '../../models/message.dart';
import '../../models/provider.dart';
import '../../infra/errors.dart';
import 'http_client_pool.dart';
import 'model_capability_resolver.dart';
import 'model_catalog_filter.dart';
import 'stream_chunk_coalescer.dart';

final _log = Logger('Ghost.AnthropicProvider');

/// Implementation of Anthropic's Claude models.
class AnthropicProvider implements AIModelProvider {
  AnthropicProvider({
    required this.apiKey,
    this.model = 'claude-3-7-sonnet-20250219',
    this.apiVersion = '2023-06-01',
    this.baseUrl = 'https://api.anthropic.com/v1/messages',
    String? providerId,
    String? displayName,
    http.Client? httpClient,
    bool? enablePromptCaching,
  })  : _providerId = providerId ?? 'anthropic',
        _displayName = displayName ?? 'Anthropic Claude',
        _httpClient = httpClient,
        _enablePromptCaching =
            enablePromptCaching ?? ((providerId ?? 'anthropic') == 'anthropic');

  final String apiKey;
  final String model;
  final String apiVersion;
  final String baseUrl;
  final String _providerId;
  final String _displayName;
  final http.Client? _httpClient;
  final bool _enablePromptCaching;

  http.Client get _client => _httpClient ?? ProviderHttpPool.shared;

  @override
  String get providerId => _providerId;

  @override
  bool get supportsChat => true;

  @override
  String get modelId => model;

  @override
  String get displayName => _displayName;

  @override
  ModelCapabilities get capabilities =>
      ModelCapabilityResolver.curated(providerId, modelId) ??
      ModelCapabilities.textOnly();

  /// Ghost sends images only; Anthropic PDF `document` blocks are not wired yet.
  @override
  Set<AttachmentKind> get supportedAttachmentKinds =>
      const {AttachmentKind.image};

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
    final url = Uri.parse(baseUrl);
    final thinkingSupport =
        ThinkingSupportResolver.resolve(_providerId, modelId);
    final effectiveEffort =
        (thinkingEffort != null && thinkingEffort != ThinkingEffort.auto)
            ? thinkingSupport.clamp(thinkingEffort)
            : null;
    final enableAnthropicThinking = effectiveEffort != null &&
        effectiveEffort != ThinkingEffort.auto &&
        effectiveEffort != ThinkingEffort.off &&
        thinkingSupport.wireFormat == ThinkingWireFormat.anthropicThinking;
    final disableAnthropicThinking = effectiveEffort == ThinkingEffort.off &&
        thinkingSupport.wireFormat == ThinkingWireFormat.anthropicThinking;
    final thinkingBudget =
        enableAnthropicThinking ? effectiveEffort.anthropicBudget : 0;
    final effectiveMaxTokens = enableAnthropicThinking &&
            maxTokens <= thinkingBudget
        ? thinkingBudget + 4096
        : maxTokens;

    final body = {
      'model': model,
      'messages': () {
        final result = <Map<String, dynamic>>[];
        for (int idx = 0; idx < messages.length; idx++) {
          final m = messages[idx];
          final role = m.role == 'assistant' ? 'assistant' : 'user';

          final parts = <Map<String, dynamic>>[];

          // Handle images/attachments for user messages
          if (m.role == 'user' && m.attachments.isNotEmpty) {
            for (final a in m.attachments) {
              if (a.mimeType.startsWith('image/')) {
                parts.add({
                  'type': 'image',
                  'source': {
                    'type': 'base64',
                    'media_type': a.mimeType,
                    'data': a.data,
                  },
                });
              }
            }
          }

          // Handle text content
          if (m.content.isNotEmpty) {
            parts.add({'type': 'text', 'text': m.content});
          }

          // Handle tool calls in assistant messages ONLY if followed by tool response.
          // Completed turns loaded from storage only contain tool_calls for UI summaries.
          final hasToolFollowUp =
              idx + 1 < messages.length && messages[idx + 1].role == 'tool';
          if (hasToolFollowUp &&
              m.role == 'assistant' &&
              m.metadata.containsKey('tool_calls')) {
            final calls = m.metadata['tool_calls'] as List<dynamic>;
            for (final call in calls) {
              final c = call as Map<String, dynamic>;
              final id = c['id'] ?? 'call_${calls.indexOf(call)}';
              parts.add({
                'type': 'tool_use',
                'id': id,
                'name': c['name'],
                'input': c['arguments'],
              });
            }
          }

          // Handle tool outputs as tool_result content (Anthropic requirement)
          if (m.role == 'tool') {
            result.add({
              'role': 'user',
              'content': [
                {
                  'type': 'tool_result',
                  'tool_use_id': m.metadata['tool_call_id'] ?? 'unknown',
                  'content': m.content,
                  'is_error': m.metadata['is_error'] ?? false,
                }
              ]
            });
            continue;
          }

          // If we have no parts (e.g. empty assistant message), ensure at least one part exists
          if (parts.isEmpty && m.role == 'assistant') {
            parts.add({'type': 'text', 'text': ''});
          }

          result.add({
            'role': role,
            'content': parts.length == 1 && parts[0]['type'] == 'text'
                ? parts[0]['text']
                : parts,
          });
        }
        return result;
      }(),
      'max_tokens': effectiveMaxTokens,
      if (!enableAnthropicThinking) 'temperature': temperature,
      if (enableAnthropicThinking)
        'thinking': {
          'type': 'enabled',
          'budget_tokens': thinkingBudget,
        }
      else if (disableAnthropicThinking)
        'thinking': {'type': 'disabled'},
      if (systemPrompt != null && systemPrompt.isNotEmpty)
        'system': _enablePromptCaching
            ? [
                {
                  'type': 'text',
                  'text': systemPrompt,
                  'cache_control': {'type': 'ephemeral'},
                },
              ]
            : systemPrompt,
      if (tools != null && tools.isNotEmpty)
        'tools': [
          for (int i = 0; i < tools.length; i++)
            {
              ...tools[i].toJson(),
              if (_enablePromptCaching && i == tools.length - 1)
                'cache_control': {'type': 'ephemeral'},
            },
        ],
    };

    _log.fine('Requesting Anthropic API: $model');

    if (onPartialResponse != null) {
      return _streamChat(url, body, onPartialResponse);
    }

    final response = await _client.post(
      url,
      headers: {
        'x-api-key': apiKey,
        'anthropic-version': apiVersion,
        'content-type': 'application/json',
      },
      body: jsonEncode(body),
    ).timeout(
      const Duration(seconds: 180),
      onTimeout: () => throw TimeoutException('Request to Anthropic API ($model) timed out after 180s'),
    );

    if (response.statusCode != 200) {
      _log.severe(
          'Anthropic API error: ${response.statusCode} - ${response.body}');
      throw ProviderError(
        'Anthropic API error (${response.statusCode}): ${response.body}',
        provider: 'anthropic',
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final contentList = data['content'] as List<dynamic>;

    String textContent = '';
    final reasoningBuffer = StringBuffer();
    final toolCalls = <ToolCall>[];

    for (final item in contentList) {
      if (item['type'] == 'text') {
        textContent += (item['text'] as String);
      } else if (item['type'] == 'thinking') {
        final thinking = item['thinking'] as String?;
        if (thinking != null && thinking.isNotEmpty) {
          reasoningBuffer.write(thinking);
        }
      } else if (item['type'] == 'tool_use') {
        toolCalls.add(ToolCall(
          id: item['id'] as String,
          name: item['name'] as String,
          arguments: item['input'] as Map<String, dynamic>,
        ));
      }
    }

    final usage = (data['usage'] is Map) ? (data['usage'] as Map) : null;

    return AIResponse(
      content: textContent,
      reasoningContent:
          reasoningBuffer.isNotEmpty ? reasoningBuffer.toString() : null,
      toolCalls: toolCalls,
      stopReason: data['stop_reason'] as String?,
      usage: usage != null
          ? TokenUsage(
              inputTokens: usage['input_tokens'] as int? ?? 0,
              outputTokens: usage['output_tokens'] as int? ?? 0,
            )
          : null,
    );
  }

  Future<AIResponse> _streamChat(
    Uri url,
    Map<String, dynamic> body,
    void Function(String chunk) onPartialResponse,
  ) async {
    final coalescer = StreamChunkCoalescer(onPartialResponse);
    final contentBuffer = StringBuffer();
    final reasoningBuffer = StringBuffer();
    final toolBlocks = <int, Map<String, dynamic>>{};
    int inputTokens = 0;
    int outputTokens = 0;
    bool hasUsage = false;
    String? stopReason;

    try {
      final request = http.Request('POST', url)
        ..headers.addAll({
          'x-api-key': apiKey,
          'anthropic-version': apiVersion,
          'content-type': 'application/json',
          'Accept': 'text/event-stream',
        })
        ..body = jsonEncode({...body, 'stream': true});

      final streamedResponse = await _client.send(request).timeout(
        const Duration(seconds: 180),
        onTimeout: () => throw TimeoutException(
          'Request to Anthropic API ($model) timed out after 180s',
        ),
      );

      if (streamedResponse.statusCode != 200) {
        final errorBody = await streamedResponse.stream.bytesToString();
        _log.severe(
          'Anthropic API error: ${streamedResponse.statusCode} - $errorBody',
        );
        throw ProviderError(
          'Anthropic API error (${streamedResponse.statusCode}): $errorBody',
          provider: 'anthropic',
        );
      }

      await for (final line in streamedResponse.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())) {
        final trimmed = line.trim();
        if (!trimmed.startsWith('data:')) continue;
        final payload = trimmed.substring(5).trim();
        if (payload.isEmpty || payload == '[DONE]') continue;

        Map<String, dynamic> data;
        try {
          final decoded = jsonDecode(payload);
          if (decoded is! Map<String, dynamic>) continue;
          data = decoded;
        } catch (_) {
          continue;
        }

        final type = data['type'] as String?;
        if (type == 'error') {
          throw ProviderError(
            'Anthropic stream error: ${data['error'] ?? payload}',
            provider: _providerId,
          );
        } else if (type == 'message_start') {
          final message = data['message'];
          if (message is Map && message['usage'] is Map) {
            final u = message['usage'] as Map;
            inputTokens = (u['input_tokens'] as num?)?.toInt() ?? inputTokens;
            outputTokens =
                (u['output_tokens'] as num?)?.toInt() ?? outputTokens;
            hasUsage = true;
          }
        } else if (type == 'content_block_start') {
          final index = (data['index'] as num?)?.toInt() ?? 0;
          final block = data['content_block'];
          if (block is Map) {
            final blockType = block['type'] as String?;
            if (blockType == 'tool_use') {
              toolBlocks[index] = {
                'id': block['id']?.toString() ?? 'call_$index',
                'name': block['name']?.toString() ?? '',
                'arguments': StringBuffer(),
                'initialInput': block['input'],
              };
            } else if (blockType == 'text') {
              final text = block['text'] as String?;
              if (text != null && text.isNotEmpty) {
                contentBuffer.write(text);
                coalescer.add(text);
              }
            } else if (blockType == 'thinking') {
              final thinking = block['thinking'] as String?;
              if (thinking != null && thinking.isNotEmpty) {
                reasoningBuffer.write(thinking);
              }
            }
          }
        } else if (type == 'content_block_delta') {
          final index = (data['index'] as num?)?.toInt() ?? 0;
          final delta = data['delta'];
          if (delta is Map) {
            final deltaType = delta['type'] as String?;
            if (deltaType == 'text_delta') {
              final text = delta['text'] as String?;
              if (text != null && text.isNotEmpty) {
                contentBuffer.write(text);
                coalescer.add(text);
              }
            } else if (deltaType == 'thinking_delta') {
              final thinking = delta['thinking'] as String?;
              if (thinking != null && thinking.isNotEmpty) {
                reasoningBuffer.write(thinking);
              }
            } else if (deltaType == 'input_json_delta') {
              final partial = delta['partial_json'] as String?;
              if (partial != null && partial.isNotEmpty) {
                final block = toolBlocks[index];
                if (block != null) {
                  (block['arguments'] as StringBuffer).write(partial);
                }
              }
            }
          }
        } else if (type == 'message_delta') {
          final delta = data['delta'];
          if (delta is Map && delta['stop_reason'] != null) {
            stopReason = delta['stop_reason']?.toString();
          }
          final u = data['usage'];
          if (u is Map) {
            if (u['input_tokens'] is num) {
              inputTokens = (u['input_tokens'] as num).toInt();
            }
            if (u['output_tokens'] is num) {
              outputTokens = (u['output_tokens'] as num).toInt();
            }
            hasUsage = true;
          }
        }
      }

      final sortedIndices = toolBlocks.keys.toList()..sort();
      final toolCalls = <ToolCall>[];
      for (final index in sortedIndices) {
        final block = toolBlocks[index]!;
        final name = block['name'] as String? ?? '';
        if (name.isEmpty) continue;
        final rawArgs = (block['arguments'] as StringBuffer).toString().trim();
        Map<String, dynamic> parsedArgs = {};
        if (rawArgs.isNotEmpty) {
          try {
            final decoded = jsonDecode(rawArgs);
            if (decoded is Map<String, dynamic>) {
              parsedArgs = decoded;
            } else if (decoded is Map) {
              parsedArgs = Map<String, dynamic>.from(decoded);
            }
          } catch (e) {
            _log.warning('Failed to parse streaming Anthropic tool args: $e');
            parsedArgs = {'_error_': 'Invalid JSON in arguments: $rawArgs'};
          }
        } else if (block['initialInput'] is Map) {
          parsedArgs = Map<String, dynamic>.from(block['initialInput'] as Map);
        }
        toolCalls.add(
          ToolCall(
            id: block['id'] as String? ?? 'call_$index',
            name: name,
            arguments: parsedArgs,
          ),
        );
      }

      return AIResponse(
        content: contentBuffer.toString(),
        reasoningContent:
            reasoningBuffer.isNotEmpty ? reasoningBuffer.toString() : null,
        toolCalls: toolCalls,
        stopReason: stopReason,
        usage: hasUsage
            ? TokenUsage(inputTokens: inputTokens, outputTokens: outputTokens)
            : null,
      );
    } finally {
      coalescer.close();
    }
  }

  @override
  Future<List<double>> embed(String text, {String? model}) async {
    throw ProviderError(
      'Anthropic does not currently support text embeddings via their standard API.',
      provider: _providerId,
    );
  }

  @override
  Future<bool> isAvailable() async {
    return apiKey.isNotEmpty && !apiKey.startsWith('PLACEHOLDER');
  }

  @override
  Future<void> testConnection() async {
    // Use a models listing endpoint derived from baseUrl to check auth.
    final listUrl =
        baseUrl.replaceAll('/messages', '').replaceAll('/v1', '/v1/models');
    final response = await _client.get(
      Uri.parse(listUrl),
      headers: {
        'x-api-key': apiKey,
        'anthropic-version': apiVersion,
      },
    );

    if (response.statusCode != 200) {
      throw ProviderError(
        'Anthropic connection failed (${response.statusCode}): ${response.body}',
        provider: _providerId,
      );
    }
  }

  /// Lists raw model entries across pages of Anthropic `/v1/models`.
  static Future<List<ModelCatalogEntry>> listModelEntries(
    String apiKey, {
    http.Client? httpClient,
  }) async {
    final entries = <ModelCatalogEntry>[];
    final client = httpClient ?? ProviderHttpPool.shared;
    String? afterId;

    try {
      for (int page = 0; page < 10; page++) {
        final query = <String, String>{
          'limit': '100',
          if (afterId != null && afterId.isNotEmpty) 'after_id': afterId,
        };
        final url = Uri.https('api.anthropic.com', '/v1/models', query);
        final response = await client.get(
          url,
          headers: {
            'x-api-key': apiKey,
            'anthropic-version': '2023-06-01',
          },
        );
        if (response.statusCode != 200) break;

        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final models = data['data'] as List<dynamic>?;
        if (models != null) {
          for (final m in models) {
            if (m is! Map) continue;
            final id = m['id']?.toString() ?? '';
            if (id.isNotEmpty) {
              entries.add(ModelCatalogEntry(id: id, isChat: true));
            }
          }
        }
        final hasMore = data['has_more'] == true;
        final lastId = data['last_id']?.toString();
        if (!hasMore || lastId == null || lastId.isEmpty) break;
        afterId = lastId;
      }
    } catch (e) {
      _log.warning('Failed to fetch Anthropic models: $e');
    }

    return entries;
  }

  /// Lists available models for this provider.
  static Future<List<String>> listModels(
    String apiKey, {
    http.Client? httpClient,
    ModelListPurpose purpose = ModelListPurpose.chat,
  }) async {
    final entries = await listModelEntries(apiKey, httpClient: httpClient);
    return ModelCatalogFilter.filterAndSort(
      provider: 'anthropic',
      entries: entries,
      purpose: purpose,
    );
  }
}
