// ---------------------------------------------------------------------------
// app_styles.dart — Shared form widgets & style helpers
//
// Use these instead of local _textInput / _inputDec / _sectionHeader etc.
// in both setup_wizard_screen.dart and shell_screen.dart.
// ---------------------------------------------------------------------------

import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
export 'app_unified_picker.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import 'settings_sub_nav_bar.dart';
import 'app_snackbar.dart';

// ---------------------------------------------------------------------------
// AppInputDecoration
// ---------------------------------------------------------------------------

/// Canonical input decoration used for all labelled form fields (dropdowns,
/// text fields with floating labels).
class AppInputDecoration {
  const AppInputDecoration._();

  static InputDecoration standard(String label) {
    return InputDecoration(
      labelText: label,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      filled: true,
      fillColor: AppColors.background,
      isDense: true,
      labelStyle: const TextStyle(
        color: AppColors.textDim,
        fontSize: AppConstants.fontSizeSmall,
      ),
      enabledBorder: const OutlineInputBorder(
        borderRadius: BorderRadius.zero,
        borderSide: BorderSide(color: AppColors.border),
      ),
      focusedBorder: const OutlineInputBorder(
        borderRadius: BorderRadius.zero,
        borderSide: BorderSide(color: AppColors.primary),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
    );
  }

  /// Compact decoration for fields without a floating label (hint-only).
  static InputDecoration compact({
    String? hint,
    Widget? prefixIcon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      hintText: (hint != null && hint.isNotEmpty) ? hint : null,
      hintStyle: const TextStyle(
        color: AppColors.textDim,
        fontSize: AppConstants.fontSizeSmall,
      ),
      isDense: true,
      filled: true,
      fillColor: AppColors.background,
      border: const OutlineInputBorder(
        borderRadius: BorderRadius.zero,
        borderSide: BorderSide(color: AppColors.border),
      ),
      enabledBorder: const OutlineInputBorder(
        borderRadius: BorderRadius.zero,
        borderSide: BorderSide(color: AppColors.border),
      ),
      focusedBorder: const OutlineInputBorder(
        borderRadius: BorderRadius.zero,
        borderSide: BorderSide(color: AppColors.primary),
      ),
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
    );
  }
}

// ---------------------------------------------------------------------------
// AppFormLabel
// ---------------------------------------------------------------------------

/// Small label rendered above form fields — matches the sidebar's calm precision.
///
/// [text] must be an easy_localization key, not an already translated string.
class AppFormLabel extends StatelessWidget {
  const AppFormLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    // Watch context.locale to ensure rebuild on language change
    context.locale;

