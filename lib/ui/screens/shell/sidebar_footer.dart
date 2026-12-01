import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_localization/easy_localization.dart';
import '../../../core/constants.dart';
import '../../../providers/email_provider.dart';
import '../../../providers/gateway_provider.dart';
import '../../../providers/shell_provider.dart';
import '../../../providers/swarm_provider.dart';
import '../../widgets/avatar_widget.dart';
import '../../widgets/settings_side_nav_tile.dart';

class SidebarFooter extends ConsumerWidget {
  const SidebarFooter({
    super.key,
    required this.onShowSettings,
  });
  final VoidCallback onShowSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(configProvider);
    final identity = config.identity;
    final name = identity.name.trim().isNotEmpty ? identity.name.trim() : 'Ghost';
    final avatarPath = identity.avatar;
    final emoji = identity.emoji ?? '🫥';
    final showKanban = ref.watch(shellProvider.select((s) => s.showKanban));
    final showEmail = ref.watch(shellProvider.select((s) => s.showEmail));
    final showAutomations =
        ref.watch(shellProvider.select((s) => s.showAutomations));
    final showSwarmBoard =
        ref.watch(shellProvider.select((s) => s.showSwarmBoard));
    // Swarm Board is only offered while a swarm is actually running (or while
    // its view is already open, so the active tab never disappears).
    final hasActiveSwarm = ref.watch(
      swarmRunsProvider.select((runs) => runs.any((run) => run.isActive)),
    );
    final showSwarmNav = showSwarmBoard || hasActiveSwarm;
    // E-Mail is only offered once a mailbox is configured (or while the view is
    // already open).
    final hasEmailAccounts = ref.watch(hasEmailAccountsProvider);
    final showEmailNav = showEmail || hasEmailAccounts;
    final activeWorkspaceId =
        ref.watch(workspacesProvider.select((w) => w.activeWorkspaceId));
    final hasSecondaryView =
        showKanban || showEmail || showAutomations || showSwarmBoard;
    final isProjectActive =
        activeWorkspaceId != null && activeWorkspaceId.isNotEmpty;

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: const BoxDecoration(color: AppColors.pureBlack),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SettingsSideNavTile(
            key: const ValueKey('nav_tile_chat'),
            label: 'common.chat'.tr(),
            icon: Icons.chat_bubble_outline,
            isActive: !hasSecondaryView && !isProjectActive,
            onTap: () =>
                ref.read(workspacesProvider.notifier).enterGeneralChatMode(),
          ),
          const SizedBox(height: 4),
          SettingsSideNavTile(
            key: const ValueKey('nav_tile_projects'),
            label: 'workspaces.section_title'.tr(),
            icon: Icons.code,
            isActive: !hasSecondaryView && isProjectActive,
            onTap: () =>
                ref.read(workspacesProvider.notifier).enterProjectsMode(),
          ),
          const SizedBox(height: 4),
          SettingsSideNavTile(
            label: 'kanban.title_board'.tr(),
            icon: Icons.dashboard,
            isActive: showKanban,
            onTap: () => ref.read(shellProvider.notifier).setShowKanban(true),
          ),
          const SizedBox(height: 4),
          if (showSwarmNav) ...[
            SettingsSideNavTile(
              key: const ValueKey('nav_tile_swarm'),
              label: 'swarm.nav_title'.tr(),
              icon: Icons.hub_outlined,
              isActive: showSwarmBoard,
              onTap: () =>
                  ref.read(shellProvider.notifier).setShowSwarmBoard(true),
            ),
            const SizedBox(height: 4),
          ],
          SettingsSideNavTile(
            label: 'automations.title'.tr(),
            icon: Icons.bolt_outlined,
            isActive: showAutomations,
            onTap: () =>
                ref.read(shellProvider.notifier).setShowAutomations(true),
          ),
          const SizedBox(height: 4),
          if (showEmailNav) ...[
            SettingsSideNavTile(
              key: const ValueKey('nav_tile_email'),
              label: 'email.title'.tr(),
              icon: Icons.mail_outline,
              isActive: showEmail,
              onTap: () => ref.read(shellProvider.notifier).setShowEmail(true),
            ),
            const SizedBox(height: 4),
          ],
          SettingsSideNavTile(
            label: 'settings.title'.tr(),
            icon: Icons.settings,
            isActive: false,
            onTap: onShowSettings,
          ),
          const SizedBox(height: 16),
          // IDENTITY SECTION
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppConstants.sidebarPaddingHorizontal,
            ),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: AppIdentityAvatar(
                    path: avatarPath,
                    emoji: emoji,
                    borderRadius: BorderRadius.circular(4),
                    radius: 16,
                    iconSize: 16,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 2.0,
                          color: AppColors.textMain,
                          height: 1.1,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const Text(
                        'Haupt-Agent',
                        style: TextStyle(
                          fontSize: AppConstants.fontSizeLabelTiny,
                          fontWeight: FontWeight.w900,
                          color: AppColors.textDim,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}


