// Ghost — Google Gemini AI Model Provider.

import 'dart:async';
import 'dart:convert';
import 'package:google_generative_ai/google_generative_ai.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import '../../infra/errors.dart';
import '../../models/message.dart';
import '../../models/provider.dart';
import 'http_client_pool.dart';
import 'model_capability_resolver.dart';
import 'model_catalog_filter.dart';
import 'stream_chunk_coalescer.dart';

final _log = Logger('Ghost.GeminiProvider');

/// Provider for Google Gemini models via google_generative_ai.
class GeminiProvider extends AIModelProvider {
  GeminiProvider({
    required this.apiKey,
    required this.model,
    this.baseUrl = 'https://generativelanguage.googleapis.com/v1beta',
    http.Client? httpClient,
  }) : _httpClient = httpClient;

  final String apiKey;
  final String model;
  final String baseUrl;
  final http.Client? _httpClient;

  http.Client get _client => _httpClient ?? ProviderHttpPool.shared;

  @override
  String get providerId => 'google';

  @override
  bool get supportsChat => true;

  @override
  String get modelId => model;

  @override
  String get displayName => 'Google $model';

  @override
  ModelCapabilities get capabilities =>
      ModelCapabilityResolver.curated(providerId, modelId) ??
      ModelCapabilities.textOnly();

  /// Gemini's `DataPart` can carry every inline media type Ghost supports.
  @override
  Set<AttachmentKind> get supportedAttachmentKinds => const {
        AttachmentKind.image,
        AttachmentKind.audio,
        AttachmentKind.video,
        AttachmentKind.pdf,
      };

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
    final normalizedModel =
        model.startsWith('models/') ? model : 'models/$model';
    final history = _convertToGeminiHistory(messages);
    final body = _buildRequestBody(
      history: history,
      systemPrompt: systemPrompt,
      maxTokens: maxTokens,
      temperature: temperature,
      tools: tools,
      thinkingEffort: thinkingEffort,
    );

    if (onPartialResponse != null) {
      return _streamChat(
        normalizedModel: normalizedModel,
        body: body,
        onPartialResponse: onPartialResponse,
      );
    }

    final cleanBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final uri = Uri.parse(
      '$cleanBase/$normalizedModel:generateContent?key=$apiKey',
    );

