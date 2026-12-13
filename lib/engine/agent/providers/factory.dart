import 'dart:convert';
import 'package:logging/logging.dart';
import '../../config/secure_storage.dart';
import '../../infra/errors.dart';
import '../../models/provider.dart';
import '../../infra/env.dart';
import '../../coding/coding_tool_policy.dart';
import '../../coding/inference_endpoint.dart';
import 'anthropic.dart';
import 'http_client_pool.dart';
import 'openai.dart';
import 'gemini.dart';
import 'schema_adapter.dart';
import 'ollama.dart';
import 'llama_cpp.dart';
import 'openvino.dart';
import 'local_provider_detection.dart';
import 'model_availability_tracker.dart';
import 'model_capability_resolver.dart';
import 'model_catalog_filter.dart';

final _log = Logger('Ghost.ProviderFactory');

class ProviderFactory {
  // ---------------------------------------------------------------------------
  // Helper: Is this clearly a native Anthropic (Claude) model?
  // ---------------------------------------------------------------------------
  static bool _isAnthropicModel(String model) =>
      model.startsWith('claude-') ||
      RegExp(r'^(anthropic|claude)/').hasMatch(model);

  // ---------------------------------------------------------------------------
  // Helper: Is this clearly a native Google (Gemini) model?
  // ---------------------------------------------------------------------------
  static bool _isGoogleModel(String model) =>
      model.startsWith('gemini-') || model.startsWith('models/gemini');

  // ---------------------------------------------------------------------------
  // Helper: Is this clearly a DeepSeek model?
  // ---------------------------------------------------------------------------
  static bool _isDeepSeekModel(String model) =>
      model.toLowerCase().contains('deepseek');

  // ---------------------------------------------------------------------------
  // Helper: Is this an OpenRouter-style model? (org/model or org/model:tag,
  // where org is NOT a native provider we already support directly.)
  // ---------------------------------------------------------------------------
  static bool _isOpenRouterModel(String model) {
    if (!model.contains('/')) return false;
    if (_isAnthropicModel(model) ||
        _isGoogleModel(model) ||
        _isDeepSeekModel(model) ||
        model.startsWith('mistral/') ||
        model.startsWith('groq/') ||
        model.startsWith('together/') ||
        model.startsWith('moonshot/') ||
        model.startsWith('kimi-coding/') ||
        model.startsWith('nvidia/') ||
        model.startsWith('zai/') ||
        model.startsWith('huggingface/') ||
        model.startsWith('hf/') ||
        model.startsWith('minimax/') ||
        model.startsWith('qwen/') ||
        model.startsWith('xiaomi/') ||
        model.startsWith('ollama/') ||
        model.startsWith('ipex-llm/') ||
        model.startsWith('vllm/') ||
        model.startsWith('litellm/') ||
        model.startsWith('llama_cpp/') ||
        model.toLowerCase().startsWith('openvino/') ||
        model.startsWith('openai/') ||
        model.startsWith('vercel-ai-gateway/')) {
      return false;
    }
    // Looks like "arcee-ai/trinity-large-preview:free" etc.
    return true;
  }

  // ---------------------------------------------------------------------------
  // Resolve the effective provider, validating the hint against the model name.
  // If the hint conflicts with the model (e.g. provider=anthropic but model is
  // an OpenRouter model), we infer from the model name instead.
  // ---------------------------------------------------------------------------
  static String _resolveProvider(String model, String? hint) {
    final resolved = _doResolve(model, hint);
    _log.fine('Resolved provider for "$model" (hint: $hint) -> $resolved');
    return resolved;
  }

  static String _doResolve(String model, String? hint) {
    // If no hint, infer entirely from model name.
    // We treat empty string as no hint.
    if (hint == null || hint.isEmpty) {
      if (_isAnthropicModel(model)) return 'anthropic';
      if (_isGoogleModel(model)) return 'google';
      if (_isDeepSeekModel(model)) return 'deepseek';
      if (model.startsWith('mistral/')) return 'mistral';
      if (model.startsWith('groq/')) return 'groq';
      if (model.startsWith('together/')) return 'together';
      if (model.startsWith('perplexity/')) return 'perplexity';
      if (model.startsWith('xai/') || model.startsWith('grok/')) return 'xai';
      if (model.startsWith('moonshot/') || model.startsWith('kimi-coding/')) {
        return 'moonshot';
      }
      if (model.startsWith('nvidia/')) return 'nvidia';
      if (model.startsWith('zai/')) return 'zai';
      if (model.startsWith('hf/') || model.startsWith('huggingface/')) {
        return 'huggingface';
      }
      if (model.startsWith('minimax/')) return 'minimax';
      if (model.startsWith('qwen/')) return 'qwen';
      if (model.startsWith('xiaomi/')) return 'xiaomi';
      if (model.startsWith('vercel-ai-gateway/')) return 'vercel-ai-gateway';
      if (model.toLowerCase().startsWith('openvino/')) return 'openvino';
      if (_isOpenRouterModel(model)) return 'openrouter';
      return 'openai';
    }

    // Hint given — validate it is consistent with the model
    switch (hint) {
      case 'anthropic':
        return _isAnthropicModel(model)
            ? 'anthropic'
            : _resolveProvider(model, null);
      case 'google':
        return _isGoogleModel(model) ? 'google' : _resolveProvider(model, null);
      case 'deepseek':
        return _isDeepSeekModel(model)
            ? 'deepseek'
            : _resolveProvider(model, null);
      case 'ollama':
      case 'ipex-llm':
      case 'vllm':
      case 'litellm':
      case 'openvino':
        return hint;
      // openai, openrouter are generic routers — always trust them
      default:
        return hint;
    }
  }

