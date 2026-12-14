import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import '../../core/constants.dart';

class AppAlertDialog extends StatelessWidget {
  const AppAlertDialog({
    super.key,
    required this.title,
    required this.content,
    this.actions,
  });
  final Widget title;
  final Widget content;
  final List<Widget>? actions;

  /// Standard factory for confirmation dialogs
  static Future<bool?> showConfirmation({
    required BuildContext context,
    required String title,
    required String content,
    String? confirmLabel,
    String? cancelLabel,
    bool isDestructive = false,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: Text(title),
        content: Text(
          content,
          style: const TextStyle(
            height: 1.4,
            fontSize: 13,
            color: AppColors.textDim,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              cancelLabel ?? 'common.cancel'.tr(),
              style: const TextStyle(color: AppColors.textDim),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              confirmLabel ?? 'common.ok'.tr(),
              style: TextStyle(
                color: isDestructive ? AppColors.errorDark : AppColors.primary,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Standard factory for error dialogs
  static Future<void> showError({
    required BuildContext context,
    required String message,
    String? title,
    VoidCallback? onOk,
  }) {
    return showDialog(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: Row(
          children: [
            const Icon(Icons.error_outline, color: AppColors.error, size: 20),
            const SizedBox(width: 10),
            Text(title ?? 'common.error'.tr()),
          ],
        ),
        content: Text(
          message,
          style: const TextStyle(
            height: 1.4,
            fontSize: 13,
            color: AppColors.textDim,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              onOk?.call();
            },
            child: Text('common.ok'.tr()),
          ),
        ],
      ),
    );
  }

  /// Standard factory for text input dialogs
  static Future<String?> showTextInput({
    required BuildContext context,
    required String title,
    String? initialValue,
    String? hintText,
    String? confirmLabel,
    String? cancelLabel,
  }) {
    final controller = TextEditingController(text: initialValue);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: const TextStyle(color: AppColors.white, fontSize: 13),
          decoration: InputDecoration(
            hintText: hintText,
            hintStyle: const TextStyle(color: AppColors.textDim),
            enabledBorder: const UnderlineInputBorder(
              borderSide: BorderSide(color: AppColors.border),
            ),
            focusedBorder: const UnderlineInputBorder(
              borderSide: BorderSide(color: AppColors.primary),
            ),
          ),
          onSubmitted: (val) => Navigator.pop(ctx, val),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              cancelLabel ?? 'common.cancel'.tr(),
              style: const TextStyle(color: AppColors.textDim),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: Text(
              confirmLabel ?? 'common.save'.tr(),
              style: const TextStyle(
                color: AppColors.primary,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Standard non-dismissible dialog informing the user a restart is required.
  static Future<void> showRestartRequired({
    required BuildContext context,
    required String title,
    required String message,
    String? token,
    bool showToken = false,
    String? buttonLabel,
    VoidCallback? onConfirm,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AppAlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              message,
              style: const TextStyle(
                height: 1.45,
                fontSize: AppConstants.fontSizeBody,
                color: AppColors.textDim,
              ),
            ),
            if (showToken && token != null && token.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'settings.maintenance.restore_token_label'.tr(),
                style: const TextStyle(
                  fontSize: AppConstants.fontSizeSmall,
                  color: AppColors.textDim,
                ),
              ),
              const SizedBox(height: 8),
              SelectableText(
                token,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  color: AppColors.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: onConfirm ?? () => exit(0),
            child: Text(
              buttonLabel ?? 'settings.maintenance.close_app_button'.tr(),
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                color: AppColors.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.background,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppConstants.buttonBorderRadius),
        side: const BorderSide(color: AppColors.border),
      ),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
      contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
      actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      title: DefaultTextStyle.merge(
        style: const TextStyle(
          fontSize: AppConstants.fontSizeTitle,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          color: AppColors.textMain,
        ),
        child: title,
      ),
      content: content,
      actions: actions,
    );
  }
}
