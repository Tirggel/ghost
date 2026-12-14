// Ghost — Secure storage for API keys and secrets.
//
// Uses Hive CE with AES-256 for encryption at rest.

import 'dart:io';
import 'dart:typed_data';

import 'package:hive_ce/hive.dart';
import 'package:logging/logging.dart';

import '../infra/errors.dart';

final _log = Logger('Ghost.SecureStorage');

/// Base class for secure storage (API keys, tokens).
abstract class SecureStorage {
  Future<void> set(String key, String value);
  Future<String?> get(String key);
  Future<void> remove(String key);
  Future<bool> has(String key);
  Future<List<String>> listKeys();
  void clearCache();
  Future<void> deleteVault();
  Future<void> reinitialize(Uint8List newKey);
  Future<void> close();
}

/// Secure storage implementation using an encrypted Hive CE box.
class HiveSecureStorage implements SecureStorage {
  HiveSecureStorage({required Uint8List encryptionKey}) : _encryptionKey = encryptionKey;

  /// The 32-byte encryption key for the Hive box.
  Uint8List _encryptionKey;

  static const _boxName = 'vault';
  bool _initialized = false;
  late Box<String> _box;

  Future<void> _ensureOpen() async {
    if (_initialized) return;
    try {
      _box = await Hive.openBox<String>(
        _boxName,
        encryptionCipher: HiveAesCipher(_encryptionKey),
      );
      // Trigger a read to catch decryption errors immediately
      if (_box.isNotEmpty) {
        _box.get(_box.keys.first);
      }
      _initialized = true;
    } catch (e) {
      _log.severe('Failed to open encrypted vault: $e');
      throw ConfigError(
        'Failed to decrypt vault — wrong key or corrupted file',
        code: 'DECRYPT_FAILED',
        cause: e,
      );
    }
  }

  @override
  Future<void> set(String key, String value) async {
    await _ensureOpen();
    await _box.put(key, value);
    _log.fine('Secret stored: $key');
  }

  @override
  Future<String?> get(String key) async {
    await _ensureOpen();
    return _box.get(key);
  }

  @override
  Future<void> remove(String key) async {
    await _ensureOpen();
    await _box.delete(key);
    _log.fine('Secret removed: $key');
  }

  @override
  Future<bool> has(String key) async {
    await _ensureOpen();
    return _box.containsKey(key);
  }

  @override
  Future<List<String>> listKeys() async {
    await _ensureOpen();
    return _box.keys.map((k) => k.toString()).toList();
  }

  @override
  void clearCache() {
    // Hive manages its own caching.
  }

  @override
  Future<void> deleteVault() async {
    try {
      await _ensureOpen();
      await _box.clear();
      await _box.close();
    } catch (e) {
      _log.warning('Could not cleanly clear vault box before deletion: $e');
    }
    try {
      await Hive.deleteBoxFromDisk(_boxName);
    } catch (_) {}
    _initialized = false;
    _log.info('Vault deleted from disk');
  }

  @override
  Future<void> close() async {
    if (_initialized) {
      await _box.close();
      _initialized = false;
      _log.info('Vault closed');
    }
  }

  @override
  Future<void> reinitialize(Uint8List newKey) async {
    if (_initialized) {
      await _box.close();
      _initialized = false;
    }
    _encryptionKey = newKey;
    _log.info('Vault re-initialized with new encryption key');
  }
}

/// Implementation of [SecureStorage] that stays in memory (volatile).
class MemorySecureStorage implements SecureStorage {
  final Map<String, String> _secrets = {};

  @override
  Future<void> set(String key, String value) async {
    _secrets[key] = value;
  }

  @override
  Future<String?> get(String key) async {
    return _secrets[key];
  }

  @override
  Future<void> remove(String key) async {
    _secrets.remove(key);
  }

  @override
  Future<bool> has(String key) async {
    return _secrets.containsKey(key);
  }

  @override
  Future<List<String>> listKeys() async {
    return _secrets.keys.toList();
  }

  @override
  void clearCache() {}

  @override
  Future<void> deleteVault() async {
    _secrets.clear();
  }

  @override
  Future<void> reinitialize(Uint8List newKey) async {
    _secrets.clear();
  }

  @override
  Future<void> close() async {
    _secrets.clear();
  }
}