  static String _normalizeUrl(String url, String defaultUrl) {
    String effective = url.isNotEmpty ? url : defaultUrl;
    if (!effective.contains('/v1')) {
      effective = effective.endsWith('/') ? '${effective}v1' : '$effective/v1';
    }
    // Remove trailing slash if present after /v1
    if (effective.endsWith('/')) {
      effective = effective.substring(0, effective.length - 1);
    }
    return effective;
  }

  /// Base URL for a local provider: the saved URL wins, then the URL of the
  /// last auto-detected server, then [fallback].
  static Future<String> _localBaseUrl(
    SecureStorage storage,
    String provider,
    String fallback,
  ) async {
    final stored = (await storage.get('${provider}_base_url') ?? '').trim();
    if (stored.isNotEmpty) return stored;
    final detected = LocalProviderCache.urlFor(provider);
    if (detected != null && detected.isNotEmpty) return detected;
    return fallback;
  }

  /// [baseUrl] if the caller passed one, else the last detected URL, else
  /// [fallback].
  static String _resolveLocalUrl(
    String? baseUrl,
    String provider,
    String fallback,
  ) {
    final explicit = (baseUrl ?? '').trim();
    if (explicit.isNotEmpty) return explicit;
    final detected = LocalProviderCache.urlFor(provider);
    if (detected != null && detected.isNotEmpty) return detected;
    return fallback;
  }

