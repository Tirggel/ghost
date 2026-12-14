import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants.dart';
import '../../../core/internal_gateway.dart';
import '../../../core/platform_storage.dart';
import '../../../main.dart' show MainApp;
import '../../../providers/gateway_provider.dart';
import '../../../providers/setup_wizard_provider.dart';
import '../app_styles.dart';
import '../app_snackbar.dart';
import '../app_dialogs.dart';
import 'wizard_step_base.dart';
import 'wizard_utils.dart';

class WizardStepRestore extends ConsumerStatefulWidget {
  const WizardStepRestore({
    super.key,
    this.onPickRestoreFile,
    this.resolveDownloadsDir,
  });

  final Future<String?> Function()? onPickRestoreFile;
  final Future<String> Function()? resolveDownloadsDir;

  @override
  ConsumerState<WizardStepRestore> createState() => _WizardStepRestoreState();
}

class _WizardStepRestoreState extends ConsumerState<WizardStepRestore> {
  bool _isRestoring = false;

  @override
  Widget build(BuildContext context) {
    return WizardStepBase(
      icon: Icons.settings_backup_restore_rounded,
      title: 'wizard.step_restore'.tr(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          WizardStepHeader(text: 'wizard.step_restore'.tr()),
          const SizedBox(height: 16),
          
          // 1. Start Fresh
          _buildSelectionCard(
            title: 'wizard.restore_fresh_title'.tr(),
            description: 'wizard.restore_fresh_desc'.tr(),
            icon: Icons.auto_awesome_rounded,
            onTap: _onStartFresh,
          ),
          
          const SizedBox(height: 12),
          
          // 2. Restore from Backup
          _buildSelectionCard(
            title: 'wizard.restore_backup_title'.tr(),
            description: 'wizard.restore_backup_desc'.tr(),
            icon: Icons.upload_file_rounded,
            onTap: _isRestoring ? () {} : _onRestore,
            isLoading: _isRestoring,
          ),
        ],
      ),
    );
  }

  Widget _buildSelectionCard({
    required String title,
    required String description,
    required IconData icon,
    required VoidCallback onTap,
    bool isLoading = false,
  }) {
    return AppHoverCard(
      onTap: onTap,
      padding: const EdgeInsets.all(20),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: isLoading 
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary),
                )
              : Icon(icon, color: AppColors.primary, size: 24),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: AppConstants.fontSizeTitle,
                    fontWeight: FontWeight.bold,
                    color: AppColors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  style: const TextStyle(
                    fontSize: AppConstants.fontSizeSmall,
                    color: AppColors.textDim,
                  ),
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, color: AppColors.textDim),
        ],
      ),
    );
  }

  void _onStartFresh() {
    final state = ref.read(setupWizardProvider);
    ref.read(setupWizardProvider.notifier).setStep(state.currentStep + 1);
  }

  Future<void> _onRestore() async {
    String? filePath;
    if (widget.onPickRestoreFile != null) {
      filePath = await widget.onPickRestoreFile!();
    } else {
      final initialDir = kIsWeb
          ? null
          : await (widget.resolveDownloadsDir?.call() ??
              PlatformStorage.getDownloadsDir());
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['zip'],
        initialDirectory: initialDir,
      );
      if (result != null && result.files.single.path != null) {
        filePath = result.files.single.path!;
      }
    }

    if (filePath != null && mounted) {
      setState(() => _isRestoring = true);
      try {
        // Send the local file path — the backend reads it directly.
        // This avoids encoding hundreds of MB as base64 over the WebSocket.
        final gateway = ref.read(gatewayClientProvider);

        // Inspect backup manifest first: Setup Wizard requires a full/config backup
        final inspectRaw = await gateway.call('config.inspectBackup', {'path': filePath});
        final inspect = Map<String, dynamic>.from(inspectRaw as Map);
        final hasConfig = inspect['hasConfig'] == true;
        if (!hasConfig) {
          if (mounted) {
            AppSnackBar.showError(
              context,
              'settings.maintenance.restore_wizard_requires_config'.tr(),
            );
            setState(() => _isRestoring = false);
          }
          return;
        }

        final pendingRestartNotifier = ref.read(pendingRestartProvider.notifier);
        final configNotifier = ref.read(configProvider.notifier);
        final restartTitle = 'settings.maintenance.restore_restart_title'.tr();
        final restartMessage =
            'settings.maintenance.restore_wizard_restart_content'.tr();
        final restoreSuccessText = 'settings.maintenance.restore_success'.tr();

        final response = await gateway.call('config.restore', {'path': filePath});
        final resMap = Map<String, dynamic>.from(response as Map);
        final restartRequired = resMap['restartRequired'] as bool? ??
            (resMap['status'] == 'restoring');
        final restoredToken = resMap['token'] as String?;

        if (!restartRequired) {
          await configNotifier.refresh();
          if (mounted) {
            setState(() => _isRestoring = false);
            AppSnackBar.showSuccess(context, restoreSuccessText);
            Navigator.of(context).pop();
          }
          return;
        }

        final restartState = PendingRestartState(
          title: restartTitle,
          message: restartMessage,
          token: restoredToken,
        );
        pendingRestartNotifier.requireRestart(restartState);

        if (mounted) {
          setState(() => _isRestoring = false);
        }

        if (!MainApp.isActive && mounted) {
          await AppAlertDialog.showRestartRequired(
            context: context,
            title: restartState.title,
            message: restartState.message,
            token: restoredToken,
            showToken: !InternalGatewayManager().isRunning,
          );
        }
      } catch (e) {
        if (mounted) {
          AppSnackBar.showError(context, e.toString());
          setState(() => _isRestoring = false);
        }
      }
    }
  }
}
