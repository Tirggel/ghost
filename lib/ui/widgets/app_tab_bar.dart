import 'package:material_ui/material_ui.dart';
import '../../core/constants.dart';

class AppTabBar extends StatelessWidget implements PreferredSizeWidget {
  const AppTabBar({
    super.key,
    required this.controller,
    required this.tabs,
    this.onTap,
    this.isScrollable = false,
  });

  final TabController controller;
  final List<Widget> tabs;
  final ValueChanged<int>? onTap;
  final bool isScrollable;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.background,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: TabBar(
        controller: controller,
        isScrollable: isScrollable,
        tabAlignment: isScrollable ? TabAlignment.start : null,
        labelColor: AppColors.primary,
        unselectedLabelColor: AppColors.textDim,
        labelStyle: const TextStyle(
          fontSize: AppConstants.fontSizeSidebarLabel,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
        unselectedLabelStyle: const TextStyle(
          fontSize: AppConstants.fontSizeSidebarLabel,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.2,
        ),
        indicatorColor: AppColors.primary,
        dividerColor: AppColors.transparent,
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: BoxDecoration(
          color: AppColors.surface.withValues(alpha: 0.6),
          border: const Border(
            bottom: BorderSide(color: AppColors.primary, width: 2),
          ),
        ),
        overlayColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.hovered)) {
            return AppColors.surface.withValues(alpha: 0.5);
          }
          return null;
        }),
        onTap: onTap,
        tabs: tabs,
      ),
    );
  }

  @override
  Size get preferredSize => const Size.fromHeight(38.0);
}
