// Ghost — Anthropic AI Provider implementation.

import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import '../../models/message.dart';
import '../../models/provider.dart';
import '../../infra/errors.dart';
import 'model_capability_resolver.dart';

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
  })  : _providerId = providerId ?? 'anthropic',
        _displayName = displayName ?? 'Anthropic Claude';

  final String apiKey;
  final String model;
  final String apiVersion;
  final String baseUrl;
  final String _providerId;
  final String _displayName;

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
    void Function(String chunk)? onPartialResponse,
  }) async {
    final url = Uri.parse(baseUrl);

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
      'max_tokens': maxTokens,
      'temperature': temperature,
      'system': ?systemPrompt,
      if (tools != null && tools.isNotEmpty)
        'tools': tools.map((t) => t.toJson()).toList(),
    };

    _log.fine('Requesting Anthropic API: $model');

    final response = await http.post(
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
    final toolCalls = <ToolCall>[];

    for (final item in contentList) {
      if (item['type'] == 'text') {
        textContent += (item['text'] as String);
      } else if (item['type'] == 'tool_use') {
        toolCalls.add(ToolCall(
          id: item['id'] as String,
          name: item['name'] as String,
          arguments: item['input'] as Map<String, dynamic>,
        ));
      }
    }

    if (onPartialResponse != null && textContent.isNotEmpty) {
      onPartialResponse(textContent);
    }

    final usage = (data['usage'] is Map) ? (data['usage'] as Map) : null;

    return AIResponse(
      content: textContent,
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
    final response = await http.get(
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

  /// Lists available models for this provider.
  static Future<List<String>> listModels(String apiKey) async {
    try {
      final url = Uri.parse('https://api.anthropic.com/v1/models');
      final response = await http.get(
        url,
        headers: {
          'x-api-key': apiKey,
          'anthropic-version': '2023-06-01',
        },
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final models = data['data'] as List<dynamic>;
        return models.map((m) => m['id'] as String).toList();
      }
    } catch (e) {
      _log.warning('Failed to fetch Anthropic models: $e');
    }

    return [];
  }
}
