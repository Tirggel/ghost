// Ghost — Swarm Execution & Shared Message Board Manager (Pure Dart).

import 'dart:async';
import 'dart:convert';
import 'package:logging/logging.dart';
import 'package:uuid/uuid.dart';

import '../agent/active_run_tracker.dart';
import '../agent/manager.dart';
import '../tasks/task_orchestrator.dart';
import 'swarm_models.dart';
import 'swarm_store.dart';

final _log = Logger('Ghost.SwarmManager');
const _uuid = Uuid();

/// Coordinates parallel specialized workers and a read-only verifier on a
/// shared Swarm Board (`/swarm <task>`).
class SwarmManager {
  SwarmManager({
    required this.agentManager,
    SwarmStore? store,
    this.orchestrator,
  }) : _store = store ?? SwarmStore(stateDir: agentManager.stateDir);

  final AgentManager agentManager;
  final SwarmStore _store;
  final TaskOrchestrator? orchestrator;

  final Map<String, SwarmRun> _runs = {};
  final Set<String> _cancelledSwarmIds = {};
  final Set<String> _reportedStallKeys = {};
  Timer? _stallTimer;
  bool _initialized = false;

  /// Interval for zero-token Dart stall monitoring while swarms are active.
  Duration stallCheckInterval = const Duration(seconds: 30);

  /// Inactivity threshold before a working member is flagged as stuck.
  Duration stallThreshold = const Duration(minutes: 6);

  final _changedController = StreamController<String>.broadcast();
  final _messageController =
      StreamController<({String swarmId, SwarmBoardMessage message})>.broadcast();

  Stream<String> get onSwarmChanged => _changedController.stream;
  Stream<({String swarmId, SwarmBoardMessage message})> get onBoardMessage =>
      _messageController.stream;

  static const int maxConcurrentWorkers = 3;
  static const int maxWorkersPerSwarm = 5;

  /// Extracts unique `@name` mentions from a board message body.
  static List<String> parseMentions(String text) {
    final matches = RegExp(r'(?<![\w])@([a-zA-Z0-9_-]+)').allMatches(text);
    final seen = <String>{};
    for (final m in matches) {
      final token = m.group(1)!.toLowerCase();
      if (token.isNotEmpty) seen.add(token);
    }
    return seen.toList();
  }

  /// Detects quota/rate-limit failures in member output text.
  static bool isQuotaError(String text) {
    final lower = text.toLowerCase();
    return lower.contains('resource_exhausted') ||
        lower.contains('rate limit') ||
        lower.contains('quota') ||
        RegExp(r'\b429\b').hasMatch(lower);
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    final loaded = await _store.loadAll();
    for (final run in loaded) {
      // Any swarm left mid-run before a restart cannot resume automatically.
      if (run.isActive) {
        run.status = SwarmStatus.cancelled;
        for (final m in run.members) {
          if (m.state == SwarmMemberState.working ||
              m.state == SwarmMemberState.waiting) {
            m.state = SwarmMemberState.cancelled;
          }
        }
      }
      _runs[run.id] = run;
    }
  }

  List<SwarmRun> get runs => _runs.values.toList()
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  SwarmRun? getSwarm(String id) => _runs[id];

  SwarmRun? get activeOrLatestSwarm {
    final list = runs;
    if (list.isEmpty) return null;
    final active = list.where((r) => r.isActive).firstOrNull;
    return active ?? list.first;
  }

  void _ensureStallTimer() {
    if (_stallTimer != null) return;
    _stallTimer = Timer.periodic(stallCheckInterval, (_) {
      unawaited(checkForStalls());
    });
  }

