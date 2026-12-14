import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import '../core/gateway.dart';
import '../core/constants.dart';
import '../engine/agent/slash_commands.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../core/models/chat_session.dart';
import '../core/models/config_models.dart';
import '../core/models/session_target.dart';
import '../core/models/ontology_ui_models.dart';
export '../core/models/config_models.dart';
export '../core/models/ontology_ui_models.dart';
import '../core/internal_gateway.dart';
import '../core/secure_storage_impl.dart';
import '../core/platform_storage.dart';
import 'chat_provider.dart';
import 'shell_provider.dart';

// The URL of the gateway (defaulting to localhost)
final gatewayUrlProvider = AsyncNotifierProvider<GatewayUrlNotifier, String>(
  () {
    return GatewayUrlNotifier();
  },
);

class GatewayUrlNotifier extends AsyncNotifier<String> {
  static const _key = 'gateway_url';

  @override
  FutureOr<String> build() async {
    // 1. Check if internal gateway is active
    final gatewayManager = InternalGatewayManager();
    if (gatewayManager.isRunning) {
      final port = gatewayManager.port;
      if (port != null) {
        return 'ws://127.0.0.1:$port';
      }
    }

    // 2. Check SharedPreferences (manual override)
    final prefs = await SharedPreferences.getInstance();
    final savedUrl = prefs.getString(_key);
    if (savedUrl != null) return savedUrl;

    // 3. Fallback to local config file discovery
    if (!kIsWeb) {
      try {
        final configPath = await PlatformStorage.getConfigPath();
        final configFile = File(configPath);
        if (await configFile.exists()) {
          final content = await configFile.readAsString();
          final json = jsonDecode(content);
          final port = json['gateway']?['port'];
          if (port != null) {
            final url = 'ws://127.0.0.1:$port';
            return url;
          }
        }
      } catch (_) {}
    }

    // Absolute fallback
    return AppConstants.defaultGatewayUrl;
  }

  Future<void> setUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, url);
    state = AsyncValue.data(url);
  }
}

/// Derives the HTTP base URL from the WebSocket URL.
/// e.g. ws://127.0.0.1:18789 -> http://127.0.0.1:18789
String _gatewayHttpUrl(String wsUrl) {
  return wsUrl
      .replaceFirst('wss://', 'https://')
      .replaceFirst('ws://', 'http://');
}

// The Auth token
final authTokenProvider = AsyncNotifierProvider<AuthTokenNotifier, String?>(() {
  return AuthTokenNotifier();
});

class AuthTokenNotifier extends AsyncNotifier<String?> {
  static const _tokenKey = 'auth_token';
  final _secureStorage = FlutterSecureStorageImpl();

