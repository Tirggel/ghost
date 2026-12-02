// Ghost — Shared HTTP Keep-Alive client pool for LLM providers.

import 'package:http/http.dart' as http;

/// Provides a shared, long-lived [http.Client] so providers reuse underlying
/// TCP/TLS connections via HTTP Keep-Alive instead of opening a fresh socket
/// per request.
class ProviderHttpPool {
  ProviderHttpPool._();

  static http.Client? _shared;

  /// Returns the shared [http.Client], creating it lazily if needed.
  static http.Client get shared => _shared ??= http.Client();

  /// Closes the current shared client and resets it (for shutdown/tests).
  static void close() {
    _shared?.close();
    _shared = null;
  }

  /// Replaces the shared client (useful for unit tests). Closes the previous
  /// shared client if [closePrevious] is true.
  static void setTestClient(http.Client? client, {bool closePrevious = true}) {
    if (closePrevious) {
      _shared?.close();
    }
    _shared = client;
  }
}
