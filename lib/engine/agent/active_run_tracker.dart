// Ghost — Active Agent & Subagent Run Tracker (Pure Dart, no Flutter/dart:ui).

import 'dart:async';

/// Kind of active execution tracked for the `/agents` manager view.
enum ActiveRunKind {
  chat,
  subagent,
  boost,
  swarm,
  teamwork,
  browser,
  cron,
}

/// Lifecycle state of an active run.
enum ActiveRunStatus {
  running,
  completed,
  failed,
  cancelled,
}

/// Snapshot of a single agent/subagent execution.
class ActiveAgentRun {
  ActiveAgentRun({
    required this.runId,
    required this.sessionId,
    required this.agentId,
    required this.agentName,
    required this.kind,
    required this.label,
    required this.startedAt,
    this.parentSessionId,
    this.swarmId,
    this.status = ActiveRunStatus.running,
    this.activity = '',
    this.endedAt,
  });

  final String runId;
  final String sessionId;
  final String agentId;
  final String agentName;
  final ActiveRunKind kind;
  final String label;
  final DateTime startedAt;
  final String? parentSessionId;
  final String? swarmId;
  ActiveRunStatus status;
  String activity;
  DateTime? endedAt;

  bool get isActive => status == ActiveRunStatus.running;

  Map<String, dynamic> toJson() => {
        'runId': runId,
        'sessionId': sessionId,
        'agentId': agentId,
        'agentName': agentName,
        'kind': kind.name,
        'label': label,
        'startedAt': startedAt.toIso8601String(),
        if (parentSessionId != null) 'parentSessionId': parentSessionId,
        if (swarmId != null) 'swarmId': swarmId,
        'status': status.name,
        'activity': activity,
        if (endedAt != null) 'endedAt': endedAt!.toIso8601String(),
      };

  factory ActiveAgentRun.fromJson(Map<String, dynamic> json) {
    return ActiveAgentRun(
      runId: json['runId'] as String? ?? '',
      sessionId: json['sessionId'] as String? ?? '',
      agentId: json['agentId'] as String? ?? 'default-agent',
      agentName: json['agentName'] as String? ?? 'Ghost',
      kind: ActiveRunKind.values.firstWhere(
        (k) => k.name == json['kind'],
        orElse: () => ActiveRunKind.subagent,
      ),
      label: json['label'] as String? ?? '',
      startedAt: DateTime.tryParse(json['startedAt'] as String? ?? '') ??
          DateTime.now(),
      parentSessionId: json['parentSessionId'] as String?,
      swarmId: json['swarmId'] as String?,
      status: ActiveRunStatus.values.firstWhere(
        (s) => s.name == json['status'],
        orElse: () => ActiveRunStatus.running,
      ),
      activity: json['activity'] as String? ?? '',
      endedAt: DateTime.tryParse(json['endedAt'] as String? ?? ''),
    );
  }
}

/// Tracks active and recently finished agent/subagent runs across the engine.
class ActiveRunTracker {
  final Map<String, ActiveAgentRun> _runs = {};
  final _changedController = StreamController<void>.broadcast();

  static const int _maxHistory = 30;

  Stream<void> get onChanged => _changedController.stream;

  void _emit() {
    if (!_changedController.isClosed) {
      _changedController.add(null);
    }
  }

  /// Registers a new running execution.
  ActiveAgentRun startRun({
    required String runId,
    required String sessionId,
    required String agentId,
    required String agentName,
    required ActiveRunKind kind,
    required String label,
    String? parentSessionId,
    String? swarmId,
  }) {
    final run = ActiveAgentRun(
      runId: runId,
      sessionId: sessionId,
      agentId: agentId,
      agentName: agentName,
      kind: kind,
      label: label,
      startedAt: DateTime.now(),
      parentSessionId: parentSessionId,
      swarmId: swarmId,
    );
    _runs[runId] = run;
    _pruneHistory();
    _emit();
    return run;
  }

  void updateActivity(String runId, String activity) {
    final run = _runs[runId];
    if (run == null || !run.isActive) return;
    run.activity = activity;
    _emit();
  }

  void finishRun(
    String runId, {
    ActiveRunStatus status = ActiveRunStatus.completed,
    String? activity,
  }) {
    final run = _runs[runId];
    if (run == null) return;
    if (run.status == ActiveRunStatus.cancelled &&
        status != ActiveRunStatus.cancelled) {
      return;
    }
    run.status = status;
    run.endedAt = DateTime.now();
    if (activity != null) {
      run.activity = activity;
    }
    _pruneHistory();
    _emit();
  }

  void markCancelledBySession(String sessionId) {
    var changed = false;
    for (final run in _runs.values) {
      if (run.sessionId == sessionId && run.isActive) {
        run.status = ActiveRunStatus.cancelled;
        run.endedAt = DateTime.now();
        run.activity = 'Cancelled';
        changed = true;
      }
    }
    if (changed) _emit();
  }

  ActiveAgentRun? getRun(String runId) => _runs[runId];

  List<ActiveAgentRun> get activeRuns =>
      _runs.values.where((r) => r.isActive).toList()
        ..sort((a, b) => b.startedAt.compareTo(a.startedAt));

  List<ActiveAgentRun> get allRuns => _runs.values.toList()
    ..sort((a, b) => b.startedAt.compareTo(a.startedAt));

  void _pruneHistory() {
    final finished = _runs.values.where((r) => !r.isActive).toList()
      ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
    if (finished.length > _maxHistory) {
      for (final old in finished.skip(_maxHistory)) {
        _runs.remove(old.runId);
      }
    }
  }

  void dispose() {
    _changedController.close();
  }
}