    return Text(
      text.isEmpty ? '' : text.tr(),
      style: const TextStyle(
        color: AppColors.textDim,
        fontSize: AppConstants.fontSizeCaption,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.2,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// AppFormField
// ---------------------------------------------------------------------------

/// A labelled text field consistent across wizard and settings.
///
/// Usage:
/// ```dart
/// AppFormField.text(
///   controller: _nameController,
///   label: 'settings.user.name_label',
///   hint: 'settings.user.name_hint',
/// )
/// ```
class AppFormField extends StatelessWidget {
  const AppFormField({
    required this.controller,
    required this.label,
    required this.hint,
    this.maxLines = 1,
    this.obscureText = false,
    this.onChanged,
    this.onSubmitted,
    this.prefixIcon,
    this.suffixIcon,
    this.translateHint = true,
    super.key,
  });

  final TextEditingController controller;
  final String label;
  final String hint;

  /// Whether [hint] is an easy_localization key.
  ///
  /// Example values such as `2`, `120` or `qwen2.5-coder:3b` are literal
  /// hints, not translation keys; set this to `false` for those.
  final bool translateHint;
  final int maxLines;
  final bool obscureText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final Widget? prefixIcon;
  final Widget? suffixIcon;

  /// Named constructor alias kept for call sites.
  static AppFormField text({
    required TextEditingController controller,
    required String label,
    required String hint,
    int maxLines = 1,
    bool obscureText = false,
    ValueChanged<String>? onChanged,
    ValueChanged<String>? onSubmitted,
    Widget? prefixIcon,
    Widget? suffixIcon,
    bool translateHint = true,
    Key? key,
  }) {
    return AppFormField(
      controller: controller,
      label: label,
      hint: hint,
      maxLines: maxLines,
      obscureText: obscureText,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      translateHint: translateHint,
      key: key,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Watch context.locale to ensure rebuild on language change
    context.locale;

    return Padding(
      padding: const EdgeInsets.only(bottom: AppConstants.settingsElementSpacing),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppFormLabel(label),
          const SizedBox(height: 6),
          Focus(
            onFocusChange: (hasFocus) {
              if (!hasFocus && onSubmitted != null) {
                onSubmitted!(controller.text);
              }
            },
            child: TextField(
              controller: controller,
              maxLines: maxLines,
              obscureText: obscureText,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              style: const TextStyle(
                fontSize: AppConstants.fontSizeBody,
                color: AppColors.textMain,
              ),
              decoration: AppInputDecoration.compact(
                hint: translateHint ? hint.tr() : hint,
                prefixIcon: prefixIcon,
                suffixIcon: suffixIcon,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// AppUnifiedPicker — Canonical picker for Settings
// ---------------------------------------------------------------------------
// Replaces the legacy AppDropdownField. Exported from app_unified_picker.dart
// ---------------------------------------------------------------------------
// AppSectionHeader
// ---------------------------------------------------------------------------

/// Section header used in settings tabs and dialogs.
///
/// [large] = true  → fontSizeTitle (16) — for top-level settings tab headers
/// [large] = false → fontSizeSubhead (14) — for sub-sections inside dialogs
class AppSectionHeader extends StatelessWidget {
  const AppSectionHeader(this.title, {this.large = false, super.key});

  final String title;
  final bool large;

  @override
  Widget build(BuildContext context) {
    // Watch context.locale to ensure rebuild on language change
    context.locale;

    return Padding(
      padding: EdgeInsets.only(
        top: large ? 2 : 0,
        bottom: AppConstants.settingsHeaderSpacing,
      ),
      child: Text(
        title.tr(),
        style: TextStyle(
          fontSize: large
              ? AppConstants.fontSizeTitle
              : AppConstants.fontSizeSubhead,
          fontWeight: FontWeight.w600,
          letterSpacing: large ? -0.2 : 0.0,
          color: AppColors.textMain,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// AppEmojiPickerConfig — canonical EmojiPicker Config
// ---------------------------------------------------------------------------

/// The single canonical `Config` for every `EmojiPicker` in the app.
const Config appEmojiPickerConfig = Config(
  checkPlatformCompatibility: true,
  emojiViewConfig: EmojiViewConfig(
    columns: 7,
    emojiSizeMax: 28,
    backgroundColor: AppColors.surface,
    buttonMode: ButtonMode.MATERIAL,
    recentsLimit: 28,
  ),
  viewOrderConfig: ViewOrderConfig(
    top: EmojiPickerItem.categoryBar,
    middle: EmojiPickerItem.emojiView,
    bottom: EmojiPickerItem.searchBar,
  ),
  categoryViewConfig: CategoryViewConfig(
    backgroundColor: AppColors.surface,
    dividerColor: AppColors.border,
    indicatorColor: AppColors.primary,
    iconColorSelected: AppColors.primary,
    iconColor: AppColors.textDim,
    tabBarHeight: 46,
  ),
  bottomActionBarConfig: BottomActionBarConfig(
    backgroundColor: AppColors.surface,
    buttonColor: AppColors.surface,
    buttonIconColor: AppColors.textDim,
  ),
  searchViewConfig: SearchViewConfig(
    backgroundColor: AppColors.surface,
    buttonIconColor: AppColors.textDim,
  ),
);

/// Shows the shared emoji picker bottom sheet.
///
/// [onSelected] is called with the chosen emoji string.
void showAppEmojiPicker(
  BuildContext context, {
  required void Function(String emoji) onSelected,
}) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    builder: (ctx) => SizedBox(
      height: 350,
      child: EmojiPicker(
        onEmojiSelected: (_, emoji) {
          onSelected(emoji.emoji);
          Navigator.pop(ctx);
        },
        config: appEmojiPickerConfig,
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// AppSectionLabel — ALLCAPS section label (used in dialogs e.g. model picker)
// ---------------------------------------------------------------------------

class AppSectionLabel extends StatelessWidget {
  const AppSectionLabel(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    // Watch context.locale to ensure rebuild on language change
    context.locale;

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        title.tr(),
        style: const TextStyle(
          color: AppColors.textDim,
          fontSize: AppConstants.fontSizeCaption,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// AppButtonSpinner & Async Button Helpers
// ---------------------------------------------------------------------------

/// Standardized loading spinner used inside buttons during async operations.
class AppButtonSpinner extends StatelessWidget {
  const AppButtonSpinner({
    this.size = 14,
    this.strokeWidth = 1.8,
    this.color = AppColors.primary,
    super.key,
  });

  final double size;
  final double strokeWidth;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CircularProgressIndicator(
        strokeWidth: strokeWidth,
        color: color,
      ),
    );
  }
}

mixin _AppAsyncActionMixin<T extends StatefulWidget> on State<T> {
  bool _pending = false;

  bool isActionBusy(bool externalLoading) => externalLoading || _pending;

  VoidCallback? wrapAsyncPressed(
    FutureOr<void> Function()? onPressed, {
    bool externalLoading = false,
  }) {
    if (onPressed == null || isActionBusy(externalLoading)) return null;
    return () {
      final result = onPressed();
      if (result is Future) {
        setState(() => _pending = true);
        unawaited(
          result.whenComplete(() {
            if (mounted) {
              setState(() => _pending = false);
            }
          }),
        );
      }
    };
  }
}

/// Standardized [IconButton] that shows a compact [AppButtonSpinner] while an
/// async [onPressed] callback is executing.
class AppAsyncIconButton extends StatefulWidget {
  const AppAsyncIconButton({
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.color,
    this.spinnerColor,
    this.spinnerSize = 16,
    this.padding,
    this.constraints,
    this.style,
    this.isLoading = false,
    super.key,
  });

  final Widget icon;
  final FutureOr<void> Function()? onPressed;
  final String? tooltip;
  final Color? color;
  final Color? spinnerColor;
  final double spinnerSize;
  final EdgeInsetsGeometry? padding;
  final BoxConstraints? constraints;
  final ButtonStyle? style;
  final bool isLoading;

  @override
  State<AppAsyncIconButton> createState() => _AppAsyncIconButtonState();
}

class _AppAsyncIconButtonState extends State<AppAsyncIconButton>
    with _AppAsyncActionMixin<AppAsyncIconButton> {
  @override
  Widget build(BuildContext context) {
    final busy = isActionBusy(widget.isLoading);
    return IconButton(
      icon: busy
          ? AppButtonSpinner(
              size: widget.spinnerSize,
              strokeWidth: 1.8,
              color: widget.spinnerColor ?? widget.color ?? AppColors.primary,
            )
          : widget.icon,
      color: widget.color,
      padding: widget.padding,
      constraints: widget.constraints,
      style: widget.style,
      tooltip: widget.tooltip,
      onPressed: wrapAsyncPressed(
        widget.onPressed,
        externalLoading: widget.isLoading,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// AppSaveButton — canonical primary action button
// ---------------------------------------------------------------------------

class AppSaveButton extends StatefulWidget {
  const AppSaveButton({
    required this.label,
    required this.onPressed,
    this.icon = Icons.save,
    this.isLoading = false,
    this.expand = false,
    this.showLoadingAnimation = true,
    super.key,
  });

  final String label;
  final FutureOr<void> Function()? onPressed;
  final IconData icon;
  final bool isLoading;
  final bool expand;
  final bool showLoadingAnimation;

  @override
  State<AppSaveButton> createState() => _AppSaveButtonState();
}

class _AppSaveButtonState extends State<AppSaveButton>
    with _AppAsyncActionMixin<AppSaveButton> {
  @override
  Widget build(BuildContext context) {
    // Watch context.locale to ensure rebuild on language change
    context.locale;
    final busy = isActionBusy(widget.isLoading);

    final button = ElevatedButton.icon(
      onPressed: wrapAsyncPressed(
        widget.onPressed,
        externalLoading: widget.isLoading,
      ),
      icon: busy && widget.showLoadingAnimation
          ? const AppButtonSpinner(color: AppColors.black)
          : Icon(widget.icon, size: 15),
      label: Text(
        widget.label.tr(),
        style: const TextStyle(
          fontSize: AppConstants.fontSizeSidebarLabel,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.black,
        elevation: 0,
        minimumSize: const Size(0, AppConstants.buttonHeight),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.zero,
        ),
      ),
    );

    if (widget.expand) {
      return SizedBox(width: double.infinity, child: button);
    }
    return button;
  }
}

// ---------------------------------------------------------------------------
// AppActionButton — canonical general action button
// ---------------------------------------------------------------------------

class AppActionButton extends StatefulWidget {
  const AppActionButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.isPrimary = false,
    this.isLoading = false,
    this.expand = false,
    this.uppercase = false,
    this.style,
    super.key,
  });

  final String label;
  final FutureOr<void> Function()? onPressed;
  final IconData? icon;
  final bool isPrimary;
  final bool isLoading;
  final bool expand;
  final bool uppercase;
  final ButtonStyle? style;

  @override
  State<AppActionButton> createState() => _AppActionButtonState();
}

class _AppActionButtonState extends State<AppActionButton>
    with _AppAsyncActionMixin<AppActionButton> {
  @override
  Widget build(BuildContext context) {
    // Watch context.locale to ensure rebuild on language change
    context.locale;
    final busy = isActionBusy(widget.isLoading);
    final spinnerColor = widget.isPrimary ? AppColors.black : AppColors.primary;
    final text = widget.uppercase ? widget.label.tr().toUpperCase() : widget.label.tr();
    final labelWidget = Text(
      text,
      style: TextStyle(
        fontSize: AppConstants.fontSizeSidebarLabel,
        fontWeight: widget.isPrimary ? FontWeight.w600 : FontWeight.w500,
        letterSpacing: 0.2,
      ),
    );
    final effectivePressed = wrapAsyncPressed(
      widget.onPressed,
      externalLoading: widget.isLoading,
    );

    final Widget? leadingIcon = busy
        ? AppButtonSpinner(color: spinnerColor)
        : (widget.icon != null ? Icon(widget.icon, size: 15) : null);

    if (widget.isPrimary) {
      final style = widget.style ??
          ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: AppColors.black,
            elevation: 0,
            minimumSize: const Size(0, AppConstants.buttonHeight),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
          );

      final btn = leadingIcon != null
          ? ElevatedButton.icon(
              onPressed: effectivePressed,
              icon: leadingIcon,
              label: labelWidget,
              style: style,
            )
          : ElevatedButton(
              onPressed: effectivePressed,
              style: style,
              child: labelWidget,
            );
      return widget.expand ? SizedBox(width: double.infinity, child: btn) : btn;
    } else {
      final style = widget.style ??
          OutlinedButton.styleFrom(
            backgroundColor: AppColors.surface,
            foregroundColor: AppColors.textMain,
            side: const BorderSide(color: AppColors.border, width: 1.0),
            minimumSize: const Size(0, AppConstants.buttonHeight),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
          ).copyWith(
            backgroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
              if (states.contains(WidgetState.hovered)) {
                return AppColors.surfaceLight;
              }
              return AppColors.surface;
            }),
            side: WidgetStateProperty.resolveWith<BorderSide?>((states) {
              if (states.contains(WidgetState.hovered)) {
                return BorderSide(
                  color: AppColors.textDim.withValues(alpha: 0.55),
                  width: 1.0,
                );
              }
              return const BorderSide(color: AppColors.border, width: 1.0);
            }),
          );

      final btn = leadingIcon != null
          ? OutlinedButton.icon(
              onPressed: effectivePressed,
              icon: leadingIcon,
              label: labelWidget,
              style: style,
            )
          : OutlinedButton(
              onPressed: effectivePressed,
              style: style,
              child: labelWidget,
            );
      return widget.expand ? SizedBox(width: double.infinity, child: btn) : btn;
    }
  }
}

// ---------------------------------------------------------------------------
// AppNavButton — consistent Back/Next/Action buttons
// ---------------------------------------------------------------------------

class AppNavButton extends StatefulWidget {
  const AppNavButton({
    required this.label,
    required this.onPressed,
    this.isPrimary = false,
    this.isLoading = false,
    this.icon,
    this.backgroundColor,
    super.key,
  });

  final String label;
  final FutureOr<void> Function()? onPressed;
  final bool isPrimary;
  final bool isLoading;
  final IconData? icon;
  final Color? backgroundColor;

  @override
  State<AppNavButton> createState() => _AppNavButtonState();
}

class _AppNavButtonState extends State<AppNavButton>
    with _AppAsyncActionMixin<AppNavButton> {
  @override
  Widget build(BuildContext context) {
    // Watch context.locale to ensure rebuild on language change
    context.locale;
    final busy = isActionBusy(widget.isLoading);
    final spinnerColor = widget.isPrimary ? AppColors.black : AppColors.primary;
    final effectivePressed = wrapAsyncPressed(
      widget.onPressed,
      externalLoading: widget.isLoading,
    );
    final Widget? leadingIcon = busy
        ? AppButtonSpinner(color: spinnerColor)
        : (widget.icon != null ? Icon(widget.icon, size: 15) : null);
    final labelWidget = Text(
      widget.label.tr(),
      style: TextStyle(
        fontSize: AppConstants.fontSizeSidebarLabel,
        fontWeight: widget.isPrimary ? FontWeight.w600 : FontWeight.w500,
        letterSpacing: 0.2,
      ),
    );

    if (widget.isPrimary) {
      final style = ElevatedButton.styleFrom(
        backgroundColor: widget.backgroundColor ?? AppColors.primary,
        foregroundColor: AppColors.black,
        elevation: 0,
        minimumSize: const Size(84, AppConstants.buttonHeight),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.zero,
        ),
      );

      return leadingIcon != null
          ? ElevatedButton.icon(
              onPressed: effectivePressed,
              icon: leadingIcon,
              label: labelWidget,
              style: style,
            )
          : ElevatedButton(
              onPressed: effectivePressed,
              style: style,
              child: labelWidget,
            );
    } else {
      final baseBg = widget.backgroundColor ?? AppColors.surface;
      final style = OutlinedButton.styleFrom(
        backgroundColor: baseBg,
        foregroundColor: AppColors.textMain,
        side: const BorderSide(color: AppColors.border, width: 1.0),
        minimumSize: const Size(84, AppConstants.buttonHeight),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.zero,
        ),
      ).copyWith(
        backgroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.hovered)) {
            return AppColors.surfaceLight;
          }
          return baseBg;
        }),
        side: WidgetStateProperty.resolveWith<BorderSide?>((states) {
          if (states.contains(WidgetState.hovered)) {
            return BorderSide(
              color: AppColors.textDim.withValues(alpha: 0.55),
              width: 1.0,
            );
          }
          return const BorderSide(color: AppColors.border, width: 1.0);
        }),
      );

      return leadingIcon != null
          ? OutlinedButton.icon(
              onPressed: effectivePressed,
              icon: leadingIcon,
              label: labelWidget,
              style: style,
            )
          : OutlinedButton(
              onPressed: effectivePressed,
              style: style,
              child: labelWidget,
            );
    }
  }
}


// ---------------------------------------------------------------------------
// AppSwitch & AppSwitchListTile
// ---------------------------------------------------------------------------

/// Standardized switch component matching the RAG on/off design.
class AppSwitch extends StatelessWidget {
  const AppSwitch({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 36,
      height: 20,
      child: FittedBox(
        fit: BoxFit.contain,
        child: Switch(
          value: value,
          onChanged: onChanged,
          activeTrackColor: AppColors.primary.withValues(alpha: 0.5),
          activeThumbColor: AppColors.primary,
          inactiveTrackColor: AppColors.surfaceLight,
          inactiveThumbColor: AppColors.textDim,
          trackOutlineColor: WidgetStateProperty.all(AppColors.transparent),
        ),
      ),
    );
  }
}

/// Standardized switch list tile component matching the RAG on/off design.
class AppSwitchListTile extends StatelessWidget {
  const AppSwitchListTile({
    required this.value,
    required this.onChanged,
    required this.title,
    this.subtitle,
    this.contentPadding = EdgeInsets.zero,
    super.key,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget title;
  final Widget? subtitle;
  final EdgeInsetsGeometry contentPadding;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: ListTile(
        contentPadding: contentPadding,
        title: title,
        subtitle: subtitle,
        trailing: AppSwitch(value: value, onChanged: onChanged),
        onTap: onChanged != null ? () => onChanged!(!value) : null,
      ),
    );
  }
}


// ---------------------------------------------------------------------------
// AppHoverCard — hoverable AnimatedContainer card (matches wizard tile look)
// ---------------------------------------------------------------------------

/// A selectable card that animates its border/background colour on hover/tap.
/// Use [isSelected] to drive the active state.
class AppHoverCard extends StatefulWidget {
  const AppHoverCard({
    required this.child,
    required this.onTap,
    this.isSelected = false,
    this.margin = const EdgeInsets.only(bottom: 6),
    this.padding,
    super.key,
  });

  final Widget child;
  final VoidCallback onTap;
  final bool isSelected;
  final EdgeInsets margin;
  final EdgeInsets? padding;

  @override
  State<AppHoverCard> createState() => _AppHoverCardState();
}

class _AppHoverCardState extends State<AppHoverCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    // Watch context.locale to ensure rebuild on language change
    context.locale;

    final active = widget.isSelected || _hovered;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          margin: widget.margin,
          padding: widget.padding ??
              const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: active
                ? AppColors.surfaceLight // Etwas heller bei Hover
                : AppColors.surface,
            border: Border.all(
              color: active
                  ? AppColors.border
                  : AppColors.border.withValues(alpha: 0.45),
              width: 0.5,
            ),
            borderRadius: BorderRadius.zero,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// AppLanguageTile — wizard-style language selection card
// ---------------------------------------------------------------------------

/// A selectable language card matching the wizard's _languageTile design.
class AppLanguageTile extends StatelessWidget {
  const AppLanguageTile({
    required this.label,
    required this.sublabel,
    required this.flag,
    required this.onTap,
    required this.isSelected,
    this.onFlagTap,
    super.key,
  });

  final String label;
  final String sublabel;
  final String flag;
  final VoidCallback onTap;
  final VoidCallback? onFlagTap;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    // Watch context.locale to ensure rebuild on language change
    context.locale;

    return AppHoverCard(
      isSelected: isSelected,
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          GestureDetector(
            onTap: onFlagTap,
            child: Text(
              flag,
              style: const TextStyle(
                fontSize: 24,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: isSelected ? AppColors.primary : AppColors.textMain,
                  ),
                ),
                Text(
                  sublabel,
                  style: const TextStyle(
                    fontSize: AppConstants.fontSizeSmall,
                    color: AppColors.textDim,
                  ),
                ),
              ],
            ),
          ),
          if (isSelected)
            const Icon(
              Icons.check_circle,
              color: AppConstants.iconColorPrimary,
              size: AppConstants.settingsIconSize,
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// AppIconBox — step-header icon container (wizard _stepShell icon box)
// ---------------------------------------------------------------------------

/// A rounded box containing an icon — used as wizard/section step header.
class AppIconBox extends StatelessWidget {
  const AppIconBox({required this.icon, this.color, super.key});

  final IconData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    // Watch context.locale to ensure rebuild on language change
    context.locale;

    return Container(
      width: AppConstants.iconBoxSize,
      height: AppConstants.iconBoxSize,
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppConstants.buttonBorderRadius),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.30)),
      ),
      child: Icon(
        icon,
        size: AppConstants.iconBoxIconSize,
        color: color ?? AppColors.primary,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// AppSettingsTile — shared tile with hover effects for settings
// ---------------------------------------------------------------------------

/// A generic tile used in settings with premium hover effects.
class AppSettingsTile extends StatelessWidget {
  const AppSettingsTile({
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.child,
    this.onTap,
    this.isSelected = false,
    super.key,
  });

  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget? child;
  final VoidCallback? onTap;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    // Watch context.locale to ensure rebuild on language change
    context.locale;

    return AppHoverCard(
      isSelected: isSelected,
      onTap: onTap ?? () {},
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: 12)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        color: AppColors.textMain,
                        fontSize: AppConstants.fontSizeBody,
                      ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: const TextStyle(
                          fontSize: AppConstants.fontSizeSmall,
                          color: AppColors.textDim,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            ],
          ),
          if (child != null) ...[const SizedBox(height: 12), child!],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// AppSettingsNavBar — consistent settings navigation with Save/Next/Back
// ---------------------------------------------------------------------------

/// The canonical bottom navigation bar used in settings tabs.
///
/// Matches the design in the 'Memory' tab:
/// - Container with top border
/// - 'Back' (outlined) on the far left
/// - 'Save' (primary) and 'Next' (outlined) in a group on the right
class AppSettingsNavBar extends StatelessWidget {
  const AppSettingsNavBar({
    this.onBack,
    this.onNext,
    this.onSave,
    this.saveLabel,
    this.isSaveLoading = false,
    this.saveIcon = Icons.save,
    super.key,
  });

  final VoidCallback? onBack;
  final VoidCallback? onNext;
  final VoidCallback? onSave;
  final String? saveLabel;
  final bool isSaveLoading;
  final IconData saveIcon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      decoration: const BoxDecoration(
        color: AppColors.background,
        border: Border(top: BorderSide(color: AppColors.border, width: 1)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          if (onBack != null)
            AppNavButton(
              onPressed: onBack,
              label: 'common.back',
            )
          else
            const SizedBox(),
          Row(
            children: [
              if (onSave != null)
                AppSaveButton(
                  onPressed: onSave,
                  label: saveLabel ?? 'common.save',
                  isLoading: isSaveLoading,
                  icon: saveIcon,
                ),
              if (onNext != null) ...[
                if (onSave != null) const SizedBox(width: 8),
                AppNavButton(
                  onPressed: onNext,
                  label: 'common.next',
                  isPrimary: false,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// App Error Overlay
// ---------------------------------------------------------------------------

/// A premium error dialog widget with an alert icon and red accents.
class AppErrorDialog extends StatelessWidget {

  const AppErrorDialog({super.key, required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.background,
      shape: const RoundedRectangleBorder(
        side: BorderSide(color: AppColors.border, width: 0.5),
      ),
      title: Row(
        children: [
          const Icon(Icons.error_outline, color: AppColors.errorDark),
          const SizedBox(width: 12),
          Text(
            'common.error'.tr(),
            style: const TextStyle(
              color: AppColors.errorDark,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
      content: Text(
        message,
        style: const TextStyle(
          color: AppColors.textMain,
          fontSize: AppConstants.fontSizeBody,
        ),
      ),
      actions: [
        AppNavButton(
          onPressed: () => Navigator.pop(context),
          label: 'common.ok',
          isPrimary: false,
          backgroundColor: AppColors.black,
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// AppCloseButton — turns red on hover
// ---------------------------------------------------------------------------

class AppCloseButton extends StatefulWidget {
  const AppCloseButton({required this.onPressed, super.key});
  final VoidCallback onPressed;

  @override
  State<AppCloseButton> createState() => _AppCloseButtonState();
}

class _AppCloseButtonState extends State<AppCloseButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: IconButton(
        icon: const Icon(Icons.close, size: 18),
        onPressed: widget.onPressed,
        color: _isHovered ? AppColors.error : AppColors.textDim,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        splashRadius: 16,
      ),
    );
  }
}

/// Helper to show the [AppErrorDialog].
void showAppErrorDialog(BuildContext context, String message) {
  showDialog<void>(
    context: context,
    builder: (ctx) => AppErrorDialog(message: message),
  );
}

// ---------------------------------------------------------------------------
// SettingsSaveMixin — standardized saving logic for settings tabs
// ---------------------------------------------------------------------------

/// Mixin to provide consistent save-operation lifecycle management.
///
/// Use it in your `State` classes:
/// ```dart
/// class _MyTabState extends ConsumerState<MyTab> with SettingsSaveMixin {
///   ...
///   @override
///   Widget build(BuildContext context) {
///     return AppSettingsPage(
///       onSave: () => handleSave(_saveAction),
///       isSaveLoading: isSaveLoading,
///       ...
///     );
///   }
/// }
/// ```
mixin SettingsSaveMixin<T extends StatefulWidget> on State<T> {
  bool _isSaving = false;
  
  /// Whether a save operation is currently in progress.
  bool get isSaveLoading => _isSaving;

  /// Handles the save operation with loading state, error reporting and success notification.
  Future<void> handleSave(
    Future<void> Function() saveAction, {
    String? successMessage,
    bool silent = false,
  }) async {
    if (_isSaving) return;
    
    setState(() => _isSaving = true);
    try {
      await saveAction();
      if (mounted && !silent) {
        AppSnackBar.showSuccess(
          context, 
          successMessage ?? 'common.saved'.tr(),
        );
      }
    } catch (e) {
      if (mounted) {
        showAppErrorDialog(context, e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }
}

// ---------------------------------------------------------------------------
// AppSettingsPage — unified layout for settings tabs
// ---------------------------------------------------------------------------

class AppSettingsPage extends StatelessWidget {
  const AppSettingsPage({
    super.key,
    this.subTabLabels,
    this.currentSubTabIndex,
    this.onSubTabChanged,
    this.children,
    this.body,
    this.onBack,
    this.onNext,
    this.onSave,
    this.isSaveLoading = false,
    this.saveLabel,
    this.saveIcon = Icons.save,
    this.topPadding,
  }) : assert(children != null || body != null, 'Either children or body must be provided');

  final List<Widget>? children;
  final Widget? body;
  final VoidCallback? onBack;
  final VoidCallback? onNext;
  final VoidCallback? onSave;
  final bool isSaveLoading;
  final String? saveLabel;
  final IconData saveIcon;
  final List<String>? subTabLabels;
  final int? currentSubTabIndex;
  final ValueChanged<int>? onSubTabChanged;
  final double? topPadding;

  @override
  Widget build(BuildContext context) {
    final bool hasSubNav = subTabLabels != null && subTabLabels!.isNotEmpty;

    final Widget content = body ?? ListView(
      padding: EdgeInsets.fromLTRB(
        AppConstants.settingsPagePadding,
        hasSubNav ? 14 : 0,
        AppConstants.settingsPagePadding,
        AppConstants.settingsPagePadding,
      ),
      children: children!,
    );

    return Column(
      children: [
        if (hasSubNav)
          SettingsSubNavBar(
            items: subTabLabels!,
            currentIndex: currentSubTabIndex ?? 0,
            onTap: onSubTabChanged ?? (index) {},
          )
        else
          SizedBox(
            height: (topPadding != null && topPadding! > 0) ? topPadding! : 14,
          ),
          
        Expanded(child: content),
        
        if (onBack != null || onNext != null || onSave != null)
          AppSettingsNavBar(
            onBack: onBack,
            onNext: onNext,
            onSave: onSave,
            saveLabel: saveLabel,
            isSaveLoading: isSaveLoading,
            saveIcon: saveIcon,
          ),
      ],
    );
  }
}
