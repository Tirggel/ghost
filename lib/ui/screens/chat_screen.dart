import 'dart:async';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_localization/easy_localization.dart';
import '../../engine/agent/attachments/attachment_kind.dart';
import '../../engine/agent/slash_commands.dart';
import '../../providers/gateway_provider.dart';
import '../../core/constants.dart';
import '../../providers/chat_provider.dart';
import '../../providers/hitl_provider.dart';
import '../../providers/shell_provider.dart';
import '../widgets/connection_status.dart';
import '../widgets/model_info_badge.dart';
import '../widgets/message_bubble.dart';
import '../widgets/chat_input_field.dart';
import '../widgets/app_dialogs.dart';
import '../../core/models/chat_message.dart';
import '../../core/models/chat_session.dart';
import '../../core/models/session_target.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.sessionId});

  final String sessionId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _textController = TextEditingController();
  final _scrollController = ScrollController();
  bool _isIconHovered = false;

  bool _isSearchVisible = false;
  String _searchQuery = '';
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  int _currentSearchIndex = 0;
  final Map<int, GlobalKey> _messageKeys = {};
  bool _scrollScheduled = false;
  bool _scrollForce = false;
  bool _scrollAnimate = false;

  @override
  void initState() {
    super.initState();
    // Initialize session state and listeners
    Future.microtask(() {
      ref.read(configProvider.notifier).refresh();
      ref.read(chatProvider.notifier).initSession(widget.sessionId);
    });
  }

  @override
  void dispose() {
    _textController.dispose();
    _scrollController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _scrollToBottom({bool force = false, bool animate = true}) {
    _scrollForce = _scrollForce || force;
    _scrollAnimate = _scrollAnimate || animate;
    if (_scrollScheduled) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      final doForce = _scrollForce;
      final doAnimate = _scrollAnimate;
      _scrollForce = false;
      _scrollAnimate = false;
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      final isNearBottom = (position.maxScrollExtent - position.pixels) <= 80;
      if (doForce || isNearBottom) {
        if (doAnimate) {
          _scrollController.animateTo(
            position.maxScrollExtent,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
          );
        } else if (position.maxScrollExtent > position.pixels) {
          _scrollController.jumpTo(position.maxScrollExtent);
        }
      }
    });
  }

  void _scrollToActiveMatch(
    Map<int, int> messageMatchOffsets,
    int totalMessages,
  ) {
    if (messageMatchOffsets.isEmpty) return;

    // Find which message contains _currentSearchIndex.
    // messageMatchOffsets[i] = start offset of matches for message i.
    // Message i owns match indices [offset, nextOffset).
    int targetMessageIndex = -1;
    final sortedEntries = messageMatchOffsets.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));

    for (int e = 0; e < sortedEntries.length; e++) {
      final startOffset = sortedEntries[e].value;
      final int endOffset = (e + 1 < sortedEntries.length)
          ? sortedEntries[e + 1].value
          : 999999;
      if (_currentSearchIndex >= startOffset &&
          _currentSearchIndex < endOffset) {
        targetMessageIndex = sortedEntries[e].key;
        break;
      }
    }

    if (targetMessageIndex == -1) return;

    final key = _messageKeys[targetMessageIndex];
    void ensureVisible() {
      if (key != null && key.currentContext != null) {
        Scrollable.ensureVisible(
          key.currentContext!,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
          alignment: 0.5,
        );
      }
    }

    if (key != null && key.currentContext != null) {
      ensureVisible();
    } else {
      if (_scrollController.hasClients) {
        final fraction =
            targetMessageIndex / (totalMessages == 0 ? 1 : totalMessages);
        final targetOffset =
            _scrollController.position.maxScrollExtent * fraction;
        _scrollController.jumpTo(targetOffset);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          ensureVisible();
        });
      }
    }
  }

  Future<void> _sendMessage(String text, List<PlatformFile> attachments) async {
    if (text.trim().isEmpty && attachments.isEmpty) return;

    // Handle direct UI commands (/agents, /swarm board) immediately without sending to LLM
    final parsedUiCommand = SlashCommandParser.parse(text);
    if (parsedUiCommand?.type == SlashCommandType.agents) {
      _textController.clear();
      ref.read(shellProvider.notifier).openAgentsManager();
      return;
    }
    if (parsedUiCommand?.type == SlashCommandType.swarmBoard) {
      _textController.clear();
      ref.read(shellProvider.notifier).setShowSwarmBoard(true, fullscreen: false);
      return;
    }

    final hitlNotifier = ref.read(hitlProvider.notifier);
    final hitlStatus = hitlNotifier.getStatus(widget.sessionId);

    // --- HITL DECLINED: block any confirmation attempt ---
    if (hitlStatus == HitlStatus.declined && isHitlConfirmation(text)) {
      // Show local security message, do NOT send to agent
      ref.read(chatProvider.notifier).addMessageEntry(widget.sessionId, {
        'role': 'error',
        'content':
            '🔒 **Nicht erlaubt aufgrund der Sicherheitseinstellungen.**\n\n'
            'Diese Aktion wurde von dir abgelehnt. Um sie erneut anzufordern, '
            'stelle die Frage neu und bestätige mit **JA**.',
        'timestamp': DateTime.now().toIso8601String(),
        'attachments': <dynamic>[],
      });
      _textController.clear();
      return;
    }

    // --- Normal send ---
    // If a new (non-confirmation) message is sent after decline, reset HITL state
    if (hitlStatus == HitlStatus.declined && !isHitlConfirmation(text)) {
      hitlNotifier.reset(widget.sessionId);
    }

    _textController.clear();
    final notifier = ref.read(chatProvider.notifier);

    final List<ChatAttachment> chatAttachments = [];
    for (final file in attachments) {
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) continue;
      chatAttachments.add(
        ChatAttachment(
          name: file.name,
          mimeType: AttachmentTypes.resolveMimeType(
            name: file.name,
            bytes: bytes,
          ),
          data: base64Encode(bytes),
        ),
      );
    }

    notifier.addMessageEntry(widget.sessionId, {
      'role': 'user',
      'content': text,
      'timestamp': DateTime.now().toIso8601String(),
      'attachments': chatAttachments.map((a) => a.toJson()).toList(),
    });
    notifier.setProcessing(widget.sessionId, true);
    _scrollToBottom(force: true);

    try {
      // Prefer session-specific model over global config
      final sessions = ref.read(sessionsProvider);
      final ChatSession? currentSession = sessions
          .where((s) => s.id == widget.sessionId)
          .firstOrNull;

      final AppConfig config = ref.read(configProvider);
      // Only an explicit session pin is sent along; otherwise the agent's own
      // defaults decide (they must not be frozen into the session here).
      final target = resolveSessionTarget(
        session: currentSession,
        config: config,
      );
      final sessionAgentId = currentSession?.agentId;
      final sessionWorkspaceId = currentSession != null
          ? currentSession.workspaceId
          : ref.read(workspacesProvider).activeWorkspaceId;

      await ref.read(gatewayClientProvider).call('agent.chat', {
        'content': text,
        'sessionId': widget.sessionId,
        'model': target.isPinned ? target.model : null,
        'provider': target.isPinned ? target.provider : null,
        if (sessionAgentId != null) 'agentId': sessionAgentId,
        if (sessionWorkspaceId != null && sessionWorkspaceId.isNotEmpty)
          'workspaceId': sessionWorkspaceId,
        'attachments': chatAttachments.map((a) => a.toJson()).toList(),
      });
    } catch (_) {}
  }

  void _stopProcessing() {
    ref.read(chatProvider.notifier).stop(widget.sessionId);
  }

  Future<void> _editTitle(String currentTitle) async {
    final newTitle = await AppAlertDialog.showTextInput(
      context: context,
      title: 'chat.edit_title'.tr(),
      initialValue: currentTitle,
      hintText: 'chat.edit_title_hint'.tr(),
    );

    if (newTitle != null &&
        newTitle.trim().isNotEmpty &&
        newTitle != currentTitle) {
      await ref
          .read(sessionsProvider.notifier)
          .setSessionTitle(widget.sessionId, newTitle.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    final chatSlice = ref.watch(
      chatProvider.select((states) {
        final s = states[widget.sessionId];
        return (
          messages: s?.messages ?? const <ChatMessage>[],
          isProcessing: s?.isProcessing ?? false,
          streamedForSearch:
              _searchQuery.isNotEmpty ? (s?.streamedContent ?? '') : '',
        );
      }),
    );
    final visibleMessages = chatSlice.messages
        .where((m) => !m.isSystem && !m.isHidden)
        .toList();

    int totalSearchMatches = 0;
    final Map<int, int> messageMatchOffsets = {};

    if (_searchQuery.isNotEmpty) {
      final queryRegex = RegExp(
        RegExp.escape(_searchQuery),
        caseSensitive: false,
      );
      for (int i = 0; i < visibleMessages.length; i++) {
        // Strip markdown syntax before counting so count matches what the user sees.
        final rawText = visibleMessages[i].content.replaceAll(
          RegExp(r'[*_`#~>\[\]()!]'),
          '',
        );
        final count = queryRegex.allMatches(rawText).length;
        if (count > 0) {
          messageMatchOffsets[i] = totalSearchMatches;
          totalSearchMatches += count;
        }
      }

      if (chatSlice.isProcessing && chatSlice.streamedForSearch.isNotEmpty) {
        final rawText = chatSlice.streamedForSearch.replaceAll(
          RegExp(r'[*_`#~>\[\]()!]'),
          '',
        );
        final count = queryRegex.allMatches(rawText).length;
        if (count > 0) {
          messageMatchOffsets[visibleMessages.length] = totalSearchMatches;
          totalSearchMatches += count;
        }
      }
    }

    if (_currentSearchIndex >= totalSearchMatches && totalSearchMatches > 0) {
      _currentSearchIndex = totalSearchMatches - 1;
    } else if (totalSearchMatches == 0) {
      _currentSearchIndex = 0;
    }

    final sessions = ref.watch(sessionsProvider);
    final ChatSession? currentSession = sessions
        .where((s) => s.id == widget.sessionId)
        .firstOrNull;
    final workspacesState = ref.watch(workspacesProvider);
    final effectiveWorkspaceId = currentSession != null
        ? currentSession.workspaceId
        : workspacesState.activeWorkspaceId;
    final activeWorkspace = (effectiveWorkspaceId != null &&
            effectiveWorkspaceId.isNotEmpty)
        ? workspacesState.projects
            .where((p) => p.id == effectiveWorkspaceId)
            .firstOrNull
        : null;

    // Auto-scroll on new messages (animated) or streaming growth (instant jump).
    ref.listen(
      chatProvider.select((states) {
        final s = states[widget.sessionId];
        return (
          messageCount: s?.messages.length ?? 0,
          streamLength: s?.streamedContent.length ?? 0,
        );
      }),
      (prev, next) {
        if (next.messageCount > (prev?.messageCount ?? 0)) {
          _scrollToBottom(force: true, animate: true);
        } else if (next.streamLength > (prev?.streamLength ?? 0)) {
          _scrollToBottom(force: false, animate: false);
        }
      },
    );

    final contentColumn = Column(
      children: [
        // Header
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: MouseRegion(
                  onEnter: (_) => setState(() => _isIconHovered = true),
                  onExit: (_) => setState(() => _isIconHovered = false),
                  cursor: SystemMouseCursors.click,
                  child: InkWell(
                    onTap: () => _editTitle(currentSession?.title ?? ''),
                    borderRadius: BorderRadius.circular(4),
                    hoverColor: Colors.transparent,
                    splashColor: Colors.transparent,
                    highlightColor: Colors.transparent,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 2,
                        horizontal: 4,
                      ), // Added padding for better hit target
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.edit_outlined,
                            color: _isIconHovered
                                ? AppColors.primary
                                : AppColors.textDim,
                            size: 15,
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  (currentSession?.title != null &&
                                          currentSession!.title!.trim().isNotEmpty)
                                      ? currentSession.title!
                                      : '${'chat.session_label'.tr()} ${widget.sessionId.length >= 8 ? widget.sessionId.substring(0, 8) : widget.sessionId}',
                                  style: const TextStyle(
                                    fontSize: AppConstants.fontSizeSubhead,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textMain,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if ((currentSession?.agentName != null &&
                                        currentSession!
                                            .agentName!
                                            .isNotEmpty) ||
                                    activeWorkspace != null ||
                                    workspacesState.projects.isNotEmpty ||
                                    (currentSession
                                            ?.approvedHitlSkills.isNotEmpty ??
                                        false)) ...[
                                  const SizedBox(height: 4),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (currentSession?.agentName != null &&
                                          currentSession!
                                              .agentName!
                                              .isNotEmpty)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: AppColors.primary
                                                .withValues(alpha: 0.1),
                                            border: Border.all(
                                              color: AppColors.primary
                                                  .withValues(alpha: 0.35),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                (currentSession.agentId !=
                                                            null &&
                                                        currentSession
                                                                .agentId !=
                                                            'default' &&
                                                        currentSession
                                                                .agentId !=
                                                            'default-agent')
                                                    ? Icons.hub_outlined
                                                    : Icons.smart_toy_outlined,
                                                size: 11,
                                                color: AppColors.primary,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                '${'chat.active_agent'.tr()}: ${currentSession.agentName!}',
                                                style: const TextStyle(
                                                  color: AppColors.primary,
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      _ActiveWorkspaceBadge(
                                        workspacesState: workspacesState,
                                        activeProject: activeWorkspace,
                                        onSelectWorkspace: (id) => ref
                                            .read(workspacesProvider.notifier)
                                            .activateWorkspaceAndSyncSession(id),
                                        onSelectGeneralChat: () => ref
                                            .read(workspacesProvider.notifier)
                                            .enterGeneralChatMode(),
                                      ),
                                      if (currentSession != null)
                                        for (final skill in currentSession
                                            .approvedHitlSkills)
                                          _SessionApprovedSkillChip(
                                            skill: skill,
                                            onRevoke: () => ref
                                                .read(sessionsProvider.notifier)
                                                .revokeSessionSkillApproval(
                                                  widget.sessionId,
                                                  skill.slug,
                                                ),
                                          ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  ModelInfoBadge(sessionId: widget.sessionId),
                  const SizedBox(height: 4),
                  if (currentSession != null &&
                      (currentSession.inputTokens > 0 ||
                          currentSession.outputTokens > 0)) ...[
                    Text(
                      'In: ${currentSession.inputTokens} | Out: ${currentSession.outputTokens}',
                      style: const TextStyle(
                        color: AppColors.textDim,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 4),
                  ],
                  const ConnectionStatusWidget(),
                ],
              ),
            ],
          ),
        ),

        // Search Bar
        if (_isSearchVisible)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            decoration: const BoxDecoration(
              color: AppColors.surface,
              border: Border(bottom: BorderSide(color: AppColors.border)),
            ),
            child: Row(
              children: [
                const Icon(Icons.search, size: 18, color: AppColors.textDim),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    focusNode: _searchFocusNode,
                    style: const TextStyle(fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'chat.search_hint'.tr(),
                      border: InputBorder.none,
                      isDense: true,
                    ),
                    onChanged: (val) {
                      setState(() {
                        _searchQuery = val;
                        _currentSearchIndex = 0;
                      });
                      // Scroll to first match when query changes
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        _scrollToActiveMatch(
                          messageMatchOffsets,
                          visibleMessages.length + 1,
                        );
                      });
                    },
                  ),
                ),
                if (_searchQuery.isNotEmpty) ...[
                  Text(
                    totalSearchMatches > 0
                        ? '${_currentSearchIndex + 1} / $totalSearchMatches'
                        : '0 / 0',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textDim,
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.keyboard_arrow_up, size: 18),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: totalSearchMatches > 0
                        ? () {
                            setState(() {
                              _currentSearchIndex =
                                  (_currentSearchIndex -
                                      1 +
                                      totalSearchMatches) %
                                  totalSearchMatches;
                            });
                            _scrollToActiveMatch(
                              messageMatchOffsets,
                              visibleMessages.length + 1,
                            );
                          }
                        : null,
                  ),
                  IconButton(
                    icon: const Icon(Icons.keyboard_arrow_down, size: 18),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: totalSearchMatches > 0
                        ? () {
                            setState(() {
                              _currentSearchIndex =
                                  (_currentSearchIndex + 1) %
                                  totalSearchMatches;
                            });
                            _scrollToActiveMatch(
                              messageMatchOffsets,
                              visibleMessages.length + 1,
                            );
                          }
                        : null,
                  ),
                  const SizedBox(width: 8),
                ],
                IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: () {
                    setState(() {
                      _isSearchVisible = false;
                      _searchQuery = '';
                      _searchController.clear();
                    });
                    _scrollToBottom();
                  },
                ),
              ],
            ),
          ),

        // Messages
        Expanded(
          child: SelectionArea(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              itemCount:
                  visibleMessages.length + (chatSlice.isProcessing ? 1 : 0),
              itemBuilder: (context, index) {
                _messageKeys[index] ??= GlobalKey();
                final key = _messageKeys[index];

                if (index == visibleMessages.length) {
                  final streamingTarget = resolveSessionTarget(
                    session: currentSession,
                    config: ref.read(configProvider),
                  );

                  return RepaintBoundary(
                    child: _StreamingMessageItem(
                      containerKey: key,
                      sessionId: widget.sessionId,
                      agentId: currentSession?.agentId,
                      model: streamingTarget.model,
                      provider: streamingTarget.provider,
                      searchQuery: _searchQuery,
                      matchStartIndex: messageMatchOffsets[index] ?? 0,
                      activeMatchIndex: _currentSearchIndex,
                    ),
                  );
                }
                final m = visibleMessages[index];
                final isLatest =
                    !chatSlice.isProcessing &&
                    index == visibleMessages.length - 1;
                return RepaintBoundary(
                  child: Container(
                    key: key,
                    child: MessageBubble(
                      role: m.role,
                      content: m.content,
                      metadata: m.metadata,
                      timestamp: m.timestamp,
                      attachments: m.attachments,
                      sessionId: widget.sessionId,
                      searchQuery: _searchQuery,
                      matchStartIndex: messageMatchOffsets[index] ?? 0,
                      activeMatchIndex: _currentSearchIndex,
                      isLatestMessage: isLatest,
                    ),
                  ),
                );
              },
            ),
          ),
        ),

        // Input
        ChatInputField(
          controller: _textController,
          onSend: _sendMessage,
          onStop: _stopProcessing,
          isProcessing: chatSlice.isProcessing,
          sessionId: widget.sessionId,
          onImmediateCommand: (cmd) => _sendMessage(cmd, const []),
        ),
      ],
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
          setState(() => _isSearchVisible = true);
          _searchFocusNode.requestFocus();
        },
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () {
          setState(() => _isSearchVisible = true);
          _searchFocusNode.requestFocus();
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_isSearchVisible) {
            setState(() {
              _isSearchVisible = false;
              _searchQuery = '';
              _searchController.clear();
            });
          }
        },
      },
      child: Focus(autofocus: true, child: contentColumn),
    );
  }
}

