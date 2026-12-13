// Ghost — Runtime model availability & thinking rejection tracker.
//
// Providers frequently return models in `/models` that are unavailable for a
// specific API key (retired for new users, missing entitlement, wrong endpoint
// type). This tracker inspects provider error responses, remembers rejected
// models per `(provider, keyFingerprint)` in the encrypted vault for 24h so
// they vanish from pickers automatically, and detects thinking-parameter
// rejections so turns can gracefully degrade without pruning chat history.

import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:logging/logging.dart';

import '../../config/secure_storage.dart';

final _log = Logger('Ghost.ModelAvailability');

/// Vault key storing unavailable model records keyed by `provider:fingerprint`.
const String unavailableModelsCacheKey = 'unavailable_models_cache';

/// Result of inspecting an error for definitive model unavailability.
class UnavailableModelMatch {
  const UnavailableModelMatch({
    required this.reason,
    this.suggestedReplacement,
  });

  final String reason;
  final String? suggestedReplacement;
}

/// Tracks models rejected by a provider for the active API key / endpoint.
class ModelAvailabilityTracker {
  ModelAvailabilityTracker({
    this.ttl = const Duration(hours: 24),
  });

  static final ModelAvailabilityTracker instance = ModelAvailabilityTracker();

  final Duration ttl;

  /// Inspects [rawError] and returns a match when the error definitively means
  /// the requested model is unavailable / deprecated / inaccessible.
  static UnavailableModelMatch? inspectError(String rawError) {
    final lower = rawError.toLowerCase();
    const patterns = <String>[
      'is no longer available',
      'no longer available to new users',
      'model_not_found',
      'does not exist or you do not have access',
      'not supported in the v1/chat/completions endpoint',
      'has been deprecated',
      'has been shut down',
      'model is retired',
      'is not found for api version',
      'not supported for generatecontent',
      'deprecated and will be shut down',
      'access to this model is restricted',
      'model not found',
    ];

    String? matchedPattern;
    for (final p in patterns) {
      if (lower.contains(p)) {
        matchedPattern = p;
        break;
      }
    }
    if (matchedPattern == null) return null;

    // Extract optional replacement suggestion such as
    // "Please update your code to use models/gemini-3.5-flash-lite".
    String? replacement;
    final useMatch = RegExp(
      r'(?:to use|instead use|try|replace with)\s+(?:models/)?([a-zA-Z0-9._:/-]+)',
      caseSensitive: false,
    ).firstMatch(rawError);
    if (useMatch != null) {
      final candidate = useMatch.group(1)?.trim();
      if (candidate != null &&
          candidate.isNotEmpty &&
          !candidate.startsWith('http')) {
        replacement = candidate.replaceAll(RegExp(r'[.,;)\]]+$'), '');
      }
    }

    return UnavailableModelMatch(
      reason: matchedPattern,
      suggestedReplacement: replacement,
    );
  }

  /// True when [rawError] indicates the provider/model rejected thinking
  /// effort parameters (`thinkingLevel`, `thinkingConfig`, `reasoning_effort`,
  /// `xhigh`, `thinking.budget_tokens`, `think`).
  static bool isThinkingRejectedError(String rawError) {
    final lower = rawError.toLowerCase();
    const markers = <String>[
      'thinkinglevel',
      'thinking_level',
      'thinkingconfig',
      'thinking_config',
      'reasoning_effort',
      'reasoningeffort',
      'budget_tokens',
      'thinking is not supported',
      'does not support thinking',
      'unknown field "think"',
      'xhigh',
    ];
    return markers.any(lower.contains);
  }

  static String keyFingerprint(String apiKey) {
    final trimmed = apiKey.trim();
    if (trimmed.isEmpty) return 'none';
    final digest = sha256.convert(utf8.encode(trimmed)).toString();
    return digest.substring(0, 16);
  }

  static String _scopeKey(String provider, String apiKey) =>
      '${provider.trim().toLowerCase()}:${keyFingerprint(apiKey)}';

  static String _normalizeModel(String model) {
    final m = model.trim().toLowerCase();
    return m.startsWith('models/') ? m.substring('models/'.length) : m;
  }

  Future<Map<String, dynamic>> _readAll(SecureStorage storage) async {
    try {
      final raw = await storage.get(unavailableModelsCacheKey);
      if (raw == null || raw.trim().isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (e) {
      _log.fine('Failed to read unavailable models cache: $e');
    }
    return {};
  }

  Future<void> _writeAll(
    SecureStorage storage,
    Map<String, dynamic> data,
  ) async {
    try {
      await storage.set(unavailableModelsCacheKey, jsonEncode(data));
    } catch (e) {
      _log.fine('Failed to write unavailable models cache: $e');
    }
  }

  /// Returns the normalized model IDs marked unavailable for `(provider, apiKey)`.
  Future<Set<String>> getUnavailableModels(
    SecureStorage storage, {
    required String provider,
    required String apiKey,
  }) async {
    final all = await _readAll(storage);
    final scope = _scopeKey(provider, apiKey);
    final rawBucket = all[scope];
    if (rawBucket is! Map) return const {};

    final now = DateTime.now();
    final active = <String>{};
    var pruned = false;
    final nextBucket = <String, dynamic>{};

    for (final entry in rawBucket.entries) {
      final val = entry.value;
      if (val is! Map) {
        pruned = true;
        continue;
      }
      final ts = DateTime.tryParse(val['at']?.toString() ?? '');
      if (ts == null || now.difference(ts) > ttl) {
        pruned = true;
        continue;
      }
      active.add(entry.key.toString().toLowerCase());
      nextBucket[entry.key.toString()] = val;
    }

    if (pruned) {
      if (nextBucket.isEmpty) {
        all.remove(scope);
      } else {
        all[scope] = nextBucket;
      }
      await _writeAll(storage, all);
    }

    return active;
  }

  /// Records [model] as unavailable for `(provider, apiKey)`.
  Future<void> markUnavailable(
    SecureStorage storage, {
    required String provider,
    required String apiKey,
    required String model,
    String? reason,
  }) async {
    final normalized = _normalizeModel(model);
    if (normalized.isEmpty) return;

    final all = await _readAll(storage);
    final scope = _scopeKey(provider, apiKey);
    final rawBucket = all[scope];
    final bucket = rawBucket is Map
        ? Map<String, dynamic>.from(rawBucket)
        : <String, dynamic>{};

    bucket[normalized] = {
      'at': DateTime.now().toIso8601String(),
      if (reason != null && reason.isNotEmpty) 'reason': reason,
    };
    all[scope] = bucket;
    await _writeAll(storage, all);
  }

  /// Clears cached unavailability entries for [provider] (e.g. on manual refresh).
  Future<void> clearProvider(
    SecureStorage storage, {
    required String provider,
  }) async {
    final prefix = '${provider.trim().toLowerCase()}:';
    final all = await _readAll(storage);
    final keysToRemove =
        all.keys.where((k) => k.toLowerCase().startsWith(prefix)).toList();
    if (keysToRemove.isEmpty) return;
    for (final k in keysToRemove) {
      all.remove(k);
    }
    await _writeAll(storage, all);
  }
}
