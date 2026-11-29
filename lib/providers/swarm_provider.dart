// Ghost — Riverpod Providers for Swarm Board & Live Subagent Runs.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/gateway.dart';
import '../engine/agent/active_run_tracker.dart';
import '../engine/swarm/swarm_models.dart';
import 'gateway_provider.dart';

final swarmRunsProvider =
    NotifierProvider<SwarmRunsNotifier, List<SwarmRun>>(() {
  return SwarmRunsNotifier();
});

class SwarmRunsNotifier extends Notifier<List<SwarmRun>> {
  @override
  List<SwarmRun> build() {
    ref.listen(connectionStatusProvider, (prev, next) {
      if (next.value == ConnectionStatus.authenticated) {
        refresh();
      }
    });

    final sub = ref.read(gatewayClientProvider).messages.listen((msg) {
      final method = msg['method'];
      if (method == 'swarm.changed' || method == 'swarm.message') {
        refresh();
      }
    });
    ref.onDispose(() => sub.cancel());

    final status = ref.read(connectionStatusProvider).value;
    if (status == ConnectionStatus.authenticated) {
      Future.microtask(refresh);
    }
    return [];
  }

  Future<void> refresh() async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('swarm.list');
      final rawList = result['swarms'] as List<dynamic>? ?? const [];
      state = rawList
          .whereType<Map<String, dynamic>>()
          .map(SwarmRun.fromJson)
          .toList();
    } catch (_) {}
  }

  Future<void> postSteeringMessage(String swarmId, String content) async {
    final client = ref.read(gatewayClientProvider);
    await client.call('swarm.postMessage', {
      'id': swarmId,
      'content': content,
    });
    await refresh();
  }

  Future<void> cancelSwarm(String swarmId) async {
    final client = ref.read(gatewayClientProvider);
    await client.call('swarm.cancel', {'id': swarmId});
    await refresh();
  }
}

final selectedSwarmIdProvider =
    NotifierProvider<SelectedSwarmIdNotifier, String?>(() {
  return SelectedSwarmIdNotifier();
});

class SelectedSwarmIdNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? id) => state = id;
}

final activeRunsProvider =
    NotifierProvider<ActiveRunsNotifier, List<ActiveAgentRun>>(() {
  return ActiveRunsNotifier();
});

class ActiveRunsNotifier extends Notifier<List<ActiveAgentRun>> {
  @override
  List<ActiveAgentRun> build() {
    ref.listen(connectionStatusProvider, (prev, next) {
      if (next.value == ConnectionStatus.authenticated) {
        refresh();
      }
    });

    final sub = ref.read(gatewayClientProvider).messages.listen((msg) {
      final method = msg['method'];
      if (method == 'agent.runs_changed' || method == 'swarm.changed') {
        refresh();
      }
    });
    ref.onDispose(() => sub.cancel());

    final status = ref.read(connectionStatusProvider).value;
    if (status == ConnectionStatus.authenticated) {
      Future.microtask(refresh);
    }
    return [];
  }

  Future<void> refresh() async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('agent.activeRuns');
      final rawList = result['runs'] as List<dynamic>? ?? const [];
      state = rawList
          .whereType<Map<String, dynamic>>()
          .map(ActiveAgentRun.fromJson)
          .toList();
    } catch (_) {}
  }

  Future<void> stopRun(String sessionId) async {
    final client = ref.read(gatewayClientProvider);
    await client.call('agent.stopRun', {'sessionId': sessionId});
    await refresh();
  }
}
