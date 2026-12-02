// Ghost — Shared Swarm Board Screen ("The Monolith" Noir Design).

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants.dart';
import '../../../engine/swarm/swarm_models.dart';
import '../../../providers/shell_provider.dart';
import '../../../providers/swarm_provider.dart';
import '../../widgets/app_styles.dart';

class SwarmBoardScreen extends ConsumerStatefulWidget {
  const SwarmBoardScreen({super.key});

  @override
  ConsumerState<SwarmBoardScreen> createState() => _SwarmBoardScreenState();
}

class _SwarmBoardScreenState extends ConsumerState<SwarmBoardScreen> {
  final TextEditingController _steeringController = TextEditingController();

  @override
  void dispose() {
    _steeringController.dispose();
    super.dispose();
  }

  Future<void> _sendSteering(String swarmId) async {
    final text = _steeringController.text.trim();
    if (text.isEmpty) return;
    _steeringController.clear();
    await ref
        .read(swarmRunsProvider.notifier)
        .postSteeringMessage(swarmId, text);
  }

  @override
  Widget build(BuildContext context) {
    context.locale;

    final runs = ref.watch(swarmRunsProvider);
    final selectedId = ref.watch(selectedSwarmIdProvider);
    final isFullscreen = ref.watch(
      shellProvider.select((s) => s.swarmBoardFullscreen),
    );

    final SwarmRun? currentRun = runs.isEmpty
        ? null
        : runs.where((r) => r.id == selectedId).firstOrNull ??
            runs.where((r) => r.isActive).firstOrNull ??
            runs.first;

    return Container(
      color: AppColors.background,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildToolbar(currentRun, runs, isFullscreen),
          Expanded(
            child: currentRun == null
                ? _buildEmptyState()
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildRosterPane(currentRun),
                      Container(width: 1, color: AppColors.border),
                      Expanded(child: _buildBoardPane(currentRun)),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar(
    SwarmRun? currentRun,
    List<SwarmRun> runs,
    bool isFullscreen,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      decoration: const BoxDecoration(
        color: AppColors.background,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.hub_outlined, color: AppColors.primary, size: 18),
              const SizedBox(width: 10),
              Text(
                'swarm.title_board'.tr().toUpperCase(),
                style: const TextStyle(
                  color: AppColors.primary,
                  fontSize: AppConstants.fontSizeTitle,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.0,
                ),
              ),
              if (currentRun != null) ...[
                const SizedBox(width: 12),
                _StatusBadge(status: currentRun.status),
              ],
            ],
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              if (runs.length > 1 && currentRun != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.border),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: currentRun.id,
                      dropdownColor: AppColors.surface,
                      style: const TextStyle(
                        color: AppColors.textMain,
                        fontSize: AppConstants.fontSizeBody,
                      ),
                      items: runs
                          .map(
                            (r) => DropdownMenuItem(
                              value: r.id,
                              child: SizedBox(
                                width: 220,
                                child: Text(
                                  r.title,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (id) {
                        ref.read(selectedSwarmIdProvider.notifier).select(id);
                      },
                    ),
                  ),
                ),
              if (currentRun != null && currentRun.isActive)
                AppActionButton(
                  label: 'common.stop',
                  icon: Icons.stop_circle_outlined,
                  onPressed: () => ref
                      .read(swarmRunsProvider.notifier)
                      .cancelSwarm(currentRun.id),
                ),
              AppActionButton(
                label: isFullscreen
                    ? 'swarm.exit_fullscreen'
                    : 'swarm.fullscreen',
                icon: isFullscreen
                    ? Icons.fullscreen_exit_rounded
                    : Icons.fullscreen_rounded,
                onPressed: () => ref
                    .read(shellProvider.notifier)
                    .toggleSwarmBoardFullscreen(),
              ),
              AppAsyncIconButton(
                tooltip: 'common.refresh'.tr(),
                icon: const Icon(Icons.refresh_rounded, color: AppColors.textDim),
                spinnerColor: AppColors.primary,
                onPressed: () => ref.read(swarmRunsProvider.notifier).refresh(),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.hub_outlined,
              size: 48,
              color: AppColors.textDim,
            ),
            const SizedBox(height: 16),
            Text(
              'swarm.empty_title'.tr(),
              style: const TextStyle(
                color: AppColors.textMain,
                fontSize: AppConstants.fontSizeTitle,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'swarm.empty_subtitle'.tr(),
              style: const TextStyle(
                color: AppColors.textDim,
                fontSize: AppConstants.fontSizeBody,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRosterPane(SwarmRun run) {
    return Container(
      width: 310,
      color: AppColors.background,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'swarm.roster_header'.tr().toUpperCase(),
            style: const TextStyle(
              color: AppColors.textDim,
              fontSize: AppConstants.fontSizeLabelTiny,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ListView.separated(
              itemCount: run.members.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final m = run.members[index];
                return _MemberCard(member: m);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBoardPane(SwarmRun run) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
          color: AppColors.surface,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'swarm.board_header'.tr().toUpperCase(),
                style: const TextStyle(
                  color: AppColors.textDim,
                  fontSize: AppConstants.fontSizeLabelTiny,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.8,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                run.goal,
                style: const TextStyle(
                  color: AppColors.textMain,
                  fontSize: AppConstants.fontSizeSubhead,
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        Expanded(
          child: run.messages.isEmpty
              ? Center(
                  child: Text(
                    'swarm.no_messages'.tr(),
                    style: const TextStyle(
                      color: AppColors.textDim,
                      fontSize: AppConstants.fontSizeBody,
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(20),
                  itemCount: run.messages.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, index) {
                    return _BoardMessageCard(message: run.messages[index]);
                  },
                ),
        ),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _steeringController,
                  style: const TextStyle(
                    color: AppColors.textMain,
                    fontSize: AppConstants.fontSizeBody,
                  ),
                  decoration: AppInputDecoration.compact(
                    hint: 'swarm.steering_hint'.tr(),
                  ),
                  onSubmitted: (_) => _sendSteering(run.id),
                ),
              ),
              const SizedBox(width: 10),
              AppActionButton(
                label: 'swarm.send_steering',
                icon: Icons.send_rounded,
                isPrimary: true,
                onPressed: () => _sendSteering(run.id),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});
  final SwarmStatus status;

  @override
  Widget build(BuildContext context) {
    final Color accent = switch (status) {
      SwarmStatus.completed => AppColors.success,
      SwarmStatus.failed || SwarmStatus.cancelled => AppColors.error,
      SwarmStatus.planning ||
      SwarmStatus.running ||
      SwarmStatus.verifying =>
        AppColors.warning,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: accent.withValues(alpha: 0.7)),
      ),
      child: Text(
        status.name.toUpperCase(),
        style: TextStyle(
          color: accent,
          fontSize: AppConstants.fontSizeLabelTiny,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}

class _MemberCard extends StatelessWidget {
  const _MemberCard({required this.member});
  final SwarmMember member;

  @override
  Widget build(BuildContext context) {
    final Color stateColor = switch (member.state) {
      SwarmMemberState.done => AppColors.success,
      SwarmMemberState.working => AppColors.warning,
      SwarmMemberState.failed || SwarmMemberState.cancelled => AppColors.error,
      SwarmMemberState.waiting => AppColors.textDim,
    };

    final IconData roleIcon = switch (member.role) {
      SwarmMemberRole.coordinator => Icons.hub_outlined,
      SwarmMemberRole.worker => Icons.engineering_outlined,
      SwarmMemberRole.verifier => Icons.verified_user_outlined,
    };

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(roleIcon, size: 15, color: AppColors.textMain),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  member.name.toUpperCase(),
                  style: const TextStyle(
                    color: AppColors.textMain,
                    fontSize: AppConstants.fontSizeSidebarLabel,
                    fontWeight: FontWeight.w800,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: stateColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                member.state.name.toUpperCase(),
                style: TextStyle(
                  color: stateColor,
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${member.agentName} · ${member.specialty}',
            style: const TextStyle(
              color: AppColors.textDim,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (member.assignedSlice.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              member.assignedSlice,
              style: const TextStyle(
                color: AppColors.textMain,
                fontSize: 12,
                height: 1.35,
              ),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}

class _BoardMessageCard extends StatelessWidget {
  const _BoardMessageCard({required this.message});
  final SwarmBoardMessage message;

  @override
  Widget build(BuildContext context) {
    final Color kindColor = switch (message.kind) {
      SwarmMessageKind.verdict => AppColors.success,
      SwarmMessageKind.brief => Colors.lightBlueAccent,
      SwarmMessageKind.userSteering => Colors.amber,
      SwarmMessageKind.finding => AppColors.error,
      SwarmMessageKind.update || SwarmMessageKind.system => AppColors.textDim,
    };

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                message.senderName.toUpperCase(),
                style: const TextStyle(
                  color: AppColors.textMain,
                  fontSize: AppConstants.fontSizeSidebarLabel,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  border: Border.all(color: kindColor.withValues(alpha: 0.6)),
                ),
                child: Text(
                  message.kind.name.toUpperCase(),
                  style: TextStyle(
                    color: kindColor,
                    fontSize: 9,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                DateFormat('HH:mm:ss').format(message.timestamp.toLocal()),
                style: const TextStyle(
                  color: AppColors.textDim,
                  fontSize: 11,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SelectableText(
            message.content,
            style: const TextStyle(
              color: AppColors.textMain,
              fontSize: AppConstants.fontSizeBody,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}
