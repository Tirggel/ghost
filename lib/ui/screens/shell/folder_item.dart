import 'package:material_ui/material_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import '../../../core/constants.dart';

class FolderItem extends StatefulWidget {
  const FolderItem({
    super.key,
    required this.agentName,
    required this.isCollapsed,
    required this.onToggle,
    required this.children,
    this.agentKey,
    this.onNewChat,
    this.onDelete,
    this.isDefaultAgent = false,
    this.isHighlighted = false,
    this.sessionCount = 0,
  });

  final String agentName;
  final String? agentKey;
  final bool isCollapsed;
  final VoidCallback onToggle;
  final VoidCallback? onNewChat;
  final VoidCallback? onDelete;
  final List<Widget> children;
  final bool isDefaultAgent;
  final bool isHighlighted;
  final int sessionCount;

  @override
  State<FolderItem> createState() => _FolderItemState();
}

class _FolderItemState extends State<FolderItem> {
  bool _isGroupHovered = false;
  bool _isHovered = false;
  bool _newChatHovered = false;
  bool _deleteHovered = false;

  @override
  Widget build(BuildContext context) {
    final highlight = widget.isHighlighted || _isHovered;
    final keySlug = widget.agentKey ?? widget.agentName;

    return MouseRegion(
      onEnter: (_) => setState(() => _isGroupHovered = true),
      onExit: (_) => setState(() {
        _isGroupHovered = false;
        _isHovered = false;
        _newChatHovered = false;
        _deleteHovered = false;
      }),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
        // Monolith Agent Tree Header
        MouseRegion(
          onEnter: (_) => setState(() => _isHovered = true),
          onExit: (_) => setState(() {
            _isHovered = false;
            _newChatHovered = false;
            _deleteHovered = false;
          }),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: ValueKey('agent_toggle_$keySlug'),
              onTap: widget.onToggle,
              splashColor: AppColors.primary.withValues(alpha: 0.08),
              highlightColor: Colors.transparent,
              child: Stack(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    height: 36,
                    padding: const EdgeInsets.fromLTRB(
                      AppConstants.sidebarPaddingHorizontal - 2,
                      0,
                      AppConstants.sidebarPaddingHorizontal - 4,
                      0,
                    ),
                    decoration: BoxDecoration(
                      color: highlight ? AppColors.surface : Colors.transparent,
                      borderRadius: BorderRadius.circular(
                        AppConstants.buttonBorderRadius,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          widget.isCollapsed
                              ? Icons.keyboard_arrow_right
                              : Icons.keyboard_arrow_down,
                          size: 14,
                          color: widget.isHighlighted
                              ? AppColors.primary
                              : AppColors.textDim,
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          widget.isDefaultAgent
                              ? Icons.smart_toy_outlined
                              : Icons.hub_outlined,
                          size: 14,
                          color: widget.isHighlighted
                              ? AppColors.primary
                              : (_isHovered
                                  ? AppColors.white
                                  : AppColors.textDim),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  widget.agentName,
                                  style: TextStyle(
                                    color: widget.isHighlighted
                                        ? AppColors.primary
                                        : (_isHovered
                                            ? AppColors.white
                                            : AppColors.textDim),
                                    fontSize: AppConstants.fontSizeSidebarLabel,
                                    fontWeight: widget.isHighlighted
                                        ? FontWeight.w900
                                        : FontWeight.w600,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (widget.isDefaultAgent) ...[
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
                                    'workspaces.default_tag'.tr().toUpperCase(),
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
                        ),
                        if (_isGroupHovered) ...[
                          if (widget.onNewChat != null) ...[
                            const SizedBox(width: 4),
                            MouseRegion(
                              onEnter: (_) =>
                                  setState(() => _newChatHovered = true),
                              onExit: (_) =>
                                  setState(() => _newChatHovered = false),
                              child: IconButton(
                                key: ValueKey('agent_new_chat_$keySlug'),
                                icon: const Icon(Icons.add, size: 14),
                                color: _newChatHovered
                                    ? AppColors.primary
                                    : AppColors.textDim,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 20,
                                  minHeight: 20,
                                ),
                                tooltip: 'sidebar.new_chat_with_agent'.tr(),
                                onPressed: widget.onNewChat,
                              ),
                            ),
                          ],
                          if (widget.onDelete != null &&
                              widget.sessionCount > 0) ...[
                            if (widget.onNewChat == null)
                              const SizedBox(width: 4),
                            MouseRegion(
                              onEnter: (_) =>
                                  setState(() => _deleteHovered = true),
                              onExit: (_) =>
                                  setState(() => _deleteHovered = false),
                              child: IconButton(
                                key: ValueKey('agent_delete_folder_$keySlug'),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 13,
                                ),
                                color: _deleteHovered
                                    ? AppColors.error
                                    : AppColors.textDim,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 20,
                                  minHeight: 20,
                                ),
                                tooltip: 'sidebar.delete_folder_tooltip'.tr(),
                                onPressed: widget.onDelete,
                              ),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                  if (widget.isHighlighted)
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
        // Folder content (Sessions)
        if (!widget.isCollapsed && widget.children.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: widget.children,
          ),
        ],
      ),
    );
  }
}