  static Future<AIModelProvider> create({
    required String model,
    String? provider,
    required SecureStorage storage,
  }) async {
    final resolved = _resolveProvider(model, provider);
    _log.fine('Creating provider: $resolved for model: $model');

    switch (resolved) {
      case 'anthropic':
        final apiKey = await storage.get('anthropic_api_key') ??
            Env.get('ANTHROPIC_API_KEY') ??
            '';
        return AnthropicProvider(apiKey: apiKey, model: model);

      case 'google':
        final apiKey = await storage.get('google_api_key') ??
            Env.get('GOOGLE_API_KEY') ??
            '';
        return GeminiProvider(apiKey: apiKey, model: model);

      case 'deepseek':
        final apiKey = await storage.get('deepseek_api_key') ?? '';
        return OpenAIProvider(
          apiKey: apiKey,
          model: model,
          baseUrl: 'https://api.deepseek.com',
          displayName: 'DeepSeek',
          providerId: 'deepseek',
          isReasoningModel:
              model.contains('reasoner') ||
              model.contains('thinking') ||
              model.contains('v4'),
        );

      case 'openrouter':
        final apiKey = await storage.get('openrouter_api_key') ?? '';
        return OpenAIProvider(
          apiKey: apiKey,
          model: model,
          baseUrl: 'https://openrouter.ai/api/v1',
          displayName: 'OpenRouter',
          providerId: 'openrouter',
        );

      case 'mistral':
        final apiKey = await storage.get('mistral_api_key') ?? '';
        return OpenAIProvider(
          apiKey: apiKey,
          model: model.replaceFirst('mistral/', ''),
          baseUrl: 'https://api.mistral.ai/v1',
          displayName: 'Mistral',
          providerId: 'mistral',
        );

      case 'groq':
        final apiKey = await storage.get('groq_api_key') ?? '';
        return OpenAIProvider(
          apiKey: apiKey,
          model: model.replaceFirst('groq/', ''),
          baseUrl: 'https://api.groq.com/openai/v1',
          displayName: 'Groq',
          providerId: 'groq',
        );

      case 'together':
        final apiKey = await storage.get('together_api_key') ?? '';
        return OpenAIProvider(
          apiKey: apiKey,
          model: model.replaceFirst('together/', ''),
          baseUrl: 'https://api.together.xyz/v1',
          displayName: 'Together AI',
          providerId: 'together',
        );

      case 'perplexity':
        final apiKey = await storage.get('perplexity_api_key') ?? '';
        return OpenAIProvider(
          apiKey: apiKey,
          model: model.replaceFirst('perplexity/', ''),
          baseUrl: 'https://api.perplexity.ai',
          displayName: 'Perplexity',
          providerId: 'perplexity',
        );

      case 'xai':
      case 'grok':
        final apiKey = await storage.get('xai_api_key') ??
            await storage.get('grok_api_key') ??
            '';
        return OpenAIProvider(
          apiKey: apiKey,
          model: model.replaceFirst(RegExp(r'^(xai|grok)/'), ''),
          baseUrl: 'https://api.x.ai/v1',
          displayName: 'X.AI (Grok)',
          providerId: 'xai',
        );

      case 'qwen':
        final apiKey = await storage.get('qwen_api_key') ?? '';
        return OpenAIProvider(
          apiKey: apiKey,
          model: model.replaceFirst('qwen/', ''),
          baseUrl: 'https://dashscope-intl.aliyuncs.com/compatible-mode/v1',
          displayName: 'Qwen (Alibaba)',
          providerId: 'qwen',
        );

      case 'moonshot':
        final apiKey = await storage.get('moonshot_api_key') ?? '';
        final cleanModel = model
            .replaceFirst('moonshot/', '')
            .replaceFirst('kimi-coding/', '');
        return OpenAIProvider(
          apiKey: apiKey,
          model: cleanModel,
          baseUrl: 'https://api.moonshot.ai/v1',
          displayName: 'Moonshot (Kimi)',
          providerId: 'moonshot',
        );

      case 'nvidia':
        final apiKey = await storage.get('nvidia_api_key') ?? '';
        return OpenAIProvider(
          apiKey: apiKey,
          model: model.replaceFirst('nvidia/', ''),
          baseUrl: 'https://integrate.api.nvidia.com/v1',
          displayName: 'NVIDIA',
          providerId: 'nvidia',
        );

      case 'zai':
        final apiKey = await storage.get('zai_api_key') ?? '';
        return OpenAIProvider(
          apiKey: apiKey,
          model: model.replaceFirst('zai/', ''),
          baseUrl: 'https://api.z.ai/api/paas/v4',
          displayName: 'Z.AI (GLM)',
          providerId: 'zai',
        );

      case 'huggingface':
        final apiKey = await storage.get('huggingface_api_key') ?? '';
        return OpenAIProvider(
          apiKey: apiKey,
          model: model.replaceFirst('huggingface/', '').replaceFirst('hf/', ''),
          baseUrl: 'https://router.huggingface.co/v1',
          displayName: 'Hugging Face',
          providerId: 'huggingface',
        );

      case 'vllm':
        final effectiveUrl = _normalizeUrl(
          await _localBaseUrl(storage, 'vllm', 'http://localhost:8000/v1'),
          'http://localhost:8000/v1',
        );
        return OpenAIProvider(
          apiKey: 'vllm',
          model: model,
          baseUrl: effectiveUrl,
          displayName: 'vLLM (Local)',
          providerId: 'vllm',
        );

      case 'litellm':
        final apiKey = await storage.get('litellm_api_key') ?? 'litellm';
        final effectiveUrl = await _localBaseUrl(
          storage,
          'litellm',
          'http://localhost:4000',
        );
        return OpenAIProvider(
          apiKey: apiKey,
          model: model,
          baseUrl: effectiveUrl,
          displayName: 'LiteLLM',
          providerId: 'litellm',
        );

      case 'ollama':
        final effectiveUrl = _normalizeUrl(
          await _localBaseUrl(storage, 'ollama', 'http://localhost:11434/v1'),
          'http://localhost:11434/v1',
        );
        return OpenAIProvider(
          apiKey: 'ollama',
          model: model,
          baseUrl: effectiveUrl,
          displayName: 'Ollama',
          providerId: 'ollama',
        );

      case 'ipex-llm':
        final effectiveUrl = _normalizeUrl(
          await _localBaseUrl(
            storage,
            'ipex-llm',
            'http://localhost:11435/v1',
          ),
          'http://localhost:11435/v1',
        );
        return OpenAIProvider(
          apiKey: 'ipex-llm',
          model: model,
          baseUrl: effectiveUrl,
          displayName: 'IPEX-LLM (Intel)',
          providerId: 'ipex-llm',
        );

      case 'lmstudio':
        final effectiveUrl = _normalizeUrl(
          await _localBaseUrl(
            storage,
            'lmstudio',
            'http://localhost:1234/v1',
          ),
          'http://localhost:1234/v1',
        );
        return OpenAIProvider(
          apiKey: 'lmstudio',
          model: model,
          baseUrl: effectiveUrl,
          displayName: 'LM Studio (Local)',
          providerId: 'lmstudio',
        );

      case 'llama_cpp':
        // llama.cpp is OpenAI-compatible for chat and defaults to port 8080;
        // an auto-detected server (e.g. on 8082) is used when nothing is saved.
        final effectiveUrl = _normalizeUrl(
          await _localBaseUrl(
            storage,
            'llama_cpp',
            'http://localhost:8080/v1',
          ),
          'http://localhost:8080/v1',
        );
        return LlamaCppProvider(
          baseUrl: effectiveUrl,
          model: model,
          displayName: 'llama.cpp (Local)',
        );

      case 'openvino':
        final effectiveUrl = _normalizeUrl(
          await _localBaseUrl(
            storage,
            'openvino',
            'http://127.0.0.1:8080/v1',
          ),
          'http://127.0.0.1:8080/v1',
        );
        return OpenVinoProvider(
          model: model,
          baseUrl: effectiveUrl,
          displayName: 'OpenVINO AI (Local)',
        );

      case 'minimax':
        // MiniMax uses Anthropic Messages-compatible API
        final apiKey = await storage.get('minimax_api_key') ?? '';
        return AnthropicProvider(
          apiKey: apiKey,
          model: model.replaceFirst('minimax/', ''),
          baseUrl: 'https://api.minimax.io/anthropic/v1/messages',
          providerId: 'minimax',
          displayName: 'MiniMax',
        );

      case 'xiaomi':
        // Xiaomi MiMo uses Anthropic Messages-compatible API
        final apiKey = await storage.get('xiaomi_api_key') ?? '';
        return AnthropicProvider(
          apiKey: apiKey,
          model: model.replaceFirst('xiaomi/', ''),
          baseUrl: 'https://api.xiaomimimo.com/anthropic/v1/messages',
          providerId: 'xiaomi',
          displayName: 'Xiaomi MiMo',
        );

      case 'vercel-ai-gateway':
        final apiKey = await storage.get('vercel_ai_gateway_api_key') ?? '';
        return OpenAIProvider(
          apiKey: apiKey,
          model: model.replaceFirst('vercel-ai-gateway/', ''),
          baseUrl: 'https://ai-gateway.vercel.sh/v1',
          displayName: 'Vercel AI Gateway',
          providerId: 'vercel-ai-gateway',
        );

      case 'openai':
      default:
        final apiKey = await storage.get('openai_api_key') ??
            Env.get('OPENAI_API_KEY') ??
            '';
        return OpenAIProvider(apiKey: apiKey, model: model);
    }
  }

