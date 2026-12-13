// Ghost — Reasoning / thinking effort levels & model support mapping.
//
// Pure Dart vocabulary shared by the engine, gateway, headless ACP CLI, and
// Flutter UI. Models vary widely in whether they support explicit thinking
// effort controls and which levels they accept (e.g. Gemini 4 Neon/Hydrogen
// support `low..xhigh`, Gemini 4 Carbon supports `low..high`, Gemini 2.5 uses
// numeric thinkingBudget, OpenAI o-series/GPT-5 uses `reasoning_effort`, etc.).

/// User-selectable thinking / reasoning effort level.
enum ThinkingEffort {
  auto,
  off,
  minimal,
  low,
  medium,
  high,
  xhigh;

  /// Parses a persisted or user-supplied effort string, defaulting to [auto].
  static ThinkingEffort fromString(String? raw) =>
      tryParse(raw) ?? ThinkingEffort.auto;

  /// Parses an effort string, returning null when unrecognized or empty.
  static ThinkingEffort? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), '');
    switch (normalized) {
      case 'auto':
      case 'default':
        return ThinkingEffort.auto;
      case 'off':
      case 'none':
      case 'disabled':
        return ThinkingEffort.off;
      case 'minimal':
      case 'min':
        return ThinkingEffort.minimal;
      case 'low':
        return ThinkingEffort.low;
      case 'medium':
      case 'med':
        return ThinkingEffort.medium;
      case 'high':
        return ThinkingEffort.high;
      case 'xhigh':
      case 'extrahigh':
      case 'max':
        return ThinkingEffort.xhigh;
      default:
        return null;
    }
  }
}

extension ThinkingEffortInfo on ThinkingEffort {
  String get id => name;

  /// Gemini `thinkingConfig.thinkingLevel` enum value.
  String get geminiApiValue {
    switch (this) {
      case ThinkingEffort.auto:
        return 'THINKING_LEVEL_UNSPECIFIED';
      case ThinkingEffort.off:
      case ThinkingEffort.minimal:
        return 'MINIMAL';
      case ThinkingEffort.low:
        return 'LOW';
      case ThinkingEffort.medium:
        return 'MEDIUM';
      case ThinkingEffort.high:
        return 'HIGH';
      case ThinkingEffort.xhigh:
        return 'XHIGH';
    }
  }

  /// OpenAI / OpenRouter `reasoning_effort` string value.
  String get openaiApiValue {
    switch (this) {
      case ThinkingEffort.auto:
        return 'medium';
      case ThinkingEffort.off:
        return 'none';
      case ThinkingEffort.minimal:
        return 'minimal';
      case ThinkingEffort.low:
        return 'low';
      case ThinkingEffort.medium:
        return 'medium';
      case ThinkingEffort.high:
        return 'high';
      case ThinkingEffort.xhigh:
        return 'xhigh';
    }
  }

  /// Token budget for Gemini 2.5 `thinkingConfig.thinkingBudget`.
  int get geminiBudget {
    switch (this) {
      case ThinkingEffort.auto:
        return -1;
      case ThinkingEffort.off:
        return 0;
      case ThinkingEffort.minimal:
        return 512;
      case ThinkingEffort.low:
        return 2048;
      case ThinkingEffort.medium:
        return 8192;
      case ThinkingEffort.high:
        return 16384;
      case ThinkingEffort.xhigh:
        return 24576;
    }
  }

  /// Token budget for Anthropic `thinking.budget_tokens`.
  int get anthropicBudget {
    switch (this) {
      case ThinkingEffort.auto:
      case ThinkingEffort.off:
        return 0;
      case ThinkingEffort.minimal:
        return 1024;
      case ThinkingEffort.low:
        return 2048;
      case ThinkingEffort.medium:
        return 8192;
      case ThinkingEffort.high:
        return 16384;
      case ThinkingEffort.xhigh:
        return 32768;
    }
  }
}

/// Wire protocol used to transmit thinking effort to a provider.
enum ThinkingWireFormat {
  none,
  geminiThinkingLevel,
  geminiThinkingBudget,
  openaiReasoningEffort,
  openRouterReasoning,
  anthropicThinking,
  ollamaThink,
}