class _StreamingMessageItem extends ConsumerWidget {
  const _StreamingMessageItem({
    required this.containerKey,
    required this.sessionId,
    required this.agentId,
    required this.model,
    required this.provider,
    required this.searchQuery,
    required this.matchStartIndex,
    required this.activeMatchIndex,
  });

  final Key? containerKey;
  final String sessionId;
  final String? agentId;
  final String? model;
  final String? provider;
  final String searchQuery;
  final int matchStartIndex;
  final int activeMatchIndex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final streaming = ref.watch(
      chatProvider.select((states) {
        final s = states[sessionId];
        return (
          content: s?.streamedContent ?? '',
          activity: s?.activity,
        );
      }),
    );

    return Container(
      key: containerKey,
      child: MessageBubble(
        role: 'assistant',
        content: streaming.content,
        isStreaming: true,
        metadata: {
          'agentId': agentId,
          'model': ?model,
          'provider': ?provider,
        },
        activity: streaming.activity,
        sessionId: sessionId,
        searchQuery: searchQuery,
        matchStartIndex: matchStartIndex,
        activeMatchIndex: activeMatchIndex,
      ),
    );
  }
}

class _ActiveWorkspaceBadge extends StatelessWidget {
  const _ActiveWorkspaceBadge({
    required this.workspacesState,
    required this.activeProject,
    required this.onSelectWorkspace,
    required this.onSelectGeneralChat,
  });

