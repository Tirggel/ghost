import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../core/constants.dart';
import '../../../../core/models/chat_session.dart';
import '../../../../engine/agent/slash_commands.dart';
import '../../../../providers/chat_provider.dart';
import '../../../../providers/gateway_provider.dart';
import '../../../../providers/shell_provider.dart';
import '../../../widgets/app_dialogs.dart';
import '../../../widgets/app_snackbar.dart';
import 'create_project_dialog.dart';

class WorkspaceProjectsSection extends ConsumerStatefulWidget {
  const WorkspaceProjectsSection({
    super.key,
    this.onNewChatInProject,
    this.pickDirectoryOverride,
  });

  final void Function(WorkspaceProject project)? onNewChatInProject;
  final Future<String?> Function()? pickDirectoryOverride;

  @override
  ConsumerState<WorkspaceProjectsSection> createState() =>
      _WorkspaceProjectsSectionState();
}

class _WorkspaceProjectsSectionState
    extends ConsumerState<WorkspaceProjectsSection> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _addExistingProject() async {
    if (kIsWeb && widget.pickDirectoryOverride == null) {
      if (mounted) {
        AppSnackBar.showError(context, 'workspaces.web_picker_error'.tr());
      }
      return;
    }
    try {
      final selectedDir = widget.pickDirectoryOverride != null
          ? await widget.pickDirectoryOverride!()
          : await FilePicker.platform.getDirectoryPath(
              dialogTitle: 'workspaces.pick_existing_dir'.tr(),
            );
      if (selectedDir == null || selectedDir.trim().isEmpty) return;

      final notifier = ref.read(workspacesProvider.notifier);
      final result = await notifier.addWorkspace(selectedDir.trim());
      if (!mounted) return;
      final activeId = ref.read(workspacesProvider).activeWorkspaceId;
      if (activeId != null && activeId.isNotEmpty) {
        ref.read(shellProvider.notifier).setActiveWorkspace(activeId);
        notifier.syncActiveSessionForWorkspace(activeId);
      }

      final projMap = result['project'] as Map<String, dynamic>?;
      final projName =
          (projMap?['name'] as String?) ?? p.basename(selectedDir.trim());
      AppSnackBar.showSuccess(
        context,
        'workspaces.added_success'.tr(namedArgs: {'name': projName}),
      );
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(
          context,
          e.toString().replaceFirst('Exception: ', ''),
        );
      }
    }
  }

  Future<void> _openCreateProjectDialog() async {
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CreateProjectDialog(
        pickDirectoryOverride: widget.pickDirectoryOverride,
      ),
    );
  }

  Future<void> _selectProject(
    WorkspaceProject project, {
    bool createNewSession = false,
  }) async {
    try {
      await ref
          .read(workspacesProvider.notifier)
          .activateWorkspaceAndSyncSession(
            project.id,
            createNewSession: createNewSession,
          );
      if (createNewSession) {
        widget.onNewChatInProject?.call(project);
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(
          context,
          e.toString().replaceFirst('Exception: ', ''),
        );
      }
    }
  }

  Future<void> _selectProjectSession(
    WorkspaceProject project,
    ChatSession session,
  ) async {
    try {
      final currentActiveWs = ref.read(workspacesProvider).activeWorkspaceId;
      if (currentActiveWs != project.id) {
        await ref.read(workspacesProvider.notifier).selectWorkspace(project.id);
      }
      final shellNotifier = ref.read(shellProvider.notifier);
      shellNotifier.setActiveWorkspace(project.id);
      shellNotifier.setProjectExpanded(project.id, true);
      shellNotifier.openSession(session.id);
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(
          context,
          e.toString().replaceFirst('Exception: ', ''),
        );
      }
    }
  }

  Future<void> _renameSession(ChatSession session) async {
    final currentTitle = session.title ?? '';
    final newTitle = await AppAlertDialog.showTextInput(
      context: context,
      title: 'chat.edit_title'.tr(),
      initialValue: currentTitle,
      hintText: 'chat.edit_title_hint'.tr(),
    );

    if (newTitle != null &&
        newTitle.trim().isNotEmpty &&
        newTitle.trim() != currentTitle) {
      await ref
          .read(sessionsProvider.notifier)
          .setSessionTitle(session.id, newTitle.trim());
    }
  }

  Future<void> _deleteSession(
    WorkspaceProject project,
    ChatSession session,
    List<ChatSession> projectSessions,
  ) async {
    final confirmed = await AppAlertDialog.showConfirmation(
      context: context,
      title: 'chat.delete_session_title'.tr(),
      content: 'chat.delete_session_content'.tr(),
      confirmLabel: 'common.delete'.tr(),
      isDestructive: true,
    );

    if (confirmed != true) return;

    final activeSessionId = ref.read(shellProvider).activeSessionId;
    ref.read(chatProvider.notifier).removeSession(session.id);
    unawaited(ref.read(sessionsProvider.notifier).deleteSession(session.id));

    if (activeSessionId == session.id) {
      final remaining =
          projectSessions.where((s) => s.id != session.id).toList();
      if (remaining.isNotEmpty) {
        ref.read(shellProvider.notifier).openSession(remaining.first.id);
      } else {
        ref.read(shellProvider.notifier).setActiveSession(null);
      }
    }
  }

  Future<void> _confirmRemoveProject(WorkspaceProject project) async {
    if (project.isDefault) return;
    final confirmed = await AppAlertDialog.showConfirmation(
      context: context,
      title: 'workspaces.remove_confirm_title'.tr(
        namedArgs: {'name': project.name},
      ),
      content: 'workspaces.remove_confirm_content'.tr(
        namedArgs: {'path': project.rootPath},
      ),
      confirmLabel: 'workspaces.remove_confirm_btn'.tr(),
      isDestructive: true,
    );
    if (confirmed == true) {
      try {
        final notifier = ref.read(workspacesProvider.notifier);
        await notifier.removeWorkspace(project.id);
        if (mounted) {
          AppSnackBar.showSuccess(
            context,
            'workspaces.removed_success'.tr(namedArgs: {'name': project.name}),
          );
        }
      } catch (e) {
        if (mounted) {
          AppSnackBar.showError(
            context,
            e.toString().replaceFirst('Exception: ', ''),
          );
        }
      }
    }
  }

  Future<void> _showContextMenu(
    BuildContext context,
    Offset globalPosition,
    WorkspaceProject project,
  ) async {
    final selected = await showMenu<String>(
      context: context,
      color: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide(color: AppColors.border),
      ),
      position: RelativeRect.fromLTRB(
        globalPosition.dx,
        globalPosition.dy,
        globalPosition.dx + 1,
        globalPosition.dy + 1,
      ),
      items: [
        PopupMenuItem<String>(
          value: 'select',
          child: Row(
            children: [
              const Icon(Icons.check, size: 14, color: AppColors.primary),
              const SizedBox(width: 8),
              Text(
                'workspaces.context_select'.tr(),
                style: const TextStyle(color: AppColors.textMain, fontSize: 12),
              ),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'new_chat',
          child: Row(
            children: [
              const Icon(Icons.chat_bubble_outline,
                  size: 14, color: AppColors.textMain),
              const SizedBox(width: 8),
              Text(
                'workspaces.context_new_chat'.tr(),
                style: const TextStyle(color: AppColors.textMain, fontSize: 12),
              ),
            ],
          ),
        ),
        if (!project.isDefault)
          PopupMenuItem<String>(
            value: 'remove',
            child: Row(
              children: [
                const Icon(Icons.link_off, size: 14, color: AppColors.error),
                const SizedBox(width: 8),
                Text(
                  'workspaces.remove_from_list'.tr(),
                  style: const TextStyle(color: AppColors.error, fontSize: 12),
                ),
              ],
            ),
          ),
      ],
    );

    if (!mounted || selected == null) return;
    switch (selected) {
      case 'select':
        await _selectProject(project);
      case 'new_chat':
        await _selectProject(project, createNewSession: true);
      case 'remove':
        await _confirmRemoveProject(project);
    }
  }

  List<ChatSession> _sessionsForProject(
    WorkspaceProject project,
    List<ChatSession> allSessions,
    String? activeSessionId,
  ) {
    final filtered = allSessions.where((s) {
      if (s.workspaceId != project.id) return false;
      if (s.id != activeSessionId) {
        if (SlashCommandParser.isInternalSessionId(s.id)) return false;
        if (s.channelType == 'automation' || s.channelType == 'system') {
          return false;
        }
      }
      return true;
    }).toList()
      ..sort((a, b) {
        final dateA = a.lastActiveAt ??
            a.createdAt ??
            DateTime.fromMillisecondsSinceEpoch(0);
        final dateB = b.lastActiveAt ??
            b.createdAt ??
            DateTime.fromMillisecondsSinceEpoch(0);
        return dateB.compareTo(dateA);
      });
    return filtered;
  }

  @override
  Widget build(BuildContext context) {
    final wsState = ref.watch(workspacesProvider);
    final shellState = ref.watch(shellProvider);
    final sessions = ref.watch(sessionsProvider);
    final activeSessionId = shellState.activeSessionId;
    final activeWorkspaceId = wsState.activeWorkspaceId;
    final query = shellState.searchQuery.trim().toLowerCase();
    final isProjectView = !shellState.showKanban &&
        !shellState.showEmail &&
        !shellState.showAutomations &&
        !shellState.showSwarmBoard &&
        activeWorkspaceId != null &&
        activeWorkspaceId.isNotEmpty;

    final projects = wsState.projects.isNotEmpty
        ? wsState.projects
        : [
            WorkspaceProject(
              id: 'default',
              name: 'Default Workspace',
              rootPath: wsState.defaultWorkspacePath,
              lastOpenedAt: DateTime.fromMillisecondsSinceEpoch(0),
              isDefault: true,
            ),
          ];

    final visibleEntries = <({
      WorkspaceProject project,
      List<ChatSession> sessions,
      bool autoExpand,
    })>[];

    for (final project in projects) {
      final allProjSessions =
          _sessionsForProject(project, sessions, activeSessionId);
      if (query.isEmpty) {
        visibleEntries.add((
          project: project,
          sessions: allProjSessions,
          autoExpand: false,
        ));
        continue;
      }

      final displayName = (project.isDefault
              ? 'workspaces.default_name'.tr()
              : project.name)
          .toLowerCase();
      final projectMatches = project.name.toLowerCase().contains(query) ||
          displayName.contains(query) ||
          project.rootPath.toLowerCase().contains(query) ||
          (project.gitBranch?.toLowerCase().contains(query) ?? false);
      final matchingSessions = allProjSessions.where((s) {
        final title = (s.title ?? '').toLowerCase();
        final agent = (s.agentName ?? '').toLowerCase();
        return title.contains(query) || agent.contains(query);
      }).toList();

      if (projectMatches || matchingSessions.isNotEmpty) {
        visibleEntries.add((
          project: project,
          sessions:
              matchingSessions.isNotEmpty ? matchingSessions : allProjSessions,
          autoExpand: matchingSessions.isNotEmpty,
        ));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wsState.isLoading && wsState.projects.isEmpty)
          const LinearProgressIndicator(
            minHeight: 2,
            color: AppColors.primary,
            backgroundColor: AppColors.surface,
          ),
        Expanded(
          child: visibleEntries.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppConstants.sidebarPaddingHorizontal,
                      vertical: 24,
                    ),
                    child: Text(
                      'workspaces.no_matching_projects'.tr(),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppColors.textDim,
                        fontSize: 12,
                      ),
                    ),
                  ),
                )
              : Scrollbar(
                  controller: _scrollController,
                  thumbVisibility: visibleEntries.length > 4,
                  child: ListView.builder(
                    controller: _scrollController,
                    padding: EdgeInsets.zero,
                    itemCount: visibleEntries.length,
                    itemBuilder: (context, index) {
                      final entry = visibleEntries[index];
                      final project = entry.project;
                      final projectSessions = entry.sessions;
                      final isActive =
                          isProjectView && project.id == activeWorkspaceId;
                      final isExpanded = entry.autoExpand ||
                          shellState.isProjectExpanded(
                            project.id,
                            activeWorkspaceId,
                          );

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _WorkspaceProjectTile(
                            project: project,
                            isActive: isActive,
                            isExpanded: isExpanded,
                            sessionCount: projectSessions.length,
                            onTap: () => _selectProject(project),
                            onToggleExpand: () => ref
                                .read(shellProvider.notifier)
                                .toggleProjectExpanded(
                                  project.id,
                                  activeWorkspaceId,
                                ),
                            onNewChat: () =>
                                _selectProject(project, createNewSession: true),
                            onRemove: project.isDefault
                                ? null
                                : () => _confirmRemoveProject(project),
                            onContextMenu: (pos) =>
                                _showContextMenu(context, pos, project),
                          ),
                          if (isExpanded && projectSessions.isNotEmpty)
                            ...projectSessions.map(
                              (session) => _ProjectSessionTile(
                                session: session,
                                isActive:
                                    isActive && session.id == activeSessionId,
                                onTap: () =>
                                    _selectProjectSession(project, session),
                                onRename: () => _renameSession(session),
                                onDelete: () => _deleteSession(
                                  project,
                                  session,
                                  projectSessions,
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
        ),
        // Compact Monolith Action Buttons Row (+ Hinzufügen / + Neu)
        Container(
          decoration: const BoxDecoration(
            border: Border(
              top: BorderSide(color: AppColors.border, width: 0.5),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(
            AppConstants.sidebarPaddingHorizontal,
            8,
            AppConstants.sidebarPaddingHorizontal,
            8,
          ),
          child: Row(
            children: [
              Expanded(
                child: _MonolithMiniActionButton(
                  key: const ValueKey('workspace_add_action_btn'),
                  icon: Icons.add,
                  label: 'workspaces.add_project_short'.tr(),
                  tooltip: 'workspaces.add_project'.tr(),
                  onTap: _addExistingProject,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _MonolithMiniActionButton(
                  key: const ValueKey('workspace_create_action_btn'),
                  icon: Icons.create_new_folder_outlined,
                  label: 'workspaces.create_project_short'.tr(),
                  tooltip: 'workspaces.create_project'.tr(),
                  onTap: _openCreateProjectDialog,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _WorkspaceProjectTile extends StatefulWidget {
  const _WorkspaceProjectTile({
    required this.project,
    required this.isActive,
    required this.isExpanded,
    required this.sessionCount,
    required this.onTap,
    required this.onToggleExpand,
    required this.onNewChat,
    required this.onContextMenu,
    this.onRemove,
  });

  final WorkspaceProject project;
  final bool isActive;
  final bool isExpanded;
  final int sessionCount;
  final VoidCallback onTap;
  final VoidCallback onToggleExpand;
  final VoidCallback onNewChat;
  final VoidCallback? onRemove;
  final void Function(Offset globalPosition) onContextMenu;

  @override
  State<_WorkspaceProjectTile> createState() => _WorkspaceProjectTileState();
}

class _WorkspaceProjectTileState extends State<_WorkspaceProjectTile> {
  bool _isHovered = false;
  bool _removeHovered = false;
  bool _newChatHovered = false;

  String _formatCompactPath(String rawPath) {
    if (rawPath.trim().isEmpty) return '~/.ghost/workspace';
    final normalized = rawPath.replaceAll('\\', '/');
    final homeMatch =
        RegExp(r'^(/home/[^/]+|/Users/[^/]+|[A-Za-z]:/Users/[^/]+)')
            .firstMatch(normalized);
    if (homeMatch != null) {
      final rest = normalized.substring(homeMatch.end);
      return rest.isEmpty ? '~' : '~$rest';
    }
    return normalized;
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.project;
    final highlight = widget.isActive || _isHovered;
    final displayName =
        p.isDefault ? 'workspaces.default_name'.tr() : p.name;
    final compactPath = _formatCompactPath(p.rootPath);

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() {
        _isHovered = false;
        _removeHovered = false;
        _newChatHovered = false;
      }),
      child: GestureDetector(
        onSecondaryTapDown: (details) =>
            widget.onContextMenu(details.globalPosition),
        child: Tooltip(
          message: p.exists
              ? p.rootPath
              : 'workspaces.missing_folder_tooltip'.tr(
                  namedArgs: {'path': p.rootPath},
                ),
          waitDuration: const Duration(milliseconds: 500),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: widget.onTap,
              splashColor: AppColors.primary.withValues(alpha: 0.08),
              highlightColor: Colors.transparent,
              child: Stack(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    padding: const EdgeInsets.fromLTRB(
                      AppConstants.sidebarPaddingHorizontal - 2,
                      7,
                      AppConstants.sidebarPaddingHorizontal - 4,
                      7,
                    ),
                    decoration: BoxDecoration(
                      color: highlight ? AppColors.surface : Colors.transparent,
                      borderRadius: BorderRadius.circular(
                        AppConstants.buttonBorderRadius,
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        InkWell(
                          key: ValueKey('workspace_toggle_${p.id}'),
                          onTap: widget.onToggleExpand,
                          child: Padding(
                            padding: const EdgeInsets.all(2),
                            child: Icon(
                              widget.isExpanded
                                  ? Icons.keyboard_arrow_down
                                  : Icons.keyboard_arrow_right,
                              size: 14,
                              color: widget.isActive
                                  ? AppColors.primary
                                  : AppColors.textDim,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          !p.exists
                              ? Icons.warning_amber_rounded
                              : (p.isDefault
                                  ? Icons.home_work_outlined
                                  : Icons.folder_outlined),
                          size: 14,
                          color: !p.exists
                              ? AppColors.warning
                              : (widget.isActive
                                  ? AppColors.primary
                                  : AppColors.textDim),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      displayName,
                                      style: TextStyle(
                                        color: widget.isActive
                                            ? AppColors.primary
                                            : (_isHovered
                                                ? AppColors.white
                                                : AppColors.textDim),
                                        fontSize:
                                            AppConstants.fontSizeSidebarLabel,
                                        fontWeight: widget.isActive
                                            ? FontWeight.w900
                                            : FontWeight.w600,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (p.isDefault) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        border: Border.all(
                                          color: AppColors.border,
                                        ),
                                      ),
                                      child: Text(
                                        'workspaces.default_tag'
                                            .tr()
                                            .toUpperCase(),
                                        style: const TextStyle(
                                          color: AppColors.textDim,
                                          fontSize: 8,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.5,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 2),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      compactPath,
                                      style: TextStyle(
                                        color: AppColors.textDim
                                            .withValues(alpha: 0.78),
                                        fontSize: 10,
                                        fontFamily: 'monospace',
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (p.isGitRepo &&
                                      p.gitBranch != null &&
                                      p.gitBranch!.isNotEmpty) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.background,
                                        border: Border.all(
                                          color: AppColors.border,
                                        ),
                                      ),
                                      child: Text(
                                        '⎇ ${p.gitBranch}',
                                        style: const TextStyle(
                                          color: AppColors.textDim,
                                          fontSize: 9,
                                          fontFamily: 'monospace',
                                          fontWeight: FontWeight.w600,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 4),
                        MouseRegion(
                          onEnter: (_) =>
                              setState(() => _newChatHovered = true),
                          onExit: (_) =>
                              setState(() => _newChatHovered = false),
                          child: IconButton(
                            key: ValueKey('workspace_new_chat_${p.id}'),
                            icon: const Icon(Icons.add, size: 14),
                            color: _newChatHovered
                                ? AppColors.primary
                                : AppColors.textDim,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 20,
                              minHeight: 20,
                            ),
                            tooltip: 'workspaces.new_chat_in_project'.tr(),
                            onPressed: widget.onNewChat,
                          ),
                        ),
                        if (widget.onRemove != null && _isHovered) ...[
                          MouseRegion(
                            onEnter: (_) =>
                                setState(() => _removeHovered = true),
                            onExit: (_) =>
                                setState(() => _removeHovered = false),
                            child: IconButton(
                              key: ValueKey('workspace_remove_${p.id}'),
                              icon: const Icon(Icons.close, size: 13),
                              color: _removeHovered
                                  ? AppColors.error
                                  : AppColors.textDim,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 20,
                                minHeight: 20,
                              ),
                              tooltip: 'workspaces.remove_from_list'.tr(),
                              onPressed: widget.onRemove,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (highlight)
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      child: Container(width: 2, color: AppColors.primary),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProjectSessionTile extends StatefulWidget {
  const _ProjectSessionTile({
    required this.session,
    required this.isActive,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
  });

  final ChatSession session;
  final bool isActive;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  State<_ProjectSessionTile> createState() => _ProjectSessionTileState();
}

class _ProjectSessionTileState extends State<_ProjectSessionTile> {
  bool _isHovered = false;
  bool _renameHovered = false;
  bool _deleteHovered = false;

  String _compactAgentLabel(String? rawAgentName) {
    if (rawAgentName == null || rawAgentName.trim().isEmpty) return '';
    final trimmed = rawAgentName.trim();
    if (trimmed.endsWith(' Agent') && trimmed.length > 6) {
      return trimmed.substring(0, trimmed.length - 6).trim();
    }
    return trimmed;
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final highlight = widget.isActive || _isHovered;
    final isNewEmpty = s.messageCount == 0 && (s.title == null || s.title!.trim().isEmpty);
    final shortId = s.id.length >= 8 ? s.id.substring(0, 8) : s.id;
    final title = (s.title != null && s.title!.trim().isNotEmpty)
        ? s.title!.trim()
        : (isNewEmpty
            ? 'common.new_chat'.tr()
            : '${'chat.session_label'.tr()} $shortId');
    final agentLabel = _compactAgentLabel(s.agentName);

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() {
        _isHovered = false;
        _renameHovered = false;
        _deleteHovered = false;
      }),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('workspace_session_tile_${s.id}'),
          onTap: widget.onTap,
          splashColor: AppColors.primary.withValues(alpha: 0.08),
          highlightColor: Colors.transparent,
          child: Stack(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                margin: const EdgeInsets.only(
                  left: AppConstants.sidebarPaddingHorizontal + 10,
                ),
                padding: const EdgeInsets.fromLTRB(
                  10,
                  5,
                  AppConstants.sidebarPaddingHorizontal - 4,
                  5,
                ),
                decoration: BoxDecoration(
                  color: highlight
                      ? AppColors.primary.withValues(alpha: 0.08)
                      : Colors.transparent,
                  border: const Border(
                    left: BorderSide(color: AppColors.border, width: 1),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      isNewEmpty
                          ? Icons.chat_bubble_outline
                          : Icons.chat_bubble_outline_rounded,
                      size: 12,
                      color: highlight ? AppColors.primary : AppColors.textDim,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              style: TextStyle(
                                color: widget.isActive
                                    ? AppColors.primary
                                    : (_isHovered
                                        ? AppColors.white
                                        : AppColors.textDim),
                                fontSize: 11,
                                fontWeight: widget.isActive
                                    ? FontWeight.w700
                                    : FontWeight.normal,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (agentLabel.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.background,
                                border: Border.all(
                                  color: AppColors.border,
                                  width: 0.5,
                                ),
                              ),
                              child: Text(
                                agentLabel,
                                style: const TextStyle(
                                  color: AppColors.textDim,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (_isHovered || widget.isActive) ...[
                      const SizedBox(width: 4),
                      MouseRegion(
                        onEnter: (_) => setState(() => _renameHovered = true),
                        onExit: (_) => setState(() => _renameHovered = false),
                        child: IconButton(
                          key: ValueKey('workspace_session_rename_${s.id}'),
                          icon: const Icon(Icons.edit_outlined, size: 12),
                          color: _renameHovered
                              ? AppColors.primary
                              : AppColors.textDim,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 18,
                            minHeight: 18,
                          ),
                          tooltip: 'workspaces.rename_session'.tr(),
                          onPressed: widget.onRename,
                        ),
                      ),
                      MouseRegion(
                        onEnter: (_) => setState(() => _deleteHovered = true),
                        onExit: (_) => setState(() => _deleteHovered = false),
                        child: IconButton(
                          key: ValueKey('workspace_session_delete_${s.id}'),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 12,
                          ),
                          color: _deleteHovered
                              ? AppColors.error
                              : AppColors.textDim,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 18,
                            minHeight: 18,
                          ),
                          tooltip: 'workspaces.delete_session'.tr(),
                          onPressed: widget.onDelete,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.isActive)
                Positioned(
                  left: AppConstants.sidebarPaddingHorizontal + 10,
                  top: 0,
                  bottom: 0,
                  child: Container(width: 2, color: AppColors.primary),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MonolithMiniActionButton extends StatefulWidget {
  const _MonolithMiniActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_MonolithMiniActionButton> createState() =>
      _MonolithMiniActionButtonState();
}

class _MonolithMiniActionButtonState extends State<_MonolithMiniActionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              decoration: BoxDecoration(
                color: _hovered ? AppColors.surface : AppColors.background,
                border: Border.all(
                  color: _hovered ? AppColors.primary : AppColors.border,
                ),
                borderRadius: BorderRadius.circular(
                  AppConstants.buttonBorderRadius,
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    widget.icon,
                    size: 12,
                    color: _hovered ? AppColors.primary : AppColors.textDim,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      widget.label,
                      style: TextStyle(
                        color:
                            _hovered ? AppColors.primary : AppColors.textDim,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