  @override
  FutureOr<String?> build() async {
    // 1. Try secure storage first (preferred)
    final token = await _secureStorage.get(_tokenKey);
    if (token != null && token.isNotEmpty) {
      return token;
    }

    // 2. Fallback to gateway discovery (sync from host)
    final wsUrl = await ref.watch(gatewayUrlProvider.future);
    final baseUrl = _gatewayHttpUrl(wsUrl);
    try {
      final response = await http.get(Uri.parse('$baseUrl/client-token'));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final fetchedToken = data['token'] as String?;
        if (fetchedToken != null && fetchedToken.isNotEmpty) {
          // Persist securely
          await _secureStorage.set(_tokenKey, fetchedToken);
          return fetchedToken;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> setToken(String token) async {
    // Persist securely
    await _secureStorage.set(_tokenKey, token);

    // Sync to gateway
    final wsUrl = await ref.read(gatewayUrlProvider.future);
    final baseUrl = _gatewayHttpUrl(wsUrl);
    try {
      await http.post(
        Uri.parse('$baseUrl/client-token'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'token': token}),
      );
    } catch (_) {}
    state = AsyncValue.data(token);
  }

  Future<void> logout() async {
    ref.read(gatewayClientProvider).disconnect();

    // Clear secure storage
    await _secureStorage.set(_tokenKey, '');
    await _secureStorage.remove(_tokenKey);

    // Clear gateway storage
    final wsUrl = await ref.read(gatewayUrlProvider.future);
    final baseUrl = _gatewayHttpUrl(wsUrl);
    try {
      await http.delete(Uri.parse('$baseUrl/client-token'));
    } catch (_) {}
    state = const AsyncValue.data(null);
  }

  /// Clears the local cached token AND the gateway-side client_token.
  /// Use this during a restore: the gateway is about to restart and will
  /// re-provision the correct token from the restored vault. We must also
  /// clear the server-side client_token so that if authTokenProvider.build()
  /// runs re-discovery (GET /client-token) before the gateway has restarted,
  /// it does NOT get back the stale old token.
  Future<void> clearLocalToken() async {
    await _secureStorage.set(_tokenKey, '');
    await _secureStorage.remove(_tokenKey);

    // Also wipe the server-side client_token. The gateway is still briefly
    // running (restore is deferred), so this HTTP call should succeed.
    final wsUrl = await ref.read(gatewayUrlProvider.future);
    final baseUrl = _gatewayHttpUrl(wsUrl);
    try {
      await http.delete(Uri.parse('$baseUrl/client-token'));
    } catch (_) {}

    state = const AsyncValue.data(null);
  }
}


// Global Gateway Client Instance
final gatewayClientProvider = Provider<GatewayClient>((ref) {
  final urlAsync = ref.watch(gatewayUrlProvider);
  // main.dart ensures we don't build children until gatewayUrlProvider has data,
  // so requireValue is safe here when the UI needs the client.
  final url = urlAsync.value ?? AppConstants.defaultGatewayUrl;
  final client = GatewayClient(url: url);
  ref.onDispose(() => client.dispose());
  return client;
});

// Connection status
final connectionStatusProvider = StreamProvider<ConnectionStatus>((ref) {
  final client = ref.watch(gatewayClientProvider);
  return client.status;
});

// Session History list
final sessionsProvider = NotifierProvider<SessionsNotifier, List<ChatSession>>(
  () {
    return SessionsNotifier();
  },
);

class SessionsNotifier extends Notifier<List<ChatSession>> {
  final List<ChatSession> _pending = [];
  int _sessionUpdateSeq = 0;

  @override
  List<ChatSession> build() {
    // Auto-refresh when authenticated
    ref.listen(connectionStatusProvider, (prev, next) {
      if (next.value == ConnectionStatus.authenticated) {
        refresh();
      }
    });

    final sub = ref.read(gatewayClientProvider).messages.listen((msg) {
      if (msg['method'] == 'agent.session_updated') {
        final sessionId = msg['params']?['sessionId'] as String?;
        final title = msg['params']?['title'] as String?;
        final isTitleManual = msg['params']?['isTitleManual'] as bool?;
        final agentId = msg['params']?['agentId'] as String?;
        final agentName = msg['params']?['agentName'] as String?;
        final workspaceId = msg['params']?['workspaceId'] as String?;
        final workspaceName = msg['params']?['workspaceName'] as String?;
        final hasApprovedSkills =
            (msg['params'] as Map?)?.containsKey('approvedHitlSkills') ?? false;
        final approvedSkills = hasApprovedSkills
            ? ChatSession.parseApprovedSkills(
                msg['params']?['approvedHitlSkills'],
              )
            : null;
        final edited = msg['params']?['edited'] == true;
        if (sessionId != null) {
          _sessionUpdateSeq++;
          final exists = state.any((s) => s.id == sessionId);
          if (!exists || edited) {
            refresh();
          } else if (title != null ||
              isTitleManual != null ||
              agentId != null ||
              agentName != null ||
              workspaceId != null ||
              workspaceName != null ||
              hasApprovedSkills) {
            state = state.map((s) {
              if (s.id == sessionId) {
                return s.copyWith(
                  title: title,
                  isTitleManual: isTitleManual,
                  workspaceId: workspaceId,
                  workspaceName: workspaceName,
                  agentName: agentName,
                  agentId: agentId,
                  approvedHitlSkills: approvedSkills,
                );
              }
              return s;
            }).toList();
          }
          // Also update pending if applicable
          _pending.removeWhere((p) => p.id == sessionId);
        }
      } else if (msg['method'] == 'agent.session_deleted') {
        final sessionId = msg['params']?['sessionId'] as String?;
        if (sessionId != null) {
          _pending.removeWhere((p) => p.id == sessionId);
          state = state.where((s) => s.id != sessionId).toList();
          ref.read(chatProvider.notifier).removeSession(sessionId);
          if (ref.read(shellProvider).activeSessionId == sessionId) {
            ref.read(shellProvider.notifier).setActiveSession(null);
          }
        } else {
          refresh();
        }
      } else if (msg['method'] == 'agent.sessions_cleared') {
        _pending.clear();
        state = [];
        ref.read(chatProvider.notifier).clearAllSessions();
        ref.read(shellProvider.notifier).setActiveSession(null);
      } else if (msg['method'] == 'agent.response' ||
          msg['method'] == 'agent.stream') {
        final sessionId = msg['params']['sessionId'] as String?;
        if (sessionId != null) {
          final exists =
              state.any((s) => s.id == sessionId) ||
              _pending.any((s) => s.id == sessionId);
          if (!exists) {
            refresh();
          }
        }
      }
    });
    ref.onDispose(() => sub.cancel());

    // Initial check
    final status = ref.read(connectionStatusProvider).value;
    if (status == ConnectionStatus.authenticated) {
      Future.microtask(() => refresh());
    }

    return [];
  }

  static String _normalizeAgentScope(String? agentId) {
    final trimmed = agentId?.trim() ?? '';
    if (trimmed.isEmpty || trimmed == 'default') return 'default-agent';
    return trimmed;
  }

  static String? _normalizeWorkspaceScope(String? workspaceId) {
    final trimmed = workspaceId?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  bool _isSessionEmpty(ChatSession s) {
    if (s.messageCount > 0) return false;
    if (SlashCommandParser.isInternalSessionId(s.id)) return false;
    if (s.channelType == 'automation' || s.channelType == 'system') {
      return false;
    }
    final chatState = ref.read(chatProvider)[s.id];
    if (chatState != null &&
        (chatState.messages.isNotEmpty || chatState.isProcessing)) {
      return false;
    }
    return true;
  }

  /// Returns an existing empty ("Neuer Chat") session in the same scope
  /// (per project in Code / Projekte mode, or per agent in General Chat mode).
  ChatSession? findReusableEmptySession({
    String? agentId,
    String? agentName,
    String? workspaceId,
  }) {
    final targetWs = _normalizeWorkspaceScope(workspaceId);
    final targetAgent = _normalizeAgentScope(agentId);
    final targetNameLower = agentName?.trim().toLowerCase();

    final candidates = state.where((s) {
      if (!_isSessionEmpty(s)) return false;
      final sWs = _normalizeWorkspaceScope(s.workspaceId);
      if (targetWs != null) {
        return sWs == targetWs;
      }
      if (sWs != null) return false;
      final sAgent = _normalizeAgentScope(s.agentId);
      if (sAgent == targetAgent) return true;
      if (targetNameLower != null &&
          targetNameLower.isNotEmpty &&
          (s.agentId == null || s.agentId!.trim().isEmpty) &&
          (s.agentName?.trim().toLowerCase() == targetNameLower)) {
        return true;
      }
      return false;
    }).toList();

    if (candidates.isEmpty) return null;
    candidates.sort((a, b) {
      final da = a.lastActiveAt ??
          a.createdAt ??
          DateTime.fromMillisecondsSinceEpoch(0);
      final db = b.lastActiveAt ??
          b.createdAt ??
          DateTime.fromMillisecondsSinceEpoch(0);
      return db.compareTo(da);
    });
    return candidates.first;
  }

  void addPendingSession(ChatSession session) {
    if (session.messageCount == 0) {
      final existing = findReusableEmptySession(
        agentId: session.agentId,
        agentName: session.agentName,
        workspaceId: session.workspaceId,
      );
      if (existing != null) return;
    }
    _pending.add(session);
    state = [...state, session];
  }

  Future<void> refresh() async {
    final client = ref.read(gatewayClientProvider);
    final seqBefore = _sessionUpdateSeq;
    try {
      final result = await client.call('agent.sessions');
      final serverSessions = (result['sessions'] as List<dynamic>)
          .map((s) => ChatSession.fromJson(s as Map<String, dynamic>))
          .toList();

      // Remove from pending if present on server
      _pending.removeWhere((p) => serverSessions.any((s) => s.id == p.id));

      // Combine server + pending
      // Combine server + pending and sort by last active (newest first)
      final combined = [...serverSessions, ..._pending];
      final hadConcurrentUpdate = _sessionUpdateSeq != seqBefore;

      // MERGE: Preserve local token counts and newer live title updates if in-flight
      final updated = combined.map((s) {
        final existing = state.where((old) => old.id == s.id).firstOrNull;
        if (existing != null) {
          final preserveExistingTitle = hadConcurrentUpdate &&
              existing.title != null &&
              (s.title == null || existing.isTitleManual);
          return ChatSession(
            id: s.id,
            title: preserveExistingTitle ? existing.title : s.title,
            isTitleManual: s.isTitleManual ||
                (hadConcurrentUpdate && existing.isTitleManual),
            model: s.model,
            provider: s.provider,
            workspaceId: s.workspaceId ?? existing.workspaceId,
            workspaceName: s.workspaceName ?? existing.workspaceName,
            messageCount: s.messageCount,
            agentName: s.agentName,
            agentId: s.agentId,
            channelType: s.channelType ?? existing.channelType,
            createdAt: s.createdAt,
            lastActiveAt: s.lastActiveAt,
            inputTokens: s.inputTokens > 0
                ? s.inputTokens
                : existing.inputTokens,
            outputTokens: s.outputTokens > 0
                ? s.outputTokens
                : existing.outputTokens,
            approvedHitlSkills: s.approvedHitlSkills,
          );
        }
        return s;
      }).toList();

      updated.sort((a, b) {
        final dateA =
            a.lastActiveAt ??
            a.createdAt ??
            DateTime.fromMillisecondsSinceEpoch(0);
        final dateB =
            b.lastActiveAt ??
            b.createdAt ??
            DateTime.fromMillisecondsSinceEpoch(0);
        return dateB.compareTo(dateA); // Newest first
      });
      state = updated;
    } catch (e) {
      // Refresh failed
    }
  }

  Future<bool> deleteSession(String sessionId) async {
    _pending.removeWhere((s) => s.id == sessionId);
    state = state.where((s) => s.id != sessionId).toList();
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('agent.deleteSession', {'sessionId': sessionId});
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteSessions(List<String> sessionIds) async {
    if (sessionIds.isEmpty) return true;
    final idSet = sessionIds.toSet();
    _pending.removeWhere((s) => idSet.contains(s.id));
    state = state.where((s) => !idSet.contains(s.id)).toList();

    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('agent.deleteSession', {'sessionIds': sessionIds});
      return true;
    } catch (_) {
      for (final id in sessionIds) {
        try {
          await client.call('agent.deleteSession', {'sessionId': id});
        } catch (_) {}
      }
      return false;
    }
  }

  Future<void> setSessionModel(
    String sessionId,
    String model,
    String? provider, {
    String? thinkingEffort,
  }) async {
    final client = ref.read(gatewayClientProvider);
    final clearing = model.trim().isEmpty || model.trim() == 'auto';
    final normalizedEffort = (clearing ||
            thinkingEffort == null ||
            thinkingEffort.trim().isEmpty ||
            thinkingEffort.trim() == 'auto')
        ? null
        : thinkingEffort.trim();

    // Update pending if applicable
    final pIndex = _pending.indexWhere((s) => s.id == sessionId);
    if (pIndex != -1) {
      final old = _pending[pIndex];
      _pending[pIndex] = old.copyWith(
        model: model,
        provider: provider,
        thinkingEffort: normalizedEffort,
        clearThinkingEffort: normalizedEffort == null,
      );
    }

    try {
      await client.call('agent.setSessionModel', {
        'sessionId': sessionId,
        'model': model,
        'provider': provider,
        if (normalizedEffort != null) 'thinkingEffort': normalizedEffort,
      });
      // Update local state
      state = state.map((s) {
        if (s.id == sessionId) {
          return s.copyWith(
            model: model,
            provider: provider,
            thinkingEffort: normalizedEffort,
            clearThinkingEffort: normalizedEffort == null,
          );
        }
        return s;
      }).toList();
    } catch (_) {}
  }

  Future<void> setSessionTitle(String sessionId, String title) async {
    final client = ref.read(gatewayClientProvider);
    _sessionUpdateSeq++;

    // Update pending if applicable
    final pIndex = _pending.indexWhere((s) => s.id == sessionId);
    if (pIndex != -1) {
      final old = _pending[pIndex];
      _pending[pIndex] = old.copyWith(
        title: title,
        isTitleManual: true,
      );
    }

    try {
      await client.call('agent.setSessionTitle', {
        'sessionId': sessionId,
        'title': title,
      });
      // Update local state
      state = state.map((s) {
        if (s.id == sessionId) {
          return s.copyWith(
            title: title,
            isTitleManual: true,
          );
        }
        return s;
      }).toList();
    } catch (_) {}
  }

  Future<void> revokeSessionSkillApproval(
    String sessionId,
    String skillSlug,
  ) async {
    final client = ref.read(gatewayClientProvider);
    try {
      final res = await client.call('agent.revokeSessionSkillApproval', {
        'sessionId': sessionId,
        'skillSlug': skillSlug,
      });
      final updatedList = (res is Map && res.containsKey('approvedHitlSkills'))
          ? ChatSession.parseApprovedSkills(res['approvedHitlSkills'])
          : null;
      state = state.map((s) {
        if (s.id == sessionId) {
          return s.copyWith(
            approvedHitlSkills: updatedList ??
                s.approvedHitlSkills
                    .where((a) => a.slug != skillSlug)
                    .toList(),
          );
        }
        return s;
      }).toList();
    } catch (_) {}
  }

  void updateTokenUsage(String sessionId, int input, int output) {
    state = state.map((s) {
      if (s.id == sessionId) {
        return s.copyWith(
          inputTokens: s.inputTokens + input,
          outputTokens: s.outputTokens + output,
        );
      }
      return s;
    }).toList();
  }
}

// Remote configuration state
final configProvider = NotifierProvider<ConfigNotifier, AppConfig>(() {
  return ConfigNotifier();
});

class ConfigNotifier extends Notifier<AppConfig> {
  @override
  AppConfig build() {
    // Auto-refresh when authenticated
    ref.listen(connectionStatusProvider, (prev, next) {
      if (next.value == ConnectionStatus.authenticated) {
        refresh();
      }
    });

    // Initial check
    final status = ref.read(connectionStatusProvider).value;
    if (status == ConnectionStatus.authenticated) {
      Future.microtask(() => refresh());
    }

    // Listen for remote skill/config changes (e.g. from an agent import)
    final sub = ref.read(gatewayClientProvider).messages.listen((msg) {
      if (msg['method'] == 'skills.changed' ||
          msg['method'] == 'design.changed' ||
          msg['method'] == 'config.changed') {
        if (ref.read(pendingRestartProvider) == null) {
          refresh();
        }
      }
    });
    ref.onDispose(() => sub.cancel());

    return AppConfig.empty();
  }

  Future<void> refresh() async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('config.get') as Map<String, dynamic>;
      state = AppConfig.fromJson(result);
    } catch (_) {}
  }

  Future<void> setModel(String model, {String? provider}) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('config.setModel', {
        'model': model,
        'provider': provider,
      });
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<String?> getKey(String service) async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('config.getKey', {'service': service});
      return result['key'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<void> setKey(String service, String key) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('config.setKey', {'service': service, 'key': key});
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<Map<String, dynamic>> testKey(String service, String key) async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('config.testKey', {
        'service': service,
        'key': key,
      });
      return result as Map<String, dynamic>;
    } catch (e) {
      return {'status': 'error', 'message': e.toString()};
    }
  }

