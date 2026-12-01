// Ghost — InferenceEndpoint: provider-agnostic LLM endpoint definition.
//
// Endpoints are stored as `InferenzEndpunkt` nodes in the ObjectBox ontology
// (see GEMINI.md §10). This class parses/validates their node metadata and is
// the single source of truth for provider type, base URL, context size and
// schema enforcement mode used by the coding providers.

import '../agent/ontology/ontology_models.dart';
import 'coding_constants.dart';

/// Transport/API dialect of an endpoint.
enum InferenceProviderType {
  /// Native Ollama API (`/api/chat`, `/api/generate`, `/api/embeddings`).
  ollama,

  /// Any OpenAI-compatible `/v1/chat/completions` server (vLLM, LM Studio, ...).
  openaiCompatible,

  /// A provider that already exists in Ghost (`ProviderFactory.create`).
  nativeProvider,

  /// llama.cpp `llama-server` (`/v1/chat/completions`, `/infill`, `grammar`).
  llamaCpp,
}

/// How tool JSON schemas are enforced for a model.
enum SchemaMode {
  /// Native function-calling `tools` array.
  nativeTools,

  /// JSON-schema constrained decoding (Ollama `format`, llama.cpp
  /// `response_format`) using the Ghost tool-call envelope.
  jsonSchema,

  /// GBNF grammar constrained decoding (llama.cpp `grammar`).
  gbnf,
}

/// Fill-in-the-middle strategy of an endpoint.
enum FimMode {
  /// No FIM support.
  none,

  /// Ollama `/api/generate` with `prompt` + `suffix`.
  generate,

  /// llama.cpp `/infill` with `input_prefix` + `input_suffix`.
  infill,
}

/// Cost/latency class used for routing and escalation.
enum EndpointCostTier {
  local,
  cheap,
  online,
}

/// Parsed `InferenzEndpunkt` definition.
class InferenceEndpoint {
  const InferenceEndpoint({
    required this.canonicalKey,
    required this.label,
    required this.providerType,
    required this.baseUrl,
    required this.modelId,
    this.providerId,
    this.ctx = 8192,
    this.schemaMode = SchemaMode.nativeTools,
    this.apiKeyRef,
    this.fimMode = FimMode.none,
    this.temperature = 0.1,
    this.maxTokens = 1024,
    this.timeoutMs = 120000,
    this.costTier = EndpointCostTier.local,
    this.priority = 50,
    this.supportsTools = true,
    this.enabled = true,
  });

  /// Parses an `InferenzEndpunkt` ontology node.
  ///
  /// Throws a [FormatException] when required fields are missing so the caller
  /// (router) can skip the candidate with a clear reason instead of crashing.
  factory InferenceEndpoint.fromNode(OntologyNode node) {
    final meta = node.metadata;
    final providerType = _parseProviderType(meta['providerType']);
    final modelId = (meta['modelId'] as String?)?.trim() ?? '';
    final baseUrl = (meta['baseUrl'] as String?)?.trim() ?? '';

    if (modelId.isEmpty) {
      throw FormatException(
        'InferenzEndpunkt "${node.canonicalKey}" has no metadata.modelId.',
      );
    }
    if (baseUrl.isEmpty && providerType != InferenceProviderType.nativeProvider) {
      throw FormatException(
        'InferenzEndpunkt "${node.canonicalKey}" has no metadata.baseUrl.',
      );
    }

    final providerId = (meta['providerId'] as String?)?.trim();
    if (providerType == InferenceProviderType.nativeProvider &&
        (providerId == null || providerId.isEmpty)) {
      throw FormatException(
        'InferenzEndpunkt "${node.canonicalKey}" (native_provider) '
        'requires metadata.providerId.',
      );
    }

    return InferenceEndpoint(
      canonicalKey: node.canonicalKey,
      label: node.label,
      providerType: providerType,
      baseUrl: baseUrl,
      modelId: modelId,
      providerId: providerId,
      ctx: _asInt(meta['ctx'], 8192, min: 512, max: 1048576),
      schemaMode: _parseSchemaMode(meta['schemaMode']),
      apiKeyRef: (meta['apiKeyRef'] as String?)?.trim(),
      fimMode: _parseFimMode(meta['fimMode']),
      temperature: _asDouble(meta['temperature'], 0.1),
      maxTokens: _asInt(meta['maxTokens'], 1024, min: 64, max: 65536),
      timeoutMs: _asInt(meta['timeoutMs'], 120000, min: 1000, max: 900000),
      costTier: _parseCostTier(meta['costTier'], providerType),
      priority: _asInt(meta['priority'], 50, min: 0, max: 1000),
      supportsTools: meta['supportsTools'] as bool? ?? true,
      enabled: meta['enabled'] as bool? ?? true,
    );
  }

  final String canonicalKey;
  final String label;
  final InferenceProviderType providerType;
  final String baseUrl;
  final String modelId;

  /// Ghost provider id for [InferenceProviderType.nativeProvider].
  final String? providerId;

  final int ctx;
  final SchemaMode schemaMode;

  /// Vault key (or env var name) holding the API key/token.
  final String? apiKeyRef;

