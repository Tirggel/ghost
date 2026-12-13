// Ghost — Auto-discovery of local inference servers.
//
// The "LLM Provider API-Keys" tab groups providers into configured and
// unconfigured ones; a local provider counts as configured as soon as its
// server answers on a well-known port. This service probes those ports so the
// tab can show "http://localhost:11434/v1" etc. without the user typing it.
//
// Probes run in parallel with a very short timeout (500 ms) so a machine
// without local models never stalls a config refresh.

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

final _log = Logger('Ghost.LocalProviderDetection');

/// One address that is probed for a local inference server.
class LocalProviderCandidate {
  const LocalProviderCandidate({
    required this.providerId,
    required this.baseUrl,
    this.probePath = '/v1/models',
  });

  /// Ghost provider id, e.g. `ollama` or `llama_cpp`.
  final String providerId;

  /// OpenAI-compatible base URL reported to the UI (always ends in `/v1`).
  final String baseUrl;

  /// Absolute path used for the probe. `/health` is used for llama.cpp because
  /// `llama-server` answers it even while a model is still loading.
  final String probePath;

  Uri get probeUri => Uri.parse(baseUrl).replace(path: probePath);
}

/// Probes well-known local inference endpoints.
class LocalProviderDetection {
  LocalProviderDetection({
    http.Client? client,
    this.timeout = const Duration(milliseconds: 500),
  }) : _client = client ?? http.Client();

  final http.Client _client;

  /// Upper bound for a single probe (connect + read).
  final Duration timeout;

  /// Well-known addresses of the local servers Ghost supports.
  ///
  /// `llama-server` has no fixed port: it defaults to 8080, but coding setups
  /// routinely pick the next ports up, so those are probed as well.
  static const List<LocalProviderCandidate> candidates = [
    LocalProviderCandidate(
      providerId: 'ollama',
      baseUrl: 'http://localhost:11434/v1',
    ),
    LocalProviderCandidate(
      providerId: 'ipex-llm',
      baseUrl: 'http://localhost:11435/v1',
    ),
    LocalProviderCandidate(
      providerId: 'vllm',
      baseUrl: 'http://localhost:8000/v1',
    ),
    LocalProviderCandidate(
      providerId: 'litellm',
      baseUrl: 'http://localhost:4000/v1',
    ),
    LocalProviderCandidate(
      providerId: 'lmstudio',
      baseUrl: 'http://localhost:1234/v1',
    ),
    LocalProviderCandidate(
      providerId: 'llama_cpp',
      baseUrl: 'http://localhost:8080/v1',
      probePath: '/health',
    ),
    LocalProviderCandidate(
      providerId: 'openvino',
      baseUrl: 'http://127.0.0.1:8080/v1',
      probePath: '/health',
    ),
    LocalProviderCandidate(
      providerId: 'llama_cpp',
      baseUrl: 'http://localhost:8081/v1',
      probePath: '/health',
    ),
    LocalProviderCandidate(
      providerId: 'llama_cpp',
      baseUrl: 'http://localhost:8082/v1',
      probePath: '/health',
    ),
  ];

  /// Probes [targets] (default: [candidates]) and returns one
  /// `{'id': providerId, 'url': baseUrl}` entry per reachable provider.
  ///
  /// Probes run concurrently and the first reachable address of a provider
  /// wins, so `llama_cpp` reports a single URL even if several servers run.
  Future<List<Map<String, String>>> detect([
    List<LocalProviderCandidate>? targets,
  ]) async {
    final list = targets ?? candidates;
    final reachable = await Future.wait(list.map(_isReachable));

    final seen = <String>{};
    final detected = <Map<String, String>>[];
    for (var i = 0; i < list.length; i++) {
      if (!reachable[i] || !seen.add(list[i].providerId)) continue;
      detected.add({'id': list[i].providerId, 'url': list[i].baseUrl});
    }
    return detected;
  }

  /// Detects local providers with a short-lived HTTP client and refreshes
  /// [LocalProviderCache].
  static Future<List<Map<String, String>>> discover() async {
    final detection = LocalProviderDetection();
    try {
      final detected = await detection.detect();
      LocalProviderCache.replace(detected);
      return detected;
    } finally {
      detection.dispose();
    }
  }

  /// True when the server answers [candidate]'s probe like the real server.
  ///
  /// llama.cpp answers `/health` with 503 while a model is loading; OpenVINO AI
  /// shares port 8080 and answers `/health` with `family` / `OpenVINO/...`
  /// metadata, so the two are disambiguated by response body. Everything else
  /// must answer `/v1/models` with 200.
  Future<bool> _isReachable(LocalProviderCandidate candidate) async {
    try {
      final response = await _client.get(candidate.probeUri).timeout(timeout);
      final online = _matchesCandidate(candidate, response);
      if (online) {
        _log.fine('Detected ${candidate.providerId} at ${candidate.baseUrl}');
      }
      return online;
    } catch (_) {
      // Not running / not reachable: simply not detected.
      return false;
    }
  }

  static bool _matchesCandidate(
    LocalProviderCandidate candidate,
    http.Response response,
  ) {
    if (candidate.providerId == 'openvino') {
      if (response.statusCode != 200) return false;
      return _looksLikeOpenVinoResponse(candidate.probePath, response.body);
    }
    if (candidate.probePath == '/health') {
      final statusOk =
          response.statusCode == 200 || response.statusCode == 503;
      if (!statusOk) return false;
      if (candidate.providerId == 'llama_cpp' &&
          _looksLikeOpenVinoResponse('/health', response.body)) {
        return false;
      }
      return true;
    }
    return response.statusCode == 200;
  }

  static bool _looksLikeOpenVinoResponse(String probePath, String body) {
    if (body.trim().isEmpty) return false;
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return false;
      if (probePath == '/health') {
        final model = decoded['model']?.toString().toLowerCase() ?? '';
        return decoded.containsKey('family') || model.startsWith('openvino/');
      }
      final data = decoded['data'];
      if (data is List) {
        return data.any((item) {
          if (item is! Map) return false;
          final id = item['id']?.toString().toLowerCase() ?? '';
          return id.startsWith('openvino/');
        });
      }
    } catch (_) {
      return false;
    }
    return false;
  }

  void dispose() => _client.close();
}

/// In-memory snapshot of the last discovery run.
///
/// The API-keys tab shows detected servers, but provider construction only had
/// the vault at hand: a detected llama.cpp on a non-default port (e.g. 8082)
/// stayed unusable until its URL was saved. This cache closes that gap — the
/// saved URL always wins, the detected URL is the fallback, the built-in
/// default comes last.
class LocalProviderCache {
  LocalProviderCache._();

  static final Map<String, String> _urls = <String, String>{};

  /// Base URL of the last detected server for [providerId], if any.
  static String? urlFor(String providerId) => _urls[providerId];

  /// Immutable copy of the current snapshot (provider id → base URL).
  static Map<String, String> get snapshot => Map.unmodifiable(_urls);

  /// Replaces the snapshot with a fresh detection result.
  static void replace(Iterable<Map<String, String>> detected) {
    _urls.clear();
    for (final entry in detected) {
      final id = entry['id'] ?? '';
      final url = entry['url'] ?? '';
      if (id.isEmpty || url.isEmpty) continue;
      _urls[id] = url;
    }
  }

  /// Forgets everything (used by tests and on vault deletion).
  static void clear() => _urls.clear();
}
