// Ghost — Active Subagents & Runs View inside Agent Manager (/agents).

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants.dart';
import '../../../../engine/agent/active_run_tracker.dart';
import '../../../../providers/shell_provider.dart';
import '../../../../providers/swarm_provider.dart';
import '../../../widgets/app_styles.dart';

class ActiveSubagentsTab extends ConsumerWidget {
  const ActiveSubagentsTab({super.key, this.onBack, this.onNext});

  final VoidCallback? onBack;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    context.locale;
    final runs = ref.watch(activeRunsProvider);

    return AppSettingsPage(
      onBack: onBack,
      onNext: onNext,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 12,
          children: [
            const AppSectionHeader(
              'settings.agents.active_subagents_section',
              large: true,
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                AppActionButton(
                  label: 'swarm.nav_title',
                  icon: Icons.hub_outlined,
                  onPressed: () {
                    Navigator.of(context).maybePop();
                    ref
                        .read(shellProvider.notifier)
                        .setShowSwarmBoard(true, fullscreen: false);
                  },
                ),
                AppActionButton(
                  label: 'common.refresh',
                  icon: Icons.refresh_rounded,
                  onPressed: () =>
                      ref.read(activeRunsProvider.notifier).refresh(),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: AppConstants.settingsHeaderSpacing),
        Text(
          'settings.agents.active_subagents_desc'.tr(),
          style: const TextStyle(
            color: AppColors.textDim,
            fontSize: AppConstants.fontSizeBody,
          ),
        ),
        const SizedBox(height: AppConstants.settingsContentSpacing),
        if (runs.isEmpty)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: AppColors.surface,
              border: Border.all(color: AppColors.border),
            ),
            child: Text(
              'settings.agents.no_active_subagents'.tr(),
              style: const TextStyle(
                color: AppColors.textDim,
                fontSize: AppConstants.fontSizeBody,
              ),
            ),
          )
        else
          ...runs.map(
            (run) => Padding(
              padding: const EdgeInsets.only(
                bottom: AppConstants.settingsElementSpacing,
              ),
              child: _ActiveRunCard(
                run: run,
                onStop: run.isActive
                    ? () => ref
                        .read(activeRunsProvider.notifier)
                        .stopRun(run.sessionId)
                    : null,
              ),
            ),
          ),
      ],
    );
  }
}

class _ActiveRunCard extends StatelessWidget {
  const _ActiveRunCard({required this.run, this.onStop});

  final ActiveAgentRun run;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    final Color statusColor = switch (run.status) {
      ActiveRunStatus.running => AppColors.warning,
      ActiveRunStatus.completed => AppColors.success,
      ActiveRunStatus.failed || ActiveRunStatus.cancelled => AppColors.error,
    };

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.background,
              border: Border.all(color: AppColors.border),
            ),
            child: Text(
              run.kind.name.toUpperCase(),
              style: const TextStyle(
                color: AppColors.textMain,
                fontSize: AppConstants.fontSizeLabelTiny,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  run.label,
                  style: const TextStyle(
                    color: AppColors.textMain,
                    fontSize: AppConstants.fontSizeSubhead,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${run.agentName} · ${run.sessionId}',
                  style: const TextStyle(
                    color: AppColors.textDim,
                    fontSize: 12,
                  ),
                ),
                if (run.activity.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    run.activity,
                    style: const TextStyle(
                      color: AppColors.textDim,
                      fontSize: 12,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                run.status.name.toUpperCase(),
                style: TextStyle(
                  color: statusColor,
                  fontSize: AppConstants.fontSizeLabelTiny,
                  fontWeight: FontWeight.w900,
                ),
              ),
              if (onStop != null) ...[
                const SizedBox(height: 8),
                AppActionButton(
                  label: 'common.stop',
                  icon: Icons.stop_rounded,
                  onPressed: onStop,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
