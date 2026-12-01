// Ghost — Endpoint health probing for the coding router.
//
// Local endpoints (Ollama / llama.cpp) are probed with a very short connect
// timeout (default 500 ms) and cached, so `Auto (Ontology)` can fall back to an
// online provider without stalling a turn when no local server is running.

import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';

import '../config/secure_storage.dart';
import 'inference_endpoint.dart';

final _log = Logger('Ghost.Coding.Probe');

/// Cached health state of one endpoint.
class EndpointHealth {
  const EndpointHealth({
    required this.online,
    required this.checkedAt,
    this.detail,
  });

  final bool online;
  final DateTime checkedAt;
  final String? detail;
}

/// Probes inference endpoints and caches the result for [ttl].
class EndpointProbe {
  EndpointProbe({
    this.localTimeout = const Duration(milliseconds: 500),
    this.remoteTimeout = const Duration(seconds: 3),
    this.ttl = const Duration(seconds: 30),
  });

  /// Hard upper bound for local connect+read (requirement: max. 500 ms).
  final Duration localTimeout;
  final Duration remoteTimeout;
  final Duration ttl;

  final Map<String, EndpointHealth> _cache = {};

  /// Returns true when the endpoint answers its health endpoint in time.
  Future<bool> isOnline(
    InferenceEndpoint endpoint, {
    SecureStorage? storage,
  }) async {
    final cached = _cache[endpoint.canonicalKey];
    if (cached != null &&
        DateTime.now().difference(cached.checkedAt) < ttl) {
      return cached.online;
    }

    final timeout = endpoint.isLocal ? localTimeout : remoteTimeout;
    final health = await _probe(endpoint, timeout: timeout, storage: storage);
    _cache[endpoint.canonicalKey] = health;
    if (!health.online) {
      _log.fine('Endpoint ${endpoint.canonicalKey} offline: ${health.detail}');
    }
    return health.online;
  }

  /// Last known health of [canonicalKey] (null when never probed).
  EndpointHealth? cachedHealth(String canonicalKey) => _cache[canonicalKey];

  /// Drops the cached state for [canonicalKey] (or everything).
  void invalidate([String? canonicalKey]) {
    if (canonicalKey == null) {
      _cache.clear();
    } else {
      _cache.remove(canonicalKey);
    }
  }

  Future<EndpointHealth> _probe(
    InferenceEndpoint endpoint, {
    required Duration timeout,
    SecureStorage? storage,
  }) async {
    if (!endpoint.enabled) {
      return EndpointHealth(
        online: false,
        checkedAt: DateTime.now(),
        detail: 'disabled',
      );
    }

    if (endpoint.providerType == InferenceProviderType.nativeProvider) {
      return _probeNative(endpoint, timeout: timeout, storage: storage);
    }

    final path = switch (endpoint.providerType) {
      InferenceProviderType.ollama => '/api/tags',
      InferenceProviderType.llamaCpp => '/health',
      _ => '/v1/models',
    };

    final uri = Uri.tryParse('${endpoint.normalizedBaseUrl}$path');
    if (uri == null) {
      return EndpointHealth(
        online: false,
        checkedAt: DateTime.now(),
        detail: 'invalid baseUrl',
      );
    }

    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(uri).timeout(timeout);
      final response = await request.close().timeout(timeout);
      // llama.cpp /health returns 503 while loading a model.
      final online = response.statusCode >= 200 && response.statusCode < 500;
      await response.drain<void>().timeout(timeout, onTimeout: () {});
      return EndpointHealth(
        online: online,
        checkedAt: DateTime.now(),
        detail: 'HTTP ${response.statusCode}',
      );
    } catch (e) {
      return EndpointHealth(
        online: false,
        checkedAt: DateTime.now(),
        detail: e.toString(),
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<EndpointHealth> _probeNative(
    InferenceEndpoint endpoint, {
    required Duration timeout,
    SecureStorage? storage,
  }) async {
    final providerId = endpoint.providerId ?? '';
    final modelId = endpoint.modelId;
    if (providerId.isEmpty || modelId.isEmpty) {
      return EndpointHealth(
        online: false,
        checkedAt: DateTime.now(),
        detail: 'native provider without providerId/modelId',
      );
    }
    // Native (online) providers are considered available when configured; a
    // failed call falls back to the default provider inside the agent turn.
    // We intentionally avoid an extra network round-trip here.
    return EndpointHealth(
      online: true,
      checkedAt: DateTime.now(),
      detail: 'native provider $providerId',
    );
  }
}