/// Describes whether and how a specific model supports thinking effort control.
class ThinkingSupport {
  const ThinkingSupport({
    this.supported = false,
    this.levels = const [],
    this.defaultLevel = ThinkingEffort.auto,
    this.wireFormat = ThinkingWireFormat.none,
  });

  const ThinkingSupport.unsupported()
      : supported = false,
        levels = const [],
        defaultLevel = ThinkingEffort.auto,
        wireFormat = ThinkingWireFormat.none;

  factory ThinkingSupport.fromJson(Map<String, dynamic> json) {
    final rawSupported = json['supported'] as bool? ?? false;
    final rawLevels = json['levels'] as List<dynamic>? ?? const [];
    final levels = rawLevels
        .map((e) => ThinkingEffort.tryParse(e?.toString()))
        .whereType<ThinkingEffort>()
        .where((e) => e != ThinkingEffort.auto)
        .toList();
    final defaultLevel =
        ThinkingEffort.fromString(json['defaultLevel'] as String?);
    final rawFormat = json['wireFormat'] as String?;
    var wireFormat = ThinkingWireFormat.none;
    for (final candidate in ThinkingWireFormat.values) {
      if (candidate.name == rawFormat) {
        wireFormat = candidate;
        break;
      }
    }
    return ThinkingSupport(
      supported: rawSupported && levels.isNotEmpty,
      levels: levels,
      defaultLevel: defaultLevel,
      wireFormat: wireFormat,
    );
  }

  final bool supported;

  /// Ordered configurable levels (excluding [ThinkingEffort.auto]).
  final List<ThinkingEffort> levels;

  /// Model's native default when [ThinkingEffort.auto] is selected.
  final ThinkingEffort defaultLevel;

  final ThinkingWireFormat wireFormat;

  static const List<ThinkingEffort> _rankOrder = [
    ThinkingEffort.off,
    ThinkingEffort.minimal,
    ThinkingEffort.low,
    ThinkingEffort.medium,
    ThinkingEffort.high,
    ThinkingEffort.xhigh,
  ];

  /// Clamps [requested] to the closest level supported by this model.
  ///
  /// Returns [ThinkingEffort.auto] when [supported] is false or [requested] is
  /// [ThinkingEffort.auto].
  ThinkingEffort clamp(ThinkingEffort requested) {
    if (!supported || levels.isEmpty || requested == ThinkingEffort.auto) {
      return ThinkingEffort.auto;
    }
    if (levels.contains(requested)) return requested;

    final targetRank = _rankOrder.indexOf(requested);
    if (targetRank < 0) return defaultLevel;

    // Prefer the closest level at or below targetRank first (so e.g. xhigh ->
    // high, off -> minimal if no off), else the closest level above targetRank.
    ThinkingEffort? bestLower;
    var bestLowerDist = 999;
    ThinkingEffort? bestHigher;
    var bestHigherDist = 999;

    for (final candidate in levels) {
      final rank = _rankOrder.indexOf(candidate);
      if (rank < 0) continue;
      if (rank < targetRank) {
        final dist = targetRank - rank;
        if (dist < bestLowerDist) {
          bestLowerDist = dist;
          bestLower = candidate;
        }
      } else {
        final dist = rank - targetRank;
        if (dist < bestHigherDist) {
          bestHigherDist = dist;
          bestHigher = candidate;
        }
      }
    }

    // For `off`, prefer `minimal` before falling back upward.
    if (requested == ThinkingEffort.off) {
      return bestHigher ?? bestLower ?? defaultLevel;
    }
    return bestLower ?? bestHigher ?? defaultLevel;
  }

  Map<String, dynamic> toJson() => {
        'supported': supported,
        'levels': levels.map((e) => e.id).toList(),
        'defaultLevel': defaultLevel.id,
        'wireFormat': wireFormat.name,
      };
}

/// Resolves [ThinkingSupport] for a `(providerId, modelId)` pair.
class ThinkingSupportResolver {
  const ThinkingSupportResolver._();

