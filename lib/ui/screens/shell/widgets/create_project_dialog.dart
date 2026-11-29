import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../core/constants.dart';
import '../../../../providers/gateway_provider.dart';
import '../../../../providers/shell_provider.dart';
import '../../../widgets/app_dialogs.dart';
import '../../../widgets/app_snackbar.dart';
import '../../../widgets/app_styles.dart';

class CreateProjectDialog extends ConsumerStatefulWidget {
  const CreateProjectDialog({
    super.key,
    this.initialParentDir,
    this.pickDirectoryOverride,
  });

  final String? initialParentDir;
  final Future<String?> Function()? pickDirectoryOverride;

  @override
  ConsumerState<CreateProjectDialog> createState() =>
      _CreateProjectDialogState();
}

class _CreateProjectDialogState extends ConsumerState<CreateProjectDialog> {
  final _nameController = TextEditingController();
  late final TextEditingController _parentDirController;
  bool _gitInit = true;
  bool _isSubmitting = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final initialParent = _resolveInitialParentDir();
    _parentDirController = TextEditingController(text: initialParent);
  }

  String _resolveInitialParentDir() {
    if (widget.initialParentDir != null &&
        widget.initialParentDir!.trim().isNotEmpty) {
      return widget.initialParentDir!.trim();
    }
    final wsState = ref.read(workspacesProvider);
    final active = wsState.activeProject;
    if (active != null && !active.isDefault && active.rootPath.trim().isNotEmpty) {
      return p.dirname(active.rootPath);
    }
    if (wsState.defaultWorkspacePath.trim().isNotEmpty) {
      return p.dirname(wsState.defaultWorkspacePath);
    }
    return '';
  }

  @override
  void dispose() {
    _nameController.dispose();
    _parentDirController.dispose();
    super.dispose();
  }

  String? _validateName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return 'workspaces.error_name_empty'.tr();
    }
    if (trimmed == '.' ||
        trimmed == '..' ||
        trimmed.startsWith('.') ||
        trimmed.contains('/') ||
        trimmed.contains('\\') ||
        trimmed.contains('..') ||
        trimmed.contains('\x00') ||
        RegExp(r'[\x00-\x1f<>:"|?*]').hasMatch(trimmed)) {
      return 'workspaces.error_name_invalid'.tr();
    }
    return null;
  }

  String get _previewPath {
    final parent = _parentDirController.text.trim();
    final name = _nameController.text.trim();
    if (parent.isEmpty && name.isEmpty) return '—';
    if (parent.isEmpty) return name;
    if (name.isEmpty) return p.join(parent, '<project>');
    return p.join(parent, name);
  }

  Future<void> _pickParentDir() async {
    if (kIsWeb && widget.pickDirectoryOverride == null) {
      if (mounted) {
        AppSnackBar.showError(context, 'workspaces.web_picker_error'.tr());
      }
      return;
    }
    try {
      final picked = widget.pickDirectoryOverride != null
          ? await widget.pickDirectoryOverride!()
          : await FilePicker.platform.getDirectoryPath(
              dialogTitle: 'workspaces.pick_parent_dir'.tr(),
            );
      if (picked != null && picked.trim().isNotEmpty && mounted) {
        setState(() {
          _parentDirController.text = picked.trim();
          _errorText = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText =
              'file_picker.pick_error'.tr(namedArgs: {'error': e.toString()});
        });
      }
    }
  }

  Future<void> _submit() async {
    final nameError = _validateName(_nameController.text);
    final parentDir = _parentDirController.text.trim();
    if (nameError != null) {
      setState(() => _errorText = nameError);
      return;
    }
    if (parentDir.isEmpty) {
      setState(() => _errorText = 'workspaces.error_parent_empty'.tr());
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorText = null;
    });

    try {
      final notifier = ref.read(workspacesProvider.notifier);
      final res = await notifier.createWorkspace(
            parentDir: parentDir,
            name: _nameController.text.trim(),
            gitInit: _gitInit,
          );
      if (!mounted) return;
      final activeId = ref.read(workspacesProvider).activeWorkspaceId;
      if (activeId != null && activeId.isNotEmpty) {
        ref.read(shellProvider.notifier).setActiveWorkspace(activeId);
        notifier.syncActiveSessionForWorkspace(activeId);
      }
      final gitWarning = res['gitWarning'] as String?;
      if (gitWarning != null && gitWarning.isNotEmpty) {
        AppSnackBar.show(
          context,
          'workspaces.created_git_warning'.tr(
            namedArgs: {
              'name': _nameController.text.trim(),
              'warning': gitWarning,
            },
          ),
          icon: Icons.warning_amber_rounded,
          iconColor: AppColors.warning,
        );
      } else {
        AppSnackBar.showSuccess(
          context,
          'workspaces.created_success'.tr(
            namedArgs: {'name': _nameController.text.trim()},
          ),
        );
      }
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorText = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final nameValidation =
        _nameController.text.isEmpty ? null : _validateName(_nameController.text);

    return AppAlertDialog(
      title: Row(
        children: [
          const Icon(
            Icons.create_new_folder_outlined,
            size: 18,
            color: AppColors.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'workspaces.create_dialog_title'.tr().toUpperCase(),
              style: const TextStyle(
                fontSize: AppConstants.fontSizeSubhead,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.0,
              ),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'workspaces.create_dialog_desc'.tr(),
              style: const TextStyle(
                color: AppColors.textDim,
                fontSize: AppConstants.fontSizeSmall,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            const AppFormLabel('workspaces.project_name_label'),
            const SizedBox(height: 6),
            TextField(
              controller: _nameController,
              autofocus: true,
              style: const TextStyle(
                color: AppColors.textMain,
                fontSize: AppConstants.fontSizeBody,
              ),
              onChanged: (_) => setState(() => _errorText = null),
              onSubmitted: (_) => _submit(),
              decoration: AppInputDecoration.compact(
                hint: 'workspaces.project_name_hint'.tr(),
                prefixIcon: const Icon(
                  Icons.code,
                  size: AppConstants.iconSizeSmall,
                  color: AppColors.textDim,
                ),
              ),
            ),
            if (nameValidation != null) ...[
              const SizedBox(height: 6),
              Text(
                nameValidation,
                style: const TextStyle(
                  color: AppColors.error,
                  fontSize: 11,
                ),
              ),
            ],
            const SizedBox(height: 16),
            const AppFormLabel('workspaces.parent_dir_label'),
            const SizedBox(height: 6),
            TextField(
              controller: _parentDirController,
              style: const TextStyle(
                color: AppColors.textMain,
                fontSize: AppConstants.fontSizeBody,
                fontFamily: 'monospace',
              ),
              onChanged: (_) => setState(() => _errorText = null),
              decoration: AppInputDecoration.compact(
                hint: 'workspaces.parent_dir_hint'.tr(),
                prefixIcon: const Icon(
                  AppConstants.folderIcon,
                  size: AppConstants.iconSizeSmall,
                  color: AppColors.textDim,
                ),
                suffixIcon: IconButton(
                  onPressed: _pickParentDir,
                  icon: const Icon(
                    Icons.folder_open,
                    size: AppConstants.iconSizeSmall,
                    color: AppColors.primary,
                  ),
                  tooltip: 'common.browse'.tr(),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.surface,
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'workspaces.target_preview'.tr().toUpperCase(),
                    style: const TextStyle(
                      color: AppColors.textDim,
                      fontSize: 10,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _previewPath,
                    style: const TextStyle(
                      color: AppColors.textMain,
                      fontSize: 11,
                      fontFamily: 'monospace',
                    ),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 2,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            InkWell(
              onTap: () => setState(() => _gitInit = !_gitInit),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: Checkbox(
                        value: _gitInit,
                        onChanged: (v) =>
                            setState(() => _gitInit = v ?? false),
                        activeColor: AppColors.primary,
                        checkColor: AppColors.black,
                        side: const BorderSide(color: AppColors.border),
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.zero,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'workspaces.init_git_label'.tr(),
                        style: const TextStyle(
                          color: AppColors.textMain,
                          fontSize: AppConstants.fontSizeBody,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.error.withValues(alpha: 0.12),
                  border: Border.all(color: AppColors.error),
                ),
                child: Text(
                  _errorText!,
                  style: const TextStyle(
                    color: AppColors.error,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
          child: Text(
            'common.cancel'.tr(),
            style: const TextStyle(color: AppColors.textDim),
          ),
        ),
        ElevatedButton(
          onPressed: _isSubmitting ? null : _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: AppColors.black,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.zero,
            ),
          ),
          child: _isSubmitting
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.black,
                  ),
                )
              : Text(
                  'workspaces.create_confirm'.tr().toUpperCase(),
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 12,
                    letterSpacing: 0.8,
                  ),
                ),
        ),
      ],
    );
  }
}
