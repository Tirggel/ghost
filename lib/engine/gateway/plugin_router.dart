// Ghost — Plugin & Hooks Gateway RPC Router (Pure Dart).

import 'dart:async';
import 'dart:convert';

import '../agent/manager.dart';
import '../coding/mcp/mcp_config_parser.dart';
import '../config/config.dart';
import '../config/io.dart';
import '../customizations/mcp_catalog.dart';
import '../customizations/plugin_manager.dart';
import '../gateway/server.dart';
import '../infra/errors.dart';

class PluginRouter {
  PluginRouter({
    required this.gateway,
    required this.agentManager,
    required this.pluginManager,
    required this.configPath,
  });

  final GatewayServer gateway;
  final AgentManager agentManager;
  final PluginManager pluginManager;
  final String configPath;

  StreamSubscription<void>? _sub;

  void register() {
    _sub?.cancel();
    _sub = pluginManager.onPluginsChanged.listen((_) {
      gateway.broadcast('plugins.changed');
      gateway.broadcast('skills.changed');
    });

    gateway.rpcRegistry.register('plugins.list', (params, context) async {
      final plugins = await pluginManager.listPlugins();
      final allServers = await agentManager.codingRuntime.refreshPluginMcpServers();
      final pluginPayloads = <Map<String, dynamic>>[];
      for (final pl in plugins) {
        final serverItems = <Map<String, dynamic>>[];
        for (final srv in allServers.where((s) => s.pluginName == pl.name)) {
          final missing =
              await agentManager.codingRuntime.missingVaultKeys(srv);
          final oauth = await agentManager.codingRuntime.oauthStatus(srv);
          serverItems.add({
            'key': srv.canonicalKey,
            'label': srv.label,
            'enabled': srv.enabled,
            'state': agentManager.codingRuntime.mcpState(srv.canonicalKey).name,
            'missingVaultKeys': missing,
            if (srv.authRef != null) 'authRef': srv.authRef,
            if (oauth != null) 'oauth': oauth,
          });
        }
        pluginPayloads.add({
          ...pl.toJson(),
          'mcpServers': serverItems,
        });
      }
      return {
        'status': 'ok',
        'hooksEnabled': agentManager.config.plugins.hooksEnabled,
        'loadWorkspaceRules': agentManager.config.plugins.loadWorkspaceRules,
        'trustedWorkspaceHooks':
            agentManager.config.plugins.trustedWorkspaceHooks,
        'enabledMcpServers': agentManager.config.plugins.enabledMcpServers,
        'plugins': pluginPayloads,
      };
    });

    gateway.rpcRegistry.register('mcp.catalog.list', (params, context) async {
      final plugins = await pluginManager.listPlugins();
      final installedNames = plugins.map((p) => p.name).toSet();
      final pluginServers =
          await agentManager.codingRuntime.refreshPluginMcpServers();
      final enabledSet = agentManager.config.plugins.enabledMcpServers
          .map((e) => e.trim().toLowerCase())
          .toSet();
      final presets = <Map<String, dynamic>>[];
      for (final preset in McpCatalog.presets) {
        final installed = installedNames.contains(preset.pluginName);
        final serverCfg = pluginServers
            .where((s) => s.canonicalKey == preset.serverKey)
            .firstOrNull;
        final missing = serverCfg != null
            ? await agentManager.codingRuntime.missingVaultKeys(serverCfg)
            : const <String>[];
        final oauth = serverCfg != null
            ? await agentManager.codingRuntime.oauthStatus(serverCfg)
            : null;
        presets.add(
          preset.toJson(
            installed: installed,
            enabled: installed && enabledSet.contains(preset.serverKey),
            missingVaultKeys: missing,
            oauth: oauth,
          ),
        );
      }
      return {'status': 'ok', 'presets': presets};
    });

    gateway.rpcRegistry.register('mcp.catalog.install', (params, context) async {
      final id = (params?['id'] as String?)?.trim() ?? '';
      final overwrite = params?['overwrite'] as bool? ?? false;
      final preset = McpCatalog.findById(id);
      if (preset == null) {
        throw ProtocolError('Unknown MCP catalog preset "$id".');
      }
      if (preset.requiresOAuth && preset.oauthAuthRef == null) {
        throw ProtocolError(
          'Preset "${preset.displayName}" requires OAuth 2.1 configuration.',
        );
      }

      // Persist only Vault keys explicitly declared by this preset.
      final rawSecrets = params?['secrets'];
      if (rawSecrets is Map) {
        final allowedKeys = preset.allowedVaultKeyNames;
        for (final entry in rawSecrets.entries) {
          final key = entry.key.toString().trim();
          final value = entry.value?.toString().trim() ?? '';
          if (value.isEmpty) continue;
          if (!allowedKeys.contains(key) || isBlockedMcpVaultKey(key)) {
            throw ProtocolError(
              'Vault key "$key" is not allowed for preset "${preset.id}".',
            );
          }
          await agentManager.storage.set(key, value);
        }
      }

      // Installed plugin MCP servers always start disabled (strict opt-in).
      final bundle = await pluginManager.installGeneratedPlugin(
        pluginName: preset.pluginName,
        files: preset.toPluginFiles(),
        overwrite: overwrite,
      );
      await agentManager.codingRuntime.refreshPluginMcpServers();
      gateway.broadcast('coding.changed', {'action': 'mcp.catalog.install'});
      return {
        'status': 'ok',
        'plugin': bundle.toJson(),
        'serverKey': preset.serverKey,
      };
    });

    gateway.rpcRegistry.register('mcp.oauth.start', (params, context) async {
      final serverKey = (params?['serverKey'] as String?)?.trim() ?? '';
      if (serverKey.isEmpty) {
        throw ProtocolError('Parameter "serverKey" is required.');
      }
      final clientId = (params?['clientId'] as String?)?.trim();
      final clientSecret = (params?['clientSecret'] as String?)?.trim();
      final scopes = (params?['scopes'] as List<dynamic>?)
              ?.map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList() ??
          const <String>[];
      try {
        final flow = await agentManager.codingRuntime.startOAuthFlow(
          serverKey: serverKey,
          clientId: clientId?.isNotEmpty == true ? clientId : null,
          clientSecret: clientSecret?.isNotEmpty == true ? clientSecret : null,
          scopes: scopes,
        );
        return {
          'status': 'ok',
          'authRef': flow.authRef,
          'authorizationUrl': flow.authorizationUrl,
          'redirectUri': flow.redirectUri,
        };
      } on StateError catch (e) {
        throw ProtocolError(e.message);
      }
    });

    gateway.rpcRegistry.register('mcp.oauth.status', (params, context) async {
      final serverKey = (params?['serverKey'] as String?)?.trim() ?? '';
      if (serverKey.isEmpty) {
        throw ProtocolError('Parameter "serverKey" is required.');
      }
      final server = await agentManager.codingRuntime.resolveMcpServer(serverKey);
      if (server == null) {
        throw ProtocolError('Unknown MCP server "$serverKey".');
      }
      final oauth = await agentManager.codingRuntime.oauthStatus(server);
      return {'status': 'ok', 'oauth': oauth ?? {'connected': false}};
    });

    gateway.rpcRegistry.register('mcp.oauth.disconnect',
        (params, context) async {
      final serverKey = (params?['serverKey'] as String?)?.trim() ?? '';
      if (serverKey.isEmpty) {
        throw ProtocolError('Parameter "serverKey" is required.');
      }
      await agentManager.codingRuntime.disconnectOAuth(serverKey);
      gateway.broadcast('coding.changed', {'action': 'mcp.oauth.disconnect'});
      gateway.broadcast('plugins.changed');
      return {'status': 'ok'};
    });

    gateway.rpcRegistry.register('plugins.setEnabled', (params, context) async {
      final name = (params?['name'] as String?)?.trim() ?? '';
      final enabled = params?['enabled'] as bool?;
      if (name.isEmpty || enabled == null) {
        throw ProtocolError('Parameters "name" and "enabled" are required.');
      }
      final updated = await pluginManager.setEnabled(name, enabled);
      if (!enabled) {
        await agentManager.codingRuntime.closePluginServers(name);
      }
      final nextConfig = agentManager.config.copyWith(
        plugins: agentManager.config.plugins.copyWith(
          disabled: pluginManager.disabledPlugins.toList()..sort(),
        ),
      );
      await _persistConfig(nextConfig);
      await agentManager.updateConfig(nextConfig);
      await agentManager.codingRuntime.refreshPluginMcpServers();
      await agentManager.syncOntologySkillsAndPermissions();
      return {'status': 'ok', 'plugin': updated?.toJson()};
    });

    gateway.rpcRegistry.register('plugins.remove', (params, context) async {
      final name = (params?['name'] as String?)?.trim() ?? '';
      if (name.isEmpty) {
        throw ProtocolError('Parameter "name" is required.');
      }
      await agentManager.codingRuntime.closePluginServers(name);
      final removed = await pluginManager.removePlugin(name);
      final prefix = 'pluginmcp:${name.toLowerCase()}:';
      final nextEnabledMcp = agentManager.config.plugins.enabledMcpServers
          .where((key) => !key.toLowerCase().startsWith(prefix))
          .toList()
        ..sort();
      final nextConfig = agentManager.config.copyWith(
        plugins: agentManager.config.plugins.copyWith(
          disabled: pluginManager.disabledPlugins.toList()..sort(),
          enabledMcpServers: nextEnabledMcp,
        ),
      );
      await _persistConfig(nextConfig);
      await agentManager.updateConfig(nextConfig);
      await agentManager.codingRuntime.refreshPluginMcpServers();
      await agentManager.syncOntologySkillsAndPermissions();
      return {'status': 'ok', 'removed': removed};
    });

    gateway.rpcRegistry.register('plugins.importZip', (params, context) async {
      final b64 = (params?['zipBase64'] as String?)?.trim() ?? '';
      if (b64.isEmpty) {
        throw ProtocolError('Parameter "zipBase64" is required.');
      }
      final bytes = base64Decode(b64);
      final bundle = await pluginManager.importPluginFromZip(bytes);
      await agentManager.codingRuntime.refreshPluginMcpServers();
      await agentManager.syncOntologySkillsAndPermissions();
      await agentManager.updateConfig(agentManager.config);
      return {'status': 'ok', 'plugin': bundle.toJson()};
    });

    gateway.rpcRegistry.register('plugins.setHooksEnabled',
        (params, context) async {
      final enabled = params?['enabled'] as bool?;
      if (enabled == null) {
        throw ProtocolError('Parameter "enabled" is required.');
      }
      final nextConfig = agentManager.config.copyWith(
        plugins: agentManager.config.plugins.copyWith(hooksEnabled: enabled),
      );
      agentManager.hookRunner.enabled = enabled;
      await _persistConfig(nextConfig);
      await agentManager.updateConfig(nextConfig);
      return {'status': 'ok', 'hooksEnabled': enabled};
    });

    gateway.rpcRegistry.register('plugins.setRulesEnabled',
        (params, context) async {
      final enabled = params?['enabled'] as bool?;
      if (enabled == null) {
        throw ProtocolError('Parameter "enabled" is required.');
      }
      final nextConfig = agentManager.config.copyWith(
        plugins:
            agentManager.config.plugins.copyWith(loadWorkspaceRules: enabled),
      );
      agentManager.rulesLoader.enabled = enabled;
      await _persistConfig(nextConfig);
      await agentManager.updateConfig(nextConfig);
      return {'status': 'ok', 'loadWorkspaceRules': enabled};
    });

    gateway.rpcRegistry.register('plugins.trustWorkspaceHooks',
        (params, context) async {
      final workspaceDir = (params?['workspaceDir'] as String?)?.trim() ?? '';
      final trusted = params?['trusted'] as bool? ?? true;
      if (workspaceDir.isEmpty) {
        throw ProtocolError('Parameter "workspaceDir" is required.');
      }
      final nextTrusted =
          Set<String>.from(agentManager.config.plugins.trustedWorkspaceHooks);
      if (trusted) {
        nextTrusted.add(workspaceDir);
      } else {
        nextTrusted.remove(workspaceDir);
      }
      final list = nextTrusted.toList()..sort();
      agentManager.hookRunner.trustedWorkspaceHooks = list;
      final nextConfig = agentManager.config.copyWith(
        plugins: agentManager.config.plugins
            .copyWith(trustedWorkspaceHooks: list),
      );
      await _persistConfig(nextConfig);
      await agentManager.updateConfig(nextConfig);
      return {'status': 'ok', 'trustedWorkspaceHooks': list};
    });
  }

  Future<void> _persistConfig(GhostConfig nextConfig) async {
    await saveConfig(nextConfig, configPath);
  }

  void dispose() {
    _sub?.cancel();
  }
}
