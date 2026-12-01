import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/constants.dart';
import '../../../../core/models/chat_session.dart';
import '../../../../engine/agent/slash_commands.dart';
import '../../../../providers/gateway_provider.dart';
import '../../../../providers/shell_provider.dart';
import '../../../widgets/app_sidebar.dart';
import '../folder_item.dart';
import '../session_item.dart';
import '../sidebar_footer.dart';
import '../sidebar_header.dart';
import 'workspace_projects_section.dart';

class _AgentTreeGroup {
  _AgentTreeGroup({
    required this.agentId,
    required this.agentKey,
    required this.agentName,
    required this.collapseKey,
    required this.isDefaultAgent,
    required this.canCreateNew,
    this.model,
    this.provider,
  });

  final String agentId;
  final String agentKey;
  final String agentName;
  final String collapseKey;
  final bool isDefaultAgent;
  final bool canCreateNew;
  final String? model;
  final String? provider;
  final List<ChatSession> sessions = [];
}

class MainSidebar extends ConsumerWidget {
  const MainSidebar({
    super.key,
    required this.searchController,
    required this.onShowSettings,
    required this.onConfirmDeleteFolder,
    this.onNewChatInProject,
    this.pickDirectoryOverride,
  });

  final TextEditingController searchController;
  final VoidCallback onShowSettings;
  final void Function(String agentName, List<ChatSession> sessions)
      onConfirmDeleteFolder;
  final void Function(WorkspaceProject project)? onNewChatInProject;
  final Future<String?> Function()? pickDirectoryOverride;

  static bool isHiddenBackgroundSession(
    ChatSession session,
    String? activeSessionId,
  ) {
    if (session.id == activeSessionId) return false;
    if (SlashCommandParser.isInternalSessionId(session.id)) return true;
    return session.channelType == 'automation' ||
        session.channelType == 'system';
  }