  static ThinkingSupport resolve(
    String providerId,
    String modelId, {
    bool? metadataSupportsThinking,
  }) {
    final provider = _normalizeProvider(providerId);
    final rawModel = modelId.trim().toLowerCase();
    if (rawModel.isEmpty) return const ThinkingSupport.unsupported();

    // Aggregators (OpenRouter, Vercel AI Gateway, LiteLLM) often carry vendor/model IDs.
    if (_isAggregator(provider) && rawModel.contains('/')) {
      final slash = rawModel.indexOf('/');
      final vendor = _normalizeProvider(rawModel.substring(0, slash));
      final bareModel = rawModel.substring(slash + 1).split(':').first;
      final inner = _resolveDirect(
        vendor,
        bareModel,
        metadataSupportsThinking: metadataSupportsThinking,
      );
      if (!inner.supported) return inner;
      if (provider == 'openrouter') {
        return ThinkingSupport(
          supported: true,
          levels: inner.levels,
          defaultLevel: inner.defaultLevel,
          wireFormat: ThinkingWireFormat.openRouterReasoning,
        );
      }
      return inner;
    }

    final bareModel = rawModel.startsWith('models/')
        ? rawModel.substring('models/'.length)
        : rawModel;
    return _resolveDirect(
      provider,
      bareModel,
      metadataSupportsThinking: metadataSupportsThinking,
    );
  }

  static ThinkingSupport _resolveDirect(
    String provider,
    String model, {
    bool? metadataSupportsThinking,
  }) {
    if (provider == 'google' || model.startsWith('gemini-')) {
      return _resolveGemini(model, metadataSupportsThinking);
    }
    if (provider == 'anthropic' || model.startsWith('claude-')) {
      return _resolveAnthropic(model);
    }
    if (provider == 'openai') {
      return _resolveOpenAI(model);
    }
    if (provider == 'deepseek') {
      if (model.contains('reasoner') ||
          model.contains('r1') ||
          model.contains('thinking') ||
          model.contains('v4')) {
        return const ThinkingSupport(
          supported: true,
          levels: [
            ThinkingEffort.off,
            ThinkingEffort.low,
            ThinkingEffort.medium,
            ThinkingEffort.high,
          ],
          defaultLevel: ThinkingEffort.medium,
          wireFormat: ThinkingWireFormat.openaiReasoningEffort,
        );
      }
      return const ThinkingSupport.unsupported();
    }
    if (provider == 'xai') {
      if (model.contains('grok-3-mini') || model.contains('grok-4')) {
        return const ThinkingSupport(
          supported: true,
          levels: [ThinkingEffort.low, ThinkingEffort.high],
          defaultLevel: ThinkingEffort.high,
          wireFormat: ThinkingWireFormat.openaiReasoningEffort,
        );
      }
      return const ThinkingSupport.unsupported();
    }
    if (provider == 'ollama') {
      if (metadataSupportsThinking == true || _looksLikeLocalReasoning(model)) {
        return const ThinkingSupport(
          supported: true,
          levels: [
            ThinkingEffort.off,
            ThinkingEffort.low,
            ThinkingEffort.medium,
            ThinkingEffort.high,
          ],
          defaultLevel: ThinkingEffort.medium,
          wireFormat: ThinkingWireFormat.ollamaThink,
        );
      }
      return const ThinkingSupport.unsupported();
    }
    if (provider == 'lmstudio' ||
        provider == 'llama_cpp' ||
        provider == 'vllm' ||
        provider == 'litellm' ||
        provider == 'ipex-llm' ||
        provider == 'openvino') {
      if (metadataSupportsThinking == true || _looksLikeLocalReasoning(model)) {
        return const ThinkingSupport(
          supported: true,
          levels: [
            ThinkingEffort.off,
            ThinkingEffort.low,
            ThinkingEffort.medium,
            ThinkingEffort.high,
          ],
          defaultLevel: ThinkingEffort.medium,
          wireFormat: ThinkingWireFormat.openaiReasoningEffort,
        );
      }
      return const ThinkingSupport.unsupported();
    }
    if (metadataSupportsThinking == true) {
      return const ThinkingSupport(
        supported: true,
        levels: [
          ThinkingEffort.low,
          ThinkingEffort.medium,
          ThinkingEffort.high,
        ],
        defaultLevel: ThinkingEffort.medium,
        wireFormat: ThinkingWireFormat.openaiReasoningEffort,
      );
    }
    return const ThinkingSupport.unsupported();
  }

