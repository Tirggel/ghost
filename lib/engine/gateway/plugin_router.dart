// Ghost — Plugin & Hooks Gateway RPC Router (Pure Dart).

import 'dart:async';
import 'dart:convert';

import '../agent/manager.dart';
import '../config/config.dart';
import '../config/io.dart';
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
      return {
        'status': 'ok',
        'hooksEnabled': agentManager.config.plugins.hooksEnabled,
        'loadWorkspaceRules': agentManager.config.plugins.loadWorkspaceRules,
        'trustedWorkspaceHooks':
            agentManager.config.plugins.trustedWorkspaceHooks,
        'plugins': plugins.map((p) => p.toJson()).toList(),
      };
    });

    gateway.rpcRegistry.register('plugins.setEnabled', (params, context) async {
      final name = (params?['name'] as String?)?.trim() ?? '';
      final enabled = params?['enabled'] as bool?;
      if (name.isEmpty || enabled == null) {
        throw ProtocolError('Parameters "name" and "enabled" are required.');
      }
      final updated = await pluginManager.setEnabled(name, enabled);
      final nextConfig = agentManager.config.copyWith(
        plugins: agentManager.config.plugins.copyWith(
          disabled: pluginManager.disabledPlugins.toList()..sort(),
        ),
      );
      await _persistConfig(nextConfig);
      await agentManager.updateConfig(nextConfig);
      await agentManager.syncOntologySkillsAndPermissions();
      return {'status': 'ok', 'plugin': updated?.toJson()};
    });

    gateway.rpcRegistry.register('plugins.remove', (params, context) async {
      final name = (params?['name'] as String?)?.trim() ?? '';
      if (name.isEmpty) {
        throw ProtocolError('Parameter "name" is required.');
      }
      final removed = await pluginManager.removePlugin(name);
      final nextConfig = agentManager.config.copyWith(
        plugins: agentManager.config.plugins.copyWith(
          disabled: pluginManager.disabledPlugins.toList()..sort(),
        ),
      );
      await _persistConfig(nextConfig);
      await agentManager.updateConfig(nextConfig);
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
