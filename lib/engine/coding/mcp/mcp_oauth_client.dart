// Ghost — Pure-Dart OAuth 2.1 (PKCE S256) client for Remote HTTP MCP servers.
//
// Implements the core MCP Authorization specification flow:
//  1. Protected Resource Metadata discovery (RFC 9728) + `WWW-Authenticate` probe
//  2. Authorization Server Metadata discovery (RFC 8414 / OIDC fallback)
//  3. Optional Dynamic Client Registration (RFC 7591) when no clientId is set
//  4. Authorization Code + PKCE (S256) with loopback callback on 127.0.0.1:0
//  5. Token persistence in Ghost's SecureStorage (Vault) under `mcp_oauth_*`
//  6. Automatic token refresh before expiry (or forced on HTTP 401)
//
// Security invariants:
//  * Access tokens, refresh tokens and client secrets are NEVER logged or
//    returned in status payloads.
//  * Non-loopback endpoints must use HTTPS.
//  * Loopback callback binds strictly to 127.0.0.1 and validates `state` in
//    constant time before exchanging the authorization code.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import '../../config/secure_storage.dart';

final _log = Logger('Ghost.Coding.McpOAuth');

/// Discovered OAuth 2.1 authorization server metadata.
class McpOAuthMetadata {
  const McpOAuthMetadata({
    required this.authorizationEndpoint,
    required this.tokenEndpoint,
    this.registrationEndpoint,
    this.resource,
    this.scopesSupported = const [],
    this.codeChallengeMethodsSupported = const [],
  });

  final Uri authorizationEndpoint;
  final Uri tokenEndpoint;
  final Uri? registrationEndpoint;
  final String? resource;
  final List<String> scopesSupported;
  final List<String> codeChallengeMethodsSupported;
}

/// Stored OAuth token bundle for one MCP server (Vault-only).
class McpOAuthTokenSet {
  const McpOAuthTokenSet({
    required this.accessToken,
    this.refreshToken,
    this.expiresAt,
    this.scope,
    this.tokenType = 'Bearer',
    this.clientId,
    this.clientSecret,
    required this.tokenEndpoint,
    this.resource,
  });

  factory McpOAuthTokenSet.fromJson(Map<String, dynamic> json) {
    final expiresRaw = json['expiresAt'] as String?;
    return McpOAuthTokenSet(
      accessToken: json['accessToken'] as String? ?? '',
      refreshToken: json['refreshToken'] as String?,
      expiresAt: expiresRaw != null ? DateTime.tryParse(expiresRaw)?.toUtc() : null,
      scope: json['scope'] as String?,
      tokenType: (json['tokenType'] as String?)?.trim().isNotEmpty == true
          ? (json['tokenType'] as String).trim()
          : 'Bearer',
      clientId: json['clientId'] as String?,
      clientSecret: json['clientSecret'] as String?,
      tokenEndpoint: json['tokenEndpoint'] as String? ?? '',
      resource: json['resource'] as String?,
    );
  }

  final String accessToken;
  final String? refreshToken;
  final DateTime? expiresAt;
  final String? scope;
  final String tokenType;
  final String? clientId;
  final String? clientSecret;
  final String tokenEndpoint;
  final String? resource;

  bool isExpired({Duration skew = const Duration(seconds: 60)}) {
    if (expiresAt == null) return false;
    return DateTime.now().toUtc().add(skew).isAfter(expiresAt!);
  }

  Map<String, dynamic> toJson() => {
        'accessToken': accessToken,
        if (refreshToken != null) 'refreshToken': refreshToken,
        if (expiresAt != null) 'expiresAt': expiresAt!.toUtc().toIso8601String(),
        if (scope != null) 'scope': scope,
        'tokenType': tokenType,
        if (clientId != null) 'clientId': clientId,
        if (clientSecret != null) 'clientSecret': clientSecret,
        'tokenEndpoint': tokenEndpoint,
        if (resource != null) 'resource': resource,
      };
}

