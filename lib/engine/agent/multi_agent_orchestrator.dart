// Ghost — Multi-Agent Orchestrator for /boost and /teamwork (Pure Dart).

import 'dart:async';
import 'package:logging/logging.dart';

import '../tasks/task.dart';
import '../tasks/task_orchestrator.dart';
import 'active_run_tracker.dart';
import 'manager.dart';

final _log = Logger('Ghost.MultiAgentOrchestrator');

/// Coordinates multi-perspective `/boost` deep reasoning and `/teamwork`
/// multi-agent Kanban project pipelines.
class MultiAgentOrchestrator {
  MultiAgentOrchestrator({
    required this.agentManager,
    this.orchestrator,
  });

  final AgentManager agentManager;
  final TaskOrchestrator? orchestrator;

  /// Runs 3 parallel read-only specialist perspectives (`/think` mode) and
  /// formats them for synthesis by the coordinator agent.
  Future<String> runBoostPerspectives({
    required String topic,
    required String parentSessionId,
    String? model,
    String? providerHint,
    String? workspaceDirOverride,
    void Function(String activity)? onActivityUpdate,
  }) async {
    final specs = <({
      String key,
      String title,
      String domain,
      String focus,
    })>[
      (
        key: 'architecture',
        title: 'Architecture & System Design',
        domain: 'coding',
        focus:
            'Evaluate structural architecture, module boundaries, existing patterns, and maintainability.',
      ),
      (
        key: 'security',
        title: 'Security, Risks & Edge Cases',
        domain: 'security',
        focus:
            'Identify failure modes, System-1/HITL security risks, race conditions, and edge cases.',
      ),
      (
        key: 'verification',
        title: 'Implementation & Verification Strategy',
        domain: 'research',
        focus:
            'Identify exact affected files, migration path, concrete test cases, and verification steps.',
      ),
    ];

    final ts = DateTime.now().millisecondsSinceEpoch;
    onActivityUpdate?.call('Boost: Running 3 specialist perspectives...');

    final outputs = await Future.wait(
      specs.map((spec) async {
        var agentId = 'default-agent';
        var agentName = agentManager.config.identity.name.trim().isNotEmpty
            ? agentManager.config.identity.name.trim()
            : 'Ghost';
        if (orchestrator != null) {
          final decision = await orchestrator!.evaluateRoutingForRequest(
            title: spec.title,
            description: topic,
            labels: [spec.domain],
          );
          agentId = decision.selectedAgentId;
          agentName = decision.selectedAgentName;
        }

        final subSessionId = 'run_boost_${ts}_${spec.key}';
        final runId = 'boost_${ts}_${spec.key}';
        agentManager.activeRunTracker.startRun(
          runId: runId,
          sessionId: subSessionId,
          agentId: agentId,
          agentName: agentName,
          kind: ActiveRunKind.boost,
          label: 'Boost (${spec.title}): $topic',
          parentSessionId: parentSessionId,
        );

        try {
          if (agentManager.sessionManager.getSession(subSessionId) == null) {
            agentManager.sessionManager.createSession(
              id: subSessionId,
              channelType: 'boost',
              peerId: spec.key,
            );
          }

          final prompt = '/think [PERSPECTIVE: ${spec.title}]\n'
              '${spec.focus}\n'
              'Provide a dense, evidence-based analysis (max 8 bullet points) for:\n$topic';

          await agentManager.sessionManager.addMessage(
            sessionId: subSessionId,
            role: 'user',
            content: prompt,
          );

          final agent = agentManager.getAgent(agentId);
          await agent.processMessage(
            sessionId: subSessionId,
            content: prompt,
            model: model,
            providerHint: providerHint,
            workspaceDirOverride: workspaceDirOverride,
            onActivityUpdate: (act) {
              agentManager.activeRunTracker.updateActivity(runId, act);
            },
          );

          final session = agentManager.sessionManager.getSession(subSessionId);
          final text = (session != null && session.history.isNotEmpty)
              ? session.history.last.content.trim()
              : '(no output)';
          agentManager.activeRunTracker.finishRun(runId);
          return '### ${spec.title} (*$agentName*)\n$text';
        } catch (e) {
          _log.warning('Boost perspective ${spec.key} failed: $e');
          agentManager.activeRunTracker.finishRun(
            runId,
            status: ActiveRunStatus.failed,
            activity: '$e',
          );
          return '### ${spec.title}\n(Perspective unavailable: $e)';
        }
      }),
    );

    return '[BOOST MULTI-AGENT PERSPECTIVES]:\n${outputs.join('\n\n')}';
  }

