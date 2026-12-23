// Ghost — Configuration RPC Router.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:logging/logging.dart';

import 'dart:typed_data';
import 'package:hive_ce/hive.dart';
import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:crypto/crypto.dart';
import '../config/io.dart';
import '../config/secure_storage.dart';
import '../gateway/auth.dart';
import '../gateway/server.dart';
import '../gateway/protocol.dart';
import '../infra/errors.dart';
import '../agent/manager.dart';
import '../agent/ontology/ontology_store_service.dart';
import '../agent/rag_memory.dart';
import '../agent/providers/factory.dart';
import '../agent/providers/local_provider_detection.dart';
import '../agent/providers/model_capability_resolver.dart';
import '../agent/providers/model_catalog_filter.dart';
import '../automations/automation_manager.dart';
import '../config/config.dart';
import '../channels/manager.dart';
import '../sessions/store.dart';
import '../channels/telegram.dart';
import '../tools/google_workspace.dart';
import '../tools/microsoft_graph.dart';
import '../workspace/workspace_manager.dart';

final _log = Logger('Ghost.ConfigRouter');

/// Routes configuration requests from the Gateway.
class ConfigRouter {
  ConfigRouter({
    required this.gateway,
    required this.storage,
    required this.configPath,
    required this.agentManager,
    required this.channelManager,
    this.automationManager,
    this.onBeforeSystemWipe,
  });

  final GatewayServer gateway;
  final SecureStorage storage;
  final String configPath;
  final AgentManager agentManager;
  final ChannelManager channelManager;
  final AutomationManager? automationManager;
  final Future<void> Function()? onBeforeSystemWipe;
  bool _isMaintenanceInProgress = false;

  static const String backupManifestFileName = 'backup_manifest.json';
  static const List<String> allBackupSections = [
    'config',
    'vault',
    'sessions',
    'skills',
    'plugins',
    'design',
    'automations',
    'memory',
    'ontology',
  ];

  /// Providers that are addressed by a base URL instead of an API key.
  /// Kept in sync with `AppConstants.isLocalProvider` in the UI.
  static const Set<String> localProviderIds = {
    'ollama',
    'ipex-llm',
    'vllm',
    'litellm',
    'lmstudio',
    'llama_cpp',
    'openvino',
  };