  /// Zero-token stall monitor: scans active swarm members for silent hangs,
  /// errors, or quota blocks and surfaces them in `run.overview.attention`.
  Future<int> checkForStalls({DateTime? now}) async {
    final clock = now ?? DateTime.now();
    var alertsAdded = 0;

    for (final run in _runs.values) {
      if (!run.isActive) continue;
      final added = <SwarmAttentionItem>[];
      for (final member in run.members) {
        if (member.isAuxiliaryRole) continue;
        if (member.state == SwarmMemberState.failed) {
          final key = '${run.id}:${member.name}:failed';
          if (_reportedStallKeys.add(key)) {
            final quota = isQuotaError(member.outputSummary);
            added.add(
              SwarmAttentionItem(
                id: key,
                kind: quota
                    ? SwarmAttentionKind.quota
                    : SwarmAttentionKind.error,
                severity: 'high',
                title: quota
                    ? '${member.name} hit rate limit / quota'
                    : '${member.name} failed',
                why: member.outputSummary.length > 180
                    ? '${member.outputSummary.substring(0, 180)}…'
                    : member.outputSummary,
                memberName: member.name,
              ),
            );
          }
          continue;
        }
        if (member.state == SwarmMemberState.working &&
            member.lastHeartbeatAt != null) {
          final idle = clock.difference(member.lastHeartbeatAt!);
          if (idle >= stallThreshold) {
            final key = '${run.id}:${member.name}:stuck:${run.headSeq}';
            if (_reportedStallKeys.add(key)) {
              added.add(
                SwarmAttentionItem(
                  id: key,
                  kind: SwarmAttentionKind.stuck,
                  severity: 'med',
                  title: '${member.name} silent for ${idle.inMinutes}m',
                  why: member.lastActivity.isNotEmpty
                      ? 'Last activity: ${member.lastActivity}'
                      : 'No heartbeat update since ${member.lastHeartbeatAt!.toIso8601String()}',
                  memberName: member.name,
                  seq: run.headSeq > 0 ? run.headSeq : null,
                ),
              );
            }
          }
        }
      }

      if (added.isNotEmpty) {
        final merged = [
          ...run.overview.attention,
          ...added,
        ];
        run.overview = run.overview.copyWith(
          attention: merged,
          updatedAt: clock,
          asOfSeq: run.headSeq,
        );
        alertsAdded += added.length;
        await _persistAndEmit(run);
        final monitor = run.members
            .where((m) => m.role == SwarmMemberRole.monitor)
            .firstOrNull;
        if (monitor != null) {
          monitor.lastActivity = '${added.length} stall/error alert(s)';
          monitor.lastHeartbeatAt = clock;
        }
      }
    }
    return alertsAdded;
  }

  void _refreshOverview(SwarmRun run) {
    final workers = run.taskWorkers;
    final doneCount =
        workers.where((w) => w.state == SwarmMemberState.done).length;
    final phaseIndex = switch (run.status) {
      SwarmStatus.planning => 1,
      SwarmStatus.running => 2,
      SwarmStatus.verifying => 3,
      SwarmStatus.completed => 3,
      SwarmStatus.failed => 3,
      SwarmStatus.cancelled => 3,
    };
    final phaseLabel = switch (run.status) {
      SwarmStatus.planning => 'Planning',
      SwarmStatus.running => 'Executing ($doneCount/${workers.length})',
      SwarmStatus.verifying => 'Verifying',
      SwarmStatus.completed => 'Completed',
      SwarmStatus.failed => 'Failed',
      SwarmStatus.cancelled => 'Cancelled',
    };

    final workstreams = workers
        .map(
          (w) => SwarmWorkstream(
            id: w.id,
            title: w.specialty.isNotEmpty ? w.specialty : w.name,
            owners: [w.name],
            state: switch (w.state) {
              SwarmMemberState.waiting => 'queued',
              SwarmMemberState.working => 'active',
              SwarmMemberState.done => 'done',
              SwarmMemberState.failed => 'failed',
              SwarmMemberState.cancelled => 'blocked',
            },
            note: w.lastActivity.isNotEmpty
                ? w.lastActivity
                : (w.assignedSlice.length > 100
                    ? '${w.assignedSlice.substring(0, 100)}…'
                    : w.assignedSlice),
          ),
        )
        .toList();

    final milestones = <String>[];
    for (final w in workers) {
      if (w.state == SwarmMemberState.done) {
        milestones.add('${w.name} completed (${w.specialty})');
      }
    }
    final verifier = run.members
        .where((m) => m.role == SwarmMemberRole.verifier)
        .firstOrNull;
    if (verifier != null && verifier.state == SwarmMemberState.done) {
      milestones.add('Verifier verdict posted');
    }

    final risks = <String>[];
    for (final w in workers) {
      if (w.state == SwarmMemberState.failed) {
        risks.add('${w.name}: ${w.outputSummary}');
      }
    }

    final lastSteering = run.messages
        .where((m) => m.kind == SwarmMessageKind.userSteering)
        .lastOrNull;

    final narrator = run.members
        .where((m) => m.role == SwarmMemberRole.narrator)
        .firstOrNull;
    if (narrator != null) {
      narrator.lastReadSeq = run.headSeq;
      narrator.lastHeartbeatAt = DateTime.now();
      narrator.lastActivity = 'Synced @ seq ${run.headSeq}';
    }

    run.overview = run.overview.copyWith(
      headline: run.overview.headline.isNotEmpty
          ? run.overview.headline
          : run.title,
      phaseLabel: phaseLabel,
      phaseIndex: phaseIndex,
      phaseTotal: 3,
      asOfSeq: run.headSeq,
      updatedAt: DateTime.now(),
      workstreams: workstreams,
      milestones: milestones,
      risks: risks,
      feedbackAckText: lastSteering != null
          ? 'Noted steering: ${lastSteering.content}'
          : run.overview.feedbackAckText,
      feedbackAckSeq: lastSteering?.seq ?? run.overview.feedbackAckSeq,
    );
  }

