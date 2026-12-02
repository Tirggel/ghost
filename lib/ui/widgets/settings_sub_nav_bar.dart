import 'package:material_ui/material_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import '../../../core/constants.dart';

class SettingsSubNavBar extends StatelessWidget {

  const SettingsSubNavBar({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onTap,
  });
  final List<String> items;
  final int currentIndex;
  final void Function(int) onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
        AppConstants.settingsPagePadding,
        AppConstants.settingsTopPadding,
        AppConstants.settingsPagePadding,
        0,
      ),
      decoration: const BoxDecoration(
        border: Border(
          bottom: BorderSide(color: AppColors.border, width: 1),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: items.asMap().entries.map((entry) {
            final index = entry.key;
            final label = entry.value;
            final isActive = index == currentIndex;

            return _SubNavItem(
              label: label.tr(),
              isActive: isActive,
              onTap: () => onTap(index),
              isLast: index == items.length - 1,
            );
          }).toList(),
        ),
      ),
    );
  }
}

class _SubNavItem extends StatefulWidget {

  const _SubNavItem({
    required this.label,
    required this.isActive,
    required this.onTap,
    this.isLast = false,
  });
  final String label;
  final bool isActive;
  final VoidCallback onTap;
  final bool isLast;

  @override
  State<_SubNavItem> createState() => _SubNavItemState();
}

class _SubNavItemState extends State<_SubNavItem> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final bool highlight = widget.isActive || _isHovered;

    return Padding(
      padding: EdgeInsets.only(right: widget.isLast ? 0 : 22),
      child: MouseRegion(
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.only(top: 4, bottom: 9),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: widget.isActive
                      ? AppColors.primary
                      : (_isHovered
                            ? AppColors.textDim.withValues(alpha: 0.45)
                            : AppColors.transparent),
                  width: 1.5,
                ),
              ),
            ),
            child: Text(
              widget.label,
              style: TextStyle(
                color: highlight ? AppColors.primary : AppColors.textDim,
                fontSize: AppConstants.fontSizeSidebarLabel,
                fontWeight: widget.isActive ? FontWeight.w600 : FontWeight.w500,
                letterSpacing: 0.2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