  Future<Map<String, dynamic>> testEmbedding(
    String provider,
    String model,
  ) async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('config.testEmbedding', {
        'provider': provider,
        'model': model,
      });
      return result as Map<String, dynamic>;
    } catch (e) {
      return {'status': 'error', 'message': e.toString()};
    }
  }

  Future<List<String>> listEmbeddingModels(String provider) async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('config.listEmbeddingModels', {
        'provider': provider,
      });
      final List<dynamic> modelsList;
      if (result is Map && result.containsKey('models')) {
        modelsList = result['models'] as List<dynamic>;
      } else {
        modelsList = result as List<dynamic>;
      }
      return modelsList.cast<String>();
    } catch (e) {
      return [];
    }
  }

  Future<List<String>> listModels(
    String provider,
    String? apiKey, {
    String purpose = 'chat',
    bool forceRefresh = false,
  }) async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('config.listModels', {
        'provider': provider,
        'apiKey': apiKey,
        'purpose': purpose,
        if (forceRefresh) 'forceRefresh': true,
      });

      final List<dynamic> modelsList;
      if (result is Map && result.containsKey('models')) {
        modelsList = result['models'] as List<dynamic>;
      } else {
        modelsList = result as List<dynamic>;
      }
      return modelsList.cast<String>();
    } catch (_) {}
    return [];
  }

  Future<List<Map<String, dynamic>>> listModelsDetailed(
    String provider,
    String? apiKey, {
    String purpose = 'chat',
    bool forceRefresh = false,
  }) async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('config.listModelsDetailed', {
        'provider': provider,
        'apiKey': apiKey,
        'purpose': purpose,
        if (forceRefresh) 'forceRefresh': true,
      });
      if (result['status'] == 'ok') {
        final models = List<Map<String, dynamic>>.from(result['models'] as Iterable);
        return models;
      }
    } catch (_) {}
    return [];
  }

  Future<void> updateUser(Map<String, dynamic> userConfig) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('config.updateUser', userConfig);
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> updateIdentity(Map<String, dynamic> identityConfig) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('config.updateIdentity', identityConfig);
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> updateAgent(Map<String, dynamic> agentConfig) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('config.updateAgent', agentConfig);
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> updateAgentSkills(
    List<String> skills, {
    List<String>? disabledSkills,
  }) async {
    await updateAgent({
      'skills': skills,
      if (disabledSkills != null) 'disabledSkills': disabledSkills,
    });
  }

  Future<void> updateAgentWorkspace(String workspace) async {
    await updateAgent({'workspace': workspace});
  }

  Future<void> updateIntegrations(
    Map<String, dynamic> integrationsConfig,
  ) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('config.updateIntegrations', integrationsConfig);
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> updateBilling(Map<String, dynamic> billingConfig) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('config.updateBilling', billingConfig);
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> updateMemory(Map<String, dynamic> memoryConfig) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('config.updateMemory', memoryConfig);
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> updateChannels(Map<String, dynamic> channelsConfig) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('config.updateChannels', channelsConfig);
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> updateTools(Map<String, dynamic> toolsConfig) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('config.updateTools', toolsConfig);
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> updateCoding(Map<String, dynamic> codingConfig) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('config.updateCoding', codingConfig);
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> updateSecurity(Map<String, dynamic> securityConfig) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('config.updateSecurity', securityConfig);
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> addCustomAgent(Map<String, dynamic> agentConfig) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('config.addCustomAgent', agentConfig);
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> updateCustomAgent(Map<String, dynamic> agentConfig) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('config.updateCustomAgent', agentConfig);
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<ModelCapabilityInfo> getModelCapabilities(
    String provider,
    String model, {
    bool forceRefresh = false,
  }) async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('config.getModelCapabilities', {
        'provider': provider,
        'model': model,
        if (forceRefresh) 'forceRefresh': true,
      });
      if (result['status'] == 'ok') {
        return ModelCapabilityInfo.fromJson({
          'capabilities': result['capabilities'],
          'source': result['source'],
          'thinking': result['thinking'],
          'detail': result['detail'],
        });
      }
    } catch (_) {}
    return ModelCapabilityInfo.unknown('capability lookup failed');
  }

  /// Stores (or clears, with null) a per-model capability override.
  Future<void> setModelCapabilitiesOverride(
    String provider,
    String model,
    Map<String, dynamic>? capabilities,
  ) async {
    final client = ref.read(gatewayClientProvider);
    await client.call('config.setModelCapabilitiesOverride', {
      'provider': provider,
      'model': model,
      'capabilities': capabilities,
    });
  }

  /// All stored capability overrides, keyed by `provider/model`.
  Future<Map<String, dynamic>> getModelCapabilitiesOverrides() async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('config.getModelCapabilitiesOverrides');
      final overrides = result['overrides'];
      if (overrides is Map) return Map<String, dynamic>.from(overrides);
    } catch (_) {}
    return {};
  }

  Future<Map<String, dynamic>> getGoogleCredentials() async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('config.getGoogleCredentials');
      return result as Map<String, dynamic>;
    } catch (e) {
      return {'clientIdWeb': '', 'clientIdDesktop': '', 'clientSecret': ''};
    }
  }

  Future<String?> getChannelToken(String channelId) async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('config.getChannelToken', {
        'channelId': channelId,
      });
      return result['token'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<String?> getTelegramToken() async {
    return getChannelToken('telegram');
  }

  Future<void> deleteCustomAgent(String agentId) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('config.deleteCustomAgent', {'id': agentId});
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  // --- Skills ---

  Future<List<dynamic>> listSkills() async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('skills.list');
      return result['skills'] as List<dynamic>;
    } catch (_) {
      return [];
    }
  }

  Future<void> installSkill(String zipBase64) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('skills.install', {'zip': zipBase64});
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> createSkill({
    required String name,
    required String description,
    required String type,
    String? emoji,
  }) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('skills.create', {
        'name': name,
        'description': description,
        'type': type,
        'emoji': emoji,
      });
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> downloadSkillFromGithub(String url) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('skills.downloadFromGithub', {'url': url});
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> deleteSkill(String slug) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('skills.delete', {'slug': slug});
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<String> getSkillMarkdown(String slug) async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('skills.getMarkdown', {'slug': slug});
      return result['content'] as String;
    } catch (_) {
      return '';
    }
  }

  Future<void> updateSkillMarkdown(String slug, String content) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('skills.updateMarkdown', {
        'slug': slug,
        'content': content,
      });
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  /// Toggles the per-skill HITL / System-1 checks (Toolbox → Skills).
  ///
  /// [hitlExempt] / [system1Exempt] disable the respective gate for this one
  /// skill; omit a parameter to leave it unchanged.
  Future<void> setSkillPolicy(
    String slug, {
    bool? hitlExempt,
    bool? system1Exempt,
  }) async {
    if (hitlExempt == null && system1Exempt == null) return;
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('skills.setPolicy', {
        'slug': slug,
        if (hitlExempt != null) 'hitlExempt': hitlExempt,
        if (system1Exempt != null) 'system1Exempt': system1Exempt,
      });
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<String?> backupSkills() async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('skills.backup');
      return result['data'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<void> restoreSkills(String data) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('skills.restore', {'data': data});
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  // --- Design Systems ---

  Future<List<dynamic>> listDesignSystems() async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('design.list');
      return result['systems'] as List<dynamic>;
    } catch (_) {
      return [];
    }
  }

  Future<Map<String, dynamic>?> getDesignSystem(String id) async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('design.get', {'id': id});
      return result['system'] as Map<String, dynamic>?;
    } catch (_) {
      return null;
    }
  }

  Future<void> addDesignSystemFromUrl(String url) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('design.addFromUrl', {'url': url});
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> saveDesignSystem(String id, String name, String content) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('design.save', {
        'id': id,
        'name': name,
        'content': content,
      });
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> deleteDesignSystem(String id) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('design.delete', {'id': id});
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> installDesignSystem(String zipBase64) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('design.install', {'zip': zipBase64});
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  Future<String?> backupDesignSystems() async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('design.backup');
      return result['data'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<void> restoreDesignSystems(String data) async {
    final client = ref.read(gatewayClientProvider);
    try {
      await client.call('design.restore', {'data': data});
      await refresh();
    } catch (e) {
      rethrow;
    }
  }

  // --- Ontology & Knowledge Graph ---

  Future<OntologyStatsDto> getOntologyStats() async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('memory.ontology.stats');
      if (result is Map && result['stats'] is Map) {
        return OntologyStatsDto.fromJson(
          Map<String, dynamic>.from(result['stats'] as Map),
        );
      }
    } catch (_) {}
    return const OntologyStatsDto();
  }

  Future<OntologyListResponseDto> listOntology({
    String category = 'all',
    String query = '',
    int limit = 200,
    int offset = 0,
  }) async {
    final client = ref.read(gatewayClientProvider);
    final result = await client.call('memory.ontology.list', {
      'category': category,
      'query': query,
      'limit': limit,
      'offset': offset,
    });
    return OntologyListResponseDto.fromJson(
      Map<String, dynamic>.from(result as Map),
    );
  }

  Future<Map<String, dynamic>> assertOntologyFact({
    required String subject,
    required String predicate,
    required String object,
    String subjectType = 'Entity',
    String objectType = 'Entity',
    String? subjectKey,
    double confidence = 1.0,
  }) async {
    final client = ref.read(gatewayClientProvider);
    final result = await client.call('memory.ontology.assert', {
      'subject': subject,
      'predicate': predicate,
      'object': object,
      'subjectType': subjectType,
      'objectType': objectType,
      if (subjectKey != null && subjectKey.isNotEmpty) 'subjectKey': subjectKey,
      'confidence': confidence,
    });
    return Map<String, dynamic>.from(result as Map);
  }

  Future<bool> deleteOntologyEdge(int edgeId) async {
    final client = ref.read(gatewayClientProvider);
    final result = await client.call('memory.ontology.deleteEdge', {
      'edgeId': edgeId,
    });
    return (result as Map)['deleted'] == true;
  }

  Future<bool> deleteOntologyNode(String canonicalKey) async {
    final client = ref.read(gatewayClientProvider);
    final result = await client.call('memory.ontology.deleteNode', {
      'canonicalKey': canonicalKey,
    });
    return (result as Map)['deleted'] == true;
  }

  Future<OntologyQueryResponseDto> queryOntologyEntity(
    String entity, {
    int maxDepth = 2,
    int maxResults = 30,
    bool includeIncoming = true,
  }) async {
    final client = ref.read(gatewayClientProvider);
    final result = await client.call('memory.ontology.query', {
      'entity': entity,
      'maxDepth': maxDepth,
      'maxResults': maxResults,
      'includeIncoming': includeIncoming,
    });
    return OntologyQueryResponseDto.fromJson(
      Map<String, dynamic>.from(result as Map),
    );
  }

  Future<String?> backupOntology() async {
    final client = ref.read(gatewayClientProvider);
    final result = await client.call('memory.ontology.backup');
    return (result as Map)['data'] as String?;
  }

  Future<void> restoreOntology(String data) async {
    final client = ref.read(gatewayClientProvider);
    await client.call('memory.ontology.restore', {'data': data});
  }

  Future<OntologyDatasetExportResponseDto> exportOntologyDataset(
    OntologyDatasetExportOptionsDto options,
  ) async {
    final client = ref.read(gatewayClientProvider);
    final result = await client.call(
      'memory.ontology.exportDataset',
      options.toJson(),
    );
    return OntologyDatasetExportResponseDto.fromJson(
      Map<String, dynamic>.from(result as Map),
    );
  }

  Future<OntologyDatasetImportResponseDto> importOntologyDataset(
    String jsonl,
  ) async {
    final client = ref.read(gatewayClientProvider);
    final result = await client.call('memory.ontology.importDataset', {
      'jsonl': jsonl,
    });
    return OntologyDatasetImportResponseDto.fromJson(
      Map<String, dynamic>.from(result as Map),
    );
  }

  // --- Avatar Upload ---

  Future<String?> uploadAvatar(
    String name,
    List<int> bytes,
    String wsUrl,
  ) async {
    final baseUrl = _gatewayHttpUrl(wsUrl);
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/upload?name=${Uri.encodeComponent(name)}'),
        body: bytes,
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['path'] as String?;
      }
    } catch (_) {}
    return null;
  }
}