  List<Widget> _buildAgentTree({
    required WidgetRef ref,
    required ShellState shellState,
    required List<ChatSession> sessions,
    required AppConfig config,
    required WorkspacesState workspacesState,
    required bool isGeneralChatActive,
  }) {
    final activeSessionId = shellState.activeSessionId;
    final collapsedFolders = shellState.collapsedFolders;
    final query = shellState.searchQuery.trim().toLowerCase();
    final storedIds = sessions.map((s) => s.id).toSet();
    final showPendingNew =
        activeSessionId != null && !storedIds.contains(activeSessionId);

    final defaultAgentName = config.identity.name.trim().isNotEmpty
        ? config.identity.name.trim()
        : 'Ghost';
    final knownWorkspaceIds = <String>{
      'default',
      ...workspacesState.projects.map((p) => p.id),
    };

    // 1. Seed configured agents: ALWAYS default-agent first, then enabled custom agents.
    final groups = <_AgentTreeGroup>[
      _AgentTreeGroup(
        agentId: 'default-agent',
        agentKey: 'default-agent',
        agentName: defaultAgentName,
        collapseKey: defaultAgentName,
        isDefaultAgent: true,
        canCreateNew: true,
        model: config.agent.model,
        provider: config.agent.provider,
      ),
    ];
    final byId = <String, _AgentTreeGroup>{
      'default-agent': groups.first,
      'default': groups.first,
    };
    final byLowerName = <String, _AgentTreeGroup>{
      defaultAgentName.toLowerCase(): groups.first,
    };

    for (final agent in config.customAgents) {
      if (!agent.enabled) continue;
      final agentName =
          agent.name.trim().isNotEmpty ? agent.name.trim() : agent.id;
      if (byId.containsKey(agent.id)) continue;
      final group = _AgentTreeGroup(
        agentId: agent.id,
        agentKey: agent.id,
        agentName: agentName,
        collapseKey: agentName,
        isDefaultAgent: false,
        canCreateNew: true,
        model: agent.model,
        provider: agent.provider,
      );
      groups.add(group);
      byId[agent.id] = group;
      byLowerName.putIfAbsent(agentName.toLowerCase(), () => group);
    }

    // 2. Include unsaved active pending session if it belongs to General Chat Mode.
    if (showPendingNew && isGeneralChatActive) {
      groups.first.sessions.add(
        ChatSession(
          id: activeSessionId,
          messageCount: 0,
          agentId: 'default-agent',
          agentName: defaultAgentName,
          workspaceId: null,
          workspaceName: null,
        ),
      );
    }

    // 3. Assign general (project-free) sessions to their matching agent node
    // or a historical group if the agent is no longer active/configured.
    final legacyGroups = <String, _AgentTreeGroup>{};
    for (final s in sessions) {
      if (isHiddenBackgroundSession(s, activeSessionId)) continue;
      if (s.workspaceId != null &&
          s.workspaceId!.isNotEmpty &&
          knownWorkspaceIds.contains(s.workspaceId)) {
        continue;
      }

      _AgentTreeGroup? target;
      final sAgentId = s.agentId?.trim();
      final sAgentName = s.agentName?.trim();

      if (sAgentId != null && sAgentId.isNotEmpty) {
        target = byId[sAgentId];
      }
      if (target == null && sAgentName != null && sAgentName.isNotEmpty) {
        target = byLowerName[sAgentName.toLowerCase()];
      }
      if (target == null &&
          (sAgentId == null || sAgentId.isEmpty) &&
          (sAgentName == null || sAgentName.isEmpty)) {
        target = groups.first;
      }

      if (target == null) {
        final fallbackName = (sAgentName != null && sAgentName.isNotEmpty)
            ? sAgentName
            : (sAgentId != null && sAgentId.isNotEmpty
                ? sAgentId
                : defaultAgentName);
        final legacyKey = fallbackName.toLowerCase();
        target = legacyGroups.putIfAbsent(
          legacyKey,
          () => _AgentTreeGroup(
            agentId: sAgentId ?? 'default-agent',
            agentKey: 'legacy_$legacyKey',
            agentName: fallbackName,
            collapseKey: fallbackName,
            isDefaultAgent: false,
            canCreateNew: false,
          ),
        );
      }

      target.sessions.add(s);
    }

    final allGroups = [...groups, ...legacyGroups.values];
    final children = <Widget>[];

    for (final group in allGroups) {
      final agentMatches =
          query.isNotEmpty && group.agentName.toLowerCase().contains(query);
      final visibleSessions = query.isEmpty
          ? group.sessions
          : group.sessions.where((s) {
              final title = (s.title ?? '').toLowerCase();
              final sAgent = (s.agentName ?? '').toLowerCase();
              return title.contains(query) || sAgent.contains(query);
            }).toList();

      if (query.isNotEmpty && !agentMatches && visibleSessions.isEmpty) {
        continue;
      }

      final renderedSessions =
          (query.isNotEmpty && visibleSessions.isNotEmpty)
              ? visibleSessions
              : (agentMatches ? group.sessions : visibleSessions);

      final isCollapsed = (query.isNotEmpty && visibleSessions.isNotEmpty)
          ? false
          : collapsedFolders.contains(group.collapseKey);

      final containsActiveSession = activeSessionId != null &&
          renderedSessions.any((s) => s.id == activeSessionId);

      children.add(
        FolderItem(
          agentName: group.agentName,
          agentKey: group.agentKey,
          isDefaultAgent: group.isDefaultAgent,
          isHighlighted: isGeneralChatActive && containsActiveSession,
          isCollapsed: isCollapsed,
          sessionCount: renderedSessions.length,
          onToggle: () => ref
              .read(shellProvider.notifier)
              .toggleFolder(group.collapseKey),
          onNewChat: group.canCreateNew
              ? () => ref
                  .read(workspacesProvider.notifier)
                  .createNewGeneralSessionForAgent(
                    agentId: group.agentId,
                    agentName: group.agentName,
                    model: group.model,
                    provider: group.provider,
                  )
              : null,
          onDelete: renderedSessions.isEmpty
              ? null
              : () =>
                  onConfirmDeleteFolder(group.agentName, renderedSessions),
          children: renderedSessions.map<Widget>((s) {
            final id = s.id;
            final isPending = showPendingNew && id == activeSessionId;
            final isActive = activeSessionId == id;

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SessionItem(
                  id: id,
                  data: s.toJson(),
                  isPending: isPending,
                  isActive: isGeneralChatActive && isActive,
                  onTap: () => ref
                      .read(workspacesProvider.notifier)
                      .openGeneralSession(id),
                  onDeleted: () {
                    if (activeSessionId == id) {
                      ref
                          .read(shellProvider.notifier)
                          .setActiveSession(null);
                    }
                  },
                ),
                const SizedBox(height: 2),
              ],
            );
          }).toList(),
        ),
      );
    }

    return children;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shellState = ref.watch(shellProvider);
    final sessions = ref.watch(sessionsProvider);
    final config = ref.watch(configProvider);
    final workspacesState = ref.watch(workspacesProvider);
    final activeWorkspaceId = workspacesState.activeWorkspaceId;

    final showWorkspaceOrChat = !shellState.showKanban &&
        !shellState.showEmail &&
        !shellState.showAutomations &&
        !shellState.showSwarmBoard;
    final isProjectMode =
        activeWorkspaceId != null && activeWorkspaceId.isNotEmpty;
    final isGeneralChatActive = showWorkspaceOrChat && !isProjectMode;

    Widget body;
    if (!showWorkspaceOrChat) {
      body = const SizedBox.shrink();
    } else if (isProjectMode) {
      body = WorkspaceProjectsSection(
        onNewChatInProject: onNewChatInProject,
        pickDirectoryOverride: pickDirectoryOverride,
      );
    } else {
      final agentWidgets = _buildAgentTree(
        ref: ref,
        shellState: shellState,
        sessions: sessions,
        config: config,
        workspacesState: workspacesState,
        isGeneralChatActive: isGeneralChatActive,
      );
      body = agentWidgets.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppConstants.sidebarPaddingHorizontal,
                  vertical: 24,
                ),
                child: Text(
                  'sidebar.no_matching_chats'.tr(),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.textDim,
                    fontSize: 12,
                  ),
                ),
              ),
            )
          : ListView(
              padding: EdgeInsets.zero,
              children: agentWidgets,
            );
    }

    return AppSidebar(
      header: SidebarHeader(
        searchController: searchController,
        showChatFunctions: showWorkspaceOrChat,
        searchQuery: shellState.searchQuery,
        searchPlaceholder: isProjectMode
            ? 'workspaces.search_placeholder'.tr()
            : 'sidebar.search_placeholder'.tr(),
      ),
      body: body,
      footer: SidebarFooter(
        onShowSettings: onShowSettings,
      ),
    );
  }
}