  /// Register config-related RPC methods.
  void register() {
    // 1. Get current config info
    gateway.rpcRegistry.register('config.get', (params, context) async {
      if (_isMaintenanceInProgress) {
        throw ProtocolError('System maintenance in progress');
      }
      // Optimize: Only run migrations if not already marked as done in vault
      final migrationDone = await storage.get('migration_v1_done') == 'true';
      if (!migrationDone) {
        // Migrate any existing plaintext user/identity/agent from JSON to vault
        await _migrateUserIdentityToVault();
        await _migrateAgentToVault();
        await _migrateMemoryToVault();
        await _migrateCustomAgentsToVault();
        await _migrateAdditionalConfigsToVault();
        await _enforceChannelTokenConsistency();
        await storage.set('migration_v1_done', 'true');
      }

      // We'll read the latest from disk to be sure
      final config = await loadConfig(configPath);

      // Load from vault (overrides any JSON values)
      final user = await _loadUserFromVault() ?? config.user;
      final identity = await _loadIdentityFromVault() ?? config.identity;
      final agent = await _loadAgentFromVault() ?? config.agent;
      final memory = await _loadMemoryFromVault() ?? config.memory;
      final customAgents =
          await _loadCustomAgentsFromVault() ?? config.customAgents;

      await _loadSessionFromVault() ?? config.session;
      final channels = await _loadChannelsFromVault() ?? config.channels;
      final tools = await _loadToolsFromVault() ?? config.tools;
      final integrations =
          await _loadIntegrationsFromVault() ?? config.integrations;
      final security = config.security;
      final migratedWorkspacesConfig = agentManager.workspaceManager
          .migrateLegacyWorkspaceIfNeeded(config.copyWith(agent: agent));
      final workspacesItems = agentManager.workspaceManager
          .listWorkspaces(migratedWorkspacesConfig);
      final activeWorkspace = agentManager.workspaceManager
          .resolveActiveProject(migratedWorkspacesConfig);

      return {
        'agent': agent.toJson(),
        'memory': memory.toJson(),
        'customAgents': customAgents
            .map((CustomAgentConfig a) => a.toJson())
            .toList(),
        'gateway': {
          'port': config.gateway.port,
          'verbose': config.gateway.verbose,
        },
        'user': user.toJson(),
        'identity': identity.toJson(),
        'integrations': integrations.toJson(),
        'channels': channels.toJson(),
        'tools': tools.toJson(),
        'security': security.toJson(),
        'coding': config.coding.toJson(),
        'workspaces': {
          'activeWorkspaceId': activeWorkspace.id,
          'defaultWorkspacePath':
              agentManager.workspaceManager.defaultWorkspaceDir,
          'projects':
              workspacesItems.map((w) => w.toJson(includeRuntime: true)).toList(),
        },
        'vault': {'keys': await storage.listKeys()},
        'detectedLocalProviders': await _detectLocalProviders(),
      };
    });

    // 1b. Get channel token from vault
    gateway.rpcRegistry.register('config.getChannelToken', (
      params,
      context,
    ) async {
      final channelId = params?['channelId'] as String?;
      if (channelId == null) {
        throw ProtocolError('Missing required parameter: channelId');
      }
      final storageKey = channelId == 'telegram'
          ? 'telegram_bot_token'
          : '${channelId}_token';
      final token = await storage.get(storageKey) ?? '';
      return {'token': token};
    });

    // 1c. Get API Key from vault
    gateway.rpcRegistry.register('config.getKey', (params, context) async {
      final service = params?['service'] as String?;
      if (service == null) {
        throw ProtocolError('Missing required parameter: service');
      }
      final storageKey = _getStorageKey(service);
      var key = await storage.get(storageKey);

      // Fallback: Check for suffixed version if raw version not found (internal keys)
      if (key == null && !storageKey.endsWith('_api_key')) {
        key = await storage.get('${storageKey}_api_key');
      }

      return {'key': key ?? ''};
    });

    // Legacy method for backward compatibility
    gateway.rpcRegistry.register('config.getTelegramToken', (
      params,
      context,
    ) async {
      final token = await storage.get('telegram_bot_token') ?? '';
      return {'token': token};
    });

    // 2. Set API Key
    gateway.rpcRegistry.register('config.setKey', (params, context) async {
      final service = params?['service'] as String?;
      final key = params?['key'] as String?;

      if (service == null || key == null) {
        throw ProtocolError('Missing required parameters: service, key');
      }

      final storageKey = _getStorageKey(service);
      if (key.isEmpty) {
        // Deletion attempt - check constraints
        final keys = await storage.listKeys();
        const llmKeys = {
          'openai_api_key',
          'anthropic_api_key',
          'google_api_key',
          'deepseek_api_key',
          'openrouter_api_key',
          'mistral_api_key',
          'groq_api_key',
          'together_api_key',
          'perplexity_api_key',
          'grok_api_key',
          'xai_api_key',
          'moonshot_api_key',
          'nvidia_api_key',
          'zai_api_key',
          'huggingface_api_key',
          'minimax_api_key',
          'qwen_api_key',
          'xiaomi_api_key',
          'vercel_ai_gateway_api_key',
          'litellm_api_key',
          'ollama_base_url',
          'ipex-llm_base_url',
          'vllm_base_url',
          'litellm_base_url',
          'lmstudio_base_url',
          'llama_cpp_base_url',
          'openvino_base_url',
        };
        final providerKeys = keys.where((k) => llmKeys.contains(k)).toList();


        // 1. Ensure at least one provider remains
        if (providerKeys.length <= 1 && providerKeys.contains(storageKey)) {
          throw ProtocolError(
            'Löschen fehlgeschlagen: Es muss mindestens ein API-Key im System vorhanden sein.',
          );
        }

        // 2. Ensure provider is not in use by Identity (Main Agent)
        final config = await loadConfig(configPath);
        final currentAgent = await _loadAgentFromVault() ?? config.agent;
        if (currentAgent.provider == service) {
          throw ProtocolError(
            'Löschen fehlgeschlagen: Der Provider "$service" wird aktuell von der Identität benutzt. '
            'Bitte wechsele zuerst bei der Identität den Provider und das Modell.',
          );
        }

        // 3. Ensure provider is not in use by any Custom Agent
        final customAgents =
            await _loadCustomAgentsFromVault() ?? config.customAgents;
        for (final ca in customAgents) {
          if (ca.provider == service) {
            throw ProtocolError(
              'Löschen fehlgeschlagen: Der Provider "$service" wird aktuell vom Custom Agent "${ca.name}" benutzt. '
              'Bitte wechsele zuerst bei diesem Agent den Provider und das Modell.',
            );
          }
        }

        await storage.remove(storageKey);
        // Also remove legacy/accidental suffixed version if this is an internal key
        if (storageKey == service && !service.endsWith('_api_key')) {
          await storage.remove('${service}_api_key');
        }
        _log.info('Securely removed $service key via RPC');
      } else {
        await storage.set(storageKey, key);
        _log.info('Securely updated $service key via RPC');
      }
      return {'status': 'ok'};
    });

    // 2b. Test an API key
    gateway.rpcRegistry.register('config.testKey', (params, context) async {
      final service = params?['service'] as String?;
      final key = params?['key'] as String?;

      if (service == null || key == null) {
        throw ProtocolError('Missing required parameters: service, key');
      }

      if (service == 'google_workspace') {
        final isValid = await GoogleWorkspaceClient.testConnection(storage);
        if (isValid) {
          return {'status': 'ok', 'message': 'Connection successful'};
        } else {
          return {
            'status': 'error',
            'message': 'Google Workspace token expired or invalid',
          };
        }
      }

      if (service == 'ms_workspace') {
        final isValid = await MsGraphClient.testConnection(storage);
        if (isValid) {
          return {'status': 'ok', 'message': 'Connection successful'};
        } else {
          return {
            'status': 'error',
            'message': 'Microsoft 365 token expired or invalid',
          };
        }
      }

      if (service == 'telegram') {
        final isValid = await TelegramChannel.testToken(key);
        if (isValid) {
          return {'status': 'ok', 'message': 'Connection successful'};
        } else {
          return {'status': 'error', 'message': 'Telegram token is invalid'};
        }
      }

      if (service == 'google_client_id_web' ||
          service == 'google_client_id_desktop' ||
          service == 'google_client_secret') {
        return {'status': 'ok', 'message': 'Skipped connection test'};
      }

      try {
        final isLocal = localProviderIds.contains(service);

        String? baseUrlToTest;
        String apiKeyToTest = key;

        if (isLocal) {
          if (key.startsWith('http')) {
            baseUrlToTest = key;
            apiKeyToTest = service;
          } else if (key.isEmpty) {
            baseUrlToTest = await _resolveLocalBaseUrl(service);
            apiKeyToTest = service;
          }
        }

        await ProviderFactory.testKey(
          provider: service,
          apiKey: apiKeyToTest,
          baseUrl: baseUrlToTest,
        );
        return {'status': 'ok', 'message': 'Connection successful'};
      } catch (e) {
        return {'status': 'error', 'message': e.toString()};
      }
    });

    // 2c. Test if a model supports embeddings
    gateway.rpcRegistry.register('config.testEmbedding', (
      params,
      context,
    ) async {
      final provider = params?['provider'] as String?;
      final model = params?['model'] as String?;
      if (provider == null || model == null) {
        throw ProtocolError('Missing required parameters: provider, model');
      }

      try {
        final embeddingProvider = await ProviderFactory.create(
          model: model,
          provider: provider,
          storage: storage,
        );
        // Try a real embedding call with a short test string
        final result = await embeddingProvider.embed('test', model: model);
        if (result.isEmpty) {
          return {
            'status': 'error',
            'message': 'Embedding returned empty vector',
          };
        }
        return {'status': 'ok', 'message': 'Embedding successful'};
      } catch (e) {
        return {'status': 'error', 'message': e.toString()};
      }
    });

    // 3. Update Model
    gateway.rpcRegistry.register('config.setModel', (params, context) async {
      final model = params?['model'] as String?;
      final provider = params?['provider'] as String?;
      final thinkingMode = params?['thinkingMode'] as String?;
      if (model == null) {
        throw ProtocolError('Missing required parameter: model');
      }

      // Update vault primarily
      final config = await loadConfig(configPath);
      final current = await _loadAgentFromVault() ?? config.agent;
      final updated = current.copyWith(
        model: model,
        provider: provider ?? current.provider,
        thinkingMode: thinkingMode ?? current.thinkingMode,
      );
      await _saveAgentToVault(updated);

      // Save to disk (stripping agent automatically)
      await saveConfig(config.copyWith(agent: updated), configPath);

      // Re-initialize config in Agent
      await _syncAgentManagerConfig();

      return {
        'status': 'ok',
        'model': model,
        'provider': provider ?? config.agent.provider,
        'thinkingMode': updated.thinkingMode,
      };
    });

    // 4. List Models for a provider
    gateway.rpcRegistry.register('config.listModels', (params, context) async {
      final provider = params?['provider'] as String?;
      String? apiKey = params?['apiKey'] as String?;
      final purpose = ModelListPurpose.parse(params?['purpose'] as String?);
      final forceRefresh = params?['forceRefresh'] as bool? ?? false;

      if (provider == null) {
        throw ProtocolError('Missing required parameter: provider');
      }

      try {
        // If apiKey/baseUrl is empty, try to get it from storage
        String? baseUrl;
        final isLocal = localProviderIds.contains(provider);

        if (isLocal) {
          if (apiKey != null && apiKey.startsWith('http')) {
            baseUrl = apiKey;
            apiKey = provider;
          } else if (apiKey == null || apiKey.isEmpty) {
            baseUrl = await _resolveLocalBaseUrl(provider);
            apiKey = provider;
          }
        } else if (apiKey == null || apiKey.isEmpty) {
          final storageKey = _getStorageKey(provider);
          apiKey = await storage.get(storageKey);
          if ((apiKey == null || apiKey.isEmpty) && provider == 'grok') {
            apiKey = await storage.get('xai_api_key');
          }
        }

        if (apiKey == null || apiKey.isEmpty) {
          // Fallback to empty string for ProviderFactory but it might fail
          apiKey = isLocal ? provider : '';
        }

        final models = await ProviderFactory.listModels(
          provider: provider,
          apiKey: apiKey,
          baseUrl: baseUrl,
          purpose: purpose,
          storage: storage,
          forceRefresh: forceRefresh,
        );
        return {'status': 'ok', 'models': models};
      } catch (e) {
        return {'status': 'error', 'message': e.toString()};
      }
    });

    // 4b. List Models with details (capabilities)
    gateway.rpcRegistry.register('config.listModelsDetailed', (
      params,
      context,
    ) async {
      final provider = params?['provider'] as String?;
      String? apiKey = params?['apiKey'] as String?;
      final purpose = ModelListPurpose.parse(params?['purpose'] as String?);
      final forceRefresh = params?['forceRefresh'] as bool? ?? false;

      if (provider == null) {
        throw ProtocolError('Missing required parameter: provider');
      }

      try {
        String? baseUrl;
        final isLocal = localProviderIds.contains(provider);

        if (isLocal) {
          if (apiKey != null && apiKey.startsWith('http')) {
            baseUrl = apiKey;
            apiKey = provider;
          } else {
            baseUrl = await _resolveLocalBaseUrl(provider);
            apiKey = provider;
          }
        } else if (apiKey == null || apiKey.isEmpty) {
          final storageKey = _getStorageKey(provider);
          apiKey = await storage.get(storageKey);
          if ((apiKey == null || apiKey.isEmpty) && provider == 'grok') {
            apiKey = await storage.get('xai_api_key');
          }
        }

        if (apiKey == null || apiKey.isEmpty) {
          apiKey = isLocal ? provider : '';
        }

        final models = await ProviderFactory.listModelsDetailed(
          provider: provider,
          apiKey: apiKey,
          storage: storage,
          baseUrl: baseUrl,
          purpose: purpose,
          forceRefresh: forceRefresh,
        );
        return {'status': 'ok', 'models': models};
      } catch (e) {
        return {'status': 'error', 'message': e.toString()};
      }
    });

    // 4c. Get capabilities for a specific model
    gateway.rpcRegistry.register('config.getModelCapabilities', (
      params,
      context,
    ) async {
      final provider = params?['provider'] as String?;
      final model = params?['model'] as String?;
      final forceRefresh = params?['forceRefresh'] as bool? ?? false;

      if (provider == null || model == null) {
        throw ProtocolError('Missing required parameters: provider, model');
      }

      try {
        final info = await ProviderFactory.getModelCapabilities(
          model: model,
          provider: provider,
          storage: storage,
          forceRefresh: forceRefresh,
        );
        return {
          'status': 'ok',
          'capabilities': info.capabilities.toJson(),
          'source': info.source.name,
          'known': info.capabilities.isKnown,
          'thinking': info.thinking.toJson(),
          if (info.detail != null) 'detail': info.detail,
        };
      } catch (e) {
        return {'status': 'error', 'message': e.toString()};
      }
    });

    // 4d. User overrides for model capabilities
    gateway.rpcRegistry.register('config.getModelCapabilitiesOverrides', (
      params,
      context,
    ) async {
      final overrides =
          await ModelCapabilityResolver.instance.readOverrides(storage);
      return {'status': 'ok', 'overrides': overrides};
    });

    gateway.rpcRegistry.register('config.setModelCapabilitiesOverride', (
      params,
      context,
    ) async {
      final provider = params?['provider'] as String?;
      final model = params?['model'] as String?;

      if (provider == null || model == null || provider.isEmpty || model.isEmpty) {
        throw ProtocolError('Missing required parameters: provider, model');
      }

      final rawCapabilities = params?['capabilities'];
      if (rawCapabilities != null && rawCapabilities is! Map) {
        throw ProtocolError('capabilities must be an object or null');
      }

      try {
        await ModelCapabilityResolver.instance.writeOverride(
          storage,
          provider: provider,
          model: model,
          capabilities: rawCapabilities == null
              ? null
              : Map<String, dynamic>.from(rawCapabilities as Map),
        );
        return {'status': 'ok'};
      } catch (e) {
        return {'status': 'error', 'message': e.toString()};
      }
    });

    // 5. Update User Config — stored encrypted in vault, NOT in ghost.json
    gateway.rpcRegistry.register('config.updateUser', (params, context) async {
      if (params == null) throw ProtocolError('Missing params');
      _log.info('Updating user config (vault): $params');

      // Load current user (from vault if available, else from JSON as fallback)
      final config = await loadConfig(configPath);
      final current = await _loadUserFromVault() ?? config.user;

      final updated = current.copyWith(
        name: params['name'] as String?,
        callSign: params['callSign'] as String?,
        pronouns: params['pronouns'] as String?,
        timezone: params['timezone'] as String?,
        language: params['language'] as String?,
        notes: params['notes'] as String?,
        avatar: params['avatar'] as String?,
      );

      await _saveUserToVault(updated);
      await _syncAgentManagerConfig();
      return {'status': 'ok', 'user': updated.toJson()};
    });

    // 6. Update Identity Config — stored encrypted in vault, NOT in ghost.json
    gateway.rpcRegistry.register('config.updateIdentity', (
      params,
      context,
    ) async {
      if (params == null) throw ProtocolError('Missing params');
      _log.info('Updating identity config (vault): $params');

      // Load current identity (from vault if available, else from JSON as fallback)
      final config = await loadConfig(configPath);
      final current = await _loadIdentityFromVault() ?? config.identity;

      final updated = current.copyWith(
        name: params['name'] as String?,
        creature: params['creature'] as String?,
        vibe: params['vibe'] as String?,
        emoji: params['emoji'] as String?,
        notes: params['notes'] as String?,
        avatar: params['avatar'] as String?,
      );

      await _saveIdentityToVault(updated);
      await _syncAgentManagerConfig();
      return {'status': 'ok', 'identity': updated.toJson()};
    });

    // 7. Update Agent Config (e.g. workspace)
    gateway.rpcRegistry.register('config.updateAgent', (params, context) async {
      if (params == null) throw ProtocolError('Missing params');

      final config = await loadConfig(configPath);
      final installedSlugs = (await agentManager.skillManager.loadSkills())
          .map((s) => s.slug)
          .toList();
      final requestedSkills = (params['skills'] as List<dynamic>?)
          ?.map((e) => e.toString())
          .toList();
      final requestedDisabled = (params['disabledSkills'] as List<dynamic>?)
          ?.map((e) => e.toString())
          .toList();

      final current = await _loadAgentFromVault() ?? config.agent;

      List<String>? nextSkills = requestedSkills;
      List<String>? nextDisabled = requestedDisabled;
      if (requestedDisabled != null && requestedSkills == null) {
        nextSkills = installedSlugs
            .where((s) => !requestedDisabled.contains(s))
            .toList();
      } else if (requestedSkills != null && requestedDisabled == null) {
        nextDisabled = installedSlugs
            .where((s) => !requestedSkills.contains(s))
            .toList();
      }

      final requestedCompetencies = (params['competencies'] as List<dynamic>?)
          ?.map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList();

      var updated = current.copyWith(
        workspace: params['workspace'] as String?,
        model: params['model'] as String?,
        provider: params['provider'] as String?,
        maxTokens: (params['maxTokens'] as num?)?.toInt(),
        thinkingMode: params['thinkingMode'] as String?,
        skills: nextSkills,
        disabledSkills: nextDisabled,
        competencies: requestedCompetencies,
        designSystem: params['designSystem'] as String?,
      );

      if (updated.provider.isEmpty || updated.model.isEmpty) {
        throw ProtocolError('Provider und Modell dürfen nicht leer sein.');
      }

      var nextWorkspaces = config.workspaces;
      if (params.containsKey('workspace')) {
        final rawWs = (params['workspace'] as String?)?.trim() ?? '';
        try {
          if (rawWs.isEmpty || rawWs == '.') {
            final res = agentManager.workspaceManager.selectProject(
              config: config.copyWith(agent: updated),
              id: WorkspacesConfig.defaultWorkspaceId,
            );
            updated = res.config.agent;
            nextWorkspaces = res.config.workspaces;
          } else {
            final res = await agentManager.workspaceManager.addProject(
              config: config.copyWith(agent: updated),
              path: rawWs,
              select: true,
            );
            updated = res.config.agent;
            nextWorkspaces = res.config.workspaces;
          }
        } on WorkspaceException catch (e) {
          throw ProtocolError(e.message);
        }
      }

      await _saveAgentToVault(updated);
      await saveConfig(
        config.copyWith(agent: updated, workspaces: nextWorkspaces),
        configPath,
      );

      // Reload agent manager
      await _syncAgentManagerConfig();
      if (params.containsKey('workspace')) {
        gateway.broadcast('workspaces.changed', {
          'action': 'sync',
          'activeWorkspaceId': nextWorkspaces.activeWorkspaceId,
        });
      }

      return {'status': 'ok'};
    });

    // 7a. Get Google OAuth credentials from vault
    gateway.rpcRegistry.register('config.getGoogleCredentials', (
      params,
      context,
    ) async {
      final clientIdWeb = await storage.get('google_client_id_web') ?? '';
      final clientIdDesktop =
          await storage.get('google_client_id_desktop') ?? '';
      final clientSecret = await storage.get('google_client_secret') ?? '';
      return {
        'clientIdWeb': clientIdWeb,
        'clientIdDesktop': clientIdDesktop,
        'clientSecret': clientSecret,
      };
    });

    // 7b. Update Integrations Config
    gateway.rpcRegistry.register('config.updateIntegrations', (
      params,
      context,
    ) async {
      if (params == null) throw ProtocolError('Missing params');

      final config = await loadConfig(configPath);
      final current = await _loadIntegrationsFromVault() ?? config.integrations;
      final updatedIntegrations = current.copyWith(
        googleClientIdWeb: params['googleClientIdWeb'] as String?,
        googleClientIdDesktop: params['googleClientIdDesktop'] as String?,
        googleClientSecret: params['googleClientSecret'] as String?,
        googleEmail: params['googleEmail'] as String?,
        googleDisplayName: params['googleDisplayName'] as String?,
        googlePhotoUrl: params['googlePhotoUrl'] as String?,
        microsoftEmail: params['microsoftEmail'] as String?,
        microsoftDisplayName: params['microsoftDisplayName'] as String?,
        microsoftPhotoUrl: params['microsoftPhotoUrl'] as String?,
      );
      await _saveIntegrationsToVault(updatedIntegrations);
      await saveConfig(config, configPath);
      await _syncAgentManagerConfig();
      return {'status': 'ok', 'integrations': updatedIntegrations.toJson()};
    });

    // 7c. Update Channels Config
    gateway.rpcRegistry.register('config.updateChannels', (
      params,
      context,
    ) async {
      if (params == null) throw ProtocolError('Missing params');

      final config = await loadConfig(configPath);
      final currentChannels = await _loadChannelsFromVault() ?? config.channels;

      // Generalize token handling for all channels
      for (final channelId in params.keys) {
        final channelParams = params[channelId];
        if (channelParams is! Map<String, dynamic>) continue;

        final settings = channelParams['settings'] as Map<String, dynamic>?;
        final storageKey = channelId == 'telegram'
            ? 'telegram_bot_token'
            : '${channelId}_token';

        if (settings != null) {
          final tokenKey = channelId == 'telegram' ? 'botToken' : 'token';
          final token = settings[tokenKey] as String?;

          if (token != null && token.isNotEmpty) {
            await storage.set(storageKey, token);
            _log.info('Updated $storageKey in vault');
            // Remove from settings so it's not saved plain in config.json
            channelParams['settings'] = Map<String, dynamic>.from(settings)
              ..remove(tokenKey);
          } else if (token == '') {
            // Explicitly cleared in UI
            await storage.remove(storageKey);
            _log.info('Cleared $storageKey from vault (token cleared in UI)');
            channelParams['settings'] = Map<String, dynamic>.from(settings)
              ..remove(tokenKey);
          }
        }

        // Handle deletion if channel is disabled
        final enabled = channelParams['enabled'] as bool?;
        if (enabled == false) {
          await storage.remove(storageKey);
          _log.info('Cleared $storageKey from vault (channel disabled)');
        }
      }

      // Helper to parse channel config from params or current
      ChannelConfig parse(String id, ChannelConfig current) {
        final data = params[id] as Map<String, dynamic>?;
        if (data == null) return current;
        return ChannelConfig.fromJson(data);
      }

      final updatedChannels = currentChannels.copyWith(
        whatsapp: parse('whatsapp', currentChannels.whatsapp),
        telegram: parse('telegram', currentChannels.telegram),
        discord: parse('discord', currentChannels.discord),
        slack: parse('slack', currentChannels.slack),
        signal: parse('signal', currentChannels.signal),
        imessage: parse('imessage', currentChannels.imessage),
        msTeams: parse('msTeams', currentChannels.msTeams),
        nextcloudTalk: parse('nextcloudTalk', currentChannels.nextcloudTalk),
        matrix: parse('matrix', currentChannels.matrix),
        tlon: parse('tlon', currentChannels.tlon),
        zalo: parse('zalo', currentChannels.zalo),
        webchat: parse('webchat', currentChannels.webchat),
        googleChat: parse('googleChat', currentChannels.googleChat),
      );

      await _saveChannelsToVault(updatedChannels);
      await saveConfig(config, configPath);

      // Reconnect/Update channels only if settings/token/enabled changed
      for (final channelId in params.keys) {
        final channelParams = params[channelId];
        if (channelParams is! Map<String, dynamic>) continue;

        final oldConfig = _getChannelConfigById(currentChannels, channelId);
        final newConfig = _getChannelConfigById(updatedChannels, channelId);
        if (newConfig == null) continue;

        // Check if token was updated in this specific request params
        final settings = channelParams['settings'] as Map<String, dynamic>?;
        final tokenKey = channelId == 'telegram' ? 'botToken' : 'token';
        final hasNewTokenInParams =
            settings != null &&
            settings[tokenKey] != null &&
            (settings[tokenKey] as String).isNotEmpty;

        final enabledChanged = oldConfig?.enabled != newConfig.enabled;
        // Compare relevant settings (ignoring token which is stripped and checked separately)
        final settingsChanged =
            jsonEncode(oldConfig?.settings) != jsonEncode(newConfig.settings);

        if (enabledChanged || settingsChanged || hasNewTokenInParams) {
          _log.info(
            'Restarting channel $channelId due to configuration change (Enabled: $enabledChanged, Settings: $settingsChanged, Token: $hasNewTokenInParams)',
          );
          await channelManager.updateChannel(
            channelId,
            newConfig.enabled,
            settings: newConfig.settings,
          );
        } else {
          _log.info(
            'Channel $channelId configuration unchanged or non-critical, skipping restart',
          );
        }
      }

      await _syncAgentManagerConfig();

      return {
        'status': 'ok',
        'channels': updatedChannels.toJson(),
        'channelStatus': channelManager.getStatus(),
      };
    });

    // 8. Custom Agent Management
    gateway.rpcRegistry.register('config.addCustomAgent', (
      params,
      context,
    ) async {
      if (params == null) throw ProtocolError('Missing params');

      final config = await loadConfig(configPath);
      final agentData = Map<String, dynamic>.from(
        params['agent'] as Map<String, dynamic>? ?? params,
      );
      final installedSlugs = (await agentManager.skillManager.loadSkills())
          .map((s) => s.slug)
          .toList();

      // Opt-out default: if disabledSkills is omitted, allow all installed skills
      // unless a non-empty subset was explicitly supplied in `skills`.
      if (!agentData.containsKey('disabledSkills')) {
        final passedSkills = (agentData['skills'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList();
        if (passedSkills == null || passedSkills.isEmpty) {
          agentData['disabledSkills'] = <String>[];
          agentData['skills'] = installedSlugs;
        } else {
          agentData['disabledSkills'] = installedSlugs
              .where((s) => !passedSkills.contains(s))
              .toList();
        }
      } else if (!agentData.containsKey('skills')) {
        final disabled = (agentData['disabledSkills'] as List<dynamic>)
            .map((e) => e.toString())
            .toSet();
        agentData['skills'] =
            installedSlugs.where((s) => !disabled.contains(s)).toList();
      }

      final newAgent = CustomAgentConfig.fromJson(agentData);

      final currentAgents =
          await _loadCustomAgentsFromVault() ?? config.customAgents;
      final updatedAgents = List<CustomAgentConfig>.from(currentAgents)
        ..add(newAgent);

      await _saveCustomAgentsToVault(updatedAgents);
      await saveConfig(
        config.copyWith(customAgents: updatedAgents),
        configPath,
      );

      await _syncAgentManagerConfig();
      await agentManager.reloadCustomAgents(updatedAgents);
      await agentManager.syncOntologySkillsAndPermissions();

      return {'status': 'ok', 'agent': newAgent.toJson()};
    });

    gateway.rpcRegistry.register('config.updateCustomAgent', (
      params,
      context,
    ) async {
      if (params == null) throw ProtocolError('Missing params');

      final config = await loadConfig(configPath);
      final agentData = Map<String, dynamic>.from(
        params['agent'] as Map<String, dynamic>? ?? params,
      );
      final installedSlugs = (await agentManager.skillManager.loadSkills())
          .map((s) => s.slug)
          .toList();

      if (agentData.containsKey('disabledSkills') &&
          !agentData.containsKey('skills')) {
        final disabled = (agentData['disabledSkills'] as List<dynamic>)
            .map((e) => e.toString())
            .toSet();
        agentData['skills'] =
            installedSlugs.where((s) => !disabled.contains(s)).toList();
      } else if (agentData.containsKey('skills') &&
          !agentData.containsKey('disabledSkills')) {
        final passed = (agentData['skills'] as List<dynamic>)
            .map((e) => e.toString())
            .toSet();
        agentData['disabledSkills'] =
            installedSlugs.where((s) => !passed.contains(s)).toList();
      }

      final updatedAgent = CustomAgentConfig.fromJson(agentData);

      final currentAgents =
          await _loadCustomAgentsFromVault() ?? config.customAgents;
      final updatedAgents = currentAgents
          .map(
            (CustomAgentConfig a) => a.id == updatedAgent.id ? updatedAgent : a,
          )
          .toList();

      if (updatedAgent.provider == null ||
          updatedAgent.provider!.isEmpty ||
          updatedAgent.model == null ||
          updatedAgent.model!.isEmpty) {
        throw ProtocolError(
          'Provider und Modell für den Custom Agent dürfen nicht leer sein.',
        );
      }

      await _saveCustomAgentsToVault(updatedAgents);
      await saveConfig(
        config.copyWith(customAgents: updatedAgents),
        configPath,
      );

      await _syncAgentManagerConfig();
      await agentManager.reloadCustomAgents(updatedAgents);
      await agentManager.syncOntologySkillsAndPermissions();

      return {'status': 'ok', 'agent': updatedAgent.toJson()};
    });

    gateway.rpcRegistry.register('config.deleteCustomAgent', (
      params,
      context,
    ) async {
      final agentId = params?['id'] as String?;
      if (agentId == null) throw ProtocolError('Missing agent id');

      try {
        final avatarsBox = Hive.box<Uint8List>('avatars');
        await avatarsBox.delete('agent_avatar_$agentId');
      } catch (e) {
        _log.warning('Could not delete avatar for $agentId: $e');
      }

      final config = await loadConfig(configPath);
      final currentAgents =
          await _loadCustomAgentsFromVault() ?? config.customAgents;
      final updatedAgents = currentAgents
          .where((CustomAgentConfig a) => a.id != agentId)
          .toList();

      await _saveCustomAgentsToVault(updatedAgents);
      await saveConfig(
        config.copyWith(customAgents: updatedAgents),
        configPath,
      );

      await _syncAgentManagerConfig();
      await agentManager.reloadCustomAgents(updatedAgents);
      await agentManager.syncOntologySkillsAndPermissions();
      await automationManager?.reassignDeletedAgentToAuto(agentId);

      return {'status': 'ok', 'deletedId': agentId};
    });

    // 8.5. Design Systems
    gateway.rpcRegistry.register('design.list', (params, context) async {
      final systems = await agentManager.designSystemManager.loadDesignSystems();
      return {'status': 'ok', 'systems': systems.map((s) => s.toJson()).toList()};
    });

    gateway.rpcRegistry.register('design.get', (params, context) async {
      final id = params?['id'] as String?;
      if (id == null) throw ProtocolError('Missing id');
      final ds = await agentManager.designSystemManager.getDesignSystem(id);
      return {'status': 'ok', 'system': ds?.toJson()};
    });

    gateway.rpcRegistry.register('design.addFromUrl', (params, context) async {
      final url = params?['url'] as String?;
      if (url == null) throw ProtocolError('Missing url');
      final ds = await agentManager.designSystemManager.downloadFromUrl(url);
      await _syncAgentManagerConfig();
      gateway.broadcast('design.changed');
      return {'status': 'ok', 'system': ds.toJson()};
    });

    gateway.rpcRegistry.register('design.save', (params, context) async {
      final id = params?['id'] as String?;
      final name = params?['name'] as String?;
      final content = params?['content'] as String?;
      if (id == null || name == null || content == null) {
        throw ProtocolError('Missing required params');
      }
      final ds = await agentManager.designSystemManager.saveDesignSystem(id, name, content);
      await _syncAgentManagerConfig();
      gateway.broadcast('design.changed');
      return {'status': 'ok', 'system': ds.toJson()};
    });

    gateway.rpcRegistry.register('design.delete', (params, context) async {
      final id = params?['id'] as String?;
      if (id == null) throw ProtocolError('Missing id');
      await agentManager.designSystemManager.deleteDesignSystem(id);
      await _syncAgentManagerConfig();
      gateway.broadcast('design.changed');
      return {'status': 'ok', 'deletedId': id};
    });

    gateway.rpcRegistry.register('design.backup', (params, context) async {
      final data = await agentManager.designSystemManager.backupDesignSystems();
      return {'status': 'ok', 'data': data};
    });

    gateway.rpcRegistry.register('design.restore', (params, context) async {
      if (params == null) throw ProtocolError('Missing params');
      final data = params['data'] as String?;
      if (data == null) throw ProtocolError('Missing backup data');

      await agentManager.designSystemManager.restoreDesignSystems(data);
      await _syncAgentManagerConfig();
      gateway.broadcast('design.changed');
      return {'status': 'ok'};
    });

    gateway.rpcRegistry.register('design.install', (params, context) async {
      if (params == null) throw ProtocolError('Missing params');
      final zipBase64 = params['zip'] as String?;
      if (zipBase64 == null) throw ProtocolError('Missing zip base64 data');

      final zipBytes = base64Decode(zipBase64);
      await agentManager.designSystemManager.installDesignSystem(zipBytes);
      await _syncAgentManagerConfig();
      gateway.broadcast('design.changed');
      return {'status': 'ok'};
    });

    // 9. Skills Management
    gateway.rpcRegistry.register('skills.list', (params, context) async {
      final skills = await agentManager.skillManager.loadSkills();
      return {'status': 'ok', 'skills': skills.map((s) => s.toJson()).toList()};
    });

    gateway.rpcRegistry.register('skills.install', (params, context) async {
      if (params == null) throw ProtocolError('Missing params');
      final zipBase64 = params['zip'] as String?;
      if (zipBase64 == null) throw ProtocolError('Missing zip base64 data');

      final zipBytes = base64Decode(zipBase64);
      final skill = await agentManager.skillManager.installSkill(zipBytes);
      await agentManager.syncOntologySkillsAndPermissions();
      await _syncAgentManagerConfig();
      gateway.broadcast('skills.changed');
      return {'status': 'ok', 'skill': skill.toJson()};
    });

    gateway.rpcRegistry.register('skills.downloadFromGithub', (
      params,
      context,
    ) async {
      if (params == null) throw ProtocolError('Missing params');
      final url = params['url'] as String?;
      if (url == null) throw ProtocolError('Missing GitHub URL');

      final skill = await agentManager.skillManager.downloadGithubSkill(url);
      await agentManager.syncOntologySkillsAndPermissions();
      await _syncAgentManagerConfig();
      gateway.broadcast('skills.changed');
      return {'status': 'ok', 'skill': skill.toJson()};
    });

    gateway.rpcRegistry.register('skills.import', (params, context) async {
      if (params == null) throw ProtocolError('Missing params');
      final path = params['path'] as String?;
      if (path == null) throw ProtocolError('Missing path');

      final skill = await agentManager.skillManager.installSkillFromDirectory(
        path,
      );
      await agentManager.syncOntologySkillsAndPermissions();
      await _syncAgentManagerConfig();
      gateway.broadcast('skills.changed');
      return {'status': 'ok', 'skill': skill.toJson()};
    });

    gateway.rpcRegistry.register('skills.create', (params, context) async {
      final name = params?['name'] as String?;
      final description = params?['description'] as String? ?? '';
      final type = params?['type'] as String? ?? 'python';
      final emoji = params?['emoji'] as String?;
      if (name == null) throw ProtocolError('Missing name');

      final skill = await agentManager.skillManager.createSkillTemplate(
        name: name,
        description: description,
        type: type,
        emoji: emoji,
      );
      await agentManager.syncOntologySkillsAndPermissions();
      await _syncAgentManagerConfig();
      gateway.broadcast('skills.changed');
      return {'status': 'ok', 'skill': skill.toJson()};
    });

    gateway.rpcRegistry.register('skills.delete', (params, context) async {
      final slug = params?['slug'] as String?;
      if (slug == null) throw ProtocolError('Missing slug');

      await agentManager.skillManager.deleteSkill(slug);
      await agentManager.syncOntologySkillsAndPermissions();
      await _syncAgentManagerConfig();
      gateway.broadcast('skills.changed');
      return {'status': 'ok', 'deletedSlug': slug};
    });

    gateway.rpcRegistry.register('skills.getMarkdown', (params, context) async {
      final slug = params?['slug'] as String?;
      if (slug == null) throw ProtocolError('Missing slug');

      final content = await agentManager.skillManager.readSkillContent(slug);
      return {'status': 'ok', 'slug': slug, 'content': content};
    });

    gateway.rpcRegistry.register('skills.updateMarkdown', (
      params,
      context,
    ) async {
      final slug = params?['slug'] as String?;
      final content = params?['content'] as String?;
      if (slug == null || content == null) {
        throw ProtocolError('Missing slug or content');
      }

      await agentManager.skillManager.updateSkillContent(slug, content);
      await agentManager.syncOntologySkillsAndPermissions();
      await _syncAgentManagerConfig();
      gateway.broadcast('skills.changed');
      return {'status': 'ok', 'slug': slug};
    });

    // Per-skill HITL / System-1 toggles from the Toolbox → Skills tab.
    gateway.rpcRegistry.register('skills.setPolicy', (params, context) async {
      final slug = params?['slug'] as String?;
      final hitlExempt = params?['hitlExempt'] as bool?;
      final system1Exempt = params?['system1Exempt'] as bool?;
      if (slug == null || slug.trim().isEmpty) {
        throw ProtocolError('Missing slug');
      }
      if (hitlExempt == null && system1Exempt == null) {
        throw ProtocolError('Missing hitlExempt or system1Exempt');
      }

      try {
        final skill = await agentManager.skillManager.updateSkillPolicy(
          slug,
          hitlExempt: hitlExempt,
          system1Exempt: system1Exempt,
        );
        await agentManager.syncOntologySkillsAndPermissions();
        gateway.broadcast('skills.changed');
        return {'status': 'ok', 'skill': skill.toJson()};
      } catch (e) {
        throw ProtocolError('Could not update skill policy: $e');
      }
    });

    gateway.rpcRegistry.register('skills.backup', (params, context) async {
      final data = await agentManager.skillManager.backupSkills();
      return {'status': 'ok', 'data': data};
    });

    gateway.rpcRegistry.register('skills.restore', (params, context) async {
      if (params == null) throw ProtocolError('Missing params');
      final data = params['data'] as String?;
      if (data == null) throw ProtocolError('Missing backup data');

      await agentManager.skillManager.restoreSkills(data);
      await agentManager.syncOntologySkillsAndPermissions();
      await _syncAgentManagerConfig();
      gateway.broadcast('skills.changed');
      return {'status': 'ok'};
    });

    gateway.rpcRegistry.register('channels.getErrors', (params, context) async {
      final errors = channelManager.connectionErrors.entries
          .map((e) => {'channelType': e.key, 'message': e.value})
          .toList();

      if (params?['clear'] == true) {
        final channelType = params?['channelType'] as String?;
        channelManager.clearConnectionErrors(channelType);
      }
      return {'status': 'ok', 'errors': errors};
    });

    // 16. Update memory config
    gateway.rpcRegistry.register('config.updateMemory', (
      params,
      context,
    ) async {
      if (params == null) throw ProtocolError('Missing params');

      final config = await loadConfig(configPath);
      final current = await _loadMemoryFromVault() ?? config.memory;

      final updated = MemoryConfig(
        enabled: params['enabled'] as bool? ?? current.enabled,
        ragEnabled: params['ragEnabled'] as bool? ?? current.ragEnabled,
        workspaceRagEnabled:
            params['workspaceRagEnabled'] as bool? ?? current.workspaceRagEnabled,
        ontologyEnabled:
            params['ontologyEnabled'] as bool? ?? current.ontologyEnabled,
        ontologyAutoExtract:
            params['ontologyAutoExtract'] as bool? ?? current.ontologyAutoExtract,
        backend: params['backend'] as String? ?? current.backend,
        embeddingProvider:
            params['embeddingProvider'] as String? ?? current.embeddingProvider,
        embeddingModel:
            params['embeddingModel'] as String? ?? current.embeddingModel,
        chunkSize: (params['chunkSize'] as num?)?.toInt() ?? current.chunkSize,
        chunkOverlap:
            (params['chunkOverlap'] as num?)?.toInt() ?? current.chunkOverlap,
        vectorWeight:
            (params['vectorWeight'] as num?)?.toDouble() ??
            current.vectorWeight,
        bm25Weight:
            (params['bm25Weight'] as num?)?.toDouble() ?? current.bm25Weight,
      );

      await _saveMemoryToVault(updated);
      await saveConfig(config.copyWith(memory: updated), configPath);
      await _syncAgentManagerConfig();

      return {'status': 'ok'};
    });

    // 17. Clear memory
    gateway.rpcRegistry.register('config.clearMemory', (params, context) async {
      final type = params?['type'] as String?;
      if (type == null) throw ProtocolError('Missing required parameter: type');

      final summary = await agentManager.clearMemory(type);
      if (type == 'ontology') {
        gateway.broadcast('ontology.changed', {'cleared': true});
      }
      return {'status': 'ok', ...summary};
    });

    // 18. Update tools config
    gateway.rpcRegistry.register('config.updateTools', (params, context) async {
      if (params == null) throw ProtocolError('Missing params');

      final config = await loadConfig(configPath);
      final updatedTools = config.tools.copyWith(
        profile: params['profile'] as String?,
        allow: (params['allow'] as List<dynamic>?)?.cast<String>(),
        deny: (params['deny'] as List<dynamic>?)?.cast<String>(),
        browserHeadless: params['browserHeadless'] as bool?,
      );

      await _saveToolsToVault(updatedTools);
      await saveConfig(config, configPath);
      await _syncAgentManagerConfig();

      return {'status': 'ok'};
    });

    // 18b. Update coding subsystem config
    gateway.rpcRegistry.register('config.updateCoding', (params, context) async {
      if (params == null) throw ProtocolError('Missing params');

      final config = await loadConfig(configPath);
      final current = config.coding;

      final updated = current.copyWith(
        enabled: params['enabled'] as bool?,
        autoRoute: params['autoRoute'] as bool?,
        verifyAfterEdit: params['verifyAfterEdit'] as bool?,
        mcpEnabled: params['mcpEnabled'] as bool?,
        mcpIdleTimeoutSeconds: params['mcpIdleTimeoutSeconds'] is num
            ? (params['mcpIdleTimeoutSeconds'] as num).toInt()
            : null,
        maxConcurrentMcpServers: params['maxConcurrentMcpServers'] is num
            ? (params['maxConcurrentMcpServers'] as num).toInt()
            : null,
        maxVerifyAttempts: params['maxVerifyAttempts'] is num
            ? (params['maxVerifyAttempts'] as num).toInt()
            : null,
      );

      await saveConfig(config.copyWith(coding: updated), configPath);
      await _syncAgentManagerConfig();

      return {'status': 'ok', 'coding': updated.toJson()};
    });

    // 19. Update security config
    gateway.rpcRegistry.register('config.updateSecurity', (
      params,
      context,
    ) async {
      if (params == null) throw ProtocolError('Missing params');

      final config = await loadConfig(configPath);
      final current = config.security;

      final updated = SecurityConfig(
        level: SecurityLevel.values.firstWhere(
          (e) => e.name == (params['level'] as String? ?? current.level.name),
          orElse: () => current.level,
        ),
        humanInTheLoop:
            params['humanInTheLoop'] as bool? ?? current.humanInTheLoop,
        promptHardening:
            params['promptHardening'] as bool? ?? current.promptHardening,
        restrictNetwork:
            params['restrictNetwork'] as bool? ?? current.restrictNetwork,
        promptAnalyzers:
            params['promptAnalyzers'] as bool? ?? current.promptAnalyzers,
        system1Middleware:
            params['system1Middleware'] as bool? ?? current.system1Middleware,
        maxToolIterations: (params['maxToolIterations'] as num?)?.toInt() ??
            current.maxToolIterations,
      );

      await saveConfig(config.copyWith(security: updated), configPath);
      await _syncAgentManagerConfig();

      return {'status': 'ok'};
    });

    // 19b. Update billing config
    gateway.rpcRegistry.register('config.updateBilling', (
      params,
      context,
    ) async {
      if (params == null) throw ProtocolError('Missing params');

      final config = await loadConfig(configPath);
      final current = config.billing;

      final updated = BillingConfig(
        limit: (params['limit'] as num?)?.toDouble() ?? current.limit,
        balance: (params['balance'] as num?)?.toDouble() ?? current.balance,
        autonomous: params['autonomous'] as bool? ?? current.autonomous,
      );

      await saveConfig(config.copyWith(billing: updated), configPath);
      await _syncAgentManagerConfig();

      return {'status': 'ok', 'billing': updated.toJson()};
    });

    // 20. Factory Reset
    gateway.rpcRegistry.register('config.factoryReset', (
      params,
      context,
    ) async {
      if (!context.isAuthenticated && params?['confirm'] != 'CONFIRM_RESET') {
        throw ProtocolError(
          'Authentication required or explicit confirmation missing ("confirm": "CONFIRM_RESET").',
          rpcCode: RpcErrorCodes.authRequired,
        );
      }
      _log.info('Factory reset requested via RPC');
      _isMaintenanceInProgress = true;
      try {
        // 1. Properly shutdown all managers and release file handles
        try {
          await onBeforeSystemWipe?.call();
          await automationManager?.shutdown();
          await agentManager.ontologyStoreService.clear(reseedDefaults: false);
          await channelManager.shutdown();
          await agentManager.shutdown(); // Closes memory engines & ObjectBox stores
          await agentManager.sessionManager.shutdown(); // Closes session store
        } catch (e) {
          _log.warning('Error during managers shutdown: $e');
        }

        // 2. Final vault/storage cleanup
        try {
          await storage
              .deleteVault(); // Specifically closes and deletes the vault
          LocalProviderCache.clear();
        } catch (e) {
          _log.warning('Could not cleanup storage/vault: $e');
        }

        // 3. Final safety measure: close ALL other open Hive boxes
        try {
          await Hive.close();
        } catch (e) {
          _log.warning('Error closing remaining Hive boxes: $e');
        }

        // 4. Delete ~/.ghost directory contents
        final ghostDir = Directory(p.dirname(configPath));
        if (await ghostDir.exists()) {
          try {
            // Delete everything inside recursive except the directory itself to avoid issues
            final entities = ghostDir.listSync();
            for (final entity in entities) {
              await entity.delete(recursive: true);
            }
            _log.info('Deleted all data in ${ghostDir.path}');
          } catch (e) {
            _log.severe('Failed to delete ghost directory: $e');
          }
        }
      } finally {
        _isMaintenanceInProgress = false;
      }

      // Schedule the restart for later so we can return the RPC response first
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 500)).then((_) async {
          _log.info('Executing gateway restart background task...');
          // 5. Stop the gateway (closes avatars box)
          try {
            await gateway.stop();
          } catch (e) {
            _log.warning('Error stopping gateway: $e');
          }

          // 6. Trigger restart
          _triggerGatewayRestart(
            'Werkseinstellungen werden angewendet — System startet neu…',
          );
        }),
      );

      return {'status': 'resetting'};
    });

