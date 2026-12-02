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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            AppConstants.sidebarPaddingHorizontal,
            AppConstants.sidebarPaddingVertical,
            AppConstants.sidebarPaddingHorizontal,
            showChatFunctions ? 12 : AppConstants.sidebarPaddingVertical,
          ),
          child: Row(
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
        ),
        if (showChatFunctions) ...[
          SizedBox(
            height: 36,
            width: double.infinity,
            child: TextField(
              key: const ValueKey('sidebar_search_field'),
              controller: searchController,
              textAlignVertical: TextAlignVertical.center,
              style: const TextStyle(
                color: AppColors.textMain,
                fontSize: AppConstants.fontSizeSidebarLabel,
              ),
              decoration: InputDecoration(
                isDense: true,
                hintText:
                    searchPlaceholder ?? 'sidebar.search_placeholder'.tr(),
                hintStyle: TextStyle(
                  color: AppColors.textDim.withValues(alpha: 0.7),
                  fontSize: AppConstants.fontSizeSidebarLabel,
                ),
                prefixIcon: const Padding(
                  padding: EdgeInsets.only(
                    left: AppConstants.sidebarPaddingHorizontal - 2,
                    right: 8,
                  ),
                  child: Icon(
                    Icons.search,
                    size: 14,
                    color: AppColors.textDim,
                  ),
                ),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 0,
                  minHeight: 36,
                ),
                suffixIcon: hasQuery
                    ? IconButton(
                        icon: const Icon(
                          Icons.clear,
                          size: 14,
                          color: AppColors.textDim,
                        ),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 36,
                        ),
                        onPressed: () => searchController.clear(),
                      )
                    : null,
                suffixIconConstraints: const BoxConstraints(
                  minWidth: 32,
                  minHeight: 36,
                ),
                filled: true,
                fillColor: AppColors.surface.withValues(alpha: 0.6),
                contentPadding: const EdgeInsets.symmetric(
                  vertical: 0,
                  horizontal: 8,
                ),
                border: const OutlineInputBorder(
                  borderRadius: BorderRadius.zero,
                  borderSide: BorderSide.none,
                ),
                enabledBorder: const OutlineInputBorder(
                  borderRadius: BorderRadius.zero,
                  borderSide: BorderSide(color: AppColors.border, width: 1),
                ),
                focusedBorder: const OutlineInputBorder(
                  borderRadius: BorderRadius.zero,
                  borderSide: BorderSide(color: AppColors.primary, width: 1),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}
