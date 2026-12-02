import 'package:material_ui/material_ui.dart';
import '../../core/constants.dart';
import 'app_styles.dart';

/// A reusable selectable card component used for list items in the settings UI.
/// Follows the "Ghost Minimalist Noir" design system with square corners.
class AppSelectableCard extends StatelessWidget {
  const AppSelectableCard({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.isSelected = false,
    this.onTap,
    this.margin = const EdgeInsets.only(bottom: 6),
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final bool isSelected;
  final VoidCallback? onTap;
  final EdgeInsets margin;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return AppHoverCard(
      isSelected: false, // Let hover control the background color
      onTap: onTap ?? () {},
      margin: margin,
      padding: padding,
      child: Row(
        children: [
          if (leading != null) ...[
            SizedBox(width: 32, child: Center(child: leading!)),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                title,
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  subtitle!,
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
        ],
      ),
    );
  }
}
