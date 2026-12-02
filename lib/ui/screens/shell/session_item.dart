import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_localization/easy_localization.dart';
import '../../../core/constants.dart';
import '../../../providers/gateway_provider.dart';
import '../../../providers/chat_provider.dart';
import 'session_model_dialog.dart';
import '../../widgets/app_dialogs.dart';

/// Formats [timestamp] as a compact relative time label (`now`, `51m`, `2h`,
/// `12d`, `1y`) matching the sidebar chat list style.
String formatCompactRelativeTime(DateTime? timestamp, {DateTime? now}) {
  if (timestamp == null) return '';
  final ref = now ?? DateTime.now();
  final diff = ref.difference(timestamp.toLocal());
  if (diff.isNegative || diff.inSeconds < 60) return 'now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m';
  if (diff.inHours < 24) return '${diff.inHours}h';
  if (diff.inDays < 365) return '${diff.inDays}d';
  return '${diff.inDays ~/ 365}y';
}

class SessionItem extends ConsumerStatefulWidget {
  const SessionItem({
    super.key,
    required this.id,
    required this.data,
    required this.onTap,
    required this.onDeleted,
    this.isPending = false,
    this.isActive = false,
  });
  final String id;
  final dynamic data;
  final bool isPending;
  final bool isActive;
  final VoidCallback onTap;
  final VoidCallback onDeleted;

  @override
  ConsumerState<SessionItem> createState() => _SessionItemState();
}

class _SessionItemState extends ConsumerState<SessionItem> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final messageCount = (widget.data['messageCount'] as int?) ?? 0;
    final channelType = widget.data['channelType'] as String?;
    final rawTitle = widget.data['title'] as String?;
    final lastActiveRaw = widget.data['lastActiveAt'] as String?;
    final createdAtRaw = widget.data['createdAt'] as String?;
    final timestamp = (lastActiveRaw != null
            ? DateTime.tryParse(lastActiveRaw)
            : null) ??
        (createdAtRaw != null ? DateTime.tryParse(createdAtRaw) : null);
    final isNewEmpty = widget.isPending ||
        (messageCount == 0 && (rawTitle == null || rawTitle.trim().isEmpty));
    final timeLabel = formatCompactRelativeTime(
      timestamp ?? (isNewEmpty ? DateTime.now() : null),
    );

    final config = ref.watch(configProvider);
    String? cronTitle;
    if (widget.id.startsWith('cron_')) {
      final agentId = widget.id.replaceFirst('cron_', '');
      final agent = config.customAgents
          .where((a) => a.id == agentId)
          .firstOrNull;
      if (agent != null && agent.cronMessage.isNotEmpty) {
        cronTitle = agent.cronMessage;
      }
    }

    final shortId = widget.id.length >= 8 ? widget.id.substring(0, 8) : widget.id;
    String displayTitle;
    if (rawTitle != null && rawTitle.trim().isNotEmpty) {
      displayTitle = rawTitle.trim();
    } else if (cronTitle != null) {
      displayTitle = cronTitle;
    } else if (isNewEmpty) {
      displayTitle = 'common.new_chat'.tr();
    } else {
      displayTitle = '${'chat.session_label'.tr()} $shortId';
    }

    if (channelType != null &&
        channelType != 'gateway' &&
        channelType != 'system' &&
        channelType != 'automation') {
      if (channelType == 'telegram') {
        displayTitle += ' (Telegram)';
      } else if (channelType == 'googleChat') {
        displayTitle += ' (Google Chat)';
      } else {
        displayTitle +=
            ' (${channelType[0].toUpperCase()}${channelType.substring(1)})';
      }
    }

    final highlight = widget.isActive || _isHovered;

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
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
                margin: const EdgeInsets.only(
                  left: AppConstants.sidebarPaddingHorizontal,
                ),
                padding: const EdgeInsets.fromLTRB(
                  8,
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
                      child: Text(
                        displayTitle,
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
                    if (!widget.isPending && _isHovered) ...[
                      const SizedBox(width: 4),
                      _DeleteButton(
                        sessionId: widget.id,
                        onDeleted: widget.onDeleted,
                      ),
                      _ModelPickerButton(
                        sessionId: widget.id,
                        sessionData: widget.data,
                      ),
                    ] else if (timeLabel.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Text(
                        timeLabel,
                        style: const TextStyle(
                          color: AppColors.textDim,
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.isActive)
                Positioned(
                  left: AppConstants.sidebarPaddingHorizontal,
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

class _DeleteButton extends ConsumerStatefulWidget {
  const _DeleteButton({required this.sessionId, required this.onDeleted});
  final String sessionId;
  final VoidCallback onDeleted;

  @override
  ConsumerState<_DeleteButton> createState() => _DeleteButtonState();
}

class _DeleteButtonState extends ConsumerState<_DeleteButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: IconButton(
        icon: const Icon(Icons.delete_outline_rounded, size: 12),
        color: _isHovered ? AppColors.error : AppColors.textDim,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
        onPressed: () async {
          final chatNotifier = ref.read(chatProvider.notifier);
          final sessionsNotifier = ref.read(sessionsProvider.notifier);
          final sessionId = widget.sessionId;
          final onDeleted = widget.onDeleted;
          final confirmed = await AppAlertDialog.showConfirmation(
            context: context,
            title: 'chat.delete_session_title'.tr(),
            content: 'chat.delete_session_content'.tr(),
            confirmLabel: 'common.delete'.tr(),
            isDestructive: true,
          );

          if (confirmed == true) {
            chatNotifier.removeSession(sessionId);
            unawaited(sessionsNotifier.deleteSession(sessionId));
            onDeleted();
          }
        },
        tooltip: 'chat.delete_session_tooltip'.tr(),
      ),
    );
  }
}

class _ModelPickerButton extends ConsumerStatefulWidget {
  const _ModelPickerButton({
    required this.sessionId,
    required this.sessionData,
  });
  final String sessionId;
  final dynamic sessionData;

  @override
  ConsumerState<_ModelPickerButton> createState() => _ModelPickerButtonState();
}

class _ModelPickerButtonState extends ConsumerState<_ModelPickerButton> {
  bool _isHovered = false;

  void _showPicker() {
    showDialog<void>(
      context: context,
      builder: (context) => SessionModelDialog(
        sessionId: widget.sessionId,
        currentModel: widget.sessionData['model'] as String?,
        currentProvider: widget.sessionData['provider'] as String?,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: IconButton(
        icon: const Icon(Icons.smart_toy_outlined, size: 12),
        color: _isHovered ? Colors.greenAccent : AppColors.textDim,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
        onPressed: _showPicker,
        tooltip: 'chat.change_model_tooltip'.tr(),
      ),
    );
  }
}

// NOTE: _SessionModelDialog remains in shell_screen.dart for now or can be moved too.
// For now I'll just import it or move it to a shared place if needed.
// Actually, I'll move _SessionModelDialog to shell_screen.dart as a public widget or move it here.
// To keep things simple, I'll move it here.
