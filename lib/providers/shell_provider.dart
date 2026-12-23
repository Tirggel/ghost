import 'package:flutter_riverpod/flutter_riverpod.dart';

class ShellState {

  ShellState({
    this.activeSessionId,
    this.searchQuery = '',
    this.collapsedFolders = const {},
    this.settingsTabIndex = 0,
    this.settingsSubTabIndices = const {},
    this.pendingSettingsOpen = false,
    this.showKanban = false,
    this.showEmail = false,
    this.showAutomations = false,
    this.showSwarmBoard = false,
    this.swarmBoardFullscreen = false,
    this.projectExpansionOverrides = const {},
    this.activeWorkspaceId,
  });
  final String? activeSessionId;
  final String searchQuery;
  final Set<String> collapsedFolders;
  final int settingsTabIndex;
  final Map<int, int> settingsSubTabIndices;
  final bool pendingSettingsOpen;
  final bool showKanban;
  final bool showEmail;
  final bool showAutomations;
  final bool showSwarmBoard;
  final bool swarmBoardFullscreen;
  final Map<String, bool> projectExpansionOverrides;
  final String? activeWorkspaceId;

  bool isProjectExpanded(String projectId, String? activeWsId) {
    return projectExpansionOverrides[projectId] ??
        (activeWsId != null && projectId == activeWsId);
  }

  ShellState copyWith({
    String? activeSessionId,
    String? searchQuery,
    Set<String>? collapsedFolders,
    int? settingsTabIndex,
    Map<int, int>? settingsSubTabIndices,
    bool clearActiveSession = false,
    bool? pendingSettingsOpen,
    bool? showKanban,
    bool? showEmail,
    bool? showAutomations,
    bool? showSwarmBoard,
    bool? swarmBoardFullscreen,
    Map<String, bool>? projectExpansionOverrides,
    String? activeWorkspaceId,
    bool clearActiveWorkspace = false,
  }) {
    return ShellState(
      activeSessionId: clearActiveSession
          ? null
          : (activeSessionId ?? this.activeSessionId),
      searchQuery: searchQuery ?? this.searchQuery,
      collapsedFolders: collapsedFolders ?? this.collapsedFolders,
      settingsTabIndex: settingsTabIndex ?? this.settingsTabIndex,
      settingsSubTabIndices: settingsSubTabIndices ?? this.settingsSubTabIndices,
      pendingSettingsOpen: pendingSettingsOpen ?? this.pendingSettingsOpen,
      showKanban: showKanban ?? this.showKanban,
      showEmail: showEmail ?? this.showEmail,
      showAutomations: showAutomations ?? this.showAutomations,
      showSwarmBoard: showSwarmBoard ?? this.showSwarmBoard,
      swarmBoardFullscreen: swarmBoardFullscreen ?? this.swarmBoardFullscreen,
      projectExpansionOverrides:
          projectExpansionOverrides ?? this.projectExpansionOverrides,
      activeWorkspaceId: clearActiveWorkspace
          ? null
          : (activeWorkspaceId ?? this.activeWorkspaceId),
    );
  }
}

final shellProvider = NotifierProvider<ShellNotifier, ShellState>(() {
  return ShellNotifier();
});

class ShellNotifier extends Notifier<ShellState> {
  @override
  ShellState build() {
    return ShellState();
  }