  /// Strips a trailing `/v1` (native Ollama / llama.cpp root URLs).
  static String _stripV1(String url) {
    var effective = url.trim();
    while (effective.endsWith('/')) {
      effective = effective.substring(0, effective.length - 1);
    }
    if (effective.endsWith('/v1')) {
      effective = effective.substring(0, effective.length - 3);
    }
    return effective;
  }

  /// Resolves the API key/token for an endpoint from the vault or environment.
  static Future<String?> _keyForEndpoint(
    InferenceEndpoint endpoint,
    SecureStorage storage,
  ) async {
    final ref = endpoint.apiKeyRef?.trim();
    if (ref == null || ref.isEmpty) return null;
    try {
      final fromVault = await storage.get(ref);
      if (fromVault != null && fromVault.isNotEmpty) return fromVault;
    } catch (_) {}
    final fromEnv = Env.get(ref);
    if (fromEnv != null && fromEnv.isNotEmpty) return fromEnv;
    return null;
  }

  /// Tool calls per answer for an endpoint tier: local CPU models get exactly
  /// one, so they must read a file before patching it.
  static int maxToolCallsForTier(EndpointCostTier tier) =>
      tier == EndpointCostTier.local
          ? CodingToolPolicy.maxToolCallsPerStepLocal
          : ToolSchemaAdapter.defaultMaxToolCalls;

  /// Creates a provider instance for an ontology `InferenzEndpunkt` node.
  ///
  /// Supports `ollama` (native API), `llama_cpp` (llama-server), generic
  /// `openai_compatible` servers and `native_provider` (delegates to the
  /// existing Ghost provider factory).
  static Future<AIModelProvider> createFromEndpoint({
    required InferenceEndpoint endpoint,
    required SecureStorage storage,
  }) async {
    final apiKey = await _keyForEndpoint(endpoint, storage);

    switch (endpoint.providerType) {
      case InferenceProviderType.nativeProvider:
        return create(
          model: endpoint.modelId,
          provider: endpoint.providerId,
          storage: storage,
        );

      case InferenceProviderType.ollama:
        return OllamaProvider(
          baseUrl: _stripV1(endpoint.normalizedBaseUrl),
          model: endpoint.modelId,
          apiKey: apiKey ?? 'ollama',
          numCtx: endpoint.ctx,
          schemaMode: endpoint.schemaMode,
          timeoutMs: endpoint.timeoutMs,
          defaultTemperature: endpoint.temperature,
          defaultMaxTokens: endpoint.maxTokens,
          supportsTools: endpoint.supportsTools,
          maxToolCalls: maxToolCallsForTier(endpoint.costTier),
          displayName: endpoint.label,
          providerId: 'ollama',
        );

      case InferenceProviderType.llamaCpp:
        return LlamaCppProvider(
          baseUrl: _normalizeUrl(endpoint.baseUrl, 'http://localhost:8080/v1'),
          model: endpoint.modelId,
          schemaMode: endpoint.schemaMode,
          timeoutMs: endpoint.timeoutMs,
          defaultTemperature: endpoint.temperature,
          defaultMaxTokens: endpoint.maxTokens,
          numCtx: endpoint.ctx,
          maxToolCalls: maxToolCallsForTier(endpoint.costTier),
          providerId: 'llama_cpp',
          displayName: endpoint.label,
        );

      case InferenceProviderType.openaiCompatible:
        return OpenAIProvider(
          apiKey: apiKey ?? 'local',
          model: endpoint.modelId,
          baseUrl: _normalizeUrl(
            endpoint.baseUrl,
            'http://localhost:8000/v1',
          ),
          providerId: endpoint.providerId ?? 'openai_compatible',
          displayName: endpoint.label,
          numCtx: endpoint.ctx,
        );
    }
  }