  /// Creates a collaborative multi-phase Kanban pipeline (`🤝`) routed across
  /// specialist agents via the Ontology Graph and kicks off Phase 1.
  Future<({List<KanbanTask> tasks, String summary})> launchTeamworkPipeline({
    required String goal,
    required String sessionId,
    String? explicitAgentId,
    bool autoExecuteFirstPhase = true,
  }) async {
    final taskManager = agentManager.taskManager;
    if (taskManager == null) {
      throw StateError('TaskManager is required for /teamwork pipelines.');
    }

    final shortGoal = goal.length > 48 ? '${goal.substring(0, 48)}...' : goal;
    final phases = <({String title, List<String> labels, String desc})>[
      (
        title: '🤝 [1/3] Analyse & Architektur: $shortGoal',
        labels: const ['research', 'coding'],
        desc:
            'Phase 1 of Teamwork project "$goal": Inspect the codebase/context, clarify interfaces, and define exact file targets and acceptance criteria.',
      ),
      (
        title: '🤝 [2/3] Implementierung: $shortGoal',
        labels: const ['coding'],
        desc:
            'Phase 2 of Teamwork project "$goal": Implement the required changes cleanly according to Phase 1 findings and GEMINI.md rules.',
      ),
      (
        title: '🤝 [3/3] Review & Verifikation: $shortGoal',
        labels: const ['coding', 'security'],
        desc:
            'Phase 3 of Teamwork project "$goal": Audit changes against GEMINI.md, run `dart analyze` and tests, and document verification results.',
      ),
    ];

    final created = <KanbanTask>[];
    String? prevTaskId;

    for (var i = 0; i < phases.length; i++) {
      final phase = phases[i];
      var task = await taskManager.createTask(
        title: phase.title,
        description: phase.desc,
        status: i == 0 ? TaskStatus.inProgress : TaskStatus.backlog,
        labels: phase.labels,
        assignedAgentId: explicitAgentId ?? KanbanTask.autoAgentId,
        assignedAgentName: explicitAgentId ?? 'Auto (Ontologie)',
        dependsOnIds: prevTaskId != null ? [prevTaskId] : const [],
        sessionId: i == 0 ? sessionId : null,
      );

      if (explicitAgentId == null && orchestrator != null) {
        await orchestrator!.routeTask(task.id, force: true);
        task = taskManager.getTask(task.id) ?? task;
      }

      created.add(task);
      prevTaskId = task.id;
    }

    // Register phase 1 in ActiveRunTracker and kick off autonomous execution if available.
    final phase1 = created.first;
    final runId = 'team_${phase1.id}';
    if (autoExecuteFirstPhase && orchestrator != null) {
      agentManager.activeRunTracker.startRun(
        runId: runId,
        sessionId: phase1.sessionId ?? 'task_${phase1.id}',
        agentId: phase1.assignedAgentId ?? 'default-agent',
        agentName: phase1.assignedAgentName ?? 'Ghost',
        kind: ActiveRunKind.teamwork,
        label: phase1.title,
        parentSessionId: sessionId,
      );
      unawaited(
        orchestrator!.executeTask(phase1).then((_) {
          agentManager.activeRunTracker.finishRun(runId);
        }).catchError((Object e) {
          agentManager.activeRunTracker.finishRun(
            runId,
            status: ActiveRunStatus.failed,
            activity: '$e',
          );
        }),
      );
    }

    final buf = StringBuffer()
      ..writeln('### 🤝 Teamwork-Projekt gestartet: $shortGoal')
      ..writeln(
          'Eine mehrstufige Kanban-Pipeline mit **${created.length} abhängigen Phasen** (`dependsOnIds`) wurde erstellt:')
      ..writeln();
    for (var i = 0; i < created.length; i++) {
      final t = created[i];
      final dep = t.dependsOnIds.isEmpty
          ? 'startet sofort (`inProgress`)'
          : 'wartet auf `${t.dependsOnIds.first}`';
      buf.writeln(
          '${i + 1}. **${t.title}** (`${t.id}`) → **${t.assignedAgentName ?? t.assignedAgentId}** · $dep');
    }
    buf
      ..writeln()
      ..writeln(
          'Sobald eine Phase auf `done` steht, startet der `TaskOrchestrator` automatisch die nächste Phase. Verfolge den Fortschritt im **Kanban Board** oder unter `/agents`.');

    return (tasks: created, summary: buf.toString().trim());
  }
}