// -----------------------------------------------------------------------------
// Gateway Logs — Shared in-memory buffer for the Gateway console
// -----------------------------------------------------------------------------

class GatewayLogEntry {

  GatewayLogEntry({
    required this.level,
    required this.message,
    required this.time,
    this.logger,
  });

  factory GatewayLogEntry.fromJson(Map<String, dynamic> json) {
    return GatewayLogEntry(
      level: json['level'] as String? ?? 'INFO',
      message: json['message'] as String? ?? '',
      time: json['time'] != null
          ? DateTime.tryParse(json['time'] as String) ?? DateTime.now()
          : DateTime.now(),
      logger: json['logger'] as String?,
    );
  }
  final String level;
  final String message;
  final DateTime time;
  final String? logger;
}

final gatewayLogsProvider =
    NotifierProvider<GatewayLogsNotifier, List<GatewayLogEntry>>(() {
      return GatewayLogsNotifier();
    });

class GatewayLogsNotifier extends Notifier<List<GatewayLogEntry>> {
  static const int _maxLogs = 500;

  @override
  List<GatewayLogEntry> build() {
    final client = ref.watch(gatewayClientProvider);

    // Initial state is empty if client changes, but we might want to keep history?
    // For now, clean start on client change to avoid mixing logs from different gateways.

    final sub = client.messages.listen((msg) {
      if (msg['method'] == 'gateway.log') {
        final params = msg['params'];
        if (params != null) {
          final entry = GatewayLogEntry.fromJson(
            params as Map<String, dynamic>,
          );
          final next = [...state, entry];
          state = (next.length > _maxLogs)
              ? next.sublist(next.length - _maxLogs)
              : next;
        }
      }
    });

    ref.onDispose(() => sub.cancel());
    return [];
  }