/// Active loopback authorization flow waiting for browser redirect.
class _PendingOAuthFlow {
  _PendingOAuthFlow({
    required this.authRef,
    required this.serverKey,
    required this.authorizationUrl,
    required this.redirectUri,
    required this.state,
    required this.codeVerifier,
    required this.tokenEndpoint,
    required this.clientId,
    this.clientSecret,
    this.resource,
    required this.callbackServer,
    required this.completer,
    required this.timer,
  });

  final String authRef;
  final String serverKey;
  final String authorizationUrl;
  final String redirectUri;
  final String state;
  final String codeVerifier;
  final Uri tokenEndpoint;
  final String clientId;
  final String? clientSecret;
  final String? resource;
  final HttpServer callbackServer;
  final Completer<McpOAuthTokenSet?> completer;
  final Timer timer;

  Future<void> cancel() async {
    timer.cancel();
    try {
      await callbackServer.close(force: true);
    } catch (_) {}
    if (!completer.isCompleted) {
      completer.complete(null);
    }
  }
}

/// Pure-Dart OAuth 2.1 client for remote HTTP MCP servers.
class McpOAuthClient {
  McpOAuthClient({
    required this.storage,
    http.Client? httpClient,
    this.allowInsecureLoopback = true,
  }) : _http = httpClient ?? http.Client();

  final SecureStorage? storage;
  final http.Client _http;
  final bool allowInsecureLoopback;

  final Map<String, _PendingOAuthFlow> _pending = {};

