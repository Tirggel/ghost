// Ghost — Coding & MCP RPC Router.
//
// Exposes the coding subsystem to the Flutter UI ("Coding & MCP" toolbox tab):
// inspection/editing of `InferenzEndpunkt` ontology nodes with live health
// probes, `McpServer` lifecycle control and verification limits.

import 'package:logging/logging.dart';

import '../coding/coding_runtime.dart';
import '../coding/inference_endpoint.dart';
import '../infra/errors.dart';
import 'server.dart';

final _log = Logger('Ghost.CodingRouter');

/// Routes `coding.*` RPC calls (distinct from the engine-side
/// [CodingRouter] in `lib/engine/coding/coding_router.dart`).
class CodingRpcRouter {
  CodingRpcRouter({
    required this.gateway,
    required this.runtime,
    this.onSaveEnabledPluginMcpServers,
  });

  final GatewayServer gateway;
  final CodingRuntime runtime;
  final Future<void> Function(List<String> enabledPluginMcpServers)?
      onSaveEnabledPluginMcpServers;

  /// Registers all `coding.*` handlers on [gateway].
  void register() {
    gateway.rpcRegistry.register('coding.endpoints.list', (params, context) async {
      return {'endpoints': _endpointPayloads()};
    });

    gateway.rpcRegistry.register('coding.endpoints.probe', (params, context) async {
      final key = params?['key'] as String?;
      if (key != null && key.trim().isNotEmpty) {
        final online = await runtime.probeEndpoint(key.trim());
        return {
          'key': key.trim(),
          'online': online,
          'endpoints': _endpointPayloads(),
        };
      }
      final results = await runtime.probeAllEndpoints();
      return {
        'online': results,
        'endpoints': _endpointPayloads(),
      };
    });

    gateway.rpcRegistry.register('coding.endpoints.update', (params, context) async {
      final key = params?['key'] as String?;
      if (key == null || key.trim().isEmpty) {
        throw ProtocolError('Missing required parameter: key');
      }

      final patch = <String, dynamic>{};
      if (params!.containsKey('providerType')) {
        patch['providerType'] = params['providerType'];
      }
      if (params.containsKey('baseUrl')) {
        patch['baseUrl'] = params['baseUrl'];
      }
      if (params.containsKey('modelId')) {
        patch['modelId'] = params['modelId'];
      }
      if (params.containsKey('providerId')) {
        patch['providerId'] = params['providerId'];
      }
      if (params.containsKey('ctx')) {
        patch['ctx'] = params['ctx'];
      }
      if (params.containsKey('schemaMode')) {
        patch['schemaMode'] = params['schemaMode'];
      }
      if (params.containsKey('fimMode')) {
        patch['fimMode'] = params['fimMode'];
      }
      if (params.containsKey('apiKeyRef')) {
        patch['apiKeyRef'] = params['apiKeyRef'];
      }
      if (params.containsKey('enabled')) {
        patch['enabled'] = params['enabled'];
      }
      if (patch.isEmpty) {
        throw ProtocolError('No updatable fields provided');
      }

      try {
        final endpoint = await runtime.updateEndpoint(
          canonicalKey: key.trim(),
          metadataPatch: patch,
        );
        _log.info('Updated inference endpoint ${endpoint.canonicalKey}');
        gateway.broadcast('coding.changed', {'action': 'endpoint.update'});
        return {
          'status': 'ok',
          'endpoint': _endpointPayload(endpoint),
          'endpoints': _endpointPayloads(),
        };
      } on FormatException catch (e) {
        throw ProtocolError('Invalid endpoint configuration: ${e.message}');
      } on StateError catch (e) {
        throw ProtocolError(e.message);
      }
    });

    gateway.rpcRegistry.register('coding.mcp.list', (params, context) async {
      await runtime.refreshPluginMcpServers();
      return {'servers': await _mcpPayloadsAsync()};
    });

    gateway.rpcRegistry.register('coding.mcp.setEnabled', (params, context) async {
      final key = params?['key'] as String?;
      final enabled = params?['enabled'] as bool?;
      if (key == null || key.trim().isEmpty) {
        throw ProtocolError('Missing required parameter: key');
      }
      if (enabled == null) {
        throw ProtocolError('Missing required parameter: enabled');
      }
      try {
        final nextEnabledPlugins =
            await runtime.setMcpServerEnabled(key.trim(), enabled);
        if (nextEnabledPlugins != null &&
            onSaveEnabledPluginMcpServers != null) {
          await onSaveEnabledPluginMcpServers!(nextEnabledPlugins);
        }
        gateway.broadcast('coding.changed', {'action': 'mcp.toggle'});
        return {
          'status': 'ok',
          'servers': await _mcpPayloadsAsync(),
        };
      } on StateError catch (e) {
        throw ProtocolError(e.message);
      }
    });

    gateway.rpcRegistry.register('coding.mcp.stop', (params, context) async {
      final key = params?['key'] as String?;
      if (key == null || key.trim().isEmpty) {
        throw ProtocolError('Missing required parameter: key');
      }
      await runtime.stopMcpServer(key.trim());
      gateway.broadcast('coding.changed', {'action': 'mcp.stop'});
      return {
        'status': 'ok',
        'servers': await _mcpPayloadsAsync(),
      };
    });

    gateway.rpcRegistry.register('coding.status', (params, context) async {
      await runtime.refreshPluginMcpServers();
      final endpoints = _endpointPayloads();
      final servers = await _mcpPayloadsAsync();
      return {
        'enabled': runtime.config.coding.enabled,
        'autoRoute': runtime.config.coding.autoRoute,
        'verifyAfterEdit': runtime.config.coding.verifyAfterEdit,
        'mcpEnabled': runtime.config.coding.mcpEnabled,
        'endpoints': endpoints.length,
        'endpointsOnline': endpoints
            .where((e) => (e['status'] as Map?)?['online'] == true)
            .length,
        'servers': servers.length,
        'serversRunning': servers
            .where((s) => s['state'] == McpLifecycleState.running.name)
            .length,
      };
    });
  }