  Future<void> _persistAndEmit(SwarmRun run) async {
    run.updatedAt = DateTime.now();
    _refreshOverview(run);
    await _store.saveAll(runs);
    if (!_changedController.isClosed) {
      _changedController.add(run.id);
    }
  }

  Future<SwarmBoardMessage> _postBoardMessage(
    SwarmRun run, {
    required String senderName,
    required SwarmMemberRole senderRole,
    required String content,
    required SwarmMessageKind kind,
    String channel = 'general',
    List<String> mentions = const [],
  }) async {
    final autoMentions = parseMentions(content);
    final mergedMentions = <String>{
      ...mentions.map((e) => e.toLowerCase()),
      ...autoMentions,
    }.toList();
    final nextSeq = run.headSeq + 1;
    final msg = SwarmBoardMessage(
      id: _uuid.v4(),
      senderName: senderName,
      senderRole: senderRole,
      content: content.trim(),
      kind: kind,
      timestamp: DateTime.now(),
      mentions: mergedMentions,
      channel: channel.trim().isEmpty ? 'general' : channel.trim(),
      seq: nextSeq,
    );
    run.messages.add(msg);
    for (final m in run.members) {
      if (m.name == senderName) {
        m.lastReadSeq = nextSeq;
        m.lastHeartbeatAt = DateTime.now();
      }
    }
    await _persistAndEmit(run);
    if (!_messageController.isClosed) {
      _messageController.add((swarmId: run.id, message: msg));
    }
    return msg;
  }

  /// Public API for agent `swarm_post` tool.
  Future<SwarmBoardMessage?> postMemberMessage(
    String swarmId, {
    required String senderName,
    required String content,
    String channel = 'general',
    SwarmMessageKind kind = SwarmMessageKind.update,
  }) async {
    final run = _runs[swarmId];
    if (run == null || content.trim().isEmpty) return null;
    final member = run.members
        .where((m) => m.name.toLowerCase() == senderName.toLowerCase())
        .firstOrNull;
    return _postBoardMessage(
      run,
      senderName: senderName,
      senderRole: member?.role ?? SwarmMemberRole.worker,
      content: content,
      kind: kind,
      channel: channel,
    );
  }

  /// Public API for agent `swarm_read` tool.
  Map<String, dynamic>? readBoardSnapshot(
    String swarmId, {
    int sinceSeq = 0,
    String? channel,
  }) {
    final run = _runs[swarmId];
    if (run == null) return null;
    final filtered = run.messages
        .where((m) => m.seq > sinceSeq)
        .where((m) => channel == null || m.channel == channel)
        .map((m) => m.toJson())
        .toList();
    return {
      'swarmId': run.id,
      'title': run.title,
      'status': run.status.name,
      'headSeq': run.headSeq,
      'channels': run.channels,
      'members': run.members.map((m) => m.toJson()).toList(),
      'messages': filtered,
    };
  }

  /// Public API for agent `swarm_set_title` tool.
  Future<bool> setSwarmTitle(String swarmId, String title) async {
    final run = _runs[swarmId];
    if (run == null || title.trim().isEmpty) return false;
    run.title = title.trim();
    await _persistAndEmit(run);
    return true;
  }

  /// Public API for agent `swarm_add_worker` tool.
  Future<SwarmMember?> addDynamicWorker(
    String swarmId, {
    required String specialty,
    required String slice,
    String domain = 'coding',
  }) async {
    final run = _runs[swarmId];
    if (run == null) return null;
    if (run.taskWorkers.length >= maxWorkersPerSwarm) return null;

    final nextIndex = run.taskWorkers.length + 1;
    final memberName = 'worker-$nextIndex';
    final coordinatorName = agentManager.config.identity.name.trim().isNotEmpty
        ? agentManager.config.identity.name.trim()
        : 'Ghost';
    var assignedAgentId = 'default-agent';
    var assignedAgentName = coordinatorName;
    if (orchestrator != null) {
      final decision = await orchestrator!.evaluateRoutingForRequest(
        title: specialty,
        description: slice,
        labels: domain.isNotEmpty ? [domain] : const [],
      );
      assignedAgentId = decision.selectedAgentId;
      assignedAgentName = decision.selectedAgentName;
    }

    final worker = SwarmMember(
      id: memberName,
      name: memberName,
      role: SwarmMemberRole.worker,
      agentId: assignedAgentId,
      agentName: assignedAgentName,
      specialty: specialty,
      assignedSlice: slice,
      state: SwarmMemberState.waiting,
      sessionId: 'swarm_${swarmId}_$memberName',
      lastHeartbeatAt: DateTime.now(),
    );
    run.members.add(worker);
    await _postBoardMessage(
      run,
      senderName: 'coordinator',
      senderRole: SwarmMemberRole.coordinator,
      content: '@$memberName ($assignedAgentName — $specialty): $slice',
      kind: SwarmMessageKind.brief,
      mentions: [memberName],
    );
    return worker;
  }