  void clear() => state = [];
}

final skillsProvider = FutureProvider<List<dynamic>>((ref) async {
  // Listen to configProvider to refresh skills when config changes (e.g. after install/delete)
  ref.watch(configProvider);
  return ref.read(configProvider.notifier).listSkills();
});

final designSystemsProvider = FutureProvider<List<dynamic>>((ref) async {
  ref.watch(configProvider);
  return ref.read(configProvider.notifier).listDesignSystems();
});

final currentModelCapabilitiesProvider = FutureProvider<ModelCapabilityInfo>((
  ref,
) async {
  final (provider, model) = ref.watch(
    configProvider.select((c) => (c.agent.provider, c.agent.model)),
  );

  if (provider == null || model == null || provider.isEmpty || model.isEmpty) {
    return ModelCapabilityInfo.unknown('no model configured');
  }

  // Also listen for connection status to refetch if we just reconnected
  final status = ref.watch(connectionStatusProvider).value;
  if (status != ConnectionStatus.authenticated) {
    return ModelCapabilityInfo.unknown('gateway not connected');
  }

  return ref
      .read(configProvider.notifier)
      .getModelCapabilities(provider, model);
});

/// Effective provider/model of a chat session (session pin, else agent default).
final sessionTargetProvider = Provider.family<SessionTarget, String>((
  ref,
  sessionId,
) {
  final config = ref.watch(configProvider);
  final sessions = ref.watch(sessionsProvider);
  final session = sessions.where((s) => s.id == sessionId).firstOrNull;
  return resolveSessionTarget(session: session, config: config);
});

/// Capabilities of the model the given chat session actually runs with.
///
/// A session may pin its own provider/model (`sessionModelDialog`), so the
/// composer must resolve the same target as the send path
/// ([resolveSessionTarget]) instead of looking at the global agent only.
final sessionModelCapabilitiesProvider =
    FutureProvider.family<ModelCapabilityInfo, String>((ref, sessionId) async {
  final target = ref.watch(sessionTargetProvider(sessionId));
  final provider = target.provider;
  final model = target.model;
  if (provider == null || provider.isEmpty || model == null || model.isEmpty) {
    return ModelCapabilityInfo.unknown('no model selected');
  }

  final status = ref.watch(connectionStatusProvider).value;
  if (status != ConnectionStatus.authenticated) {
    return ModelCapabilityInfo.unknown('gateway not connected');
  }

  return ref
      .read(configProvider.notifier)
      .getModelCapabilities(provider, model);
});