  static Future<List<String>> listModels({
    required String provider,
    required String apiKey,
    String? baseUrl,
    ModelListPurpose purpose = ModelListPurpose.chat,
    SecureStorage? storage,
    bool forceRefresh = false,
  }) async {
    _log.fine(
      'Listing models for provider: $provider (purpose: ${purpose.name}, '
      'baseUrl: $baseUrl, apiKey: ${apiKey.startsWith('http') ? '[URL]' : '***'})',
    );

    // Auto-detect if apiKey is actually a baseUrl (common for local providers in UI)
    if (baseUrl == null || baseUrl.isEmpty) {
      if (apiKey.startsWith('http')) {
        baseUrl = apiKey;
      }
    }

    if (forceRefresh && storage != null) {
      await ModelAvailabilityTracker.instance.clearProvider(
        storage,
        provider: provider,
      );
    }

    List<ModelCatalogEntry> entries;
    switch (provider) {
      case 'anthropic':
        entries = await AnthropicProvider.listModelEntries(apiKey);
        break;
      case 'google':
        entries = await GeminiProvider.listModelEntries(apiKey);
        break;
      case 'deepseek':
        entries = await OpenAIProvider.listModelEntries(
          apiKey,
          baseUrl: 'https://api.deepseek.com',
        );
        break;
      case 'openrouter':
        entries = await OpenAIProvider.listModelEntries(
          apiKey,
          baseUrl: 'https://openrouter.ai/api/v1',
        );
        break;
      case 'lmstudio':
        final effectiveUrl = _normalizeUrl(
          _resolveLocalUrl(baseUrl, 'lmstudio', 'http://localhost:1234/v1'),
          'http://localhost:1234/v1',
        );
        entries = await _listLmStudioEntries(effectiveUrl);
        break;
      case 'ollama':
        final effectiveUrl = _resolveLocalUrl(
          baseUrl,
          'ollama',
          'http://localhost:11434',
        );
        entries = await OllamaProvider.listModelEntries(baseUrl: effectiveUrl);
        break;
      case 'ipex-llm':
        final effectiveUrl = _normalizeUrl(
          _resolveLocalUrl(baseUrl, 'ipex-llm', 'http://localhost:11435/v1'),
          'http://localhost:11435/v1',
        );
        entries = await OpenAIProvider.listModelEntries(
          'ipex-llm',
          baseUrl: effectiveUrl,
        );
        break;
      case 'llama_cpp':
        final effectiveUrl = _normalizeUrl(
          _resolveLocalUrl(baseUrl, 'llama_cpp', 'http://localhost:8080/v1'),
          'http://localhost:8080/v1',
        );
        entries = await OpenAIProvider.listModelEntries(
          'llama_cpp',
          baseUrl: effectiveUrl,
        );
        break;
      case 'openvino':
        final effectiveUrl = _normalizeUrl(
          _resolveLocalUrl(baseUrl, 'openvino', 'http://127.0.0.1:8080/v1'),
          'http://127.0.0.1:8080/v1',
        );
        entries = await OpenAIProvider.listModelEntries(
          'openvino',
          baseUrl: effectiveUrl,
        );
        break;
      case 'mistral':
        entries = await OpenAIProvider.listModelEntries(
          apiKey,
          baseUrl: 'https://api.mistral.ai/v1',
        );
        break;
      case 'groq':
        entries = await OpenAIProvider.listModelEntries(
          apiKey,
          baseUrl: 'https://api.groq.com/openai/v1',
        );
        break;
      case 'together':
        entries = await OpenAIProvider.listModelEntries(
          apiKey,
          baseUrl: 'https://api.together.xyz/v1',
        );
        break;
      case 'perplexity':
        entries = await OpenAIProvider.listModelEntries(
          apiKey,
          baseUrl: 'https://api.perplexity.ai',
        );
        break;
      case 'xai':
      case 'grok':
        entries = await OpenAIProvider.listModelEntries(
          apiKey,
          baseUrl: 'https://api.x.ai/v1',
        );
        break;
      case 'moonshot':
        entries = await OpenAIProvider.listModelEntries(
          apiKey,
          baseUrl: 'https://api.moonshot.ai/v1',
        );
        break;
      case 'nvidia':
        entries = await OpenAIProvider.listModelEntries(
          apiKey,
          baseUrl: 'https://integrate.api.nvidia.com/v1',
        );
        break;
      case 'zai':
        entries = await OpenAIProvider.listModelEntries(
          apiKey,
          baseUrl: 'https://api.z.ai/api/paas/v4',
        );
        break;
      case 'huggingface':
        entries = await OpenAIProvider.listModelEntries(
          apiKey,
          baseUrl: 'https://router.huggingface.co/v1',
        );
        break;
      case 'vllm':
        final effectiveUrl = _normalizeUrl(
          _resolveLocalUrl(baseUrl, 'vllm', 'http://localhost:8000/v1'),
          'http://localhost:8000/v1',
        );
        entries = await OpenAIProvider.listModelEntries(
          'vllm',
          baseUrl: effectiveUrl,
        );
        break;
      case 'litellm':
        final effectiveUrl = _resolveLocalUrl(
          baseUrl,
          'litellm',
          'http://localhost:4000',
        );
        entries = await OpenAIProvider.listModelEntries(
          apiKey.isNotEmpty ? apiKey : 'litellm',
          baseUrl: effectiveUrl,
        );
        break;
      case 'minimax':
        entries = const [
          ModelCatalogEntry(id: 'MiniMax-M2.5', isChat: true),
          ModelCatalogEntry(id: 'MiniMax-M2.5-highspeed', isChat: true),
        ];
        break;
      case 'qwen':
        entries = await OpenAIProvider.listModelEntries(
          apiKey,
          baseUrl: 'https://dashscope-intl.aliyuncs.com/compatible-mode/v1',
        );
        break;
      case 'xiaomi':
        entries = const [
          ModelCatalogEntry(id: 'xiaomi-chat', isChat: true),
        ];
        break;
      case 'vercel-ai-gateway':
        entries = await OpenAIProvider.listModelEntries(
          apiKey,
          baseUrl: 'https://ai-gateway.vercel.sh/v1',
        );
        break;
      case 'openai':
      default:
        entries = await OpenAIProvider.listModelEntries(apiKey);
        break;
    }

    final unavailable = storage == null
        ? const <String>{}
        : await ModelAvailabilityTracker.instance.getUnavailableModels(
            storage,
            provider: provider,
            apiKey: baseUrl?.isNotEmpty == true ? baseUrl! : apiKey,
          );

    return ModelCatalogFilter.filterAndSort(
      provider: provider,
      entries: entries,
      purpose: purpose,
      unavailableModels: unavailable,
    );
  }