  /// Posts a live steering message from the user onto the Swarm Board.
  Future<SwarmBoardMessage?> postUserSteering(
    String swarmId,
    String content,
  ) async {
    final run = _runs[swarmId];
    if (run == null || content.trim().isEmpty) return null;
    return _postBoardMessage(
      run,
      senderName: 'User',
      senderRole: SwarmMemberRole.coordinator,
      content: content.trim(),
      kind: SwarmMessageKind.userSteering,
    );
  }

  /// Cancels an active Swarm and stops all running worker/verifier sessions.
  Future<bool> cancelSwarm(String swarmId) async {
    final run = _runs[swarmId];
    if (run == null) return false;
    _cancelledSwarmIds.add(swarmId);

    for (final member in run.members) {
      if (member.sessionId.isNotEmpty) {
        agentManager.stopSessionRun(member.sessionId);
      }
      if (member.state == SwarmMemberState.working ||
          member.state == SwarmMemberState.waiting) {
        member.state = SwarmMemberState.cancelled;
      }
    }
    run.status = SwarmStatus.cancelled;
    await _postBoardMessage(
      run,
      senderName: 'system',
      senderRole: SwarmMemberRole.coordinator,
      content: 'Swarm cancelled by user.',
      kind: SwarmMessageKind.system,
    );
    return true;
  }