// -----------------------------------------------------------------------------
// Workspaces / Projects State
// -----------------------------------------------------------------------------

class WorkspacesState {
  const WorkspacesState({
    this.activeWorkspaceId,
    this.defaultWorkspacePath = '',
    this.activePath = '',
    this.projects = const [],
    this.isLoading = false,
  });

  /// `null` means General Chat Mode (no project selected in the sidebar).
  /// Non-null means Project Mode (`'default'` or a registered project ID).
  final String? activeWorkspaceId;
  final String defaultWorkspacePath;
  final String activePath;
  final List<WorkspaceProject> projects;
  final bool isLoading;

  bool get isProjectMode =>
      activeWorkspaceId != null && activeWorkspaceId!.isNotEmpty;

  WorkspaceProject? get activeProject {
    final id = activeWorkspaceId;
    if (id == null || id.isEmpty) return null;
    final match = projects.where((p) => p.id == id).firstOrNull;
    if (match != null) return match;
    if (id == 'default') {
      final def =
          projects.where((p) => p.id == 'default' || p.isDefault).firstOrNull;
      if (def != null) return def;
      return WorkspaceProject(
        id: 'default',
        name: 'Default Workspace',
        rootPath: defaultWorkspacePath,
        lastOpenedAt: DateTime.fromMillisecondsSinceEpoch(0),
        isDefault: true,
      );
    }
    return null;
  }

  WorkspacesState copyWith({
    String? activeWorkspaceId,
    bool clearActiveWorkspace = false,
    String? defaultWorkspacePath,
    String? activePath,
    List<WorkspaceProject>? projects,
    bool? isLoading,
  }) {
    return WorkspacesState(
      activeWorkspaceId: clearActiveWorkspace
          ? null
          : (activeWorkspaceId ?? this.activeWorkspaceId),
      defaultWorkspacePath: defaultWorkspacePath ?? this.defaultWorkspacePath,
      activePath: activePath ?? this.activePath,
      projects: projects ?? this.projects,
      isLoading: isLoading ?? this.isLoading,
    );
  }
}

final workspacesProvider =
    NotifierProvider<WorkspacesNotifier, WorkspacesState>(() {
  return WorkspacesNotifier();
});

class WorkspacesNotifier extends Notifier<WorkspacesState> {
  bool _hasInitializedMode = false;
  bool _isGeneralChatMode = true;
  String? _lastSelectedProjectId;

  @override
  WorkspacesState build() {
    ref.listen(connectionStatusProvider, (prev, next) {
      if (next.value == ConnectionStatus.authenticated) {
        refresh();
      }
    });

    final status = ref.read(connectionStatusProvider).value;
    if (status == ConnectionStatus.authenticated) {
      Future.microtask(() => refresh());
    }

    final sub = ref.read(gatewayClientProvider).messages.listen((msg) {
      final method = msg['method'];
      if (method == 'workspaces.changed' || method == 'config.changed') {
        refresh();
      }
    });
    ref.onDispose(() => sub.cancel());

    return const WorkspacesState();
  }

  void _applyPayload(
    Map<String, dynamic> payload, {
    bool fromExplicitMutation = false,
  }) {
    final rawList = (payload['workspaces'] as List<dynamic>?) ??
        (payload['projects'] as List<dynamic>?) ??
        const [];
    final projects = rawList
        .whereType<Map<String, dynamic>>()
        .map(WorkspaceProject.fromJson)
        .toList();
    final serverActiveId = payload['activeWorkspaceId'] as String?;
    final defaultPath = payload['defaultWorkspacePath'] as String? ?? '';
    final activePath = payload['activePath'] as String? ?? '';

    String? resolvedUiActiveId;
    if (fromExplicitMutation) {
      _hasInitializedMode = true;
      _isGeneralChatMode = false;
      resolvedUiActiveId =
          (serverActiveId != null && serverActiveId.isNotEmpty)
              ? serverActiveId
              : null;
    } else if (!_hasInitializedMode) {
      _hasInitializedMode = true;
      if (serverActiveId != null &&
          serverActiveId.isNotEmpty &&
          serverActiveId != 'default') {
        _isGeneralChatMode = false;
        resolvedUiActiveId = serverActiveId;
      } else {
        _isGeneralChatMode = true;
        resolvedUiActiveId = null;
      }
    } else if (_isGeneralChatMode) {
      resolvedUiActiveId = null;
    } else {
      resolvedUiActiveId =
          (serverActiveId != null && serverActiveId.isNotEmpty)
              ? serverActiveId
              : state.activeWorkspaceId;
    }

    state = WorkspacesState(
      activeWorkspaceId: resolvedUiActiveId,
      defaultWorkspacePath: defaultPath,
      activePath: activePath,
      projects: projects,
      isLoading: false,
    );
    if (resolvedUiActiveId != null && resolvedUiActiveId.isNotEmpty) {
      _lastSelectedProjectId = resolvedUiActiveId;
    }
  }