  /// Resolves the credential/baseUrl string used to scope availability cache
  /// entries for [provider] in [storage].
  static Future<String> resolveCredentialForScope(
    SecureStorage storage,
    String provider,
  ) async {
    final p = provider.trim().toLowerCase();
    const localIds = {
      'ollama',
      'ipex-llm',
      'vllm',
      'litellm',
      'lmstudio',
      'llama_cpp',
      'openvino',
    };
    if (localIds.contains(p)) {
      final stored = (await storage.get('${p}_base_url') ?? '').trim();
      if (stored.isNotEmpty) return stored;
      final detected = LocalProviderCache.urlFor(p);
      if (detected != null && detected.isNotEmpty) return detected;
      return p;
    }
    var key = (await storage.get('${p}_api_key') ?? '').trim();
    if (key.isEmpty && (p == 'xai' || p == 'grok')) {
      key = (await storage.get('grok_api_key') ??
              await storage.get('xai_api_key') ??
              '')
          .trim();
    }
    if (key.isEmpty) {
      if (p == 'google') key = (Env.get('GOOGLE_API_KEY') ?? '').trim();
      if (p == 'anthropic') key = (Env.get('ANTHROPIC_API_KEY') ?? '').trim();
      if (p == 'openai') key = (Env.get('OPENAI_API_KEY') ?? '').trim();
    }
    return key;
  }

