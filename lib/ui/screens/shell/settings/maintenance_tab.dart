
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import '../../../../core/constants.dart';
import '../../../../core/internal_gateway.dart';
import '../../../../core/platform_storage.dart';
import '../../../../main.dart' show MainApp;
import '../../../../providers/gateway_provider.dart';
import '../../../widgets/app_dialogs.dart';
import '../../../widgets/app_snackbar.dart';
import '../../../widgets/app_styles.dart';

class MaintenanceTab extends ConsumerStatefulWidget {
  const MaintenanceTab({
    super.key,
    this.onBack,
    this.onNext,
    this.topPadding,
    this.onSaveBackupFile,
    this.onPickRestoreFile,
    this.resolveDownloadsDir,
  });

  final VoidCallback? onBack;
  final VoidCallback? onNext;
  final double? topPadding;
  final Future<String?> Function(String filename, List<int> bytes)?
      onSaveBackupFile;
  final Future<String?> Function()? onPickRestoreFile;
  final Future<String> Function()? resolveDownloadsDir;

  @override
  ConsumerState<MaintenanceTab> createState() => _MaintenanceTabState();
}

class _MaintenanceTabState extends ConsumerState<MaintenanceTab> with SettingsSaveMixin {
  String? _activeAction;

  Future<void> _runAction(String action, Future<void> Function() task) async {
    if (mounted) setState(() => _activeAction = action);
    try {
      await handleSave(task, silent: true);
    } finally {
      if (mounted) setState(() => _activeAction = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppSettingsPage(
      onBack: widget.onBack,
      onNext: widget.onNext,
      topPadding: widget.topPadding,
      subTabLabels: const ['settings.maintenance.tab'],
      children: _buildMaintenanceContent(),
    );
  }

  List<Widget> _buildMaintenanceContent() {
    return [
      // 1. Factory Reset
      _buildSection(
        title: 'settings.maintenance.factory_reset_section',
        description: 'settings.maintenance.factory_reset_desc',
        buttonLabel: 'settings.maintenance.factory_reset_button',
        buttonColor: AppColors.error,
        onPressed: () {
          _onFactoryReset();
        },
        isLoading: _activeAction == 'reset',
        disabled: isSaveLoading || _activeAction != null,
        icon: Icons.refresh_rounded,
      ),

      const SizedBox(height: AppConstants.settingsSectionSpacing),
      const Divider(color: AppColors.border),
      const SizedBox(height: AppConstants.settingsSectionSpacing),

      // 2. Backup
      _buildSection(
        title: 'settings.maintenance.backup_restore_section',
        description: 'settings.maintenance.backup_desc',
        buttonLabel: 'settings.maintenance.backup_button',
        onPressed: () {
          _onBackup();
        },
        isLoading: _activeAction == 'backup',
        disabled: isSaveLoading || _activeAction != null,
        icon: Icons.save_alt_rounded,
      ),

      const SizedBox(height: AppConstants.settingsSectionSpacing),

      // 3. Restore
      _buildSection(
        description: 'settings.maintenance.restore_desc',
        buttonLabel: 'settings.maintenance.restore_button',
        onPressed: () {
          _onRestore();
        },
        isLoading: _activeAction == 'restore',
        disabled: isSaveLoading || _activeAction != null,
        icon: Icons.upload_file_rounded,
      ),
    ];
  }

  Widget _buildSection({
    String? title,
    required String description,
    required String buttonLabel,
    required VoidCallback onPressed,
    required IconData icon,
    Color? buttonColor,
    bool isLoading = false,
    bool disabled = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null) ...[
          AppSectionHeader(title, large: true),
        ],
        Text(
          description.tr(),
          style: TextStyle(
            fontSize: AppConstants.fontSizeBody,
            color: AppColors.textMain.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(height: AppConstants.settingsContentSpacing),
        AppSaveButton(
          label: buttonLabel,
          onPressed: disabled ? null : onPressed,
          icon: icon,
          isLoading: isLoading,
          expand: true,
        ),
      ],
    );
  }

  Future<void> _onFactoryReset() async {
    final confirmed = await AppAlertDialog.showConfirmation(
      context: context,
      title: 'settings.maintenance.factory_reset_confirm_title'.tr(),
      content: 'settings.maintenance.factory_reset_confirm_content'.tr(),
      confirmLabel: 'common.delete'.tr(),
      isDestructive: true,
    );

    if (confirmed == true) {
      await _runAction('reset', () async {
        final gateway = ref.read(gatewayClientProvider);
        await gateway.call('config.factoryReset', {'confirm': 'CONFIRM_RESET'});

        final restartState = PendingRestartState(
          title: 'settings.maintenance.reset_success_title'.tr(),
          message: 'settings.maintenance.reset_success_content'.tr(),
          isReset: true,
        );
        ref.read(pendingRestartProvider.notifier).requireRestart(restartState);

        // Also clear local state to allow fresh discovery on restart
        await ref.read(authTokenProvider.notifier).logout();

        if (!MainApp.isActive && mounted) {
          await AppAlertDialog.showRestartRequired(
            context: context,
            title: restartState.title,
            message: restartState.message,
            buttonLabel: 'settings.maintenance.restart_button'.tr(),
          );
        }
      });
    }
  }

  Future<String> _saveBytesToDownloads(String filename, List<int> bytes) async {
    final downloadsDir = await (widget.resolveDownloadsDir?.call() ??
        PlatformStorage.getDownloadsDir());
    await Directory(downloadsDir).create(recursive: true);

    var targetPath = p.join(downloadsDir, filename);
    if (await File(targetPath).exists()) {
      final ext = p.extension(filename);
      final stem = p.basenameWithoutExtension(filename);
      var counter = 1;
      do {
        targetPath = p.join(downloadsDir, '$stem-$counter$ext');
        counter++;
      } while (await File(targetPath).exists());
    }

    await File(targetPath).writeAsBytes(bytes, flush: true);
    return targetPath;
  }

  Future<void> _onBackup() async {
    // Show section selection dialog
    final sections = await _showBackupSectionDialog();
    if (sections == null || sections.isEmpty) return; // User cancelled

    await _runAction('backup', () async {
      final gateway = ref.read(gatewayClientProvider);
      final response = await gateway.call('config.backup', {
        'sections': sections.toList(),
      });

      // Backend returns a local temp file path — no base64 transfer needed.
      final tempPath = response['path'] as String?;
      final filename = response['filename'] as String? ?? 'ghost-backup.zip';

      if (tempPath != null) {
        final tempFile = File(tempPath);
        try {
          final bytes = await tempFile.readAsBytes();
          String? savedPath;
          if (widget.onSaveBackupFile != null) {
            savedPath = await widget.onSaveBackupFile!(filename, bytes);
          } else if (kIsWeb) {
            savedPath = await FilePicker.saveFile(
              dialogTitle: 'settings.maintenance.backup_button'.tr(),
              fileName: filename,
              bytes: bytes,
            );
          } else {
            savedPath = await _saveBytesToDownloads(filename, bytes);
          }

          if (savedPath != null && mounted) {
            AppSnackBar.showSuccess(
              context,
              kIsWeb
                  ? 'settings.maintenance.backup_success'.tr()
                  : 'settings.maintenance.backup_success_path'.tr(
                      namedArgs: {'path': savedPath},
                    ),
            );
          }
        } finally {
          if (await tempFile.exists()) {
            await tempFile.delete();
          }
        }
      }
    });
  }

  /// Shows a dialog to let the user pick which sections to include in the backup.
  /// Returns the selected sections set, or null if cancelled.
  Future<Set<String>?> _showBackupSectionDialog() async {
    const initial = <String>{
      'config',
      'vault',
      'sessions',
      'skills',
      'design',
      'automations',
      'memory',
      'ontology',
    };

    return showDialog<Set<String>>(
      context: context,
      builder: (ctx) => const _BackupSectionDialog(initialSelected: initial),
    );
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
    if (filePath == null || !mounted) return;

    Map<String, dynamic> inspection;
    try {
      final gateway = ref.read(gatewayClientProvider);
      final raw = await gateway.call('config.inspectBackup', {'path': filePath});
      inspection = Map<String, dynamic>.from(raw as Map);
    } catch (e) {
      if (mounted) {
        showAppErrorDialog(context, e.toString());
      }
      return;
    }

    if (!mounted) return;

    final availableSections = (inspection['sections'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .toList();
    final hasManifest = inspection['hasManifest'] == true;
    final createdAt = inspection['createdAt'] as String?;

    final selectedSections = await _showRestoreConfirmDialog(
      availableSections: availableSections,
      hasManifest: hasManifest,
      createdAt: createdAt,
    );
    if (selectedSections == null || selectedSections.isEmpty || !mounted) {
      return;
    }

    await _runAction('restore', () async {
      final gateway = ref.read(gatewayClientProvider);
      final pendingRestartNotifier = ref.read(pendingRestartProvider.notifier);
      final configNotifier = ref.read(configProvider.notifier);
      final restartTitle = 'settings.maintenance.restore_restart_title'.tr();
      final restartMessage = 'settings.maintenance.restore_restart_content'.tr();

      final response = await gateway.call('config.restore', {
        'path': filePath,
        if (hasManifest || availableSections.isNotEmpty)
          'sections': selectedSections.toList(),
      });
      final resMap = Map<String, dynamic>.from(response as Map);
      final restartRequired = resMap['restartRequired'] as bool? ??
          (resMap['status'] == 'restoring');
      final restoredToken = resMap['token'] as String?;

      if (!restartRequired) {
        await configNotifier.refresh();
        if (!mounted) return;
        final sectionLabels = selectedSections
            .map((key) => _BackupSectionMeta.labelFor(key).tr())
            .join(', ');
        AppSnackBar.showSuccess(
          context,
          'settings.maintenance.restore_partial_success'.tr(
            namedArgs: {'sections': sectionLabels},
          ),
        );
        return;
      }

      final restartState = PendingRestartState(
        title: restartTitle,
        message: restartMessage,
        token: restoredToken,
      );
      pendingRestartNotifier.requireRestart(restartState);

      if (!MainApp.isActive && mounted) {
        await AppAlertDialog.showRestartRequired(
          context: context,
          title: restartState.title,
          message: restartState.message,
          token: restoredToken,
          showToken: !InternalGatewayManager().isRunning,
        );
      }
    });
  }

  Future<Set<String>?> _showRestoreConfirmDialog({
    required List<String> availableSections,
    required bool hasManifest,
    String? createdAt,
  }) async {
    final effectiveList = availableSections.isNotEmpty
        ? availableSections
        : _BackupSectionMeta.all.map((s) => s.$1).toList();
    final selected = Set<String>.from(effectiveList);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => _RestoreSectionDialog(
        availableSections: effectiveList,
        initialSelected: selected,
        hasManifest: hasManifest,
        createdAt: createdAt,
      ),
    );
    if (confirmed != true) return null;
    return selected;
  }

}

// ---------------------------------------------------------------------------
// Backup & Restore Section Metadata & Dialogs
// ---------------------------------------------------------------------------

class _BackupSectionMeta {
  const _BackupSectionMeta._();

  static const all = [
    ('config', Icons.settings_rounded, 'settings.maintenance.backup_section_config', 'settings.maintenance.backup_section_config_desc'),
    ('vault', Icons.lock_rounded, 'settings.maintenance.backup_section_vault', 'settings.maintenance.backup_section_vault_desc'),
    ('sessions', Icons.chat_bubble_outline_rounded, 'settings.maintenance.backup_section_sessions', 'settings.maintenance.backup_section_sessions_desc'),
    ('skills', Icons.extension_rounded, 'settings.maintenance.backup_section_skills', 'settings.maintenance.backup_section_skills_desc'),
    ('design', Icons.palette_rounded, 'settings.maintenance.backup_section_design', 'settings.maintenance.backup_section_design_desc'),
    ('automations', Icons.bolt_rounded, 'settings.maintenance.backup_section_automations', 'settings.maintenance.backup_section_automations_desc'),
    ('memory', Icons.memory_rounded, 'settings.maintenance.backup_section_memory', 'settings.maintenance.backup_section_memory_desc'),
    ('ontology', Icons.hub_rounded, 'settings.maintenance.backup_section_ontology', 'settings.maintenance.backup_section_ontology_desc'),
  ];

  static (String, IconData, String, String) byKey(String key) {
    return all.firstWhere(
      (s) => s.$1 == key,
      orElse: () => (
        key,
        Icons.folder_outlined,
        key,
        '',
      ),
    );
  }

  static String labelFor(String key) => byKey(key).$3;
}

class _BackupSectionDialog extends StatefulWidget {
  const _BackupSectionDialog({required this.initialSelected});
  final Set<String> initialSelected;

  @override
  State<_BackupSectionDialog> createState() => _BackupSectionDialogState();
}

class _BackupSectionDialogState extends State<_BackupSectionDialog> {
  late final Set<String> _selected;

  @override
  void initState() {
    super.initState();
    _selected = Set<String>.from(widget.initialSelected);
  }

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      title: Text('settings.maintenance.backup_select_title'.tr()),
      content: SizedBox(
        width: 480,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.65,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'settings.maintenance.backup_select_desc'.tr(),
                  style: TextStyle(
                    fontSize: AppConstants.fontSizeSmall,
                    color: AppColors.textMain.withValues(alpha: 0.7),
                  ),
                ),
                const SizedBox(height: 16),
                ..._BackupSectionMeta.all.map((s) {
                  final (key, icon, label, desc) = s;
                  final isSelected = _selected.contains(key);
                  return _SectionTile(
                    icon: icon,
                    label: label.tr(),
                    desc: desc.tr(),
                    value: isSelected,
                    onChanged: (v) {
                      setState(() {
                        if (v == true) {
                          _selected.add(key);
                        } else {
                          _selected.remove(key);
                        }
                      });
                    },
                  );
                }),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: Text('common.cancel'.tr()),
        ),
        TextButton(
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.of(context).pop(Set<String>.from(_selected)),
          child: Text(
            'settings.maintenance.backup_button'.tr(),
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: _selected.isEmpty ? AppColors.textDim : AppColors.primary,
            ),
          ),
        ),
      ],
    );
  }
}