  Future<void> refresh() async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('workspace.list');
      if (result is Map) {
        _applyPayload(Map<String, dynamic>.from(result));
      }
    } catch (_) {}
  }

  Future<Map<String, dynamic>> addWorkspace(
    String path, {
    String? name,
    String? icon,
    bool select = true,
  }) async {
    final client = ref.read(gatewayClientProvider);
    state = state.copyWith(isLoading: true);
    try {
      final result = await client.call('workspace.add', {
        'path': path,
        if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
        if (icon != null && icon.trim().isNotEmpty) 'icon': icon.trim(),
        'select': select,
      });
      final map = Map<String, dynamic>.from(result as Map);
      _applyPayload(map, fromExplicitMutation: select);
      await ref.read(configProvider.notifier).refresh();
      if (select && state.activeWorkspaceId != null) {
        ref
            .read(shellProvider.notifier)
            .setActiveWorkspace(state.activeWorkspaceId);
        syncActiveSessionForWorkspace(state.activeWorkspaceId!);
      }
      return map;
    } catch (e) {
      state = state.copyWith(isLoading: false);
      rethrow;
    }
  }

  Future<Map<String, dynamic>> createWorkspace({
    required String parentDir,
    required String name,
    bool gitInit = false,
    String? icon,
    bool select = true,
  }) async {
    final client = ref.read(gatewayClientProvider);
    state = state.copyWith(isLoading: true);
    try {
      final result = await client.call('workspace.create', {
        'parentDir': parentDir,
        'name': name,
        'gitInit': gitInit,
        if (icon != null && icon.trim().isNotEmpty) 'icon': icon.trim(),
        'select': select,
      });
      final map = Map<String, dynamic>.from(result as Map);
      _applyPayload(map, fromExplicitMutation: select);
      await ref.read(configProvider.notifier).refresh();
      if (select && state.activeWorkspaceId != null) {
        ref
            .read(shellProvider.notifier)
            .setActiveWorkspace(state.activeWorkspaceId);
        syncActiveSessionForWorkspace(state.activeWorkspaceId!);
      }
      return map;
    } catch (e) {
      state = state.copyWith(isLoading: false);
      rethrow;
    }
  }

  Future<void> selectWorkspace(String id) async {
    final client = ref.read(gatewayClientProvider);
    state = state.copyWith(isLoading: true);
    try {
      final result = await client.call('workspace.select', {'id': id});
      final map = result is Map ? Map<String, dynamic>.from(result) : null;
      final hasServerPayload = map != null &&
          ((map['activeWorkspaceId'] as String?)?.isNotEmpty == true ||
              map.containsKey('workspaces') ||
              map.containsKey('projects'));
      if (hasServerPayload) {
        if (map['activeWorkspaceId'] == null ||
            (map['activeWorkspaceId'] as String).isEmpty) {
          map['activeWorkspaceId'] = id;
        }
        _applyPayload(map, fromExplicitMutation: true);
      } else {
        _hasInitializedMode = true;
        _isGeneralChatMode = false;
        _lastSelectedProjectId = id;
        state = state.copyWith(activeWorkspaceId: id, isLoading: false);
      }
      await ref.read(configProvider.notifier).refresh();
    } catch (e) {
      state = state.copyWith(isLoading: false);
      rethrow;
    }
  }

  Future<void> removeWorkspace(String id) async {
    final client = ref.read(gatewayClientProvider);
    final prevActiveId = state.activeWorkspaceId;
    if (_lastSelectedProjectId == id) {
      _lastSelectedProjectId = null;
    }
    state = state.copyWith(isLoading: true);
    try {
      final result = await client.call('workspace.remove', {'id': id});
      if (result is Map) {
        _applyPayload(Map<String, dynamic>.from(result));
      }
      await ref.read(configProvider.notifier).refresh();
      if (prevActiveId == id) {
        final remainingCustom =
            state.projects.where((p) => !p.isDefault && p.id != 'default');
        final fallbackId = remainingCustom.isNotEmpty
            ? remainingCustom.first.id
            : 'default';
        await activateWorkspaceAndSyncSession(fallbackId);
      }
    } catch (e) {
      state = state.copyWith(isLoading: false);
      rethrow;
    }
  }

  /// Switches to General Chat Mode (`activeWorkspaceId = null`), clears any
  /// project highlight in the sidebar, and opens either the most recent
  /// project-free session or a new empty general session.
  Future<String> enterGeneralChatMode({bool createNewSession = false}) async {
    final prevActiveId = state.activeWorkspaceId;
    _hasInitializedMode = true;
    _isGeneralChatMode = true;
    state = state.copyWith(clearActiveWorkspace: true);
    final shellNotifier = ref.read(shellProvider.notifier);
    shellNotifier.clearSecondaryViews();
    shellNotifier.setActiveWorkspace(null);

    if (prevActiveId != null && prevActiveId != 'default') {
      try {
        await ref
            .read(gatewayClientProvider)
            .call('workspace.select', {'id': 'default'});
      } catch (_) {}
    }

    return syncGeneralChatSession(createNewSession: createNewSession);
  }

  /// Switches to `Code / Projekte` Mode (`activeWorkspaceId != null`), closes
  /// any secondary view, and opens the current, last-used, first custom, or
  /// default project along with its latest session (or creates one).
  Future<String> enterProjectsMode() async {
    final shellNotifier = ref.read(shellProvider.notifier);
    shellNotifier.clearSecondaryViews();

    final projects = state.projects;
    String targetId = 'default';
    final currentId = state.activeWorkspaceId;
    if (currentId != null &&
        currentId.isNotEmpty &&
        (currentId == 'default' || projects.any((p) => p.id == currentId))) {
      targetId = currentId;
    } else if (_lastSelectedProjectId != null &&
        projects.any((p) => p.id == _lastSelectedProjectId)) {
      targetId = _lastSelectedProjectId!;
    } else {
      final firstCustom = projects.where((p) => !p.isDefault).firstOrNull;
      if (firstCustom != null) {
        targetId = firstCustom.id;
      } else if (projects.isNotEmpty) {
        targetId = projects.first.id;
      }
    }

    return activateWorkspaceAndSyncSession(targetId);
  }

  /// Creates and opens a new project-free session specifically bound to an
  /// agent from the General Chat Mode agent tree.
  Future<String> createNewGeneralSessionForAgent({
    required String agentId,
    required String agentName,
    String? model,
    String? provider,
  }) async {
    final prevActiveId = state.activeWorkspaceId;
    _hasInitializedMode = true;
    _isGeneralChatMode = true;
    state = state.copyWith(clearActiveWorkspace: true);

    final shellNotifier = ref.read(shellProvider.notifier);
    shellNotifier.clearSecondaryViews();
    shellNotifier.setActiveWorkspace(null);
    shellNotifier.expandFolder(agentName);

    final sessionsNotifier = ref.read(sessionsProvider.notifier);
    final reusable = sessionsNotifier.findReusableEmptySession(
      agentId: agentId,
      agentName: agentName,
      workspaceId: null,
    );
    final targetId = reusable?.id ?? const Uuid().v4();

    if (reusable == null) {
      final config = ref.read(configProvider);
      final now = DateTime.now();
      sessionsNotifier.addPendingSession(
        ChatSession(
          id: targetId,
          model: (model != null && model.isNotEmpty) ? model : config.agent.model,
          provider: (provider != null && provider.isNotEmpty)
              ? provider
              : config.agent.provider,
          workspaceId: null,
          workspaceName: null,
          messageCount: 0,
          agentId: agentId,
          agentName: agentName,
          createdAt: now,
          lastActiveAt: now,
        ),
      );
    }
    shellNotifier.openSession(targetId);

    if (prevActiveId != null && prevActiveId != 'default') {
      try {
        await ref
            .read(gatewayClientProvider)
            .call('workspace.select', {'id': 'default'});
      } catch (_) {}
    }

    return targetId;
  }

  /// Opens a specific general (project-free) session and enters General Chat Mode.
  Future<void> openGeneralSession(String sessionId) async {
    final prevActiveId = state.activeWorkspaceId;
    _hasInitializedMode = true;
    _isGeneralChatMode = true;
    state = state.copyWith(clearActiveWorkspace: true);
    final shellNotifier = ref.read(shellProvider.notifier);
    shellNotifier.setActiveWorkspace(null);
    shellNotifier.openSession(sessionId);

    if (prevActiveId != null && prevActiveId != 'default') {
      try {
        await ref
            .read(gatewayClientProvider)
            .call('workspace.select', {'id': 'default'});
      } catch (_) {}
    }
  }

  /// Synchronizes the active session for General Chat Mode (`workspaceId == null`).
  String syncGeneralChatSession({bool createNewSession = false}) {
    final sessions = ref.read(sessionsProvider);
    final shellState = ref.read(shellProvider);
    final shellNotifier = ref.read(shellProvider.notifier);
    final activeSessionId = shellState.activeSessionId;

    final generalSessions = sessions.where((s) {
      if (s.workspaceId != null && s.workspaceId!.isNotEmpty) return false;
      if (SlashCommandParser.isInternalSessionId(s.id)) return false;
      if (s.channelType == 'automation' || s.channelType == 'system') {
        return false;
      }
      return true;
    }).toList()
      ..sort((a, b) {
        final dateA = a.lastActiveAt ??
            a.createdAt ??
            DateTime.fromMillisecondsSinceEpoch(0);
        final dateB = b.lastActiveAt ??
            b.createdAt ??
            DateTime.fromMillisecondsSinceEpoch(0);
        return dateB.compareTo(dateA);
      });

    if (!createNewSession && generalSessions.isNotEmpty) {
      final alreadyGeneral = activeSessionId != null &&
          generalSessions.any((s) => s.id == activeSessionId);
      final targetId =
          alreadyGeneral ? activeSessionId : generalSessions.first.id;
      shellNotifier.openSession(targetId);
      return targetId;
    }

    final config = ref.read(configProvider);
    final defaultAgentName = config.identity.name.trim().isNotEmpty
        ? config.identity.name.trim()
        : 'Ghost';
    final sessionsNotifier = ref.read(sessionsProvider.notifier);
    final reusable = sessionsNotifier.findReusableEmptySession(
      agentId: 'default-agent',
      agentName: defaultAgentName,
      workspaceId: null,
    );
    if (reusable != null) {
      shellNotifier.openSession(reusable.id);
      return reusable.id;
    }

    final newId = const Uuid().v4();
    sessionsNotifier.addPendingSession(
      ChatSession(
        id: newId,
        model: config.agent.model,
        provider: config.agent.provider,
        workspaceId: null,
        workspaceName: null,
        messageCount: 0,
        agentId: 'default-agent',
        agentName: defaultAgentName,
        createdAt: DateTime.now(),
        lastActiveAt: DateTime.now(),
      ),
    );
    shellNotifier.openSession(newId);
    return newId;
  }

  /// Selects [projectId] as the active workspace (Project Mode), ending any
  /// General Chat highlight and strictly isolating the active chat session to
  /// that project.
  Future<String> activateWorkspaceAndSyncSession(
    String projectId, {
    bool createNewSession = false,
  }) async {
    _hasInitializedMode = true;
    _isGeneralChatMode = false;
    _lastSelectedProjectId = projectId;
    await selectWorkspace(projectId);
    ref.read(shellProvider.notifier).setActiveWorkspace(projectId);
    return syncActiveSessionForWorkspace(
      projectId,
      createNewSession: createNewSession,
    );
  }

  /// Synchronizes the active chat session in [shellProvider] so it belongs
  /// strictly to [projectId], creating a new empty project-bound session if none
  /// exists yet (or when [createNewSession] is `true`).
  String syncActiveSessionForWorkspace(
    String projectId, {
    bool createNewSession = false,
  }) {
    final sessions = ref.read(sessionsProvider);
    final shellState = ref.read(shellProvider);
    final shellNotifier = ref.read(shellProvider.notifier);
    final activeSessionId = shellState.activeSessionId;

    final projectSessions = sessions.where((s) {
      if (s.workspaceId != projectId) return false;
      if (SlashCommandParser.isInternalSessionId(s.id)) return false;
      if (s.channelType == 'automation' || s.channelType == 'system') {
        return false;
      }
      return true;
    }).toList()
      ..sort((a, b) {
        final dateA = a.lastActiveAt ??
            a.createdAt ??
            DateTime.fromMillisecondsSinceEpoch(0);
        final dateB = b.lastActiveAt ??
            b.createdAt ??
            DateTime.fromMillisecondsSinceEpoch(0);
        return dateB.compareTo(dateA);
      });

    shellNotifier.setProjectExpanded(projectId, true);

    if (!createNewSession && projectSessions.isNotEmpty) {
      final alreadyInProject = activeSessionId != null &&
          projectSessions.any((s) => s.id == activeSessionId);
      final targetId =
          alreadyInProject ? activeSessionId : projectSessions.first.id;
      shellNotifier.openSession(targetId);
      return targetId;
    }

    final sessionsNotifier = ref.read(sessionsProvider.notifier);
    final reusable = sessionsNotifier.findReusableEmptySession(
      workspaceId: projectId,
    );
    if (reusable != null) {
      shellNotifier.openSession(reusable.id);
      return reusable.id;
    }

    final newId = const Uuid().v4();
    final config = ref.read(configProvider);
    final project = state.projects.where((p) => p.id == projectId).firstOrNull;
    final projectName = (project?.isDefault ?? (projectId == 'default'))
        ? 'Default Workspace'
        : (project?.name ?? projectId);

    final defaultAgentName = config.identity.name.trim().isNotEmpty
        ? config.identity.name.trim()
        : 'Ghost';
    sessionsNotifier.addPendingSession(
      ChatSession(
        id: newId,
        model: config.agent.model,
        provider: config.agent.provider,
        workspaceId: projectId,
        workspaceName: projectName,
        messageCount: 0,
        agentId: 'default-agent',
        agentName: defaultAgentName,
        createdAt: DateTime.now(),
        lastActiveAt: DateTime.now(),
      ),
    );
    shellNotifier.openSession(newId);
    return newId;
  }
}

