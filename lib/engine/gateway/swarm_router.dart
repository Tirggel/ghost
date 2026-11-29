// Ghost — Swarm Gateway RPC Router (Pure Dart).

import 'dart:async';

import '../gateway/server.dart';
import '../infra/errors.dart';
import '../swarm/swarm_manager.dart';

/// Exposes Swarm Board state and steering RPCs over the WebSocket gateway.
class SwarmRouter {
  SwarmRouter({
    required this.gateway,
    required this.swarmManager,
  });

  final GatewayServer gateway;
  final SwarmManager swarmManager;

  StreamSubscription<String>? _changeSub;
  StreamSubscription<dynamic>? _msgSub;

  void register() {
    _changeSub?.cancel();
    _changeSub = swarmManager.onSwarmChanged.listen((swarmId) {
      gateway.broadcast('swarm.changed', {'swarmId': swarmId});
    });

    _msgSub?.cancel();
    _msgSub = swarmManager.onBoardMessage.listen((event) {
      gateway.broadcast('swarm.message', {
        'swarmId': event.swarmId,
        'message': event.message.toJson(),
      });
    });

    gateway.rpcRegistry.register('swarm.list', (params, context) async {
      await swarmManager.initialize();
      return {
        'status': 'ok',
        'swarms': swarmManager.runs.map((r) => r.toJson()).toList(),
      };
    });

    gateway.rpcRegistry.register('swarm.get', (params, context) async {
      await swarmManager.initialize();
      final id = params?['id'] as String?;
      if (id == null || id.isEmpty) {
        throw ProtocolError('Missing required parameter: id');
      }
      final run = swarmManager.getSwarm(id);
      if (run == null) {
        throw ProtocolError('Swarm not found: $id');
      }
      return {'status': 'ok', 'swarm': run.toJson()};
    });

    gateway.rpcRegistry.register('swarm.active', (params, context) async {
      await swarmManager.initialize();
      final run = swarmManager.activeOrLatestSwarm;
      return {'status': 'ok', 'swarm': run?.toJson()};
    });

    gateway.rpcRegistry.register('swarm.postMessage', (params, context) async {
      await swarmManager.initialize();
      final id = params?['id'] as String?;
      final content = params?['content'] as String?;
      if (id == null || id.isEmpty) {
        throw ProtocolError('Missing required parameter: id');
      }
      if (content == null || content.trim().isEmpty) {
        throw ProtocolError('Missing required parameter: content');
      }
      final msg = await swarmManager.postUserSteering(id, content);
      if (msg == null) {
        throw ProtocolError('Swarm not found: $id');
      }
      return {'status': 'ok', 'message': msg.toJson()};
    });

    gateway.rpcRegistry.register('swarm.cancel', (params, context) async {
      await swarmManager.initialize();
      final id = params?['id'] as String?;
      if (id == null || id.isEmpty) {
        throw ProtocolError('Missing required parameter: id');
      }
      final ok = await swarmManager.cancelSwarm(id);
      if (!ok) {
        throw ProtocolError('Swarm not found: $id');
      }
      return {'status': 'ok', 'cancelled': true};
    });
  }

  void dispose() {
    _changeSub?.cancel();
    _msgSub?.cancel();
  }
}