  /// Launches a full Swarm run: Coordinator planning -> parallel Workers -> Read-Only Verifier.
  Future<SwarmRun> startSwarm({
    required String goal,
    required String coordinatorSessionId,
    String? model,
    String? providerHint,
    String? workspaceDirOverride,
    void Function(String activity)? onActivityUpdate,
  }) async {
    await initialize();
    final swarmId = 'sw_${DateTime.now().millisecondsSinceEpoch}';
    final cleanGoal = goal.trim().isEmpty ? 'Swarm Collaboration' : goal.trim();
    final shortTitle = cleanGoal.length > 64
        ? '${cleanGoal.substring(0, 64)}...'
        : cleanGoal;

    final coordinatorName = agentManager.config.identity.name.trim().isNotEmpty
        ? agentManager.config.identity.name.trim()
        : 'Ghost';

    final run = SwarmRun(
      id: swarmId,
      title: shortTitle,
      goal: cleanGoal,
      coordinatorSessionId: coordinatorSessionId,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      status: SwarmStatus.planning,
      members: [
        SwarmMember(
          id: 'coordinator',
          name: 'coordinator',
          role: SwarmMemberRole.coordinator,
          agentId: 'default-agent',
          agentName: coordinatorName,
          specialty: 'Planning & Synthesis',
          assignedSlice: cleanGoal,
          state: SwarmMemberState.working,
          sessionId: coordinatorSessionId,
        ),
      ],
    );
    _runs[swarmId] = run;
    _ensureStallTimer();
    await _persistAndEmit(run);

    try {
      onActivityUpdate?.call('Swarm: Coordinator decomposing goal...');
      final slices = await _decomposeGoal(
        swarmId: swarmId,
        goal: cleanGoal,
        model: model,
        providerHint: providerHint,
        workspaceDirOverride: workspaceDirOverride,
      );

      if (_cancelledSwarmIds.contains(swarmId)) {
        return run;
      }

      // Register workers + verifier
      for (var i = 0; i < slices.length; i++) {
        final slice = slices[i];
        final memberName = 'worker-${i + 1}';
        var assignedAgentId = 'default-agent';
        var assignedAgentName = coordinatorName;

        if (orchestrator != null) {
          final decision = await orchestrator!.evaluateRoutingForRequest(
            title: slice.specialty,
            description: slice.slice,
            labels: slice.domain.isNotEmpty ? [slice.domain] : const [],
          );
          assignedAgentId = decision.selectedAgentId;
          assignedAgentName = decision.selectedAgentName;
        }

        final workerSessionId = 'swarm_${swarmId}_$memberName';
        run.members.add(
          SwarmMember(
            id: memberName,
            name: memberName,
            role: SwarmMemberRole.worker,
            agentId: assignedAgentId,
            agentName: assignedAgentName,
            specialty: slice.specialty,
            assignedSlice: slice.slice,
            state: SwarmMemberState.waiting,
            sessionId: workerSessionId,
          ),
        );

        await _postBoardMessage(
          run,
          senderName: 'coordinator',
          senderRole: SwarmMemberRole.coordinator,
          content:
              '@$memberName ($assignedAgentName — ${slice.specialty}): ${slice.slice}',
          kind: SwarmMessageKind.brief,
          mentions: [memberName],
        );
      }

      // Add dedicated read-only verifier
      var verifierAgentId = 'default-agent';
      var verifierAgentName = coordinatorName;
      if (orchestrator != null) {
        final vDecision = await orchestrator!.evaluateRoutingForRequest(
          title: 'Code & Architecture Verification Audit',
          description: cleanGoal,
          labels: const ['coding', 'security'],
        );
        verifierAgentId = vDecision.selectedAgentId;
        verifierAgentName = vDecision.selectedAgentName;
      }
      final verifierSessionId = 'swarm_${swarmId}_verifier';
      run.members.add(
        SwarmMember(
          id: 'verifier',
          name: 'verifier',
          role: SwarmMemberRole.verifier,
          agentId: verifierAgentId,
          agentName: verifierAgentName,
          specialty: 'Read-Only Quality & GEMINI.md Verifier',
          assignedSlice: 'Audit all worker outputs against goal & GEMINI.md',
          state: SwarmMemberState.waiting,
          sessionId: verifierSessionId,
          lastHeartbeatAt: DateTime.now(),
        ),
      );
      run.members.add(
        SwarmMember(
          id: 'monitor',
          name: 'monitor',
          role: SwarmMemberRole.monitor,
          agentId: 'system-timer',
          agentName: 'Stall Monitor',
          specialty: 'Zero-Token Hang & Quota Detector',
          assignedSlice: 'Monitor heartbeats, failures, and quota blocks',
          state: SwarmMemberState.working,
          lastActivity: 'Watching heartbeats',
          lastHeartbeatAt: DateTime.now(),
        ),
      );
      run.members.add(
        SwarmMember(
          id: 'narrator',
          name: 'narrator',
          role: SwarmMemberRole.narrator,
          agentId: 'system-narrator',
          agentName: 'Overview Narrator',
          specialty: 'Structured Overview & Workstream Tracker',
          assignedSlice: 'Keep SwarmOverview headline/workstreams current',
          state: SwarmMemberState.working,
          lastActivity: 'Synced @ seq ${run.headSeq}',
          lastHeartbeatAt: DateTime.now(),
        ),
      );

      run.status = SwarmStatus.running;
      await _persistAndEmit(run);

      // Phase 2: Run workers with bounded concurrency
      final workers =
          run.members.where((m) => m.role == SwarmMemberRole.worker).toList();
      for (var i = 0; i < workers.length; i += maxConcurrentWorkers) {
        if (_cancelledSwarmIds.contains(swarmId)) return run;
        final batch = workers.skip(i).take(maxConcurrentWorkers).toList();
        onActivityUpdate?.call(
          'Swarm: Running ${batch.map((w) => w.name).join(", ")}...',
        );
        await Future.wait(
          batch.map(
            (w) => _executeWorker(
              run,
              w,
              model: model,
              providerHint: providerHint,
              workspaceDirOverride: workspaceDirOverride,
            ),
          ),
        );
      }

      if (_cancelledSwarmIds.contains(swarmId)) {
        return run;
      }

      // Phase 3: Read-Only Verifier
      run.status = SwarmStatus.verifying;
      await _persistAndEmit(run);
      onActivityUpdate?.call('Swarm: Verifier auditing worker outputs...');

      final verifier = run.members.firstWhere(
        (m) => m.role == SwarmMemberRole.verifier,
      );
      await _executeVerifier(
        run,
        verifier,
        model: model,
        providerHint: providerHint,
        workspaceDirOverride: workspaceDirOverride,
      );

      if (_cancelledSwarmIds.contains(swarmId)) {
        return run;
      }

      final coord = run.members.firstWhere(
        (m) => m.role == SwarmMemberRole.coordinator,
      );
      coord.state = SwarmMemberState.done;
      for (final aux in run.members.where((m) => m.isAuxiliaryRole)) {
        aux.state = SwarmMemberState.done;
        aux.lastHeartbeatAt = DateTime.now();
      }
      final anyWorkerFailed =
          workers.every((w) => w.state == SwarmMemberState.failed);
      run.status = anyWorkerFailed ? SwarmStatus.failed : SwarmStatus.completed;
      run.finalSummary = _formatFinalSummary(run, workers, verifier);
      await _persistAndEmit(run);
      onActivityUpdate?.call('');
      return run;
    } catch (e) {
      _log.severe('Swarm $swarmId failed: $e');
      if (!_cancelledSwarmIds.contains(swarmId)) {
        run.status = SwarmStatus.failed;
        run.finalSummary = 'Swarm execution failed: $e';
        await _postBoardMessage(
          run,
          senderName: 'system',
          senderRole: SwarmMemberRole.coordinator,
          content: 'Swarm failed: $e',
          kind: SwarmMessageKind.system,
        );
      }
      return run;
    }
  }