    // 21. Backup
    gateway.rpcRegistry.register('config.backup', (params, context) async {
      _log.info('System backup requested via RPC');
      final ghostDir = Directory(p.dirname(configPath));
      if (!await ghostDir.exists()) {
        throw ProtocolError('Config directory not found');
      }

      // Parse optional sections list; if omitted (`null`), back up everything.
      // An explicit empty list (`[]`) is rejected so unselected backups never leak everything.
      final rawSections = params?['sections'];
      List<String>? sectionsList;
      if (rawSections != null) {
        if (rawSections is! List) {
          throw ProtocolError('Ungültiger Parameter "sections"');
        }
        sectionsList = rawSections
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
        if (sectionsList.isEmpty) {
          throw ProtocolError(
            'Mindestens ein Backup-Bereich muss ausgewählt werden.',
          );
        }
      }
      final sectionsSet =
          sectionsList != null ? Set<String>.from(sectionsList) : <String>{};
      final backupAll = sectionsList == null;
      final effectiveSections = backupAll
          ? List<String>.from(allBackupSections)
          : allBackupSections.where(sectionsSet.contains).toList();
      if (effectiveSections.isEmpty) {
        throw ProtocolError('Keine gültigen Backup-Bereiche ausgewählt.');
      }

      _log.info('Backup sections: ${backupAll ? "all" : effectiveSections}');

      try {
        final encoder = ZipFileEncoder();
        final tempZipPath = p.join(
          Directory.systemTemp.path,
          'ghost-backup-${DateTime.now().microsecondsSinceEpoch}.zip',
        );
        encoder.create(tempZipPath);

        // Helper: should a section be included?
        bool include(String name) => backupAll || sectionsSet.contains(name);

        // 1. Config files (ghost.json + config-specific hive boxes/dbs)
        if (include('config')) {
          for (final entity in ghostDir.listSync()) {
            final name = p.basename(entity.path);
            if (_nonConfigRootNames.contains(name) ||
                _shouldSkipArchiveFile(name)) {
              continue;
            }
            if (entity is File) {
              await encoder.addFile(entity, name);
            } else if (entity is Directory) {
              await _addDirectoryFiltered(encoder, entity, name);
            }
          }
        }

        // 2. Sessions (chat history)
        if (include('sessions')) {
          final sessionsDir = Directory(p.join(ghostDir.path, 'sessions'));
          if (await sessionsDir.exists()) {
            await _addDirectoryFiltered(encoder, sessionsDir, 'sessions');
          }

          if (agentManager.sessionManager.store.isInitialized) {
            final tempSessionsFile = File(
              p.join(
                Directory.systemTemp.path,
                '${SessionStore.backupFileName}.${DateTime.now().microsecondsSinceEpoch}',
              ),
            );
            try {
              await agentManager.sessionManager.store.exportJsonlToFile(
                tempSessionsFile.path,
              );
              await encoder.addFile(
                tempSessionsFile,
                SessionStore.backupFileName,
              );
            } finally {
              if (await tempSessionsFile.exists()) {
                await tempSessionsFile.delete();
              }
            }
          } else {
            for (final fileName in const [
              'data-tressor.hive',
              'data-tressor.hivec',
              SessionStore.backupFileName,
            ]) {
              final f = File(p.join(ghostDir.path, fileName));
              if (await f.exists()) {
                await encoder.addFile(f, fileName);
              }
            }
          }
        }

        // 3. Skills
        if (include('skills')) {
          final skillsDir = Directory(p.join(ghostDir.path, 'skills'));
          if (await skillsDir.exists()) {
            await _addDirectoryFiltered(encoder, skillsDir, 'skills');
          }
          final policiesFile = File(p.join(ghostDir.path, 'skill_policies.json'));
          if (await policiesFile.exists()) {
            await encoder.addFile(policiesFile, 'skill_policies.json');
          }
        }

        // 3.2. Plugins & Hooks
        if (include('plugins')) {
          final pluginsDir = Directory(p.join(ghostDir.path, 'plugins'));
          if (await pluginsDir.exists()) {
            await _addDirectoryFiltered(encoder, pluginsDir, 'plugins');
          }
          final hooksFile = File(p.join(ghostDir.path, 'hooks.json'));
          if (await hooksFile.exists()) {
            await encoder.addFile(hooksFile, 'hooks.json');
          }
        }

        // 3.5. Design Systems
        if (include('design')) {
          final dsDir = Directory(p.join(ghostDir.path, 'design-systems'));
          if (await dsDir.exists()) {
            await _addDirectoryFiltered(encoder, dsDir, 'design-systems');
          }
        }

        // 3.6. Automations (definitions & persistent run history)
        if (include('automations')) {
          final automationsDir = Directory(p.join(ghostDir.path, 'automations'));
          if (await automationsDir.exists()) {
            await _addDirectoryFiltered(encoder, automationsDir, 'automations');
          }
        }

        // 4. Memory (standard + RAG vector database, decoupled from ontology)
        if (include('memory')) {
          for (final dirName in const ['memory', 'rag']) {
            final dir = Directory(p.join(ghostDir.path, dirName));
            if (await dir.exists()) {
              await _addDirectoryFiltered(encoder, dir, dirName);
            }
          }
          for (final fileName in const [
            'memory_chunks.hive',
            'memory_chunks.hivec',
            'memory.db',
          ]) {
            final file = File(p.join(ghostDir.path, fileName));
            if (await file.exists()) {
              await encoder.addFile(file, fileName);
            }
          }

          if (include('ontology')) {
            // Both memory and ontology are selected — include shared ObjectBox directory.
            final obxRagDir = Directory(p.join(ghostDir.path, 'objectbox_rag'));
            if (await obxRagDir.exists()) {
              await _addDirectoryFiltered(encoder, obxRagDir, 'objectbox_rag');
            }
          } else {
            // Memory selected WITHOUT ontology: export portable RAG JSON only
            // so no ontology records inside objectbox_rag/data.mdb enter the ZIP.
            final ragJson = await agentManager.ragMemoryEngine.backup();
            final ragBackupFile = File(
              p.join(
                Directory.systemTemp.path,
                '${RAGMemoryEngine.backupFileName}.${DateTime.now().microsecondsSinceEpoch}',
              ),
            );
            try {
              await ragBackupFile.writeAsString(ragJson);
              await encoder.addFile(
                ragBackupFile,
                RAGMemoryEngine.backupFileName,
              );
            } finally {
              if (await ragBackupFile.exists()) {
                await ragBackupFile.delete();
              }
            }
          }
        }

        // 4.5. Ontology & Knowledge Graph (portable JSON snapshot + standalone store if present)
        var ontologyIncluded = false;
        if (include('ontology')) {
          final standaloneOntologyDir =
              Directory(p.join(ghostDir.path, 'objectbox_ontology'));
          if (await standaloneOntologyDir.exists()) {
            await _addDirectoryFiltered(
              encoder,
              standaloneOntologyDir,
              'objectbox_ontology',
            );
          }

          try {
            final ontologyJson =
                await agentManager.ontologyStoreService.exportJson();
            final ontologyBackupFile = File(
              p.join(
                Directory.systemTemp.path,
                '${OntologyStoreService.backupFileName}.${DateTime.now().microsecondsSinceEpoch}',
              ),
            );
            try {
              await ontologyBackupFile.writeAsString(ontologyJson);
              await encoder.addFile(
                ontologyBackupFile,
                OntologyStoreService.backupFileName,
              );
            } finally {
              if (await ontologyBackupFile.exists()) {
                await ontologyBackupFile.delete();
              }
            }
            ontologyIncluded = true;
            _log.info('Ontology knowledge graph exported to backup zip');
          } catch (e) {
            _log.warning('Could not export ontology to backup: $e');
          }
        }

        // 5. Vault (encrypted secrets)
        if (include('vault')) {
          try {
            final keys = await storage.listKeys();
            final vaultData = <String, String>{};
            for (final k in keys) {
              final v = await storage.get(k);
              if (v != null && v.isNotEmpty) vaultData[k] = v;
            }
            if (vaultData.isNotEmpty) {
              final vaultJsonFile = File(
                p.join(
                  Directory.systemTemp.path,
                  'vault.json.${DateTime.now().microsecondsSinceEpoch}',
                ),
              );
              try {
                await vaultJsonFile.writeAsString(jsonEncode(vaultData));
                await encoder.addFile(vaultJsonFile, 'vault.json');
              } finally {
                if (await vaultJsonFile.exists()) {
                  await vaultJsonFile.delete();
                }
              }
              _log.info('Vault secrets exported to backup zip');
            }
          } catch (e) {
            _log.warning('Could not export vault to backup: $e');
          }
        }

        // 6. Manifest metadata for selective & partial restores
        final manifestFile = File(
          p.join(
            Directory.systemTemp.path,
            '$backupManifestFileName.${DateTime.now().microsecondsSinceEpoch}',
          ),
        );
        try {
          await manifestFile.writeAsString(
            jsonEncode({
              'version': 1,
              'createdAt': DateTime.now().toIso8601String(),
              'sections': effectiveSections,
              'ontologyIncluded': ontologyIncluded,
            }),
          );
          await encoder.addFile(manifestFile, backupManifestFileName);
        } finally {
          if (await manifestFile.exists()) {
            await manifestFile.delete();
          }
        }

        await encoder.close();

        // Return the temp file path — the client reads it directly from disk.
        // This avoids sending hundreds of MB of base64 over WebSocket.
        final now = DateTime.now();
        String two(int n) => n.toString().padLeft(2, '0');
        final filename =
            'ghost-backup-${now.year}-${two(now.month)}-${two(now.day)}_${two(now.hour)}-${two(now.minute)}-${two(now.second)}.zip';
        return {
          'status': 'ok',
          'path': tempZipPath,
          'filename': filename,
          'sections': effectiveSections,
        };
      } catch (e) {
        _log.severe('Backup failed: $e');
        throw ProtocolError('Backup fehlgeschlagen: $e');
      }
    });