    final response = await _client
        .post(
          uri,
          headers: const {'content-type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(
          const Duration(seconds: 180),
          onTimeout: () => throw TimeoutException(
            'Request to Google Gemini ($model) timed out after 180s',
          ),
        );

    if (response.statusCode != 200) {
      _log.severe(
        'Gemini API error: ${response.statusCode} - ${response.body}',
      );
      throw ProviderError(
        'Gemini API error (${response.statusCode}): ${response.body}',
        provider: providerId,
      );
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final candidates = decoded['candidates'] as List<dynamic>?;
    if (candidates == null || candidates.isEmpty) {
      final feedback = decoded['promptFeedback'];
      if (feedback is Map && feedback['blockReason'] != null) {
        throw ProviderError(
          'Gemini response blocked (${feedback['blockReason']}): '
          '${feedback['blockReasonMessage'] ?? ''}',
          provider: providerId,
        );
      }
      return const AIResponse(content: '');
    }

    final firstCandidate = candidates.first as Map<String, dynamic>;
    final stopReason = firstCandidate['finishReason']?.toString();
    final content = firstCandidate['content'] as Map<String, dynamic>?;
    final parts = content?['parts'] as List<dynamic>?;

    final visibleBuffer = StringBuffer();
    final reasoningBuffer = StringBuffer();
    final rawCalls = <({String name, Map<String, dynamic> args, String? sig})>[];
    String? extractedThoughtSignature;

    if (parts != null) {
      for (final part in parts) {
        if (part is! Map) continue;
        final rawPartSig = part['thoughtSignature'] ?? part['thought_signature'];
        final fc = part['functionCall'];
        final rawFcSig = fc is Map
            ? (fc['thoughtSignature'] ?? fc['thought_signature'])
            : null;
        final partSig = (rawPartSig is String && rawPartSig.isNotEmpty)
            ? rawPartSig
            : (rawFcSig is String && rawFcSig.isNotEmpty ? rawFcSig : null);
        if (extractedThoughtSignature == null && partSig != null) {
          extractedThoughtSignature = partSig;
        }

        final text = part['text'] as String?;
        if (text != null && text.isNotEmpty) {
          if (part['thought'] == true) {
            reasoningBuffer.write(text);
          } else {
            visibleBuffer.write(text);
          }
        }

        if (fc is Map) {
          final name = fc['name']?.toString() ?? '';
          if (name.isNotEmpty) {
            final rawArgs = fc['args'];
            final args = rawArgs is Map
                ? Map<String, dynamic>.from(rawArgs)
                : <String, dynamic>{};
            rawCalls.add((name: name, args: args, sig: partSig));
          }
        }
      }
    }

    final baseMicros = DateTime.now().microsecondsSinceEpoch;
    final toolCalls = <ToolCall>[];
    for (int idx = 0; idx < rawCalls.length; idx++) {
      final call = rawCalls[idx];
      final sig = call.sig ?? (idx == 0 ? extractedThoughtSignature : null);
      toolCalls.add(
        ToolCall(
          id: 'gemini-$baseMicros-$idx',
          name: call.name,
          arguments: call.args,
          thoughtSignature: sig,
        ),
      );
    }

    final usage = decoded['usageMetadata'];
    final inputTokens =
        usage is Map ? (usage['promptTokenCount'] as num?)?.toInt() ?? 0 : 0;
    final outputTokens =
        usage is Map ? (usage['candidatesTokenCount'] as num?)?.toInt() ?? 0 : 0;

    return AIResponse(
      content: visibleBuffer.toString(),
      reasoningContent:
          reasoningBuffer.isNotEmpty ? reasoningBuffer.toString() : null,
      toolCalls: toolCalls,
      stopReason: stopReason,
      usage: usage is Map
          ? TokenUsage(inputTokens: inputTokens, outputTokens: outputTokens)
          : null,
    );
  }

  Map<String, dynamic> _buildRequestBody({
    required List<Content> history,
    required String? systemPrompt,
    required int maxTokens,
    required double temperature,
    required List<ToolDefinition>? tools,
    ThinkingEffort? thinkingEffort,
  }) {
    final thinkingSupport = ThinkingSupportResolver.resolve(providerId, modelId);
    final effectiveEffort =
        (thinkingEffort != null && thinkingEffort != ThinkingEffort.auto)
            ? thinkingSupport.clamp(thinkingEffort)
            : null;

    int effectiveMaxTokens = maxTokens;
    Map<String, dynamic>? thinkingConfig;

    if (effectiveEffort != null && effectiveEffort != ThinkingEffort.auto) {
      if (thinkingSupport.wireFormat == ThinkingWireFormat.geminiThinkingLevel) {
        thinkingConfig = {
          'thinkingLevel': effectiveEffort.geminiApiValue,
          if (effectiveEffort != ThinkingEffort.minimal &&
              effectiveEffort != ThinkingEffort.off)
            'includeThoughts': true,
        };
        if (effectiveMaxTokens <= 4096) {
          if (effectiveEffort == ThinkingEffort.xhigh) {
            effectiveMaxTokens = 32768;
          } else if (effectiveEffort == ThinkingEffort.high) {
            effectiveMaxTokens = 16384;
          } else if (effectiveEffort == ThinkingEffort.medium) {
            effectiveMaxTokens = 8192;
          }
        }
      } else if (thinkingSupport.wireFormat ==
          ThinkingWireFormat.geminiThinkingBudget) {
        final budget = effectiveEffort.geminiBudget;
        thinkingConfig = {
          'thinkingBudget': budget,
          if (budget > 0) 'includeThoughts': true,
        };
        if (budget > 0 && effectiveMaxTokens <= 4096) {
          effectiveMaxTokens = budget + 4096;
        }
      }
    }

    final generationConfig = GenerationConfig(
      maxOutputTokens: effectiveMaxTokens,
      temperature: temperature,
    ).toJson();
    if (thinkingConfig != null) {
      generationConfig['thinkingConfig'] = thinkingConfig;
    }

    return <String, dynamic>{
      'contents': history.map((c) => c.toJson()).toList(),
      'generationConfig': generationConfig,
      if (tools != null && tools.isNotEmpty)
        'tools': [_buildTools(tools).toJson()],
      if (systemPrompt != null && systemPrompt.isNotEmpty)
        'systemInstruction': Content.system(systemPrompt).toJson(),
    };
  }

  Future<AIResponse> _streamChat({
    required String normalizedModel,
    required Map<String, dynamic> body,
    required void Function(String chunk) onPartialResponse,
  }) async {
    final cleanBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final uri = Uri.parse(
      '$cleanBase/$normalizedModel:streamGenerateContent?alt=sse&key=$apiKey',
    );

    final coalescer = StreamChunkCoalescer(onPartialResponse);
    final visibleBuffer = StringBuffer();
    final reasoningBuffer = StringBuffer();
    final rawCalls = <({String name, Map<String, dynamic> args, String? sig})>[];
    String? extractedThoughtSignature;
    String? stopReason;
    int inputTokens = 0;
    int outputTokens = 0;
    bool hasUsage = false;

    try {
      final request = http.Request('POST', uri)
        ..headers.addAll({
          'content-type': 'application/json',
          'Accept': 'text/event-stream',
        })
        ..body = jsonEncode(body);

      final streamedResponse = await _client.send(request).timeout(
        const Duration(seconds: 180),
        onTimeout: () => throw TimeoutException(
          'Request to Google Gemini ($model) timed out after 180s',
        ),
      );

      if (streamedResponse.statusCode != 200) {
        final errorBody = await streamedResponse.stream.bytesToString();
        _log.severe(
          'Gemini API error: ${streamedResponse.statusCode} - $errorBody',
        );
        throw ProviderError(
          'Gemini API error (${streamedResponse.statusCode}): $errorBody',
          provider: providerId,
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

        final usage = data['usageMetadata'];
        if (usage is Map) {
          inputTokens = (usage['promptTokenCount'] as num?)?.toInt() ?? inputTokens;
          outputTokens =
              (usage['candidatesTokenCount'] as num?)?.toInt() ?? outputTokens;
          hasUsage = true;
        }

        final candidates = data['candidates'] as List<dynamic>?;
        if (candidates == null || candidates.isEmpty) {
          final feedback = data['promptFeedback'];
          if (feedback is Map && feedback['blockReason'] != null) {
            throw ProviderError(
              'Gemini response blocked (${feedback['blockReason']}): '
              '${feedback['blockReasonMessage'] ?? ''}',
              provider: providerId,
            );
          }
          continue;
        }

        final first = candidates.first;
        if (first is! Map) continue;
        if (first['finishReason'] != null) {
          stopReason = first['finishReason']?.toString();
        }
        final content = first['content'];
        final parts = content is Map ? content['parts'] as List<dynamic>? : null;
        if (parts == null) continue;

        for (final part in parts) {
          if (part is! Map) continue;
          final rawPartSig =
              part['thoughtSignature'] ?? part['thought_signature'];
          final fc = part['functionCall'];
          final rawFcSig = fc is Map
              ? (fc['thoughtSignature'] ?? fc['thought_signature'])
              : null;
          final partSig = (rawPartSig is String && rawPartSig.isNotEmpty)
              ? rawPartSig
              : (rawFcSig is String && rawFcSig.isNotEmpty ? rawFcSig : null);
          if (extractedThoughtSignature == null && partSig != null) {
            extractedThoughtSignature = partSig;
          }

          final text = part['text'] as String?;
          if (text != null && text.isNotEmpty) {
            if (part['thought'] == true) {
              reasoningBuffer.write(text);
            } else {
              visibleBuffer.write(text);
              coalescer.add(text);
            }
          }

          if (fc is Map) {
            final name = fc['name']?.toString() ?? '';
            if (name.isNotEmpty) {
              final rawArgs = fc['args'];
              final args = rawArgs is Map
                  ? Map<String, dynamic>.from(rawArgs)
                  : <String, dynamic>{};
              rawCalls.add((name: name, args: args, sig: partSig));
            }
          }
        }
      }

      final baseMicros = DateTime.now().microsecondsSinceEpoch;
      final toolCalls = <ToolCall>[];
      for (int idx = 0; idx < rawCalls.length; idx++) {
        final call = rawCalls[idx];
        final sig =
            call.sig ?? (idx == 0 ? extractedThoughtSignature : null);
        toolCalls.add(
          ToolCall(
            id: 'gemini-$baseMicros-$idx',
            name: call.name,
            arguments: call.args,
            thoughtSignature: sig,
          ),
        );
      }

      return AIResponse(
        content: visibleBuffer.toString(),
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
    final embedModel = model ?? 'text-embedding-004';
    final cleanModel = embedModel.replaceFirst('models/', '');
    final url = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$cleanModel:embedContent?key=$apiKey');

    final response = await _client.post(
      url,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'model': 'models/$cleanModel',
        'content': {
          'parts': [
            {'text': text}
          ]
        }
      }),
    );

    if (response.statusCode != 200) {
      throw Exception(
          'Gemini Embeddings API error (${response.statusCode}): ${response.body}');
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final values = data['embedding']['values'] as List<dynamic>;
    return values.map((e) => (e as num).toDouble()).toList();
  }

  @override
  Future<bool> isAvailable() async {
    return apiKey.isNotEmpty;
  }

  @override
  Future<void> testConnection() async {
    // Simple verification call that is more reliable than generateContent
    // because it doesn't depend on a specific model permission.
    final url = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models?key=$apiKey');
    final response = await _client.get(url);

    if (response.statusCode != 200) {
      final error = jsonDecode(response.body);
      final message = error['error']?['message'] ?? response.body;
      throw Exception('Gemini verification failed: $message');
    }
  }

  /// Lists raw model metadata entries across all pages of `v1beta/models`.
  static Future<List<ModelCatalogEntry>> listModelEntries(
    String apiKey, {
    http.Client? httpClient,
  }) async {
    final entries = <ModelCatalogEntry>[];
    final client = httpClient ?? ProviderHttpPool.shared;
    String? pageToken;
    final now = DateTime.now();

    try {
      for (int page = 0; page < 10; page++) {
        final query = <String, String>{
          'pageSize': '1000',
          'key': apiKey,
          if (pageToken != null && pageToken.isNotEmpty) 'pageToken': pageToken,
        };
        final url = Uri.https(
          'generativelanguage.googleapis.com',
          '/v1beta/models',
          query,
        );
        final response = await client.get(url);
        if (response.statusCode != 200) break;

        final decoded = jsonDecode(response.body);
        if (decoded is! Map<String, dynamic>) break;
        final models = decoded['models'];
        if (models is List) {
          for (final raw in models) {
            if (raw is! Map) continue;
            final name = raw['name']?.toString() ?? '';
            if (name.isEmpty) continue;
            final id = name.replaceFirst('models/', '');
            final methods = (raw['supportedGenerationMethods'] as List<dynamic>?)
                ?.map((e) => e.toString())
                .toList();
            final status = raw['modelStatus'];
            var isDeprecated = false;
            if (status is Map) {
              final stage = status['modelStage']?.toString().toUpperCase() ?? '';
              if (stage.contains('RETIRED') || stage.contains('DEPRECATED')) {
                isDeprecated = true;
              }
              final retStr = status['retirementTime']?.toString();
              if (retStr != null && retStr.isNotEmpty) {
                final retTime = DateTime.tryParse(retStr);
                if (retTime != null && !retTime.isAfter(now)) {
                  isDeprecated = true;
                }
              }
            }
            entries.add(
              ModelCatalogEntry(
                id: id,
                isChat: methods == null
                    ? null
                    : methods.any((m) => m.toLowerCase() == 'generatecontent'),
                isEmbedding: methods == null
                    ? null
                    : methods.any((m) => m.toLowerCase() == 'embedcontent'),
                isDeprecated: isDeprecated,
                supportedMethods: methods,
              ),
            );
          }
        }

        final next = decoded['nextPageToken']?.toString();
        if (next == null || next.isEmpty) break;
        pageToken = next;
      }
    } catch (e) {
      _log.warning('Failed to fetch Gemini models: $e');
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
      provider: 'google',
      entries: entries,
      purpose: purpose,
    );
  }

  List<Content> _convertToGeminiHistory(List<Message> messages) {
    final history = <Content>[];

    int i = 0;
    while (i < messages.length) {
      final m = messages[i];

      if (m.role == 'user') {
        if (m.attachments.isEmpty) {
          history.add(Content.text(m.content));
        } else {
          final parts = <Part>[];
          if (m.content.isNotEmpty) {
            parts.add(TextPart(m.content));
          }
          for (final a in m.attachments) {
            parts.add(DataPart(a.mimeType, base64Decode(a.data)));
          }
          if (parts.isEmpty) parts.add(TextPart(''));
          history.add(Content('user', parts));
        }
        i++;
      } else if (m.role == 'assistant') {
        final parts = <Part>[];
        if (m.content.isNotEmpty) {
          parts.add(TextPart(m.content));
        }

        // Only attach FunctionCall parts if followed by actual tool responses in history.
        // Completed turns loaded from storage only contain tool_calls for UI summaries.
        final hasToolFollowUp =
            i + 1 < messages.length && messages[i + 1].role == 'tool';
        final toolCalls = m.metadata['tool_calls'] as List<dynamic>?;
        if (hasToolFollowUp && toolCalls != null) {
          for (int callIdx = 0; callIdx < toolCalls.length; callIdx++) {
            final call = toolCalls[callIdx];
            final map = call is Map<String, dynamic>
                ? call
                : (call as Map).cast<String, dynamic>();

            final rawSig = map['thought_signature'] as String? ??
                map['thoughtSignature'] as String?;
            final sig = callIdx == 0
                ? (rawSig != null && rawSig.isNotEmpty
                    ? rawSig
                    : 'skip_thought_signature_validator')
                : null;

            final argsRaw = map['arguments'];
            final args = argsRaw is Map
                ? Map<String, dynamic>.from(argsRaw)
                : <String, dynamic>{};

            parts.add(_GeminiFunctionCallPart(
              name: map['name'] as String,
              args: args,
              thoughtSignature: sig,
            ));
          }
        }

        // Gemini requires at least one part. If both are empty, add empty text.
        if (parts.isEmpty) parts.add(TextPart(''));

        history.add(Content.model(parts));
        i++;
      } else if (m.role == 'tool') {
        // Collect ALL consecutive tool messages into a single user turn with FunctionResponses.
        // Google Gemini does not support role: 'function', tool results must be provided
        // as FunctionResponse parts under role: 'user'.
        final responses = <FunctionResponse>[];
        while (i < messages.length && messages[i].role == 'tool') {
          final toolMsg = messages[i];
          final toolName =
              toolMsg.metadata['tool_name'] as String? ?? 'unknown';

          Map<String, Object?> responseMap;
          try {
            final decoded = jsonDecode(toolMsg.content);
            if (decoded is Map<String, dynamic>) {
              responseMap = decoded;
            } else {
              responseMap = {'result': decoded};
            }
          } catch (_) {
            responseMap = {'result': toolMsg.content};
          }

          responses.add(FunctionResponse(toolName, responseMap));
          i++;
        }

        history.add(Content('user', responses));
      } else {
        if (m.content.isNotEmpty) {
          history.add(Content.text(m.content));
        }
        i++;
      }
    }

    return history;
  }

  Tool _buildTools(List<ToolDefinition> toolDefinitions) {
    final functionDeclarations = toolDefinitions.map((d) {
      return FunctionDeclaration(
        d.name,
        d.description,
        _convertToGeminiSchema(d.inputSchema),
      );
    }).toList();

    return Tool(functionDeclarations: functionDeclarations);
  }

  Schema _convertToGeminiSchema(Map<dynamic, dynamic> schema) {
    final type = schema['type']?.toString();
    final description = schema['description']?.toString();
    final rawProperties = schema['properties'];
    final properties = rawProperties is Map ? rawProperties : null;
    final rawRequired = schema['required'];
    final required = rawRequired is List
        ? rawRequired.map((e) => e.toString()).toList()
        : null;

    if (type == 'object') {
      final geminiProps = <String, Schema>{};
      if (properties != null) {
        properties.forEach((key, value) {
          if (value is Map) {
            geminiProps[key.toString()] = _convertToGeminiSchema(value);
          } else {
            geminiProps[key.toString()] = Schema.string();
          }
        });
      }
      return Schema.object(
        properties: geminiProps,
        requiredProperties: required,
        description: description,
      );
    } else if (type == 'string') {
      return Schema.string(description: description);
    } else if (type == 'number' || type == 'integer') {
      return Schema.number(description: description);
    } else if (type == 'boolean') {
      return Schema.boolean(description: description);
    } else if (type == 'array') {
      final rawItems = schema['items'];
      final itemsSchema = rawItems is Map
          ? _convertToGeminiSchema(rawItems)
          : Schema.string();
      return Schema.array(
        items: itemsSchema,
        description: description,
      );
    }

    return Schema.string(description: description);
  }
}

/// Custom implementation of [Part] for Gemini function calls.
/// 
/// The `google_generative_ai` package's built-in `FunctionCall` only serializes
/// `name` and `args`, dropping `thought_signature`. Gemini 2.5 / 3 models strictly
/// validate that multi-turn function calls include `thought_signature` (or the official
/// fallback `skip_thought_signature_validator`), otherwise rejecting the turn with HTTP 400.
class _GeminiFunctionCallPart implements Part {
  final String name;
  final Map<String, dynamic> args;
  final String? thoughtSignature;

  _GeminiFunctionCallPart({
    required this.name,
    required this.args,
    this.thoughtSignature,
  });

  @override
  Object toJson() {
    final json = <String, Object?>{
      'functionCall': {
        'name': name,
        'args': args,
      },
    };
    if (thoughtSignature != null && thoughtSignature!.isNotEmpty) {
      json['thoughtSignature'] = thoughtSignature;
      json['thought_signature'] = thoughtSignature;
    }
    return json;
  }
}