  static ThinkingSupport _resolveGemini(
    String model,
    bool? metadataSupportsThinking,
  ) {
    // Non-chat / media / embedding models do not accept chat thinking effort.
    if (model.contains('embedding') ||
        model.contains('imagen') ||
        model.contains('veo') ||
        model.contains('lyria') ||
        model.contains('-tts') ||
        model.contains('-image') ||
        model.contains('-live') ||
        model.contains('native-audio') ||
        model.contains('transcribe') ||
        model.contains('aqa')) {
      return const ThinkingSupport.unsupported();
    }

    // Gemini 4 Neon & Hydrogen: low, medium, high (default), xhigh
    if (model.startsWith('gemini-4-neon') ||
        model.startsWith('gemini-4-hydrogen')) {
      return const ThinkingSupport(
        supported: true,
        levels: [
          ThinkingEffort.low,
          ThinkingEffort.medium,
          ThinkingEffort.high,
          ThinkingEffort.xhigh,
        ],
        defaultLevel: ThinkingEffort.high,
        wireFormat: ThinkingWireFormat.geminiThinkingLevel,
      );
    }

    // Gemini 4 Carbon, Argon & 3.8 Flash: low, medium (default), high
    if (model.startsWith('gemini-4-carbon') ||
        model.startsWith('gemini-4-argon') ||
        model.startsWith('gemini-3.8-flash')) {
      return const ThinkingSupport(
        supported: true,
        levels: [
          ThinkingEffort.low,
          ThinkingEffort.medium,
          ThinkingEffort.high,
        ],
        defaultLevel: ThinkingEffort.medium,
        wireFormat: ThinkingWireFormat.geminiThinkingLevel,
      );
    }

    // Other Gemini 4 models (future/preview variants)
    if (model.startsWith('gemini-4')) {
      return const ThinkingSupport(
        supported: true,
        levels: [
          ThinkingEffort.low,
          ThinkingEffort.medium,
          ThinkingEffort.high,
          ThinkingEffort.xhigh,
        ],
        defaultLevel: ThinkingEffort.high,
        wireFormat: ThinkingWireFormat.geminiThinkingLevel,
      );
    }

    // Gemini 3.5 / 3.6 / 3.1 / 3-preview models supporting minimal..high
    if (model.startsWith('gemini-3.5-flash-lite') ||
        model.startsWith('gemini-3.1-flash-lite')) {
      return const ThinkingSupport(
        supported: true,
        levels: [
          ThinkingEffort.minimal,
          ThinkingEffort.low,
          ThinkingEffort.medium,
          ThinkingEffort.high,
        ],
        defaultLevel: ThinkingEffort.minimal,
        wireFormat: ThinkingWireFormat.geminiThinkingLevel,
      );
    }

    if (model.startsWith('gemini-3.1-pro')) {
      return const ThinkingSupport(
        supported: true,
        levels: [
          ThinkingEffort.minimal,
          ThinkingEffort.low,
          ThinkingEffort.medium,
          ThinkingEffort.high,
        ],
        defaultLevel: ThinkingEffort.high,
        wireFormat: ThinkingWireFormat.geminiThinkingLevel,
      );
    }

    if (model.startsWith('gemini-3')) {
      return const ThinkingSupport(
        supported: true,
        levels: [
          ThinkingEffort.minimal,
          ThinkingEffort.low,
          ThinkingEffort.medium,
          ThinkingEffort.high,
        ],
        defaultLevel: ThinkingEffort.medium,
        wireFormat: ThinkingWireFormat.geminiThinkingLevel,
      );
    }

    // Gemini 2.5 models use numeric thinkingBudget instead of thinkingLevel.
    if (model.startsWith('gemini-2.5')) {
      return const ThinkingSupport(
        supported: true,
        levels: [
          ThinkingEffort.off,
          ThinkingEffort.low,
          ThinkingEffort.medium,
          ThinkingEffort.high,
        ],
        defaultLevel: ThinkingEffort.medium,
        wireFormat: ThinkingWireFormat.geminiThinkingBudget,
      );
    }

    if (metadataSupportsThinking == true) {
      return const ThinkingSupport(
        supported: true,
        levels: [
          ThinkingEffort.low,
          ThinkingEffort.medium,
          ThinkingEffort.high,
        ],
        defaultLevel: ThinkingEffort.medium,
        wireFormat: ThinkingWireFormat.geminiThinkingLevel,
      );
    }

    return const ThinkingSupport.unsupported();
  }