  Future<List<({String specialty, String domain, String slice})>> _decomposeGoal({
    required String swarmId,
    required String goal,
    String? model,
    String? providerHint,
    String? workspaceDirOverride,
  }) async {
    final planSessionId = 'swarm_${swarmId}_decompose';
    final runKey = 'swarm_plan_$swarmId';
    agentManager.activeRunTracker.startRun(
      runId: runKey,
      sessionId: planSessionId,
      agentId: 'default-agent',
      agentName: 'Swarm Coordinator',
      kind: ActiveRunKind.swarm,
      label: 'Plan: $goal',
      swarmId: swarmId,
    );

    try {
      if (agentManager.sessionManager.getSession(planSessionId) == null) {
        agentManager.sessionManager.createSession(
          id: planSessionId,
          channelType: 'swarm',
          peerId: 'coordinator',
        );
      }
      final prompt = '/think Decompose the following Swarm goal into 1 to $maxWorkersPerSwarm '
          'independent, non-overlapping worker slices. Use EXACTLY 1 worker when the task is small, sequential, or tightly coupled; '
          'use 2+ ONLY for genuinely parallel independent slices. Return ONLY valid JSON matching:\n'
          '{"workers":[{"specialty":"short role","domain":"coding|research|design|security|system|finance","slice":"concrete ownership & done criteria"}]}\n\n'
          'Goal:\n$goal';

      await agentManager.sessionManager.addMessage(
        sessionId: planSessionId,
        role: 'user',
        content: prompt,
      );

      final agent = agentManager.getAgent('default-agent');
      await agent.processMessage(
        sessionId: planSessionId,
        content: prompt,
        model: model,
        providerHint: providerHint,
        workspaceDirOverride: workspaceDirOverride,
      );

      final session = agentManager.sessionManager.getSession(planSessionId);
      final raw = (session != null && session.history.isNotEmpty)
          ? session.history.last.content
          : '';
      final parsed = _parseWorkerSlicesJson(raw, goal);
      agentManager.activeRunTracker.finishRun(runKey);
      return parsed;
    } catch (e) {
      _log.warning('Swarm goal decomposition fell back to default slices: $e');
      agentManager.activeRunTracker.finishRun(
        runKey,
        status: ActiveRunStatus.failed,
        activity: '$e',
      );
      return _fallbackSlices(goal);
    }
  }

  List<({String specialty, String domain, String slice})> _parseWorkerSlicesJson(
    String raw,
    String goal,
  ) {
    try {
      final jsonMatch = RegExp(r'\{[\s\S]*\}').firstMatch(raw);
      if (jsonMatch == null) return _fallbackSlices(goal);
      final decoded = jsonDecode(jsonMatch.group(0)!);
      if (decoded is! Map<String, dynamic>) return _fallbackSlices(goal);
      final rawWorkers = decoded['workers'];
      if (rawWorkers is! List || rawWorkers.isEmpty) {
        return _fallbackSlices(goal);
      }
      final slices = <({String specialty, String domain, String slice})>[];
      for (final item in rawWorkers.take(maxWorkersPerSwarm)) {
        if (item is! Map) continue;
        final specialty = (item['specialty']?.toString() ?? '').trim();
        final domain = (item['domain']?.toString() ?? 'coding').trim();
        final slice = (item['slice']?.toString() ?? '').trim();
        if (slice.isEmpty) continue;
        slices.add((
          specialty: specialty.isNotEmpty ? specialty : 'Specialist',
          domain: domain,
          slice: slice,
        ));
      }
      return slices.isNotEmpty ? slices : _fallbackSlices(goal);
    } catch (_) {
      return _fallbackSlices(goal);
    }
  }