  /// Canonical Vault storage key for [authRef] (always starts with `mcp_oauth_`).
  static String vaultKeyFor(String authRef) {
    final sanitized =
        authRef.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9._-]'), '_');
    return 'mcp_oauth_$sanitized';
  }

  /// Generates a cryptographically secure PKCE verifier (RFC 7636).
  static String generateCodeVerifier() {
    final rng = Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  /// Computes the S256 PKCE code challenge for [verifier].
  static String computeCodeChallenge(String verifier) {
    final digest = sha256.convert(ascii.encode(verifier));
    return base64UrlEncode(digest.bytes).replaceAll('=', '');
  }

  static String _generateState() {
    final rng = Random.secure();
    final bytes = List<int>.generate(24, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  static bool _constantTimeEquals(String a, String b) {
    final bytesA = utf8.encode(a);
    final bytesB = utf8.encode(b);
    if (bytesA.length != bytesB.length) return false;
    var diff = 0;
    for (var i = 0; i < bytesA.length; i++) {
      diff |= bytesA[i] ^ bytesB[i];
    }
    return diff == 0;
  }

  bool _isAllowedEndpoint(Uri uri) {
    if (uri.scheme == 'https' && uri.host.isNotEmpty) return true;
    if (allowInsecureLoopback && uri.scheme == 'http') {
      final host = uri.host.toLowerCase();
      return host == '127.0.0.1' || host == 'localhost' || host == '::1';
    }
    return false;
  }

  /// Discovers OAuth 2.1 metadata for [resourceUrl] via RFC 9728 + RFC 8414.
  Future<McpOAuthMetadata> discoverMetadata(Uri resourceUrl) async {
    if (!_isAllowedEndpoint(resourceUrl)) {
      throw StateError('OAuth resource URL must use HTTPS (or loopback HTTP).');
    }

    Uri? protectedResourceMetaUri;
    // 1. Optional unauthenticated probe for `WWW-Authenticate: Bearer resource_metadata=...`
    try {
      final probe = await _http
          .get(resourceUrl)
          .timeout(const Duration(seconds: 8));
      final wwwAuth = probe.headers['www-authenticate'] ?? '';
      final match = RegExp(r'resource_metadata="([^"]+)"', caseSensitive: false)
          .firstMatch(wwwAuth);
      if (match != null) {
        final candidate = Uri.tryParse(match.group(1)!);
        if (candidate != null && _isAllowedEndpoint(candidate)) {
          protectedResourceMetaUri = candidate;
        }
      }
    } catch (_) {}

    // 2. Fallback RFC 9728 well-known locations.
    final resourceCandidates = <Uri>[
      if (protectedResourceMetaUri != null) protectedResourceMetaUri,
      if (resourceUrl.path.isNotEmpty && resourceUrl.path != '/')
        resourceUrl.replace(
          path: '/.well-known/oauth-protected-resource${resourceUrl.path}',
          query: null,
          fragment: null,
        ),
      resourceUrl.replace(
        path: '/.well-known/oauth-protected-resource',
        query: null,
        fragment: null,
      ),
    ];

    Map<String, dynamic>? protectedResourceMeta;
    for (final candidate in resourceCandidates) {
      final json = await _fetchJson(candidate);
      if (json != null && json['authorization_servers'] is List) {
        protectedResourceMeta = json;
        break;
      }
    }

    Uri authServerBase = resourceUrl.replace(path: '', query: null, fragment: null);
    final resourceScopes = <String>[];
    String? resourceId = resourceUrl.toString();

    if (protectedResourceMeta != null) {
      final servers = protectedResourceMeta['authorization_servers'] as List;
      if (servers.isNotEmpty) {
        final parsed = Uri.tryParse(servers.first.toString());
        if (parsed != null && _isAllowedEndpoint(parsed)) {
          authServerBase = parsed;
        }
      }
      if (protectedResourceMeta['resource'] is String &&
          (protectedResourceMeta['resource'] as String).trim().isNotEmpty) {
        resourceId = (protectedResourceMeta['resource'] as String).trim();
      }
      if (protectedResourceMeta['scopes_supported'] is List) {
        resourceScopes.addAll(
          (protectedResourceMeta['scopes_supported'] as List)
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty),
        );
      }
    }

    // 3. RFC 8414 authorization server metadata (with OIDC fallback).
    final basePath =
        authServerBase.path.endsWith('/') ? authServerBase.path.substring(0, authServerBase.path.length - 1) : authServerBase.path;
    final asCandidates = <Uri>[
      if (basePath.isNotEmpty)
        authServerBase.replace(
          path: '/.well-known/oauth-authorization-server$basePath',
          query: null,
          fragment: null,
        ),
      authServerBase.replace(
        path: '/.well-known/oauth-authorization-server',
        query: null,
        fragment: null,
      ),
      if (basePath.isNotEmpty)
        authServerBase.replace(
          path: '$basePath/.well-known/openid-configuration',
          query: null,
          fragment: null,
        ),
      authServerBase.replace(
        path: '/.well-known/openid-configuration',
        query: null,
        fragment: null,
      ),
    ];

    Map<String, dynamic>? asMeta;
    for (final candidate in asCandidates) {
      final json = await _fetchJson(candidate);
      if (json != null &&
          json['authorization_endpoint'] is String &&
          json['token_endpoint'] is String) {
        asMeta = json;
        break;
      }
    }
    if (asMeta == null) {
      throw StateError(
        'Could not discover OAuth 2.1 authorization server metadata for ${resourceUrl.host}.',
      );
    }

    final authEndpoint = Uri.tryParse(asMeta['authorization_endpoint'].toString());
    final tokenEndpoint = Uri.tryParse(asMeta['token_endpoint'].toString());
    if (authEndpoint == null ||
        !_isAllowedEndpoint(authEndpoint) ||
        tokenEndpoint == null ||
        !_isAllowedEndpoint(tokenEndpoint)) {
      throw StateError('Discovered OAuth endpoints are invalid or not HTTPS.');
    }

    final regRaw = asMeta['registration_endpoint'] as String?;
    Uri? regEndpoint;
    if (regRaw != null && regRaw.trim().isNotEmpty) {
      final parsed = Uri.tryParse(regRaw.trim());
      if (parsed != null && _isAllowedEndpoint(parsed)) {
        regEndpoint = parsed;
      }
    }

    final methods = (asMeta['code_challenge_methods_supported'] as List?)
            ?.map((e) => e.toString())
            .toList() ??
        const <String>[];
    if (methods.isNotEmpty && !methods.contains('S256')) {
      throw StateError(
        'OAuth server does not advertise required PKCE S256 support.',
      );
    }

    final scopes = resourceScopes.isNotEmpty
        ? resourceScopes
        : ((asMeta['scopes_supported'] as List?)
                ?.map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty)
                .toList() ??
            const <String>[]);

    return McpOAuthMetadata(
      authorizationEndpoint: authEndpoint,
      tokenEndpoint: tokenEndpoint,
      registrationEndpoint: regEndpoint,
      resource: resourceId,
      scopesSupported: scopes,
      codeChallengeMethodsSupported: methods,
    );
  }

  Future<Map<String, dynamic>?> _fetchJson(Uri uri) async {
    try {
      final res = await _http
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 8));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return null;
  }

  /// Dynamic Client Registration (RFC 7591).
  Future<({String clientId, String? clientSecret})> registerClient({
    required Uri registrationEndpoint,
    required String redirectUri,
  }) async {
    if (!_isAllowedEndpoint(registrationEndpoint)) {
      throw StateError('OAuth registration endpoint must use HTTPS.');
    }
    final res = await _http
        .post(
          registrationEndpoint,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'client_name': 'Ghost',
            'redirect_uris': [redirectUri],
            'grant_types': ['authorization_code', 'refresh_token'],
            'response_types': ['code'],
            'token_endpoint_auth_method': 'none',
          }),
        )
        .timeout(const Duration(seconds: 12));

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError(
        'Dynamic OAuth client registration failed (HTTP ${res.statusCode}).',
      );
    }
    final decoded = jsonDecode(res.body);
    if (decoded is! Map || decoded['client_id'] is! String) {
      throw StateError('OAuth registration response omitted client_id.');
    }
    final clientId = (decoded['client_id'] as String).trim();
    if (clientId.isEmpty) {
      throw StateError('OAuth registration returned an empty client_id.');
    }
    final secret = (decoded['client_secret'] as String?)?.trim();
    return (
      clientId: clientId,
      clientSecret: secret == null || secret.isEmpty ? null : secret,
    );
  }

  /// Starts an Authorization Code + PKCE flow with a loopback callback server.
  Future<({String authRef, String authorizationUrl, String redirectUri})>
      startAuthorizationFlow({
    required String serverKey,
    required String authRef,
    required Uri resourceUrl,
    String? clientId,
    String? clientSecret,
    List<String> scopes = const [],
    Duration timeout = const Duration(minutes: 5),
  }) async {
    if (storage == null) {
      throw StateError('Vault storage is required for MCP OAuth.');
    }

    await _pending.remove(authRef)?.cancel();

    final metadata = await discoverMetadata(resourceUrl);
    final callbackServer =
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirectUri = 'http://127.0.0.1:${callbackServer.port}/oauth/callback';

    String resolvedClientId = clientId?.trim() ?? '';
    String? resolvedClientSecret =
        clientSecret?.trim().isNotEmpty == true ? clientSecret!.trim() : null;
    if (resolvedClientId.isEmpty) {
      if (metadata.registrationEndpoint == null) {
        await callbackServer.close(force: true);
        throw StateError(
          'OAuth server does not support Dynamic Client Registration. '
          'Provide a Client ID to connect.',
        );
      }
      try {
        final registered = await registerClient(
          registrationEndpoint: metadata.registrationEndpoint!,
          redirectUri: redirectUri,
        );
        resolvedClientId = registered.clientId;
        resolvedClientSecret ??= registered.clientSecret;
      } catch (e) {
        await callbackServer.close(force: true);
        rethrow;
      }
    }

    final verifier = generateCodeVerifier();
    final challenge = computeCodeChallenge(verifier);
    final state = _generateState();
    final effectiveScopes =
        scopes.isNotEmpty ? scopes : metadata.scopesSupported;

    final queryParams = <String, String>{
      'response_type': 'code',
      'client_id': resolvedClientId,
      'redirect_uri': redirectUri,
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
      'state': state,
      if (effectiveScopes.isNotEmpty) 'scope': effectiveScopes.join(' '),
      if (metadata.resource != null && metadata.resource!.isNotEmpty)
        'resource': metadata.resource!,
    };
    final authorizationUrl = metadata.authorizationEndpoint
        .replace(queryParameters: queryParams)
        .toString();

    final completer = Completer<McpOAuthTokenSet?>();
    final timer = Timer(timeout, () {
      final flow = _pending.remove(authRef);
      flow?.cancel();
    });

    final flow = _PendingOAuthFlow(
      authRef: authRef,
      serverKey: serverKey,
      authorizationUrl: authorizationUrl,
      redirectUri: redirectUri,
      state: state,
      codeVerifier: verifier,
      tokenEndpoint: metadata.tokenEndpoint,
      clientId: resolvedClientId,
      clientSecret: resolvedClientSecret,
      resource: metadata.resource,
      callbackServer: callbackServer,
      completer: completer,
      timer: timer,
    );
    _pending[authRef] = flow;

    unawaited(_listenForCallback(flow));
    return (
      authRef: authRef,
      authorizationUrl: authorizationUrl,
      redirectUri: redirectUri,
    );
  }

  Future<void> _listenForCallback(_PendingOAuthFlow flow) async {
    try {
      await for (final request in flow.callbackServer) {
        if (request.uri.path != '/oauth/callback') {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
          continue;
        }

        final returnedState = request.uri.queryParameters['state'] ?? '';
        final error = request.uri.queryParameters['error'];
        final code = request.uri.queryParameters['code'] ?? '';

        if (error != null && error.isNotEmpty) {
          await _writeCallbackHtml(
            request.response,
            statusCode: HttpStatus.badRequest,
            title: 'Authorization Cancelled',
            message: 'You can close this tab and return to Ghost.',
          );
          _pending.remove(flow.authRef);
          flow.timer.cancel();
          if (!flow.completer.isCompleted) flow.completer.complete(null);
          await flow.callbackServer.close(force: true);
          return;
        }

        if (!_constantTimeEquals(returnedState, flow.state) || code.isEmpty) {
          await _writeCallbackHtml(
            request.response,
            statusCode: HttpStatus.badRequest,
            title: 'Invalid OAuth Callback',
            message: 'State verification failed. Please retry from Ghost.',
          );
          continue;
        }

        try {
          final tokens = await _exchangeCode(flow, code);
          await _saveTokenSet(flow.authRef, tokens);
          await _writeCallbackHtml(
            request.response,
            statusCode: HttpStatus.ok,
            title: 'Connected to Ghost',
            message: 'Authorization complete. You may close this browser tab.',
          );
          _pending.remove(flow.authRef);
          flow.timer.cancel();
          if (!flow.completer.isCompleted) flow.completer.complete(tokens);
        } catch (e) {
          _log.warning('OAuth token exchange failed for ${flow.serverKey}: $e');
          await _writeCallbackHtml(
            request.response,
            statusCode: HttpStatus.internalServerError,
            title: 'Authorization Failed',
            message: 'Token exchange failed. Please return to Ghost and retry.',
          );
          _pending.remove(flow.authRef);
          flow.timer.cancel();
          if (!flow.completer.isCompleted) flow.completer.complete(null);
        } finally {
          await flow.callbackServer.close(force: true);
        }
        return;
      }
    } catch (_) {
      _pending.remove(flow.authRef);
      flow.timer.cancel();
      if (!flow.completer.isCompleted) flow.completer.complete(null);
    }
  }

  Future<void> _writeCallbackHtml(
    HttpResponse response, {
    required int statusCode,
    required String title,
    required String message,
  }) async {
    response.statusCode = statusCode;
    response.headers.contentType = ContentType.html;
    response.write('''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>$title</title>
<style>
body{margin:0;height:100vh;display:flex;align-items:center;justify-content:center;background:#09090B;color:#FAFAFA;font-family:Inter,system-ui,sans-serif;}
.card{max-width:420px;padding:28px;background:#18181B;border:1px solid #27272A;}
h1{margin:0 0 8px;font-size:18px;font-weight:600;}
p{margin:0;color:#A1A1AA;font-size:14px;line-height:1.5;}
</style>
</head>
<body><div class="card"><h1>$title</h1><p>$message</p></div></body>
</html>''');
    await response.close();
  }

  Future<McpOAuthTokenSet> _exchangeCode(
    _PendingOAuthFlow flow,
    String code,
  ) async {
    final body = <String, String>{
      'grant_type': 'authorization_code',
      'code': code,
      'redirect_uri': flow.redirectUri,
      'client_id': flow.clientId,
      'code_verifier': flow.codeVerifier,
      if (flow.clientSecret != null) 'client_secret': flow.clientSecret!,
      if (flow.resource != null && flow.resource!.isNotEmpty)
        'resource': flow.resource!,
    };
    final res = await _http
        .post(
          flow.tokenEndpoint,
          headers: const {
            'Content-Type': 'application/x-www-form-urlencoded',
            'Accept': 'application/json',
          },
          body: body,
        )
        .timeout(const Duration(seconds: 15));

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('OAuth token endpoint returned HTTP ${res.statusCode}.');
    }
    return _parseTokenResponse(
      res.body,
      tokenEndpoint: flow.tokenEndpoint.toString(),
      clientId: flow.clientId,
      clientSecret: flow.clientSecret,
      resource: flow.resource,
    );
  }

  /// Waits for an active flow (or returns the already-saved token bundle if
  /// the callback completed just before this call).
  Future<McpOAuthTokenSet?> waitForFlow(String authRef) async {
    final flow = _pending[authRef];
    if (flow != null) return flow.completer.future;
    return _loadTokenSet(authRef);
  }

  /// Returns a valid token set from Vault, refreshing automatically when needed.
  Future<McpOAuthTokenSet?> getValidToken(
    String authRef, {
    bool forceRefresh = false,
  }) async {
    final current = await _loadTokenSet(authRef);
    if (current == null || current.accessToken.isEmpty) return null;

    if (!forceRefresh && !current.isExpired()) {
      return current;
    }

    if (current.refreshToken == null || current.refreshToken!.isEmpty) {
      return forceRefresh ? null : (current.isExpired(skew: Duration.zero) ? null : current);
    }

    try {
      final refreshed = await _refreshToken(current);
      await _saveTokenSet(authRef, refreshed);
      return refreshed;
    } catch (e) {
      _log.warning('OAuth token refresh failed for "$authRef": $e');
      return null;
    }
  }

  Future<McpOAuthTokenSet> _refreshToken(McpOAuthTokenSet current) async {
    final endpoint = Uri.tryParse(current.tokenEndpoint);
    if (endpoint == null || !_isAllowedEndpoint(endpoint)) {
      throw StateError('Invalid OAuth token endpoint.');
    }
    final body = <String, String>{
      'grant_type': 'refresh_token',
      'refresh_token': current.refreshToken!,
      if (current.clientId != null && current.clientId!.isNotEmpty)
        'client_id': current.clientId!,
      if (current.clientSecret != null && current.clientSecret!.isNotEmpty)
        'client_secret': current.clientSecret!,
      if (current.resource != null && current.resource!.isNotEmpty)
        'resource': current.resource!,
    };
    final res = await _http
        .post(
          endpoint,
          headers: const {
            'Content-Type': 'application/x-www-form-urlencoded',
            'Accept': 'application/json',
          },
          body: body,
        )
        .timeout(const Duration(seconds: 15));

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('OAuth refresh failed (HTTP ${res.statusCode}).');
    }

    return _parseTokenResponse(
      res.body,
      tokenEndpoint: current.tokenEndpoint,
      clientId: current.clientId,
      clientSecret: current.clientSecret,
      resource: current.resource,
      fallbackRefreshToken: current.refreshToken,
      fallbackScope: current.scope,
    );
  }

  McpOAuthTokenSet _parseTokenResponse(
    String rawBody, {
    required String tokenEndpoint,
    String? clientId,
    String? clientSecret,
    String? resource,
    String? fallbackRefreshToken,
    String? fallbackScope,
  }) {
    final decoded = jsonDecode(rawBody);
    if (decoded is! Map || decoded['access_token'] is! String) {
      throw StateError('OAuth token response omitted access_token.');
    }
    final accessToken = (decoded['access_token'] as String).trim();
    if (accessToken.isEmpty) {
      throw StateError('OAuth token response contained an empty access_token.');
    }
    final expiresInRaw = decoded['expires_in'];
    final expiresInSec = expiresInRaw is num
        ? expiresInRaw.toInt()
        : int.tryParse(expiresInRaw?.toString() ?? '');
    final expiresAt = expiresInSec != null && expiresInSec > 0
        ? DateTime.now().toUtc().add(Duration(seconds: expiresInSec))
        : null;
    final refreshRaw = (decoded['refresh_token'] as String?)?.trim();
    final scopeRaw = (decoded['scope'] as String?)?.trim();
    final tokenTypeRaw = (decoded['token_type'] as String?)?.trim();

    return McpOAuthTokenSet(
      accessToken: accessToken,
      refreshToken:
          refreshRaw != null && refreshRaw.isNotEmpty ? refreshRaw : fallbackRefreshToken,
      expiresAt: expiresAt,
      scope: scopeRaw != null && scopeRaw.isNotEmpty ? scopeRaw : fallbackScope,
      tokenType:
          tokenTypeRaw != null && tokenTypeRaw.isNotEmpty ? tokenTypeRaw : 'Bearer',
      clientId: clientId,
      clientSecret: clientSecret,
      tokenEndpoint: tokenEndpoint,
      resource: resource,
    );
  }

  /// Non-secret connection status safe to expose over RPC and UI.
  Future<Map<String, dynamic>> getStatus(String authRef) async {
    final token = await _loadTokenSet(authRef);
    final pending = _pending.containsKey(authRef);
    if (token == null || token.accessToken.isEmpty) {
      return {
        'connected': false,
        'expired': false,
        'hasRefreshToken': false,
        'pending': pending,
      };
    }
    final expired = token.isExpired(skew: Duration.zero);
    final hasRefresh =
        token.refreshToken != null && token.refreshToken!.isNotEmpty;
    return {
      'connected': !expired || hasRefresh,
      'expired': expired,
      'hasRefreshToken': hasRefresh,
      'pending': pending,
      if (token.expiresAt != null)
        'expiresAt': token.expiresAt!.toUtc().toIso8601String(),
      if (token.scope != null && token.scope!.isNotEmpty) 'scope': token.scope,
    };
  }

  /// Cancels pending flows and deletes the stored Vault token bundle.
  Future<void> disconnect(String authRef) async {
    await _pending.remove(authRef)?.cancel();
    if (storage != null) {
      await storage!.remove(vaultKeyFor(authRef));
    }
  }

  Future<void> _saveTokenSet(String authRef, McpOAuthTokenSet tokenSet) async {
    if (storage == null) return;
    await storage!.set(vaultKeyFor(authRef), jsonEncode(tokenSet.toJson()));
  }

  Future<McpOAuthTokenSet?> _loadTokenSet(String authRef) async {
    if (storage == null) return null;
    final raw = await storage!.get(vaultKeyFor(authRef));
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return McpOAuthTokenSet.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return null;
  }

  /// Cancels all pending loopback callback servers.
  Future<void> dispose() async {
    final flows = _pending.values.toList();
    _pending.clear();
    for (final flow in flows) {
      await flow.cancel();
    }
  }
}