/// Debounced full-text session search provider backed by `agent.searchSessions`
/// plus instant matching against already-loaded messages in [chatProvider].
final sessionSearchMatchesProvider =
    NotifierProvider<SessionSearchNotifier, Set<String>>(
      SessionSearchNotifier.new,
    );

class SessionSearchNotifier extends Notifier<Set<String>> {
  Timer? _debounce;
  int _seq = 0;

  @override
  Set<String> build() {
    ref.onDispose(() {
      _debounce?.cancel();
      _debounce = null;
    });

    final rawQuery = ref.watch(shellProvider.select((s) => s.searchQuery));
    final trimmed = rawQuery.trim();
    _debounce?.cancel();
    final seq = ++_seq;

    if (trimmed.isEmpty) {
      return const {};
    }

    final lower = trimmed.toLowerCase();
    final localMatches = <String>{};
    final chatMap = ref.read(chatProvider);
    for (final entry in chatMap.entries) {
      for (final msg in entry.value.messages) {
        if (msg.content.isNotEmpty &&
            msg.content.toLowerCase().contains(lower)) {
          localMatches.add(entry.key);
          break;
        }
      }
    }

    _debounce = Timer(const Duration(milliseconds: 200), () async {
      try {
        final client = ref.read(gatewayClientProvider);
        final res = await client.call('agent.searchSessions', {
          'query': trimmed,
        });
        if (seq != _seq) return;
        final rawIds = res?['sessionIds'] as List<dynamic>? ?? const [];
        final merged = <String>{
          ...localMatches,
          for (final id in rawIds) id.toString(),
        };
        state = merged;
      } catch (_) {
        // Keep local / title matches on transient gateway errors.
      }
    });

    return localMatches;
  }
}

class PendingRestartState {
  const PendingRestartState({
    required this.title,
    required this.message,
    this.token,
    this.isReset = false,
  });

  final String title;
  final String message;
  final String? token;
  final bool isReset;
}

class PendingRestartNotifier extends Notifier<PendingRestartState?> {
  @override
  PendingRestartState? build() => null;

  void requireRestart(PendingRestartState restartState) {
    state = restartState;
  }

  void clear() {
    state = null;
  }
}

final pendingRestartProvider =
    NotifierProvider<PendingRestartNotifier, PendingRestartState?>(
      PendingRestartNotifier.new,
    );