  List<({String specialty, String domain, String slice})> _fallbackSlices(
    String goal,
  ) {
    final trimmed = goal.trim();
    final isFocused = trimmed.length < 110 &&
        !RegExp(r'\b(and|und|parallel|multiple|mehrere)\b', caseSensitive: false)
            .hasMatch(trimmed);
    if (isFocused) {
      return [
        (
          specialty: 'Focused Execution',
          domain: 'coding',
          slice: 'Own discovery, implementation, and verification for: $goal',
        ),
      ];
    }
    return [
      (
        specialty: 'Architecture & Analysis',
        domain: 'research',
        slice:
            'Inspect relevant codebase/context and produce core implementation or analysis for: $goal',
      ),
      (
        specialty: 'Implementation & Edge Cases',
        domain: 'coding',
        slice:
            'Cover integration details, edge cases, and verification strategy for: $goal',
      ),
    ];
  }

  Future<void> _executeWorker(
    SwarmRun run,
    SwarmMember worker, {
    String? model,
    String? providerHint,
    String? workspaceDirOverride,
  }) async {
    if (_cancelledSwarmIds.contains(run.id)) {
      worker.state = SwarmMemberState.cancelled;
      return;
    }

    worker.state = SwarmMemberState.working;
    worker.lastHeartbeatAt = DateTime.now();
    worker.lastActivity = 'Starting slice...';
    await _persistAndEmit(run);

    final runKey = 'swarm_${run.id}_${worker.name}';
    agentManager.activeRunTracker.startRun(
      runId: runKey,
      sessionId: worker.sessionId,
      agentId: worker.agentId,
      agentName: worker.agentName,
      kind: ActiveRunKind.swarm,
      label: '${worker.name}: ${worker.specialty}',
      parentSessionId: run.coordinatorSessionId,
      swarmId: run.id,
    );

    try {
      if (agentManager.sessionManager.getSession(worker.sessionId) == null) {
        agentManager.sessionManager.createSession(
          id: worker.sessionId,
          channelType: 'swarm',
          peerId: worker.name,
        );
      }

      final steeringNotes = run.messages
          .where((m) => m.kind == SwarmMessageKind.userSteering)
          .map((m) => '- User steering: ${m.content}')
          .join('\n');

      final workerPrompt = 'You are `${worker.name}` (${worker.specialty}) on a Ghost Swarm Board.\n'
          'Overall Swarm Goal: ${run.goal}\n'
          'Your Assigned Slice (stay strictly within your ownership): ${worker.assignedSlice}\n'
          '${steeringNotes.isNotEmpty ? "User Steering Notes:\n$steeringNotes\n" : ""}'
          'Complete your slice thoroughly using your tools and provide a concise, verifiable report of findings or changes.';

      await agentManager.sessionManager.addMessage(
        sessionId: worker.sessionId,
        role: 'user',
        content: workerPrompt,
      );

      final agent = agentManager.getAgent(worker.agentId);
      await agent.processMessage(
        sessionId: worker.sessionId,
        content: workerPrompt,
        model: model,
        providerHint: providerHint,
        workspaceDirOverride: workspaceDirOverride,
        onActivityUpdate: (act) {
          worker.lastHeartbeatAt = DateTime.now();
          worker.lastActivity = act;
          agentManager.activeRunTracker.updateActivity(runKey, act);
        },
      );

      if (_cancelledSwarmIds.contains(run.id)) {
        worker.state = SwarmMemberState.cancelled;
        agentManager.activeRunTracker.finishRun(
          runKey,
          status: ActiveRunStatus.cancelled,
        );
        return;
      }

      final session = agentManager.sessionManager.getSession(worker.sessionId);
      final output = (session != null && session.history.isNotEmpty)
          ? session.history.last.content.trim()
          : '(no output)';

      worker.state = SwarmMemberState.done;
      worker.lastHeartbeatAt = DateTime.now();
      worker.lastActivity = 'Done';
      worker.outputSummary =
          output.length > 1500 ? '${output.substring(0, 1500)}...' : output;
      agentManager.activeRunTracker.finishRun(runKey);

      await _postBoardMessage(
        run,
        senderName: worker.name,
        senderRole: SwarmMemberRole.worker,
        content: worker.outputSummary,
        kind: SwarmMessageKind.update,
        mentions: ['coordinator', 'verifier'],
      );
    } catch (e) {
      worker.state = SwarmMemberState.failed;
      worker.lastHeartbeatAt = DateTime.now();
      worker.lastActivity = 'Failed';
      worker.outputSummary = 'Error: $e';
      agentManager.activeRunTracker.finishRun(
        runKey,
        status: ActiveRunStatus.failed,
        activity: '$e',
      );
      await _postBoardMessage(
        run,
        senderName: worker.name,
        senderRole: SwarmMemberRole.worker,
        content: 'Failed: $e',
        kind: SwarmMessageKind.finding,
      );
    }
  }

