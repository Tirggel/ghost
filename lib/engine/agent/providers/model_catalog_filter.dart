// Ghost — Provider-wide model catalog filtering and sorting.
//
// Ensures that chat pickers only expose models that are active, chat-capable,
// and not deprecated/retired, while embedding pickers only expose embedding
// models. Pure Dart so it runs in both the Flutter UI backend and headless ACP.

/// What a caller wants to use a listed model for.
enum ModelListPurpose {
  chat,
  embedding,
  all;

  static ModelListPurpose parse(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'embedding':
      case 'embeddings':
        return ModelListPurpose.embedding;
      case 'all':
        return ModelListPurpose.all;
      case 'chat':
      default:
        return ModelListPurpose.chat;
    }
  }
}

/// Normalized model entry returned by provider listing endpoints.
class ModelCatalogEntry {
  const ModelCatalogEntry({
    required this.id,
    this.isChat,
    this.isEmbedding,
    this.isDeprecated = false,
    this.isActive = true,
    this.supportedMethods,
    this.outputModalities,
    this.type,
  });

  final String id;
  final bool? isChat;
  final bool? isEmbedding;
  final bool isDeprecated;
  final bool isActive;
  final List<String>? supportedMethods;
  final List<String>? outputModalities;
  final String? type;
}

/// Filters and ranks model lists per provider and purpose.
class ModelCatalogFilter {
  const ModelCatalogFilter._();

  /// Known Gemini models that are shut down or restricted from new users per
  /// Google's Gemini API deprecations schedule.
  static final Set<String> _deprecatedGeminiExact = {
    'gemini-2.5-pro',
    'gemini-2.5-flash',
    'gemini-3.5-flash',
    'gemini-3.7-flash',
    'gemini-3-pro-preview',
    'gemini-3.1-flash-lite-preview',
    'gemini-2.5-computer-use-preview-10-2025',
    'gemini-2.5-flash-lite-preview-09-2025',
    'gemini-2.5-flash-preview-05-20',
    'gemini-2.5-flash-preview-09-2025',
    'gemini-2.5-pro-preview-03-25',
    'gemini-2.5-pro-preview-05-06',
    'gemini-2.5-pro-preview-06-05',
    'gemini-live-2.5-flash-preview',
  };

  static final RegExp _deprecatedGeminiPattern = RegExp(
    r'^(gemini-1\.|gemini-2\.0|gemini-2\.5-flash-\d|gemini-2\.5-pro-|gemini-2\.5-flash-preview|gemini-2\.5-pro-preview|gemini-2\.5-computer-use)',
    caseSensitive: false,
  );

  static final RegExp _geminiNonChatPattern = RegExp(
    r'(-tts($|-)|-image($|-)|-live($|-)|native-audio|-audio($|-)|-transcribe|robotics|computer-use|embedding|imagen|veo|lyria|\baqa\b|deep-research)',
    caseSensitive: false,
  );

  static final RegExp _openaiNonChatPattern = RegExp(
    r'(embedding|whisper|\btts\b|tts-|dall-e|gpt-image|chatgpt-image|sora|moderation|realtime|transcribe|\bbabbage\b|\bdavinci\b|\bcurie\b|\bada\b|computer-use|codex-mini|deep-research|^o[13]-pro($|-)|-audio($|-))',
    caseSensitive: false,
  );

  static final RegExp _genericNonChatPattern = RegExp(
    r'(embedding|\bembed\b|-embed|embed-|bge-|nomic-embed|mxbai-embed|all-minilm|snowflake-arctic-embed|rerank|whisper|\btts\b|tts-|playai-tts|orpheus|dall-e|gpt-image|flux|sdxl|stable-diffusion|\bsora\b|moderation|llama-guard|prompt-guard|safeguard|\bocr\b|voxtral|imagen|veo|lyria)',
    caseSensitive: false,
  );

  static final RegExp _genericEmbeddingPattern = RegExp(
    r'(embedding|\bembed\b|-embed|embed-|bge-|all-minilm|e5-|jina-embeddings|snowflake-arctic-embed)',
    caseSensitive: false,
  );

  static List<String> filterAndSort({
    required String provider,
    required List<ModelCatalogEntry> entries,
    ModelListPurpose purpose = ModelListPurpose.chat,
    Set<String> unavailableModels = const {},
  }) {
    final normalizedProvider = _normalizeProvider(provider);
    final blocked = {
      for (final m in unavailableModels) _stripModelsPrefix(m.trim().toLowerCase()),
    };

    final seen = <String>{};
    final accepted = <String>[];

    for (final entry in entries) {
      final rawId = entry.id.trim();
      if (rawId.isEmpty) continue;
      final cleanId =
          normalizedProvider == 'google' ? _stripModelsPrefix(rawId) : rawId;
      final lower = cleanId.toLowerCase();

      if (blocked.contains(lower)) continue;
      if (!seen.add(cleanId)) continue;

      if (purpose == ModelListPurpose.all) {
        if (!entry.isActive || entry.isDeprecated) continue;
        accepted.add(cleanId);
        continue;
      }

      if (purpose == ModelListPurpose.embedding) {
        if (_isEmbeddingEligible(normalizedProvider, cleanId, entry)) {
          accepted.add(cleanId);
        }
        continue;
      }

      if (_isChatEligible(normalizedProvider, cleanId, entry)) {
        accepted.add(cleanId);
      }
    }

    accepted.sort((a, b) => compareModels(normalizedProvider, a, b));
    return accepted;
  }

