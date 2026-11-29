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
  bool _initialized = false;

  final _changedController = StreamController<String>.broadcast();
  final _messageController =
      StreamController<({String swarmId, SwarmBoardMessage message})>.broadcast();

  Stream<String> get onSwarmChanged => _changedController.stream;
  Stream<({String swarmId, SwarmBoardMessage message})> get onBoardMessage =>
      _messageController.stream;

  static const int maxConcurrentWorkers = 3;
  static const int maxWorkersPerSwarm = 4;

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

  Future<void> _persistAndEmit(SwarmRun run) async {
    run.updatedAt = DateTime.now();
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
    List<String> mentions = const [],
  }) async {
    final msg = SwarmBoardMessage(
      id: _uuid.v4(),
      senderName: senderName,
      senderRole: senderRole,
      content: content.trim(),
      kind: kind,
      timestamp: DateTime.now(),
      mentions: mentions,
    );
    run.messages.add(msg);
    await _persistAndEmit(run);
    if (!_messageController.isClosed) {
      _messageController.add((swarmId: run.id, message: msg));
    }
    return msg;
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
      final prompt = '/think Decompose the following Swarm goal into 2 to $maxWorkersPerSwarm '
          'independent, non-overlapping worker slices. Return ONLY valid JSON matching:\n'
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
    _changedController.close();
    _messageController.close();
  }
}