  static const String _generalMenuValue = '__general__';

  final WorkspacesState workspacesState;
  final WorkspaceProject? activeProject;
  final Future<void> Function(String id) onSelectWorkspace;
  final Future<void> Function() onSelectGeneralChat;

  @override
  Widget build(BuildContext context) {
    final active = activeProject;
    final isGeneralMode = active == null;
    final displayName = isGeneralMode
        ? 'workspaces.general_chat_badge'.tr()
        : (active.isDefault ? 'workspaces.default_name'.tr() : active.name);
    final branchSuffix = (!isGeneralMode &&
            active.isGitRepo &&
            active.gitBranch != null &&
            active.gitBranch!.isNotEmpty)
        ? ' · ${active.gitBranch}'
        : '';
    final projects = workspacesState.projects;

    return Tooltip(
      message: isGeneralMode
          ? 'workspaces.general_chat_tooltip'.tr()
          : (active.rootPath.isNotEmpty
              ? active.rootPath
              : '~/.ghost/workspace'),
      child: PopupMenuButton<String>(
        key: const ValueKey('chat_active_workspace_badge'),
        tooltip: 'workspaces.switch_tooltip'.tr(),
        color: AppColors.surface,
        padding: EdgeInsets.zero,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.zero,
          side: BorderSide(color: AppColors.border),
        ),
        onSelected: (value) {
          if (value == _generalMenuValue) {
            onSelectGeneralChat();
          } else {
            onSelectWorkspace(value);
          }
        },
        itemBuilder: (ctx) => [
          PopupMenuItem<String>(
            value: _generalMenuValue,
            child: Row(
              children: [
                Icon(
                  isGeneralMode ? Icons.check : Icons.chat_bubble_outline,
                  size: 14,
                  color: isGeneralMode ? AppColors.primary : AppColors.textDim,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'workspaces.general_chat_badge'.tr(),
                    style: TextStyle(
                      color:
                          isGeneralMode ? AppColors.primary : AppColors.textMain,
                      fontSize: 12,
                      fontWeight:
                          isGeneralMode ? FontWeight.w800 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (projects.isNotEmpty) const PopupMenuDivider(height: 1),
          ...projects.map((proj) {
            final isSelected = !isGeneralMode && proj.id == active.id;
            final label =
                proj.isDefault ? 'workspaces.default_name'.tr() : proj.name;
            return PopupMenuItem<String>(
              value: proj.id,
              child: Row(
                children: [
                  Icon(
                    isSelected
                        ? Icons.check
                        : (proj.isDefault
                            ? Icons.home_work_outlined
                            : Icons.folder_outlined),
                    size: 14,
                    color: isSelected ? AppColors.primary : AppColors.textDim,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        color:
                            isSelected ? AppColors.primary : AppColors.textMain,
                        fontSize: 12,
                        fontWeight:
                            isSelected ? FontWeight.w800 : FontWeight.w500,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (proj.isGitRepo && proj.gitBranch != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      proj.gitBranch!,
                      style: const TextStyle(
                        color: AppColors.textDim,
                        fontSize: 10,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ],
              ),
            );
          }),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border.all(
              color: (!isGeneralMode && !active.exists)
                  ? AppColors.warning
                  : AppColors.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isGeneralMode
                    ? Icons.chat_bubble_outline
                    : (!active.exists
                        ? Icons.warning_amber_rounded
                        : (active.isDefault
                            ? Icons.home_work_outlined
                            : Icons.code)),
                size: 11,
                color: (!isGeneralMode && !active.exists)
                    ? AppColors.warning
                    : (isGeneralMode ? AppColors.textDim : AppColors.textMain),
              ),
              const SizedBox(width: 4),
              Text(
                '$displayName$branchSuffix',
                style: TextStyle(
                  color:
                      isGeneralMode ? AppColors.textDim : AppColors.textMain,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 2),
              const Icon(
                Icons.keyboard_arrow_down,
                size: 12,
                color: AppColors.textDim,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SessionApprovedSkillChip extends StatelessWidget {
  const _SessionApprovedSkillChip({
    required this.skill,
    required this.onRevoke,
  });

  final SessionSkillApprovalInfo skill;
  final VoidCallback onRevoke;

  @override
  Widget build(BuildContext context) {
    final label = skill.name.trim().isNotEmpty ? skill.name : skill.slug;
    return Tooltip(
      message: 'chat.session_skill_approved_tooltip'.tr(
        namedArgs: {'skill': label},
      ),
      child: Container(
        key: ValueKey('session_skill_chip_${skill.slug}'),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.verified_user_outlined,
              size: 11,
              color: AppColors.textDim,
            ),
            const SizedBox(width: 4),
            Text(
              skill.slug,
              style: const TextStyle(
                color: AppColors.textMain,
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 4),
            Tooltip(
              message: 'chat.revoke_skill_approval_tooltip'.tr(
                namedArgs: {'skill': label},
              ),
              child: InkWell(
                key: ValueKey('revoke_session_skill_${skill.slug}'),
                onTap: onRevoke,
                hoverColor: Colors.transparent,
                splashColor: Colors.transparent,
                highlightColor: Colors.transparent,
                child: const Padding(
                  padding: EdgeInsets.all(1),
                  child: Icon(
                    Icons.close,
                    size: 11,
                    color: AppColors.textDim,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