  final FimMode fimMode;
  final double temperature;
  final int maxTokens;
  final int timeoutMs;
  final EndpointCostTier costTier;
  final int priority;
  final bool supportsTools;
  final bool enabled;

  /// True for endpoints that do not leave the machine.
  bool get isLocal =>
      costTier == EndpointCostTier.local &&
      providerType != InferenceProviderType.nativeProvider;

  bool get supportsFim => fimMode != FimMode.none;

  /// Base URL without a trailing slash.
  String get normalizedBaseUrl {
    var url = baseUrl.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  Map<String, dynamic> toMetadataJson() => {
        'providerType': switch (providerType) {
          InferenceProviderType.ollama => 'ollama',
          InferenceProviderType.openaiCompatible => 'openai_compatible',
          InferenceProviderType.nativeProvider => 'native_provider',
          InferenceProviderType.llamaCpp => 'llama_cpp',
        },
        'baseUrl': baseUrl,
        'modelId': modelId,
        if (providerId != null && providerId!.isNotEmpty)
          'providerId': providerId,
        'ctx': ctx,
        'schemaMode': switch (schemaMode) {
          SchemaMode.nativeTools => 'native_tools',
          SchemaMode.jsonSchema => 'json_schema',
          SchemaMode.gbnf => 'gbnf',
        },
        if (apiKeyRef != null && apiKeyRef!.isNotEmpty) 'apiKeyRef': apiKeyRef,
        'fimMode': fimMode.name,
        'temperature': temperature,
        'maxTokens': maxTokens,
        'timeoutMs': timeoutMs,
        'costTier': costTier.name,
        'priority': priority,
        'supportsTools': supportsTools,
        'enabled': enabled,
      };

  /// Human readable one-liner for activity updates / tool results.
  String describe() {
    final kind = switch (providerType) {
      InferenceProviderType.ollama => 'ollama',
      InferenceProviderType.openaiCompatible => 'openai-compatible',
      InferenceProviderType.nativeProvider => providerId ?? 'native',
      InferenceProviderType.llamaCpp => 'llama.cpp',
    };
    return '$modelId ($kind, ctx $ctx, ${schemaMode.name})';
  }

  /// Whether this endpoint can serve [capability] at all.
  bool canServe(String capability) {
    if (!enabled) return false;
    if (capability == CodingCapability.inlineFim) return supportsFim;
    if (!supportsTools &&
        capability == CodingCapability.multiFileArchitecture) {
      return false;
    }
    return true;
  }

  static InferenceProviderType _parseProviderType(Object? raw) {
    final value = raw?.toString().trim().toLowerCase() ?? '';
    switch (value) {
      case 'ollama':
        return InferenceProviderType.ollama;
      case 'llama_cpp':
      case 'llamacpp':
      case 'llama.cpp':
      case 'llama-server':
        return InferenceProviderType.llamaCpp;
      case 'native_provider':
      case 'native':
      case 'online':
        return InferenceProviderType.nativeProvider;
      case 'openai_compatible':
      case 'openai-compatible':
      case 'openai':
      default:
        return InferenceProviderType.openaiCompatible;
    }
  }

  static SchemaMode _parseSchemaMode(Object? raw) {
    final value = raw?.toString().trim().toLowerCase() ?? '';
    switch (value) {
      case 'gbnf':
      case 'grammar':
        return SchemaMode.gbnf;
      case 'json_schema':
      case 'jsonschema':
      case 'structured':
      case 'format':
        return SchemaMode.jsonSchema;
      case 'native_tools':
      case 'native':
      case 'tools':
      default:
        return SchemaMode.nativeTools;
    }
  }

  static FimMode _parseFimMode(Object? raw) {
    final value = raw?.toString().trim().toLowerCase() ?? '';
    switch (value) {
      case 'generate':
      case 'ollama':
        return FimMode.generate;
      case 'infill':
      case 'llama':
        return FimMode.infill;
      case 'none':
      case 'auto':
      default:
        return FimMode.none;
    }
  }

  static EndpointCostTier _parseCostTier(
    Object? raw,
    InferenceProviderType providerType,
  ) {
    final value = raw?.toString().trim().toLowerCase() ?? '';
    switch (value) {
      case 'local':
        return EndpointCostTier.local;
      case 'cheap':
      case 'low':
        return EndpointCostTier.cheap;
      case 'online':
      case 'remote':
        return EndpointCostTier.online;
      default:
        return providerType == InferenceProviderType.nativeProvider
            ? EndpointCostTier.online
            : EndpointCostTier.local;
    }
  }

  static int _asInt(Object? raw, int fallback, {int? min, int? max}) {
    final value = raw is num
        ? raw.toInt()
        : int.tryParse(raw?.toString() ?? '') ?? fallback;
    var result = value;
    if (min != null && result < min) result = min;
    if (max != null && result > max) result = max;
    return result;
  }

  static double _asDouble(Object? raw, double fallback) {
    if (raw is num) return raw.toDouble();
    return double.tryParse(raw?.toString() ?? '') ?? fallback;
  }
}
