// Ghost — Model capability resolution.
//
// Every provider tells Ghost what a model can do in a different (or in no)
// way. This resolver combines the available sources, in this order:
//
//  1. explicit user override (model picker / settings, stored in the vault)
//  2. provider metadata (OpenRouter catalogue, Ollama /api/show,
//     LM Studio /api/v0/models, llama.cpp /props)
//  3. the curated family table below
//  4. "unknown" — the UI then asks the user instead of pretending text-only
//
// The resolver never throws: an unreachable metadata endpoint simply falls
// back to the curated table. Results are cached per (provider, model, baseUrl)
// for [ttl] so a chat turn never waits on a catalogue fetch twice.

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import '../../config/secure_storage.dart';
import '../../models/model_capabilities.dart';

final _log = Logger('Ghost.ModelCapabilities');

/// Vault key holding per-model user overrides.
const String modelCapabilityOverridesKey = 'model_capability_overrides';

/// Resolves [ModelCapabilities] for a provider/model pair.
class ModelCapabilityResolver {
  ModelCapabilityResolver({
    http.Client? client,
    this.timeout = const Duration(milliseconds: 800),
    this.ttl = const Duration(minutes: 15),
    this.openRouterEndpoint = 'https://openrouter.ai/api/v1/models',
  }) : _client = client ?? http.Client();

  /// Shared instance used by the provider factory and the gateway.
  static final ModelCapabilityResolver instance = ModelCapabilityResolver();

  final http.Client _client;
  final Duration timeout;
  final Duration ttl;
  final String openRouterEndpoint;

  final Map<String, _CacheEntry> _cache = {};
  _Catalogue? _openRouterCatalogue;

  void clearCache() {
    _cache.clear();
    _openRouterCatalogue = null;
  }

  /// Looks up the curated table for [providerId]/[modelId].
  ///
  /// Returns null when the family is unknown; callers decide whether that means
  /// "text-only" (conservative) or "unknown" (ask the user).
  static ModelCapabilities? curated(String providerId, String modelId) {
    final direct = _matchRules(providerId, modelId);
    if (direct != null) return direct;

    // Aggregators (OpenRouter, NVIDIA, ...) use `vendor/model` ids while the
    // curated rules are grouped by vendor. Retry with the vendor as provider so
    // `anthropic/claude-sonnet-4` resolves like a native Anthropic model.
    final slash = modelId.indexOf('/');
    if (slash > 0) {
      final vendor = _familyForVendor(modelId.substring(0, slash));
      if (vendor != null && vendor != providerId.toLowerCase()) {
        return _matchRules(vendor, modelId.substring(slash + 1));
      }
    }
    return null;
  }

  static ModelCapabilities? _matchRules(String providerId, String modelId) {
    final provider = providerId.toLowerCase();
    final model = modelId.toLowerCase();
    for (final rule in _rules) {
      if (rule.providers.isNotEmpty && !rule.providers.contains(provider)) {
        continue;
      }
      if (rule.pattern.hasMatch(model)) return rule.capabilities;
    }
    return null;
  }

  static String? _familyForVendor(String vendor) {
    switch (vendor.toLowerCase()) {
      case 'anthropic':
        return 'anthropic';
      case 'openai':
        return 'openai';
      case 'google':
        return 'google';
      case 'deepseek':
        return 'deepseek';
      case 'x-ai':
      case 'xai':
        return 'xai';
      case 'mistralai':
      case 'mistral':
        return 'mistral';
      case 'qwen':
        return 'qwen';
      default:
        return null;
    }
  }