  List<Map<String, dynamic>> _endpointPayloads() =>
      runtime.endpoints().map(_endpointPayload).toList();

  Map<String, dynamic> _endpointPayload(InferenceEndpoint endpoint) {
    final health = runtime.endpointHealth(endpoint.canonicalKey);
    return {
      'key': endpoint.canonicalKey,
      'label': endpoint.label,
      'providerType': _providerTypeName(endpoint.providerType),
      'providerId': endpoint.providerId,
      'baseUrl': endpoint.baseUrl,
      'modelId': endpoint.modelId,
      'ctx': endpoint.ctx,
      'schemaMode': _schemaModeName(endpoint.schemaMode),
      'fimMode': endpoint.fimMode.name,
      'costTier': endpoint.costTier.name,
      'priority': endpoint.priority,
      'enabled': endpoint.enabled,
      'status': {
        'online': health?.online,
        'checkedAt': health?.checkedAt.toIso8601String(),
        'detail': health?.detail,
      },
    };
  }

  Future<List<Map<String, dynamic>>> _mcpPayloadsAsync() async {
    final servers = runtime.mcpServers();
    final payloads = <Map<String, dynamic>>[];
    for (final server in servers) {
      final missing = await runtime.missingVaultKeys(server);
      final oauth = await runtime.oauthStatus(server);
      payloads.add({
        'key': server.canonicalKey,
        'label': server.label,
        'source': server.source.name,
        if (server.pluginName != null) 'pluginName': server.pluginName,
        'transport': server.transport.name,
        'command': server.command,
        'args': server.args,
        'url': server.url,
        'enabled': server.enabled,
        'languages': server.languages.toList(),
        'categories': server.categories,
        'idleTimeoutSeconds': server.idleTimeoutSeconds,
        'lookupTools': server.lookupTools,
        'verifyTools': server.verifyTools,
        'missingVaultKeys': missing,
        if (server.authRef != null) 'authRef': server.authRef,
        if (oauth != null) 'oauth': oauth,
        'state': runtime.mcpState(server.canonicalKey).name,
      });
    }
    return payloads;
  }

  static String _providerTypeName(InferenceProviderType type) => switch (type) {
        InferenceProviderType.ollama => 'ollama',
        InferenceProviderType.openaiCompatible => 'openai_compatible',
        InferenceProviderType.nativeProvider => 'native_provider',
        InferenceProviderType.llamaCpp => 'llama_cpp',
      };

  static String _schemaModeName(SchemaMode mode) => switch (mode) {
        SchemaMode.nativeTools => 'native_tools',
        SchemaMode.jsonSchema => 'json_schema',
        SchemaMode.gbnf => 'gbnf',
      };
}
