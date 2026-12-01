import 'package:material_ui/material_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import '../../../core/constants.dart';

class SidebarHeader extends StatelessWidget {
  const SidebarHeader({
    super.key,
    required this.searchController,
    this.showChatFunctions = true,
    this.searchPlaceholder,
    this.searchQuery = '',
  });
  final TextEditingController searchController;
  final bool showChatFunctions;
  final String? searchPlaceholder;
  final String searchQuery;

  @override
  Widget build(BuildContext context) {
    final hasQuery = searchQuery.isNotEmpty || searchController.text.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppConstants.sidebarPaddingHorizontal,
        vertical: AppConstants.sidebarPaddingVertical,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  color: AppColors.transparent,
                  borderRadius: BorderRadius.circular(4),
                ),
                padding: const EdgeInsets.all(4),
                child: Image.asset(
                  'assets/icons/logo/ghost.png',
                  errorBuilder: (context, error, stackTrace) => const Center(
                    child: Icon(
                      Icons.terminal_rounded,
                      color: AppColors.black,
                      size: 20,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppConstants.appName.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 2.0,
                      color: AppColors.primary,
                      height: 1.1,
                    ),
                  ),
                  Text(
                    AppConstants.appVersion,
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textDim.withValues(alpha: 0.8),
                      letterSpacing: 0.5,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (showChatFunctions) ...[
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('sidebar_search_field'),
              controller: searchController,
              style: const TextStyle(color: AppColors.white, fontSize: 13),
              decoration: InputDecoration(
                hintText:
                    searchPlaceholder ?? 'sidebar.search_placeholder'.tr(),
                hintStyle: TextStyle(
                  color: AppColors.textDim.withValues(alpha: 0.6),
                  fontSize: 13,
                ),
                prefixIcon: const Icon(
                  Icons.search,
                  size: 18,
                  color: AppColors.textDim,
                ),
                suffixIcon: hasQuery
                    ? IconButton(
                        icon: const Icon(
                          Icons.clear,
                          size: 16,
                          color: AppColors.textDim,
                        ),
                        onPressed: () => searchController.clear(),
                      )
                    : null,
                filled: true,
                fillColor: AppColors.border.withValues(alpha: 0.5),
                contentPadding: const EdgeInsets.symmetric(vertical: 0),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(
                    AppConstants.buttonBorderRadius,
                  ),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(
                    AppConstants.buttonBorderRadius,
                  ),
                  borderSide: const BorderSide(color: AppColors.border, width: 1),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(
                    AppConstants.buttonBorderRadius,
                  ),
                  borderSide: const BorderSide(
                    color: AppColors.primary,
                    width: 1,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
