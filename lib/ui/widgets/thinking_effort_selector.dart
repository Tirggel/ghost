import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../core/models/config_models.dart';
import 'app_styles.dart';

/// Human-readable localized label for a [ThinkingEffort] value.
String thinkingEffortDisplayLabel(ThinkingEffort effort) {
  switch (effort) {
    case ThinkingEffort.auto:
      return 'chat.thinking_effort.auto'.tr();
    case ThinkingEffort.off:
      return 'chat.thinking_effort.off'.tr();
    case ThinkingEffort.minimal:
      return 'chat.thinking_effort.minimal'.tr();
    case ThinkingEffort.low:
      return 'chat.thinking_effort.low'.tr();
    case ThinkingEffort.medium:
      return 'chat.thinking_effort.medium'.tr();
    case ThinkingEffort.high:
      return 'chat.thinking_effort.high'.tr();
    case ThinkingEffort.xhigh:
      return 'chat.thinking_effort.xhigh'.tr();
  }
}

/// Monolith segmented control for choosing a model's thinking / reasoning
/// effort level. Automatically hides itself when [support.supported] is false.
class ThinkingEffortSelector extends StatelessWidget {
  const ThinkingEffortSelector({
    super.key,
    required this.support,
    required this.value,
    required this.onChanged,
    this.label = 'chat.thinking_effort.label',
    this.bottomSpacing = AppConstants.settingsElementSpacing,
  });

  final ThinkingSupport support;
  final String value;
  final ValueChanged<String> onChanged;
  final String? label;
  final double bottomSpacing;

  @override
  Widget build(BuildContext context) {
    context.locale;
    if (!support.supported || support.levels.isEmpty) {
      return const SizedBox.shrink();
    }

    final parsed = ThinkingEffort.fromString(value);
    final active = parsed == ThinkingEffort.auto
        ? ThinkingEffort.auto
        : support.clamp(parsed);
    final options = <ThinkingEffort>[
      ThinkingEffort.auto,
      ...support.levels,
    ];

    return Padding(
      padding: EdgeInsets.only(bottom: bottomSpacing),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (label != null && label!.isNotEmpty)
                Expanded(child: AppFormLabel(label!)),
              if (support.defaultLevel != ThinkingEffort.auto)
                Text(
                  'chat.thinking_effort.default_hint'.tr(
                    namedArgs: {
                      'level': thinkingEffortDisplayLabel(support.defaultLevel),
                    },
                  ),
                  style: const TextStyle(
                    fontSize: AppConstants.fontSizeCaption,
                    color: AppColors.textDim,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: AppColors.background,
              border: Border.all(color: AppColors.border, width: 1.0),
            ),
            child: Wrap(
              children: options.map((option) {
                final selected = option == active;
                return MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => onChanged(option.id),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? AppColors.primary
                            : Colors.transparent,
                        border: Border(
                          right: BorderSide(
                            color: AppColors.border.withValues(alpha: 0.7),
                            width: 0.5,
                          ),
                        ),
                      ),
                      child: Text(
                        thinkingEffortDisplayLabel(option),
                        style: TextStyle(
                          fontSize: AppConstants.fontSizeSmall,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w500,
                          color: selected
                              ? AppColors.black
                              : AppColors.textMain,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}