  void setActiveSession(String? sessionId) {
    state = state.copyWith(
      activeSessionId: sessionId,
      clearActiveSession: sessionId == null,
    );
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  void toggleFolder(String folder) {
    final newCollapsed = Set<String>.from(state.collapsedFolders);
    if (newCollapsed.contains(folder)) {
      newCollapsed.remove(folder);
    } else {
      newCollapsed.add(folder);
    }
    state = state.copyWith(collapsedFolders: newCollapsed);
  }

  void expandFolder(String folder) {
    if (!state.collapsedFolders.contains(folder)) return;
    final newCollapsed = Set<String>.from(state.collapsedFolders)
      ..remove(folder);
    state = state.copyWith(collapsedFolders: newCollapsed);
  }

  void clearSecondaryViews() {
    if (!state.showKanban &&
        !state.showEmail &&
        !state.showAutomations &&
        !state.showSwarmBoard &&
        !state.swarmBoardFullscreen) {
      return;
    }
    state = state.copyWith(
      showKanban: false,
      showEmail: false,
      showAutomations: false,
      showSwarmBoard: false,
      swarmBoardFullscreen: false,
    );
  }

  void setSettingsTabIndex(int index) {
    state = state.copyWith(settingsTabIndex: index);
  }

  void setPendingSettingsOpen(bool value) {
    state = state.copyWith(pendingSettingsOpen: value);
  }

  void setSettingsSubTabIndex(int mainTabIndex, int subTabIndex) {
    final updatedSubTabs = Map<int, int>.from(state.settingsSubTabIndices);
    updatedSubTabs[mainTabIndex] = subTabIndex;
    state = state.copyWith(settingsSubTabIndices: updatedSubTabs);
  }

  void openSession(String sessionId) {
    state = state.copyWith(
      activeSessionId: sessionId,
      showKanban: false,
      showEmail: false,
      showAutomations: false,
      showSwarmBoard: false,
      swarmBoardFullscreen: false,
    );
  }

  void toggleKanban() {
    state = state.copyWith(
      showKanban: !state.showKanban,
      showEmail: false,
      showAutomations: false,
      showSwarmBoard: false,
      swarmBoardFullscreen: false,
    );
  }

  void setShowKanban(bool value) {
    state = state.copyWith(
      showKanban: value,
      showEmail: value ? false : state.showEmail,
      showAutomations: value ? false : state.showAutomations,
      showSwarmBoard: value ? false : state.showSwarmBoard,
      swarmBoardFullscreen: value ? false : state.swarmBoardFullscreen,
    );
  }

  void toggleEmail() {
    state = state.copyWith(
      showEmail: !state.showEmail,
      showKanban: false,
      showAutomations: false,
      showSwarmBoard: false,
      swarmBoardFullscreen: false,
    );
  }

  void setShowEmail(bool value) {
    state = state.copyWith(
      showEmail: value,
      showKanban: value ? false : state.showKanban,
      showAutomations: value ? false : state.showAutomations,
      showSwarmBoard: value ? false : state.showSwarmBoard,
      swarmBoardFullscreen: value ? false : state.swarmBoardFullscreen,
    );
  }

  void toggleAutomations() {
    state = state.copyWith(
      showAutomations: !state.showAutomations,
      showKanban: false,
      showEmail: false,
      showSwarmBoard: false,
      swarmBoardFullscreen: false,
    );
  }

  void setShowAutomations(bool value) {
    state = state.copyWith(
      showAutomations: value,
      showKanban: value ? false : state.showKanban,
      showEmail: value ? false : state.showEmail,
      showSwarmBoard: value ? false : state.showSwarmBoard,
      swarmBoardFullscreen: value ? false : state.swarmBoardFullscreen,
    );
  }

  void setShowSwarmBoard(bool value, {bool fullscreen = false}) {
    state = state.copyWith(
      showSwarmBoard: value,
      swarmBoardFullscreen: value ? fullscreen : false,
      showKanban: value ? false : state.showKanban,
      showEmail: value ? false : state.showEmail,
      showAutomations: value ? false : state.showAutomations,
    );
  }

  void toggleSwarmBoardFullscreen() {
    if (state.showSwarmBoard && state.swarmBoardFullscreen) {
      state = state.copyWith(swarmBoardFullscreen: false);
    } else {
      setShowSwarmBoard(true, fullscreen: true);
    }
  }

  void openAgentsManager({int subTabIndex = 1}) {
    final updatedSubTabs = Map<int, int>.from(state.settingsSubTabIndices);
    updatedSubTabs[1] = subTabIndex;
    state = state.copyWith(
      settingsTabIndex: 1,
      settingsSubTabIndices: updatedSubTabs,
      pendingSettingsOpen: true,
    );
  }

  void openSettingsTab(int mainTabIndex, {int? subTabIndex}) {
    final updatedSubTabs = Map<int, int>.from(state.settingsSubTabIndices);
    if (subTabIndex != null) {
      updatedSubTabs[mainTabIndex] = subTabIndex;
    }
    state = state.copyWith(
      settingsTabIndex: mainTabIndex,
      settingsSubTabIndices: updatedSubTabs,
      pendingSettingsOpen: true,
    );
  }

  void toggleProjectExpanded(String projectId, String? activeWsId) {
    final currentlyExpanded =
        state.isProjectExpanded(projectId, activeWsId);
    final next = Map<String, bool>.from(state.projectExpansionOverrides);
    next[projectId] = !currentlyExpanded;
    state = state.copyWith(projectExpansionOverrides: next);
  }

  void setProjectExpanded(String projectId, bool expanded) {
    final next = Map<String, bool>.from(state.projectExpansionOverrides);
    next[projectId] = expanded;
    state = state.copyWith(projectExpansionOverrides: next);
  }

  void setActiveWorkspace(String? workspaceId) {
    state = state.copyWith(
      activeWorkspaceId: workspaceId,
      clearActiveWorkspace: workspaceId == null,
    );
  }
}