  static Future<List<ModelCatalogEntry>> _listLmStudioEntries(
    String effectiveV1Url,
  ) async {
    final nativeBase = _stripV1(effectiveV1Url);
    try {
      final response = await ProviderHttpPool.shared
          .get(Uri.parse('$nativeBase/api/v0/models'))
          .timeout(const Duration(seconds: 3));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        final data = decoded is Map ? decoded['data'] : null;
        if (data is List) {
          final entries = <ModelCatalogEntry>[];
          for (final item in data) {
            if (item is! Map) continue;
            final id = item['id']?.toString() ?? '';
            if (id.isEmpty) continue;
            final type = item['type']?.toString();
            entries.add(ModelCatalogEntry(id: id, type: type));
          }
          if (entries.isNotEmpty) return entries;
        }
      }
    } catch (_) {
      // Fall back to OpenAI-compatible /v1/models below.
    }
    return OpenAIProvider.listModelEntries('lmstudio', baseUrl: effectiveV1Url);
  }

  /// Capability resolution with provenance.
  ///
  /// Looks up user overrides, provider metadata (OpenRouter catalogue,
  /// Ollama `/api/show`, LM Studio, llama.cpp) and finally the curated family
  /// table. Never throws.
  static Future<ModelCapabilityInfo> capabilitiesFor({
    required String model,
    required String provider,
    required SecureStorage storage,
    bool forceRefresh = false,
  }) async {
    final resolved = _resolveProvider(model, provider);
    try {
      final baseUrl = await _capabilityBaseUrl(storage, resolved);
      final info = await ModelCapabilityResolver.instance.resolve(
        provider: resolved,
        model: model,
        storage: storage,
        baseUrl: baseUrl,
        forceRefresh: forceRefresh,
      );
      return maskToTransport(info, resolved);
    } catch (e) {
      _log.warning('Capability resolution failed for $resolved/$model: $e');
      final curated = ModelCapabilityResolver.curated(resolved, model);
      if (curated != null) {
        return maskToTransport(
          ModelCapabilityInfo(
            capabilities: curated,
            source: CapabilitySource.curated,
            detail: 'fallback after resolver error',
          ),
          resolved,
        );
      }
      return ModelCapabilityInfo.unknown('capability resolution failed');
    }
  }

  /// Attachment kinds the provider implementation can serialize on the wire.
  ///
  /// The Gemini provider sends every inline media type as a `DataPart`; the
  /// OpenAI-compatible, Anthropic and Ollama providers only encode images
  /// today. A model may still report more (e.g. through OpenRouter metadata) —
  /// Ghost then falls back to text/notice instead of silently dropping it.
  static Set<AttachmentKind> nativeAttachmentKinds(String provider) {
    if (provider == 'google') {
      return const {
        AttachmentKind.image,
        AttachmentKind.audio,
        AttachmentKind.video,
        AttachmentKind.pdf,
      };
    }
    return const {AttachmentKind.image};
  }

  /// Applies the transport limitation to resolved model capabilities.
  static ModelCapabilityInfo maskToTransport(
    ModelCapabilityInfo info,
    String provider,
  ) {
    final native = nativeAttachmentKinds(provider);
    final caps = info.capabilities;
    final masked = caps.copyWith(
      supportsImage:
          caps.supportsImage && native.contains(AttachmentKind.image),
      supportsAudio:
          caps.supportsAudio && native.contains(AttachmentKind.audio),
      supportsVideo:
          caps.supportsVideo && native.contains(AttachmentKind.video),
      supportsPdf: caps.supportsPdf && native.contains(AttachmentKind.pdf),
    );
    final unchanged = masked.supportsImage == caps.supportsImage &&
        masked.supportsAudio == caps.supportsAudio &&
        masked.supportsVideo == caps.supportsVideo &&
        masked.supportsPdf == caps.supportsPdf;
    if (unchanged) return info;
    return ModelCapabilityInfo(
      capabilities: masked,
      source: info.source,
      detail: info.detail,
      resolvedAt: info.resolvedAt,
    );
  }

  /// Base URL used for provider capability metadata (native server endpoints).
  static Future<String?> _capabilityBaseUrl(
    SecureStorage storage,
    String provider,
  ) async {
    switch (provider) {
      case 'ollama':
        return _normalizeUrl(
          await _localBaseUrl(storage, 'ollama', 'http://localhost:11434/v1'),
          'http://localhost:11434/v1',
        );
      case 'lmstudio':
        return _normalizeUrl(
          await _localBaseUrl(storage, 'lmstudio', 'http://localhost:1234/v1'),
          'http://localhost:1234/v1',
        );
      case 'llama_cpp':
        return _normalizeUrl(
          await _localBaseUrl(storage, 'llama_cpp', 'http://localhost:8080/v1'),
          'http://localhost:8080/v1',
        );
      default:
        return null;
    }
  }

  static Future<ModelCapabilityInfo> getModelCapabilities({
    required String model,
    required String provider,
    required SecureStorage storage,
    bool forceRefresh = false,
  }) {
    return capabilitiesFor(
      model: model,
      provider: provider,
      storage: storage,
      forceRefresh: forceRefresh,
    );
  }

  static Future<List<Map<String, dynamic>>> listModelsDetailed({
    required String provider,
    required String apiKey,
    required SecureStorage storage,
    String? baseUrl,
    ModelListPurpose purpose = ModelListPurpose.chat,
    bool forceRefresh = false,
  }) async {
    final modelIds = await listModels(
      provider: provider,
      apiKey: apiKey,
      baseUrl: baseUrl,
      purpose: purpose,
      storage: storage,
      forceRefresh: forceRefresh,
    );

    final results = <Map<String, dynamic>>[];
    for (final id in modelIds) {
      final info = await capabilitiesFor(
        model: id,
        provider: provider,
        storage: storage,
      );
      results.add({
        'id': id,
        'capabilities': info.capabilities.toJson(),
        'thinking': info.thinking.toJson(),
        'source': info.source.name,
      });
    }
    return results;
  }

  static Future<void> testKey({
    required String provider,
    required String apiKey,
    String? baseUrl,
  }) async {
    // Auto-detect if apiKey is actually a baseUrl (common for local providers in UI)
    if (baseUrl == null || baseUrl.isEmpty) {
      if (apiKey.startsWith('http')) {
        baseUrl = apiKey;
      }
    }

    switch (provider) {
      case 'anthropic':
        await AnthropicProvider(apiKey: apiKey).testConnection();
        break;
      case 'google':
        await GeminiProvider(apiKey: apiKey, model: 'none').testConnection();
        break;
      case 'deepseek':
        await OpenAIProvider(
          apiKey: apiKey,
          baseUrl: 'https://api.deepseek.com',
        ).testConnection();
        break;
      case 'openrouter':
        // OpenRouter's /models endpoint is public and always returns 200,
        // so we must use /auth/key to actually validate the key.
        final orUrl = Uri.parse('https://openrouter.ai/api/v1/auth/key');
        final orResponse = await ProviderHttpPool.shared.get(
          orUrl,
          headers: {'Authorization': 'Bearer $apiKey'},
        );
        if (orResponse.statusCode != 200) {
          throw ProviderError(
            'OpenRouter key invalid (${orResponse.statusCode}): ${orResponse.body}',
            provider: 'openrouter',
          );
        }
        break;
      case 'mistral':
        await OpenAIProvider(
                apiKey: apiKey, baseUrl: 'https://api.mistral.ai/v1')
            .testConnection();
        break;
      case 'groq':
        await OpenAIProvider(
                apiKey: apiKey, baseUrl: 'https://api.groq.com/openai/v1')
            .testConnection();
        break;
      case 'together':
        await OpenAIProvider(
                apiKey: apiKey, baseUrl: 'https://api.together.xyz/v1')
            .testConnection();
        break;
      case 'perplexity':
        await OpenAIProvider(
                apiKey: apiKey, baseUrl: 'https://api.perplexity.ai')
            .testConnection();
        break;
      case 'xai':
      case 'grok':
        await OpenAIProvider(apiKey: apiKey, baseUrl: 'https://api.x.ai/v1')
            .testConnection();
        break;
      case 'moonshot':
        await OpenAIProvider(
                apiKey: apiKey, baseUrl: 'https://api.moonshot.ai/v1')
            .testConnection();
        break;
      case 'nvidia':
        await OpenAIProvider(
                apiKey: apiKey, baseUrl: 'https://integrate.api.nvidia.com/v1')
            .testConnection();
        break;
      case 'zai':
        await OpenAIProvider(
                apiKey: apiKey, baseUrl: 'https://api.z.ai/api/paas/v4')
            .testConnection();
        break;
      case 'huggingface':
        await OpenAIProvider(
                apiKey: apiKey, baseUrl: 'https://router.huggingface.co/v1')
            .testConnection();
        break;
      case 'vllm':
        final effectiveUrl = _normalizeUrl(
          _resolveLocalUrl(baseUrl, 'vllm', 'http://localhost:8000/v1'),
          'http://localhost:8000/v1',
        );
        await OpenAIProvider(
          apiKey: 'vllm',
          baseUrl: effectiveUrl,
        ).testConnection();
        break;
      case 'litellm':
        final effectiveUrl = _resolveLocalUrl(
          baseUrl,
          'litellm',
          'http://localhost:4000',
        );
        await OpenAIProvider(
          apiKey:
              'litellm', // Test connection for local litellm doesn't strictly need a key, or we just use 'litellm'
          baseUrl: effectiveUrl,
        ).testConnection();
        break;
      case 'ollama':
        final effectiveUrl = _normalizeUrl(
          _resolveLocalUrl(baseUrl, 'ollama', 'http://localhost:11434/v1'),
          'http://localhost:11434/v1',
        );
        await OpenAIProvider(
          apiKey: 'ollama',
          baseUrl: effectiveUrl,
        ).testConnection();
        break;
      case 'ipex-llm':
        final effectiveUrl = _normalizeUrl(
          _resolveLocalUrl(baseUrl, 'ipex-llm', 'http://localhost:11435/v1'),
          'http://localhost:11435/v1',
        );
        await OpenAIProvider(
          apiKey: 'ipex-llm',
          baseUrl: effectiveUrl,
        ).testConnection();
        break;
      case 'lmstudio':
        final effectiveUrl = _normalizeUrl(
          _resolveLocalUrl(baseUrl, 'lmstudio', 'http://localhost:1234/v1'),
          'http://localhost:1234/v1',
        );
        await OpenAIProvider(
          apiKey: 'lmstudio',
          baseUrl: effectiveUrl,
        ).testConnection();
        break;
      case 'llama_cpp':
        final effectiveUrl = _normalizeUrl(
          _resolveLocalUrl(baseUrl, 'llama_cpp', 'http://localhost:8080/v1'),
          'http://localhost:8080/v1',
        );
        await LlamaCppProvider(
          baseUrl: effectiveUrl,
          model: 'none',
        ).testConnection();
        break;
      case 'openvino':
        final effectiveUrl = _normalizeUrl(
          _resolveLocalUrl(baseUrl, 'openvino', 'http://127.0.0.1:8080/v1'),
          'http://127.0.0.1:8080/v1',
        );
        await OpenVinoProvider(
          baseUrl: effectiveUrl,
          model: 'none',
        ).testConnection();
        break;
      case 'minimax':
        await AnthropicProvider(
          apiKey: apiKey,
          baseUrl: 'https://api.minimax.io/anthropic/v1/messages',
          providerId: 'minimax',
        ).testConnection();
        break;
      case 'qwen':
        await OpenAIProvider(
                apiKey: apiKey,
                baseUrl:
                    'https://dashscope-intl.aliyuncs.com/compatible-mode/v1')
            .testConnection();
        break;
      case 'xiaomi':
        await AnthropicProvider(
          apiKey: apiKey,
          baseUrl: 'https://api.xiaomimimo.com/anthropic/v1/messages',
          providerId: 'xiaomi',
        ).testConnection();
        break;
      case 'vercel-ai-gateway':
        await OpenAIProvider(
                apiKey: apiKey, baseUrl: 'https://ai-gateway.vercel.sh/v1')
            .testConnection();
        break;
      case 'openai':
      default:
        await OpenAIProvider(apiKey: apiKey).testConnection();
        break;
    }
  }
}