/// Pure-Dart [SecureStorage] wrapper for headless CLI/ACP runs.
///
/// Reads from an encrypted [HiveSecureStorage] (or in-memory fallback if the
/// vault is locked/corrupt) and transparently falls back to environment
/// variables for all supported AI providers, local LLM endpoints, and
/// external service credentials.
class CliSecureStorage implements SecureStorage {
  CliSecureStorage({
    required SecureStorage inner,
    Map<String, String>? env,
  })  : _inner = inner,
        _env = env ?? Platform.environment;

  final SecureStorage _inner;
  final Map<String, String> _env;

  /// Canonical mapping of Ghost Vault keys to standard and `FLUTTERGHOST_*`
  /// environment variables across all AI providers and integrations.
  static const Map<String, List<String>> envKeyAliases = {
    // Cloud LLM Providers
    'anthropic_api_key': ['FLUTTERGHOST_ANTHROPIC_KEY', 'ANTHROPIC_API_KEY'],
    'openai_api_key': ['FLUTTERGHOST_OPENAI_KEY', 'OPENAI_API_KEY'],
    'google_api_key': [
      'FLUTTERGHOST_GOOGLE_API_KEY',
      'FLUTTERGHOST_GOOGLE_KEY',
      'GOOGLE_API_KEY',
      'GEMINI_API_KEY',
    ],
    'deepseek_api_key': ['FLUTTERGHOST_DEEPSEEK_API_KEY', 'DEEPSEEK_API_KEY'],
    'openrouter_api_key': [
      'FLUTTERGHOST_OPENROUTER_API_KEY',
      'OPENROUTER_API_KEY',
    ],
    'mistral_api_key': ['FLUTTERGHOST_MISTRAL_API_KEY', 'MISTRAL_API_KEY'],
    'groq_api_key': ['FLUTTERGHOST_GROQ_API_KEY', 'GROQ_API_KEY'],
    'together_api_key': ['FLUTTERGHOST_TOGETHER_API_KEY', 'TOGETHER_API_KEY'],
    'perplexity_api_key': [
      'FLUTTERGHOST_PERPLEXITY_API_KEY',
      'PERPLEXITY_API_KEY',
    ],
    'xai_api_key': ['FLUTTERGHOST_XAI_API_KEY', 'XAI_API_KEY', 'GROK_API_KEY'],
    'qwen_api_key': [
      'FLUTTERGHOST_QWEN_API_KEY',
      'QWEN_API_KEY',
      'DASHSCOPE_API_KEY',
    ],
    'moonshot_api_key': [
      'FLUTTERGHOST_MOONSHOT_API_KEY',
      'MOONSHOT_API_KEY',
      'KIMI_API_KEY',
    ],
    'nvidia_api_key': ['FLUTTERGHOST_NVIDIA_API_KEY', 'NVIDIA_API_KEY'],
    'zai_api_key': ['FLUTTERGHOST_ZAI_API_KEY', 'ZAI_API_KEY', 'GLM_API_KEY'],
    'huggingface_api_key': [
      'FLUTTERGHOST_HUGGINGFACE_API_KEY',
      'HUGGINGFACE_API_KEY',
      'HF_TOKEN',
    ],
    'minimax_api_key': ['FLUTTERGHOST_MINIMAX_API_KEY', 'MINIMAX_API_KEY'],
    'xiaomi_api_key': ['FLUTTERGHOST_XIAOMI_API_KEY', 'XIAOMI_API_KEY'],
    'vercel_ai_gateway_api_key': [
      'FLUTTERGHOST_VERCEL_AI_GATEWAY_API_KEY',
      'VERCEL_AI_GATEWAY_API_KEY',
      'AI_GATEWAY_API_KEY',
    ],
    // Local / Gateway LLM Providers
    'litellm_api_key': ['FLUTTERGHOST_LITELLM_API_KEY', 'LITELLM_API_KEY'],
    'litellm_base_url': ['FLUTTERGHOST_LITELLM_BASE_URL', 'LITELLM_BASE_URL'],
    'ollama_base_url': [
      'FLUTTERGHOST_OLLAMA_BASE_URL',
      'OLLAMA_BASE_URL',
      'OLLAMA_HOST',
    ],
    'lmstudio_base_url': [
      'FLUTTERGHOST_LMSTUDIO_BASE_URL',
      'LMSTUDIO_BASE_URL',
    ],
    'vllm_base_url': ['FLUTTERGHOST_VLLM_BASE_URL', 'VLLM_BASE_URL'],
    'ipex-llm_base_url': [
      'FLUTTERGHOST_IPEX_LLM_BASE_URL',
      'IPEX_LLM_BASE_URL',
    ],
    'openvino_base_url': [
      'FLUTTERGHOST_OPENVINO_BASE_URL',
      'OPENVINO_BASE_URL',
    ],
    // External services / channels / tools
    'github_token': ['FLUTTERGHOST_GITHUB_TOKEN', 'GITHUB_TOKEN', 'GH_TOKEN'],
    'telegram_bot_token': [
      'FLUTTERGHOST_TELEGRAM_BOT_TOKEN',
      'TELEGRAM_BOT_TOKEN',
    ],
    'discord_token': ['FLUTTERGHOST_DISCORD_TOKEN', 'DISCORD_TOKEN'],
    'brave_api_key': ['FLUTTERGHOST_BRAVE_API_KEY', 'BRAVE_API_KEY'],
    'etherscan_api_key': [
      'FLUTTERGHOST_ETHERSCAN_API_KEY',
      'ETHERSCAN_API_KEY',
    ],
    'binance_api_key': ['FLUTTERGHOST_BINANCE_API_KEY', 'BINANCE_API_KEY'],
    'binance_secret_key': [
      'FLUTTERGHOST_BINANCE_SECRET_KEY',
      'BINANCE_SECRET_KEY',
    ],
    'binance_demo_api_key': [
      'FLUTTERGHOST_BINANCE_DEMO_API_KEY',
      'BINANCE_DEMO_API_KEY',
    ],
    'binance_demo_secret_key': [
      'FLUTTERGHOST_BINANCE_DEMO_SECRET_KEY',
      'BINANCE_DEMO_SECRET_KEY',
    ],
  };