    // 21.5. Inspect Backup ZIP manifest / sections
    gateway.rpcRegistry.register('config.inspectBackup', (params, context) async {
      final zipPath = params?['path'] as String?;
      final zipBase64 = params?['zip'] as String?;
      if (zipPath == null && zipBase64 == null) {
        throw ProtocolError('Missing zip path or data');
      }

      try {
        final bytes = zipPath != null
            ? await File(zipPath).readAsBytes()
            : base64Decode(zipBase64!);
        final archive = ZipDecoder().decodeBytes(bytes);
        final inspection = _inspectBackupArchive(archive);
        return {
          'status': 'ok',
          'hasManifest': inspection.hasManifest,
          'sections': inspection.sections,
          'createdAt': inspection.createdAt,
          'ontologyIncluded': inspection.sections.contains('ontology'),
          'hasConfig': inspection.sections.contains('config'),
        };
      } catch (e) {
        _log.severe('Backup inspection failed: $e');
        throw ProtocolError('Backup-Prüfung fehlgeschlagen: $e');
      }
    });

    // 22. Restore
    gateway.rpcRegistry.register('config.restore', (params, context) async {
      // Accept either a local file path (preferred, no WebSocket overhead)
      // or legacy base64 zip data for backward compatibility.
      final zipPath = params?['path'] as String?;
      final zipBase64 = params?['zip'] as String?;
      if (zipPath == null && zipBase64 == null) {
        throw ProtocolError('Missing zip path or data');
      }

      final requestedSectionsList = (params?['sections'] as List<dynamic>?)
          ?.map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final requestedSections = requestedSectionsList != null &&
              requestedSectionsList.isNotEmpty
          ? Set<String>.from(requestedSectionsList)
          : null;

      _log.info('System restore requested via RPC (path: $zipPath, sections: $requestedSections)');

      final List<int> bytes;
      final Archive archive;
      try {
        if (zipPath != null) {
          bytes = await File(zipPath).readAsBytes();
        } else {
          bytes = base64Decode(zipBase64!);
        }
        archive = ZipDecoder().decodeBytes(bytes);
      } catch (e) {
        _log.severe('Restore failed (pre-check): $e');
        throw ProtocolError('Wiederherstellung fehlgeschlagen: $e');
      }

      final inspection = _inspectBackupArchive(archive);
      final commonPrefix = inspection.commonPrefix;
      final availableSections = Set<String>.from(inspection.sections);

      // Determine effective sections to restore:
      // - If caller specifies sections, intersect with available sections (or use requested for legacy).
      // - If manifest exists and caller didn't filter, use manifest sections.
      // - If legacy ZIP without manifest and no filter, restore everything.
      final Set<String> effectiveSections;
      if (requestedSections != null) {
        effectiveSections = availableSections.isNotEmpty
            ? availableSections.intersection(requestedSections)
            : requestedSections;
        if (effectiveSections.isEmpty) {
          throw ProtocolError('Keine passenden Bereiche im Backup-Archiv gefunden');
        }
      } else if (inspection.hasManifest) {
        effectiveSections = availableSections;
      } else {
        effectiveSections = availableSections.isNotEmpty
            ? availableSections
            : Set<String>.from(allBackupSections);
      }

      final isFullSystemRestore = (!inspection.hasManifest && requestedSections == null) ||
          effectiveSections.contains('config');

      // Subcase B1: Pure Ontology Hot-Restore (no ghost.json / Vault wipe, no restart needed)
      if (!isFullSystemRestore &&
          effectiveSections.length == 1 &&
          effectiveSections.contains('ontology')) {
        try {
          String? ontologyJson;
          for (final file in archive) {
            if (!file.isFile) continue;
            final rel = _normalizeArchiveEntry(file.name, commonPrefix);
            if (rel == OntologyStoreService.backupFileName) {
              ontologyJson = utf8.decode(file.content as List<int>);
              break;
            }
          }
          if (ontologyJson == null || ontologyJson.trim().isEmpty) {
            throw ProtocolError(
              'Ontologie-Backup (${OntologyStoreService.backupFileName}) im Archiv nicht gefunden',
            );
          }

          await agentManager.ontologyStoreService.importJson(ontologyJson);
          await agentManager.ontologyStoreService
              .syncUserProfile(agentManager.config.user);
          await agentManager.syncOntologySkillsAndPermissions();
          gateway.broadcast('ontology.changed', {});
          _log.info('Hot-restored ontology knowledge graph from backup zip');

          return {
            'status': 'restored',
            'restartRequired': false,
            'restoredSections': const ['ontology'],
          };
        } on ProtocolError {
          rethrow;
        } catch (e) {
          _log.severe('Ontology hot-restore failed: $e');
          throw ProtocolError('Ontologie-Wiederherstellung fehlgeschlagen: $e');
        }
      }

      String? restoredToken;
      if (effectiveSections.contains('vault') ||
          (!inspection.hasManifest && requestedSections == null)) {
        try {
          for (final file in archive) {
            if (!file.isFile) continue;
            final rel = _normalizeArchiveEntry(file.name, commonPrefix);
            if (rel == 'vault.json') {
              final raw = utf8.decode(file.content as List<int>);
              final data = jsonDecode(raw) as Map<String, dynamic>;
              restoredToken = data['auth_token'] as String?;
              break;
            }
          }
        } catch (e) {
          _log.warning('Could not extract token from backup zip: $e');
        }
      }

      _isMaintenanceInProgress = true;
      try {
        final ghostDir = Directory(p.dirname(configPath));
        final canonicalGhostDir = p.canonicalize(ghostDir.path);

        var archiveHasRagBackupJson = false;
        var archiveHasObjectBoxRag = false;
        for (final file in archive) {
          if (!file.isFile) continue;
          final rel = _normalizeArchiveEntry(file.name, commonPrefix);
          if (rel == RAGMemoryEngine.backupFileName) {
            archiveHasRagBackupJson = true;
          } else if (rel == 'objectbox_rag' || rel.startsWith('objectbox_rag/')) {
            archiveHasObjectBoxRag = true;
          }
        }

        // If doing a partial restore that replaces memory (objectbox_rag) without ontology,
        // preserve the current live ontology snapshot before closing ObjectBox.
        String? preservedLiveOntologyJson;
        if (!isFullSystemRestore &&
            effectiveSections.contains('memory') &&
            !effectiveSections.contains('ontology') &&
            archiveHasObjectBoxRag &&
            agentManager.ontologyStoreService.isInitialized) {
          try {
            preservedLiveOntologyJson =
                await agentManager.ontologyStoreService.exportJson();
          } catch (e) {
            _log.warning('Could not snapshot live ontology before memory restore: $e');
          }
        }

        // 1. Prepare ALL managers and release ALL file/Hive handles before wiping
        await onBeforeSystemWipe?.call();
        await automationManager?.shutdown();
        await agentManager.ontologyStoreService.close();
        await agentManager.ragMemoryEngine.close();
        await channelManager.shutdown();
        await agentManager.shutdown();
        await agentManager.sessionManager.shutdown();
        await Hive.close();

        // Always wipe the vault beforehand on full/config or vault restores so
        // no residual secrets, tokens, or chat/config entries remain.
        if (isFullSystemRestore || effectiveSections.contains('vault')) {
          try {
            await storage.deleteVault();
          } catch (_) {}
          LocalProviderCache.clear();
        }

        // 2. Wipe full ghostDir (Case A) OR selectively wipe only target section files/dirs (Case B2)
        if (isFullSystemRestore) {
          if (await ghostDir.exists()) {
            for (final entity in ghostDir.listSync()) {
              await entity.delete(recursive: true);
            }
          } else {
            await ghostDir.create(recursive: true);
          }
        } else {
          if (!await ghostDir.exists()) {
            await ghostDir.create(recursive: true);
          }
          await _deleteSectionDirectories(
            ghostDir,
            effectiveSections,
            deleteObjectBoxRag: archiveHasObjectBoxRag || !archiveHasRagBackupJson,
          );
        }

        // 3. Extract entries matching effectiveSections
        final filterBySection = inspection.hasManifest || requestedSections != null;
        for (final file in archive) {
          final rel = _normalizeArchiveEntry(file.name, commonPrefix);
          if (rel.isEmpty ||
              rel == backupManifestFileName ||
              _shouldSkipArchiveFile(p.posix.basename(rel))) {
            continue;
          }

          if (filterBySection &&
              !effectiveSections.contains(_sectionForArchivePath(rel))) {
            continue;
          }

          final targetPath = p.normalize(p.join(canonicalGhostDir, rel));
          if (targetPath != canonicalGhostDir &&
              !p.isWithin(canonicalGhostDir, targetPath)) {
            _log.warning('Skipping unsafe archive path: $rel');
            continue;
          }

          if (file.isFile) {
            final data = file.content as List<int>;
            final outFile = File(targetPath);
            await outFile.parent.create(recursive: true);
            await outFile.writeAsBytes(data);
          } else {
            await Directory(targetPath).create(recursive: true);
          }
        }

        // 4. Shared-ObjectBox Isolation when memory is restored without ontology
        if (effectiveSections.contains('memory') &&
            !effectiveSections.contains('ontology') &&
            archiveHasObjectBoxRag) {
          final pendingOntologyBackup =
              File(p.join(ghostDir.path, OntologyStoreService.backupFileName));
          if (preservedLiveOntologyJson != null) {
            // Partial restore: keep the existing live ontology
            await pendingOntologyBackup.writeAsString(preservedLiveOntologyJson);
          } else if (inspection.hasManifest && !await pendingOntologyBackup.exists()) {
            // Full restore from a backup where memory was included without ontology:
            // write an empty restore marker so stale ontology rows inside objectbox_rag are cleared.
            await pendingOntologyBackup.writeAsString(
              jsonEncode({
                'version': 1,
                'relations': const <dynamic>[],
                'nodes': const <dynamic>[],
                'edges': const <dynamic>[],
              }),
            );
          }
        }

        _log.info('System restored from ZIP (sections: $effectiveSections)');

        // 5. Restore Vault from JSON if applicable
        if (effectiveSections.contains('vault') ||
            (!inspection.hasManifest && requestedSections == null)) {
          try {
            final vaultJsonFile = File(p.join(ghostDir.path, 'vault.json'));
            if (await vaultJsonFile.exists()) {
              final raw = await vaultJsonFile.readAsString();
              final data = jsonDecode(raw) as Map<String, dynamic>;
              for (final entry in data.entries) {
                final val = entry.value.toString();
                if (val.isNotEmpty) {
                  await storage.set(entry.key, val);
                }
              }
              await vaultJsonFile.delete();
              _log.info('Vault secrets restored from backup zip');
            }
          } catch (e) {
            _log.warning('Could not restore vault from backup: $e');
          }
          // Remove any legacy Hive vault artifacts so MigrationService cannot re-import stale keys
          for (final legacyVaultName in const ['vault.hive', 'vault.hivec', 'vault.lock']) {
            final f = File(p.join(ghostDir.path, legacyVaultName));
            if (await f.exists()) {
              await f.delete();
            }
          }
        }

        // 6. Ensure auth_token and ghost.json tokenHash stay consistent and local UI never gets locked out
        var restoredConfig = await loadConfig(configPath);
        if (isFullSystemRestore) {
          if (restoredConfig.gateway.auth.mode == AuthMode.token) {
            if (restoredToken == null || restoredToken.isEmpty) {
              final tokenData = GatewayAuth.generateAuthToken();
              restoredConfig = restoredConfig.copyWith(
                gateway: restoredConfig.gateway.copyWith(
                  auth: restoredConfig.gateway.auth.copyWith(
                    tokenHash: tokenData.hash,
                  ),
                ),
              );
              await saveConfig(restoredConfig, configPath);
              await storage.set('auth_token', tokenData.raw);
              await storage.set('client_token', tokenData.raw);
              restoredToken = tokenData.raw;
            } else {
              await storage.set('client_token', restoredToken);
            }
          }
        } else if (effectiveSections.contains('vault') &&
            restoredToken != null &&
            restoredToken.isNotEmpty &&
            restoredConfig.gateway.auth.mode == AuthMode.token) {
          restoredConfig = restoredConfig.copyWith(
            gateway: restoredConfig.gateway.copyWith(
              auth: restoredConfig.gateway.auth.copyWith(
                tokenHash: GatewayAuth.hashToken(restoredToken.toLowerCase()),
              ),
            ),
          );
          await saveConfig(restoredConfig, configPath);
          await storage.set('client_token', restoredToken);
        }

        // 7. Re-initialize storage with restored keys
        try {
          final tokenHash = restoredConfig.gateway.auth.tokenHash;
          final passwordHash = restoredConfig.gateway.auth.passwordHash;
          final seedString =
              tokenHash ?? passwordHash ?? 'ghost-default-session-key';
          final sessionKey = Uint8List.fromList(
            sha256.convert(utf8.encode(seedString)).bytes,
          );
          await storage.reinitialize(sessionKey);
          _log.info('Secure storage re-initialized with restored keys');
        } catch (e) {
          _log.warning('Failed to re-initialize storage after restore: $e');
        }

        // Defer restart so the RPC response is sent first.
        unawaited(
          Future<void>.delayed(const Duration(milliseconds: 300)).then((
            _,
          ) async {
            _triggerGatewayRestart(
              'Backup wurde wiederhergestellt — System startet neu…',
            );
          }),
        );
      } catch (e) {
        _log.severe('Restore failed: $e');
        throw ProtocolError('Wiederherstellung fehlgeschlagen: $e');
      } finally {
        _isMaintenanceInProgress = false;
      }

      return {
        'status': 'restoring',
        'restartRequired': true,
        'restoredSections': effectiveSections.toList()..sort(),
        if (restoredToken != null) 'token': restoredToken,
      };
    });
  }

  ({
    bool hasManifest,
    List<String> sections,
    String? createdAt,
    String commonPrefix,
  }) _inspectBackupArchive(Archive archive) {
    var commonPrefix = '';
    final filenames = archive
        .where((f) => f.isFile)
        .map((f) => p.posix.normalize(f.name.replaceAll('\\', '/')))
        .toList();

    if (filenames.isNotEmpty) {
      final firstParts = p.posix.split(filenames.first);
      if (firstParts.length > 1) {
        final potentialRoot = firstParts.first;
        final allShareRoot = filenames.every((name) {
          final parts = p.posix.split(name);
          return parts.isNotEmpty && parts.first == potentialRoot;
        });
        if (allShareRoot) {
          commonPrefix = '$potentialRoot/';
        }
      }
    }

    for (final file in archive) {
      if (!file.isFile) continue;
      final rel = _normalizeArchiveEntry(file.name, commonPrefix);
      if (rel == backupManifestFileName) {
        try {
          final decoded = jsonDecode(utf8.decode(file.content as List<int>));
          if (decoded is Map) {
            final rawSections = (decoded['sections'] as List<dynamic>? ?? const [])
                .map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty)
                .toList();
            return (
              hasManifest: true,
              sections: rawSections,
              createdAt: decoded['createdAt'] as String?,
              commonPrefix: commonPrefix,
            );
          }
        } catch (e) {
          _log.warning('Failed to parse $backupManifestFileName: $e');
        }
      }
    }

    // Legacy ZIP without manifest: infer sections from archive entries
    final detected = <String>{};
    for (final file in archive) {
      final rel = _normalizeArchiveEntry(file.name, commonPrefix);
      if (rel.isEmpty || rel == backupManifestFileName) continue;
      detected.add(_sectionForArchivePath(rel));
    }
    final ordered = allBackupSections.where(detected.contains).toList();
    return (
      hasManifest: false,
      sections: ordered,
      createdAt: null,
      commonPrefix: commonPrefix,
    );
  }

  static const Set<String> _nonConfigRootNames = {
    'sessions',
    'data-tressor.hive',
    'data-tressor.hivec',
    'data-tressor.lock',
    SessionStore.backupFileName,
    'vault.json',
    'vault.hive',
    'vault.hivec',
    'vault.lock',
    'client_token',
    OntologyStoreService.backupFileName,
    'objectbox_ontology',
    backupManifestFileName,
    'skills',
    'skill_policies.json',
    'plugins',
    'hooks.json',
    'design-systems',
    'automations',
    'memory',
    'rag',
    'objectbox_rag',
    'memory_chunks.hive',
    'memory_chunks.hivec',
    'memory_chunks.lock',
    'memory.db',
    RAGMemoryEngine.backupFileName,
  };

  static bool _shouldSkipArchiveFile(String basename) {
    if (basename.isEmpty) return true;
    if (basename == 'lock.mdb') return true;
    if (basename.endsWith('.lock')) return true;
    if (basename.endsWith('.tmp')) return true;
    if (basename.startsWith('ghost-backup-') && basename.endsWith('.zip')) {
      return true;
    }
    return false;
  }

  Future<void> _addDirectoryFiltered(
    ZipFileEncoder encoder,
    Directory dir,
    String archiveRoot,
  ) async {
    for (final entity in dir.listSync(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final base = p.basename(entity.path);
      if (_shouldSkipArchiveFile(base)) continue;
      final relParts = p.split(p.relative(entity.path, from: dir.path));
      final archivePath = p.posix.joinAll([archiveRoot, ...relParts]);
      await encoder.addFile(entity, archivePath);
    }
  }

  static String _normalizeArchiveEntry(String rawName, String commonPrefix) {
    var filename = p.posix.normalize(rawName.replaceAll('\\', '/'));
    if (filename.contains('..') || p.posix.isAbsolute(filename)) return '';
    if (commonPrefix.isNotEmpty && filename.startsWith(commonPrefix)) {
      filename = filename.substring(commonPrefix.length);
    }
    if (filename == '.' || filename == './') return '';
    return filename;
  }

  static String _sectionForArchivePath(String relPath) {
    final normalized = relPath.startsWith('/') ? relPath.substring(1) : relPath;
    final top = normalized.split('/').first;
    switch (top) {
      case 'vault.json':
      case 'vault.hive':
      case 'vault.hivec':
      case 'vault.lock':
      case 'client_token':
        return 'vault';
      case 'sessions':
      case 'data-tressor.hive':
      case 'data-tressor.hivec':
      case 'data-tressor.lock':
      case SessionStore.backupFileName:
        return 'sessions';
      case 'skills':
      case 'skill_policies.json':
        return 'skills';
      case 'plugins':
      case 'hooks.json':
        return 'plugins';
      case 'design-systems':
        return 'design';
      case 'automations':
        return 'automations';
      case 'memory':
      case 'rag':
      case 'objectbox_rag':
      case 'memory_chunks.hive':
      case 'memory_chunks.hivec':
      case 'memory_chunks.lock':
      case 'memory.db':
      case RAGMemoryEngine.backupFileName:
        return 'memory';
      case 'objectbox_ontology':
      case OntologyStoreService.backupFileName:
        return 'ontology';
      default:
        return 'config';
    }
  }

  Future<void> _deleteSectionDirectories(
    Directory ghostDir,
    Set<String> sections, {
    bool deleteObjectBoxRag = true,
  }) async {
    Future<void> deleteIfExists(String relative) async {
      final dir = Directory(p.join(ghostDir.path, relative));
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
      final file = File(p.join(ghostDir.path, relative));
      if (await file.exists()) {
        await file.delete();
      }
    }

    if (sections.contains('vault')) {
      await deleteIfExists('vault.json');
      await deleteIfExists('vault.hive');
      await deleteIfExists('vault.hivec');
      await deleteIfExists('vault.lock');
      await deleteIfExists('client_token');
    }
    if (sections.contains('sessions')) {
      await deleteIfExists('sessions');
      await deleteIfExists('data-tressor.hive');
      await deleteIfExists('data-tressor.hivec');
      await deleteIfExists('data-tressor.lock');
      await deleteIfExists(SessionStore.backupFileName);
    }
    if (sections.contains('skills')) {
      await deleteIfExists('skills');
      await deleteIfExists('skill_policies.json');
    }
    if (sections.contains('plugins')) {
      await deleteIfExists('plugins');
      await deleteIfExists('hooks.json');
    }
    if (sections.contains('design')) await deleteIfExists('design-systems');
    if (sections.contains('automations')) await deleteIfExists('automations');
    if (sections.contains('memory')) {
      await deleteIfExists('memory');
      await deleteIfExists('rag');
      await deleteIfExists('memory_chunks.hive');
      await deleteIfExists('memory_chunks.hivec');
      await deleteIfExists('memory_chunks.lock');
      await deleteIfExists('memory.db');
      await deleteIfExists(RAGMemoryEngine.backupFileName);
      if (deleteObjectBoxRag) {
        await deleteIfExists('objectbox_rag');
      }
    }
    if (sections.contains('ontology')) {
      await deleteIfExists('objectbox_ontology');
      await deleteIfExists(OntologyStoreService.backupFileName);
    }
  }

  void _triggerGatewayRestart(String message) {
    gateway.broadcast('gateway.log', {
      'level': 'INFO',
      'message': '↺ $message',
      'time': DateTime.now().toIso8601String(),
    });

    Future<void>.delayed(const Duration(milliseconds: 500)).then((_) async {
      if (gateway.onRestart != null) {
        await gateway.onRestart!();
      } else {
        await gateway.stop();
        await Future<void>.delayed(const Duration(milliseconds: 500));
        // Re-initialize logic if necessary, but gateway.start() usually does it
        await gateway.start(isRestart: true);
      }
      _log.info('Gateway restarted after maintenance');
    });
  }

  Future<List<Map<String, String>>> _detectLocalProviders() =>
      LocalProviderDetection.discover();

  /// Base URL of a local provider: the saved URL wins, then the last detected
  /// URL. If neither is known (e.g. the server was started after boot) one
  /// fresh discovery run is attempted, so the model picker works right away.
  Future<String?> _resolveLocalBaseUrl(String provider) async {
    final stored = (await storage.get(_getStorageKey(provider)) ?? '').trim();
    if (stored.isNotEmpty) return stored;

    final cached = LocalProviderCache.urlFor(provider);
    if (cached != null && cached.isNotEmpty) return cached;

    final detected = await _detectLocalProviders();
    for (final entry in detected) {
      if (entry['id'] == provider) return entry['url'];
    }
    return null;
  }

  String _getStorageKey(String service) {
    if (service == 'telegram') return 'telegram_bot_token';
    if (service == 'google_workspace') return 'google_access_token';
    if (service == 'ms_workspace') return 'ms_graph_access_token';
    if (service == 'ms_client_id') return 'ms_client_id';
    if (service == 'google_client_id_web') return 'google_client_id_web';
    if (service == 'google_client_id_desktop') {
      return 'google_client_id_desktop';
    }
    if (service == 'google_client_secret') return 'google_client_secret';
    // Payments & Wallet
    if (service == 'payment_card_number' ||
        service == 'payment_card_expiry' ||
        service == 'payment_card_cvv' ||
        service == 'payment_card_holder' ||
        service == 'payment_card_transactions' ||
        service == 'reown_project_id' ||
        service == 'agent_wallet_private_key' ||
        service == 'active_chain_id' ||
        service == 'show_personal_wallet' ||
        service == 'show_agent_wallet' ||
        service == 'show_binance' ||
        service == 'binance_api_key' ||
        service == 'binance_secret_key' ||
        service == 'show_binance_demo' ||
        service == 'binance_demo_api_key' ||
        service == 'binance_demo_secret_key') {
      return service;
    }
    if (service.endsWith('_api_key') ||
        service.endsWith('_CLIENT_ID') ||
        service.endsWith('_CLIENT_SECRET') ||
        service.endsWith('_ACCESS_TOKEN') ||
        service.endsWith('_REFRESH_TOKEN') ||
        service.endsWith('_client_id') ||
        service.endsWith('_client_secret') ||
        service.endsWith('_access_token') ||
        service.endsWith('_refresh_token')) {
      return service;
    }
    if (localProviderIds.contains(service)) {
      return '${service}_base_url';
    }
    return '${service}_api_key';
  }

  // ---------------------------------------------------------------------------
  // Vault helpers for user + identity
  // ---------------------------------------------------------------------------

  static const _userVaultKey = 'user_config';
  static const _identityVaultKey = 'identity_config';
  static const _agentVaultKey = 'agent_config';
  static const _memoryVaultKey = 'memory_config';
  static const _customAgentsVaultKey = 'custom_agents_config';

  Future<UserConfig?> _loadUserFromVault() async {
    final raw = await storage.get(_userVaultKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return UserConfig.fromJson(json);
    } catch (e) {
      _log.warning('Failed to parse user_config from vault: $e');
      return null;
    }
  }

  Future<IdentityConfig?> _loadIdentityFromVault() async {
    final raw = await storage.get(_identityVaultKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return IdentityConfig.fromJson(json);
    } catch (e) {
      _log.warning('Failed to parse identity_config from vault: $e');
      return null;
    }
  }

  Future<void> _saveUserToVault(UserConfig user) async {
    await storage.set(_userVaultKey, jsonEncode(user.toJson()));
    _log.info('Saved user config to vault (encrypted)');
  }

  Future<void> _saveIdentityToVault(IdentityConfig identity) async {
    await storage.set(_identityVaultKey, jsonEncode(identity.toJson()));
    _log.info('Saved identity config to vault (encrypted)');
  }

  Future<AgentConfig?> _loadAgentFromVault() async {
    final raw = await storage.get(_agentVaultKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return AgentConfig.fromJson(json);
    } catch (e) {
      _log.warning('Failed to parse agent_config from vault: $e');
      return null;
    }
  }

  Future<void> _saveAgentToVault(AgentConfig agent) async {
    await storage.set(_agentVaultKey, jsonEncode(agent.toJson()));
    _log.info('Saved agent config to vault (encrypted)');
  }

  Future<void> _saveMemoryToVault(MemoryConfig memory) async {
    await storage.set(_memoryVaultKey, jsonEncode(memory.toJson()));
    _log.info('Saved memory config to vault (encrypted)');
  }

  Future<MemoryConfig?> _loadMemoryFromVault() async {
    final raw = await storage.get(_memoryVaultKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final memory = MemoryConfig.fromJson(json);
      // Self-heal: many users have "ghost" defaults from previous bugs.
      // 1. OpenAI default (text-embedding-3-small)
      // 2. OpenRouter default (nvidia/llama-nemotron-embed-vl-1b-v2:free)
      final isOpenAIDefault =
          memory.embeddingProvider == 'openai' &&
          memory.embeddingModel == 'text-embedding-3-small';
      final isOpenRouterDefault =
          memory.embeddingProvider == 'openrouter' &&
          memory.embeddingModel == 'nvidia/llama-nemotron-embed-vl-1b-v2:free';

      if ((isOpenAIDefault || isOpenRouterDefault) && !memory.ragEnabled) {
        _log.info(
          'Clearing "ghost" embedding defaults from vault (${memory.embeddingProvider})',
        );
        final corrected = MemoryConfig(
          enabled: memory.enabled,
          ragEnabled: false,
          workspaceRagEnabled: memory.workspaceRagEnabled,
          ontologyEnabled: memory.ontologyEnabled,
          ontologyAutoExtract: memory.ontologyAutoExtract,
          backend: memory.backend,
          embeddingProvider: '',
          embeddingModel: '',
          chunkSize: memory.chunkSize,
          chunkOverlap: memory.chunkOverlap,
          vectorWeight: memory.vectorWeight,
          bm25Weight: memory.bm25Weight,
        );
        // Save the correction back to vault so it doesn't happen every time
        await _saveMemoryToVault(corrected);
        return corrected;
      }
      return memory;
    } catch (e) {
      _log.warning('Failed to parse memory_config from vault: $e');
      return null;
    }
  }

  Future<void> _saveCustomAgentsToVault(List<CustomAgentConfig> agents) async {
    await storage.set(
      _customAgentsVaultKey,
      jsonEncode(agents.map((a) => a.toJson()).toList()),
    );
    _log.info('Saved custom agents config to vault (encrypted)');
  }

  Future<List<CustomAgentConfig>?> _loadCustomAgentsFromVault() async {
    final raw = await storage.get(_customAgentsVaultKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((a) => CustomAgentConfig.fromJson(a as Map<String, dynamic>))
          .toList();
    } catch (e) {
      _log.warning('Failed to parse custom_agents_config from vault: $e');
      return null;
    }
  }

  /// Migrates existing plaintext user/identity from ghost.json to the
  /// vault on first access, then strips them from the JSON file.
  bool _migrationDone = false;
  Future<void> _migrateUserIdentityToVault() async {
    if (_migrationDone) return;
    _migrationDone = true;

    try {
      final config = await loadConfig(configPath);
      bool changed = false;

      // Migrate user if vault doesn't have it yet but JSON has non-default values
      if (await storage.get(_userVaultKey) == null) {
        final u = config.user;
        if (u.name.isNotEmpty || u.callSign.isNotEmpty || u.notes.isNotEmpty) {
          await _saveUserToVault(u);
          _log.info('Migrated user config from ghost.json to vault');
          changed = true;
        }
      }

      // Migrate identity if vault doesn't have it yet but JSON has non-default values
      if (await storage.get(_identityVaultKey) == null) {
        final i = config.identity;
        if (i.name != 'Ghost' || i.notes.isNotEmpty || i.avatar != null) {
          await _saveIdentityToVault(i);
          _log.info('Migrated identity config from ghost.json to vault');
          changed = true;
        }
      }

      // If we migrated anything, strip user+identity from the JSON file
      if (changed) {
        await _stripUserIdentityFromJson();
      }
    } catch (e) {
      _log.warning('Migration of user/identity to vault failed: $e');
    }
  }

  Future<void> _migrateAgentToVault() async {
    if (await storage.get(_agentVaultKey) != null) return;

    try {
      final config = await loadConfig(configPath);
      // We check if it has non-default values (at least model or provider)
      if (config.agent.model.isNotEmpty || config.agent.provider.isNotEmpty) {
        await _saveAgentToVault(config.agent);
        _log.info('Migrated agent config from ghost.json to vault');
        await _stripAgentFromJson();
      }
    } catch (e) {
      _log.warning('Migration of agent to vault failed: $e');
    }
  }

  Future<void> _migrateMemoryToVault() async {
    if (await storage.get(_memoryVaultKey) != null) return;

    try {
      final config = await loadConfig(configPath);
      // Only migrate if the JSON actually has a configured embedding provider.
      // If it's empty (default), do NOT write defaults to vault.
      if (config.memory.embeddingProvider.isNotEmpty ||
          config.memory.ragEnabled) {
        await _saveMemoryToVault(config.memory);
        _log.info('Migrated memory config from ghost.json to vault');
        await _stripMemoryFromJson();
      }
    } catch (e) {
      _log.warning('Migration of memory to vault failed: $e');
    }
  }

  Future<void> _migrateCustomAgentsToVault() async {
    if (await storage.get(_customAgentsVaultKey) != null) return;

    try {
      final config = await loadConfig(configPath);
      if (config.customAgents.isNotEmpty) {
        await _saveCustomAgentsToVault(config.customAgents);
        _log.info('Migrated custom agents from ghost.json to vault');
        await _stripCustomAgentsFromJson();
      }
    } catch (e) {
      _log.warning('Migration of custom agents to vault failed: $e');
    }
  }

  /// Removes user and identity sections from ghost.json in-place.
  Future<void> _stripUserIdentityFromJson() async {
    try {
      final file = File(configPath);
      if (!await file.exists()) return;
      final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      raw.remove('user');
      raw.remove('identity');
      await file.writeAsString(
        '${const JsonEncoder.withIndent('  ').convert(raw)}\n',
      );
      _log.info('Stripped user+identity from ghost.json after vault migration');
    } catch (e) {
      _log.warning('Could not strip user/identity from JSON file: $e');
    }
  }

  /// Removes agent section from ghost.json in-place.
  Future<void> _stripAgentFromJson() async {
    try {
      final file = File(configPath);
      if (!await file.exists()) return;
      final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      raw.remove('agent');
      await file.writeAsString(
        '${const JsonEncoder.withIndent('  ').convert(raw)}\n',
      );
      _log.info('Stripped agent from ghost.json');
    } catch (e) {
      _log.warning('Could not strip agent from JSON file: $e');
    }
  }

  /// Removes memory section from ghost.json in-place.
  Future<void> _stripMemoryFromJson() async {
    try {
      final file = File(configPath);
      if (!await file.exists()) return;
      final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      raw.remove('memory');
      await file.writeAsString(
        '${const JsonEncoder.withIndent('  ').convert(raw)}\n',
      );
      _log.info('Stripped memory from ghost.json');
    } catch (e) {
      _log.warning('Could not strip memory from JSON file: $e');
    }
  }

  /// Removes customAgents section from ghost.json in-place.
  Future<void> _stripCustomAgentsFromJson() async {
    try {
      final file = File(configPath);
      if (!await file.exists()) return;
      final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      raw.remove('customAgents');
      await file.writeAsString(
        '${const JsonEncoder.withIndent('  ').convert(raw)}\n',
      );
      _log.info('Stripped customAgents from ghost.json');
    } catch (e) {
      _log.warning('Could not strip customAgents from JSON file: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Vault helpers for channels, tools, session, integrations
  // ---------------------------------------------------------------------------

  static const _channelsVaultKey = 'channels_config';
  static const _toolsVaultKey = 'tools_config';
  static const _sessionVaultKey = 'session_config';
  static const _integrationsVaultKey = 'integrations_config';

  Future<ChannelsConfig?> _loadChannelsFromVault() async {
    final raw = await storage.get(_channelsVaultKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return ChannelsConfig.fromJson(json);
    } catch (e) {
      _log.warning('Failed to parse channels_config from vault: $e');
      return null;
    }
  }

  Future<ToolsConfig?> _loadToolsFromVault() async {
    final raw = await storage.get(_toolsVaultKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return ToolsConfig.fromJson(json);
    } catch (e) {
      _log.warning('Failed to parse tools_config from vault: $e');
      return null;
    }
  }

  Future<SessionConfig?> _loadSessionFromVault() async {
    final raw = await storage.get(_sessionVaultKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return SessionConfig.fromJson(json);
    } catch (e) {
      _log.warning('Failed to parse session_config from vault: $e');
      return null;
    }
  }

  Future<IntegrationsConfig?> _loadIntegrationsFromVault() async {
    final raw = await storage.get(_integrationsVaultKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return IntegrationsConfig.fromJson(json);
    } catch (e) {
      _log.warning('Failed to parse integrations_config from vault: $e');
      return null;
    }
  }

  Future<void> _saveChannelsToVault(ChannelsConfig channels) async {
    await storage.set(_channelsVaultKey, jsonEncode(channels.toJson()));
    _log.info('Saved channels config to vault (encrypted)');
  }

  Future<void> _saveToolsToVault(ToolsConfig tools) async {
    await storage.set(_toolsVaultKey, jsonEncode(tools.toJson()));
    _log.info('Saved tools config to vault (encrypted)');
  }

  Future<void> _saveSessionToVault(SessionConfig session) async {
    await storage.set(_sessionVaultKey, jsonEncode(session.toJson()));
    _log.info('Saved session config to vault (encrypted)');
  }

  Future<void> _saveIntegrationsToVault(IntegrationsConfig integrations) async {
    await storage.set(_integrationsVaultKey, jsonEncode(integrations.toJson()));
    _log.info('Saved integrations config to vault (encrypted)');
  }

  Future<void> _migrateAdditionalConfigsToVault() async {
    try {
      final config = await loadConfig(configPath);

      if (await storage.get(_channelsVaultKey) == null) {
        await _saveChannelsToVault(config.channels);
        await _stripSectionFromJson('channels');
        _log.info('Migrated channels to vault');
      }
      if (await storage.get(_toolsVaultKey) == null) {
        await _saveToolsToVault(config.tools);
        await _stripSectionFromJson('tools');
        _log.info('Migrated tools to vault');
      }
      if (await storage.get(_sessionVaultKey) == null) {
        await _saveSessionToVault(config.session);
        await _stripSectionFromJson('session');
        _log.info('Migrated session to vault');
      }
      if (await storage.get(_integrationsVaultKey) == null) {
        await _saveIntegrationsToVault(config.integrations);
        await _stripSectionFromJson('integrations');
        _log.info('Migrated integrations to vault');
      }
    } catch (e) {
      _log.warning('Migration of additional configs to vault failed: $e');
    }
  }

  Future<void> _stripSectionFromJson(String section) async {
    try {
      final file = File(configPath);
      if (!await file.exists()) return;
      final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      raw.remove(section);
      await file.writeAsString(
        '${const JsonEncoder.withIndent('  ').convert(raw)}\n',
      );
      _log.info('Stripped $section from ghost.json');
    } catch (e) {
      _log.warning('Could not strip $section from JSON file: $e');
    }
  }

  /// Synchronizes the AgentManager with the latest consolidated configuration
  /// from disk (JSON) and the vault (encrypted).
  Future<void> _syncAgentManagerConfig() async {
    final diskConfig = await loadConfig(configPath);

    // Overlay everything from the vault
    final user = await _loadUserFromVault() ?? diskConfig.user;
    final identity = await _loadIdentityFromVault() ?? diskConfig.identity;
    final agent = await _loadAgentFromVault() ?? diskConfig.agent;
    final memory = await _loadMemoryFromVault() ?? diskConfig.memory;
    final customAgents =
        await _loadCustomAgentsFromVault() ?? diskConfig.customAgents;

    final channels = await _loadChannelsFromVault() ?? diskConfig.channels;
    final tools = await _loadToolsFromVault() ?? diskConfig.tools;
    final session = await _loadSessionFromVault() ?? diskConfig.session;
    final integrations =
        await _loadIntegrationsFromVault() ?? diskConfig.integrations;

    final consolidated = diskConfig.copyWith(
      user: user,
      identity: identity,
      agent: agent,
      memory: memory,
      customAgents: customAgents,
      channels: channels,
      tools: tools,
      session: session,
      integrations: integrations,
    );

    // Push the full consolidated config to the manager
    await agentManager.updateConfig(consolidated);
    agentManager.notifyConfigChanged();
    _log.info('AgentManager synchronized with consolidated configuration');
  }

  ChannelConfig? _getChannelConfigById(ChannelsConfig channels, String id) {
    switch (id) {
      case 'telegram':
        return channels.telegram;
      case 'discord':
        return channels.discord;
      case 'whatsapp':
        return channels.whatsapp;
      case 'slack':
        return channels.slack;
      case 'googleChat':
        return channels.googleChat;
      case 'signal':
        return channels.signal;
      case 'imessage':
        return channels.imessage;
      case 'msTeams':
        return channels.msTeams;
      case 'nextcloudTalk':
        return channels.nextcloudTalk;
      case 'matrix':
        return channels.matrix;
      case 'tlon':
        return channels.tlon;
      case 'zalo':
        return channels.zalo;
      case 'webchat':
        return channels.webchat;
      default:
        return null;
    }
  }

  ChannelsConfig _setChannelConfigById(
    ChannelsConfig channels,
    String id,
    ChannelConfig config,
  ) {
    return channels.copyWith(
      telegram: id == 'telegram' ? config : null,
      discord: id == 'discord' ? config : null,
      whatsapp: id == 'whatsapp' ? config : null,
      slack: id == 'slack' ? config : null,
      googleChat: id == 'googleChat' ? config : null,
      signal: id == 'signal' ? config : null,
      imessage: id == 'imessage' ? config : null,
      msTeams: id == 'msTeams' ? config : null,
      nextcloudTalk: id == 'nextcloudTalk' ? config : null,
      matrix: id == 'matrix' ? config : null,
      tlon: id == 'tlon' ? config : null,
      zalo: id == 'zalo' ? config : null,
      webchat: id == 'webchat' ? config : null,
    );
  }

  Future<void> _enforceChannelTokenConsistency() async {
    try {
      final config = await loadConfig(configPath);
      final currentChannels = await _loadChannelsFromVault() ?? config.channels;

      final channelTypes = [
        'telegram',
        'discord',
        'slack',
        'whatsapp',
        'googleChat',
        'matrix',
        'signal',
        'webchat',
        'imessage',
        'msTeams',
        'nextcloudTalk',
        'tlon',
        'zalo',
      ];

      bool changed = false;
      ChannelsConfig updatedChannels = currentChannels;

      for (final type in channelTypes) {
        final channelConfig = _getChannelConfigById(currentChannels, type);
        if (channelConfig != null) {
          final storageKey = type == 'telegram'
              ? 'telegram_bot_token'
              : '${type}_token';
          final token = await storage.get(storageKey);

          if (token == null || token.isEmpty) {
            if (channelConfig.enabled ||
                channelConfig.dmPolicy != DmPolicy.disabled) {
              _log.warning(
                'Channel $type has no token but is not fully disabled. Enforcing disabled state.',
              );
              final newChanConfig = channelConfig.copyWith(
                enabled: false,
                dmPolicy: DmPolicy.disabled,
              );
              updatedChannels = _setChannelConfigById(
                updatedChannels,
                type,
                newChanConfig,
              );
              changed = true;

              // Also update manager in case it was running
              await channelManager.updateChannel(type, false);
            }
          }
        }
      }

      if (changed) {
        await _saveChannelsToVault(updatedChannels);
        await saveConfig(config, configPath);
      }
    } catch (e) {
      _log.warning('Enforcing channel token consistency failed: $e');
    }
  }
}
