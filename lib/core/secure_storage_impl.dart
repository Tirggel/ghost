import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../engine.dart';
import 'constants.dart';

/// Implementation of [SecureStorage] using [FlutterSecureStorage].
/// This provides OS-level secure storage (Keychain, Keystore, etc.)
class FlutterSecureStorageImpl implements SecureStorage {
  final _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(),
    lOptions: LinuxOptions(),
  );

  static const String _indexKey = '_ghost_secure_keys_index';
  static Future<void> _indexQueue = Future<void>.value();

  static const List<String> _knownStaticKeys = [
    'auth_token',
    'client_token',
    'agent_config',
    'user_config',
    'channels_config',
    'tools_config',
    'session_config',
    'identity_config',
    'integrations_config',
    'security_config',
    'memory_config',
    'custom_agents_config',
    'billing_config',
    'migration_v1_done',
    'skills_optout_migration_v1_done',
    'model_capability_overrides',
    'google_client_id_web',
    'google_client_id_desktop',
    'google_client_secret',
    'google_access_token',
    'google_api_key',
    'grok_api_key',
    'telegram_bot_token',
    'ms_graph_access_token',
    'ms_client_id',
    'payment_card_number',
    'payment_card_expiry',
    'payment_card_cvv',
    'payment_card_holder',
    'payment_card_transactions',
    'reown_project_id',
    'agent_wallet_private_key',
    'active_chain_id',
    'show_personal_wallet',
    'show_agent_wallet',
    'show_binance',
    'binance_api_key',
    'binance_secret_key',
    'show_binance_demo',
    'binance_demo_api_key',
    'binance_demo_secret_key',
  ];

  static List<String> _allKnownKeys() {
    final keys = <String>[..._knownStaticKeys];
    for (final p in AppConstants.aiProviders) {
      final id = p['id']!;
      if (AppConstants.isLocalProvider(id)) {
        keys.add('${id}_base_url');
      } else {
        keys.add('${id}_api_key');
      }
    }
    for (final c in AppConstants.chatChannels) {
      keys.add('${c['id']}_token');
    }
    return keys;
  }

  Future<void> _runSerializedIndex(Future<void> Function() task) {
    final next = _indexQueue.then((_) => task(), onError: (_) => task());
    _indexQueue = next.catchError((_) {});
    return next;
  }

  Future<void> _addToIndex(String key) async {
    if (!kIsWeb && Platform.isLinux) {
      if (key == _indexKey) return;
      await _runSerializedIndex(() async {
        try {
          final raw = await _storage.read(key: _indexKey);
          final List<String> keys =
              raw != null ? List<String>.from(jsonDecode(raw) as List) : [];
          if (!keys.contains(key)) {
            keys.add(key);
            await _storage.write(key: _indexKey, value: jsonEncode(keys));
          }
        } catch (_) {}
      });
    }
  }

  Future<void> _removeFromIndex(String key) async {
    if (!kIsWeb && Platform.isLinux) {
      if (key == _indexKey) return;
      await _runSerializedIndex(() async {
        try {
          final raw = await _storage.read(key: _indexKey);
          if (raw != null) {
            final List<String> keys = List<String>.from(jsonDecode(raw) as List);
            if (keys.remove(key)) {
              await _storage.write(key: _indexKey, value: jsonEncode(keys));
            }
          }
        } catch (_) {}
      });
    }
  }

  @override
  Future<void> set(String key, String value) async {
    await _storage.write(key: key, value: value);
    await _addToIndex(key);
  }

  @override
  Future<String?> get(String key) async {
    return await _storage.read(key: key);
  }

  @override
  Future<void> remove(String key) async {
    await _storage.delete(key: key);
    await _removeFromIndex(key);
  }

  @override
  Future<bool> has(String key) async {
    return await _storage.containsKey(key: key);
  }

  @override
  Future<List<String>> listKeys() async {
    if (!kIsWeb && !Platform.isLinux) {
      final all = await _storage.readAll();
      return all.keys.where((k) => k != _indexKey).toList();
    }

    // On Linux, avoid using _storage.readAll() as it is known to freeze/hang indefinitely
    // with certain libsecret setups.
    final activeKeys = <String>{};

    // 1. Discover from Index
    try {
      final raw = await _storage.read(key: _indexKey);
      if (raw != null) {
        for (final k in List<String>.from(jsonDecode(raw) as List)) {
          if (k != _indexKey && await _storage.containsKey(key: k)) {
            activeKeys.add(k);
          }
        }
      }
    } catch (_) {}

    // 2. Fallback discovery across all known Ghost keys
    for (final key in _allKnownKeys()) {
      if (!activeKeys.contains(key) && await _storage.containsKey(key: key)) {
        activeKeys.add(key);
        await _addToIndex(key);
      }
    }

    return activeKeys.toList();
  }

  @override
  void clearCache() {
    // FlutterSecureStorage doesn't have a manual cache to clear.
  }

  @override
  Future<void> deleteVault() async {
    try {
      final keysToDelete = <String>{};
      try {
        keysToDelete.addAll(await listKeys());
      } catch (_) {}
      if (!kIsWeb && Platform.isLinux) {
        keysToDelete.addAll(_allKnownKeys());
      }
      for (final key in keysToDelete) {
        try {
          // Overwrite before deleting to ensure data is gone even if delete fails
          await _storage.write(key: key, value: '');
          await _storage.delete(key: key);
        } catch (_) {}
      }
      try {
        await _runSerializedIndex(() async {
          await _storage.delete(key: _indexKey);
        });
      } catch (_) {}
    } catch (_) {}
    try {
      if (!kIsWeb && !Platform.isLinux) {
        await _storage.deleteAll();
      }
    } catch (_) {}
  }

  @override
  Future<void> reinitialize(Uint8List newKey) async {
    // FlutterSecureStorage uses OS-level encryption (Keychain/Keystore)
    // and does not require manual key re-initialization like Hive.
  }

  @override
  Future<void> close() async {
    // FlutterSecureStorage is a stateless wrapper around the OS Keychain/Keystore.
    // Nothing to close here.
  }
}