class _RestoreSectionDialog extends StatefulWidget {
  const _RestoreSectionDialog({
    required this.availableSections,
    required this.initialSelected,
    required this.hasManifest,
    this.createdAt,
  });

  final List<String> availableSections;
  final Set<String> initialSelected;
  final bool hasManifest;
  final String? createdAt;

  @override
  State<_RestoreSectionDialog> createState() => _RestoreSectionDialogState();
}

class _RestoreSectionDialogState extends State<_RestoreSectionDialog> {
  late final Set<String> _selected;

  @override
  void initState() {
    super.initState();
    _selected = Set<String>.from(widget.initialSelected);
  }

  @override
  Widget build(BuildContext context) {
    final isPureOntology =
        _selected.length == 1 && _selected.contains('ontology');
    final allowToggle = widget.availableSections.length > 1;

    return AppAlertDialog(
      title: Text('settings.maintenance.restore_confirm_title'.tr()),
      content: SizedBox(
        width: 480,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.65,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isPureOntology
                      ? 'settings.maintenance.restore_ontology_hot_desc'.tr()
                      : 'settings.maintenance.restore_confirm_content'.tr(),
                  style: TextStyle(
                    fontSize: AppConstants.fontSizeSmall,
                    color: AppColors.textMain.withValues(alpha: 0.75),
                    height: 1.4,
                  ),
                ),
                if (widget.createdAt != null &&
                    widget.createdAt!.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    '${'settings.maintenance.restore_manifest_date'.tr()}: ${widget.createdAt}',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: AppColors.textDim,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Text(
                  (allowToggle
                          ? 'settings.maintenance.restore_select_sections'
                          : 'settings.maintenance.restore_included_sections')
                      .tr(),
                  style: const TextStyle(
                    fontSize: AppConstants.fontSizeCaption,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textDim,
                  ),
                ),
                const SizedBox(height: 8),
                ...widget.availableSections.map((key) {
                  final (_, icon, label, desc) = _BackupSectionMeta.byKey(key);
                  final isSelected = _selected.contains(key);
                  return _SectionTile(
                    icon: icon,
                    label: label.tr(),
                    desc: desc.isEmpty ? '' : desc.tr(),
                    value: isSelected,
                    onChanged: allowToggle
                        ? (v) {
                            setState(() {
                              if (v == true) {
                                _selected.add(key);
                              } else {
                                _selected.remove(key);
                              }
                            });
                            widget.initialSelected
                              ..clear()
                              ..addAll(_selected);
                          }
                        : (_) {},
                  );
                }),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text('common.cancel'.tr()),
        ),
        TextButton(
          onPressed:
              _selected.isEmpty ? null : () => Navigator.of(context).pop(true),
          child: Text(
            'settings.maintenance.restore_button'.tr(),
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: _selected.isEmpty
                  ? AppColors.textDim
                  : (isPureOntology ? AppColors.primary : AppColors.errorDark),
            ),
          ),
        ),
      ],
    );
  }
}

class _SectionTile extends StatelessWidget {
  const _SectionTile({
    required this.icon,
    required this.label,
    required this.desc,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final String desc;
  final bool value;
  final ValueChanged<bool?> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Icon(icon, size: 20, color: value ? AppColors.primary : AppColors.textDim),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: AppConstants.fontSizeBody,
                      fontWeight: FontWeight.w600,
                      color: value ? AppColors.textMain : AppColors.textDim,
                    ),
                  ),
                  Text(
                    desc,
                    style: const TextStyle(
                      fontSize: AppConstants.fontSizeSmall,
                      color: AppColors.textDim,
                    ),
                  ),
                ],
              ),
            ),
            Checkbox(
              value: value,
              onChanged: onChanged,
              activeColor: AppColors.primary,
              side: const BorderSide(color: AppColors.border, width: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}