  Future<void> _executeVerifier(
    SwarmRun run,
    SwarmMember verifier, {
    String? model,
    String? providerHint,
    String? workspaceDirOverride,
  }) async {
    if (_cancelledSwarmIds.contains(run.id)) {
      verifier.state = SwarmMemberState.cancelled;
      return;
    }

    verifier.state = SwarmMemberState.working;
    await _persistAndEmit(run);

    final runKey = 'swarm_${run.id}_verifier';
    agentManager.activeRunTracker.startRun(
      runId: runKey,
      sessionId: verifier.sessionId,
      agentId: verifier.agentId,
      agentName: verifier.agentName,
      kind: ActiveRunKind.swarm,
      label: 'Verifier: ${run.title}',
      parentSessionId: run.coordinatorSessionId,
      swarmId: run.id,
    );

    try {
      if (agentManager.sessionManager.getSession(verifier.sessionId) == null) {
        agentManager.sessionManager.createSession(
          id: verifier.sessionId,
          channelType: 'swarm',
          peerId: 'verifier',
        );
      }

      final workerReports = run.members
          .where((m) => m.role == SwarmMemberRole.worker)
          .map((w) => '### ${w.name} (${w.specialty} — ${w.state.name})\n${w.outputSummary}')
          .join('\n\n');

      // Use `/review` prefix so Agent runtime enforces strict read-only policy on the verifier!
      final verifierPrompt = '/review Audit the following Swarm worker outputs against the goal "${run.goal}" and GEMINI.md rules. '
          'Start with a clear Verdict (`PASS` or `CHANGES_REQUESTED`), then list Blocker, Warnings, and Tips.\n\n'
          '$workerReports';

      await agentManager.sessionManager.addMessage(
        sessionId: verifier.sessionId,
        role: 'user',
        content: verifierPrompt,
      );

      final agent = agentManager.getAgent(verifier.agentId);
      await agent.processMessage(
        sessionId: verifier.sessionId,
        content: verifierPrompt,
        model: model,
        providerHint: providerHint,
        workspaceDirOverride: workspaceDirOverride,
        onActivityUpdate: (act) {
          verifier.lastHeartbeatAt = DateTime.now();
          verifier.lastActivity = act;
          agentManager.activeRunTracker.updateActivity(runKey, act);
        },
      );

      final session =
          agentManager.sessionManager.getSession(verifier.sessionId);
      final verdict = (session != null && session.history.isNotEmpty)
          ? session.history.last.content.trim()
          : 'PASS';

      verifier.state = SwarmMemberState.done;
      verifier.outputSummary = verdict;
      agentManager.activeRunTracker.finishRun(runKey);

      await _postBoardMessage(
        run,
        senderName: 'verifier',
        senderRole: SwarmMemberRole.verifier,
        content: verdict,
        kind: SwarmMessageKind.verdict,
        channel: 'verification',
        mentions: ['coordinator'],
      );
    } catch (e) {
      verifier.state = SwarmMemberState.failed;
      verifier.outputSummary = 'Verifier error: $e';
      agentManager.activeRunTracker.finishRun(
        runKey,
        status: ActiveRunStatus.failed,
        activity: '$e',
      );
      await _postBoardMessage(
        run,
        senderName: 'verifier',
        senderRole: SwarmMemberRole.verifier,
        content: 'Verifier error: $e',
        kind: SwarmMessageKind.verdict,
      );
    }
  }

  String _formatFinalSummary(
    SwarmRun run,
    List<SwarmMember> workers,
    SwarmMember verifier,
  ) {
    final buf = StringBuffer()
      ..writeln('### 🐝 Swarm Board Summary — ${run.title}')
      ..writeln(
          '**Swarm ID:** `${run.id}` · **Status:** `${run.status.name}` · Open via `/swarm board` or `Alt + S`')
      ..writeln()
      ..writeln('#### Worker Results');
    for (final w in workers) {
      buf.writeln(
          '- **`${w.name}`** (*${w.agentName}* · ${w.specialty} · `${w.state.name}`):\n  ${w.outputSummary}');
    }
    buf
      ..writeln()
      ..writeln('#### Verifier Verdict (*${verifier.agentName}*)')
      ..writeln(verifier.outputSummary);
    return buf.toString().trim();
  }

  void dispose() {
    _stallTimer?.cancel();
    _stallTimer = null;
    _changedController.close();
    _messageController.close();
  }
}