  /// Opens a persistent [HiveSecureStorage] encrypted with [encryptionKey],
  /// safely falling back to [MemorySecureStorage] if the vault cannot be
  /// opened or decrypted (e.g., locked by another process or key mismatch).
  static Future<CliSecureStorage> openSafe({
    required Uint8List encryptionKey,
    Map<String, String>? env,
  }) async {
    final hiveVault = HiveSecureStorage(encryptionKey: encryptionKey);
    try {
      await hiveVault.listKeys();
      return CliSecureStorage(inner: hiveVault, env: env);
    } catch (e) {
      _log.warning(
        'Could not open persistent Hive vault ($e); using in-memory vault + environment fallback.',
      );
      try {
        await hiveVault.close();
      } catch (_) {}
      return CliSecureStorage(inner: MemorySecureStorage(), env: env);
    }
  }

  String? _resolveFromEnv(String key) {
    final aliases = envKeyAliases[key];
    if (aliases != null) {
      for (final envName in aliases) {
        final val = _env[envName];
        if (val != null && val.trim().isNotEmpty) {
          return val.trim();
        }
      }
    }

    final normalized = key.replaceAll('-', '_').toUpperCase();
    for (final candidate in ['FLUTTERGHOST_$normalized', normalized]) {
      final val = _env[candidate];
      if (val != null && val.trim().isNotEmpty) {
        return val.trim();
      }
    }
    return null;
  }

  @override
  Future<void> set(String key, String value) => _inner.set(key, value);

  @override
  Future<String?> get(String key) async {
    final stored = await _inner.get(key);
    if (stored != null && stored.isNotEmpty) {
      return stored;
    }
    return _resolveFromEnv(key);
  }

  @override
  Future<void> remove(String key) => _inner.remove(key);

  @override
  Future<bool> has(String key) async {
    if (await _inner.has(key)) {
      final val = await _inner.get(key);
      if (val != null && val.isNotEmpty) return true;
    }
    return _resolveFromEnv(key) != null;
  }

  @override
  Future<List<String>> listKeys() async {
    final keys = <String>{...await _inner.listKeys()};
    for (final key in envKeyAliases.keys) {
      if (_resolveFromEnv(key) != null) {
        keys.add(key);
      }
    }
    return keys.toList();
  }

  @override
  void clearCache() => _inner.clearCache();

  @override
  Future<void> deleteVault() => _inner.deleteVault();

  @override
  Future<void> reinitialize(Uint8List newKey) => _inner.reinitialize(newKey);

  @override
  Future<void> close() => _inner.close();
}