  /// Resolves the capabilities with provenance.
  Future<ModelCapabilityInfo> resolve({
    required String provider,
    required String model,
    required SecureStorage storage,
    String? baseUrl,
    bool forceRefresh = false,
  }) async {
    final cacheKey = _cacheKey(provider, model, baseUrl);

    // 1. User/auto-learned overrides win and must apply immediately.
    final overrides = await readOverrides(storage);
    final rawOverride = overrides[_overrideKey(provider, model)];
    if (rawOverride is Map) {
      final rawCaps = rawOverride['capabilities'];
      if (rawCaps is Map) {
        final source = _sourceFromName(
          rawOverride['source'] as String?,
          CapabilitySource.override,
        );
        final info = ModelCapabilityInfo(
          capabilities: ModelCapabilities.fromJson(
            Map<String, dynamic>.from(rawCaps),
          ),
          source: source,
          thinking: ThinkingSupportResolver.resolve(provider, model),
          detail: source == CapabilitySource.autoLearned
              ? 'learned from a provider error'
              : 'user override',
          resolvedAt: DateTime.now(),
        );
        _cache[cacheKey] = _CacheEntry(info);
        return info;
      }
    }

    // 2. Cached metadata/curated result.
    final cached = _cache[cacheKey];
    if (!forceRefresh && cached != null && !cached.isExpired(ttl)) {
      return cached.info;
    }

    // 3. Provider metadata.
    ModelCapabilities? metadata;
    String? metadataDetail;
    bool? metadataSupportsThinking;
    try {
      final result = await _fetchMetadata(
        provider: provider,
        model: model,
        baseUrl: baseUrl,
        forceRefresh: forceRefresh,
      );
      metadata = result?.capabilities;
      metadataDetail = result?.detail;
      metadataSupportsThinking = result?.supportsThinking;
    } catch (e) {
      _log.fine('Capability metadata unavailable for $provider/$model: $e');
    }
    final thinkingSupport = ThinkingSupportResolver.resolve(
      provider,
      model,
      metadataSupportsThinking: metadataSupportsThinking,
    );
    if (metadata != null) {
      final info = ModelCapabilityInfo(
        capabilities: metadata,
        source: CapabilitySource.metadata,
        thinking: thinkingSupport,
        detail: metadataDetail,
        resolvedAt: DateTime.now(),
      );
      _cache[cacheKey] = _CacheEntry(info);
      return info;
    }

    // 4. Curated family table.
    final curatedCaps = curated(provider, model);
    if (curatedCaps != null) {
      final info = ModelCapabilityInfo(
        capabilities: curatedCaps,
        source: CapabilitySource.curated,
        thinking: thinkingSupport,
        detail: 'curated family table',
        resolvedAt: DateTime.now(),
      );
      _cache[cacheKey] = _CacheEntry(info);
      return info;
    }

    // 5. Unknown.
    final info = ModelCapabilityInfo.unknown(
      'no provider metadata and no curated rule for "$model"',
      thinkingSupport,
    );
    _cache[cacheKey] = _CacheEntry(info);
    return info;
  }

