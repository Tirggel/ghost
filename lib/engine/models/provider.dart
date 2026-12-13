// Ghost — AI Model Provider interface.

import 'message.dart';
import 'model_capabilities.dart';

export 'model_capabilities.dart';
export 'thinking_effort.dart';

/// Abstract interface for AI model providers (Anthropic, OpenAI, etc.).
abstract class AIModelProvider {
  /// Provider identifier (e.g., "anthropic", "openai").
  String get providerId;

  /// Model identifier (e.g., "claude-sonnet-4-20250514", "gpt-4o").
  String get modelId;

  /// Display name.
  String get displayName;

  /// Whether the provider supports chat completions.
  bool get supportsChat;

  /// Send a conversation and get a response.
  Future<AIResponse> chat({
    required List<Message> messages,
    String? systemPrompt,
    int maxTokens = 4096,
    double temperature = 0.7,
    List<ToolDefinition>? tools,
    ThinkingEffort? thinkingEffort,
    void Function(String chunk)? onPartialResponse,
  });

  /// Generate embeddings for the given text.
  Future<List<double>> embed(String text, {String? model});

  /// Get the capabilities of the current model.
  ModelCapabilities get capabilities;

  /// Attachment kinds this provider can actually serialize in a request.
  ///
  /// A model may support a modality that Ghost cannot transport yet (e.g. an
  /// audio model behind an OpenAI-compatible router) — the projection must then
  /// fall back to text or an explicit notice instead of dropping it silently.
  Set<AttachmentKind> get supportedAttachmentKinds =>
      const {AttachmentKind.image};

  /// Check if the provider is configured and ready.
  Future<bool> isAvailable();

  /// Actually test the connection to the provider.
  Future<void> testConnection();
}

/// Response from an AI model.
class AIResponse {
  const AIResponse({
    required this.content,
    this.reasoningContent,
    this.toolCalls = const [],
    this.usage,
    this.stopReason,
  });

  /// The text response content.
  final String content;

  /// The reasoning content (for models with thinking mode).
  final String? reasoningContent;

  /// Tool calls requested by the model.
  final List<ToolCall> toolCalls;

  /// Token usage information.
  final TokenUsage? usage;

  /// Why the model stopped generating.
  final String? stopReason;

  /// Whether the model requested tool calls.
  bool get hasToolCalls => toolCalls.isNotEmpty;

  AIResponse copyWith({
    String? content,
    String? reasoningContent,
    List<ToolCall>? toolCalls,
    TokenUsage? usage,
    String? stopReason,
  }) {
    return AIResponse(
      content: content ?? this.content,
      reasoningContent: reasoningContent ?? this.reasoningContent,
      toolCalls: toolCalls ?? this.toolCalls,
      usage: usage ?? this.usage,
      stopReason: stopReason ?? this.stopReason,
    );
  }
}

/// A tool call requested by the model.
class ToolCall {
  const ToolCall({
    required this.id,
    required this.name,
    required this.arguments,
    this.thoughtSignature,
  });

  factory ToolCall.fromJson(Map<String, dynamic> json) {
    // Never cast nullable tool-call fields: constrained local models (and old
    // persisted histories) may omit `id` or send `null`.
    final rawId = json['id']?.toString().trim() ?? '';
    final name = (json['name'] ?? json['tool'] ?? '').toString();
    return ToolCall(
      id: rawId.isEmpty
          ? 'call_${json['name'] ?? 'unknown'}_${json.hashCode}'
          : rawId,
      name: name,
      arguments: json['arguments'] is Map
          ? Map<String, dynamic>.from(json['arguments'] as Map)
          : <String, dynamic>{},
      thoughtSignature: json['thought_signature'] as String? ??
          json['thoughtSignature'] as String?,
    );
  }

  final String id;
  final String name;
  final Map<String, dynamic> arguments;
  final String? thoughtSignature;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'arguments': arguments,
        if (thoughtSignature != null) 'thought_signature': thoughtSignature,
      };
}

/// Token usage information for a model response.
class TokenUsage {
  const TokenUsage({this.inputTokens = 0, this.outputTokens = 0});

  final int inputTokens;
  final int outputTokens;
  int get totalTokens => inputTokens + outputTokens;
}

/// Result of a fill-in-the-middle completion.
class FimResult {
  const FimResult({
    required this.text,
    required this.modelId,
    required this.providerId,
    this.usage,
    this.elapsedMs = 0,
  });

  final String text;
  final String modelId;
  final String providerId;
  final TokenUsage? usage;
  final int elapsedMs;

  Map<String, dynamic> toJson() => {
        'text': text,
        'modelId': modelId,
        'providerId': providerId,
        'elapsedMs': elapsedMs,
        if (usage != null)
          'usage': {
            'input': usage!.inputTokens,
            'output': usage!.outputTokens,
          },
      };
}

/// Optional provider capability: fill-in-the-middle completion (code
/// autocomplete). Implemented by local coding endpoints (Ollama `/api/generate`
/// with `prompt` + `suffix`, llama.cpp `/infill`).
abstract class FimCapable {
  Future<FimResult> fim({
    required String prefix,
    String? suffix,
    int maxTokens = 256,
    double temperature = 0.1,
    Duration? timeout,
  });
}

/// Definition of a tool the model can call.
class ToolDefinition {
  const ToolDefinition({
    required this.name,
    required this.description,
    required this.inputSchema,
  });

  final String name;
  final String description;
  final Map<String, dynamic> inputSchema;

  Map<String, dynamic> toJson() => {
        'name': name,
        'description': description,
        'input_schema': inputSchema,
      };
}