  static ThinkingSupport _resolveAnthropic(String model) {
    if (RegExp(r'^claude-(1|2|instant|3-0|3-5)').hasMatch(model)) {
      return const ThinkingSupport.unsupported();
    }
    if (RegExp(r'^claude-(opus-4-6|sonnet-4-6|.*-5(\.|-|$))').hasMatch(model)) {
      return const ThinkingSupport(
        supported: true,
        levels: [
          ThinkingEffort.off,
          ThinkingEffort.low,
          ThinkingEffort.medium,
          ThinkingEffort.high,
          ThinkingEffort.xhigh,
        ],
        defaultLevel: ThinkingEffort.medium,
        wireFormat: ThinkingWireFormat.anthropicThinking,
      );
    }
    if (RegExp(r'^claude-(3-7|sonnet-4|opus-4|haiku-4)').hasMatch(model)) {
      return const ThinkingSupport(
        supported: true,
        levels: [
          ThinkingEffort.off,
          ThinkingEffort.low,
          ThinkingEffort.medium,
          ThinkingEffort.high,
        ],
        defaultLevel: ThinkingEffort.medium,
        wireFormat: ThinkingWireFormat.anthropicThinking,
      );
    }
    return const ThinkingSupport.unsupported();
  }

  static ThinkingSupport _resolveOpenAI(String model) {
    if (model.contains('chat-latest')) {
      return const ThinkingSupport.unsupported();
    }
    if (RegExp(r'^gpt-5(\.|-|$)').hasMatch(model)) {
      return const ThinkingSupport(
        supported: true,
        levels: [
          ThinkingEffort.minimal,
          ThinkingEffort.low,
          ThinkingEffort.medium,
          ThinkingEffort.high,
          ThinkingEffort.xhigh,
        ],
        defaultLevel: ThinkingEffort.medium,
        wireFormat: ThinkingWireFormat.openaiReasoningEffort,
      );
    }
    if (RegExp(r'^o[134](\.|-|$)').hasMatch(model)) {
      return const ThinkingSupport(
        supported: true,
        levels: [
          ThinkingEffort.low,
          ThinkingEffort.medium,
          ThinkingEffort.high,
        ],
        defaultLevel: ThinkingEffort.medium,
        wireFormat: ThinkingWireFormat.openaiReasoningEffort,
      );
    }
    return const ThinkingSupport.unsupported();
  }

  static bool _looksLikeLocalReasoning(String model) =>
      RegExp(r'(qwen3|qwq|deepseek-r1|gpt-oss|cogito|reasoning|thinking)')
          .hasMatch(model);

  static bool _isAggregator(String provider) =>
      provider == 'openrouter' ||
      provider == 'vercel-ai-gateway' ||
      provider == 'litellm' ||
      provider == 'nvidia' ||
      provider == 'together' ||
      provider == 'huggingface';

  static String _normalizeProvider(String raw) {
    final lower = raw.trim().toLowerCase();
    switch (lower) {
      case 'grok':
      case 'x-ai':
        return 'xai';
      case 'gemini':
        return 'google';
      case 'claude':
        return 'anthropic';
      default:
        return lower;
    }
  }
}