  /// Reads all stored overrides (provider/model → capability document).
  Future<Map<String, dynamic>> readOverrides(SecureStorage storage) async {
    try {
      final raw = await storage.get(modelCapabilityOverridesKey);
      if (raw == null || raw.trim().isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (e) {
      _log.warning('Could not read capability overrides: $e');
    }
    return {};
  }

  /// Stores or removes one override. Passing null removes it.
  ///
  /// [source] distinguishes an explicit user decision ([CapabilitySource.override])
  /// from a demotion learned from a provider error
  /// ([CapabilitySource.autoLearned]).
  Future<void> writeOverride(
    SecureStorage storage, {
    required String provider,
    required String model,
    Map<String, dynamic>? capabilities,
    CapabilitySource source = CapabilitySource.override,
  }) async {
    final all = await readOverrides(storage);
    final key = _overrideKey(provider, model);
    if (capabilities == null) {
      all.remove(key);
    } else {
      all[key] = {'capabilities': capabilities, 'source': source.name};
    }
    try {
      await storage.set(modelCapabilityOverridesKey, jsonEncode(all));
    } catch (e) {
      _log.warning('Could not store capability override: $e');
    }
    clearCache();
  }

  // ---------------------------------------------------------------------------
  // Metadata adapters
  // ---------------------------------------------------------------------------

  Future<_MetadataResult?> _fetchMetadata({
    required String provider,
    required String model,
    String? baseUrl,
    required bool forceRefresh,
  }) {
    switch (provider) {
      case 'openrouter':
        return _fetchOpenRouter(model, forceRefresh: forceRefresh);
      case 'ollama':
        if (baseUrl == null) return Future.value(null);
        return _fetchOllama(baseUrl, model);
      case 'lmstudio':
        if (baseUrl == null) return Future.value(null);
        return _fetchLmStudio(baseUrl, model);
      case 'llama_cpp':
        if (baseUrl == null) return Future.value(null);
        return _fetchLlamaCpp(baseUrl);
      default:
        return Future.value(null);
    }
  }

  Future<_MetadataResult?> _fetchOpenRouter(
    String model, {
    required bool forceRefresh,
  }) async {
    final now = DateTime.now();
    var catalogue = _openRouterCatalogue;
    if (forceRefresh ||
        catalogue == null ||
        now.difference(catalogue.fetchedAt) > ttl) {
      final response = await _client
          .get(Uri.parse(openRouterEndpoint))
          .timeout(timeout);
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      final data = decoded is Map ? decoded['data'] : null;
      if (data is! List) return null;

      final entries = <String, ModelCapabilities>{};
      for (final item in data) {
        if (item is! Map) continue;
        final id = (item['id'] ?? '').toString().toLowerCase();
        if (id.isEmpty) continue;
        final caps = _capabilitiesFromOpenRouter(item);
        if (caps != null) entries[_normalizeOpenRouterId(id)] = caps;
      }
      if (entries.isEmpty) return null;
      catalogue = _Catalogue(entries, DateTime.now());
      _openRouterCatalogue = catalogue;
    }

    final lookup = _lookupOpenRouter(catalogue.entries, model);
    if (lookup == null) return null;
    return _MetadataResult(lookup, 'openrouter model catalogue');
  }

  ModelCapabilities? _capabilitiesFromOpenRouter(Map item) {
    final architecture = item['architecture'];
    if (architecture is! Map) return null;

    final rawModalities = architecture['input_modalities'];
    final modalities = <String>{};
    if (rawModalities is List) {
      for (final modality in rawModalities) {
        modalities.add(modality.toString().toLowerCase());
      }
    } else {
      // Older payloads only carry "modality": "text+image->text".
      final legacy = (architecture['modality'] ?? '').toString().toLowerCase();
      final inputPart = legacy.split('->').first;
      for (final token in inputPart.split('+')) {
        if (token.isNotEmpty) modalities.add(token);
      }
    }
    if (modalities.isEmpty) return null;

    final known =
        modalities.contains('text') ||
        modalities.contains('image') ||
        modalities.contains('audio') ||
        modalities.contains('video') ||
        modalities.contains('file');
    if (!known) return null;

    return ModelCapabilities(
      supportsText: modalities.contains('text'),
      supportsImage: modalities.contains('image'),
      supportsAudio: modalities.contains('audio'),
      supportsVideo: modalities.contains('video'),
      supportsPdf: modalities.contains('file') || modalities.contains('pdf'),
    );
  }

  Future<_MetadataResult?> _fetchOllama(String baseUrl, String model) async {
    final native = _nativeBase(baseUrl);
    if (native == null) return null;
    final cleanModel = _stripProviderPrefix(model);
    final response = await _client
        .post(
          Uri.parse('$native/api/show'),
          headers: const {'content-type': 'application/json'},
          body: jsonEncode({'model': cleanModel}),
        )
        .timeout(timeout);
    if (response.statusCode != 200) return null;

    final decoded = jsonDecode(response.body);
    if (decoded is! Map) return null;
    final raw = decoded['capabilities'];
    if (raw is! List) return null;

    final capabilities = <String>{
      for (final entry in raw) entry.toString().toLowerCase(),
    };
    if (capabilities.isEmpty) return null;

    final image = capabilities.contains('vision');
    final audio = capabilities.contains('audio');
    final thinking = capabilities.contains('thinking');
    return _MetadataResult(
      ModelCapabilities(
        supportsText: true,
        supportsImage: image,
        supportsAudio: audio,
      ),
      'ollama /api/show',
      supportsThinking: thinking,
    );
  }

  Future<_MetadataResult?> _fetchLmStudio(String baseUrl, String model) async {
    final base = _nativeBase(baseUrl);
    if (base == null) return null;
    final response = await _client
        .get(Uri.parse('$base/api/v0/models'))
        .timeout(timeout);
    if (response.statusCode != 200) return null;

    final decoded = jsonDecode(response.body);
    final data = decoded is Map ? decoded['data'] : null;
    if (data is! List) return null;

    final wanted = _stripProviderPrefix(model).toLowerCase();
    for (final item in data) {
      if (item is! Map) continue;
      final id = (item['id'] ?? '').toString().toLowerCase();
      if (id.isEmpty || id != wanted) continue;
      final type = (item['type'] ?? '').toString().toLowerCase();
      if (type.isEmpty) return null;
      if (type == 'vlm' || type == 'vision') {
        return _MetadataResult(
          const ModelCapabilities(supportsImage: true),
          'lm studio /api/v0/models',
        );
      }
      return _MetadataResult(
        const ModelCapabilities(supportsText: true),
        'lm studio /api/v0/models',
      );
    }
    return null;
  }

  Future<_MetadataResult?> _fetchLlamaCpp(String baseUrl) async {
    final base = _nativeBase(baseUrl);
    if (base == null) return null;
    final response = await _client
        .get(Uri.parse('$base/props'))
        .timeout(timeout);
    if (response.statusCode != 200) return null;

    final decoded = jsonDecode(response.body);
    if (decoded is! Map) return null;
    final raw = decoded['modalities'];
    if (raw is! Map) return null;

    final vision = raw['vision'] == true;
    final audio = raw['audio'] == true;
    if (!vision && !audio) {
      return _MetadataResult(
        const ModelCapabilities(supportsText: true),
        'llama.cpp /props',
      );
    }
    return _MetadataResult(
      ModelCapabilities(supportsImage: vision, supportsAudio: audio),
      'llama.cpp /props',
    );
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  static String _cacheKey(String provider, String model, String? baseUrl) =>
      '$provider|${model.toLowerCase()}|${baseUrl ?? ''}';

  static String _overrideKey(String provider, String model) =>
      '${provider.toLowerCase()}/$model';

  static CapabilitySource _sourceFromName(
    String? raw,
    CapabilitySource fallback,
  ) {
    for (final source in CapabilitySource.values) {
      if (source.name == raw) return source;
    }
    return fallback;
  }

  static String _normalizeOpenRouterId(String id) {
    final withoutVariant = id.split(':').first;
    return withoutVariant.toLowerCase();
  }

  static String _stripProviderPrefix(String model) {
    final normalized = model.trim();
    final slash = normalized.indexOf('/');
    if (slash < 0) return normalized;
    return normalized.substring(slash + 1);
  }

  /// Converts an OpenAI-compatible base URL ending in `/v1` into the native
  /// server base (e.g. `http://localhost:11434`).
  static String? _nativeBase(String baseUrl) {
    var url = baseUrl.trim();
    if (url.isEmpty) return null;
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    if (url.endsWith('/v1')) {
      url = url.substring(0, url.length - 3);
    }
    return url.isEmpty ? null : url;
  }

  static ModelCapabilities? _lookupOpenRouter(
    Map<String, ModelCapabilities> entries,
    String model,
  ) {
    final normalized = _normalizeOpenRouterId(model.trim().toLowerCase());
    final direct = entries[normalized];
    if (direct != null) return direct;

    // Compare the bare model name (last path segment) as well.
    final bare = normalized.contains('/')
        ? normalized.substring(normalized.lastIndexOf('/') + 1)
        : normalized;
    for (final entry in entries.entries) {
      final id = entry.key;
      final entryBare = id.contains('/')
          ? id.substring(id.lastIndexOf('/') + 1)
          : id;
      if (entryBare == bare) return entry.value;
    }
    return null;
  }
}

class _MetadataResult {
  const _MetadataResult(
    this.capabilities,
    this.detail, {
    this.supportsThinking,
  });

  final ModelCapabilities capabilities;
  final String detail;
  final bool? supportsThinking;
}

class _Catalogue {
  const _Catalogue(this.entries, this.fetchedAt);

  final Map<String, ModelCapabilities> entries;
  final DateTime fetchedAt;
}

class _CacheEntry {
  _CacheEntry(this.info);

  final ModelCapabilityInfo info;
  final DateTime at = DateTime.now();

  bool isExpired(Duration ttl) => DateTime.now().difference(at) > ttl;
}

class _CapabilityRule {
  const _CapabilityRule(this.providers, this.pattern, this.capabilities);

  /// Empty set means "any provider".
  final Set<String> providers;
  final RegExp pattern;
  final ModelCapabilities capabilities;
}

// -----------------------------------------------------------------------------
// Curated family table
//
// Provider-specific rules first (most reliable), then generic model-name rules
// for local/aggregator endpoints that expose no metadata. Keep this list
// conservative: when in doubt, do NOT match, so the model reports "unknown"
// and the user can decide instead of Ghost guessing wrong.
// -----------------------------------------------------------------------------

final List<_CapabilityRule> _rules = [
  // --- OpenAI ---------------------------------------------------------------
  _CapabilityRule(
    const {'openai'},
    RegExp(r'audio'),
    const ModelCapabilities(supportsImage: true),
  ),
  _CapabilityRule(
    const {'openai'},
    RegExp(r'gpt-image|dall-e|tts|whisper|text-embedding|omni-moderation'),
    const ModelCapabilities(supportsText: false),
  ),
  _CapabilityRule(
    const {'openai'},
    RegExp(r'^o1-mini|^o3-mini'),
    const ModelCapabilities(),
  ),
  _CapabilityRule(
    const {'openai'},
    RegExp(
      r'(^|/)(gpt-4o|gpt-4\.1|gpt-4\.5|gpt-4-turbo|gpt-4-vision|gpt-5|o[1-4])',
    ),
    const ModelCapabilities(supportsImage: true),
  ),
  _CapabilityRule(
    const {'openai'},
    RegExp(r'(^|/)gpt-3\.5|(^|/)gpt-4($|-)'),
    const ModelCapabilities(),
  ),

  // --- Anthropic ------------------------------------------------------------
  _CapabilityRule(
    const {'anthropic'},
    RegExp(r'claude-(1|2|instant)'),
    const ModelCapabilities(),
  ),
  _CapabilityRule(
    const {'anthropic'},
    RegExp(r'claude-(3|4|5|sonnet-4|opus-4|haiku-4|sonnet-5|opus-5|haiku-5)'),
    const ModelCapabilities(supportsImage: true),
  ),

  // --- Google ---------------------------------------------------------------
  _CapabilityRule(
    const {'google'},
    RegExp(r'embedding|imagen|veo|lyria|aqa|-tts$'),
    const ModelCapabilities(supportsText: false),
  ),
  _CapabilityRule(
    const {'google'},
    RegExp(r'gemma-3n'),
    const ModelCapabilities(supportsImage: true, supportsAudio: true),
  ),
  _CapabilityRule(
    const {'google'},
    RegExp(r'gemma-3|gemma3'),
    const ModelCapabilities(supportsImage: true),
  ),
  _CapabilityRule(
    const {'google'},
    RegExp(r'gemma-(1|2)'),
    const ModelCapabilities(),
  ),
  _CapabilityRule(
    const {'google'},
    RegExp(r'gemini-pro-vision'),
    const ModelCapabilities(supportsImage: true),
  ),
  _CapabilityRule(
    const {'google'},
    RegExp(r'gemini-(pro|ultra)(-|$)'),
    const ModelCapabilities(),
  ),
  _CapabilityRule(
    const {'google'},
    RegExp(r'gemini'),
    const ModelCapabilities(
      supportsImage: true,
      supportsAudio: true,
      supportsVideo: true,
      supportsPdf: true,
    ),
  ),

  // --- DeepSeek -------------------------------------------------------------
  _CapabilityRule(
    const {'deepseek'},
    RegExp(r'deepseek'),
    const ModelCapabilities(),
  ),

  // --- Mistral --------------------------------------------------------------
  _CapabilityRule(
    const {'mistral'},
    RegExp(r'embed|moderation'),
    const ModelCapabilities(supportsText: false),
  ),
  _CapabilityRule(
    const {'mistral'},
    RegExp(r'pixtral|mistral-small-3|mistral-medium-3'),
    const ModelCapabilities(supportsImage: true),
  ),
  _CapabilityRule(
    const {'mistral'},
    RegExp(r'mistral|codestral|open-mistral|ministral|magistral'),
    const ModelCapabilities(),
  ),

  // --- xAI ------------------------------------------------------------------
  _CapabilityRule(
    const {'xai'},
    RegExp(r'grok-(2-vision|3|4)'),
    const ModelCapabilities(supportsImage: true),
  ),

  // --- Qwen (Alibaba) -------------------------------------------------------
  _CapabilityRule(
    const {'qwen'},
    RegExp(r'omni'),
    const ModelCapabilities(
      supportsImage: true,
      supportsAudio: true,
      supportsVideo: true,
    ),
  ),
  _CapabilityRule(
    const {'qwen'},
    RegExp(r'audio'),
    const ModelCapabilities(supportsAudio: true),
  ),

  // --- Generic model-name rules (local endpoints, aggregators) --------------
  _CapabilityRule(
    const {},
    RegExp(r'omni'),
    const ModelCapabilities(
      supportsImage: true,
      supportsAudio: true,
      supportsVideo: true,
    ),
  ),
  _CapabilityRule(
    const {},
    RegExp(r'phi-4-multimodal'),
    const ModelCapabilities(supportsImage: true, supportsAudio: true),
  ),
  _CapabilityRule(
    const {},
    RegExp(r'qwen.*audio|qwen2-audio'),
    const ModelCapabilities(supportsAudio: true),
  ),
  _CapabilityRule(
    const {},
    RegExp(
      r'llava|moondream|vision|internvl|minicpm-v|pixtral|gemma-?3|llama-4-(scout|maverick)|qwen.*-vl|-vl[-_:]|vl-',
    ),
    const ModelCapabilities(supportsImage: true),
  ),
];