  static bool _isChatEligible(
    String provider,
    String id,
    ModelCatalogEntry entry,
  ) {
    if (!entry.isActive || entry.isDeprecated) return false;
    if (entry.isChat == false) return false;
    final lower = id.toLowerCase();

    // Respect output_modalities when provided (e.g. OpenRouter).
    final outMods = entry.outputModalities;
    if (outMods != null && outMods.isNotEmpty) {
      final lowerMods = outMods.map((m) => m.toLowerCase()).toSet();
      if (!lowerMods.contains('text')) return false;
    }

    // Respect explicit server type (e.g. Together, LM Studio).
    final entryType = entry.type?.toLowerCase();
    if (entryType != null && entryType.isNotEmpty) {
      const nonChatTypes = {
        'embedding',
        'embeddings',
        'image',
        'rerank',
        'moderation',
        'audio',
        'tts',
        'stt',
      };
      if (nonChatTypes.contains(entryType)) return false;
    }

    switch (provider) {
      case 'google':
        final methods = entry.supportedMethods;
        if (methods != null &&
            !methods.any((m) => m.toLowerCase() == 'generatecontent')) {
          return false;
        }
        if (!lower.contains('gemini') && !lower.contains('gemma')) {
          return false;
        }
        if (_deprecatedGeminiExact.contains(lower) ||
            _deprecatedGeminiPattern.hasMatch(lower)) {
          return false;
        }
        if (_geminiNonChatPattern.hasMatch(lower)) {
          return false;
        }
        return true;

      case 'anthropic':
        if (!lower.startsWith('claude-')) return false;
        if (RegExp(r'^claude-(1|2|instant)').hasMatch(lower)) return false;
        return true;

      case 'openai':
        if (_openaiNonChatPattern.hasMatch(lower)) return false;
        return true;

      default:
        if (_genericNonChatPattern.hasMatch(lower)) return false;
        return true;
    }
  }

  static bool _isEmbeddingEligible(
    String provider,
    String id,
    ModelCatalogEntry entry,
  ) {
    if (!entry.isActive || entry.isDeprecated) return false;
    final lower = id.toLowerCase();

    if (entry.isEmbedding == true) return true;

    final entryType = entry.type?.toLowerCase();
    if (entryType == 'embedding' || entryType == 'embeddings') return true;

    if (provider == 'google') {
      final methods = entry.supportedMethods;
      if (methods != null) {
        return methods.any((m) => m.toLowerCase() == 'embedcontent');
      }
      return lower.contains('embedding');
    }

    if (provider == 'openai') {
      return lower.startsWith('text-embedding-');
    }

    return _genericEmbeddingPattern.hasMatch(lower);
  }

  /// Sorts newest / most capable generations first within a provider, with a
  /// deterministic alphabetical tie-breaker.
  static int compareModels(String provider, String a, String b) {
    final p = _normalizeProvider(provider);
    final scoreA = _generationRank(p, a);
    final scoreB = _generationRank(p, b);
    if (scoreA != scoreB) return scoreB.compareTo(scoreA);

    final labelA = a.contains('/') ? a.split('/').last : a;
    final labelB = b.contains('/') ? b.split('/').last : b;
    return labelA.toLowerCase().compareTo(labelB.toLowerCase());
  }

  static int _generationRank(String provider, String id) {
    final lower = id.toLowerCase();
    final bare = lower.contains('/') ? lower.split('/').last : lower;

    if (provider == 'google' || bare.startsWith('gemini-')) {
      int gen = 0;
      if (bare.startsWith('gemini-4')) {
        gen = 4000;
        if (bare.contains('neon')) gen += 40;
        if (bare.contains('hydrogen')) gen += 30;
        if (bare.contains('carbon')) gen += 20;
        if (bare.contains('argon')) gen += 10;
      } else {
        final m = RegExp(r'^gemini-(\d+)(?:\.(\d+))?').firstMatch(bare);
        if (m != null) {
          final major = int.tryParse(m.group(1) ?? '0') ?? 0;
          final minor = int.tryParse(m.group(2) ?? '0') ?? 0;
          gen = major * 1000 + minor * 100;
        }
      }
      if (!bare.contains('preview') && !bare.contains('exp')) gen += 5;
      if (bare.contains('-pro')) gen += 3;
      if (bare.contains('-flash') && !bare.contains('lite')) gen += 2;
      return gen;
    }

    if (provider == 'anthropic' || bare.startsWith('claude-')) {
      if (RegExp(r'^claude-.*-5(\.|-|$)').hasMatch(bare)) return 5000;
      if (RegExp(r'^claude-opus-4-6').hasMatch(bare)) return 4600;
      if (RegExp(r'^claude-sonnet-4-6').hasMatch(bare)) return 4500;
      if (RegExp(r'^claude-.*-4-5').hasMatch(bare)) return 4400;
      if (RegExp(r'^claude-(sonnet|opus|haiku)-4').hasMatch(bare)) return 4000;
      if (bare.startsWith('claude-3-7')) return 3700;
      if (bare.startsWith('claude-3-5')) return 3500;
      return 3000;
    }

    if (provider == 'openai') {
      if (bare.startsWith('gpt-5')) return 5000;
      if (bare.startsWith('o4')) return 4400;
      if (bare.startsWith('o3')) return 4300;
      if (bare.startsWith('gpt-4.5')) return 4200;
      if (bare.startsWith('gpt-4.1')) return 4100;
      if (bare.startsWith('gpt-4o')) return 4050;
      if (bare.startsWith('o1')) return 4000;
      if (bare.startsWith('gpt-4')) return 3900;
      return 1000;
    }

    return 0;
  }

  static String _stripModelsPrefix(String id) =>
      id.startsWith('models/') ? id.substring('models/'.length) : id;

  static String _normalizeProvider(String raw) {
    final lower = raw.trim().toLowerCase();
    if (lower == 'grok' || lower == 'x-ai') return 'xai';
    if (lower == 'gemini') return 'google';
    if (lower == 'claude') return 'anthropic';
    return lower;
  }
}
