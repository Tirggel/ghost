// Ghost — Fill-in-the-middle service for inline code completion.
//
// Resolves the `inline_fim` coding route (1.5B FIM model) and delegates to the
// endpoint's `FimCapable` provider (Ollama `/api/generate` with `prompt` +
// `suffix`, llama.cpp `/infill`). The service is provider-agnostic and safe to
// call from the UI/editor layer later on.

import 'package:logging/logging.dart';

import '../agent/providers/factory.dart';
import '../config/secure_storage.dart';
import '../models/provider.dart';
import 'inference_endpoint.dart';

final _log = Logger('Ghost.Coding.Fim');

/// Runs fill-in-the-middle completions against a resolved endpoint.
class FimService {
  FimService({required this.storage});

  final SecureStorage storage;

  /// Completes [prefix] with an optional [suffix] on [endpoint].
  ///
  /// Returns `null` when the endpoint has no FIM support or the call fails; FIM
  /// must never break the surrounding turn.
  Future<FimResult?> complete({
    required InferenceEndpoint endpoint,
    required String prefix,
    String? suffix,
    int maxTokens = 256,
    double? temperature,
    Duration? timeout,
  }) async {
    if (!endpoint.supportsFim) {
      _log.fine('Endpoint ${endpoint.canonicalKey} has no FIM mode configured.');
      return null;
    }
    try {
      final provider = await ProviderFactory.createFromEndpoint(
        endpoint: endpoint,
        storage: storage,
      );
      if (provider is! FimCapable) {
        _log.warning(
          'Provider for ${endpoint.canonicalKey} is not FIM-capable.',
        );
        return null;
      }
      final fimProvider = provider as FimCapable;
      return await fimProvider.fim(
        prefix: prefix,
        suffix: suffix,
        maxTokens: maxTokens,
        temperature: temperature ?? endpoint.temperature,
        timeout: timeout ?? Duration(milliseconds: endpoint.timeoutMs),
      );
    } catch (e) {
      _log.warning('FIM completion via ${endpoint.canonicalKey} failed: $e');
      return null;
    }
  }
}
