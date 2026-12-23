import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import '../../../../core/constants.dart';
import '../../../../providers/gateway_provider.dart';
import '../../../widgets/app_styles.dart';
import '../../../widgets/skills_selector_widget.dart';
import '../../../widgets/app_dialogs.dart';
import '../../../widgets/app_snackbar.dart';
import '../../../widgets/code_view.dart';

class SkillsTab extends ConsumerStatefulWidget {
  const SkillsTab({super.key, this.onBack, this.onNext, this.topPadding});
  final VoidCallback? onBack;
  final VoidCallback? onNext;
  final double? topPadding;

  @override
  ConsumerState<SkillsTab> createState() => _SkillsTabState();
}

class _SkillsTabState extends ConsumerState<SkillsTab> with SettingsSaveMixin {
  String? _activeAction;

  Future<void> _runAction(
    String action,
    Future<void> Function() task, {
    String? successMessage,
  }) async {
    if (mounted) setState(() => _activeAction = action);
    try {
      await handleSave(task, successMessage: successMessage);
    } finally {
      if (mounted) setState(() => _activeAction = null);
    }
  }

  Future<void> _downloadFromGithub() async {
    final urlController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: Text('settings.skills.download_title'.tr()),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'settings.skills.download_desc'.tr(),
              style: const TextStyle(color: AppColors.textDim, fontSize: 13),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: urlController,
              autofocus: true,
              style: const TextStyle(color: AppColors.white),
              decoration: AppInputDecoration.standard(
                'settings.skills.url_label'.tr(),
              ).copyWith(hintText: 'https://...'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('common.cancel'.tr(), style: const TextStyle(color: AppColors.textDim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('common.ok'.tr(), style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true && urlController.text.isNotEmpty) {
      await _runAction('download', () async {
        await ref
            .read(configProvider.notifier)
            .downloadSkillFromGithub(urlController.text);
      }, successMessage: 'settings.skills.download_success'.tr());
    }
  }

  Future<void> _installSkill() async {
    FilePickerResult? result;
    try {
      result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['zip'],
        withData: true,
      );
    } catch (e) {
      if (mounted) {
        showAppErrorDialog(context, 'file_picker.pick_error'.tr(namedArgs: {'error': e.toString()}));
      }
      return;
    }

    if (result == null) return;

    await _runAction('install', () async {
      final file = result!.files.single;
      List<int>? bytes = file.bytes;

      if (bytes == null && file.path != null) {
        bytes = await File(file.path!).readAsBytes();
      }

      if (bytes == null) return;

      final base64Zip = base64Encode(bytes);
      await ref.read(configProvider.notifier).installSkill(base64Zip);
    }, successMessage: 'settings.skills.install_success'.tr());
  }

  Future<void> _backupSkills() async {
    await _runAction('backup', () async {
      final data = await ref.read(configProvider.notifier).backupSkills();
      if (data == null) return;

      final path = await FilePicker.saveFile(
        dialogTitle: 'settings.skills.save_dialog'.tr(),
        fileName: 'ghost_skills.json',
      );
      if (path != null) {
        await File(path).writeAsString(data);
        if (mounted) {
          AppSnackBar.showSuccess(context, 'settings.skills.backup_success'.tr());
        }
      }
    });
  }

  Future<void> _restoreSkills() async {
    await _runAction('restore', () async {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (result != null && result.files.single.path != null) {
        final data = await File(result.files.single.path!).readAsString();
        await ref.read(configProvider.notifier).restoreSkills(data);
        if (mounted) {
          AppSnackBar.showSuccess(context, 'settings.skills.restore_success'.tr());
        }
      }
    });
  }

  void _createNew() {
    showDialog<void>(
      context: context,
      builder: (ctx) => const _SkillCreateDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final skillsAsync = ref.watch(skillsProvider);

    return AppSettingsPage(
      onBack: widget.onBack,
      onNext: widget.onNext,
      topPadding: widget.topPadding,
      children: [
        const AppSectionHeader(
          'settings.skills.section',
          large: true,
        ),
        Text(
          'settings.skills.desc'.tr(),
          style: TextStyle(
            color: AppColors.textDim.withValues(alpha: 0.85),
            fontSize: AppConstants.fontSizeSmall,
          ),
        ),
        const SizedBox(height: AppConstants.settingsContentSpacing),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            AppActionButton(
              label: 'settings.skills.create_new',
              icon: Icons.add,
              onPressed: _createNew,
              isPrimary: true,
            ),
            AppActionButton(
              label: 'settings.skills.install',
              icon: Icons.upload_file,
              onPressed: isSaveLoading || _activeAction != null
                  ? null
                  : () {
                      _installSkill();
                    },
              isLoading: _activeAction == 'install',
            ),
            AppActionButton(
              label: 'settings.skills.download_url',
              icon: Icons.cloud_download,
              onPressed: isSaveLoading || _activeAction != null
                  ? null
                  : () {
                      _downloadFromGithub();
                    },
              isLoading: _activeAction == 'download',
            ),
            AppActionButton(
              label: 'settings.skills.backup',
              icon: Icons.backup,
              onPressed: isSaveLoading || _activeAction != null
                  ? null
                  : () {
                      _backupSkills();
                    },
              isLoading: _activeAction == 'backup',
            ),
            AppActionButton(
              label: 'settings.skills.restore',
              icon: Icons.restore,
              onPressed: isSaveLoading || _activeAction != null
                  ? null
                  : () {
                      _restoreSkills();
                    },
              isLoading: _activeAction == 'restore',
            ),
          ],
        ),
        const SizedBox(height: AppConstants.settingsSectionSpacing),
        SkillsSelector(
          isManagement: true,
          title: '', // No internal header
          onPolicyChanged: (slug, {bool? hitlExempt, bool? system1Exempt}) async {
            await ref.read(configProvider.notifier).setSkillPolicy(
                  slug,
                  hitlExempt: hitlExempt,
                  system1Exempt: system1Exempt,
                );
          },

          onTap: (slug) {
            final skills = skillsAsync.value ?? [];
            final skill = skills.firstWhere((s) => s['slug'] == slug);
            showDialog<void>(
              context: context,
              builder: (ctx) => _SkillEditDialog(
                slug: slug,
                name: (skill['name'] as String?) ?? slug,
                readOnly: ((skill['source'] as String?) ?? 'user') != 'user',
              ),
            );
          },
          onDelete: (slug) async {
            final skills = skillsAsync.value ?? [];
            final skill = skills.firstWhere((s) => s['slug'] == slug);
            final config = ref.read(configProvider);
            final isUsedByIdentity = config.agent.skills.contains(slug);
            final isUsedByCustomAgent = config.customAgents.any((agent) {
              return agent.skills.contains(slug);
            });

            final bool? confirmed;
            if (isUsedByIdentity || isUsedByCustomAgent) {
              confirmed = await AppAlertDialog.showConfirmation(
                context: context,
                title: 'settings.skills.delete_confirm_used_title'.tr(),
                content: 'settings.skills.delete_confirm_used_content'.tr(
                  namedArgs: {'name': (skill['name'] as String?) ?? slug},
                ),
                confirmLabel: 'common.delete'.tr(),
                isDestructive: true,
              );
            } else {
              confirmed = await AppAlertDialog.showConfirmation(
                context: context,
                title: 'settings.skills.delete_title'.tr(),
                content: 'settings.skills.delete_content'.tr(
                  namedArgs: {'name': (skill['name'] as String?) ?? slug},
                ),
                confirmLabel: 'common.delete'.tr(),
                isDestructive: true,
              );
            }

            if (confirmed == true && mounted) {
              final hasDisabledIdentity =
                  config.agent.disabledSkills.contains(slug);
              if (isUsedByIdentity || hasDisabledIdentity) {
                final nextSkills =
                    config.agent.skills.where((s) => s != slug).toList();
                final nextDisabled = config.agent.disabledSkills
                    .where((s) => s != slug)
                    .toList();
                await ref.read(configProvider.notifier).updateAgentSkills(
                      nextSkills,
                      disabledSkills: nextDisabled,
                    );
              }
              if (mounted) {
                final currentConfig = ref.read(configProvider);
                for (final agent in currentConfig.customAgents) {
                  if (agent.skills.contains(slug) ||
                      agent.disabledSkills.contains(slug)) {
                    final nextSkills =
                        agent.skills.where((s) => s != slug).toList();
                    final nextDisabled =
                        agent.disabledSkills.where((s) => s != slug).toList();
                    await ref.read(configProvider.notifier).updateCustomAgent(
                          agent
                              .copyWith(
                                skills: nextSkills,
                                disabledSkills: nextDisabled,
                              )
                              .toJson(),
                        );
                  }
                }
              }
              if (mounted) {
                await ref.read(configProvider.notifier).deleteSkill(slug);
              }
            }
          },
        ),
      ],
    );
  }
}

class _SkillEditDialog extends ConsumerStatefulWidget {
  const _SkillEditDialog({
    required this.slug,
    required this.name,
    this.readOnly = false,
  });
  final String slug;
  final String name;
  final bool readOnly;

  @override
  ConsumerState<_SkillEditDialog> createState() => _SkillEditDialogState();
}

class _SkillEditDialogState extends ConsumerState<_SkillEditDialog> {
  final _codeController = TextEditingController();
  bool _isLoading = true;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _loadContent();
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _loadContent() async {
    final content = await ref
        .read(configProvider.notifier)
        .getSkillMarkdown(widget.slug);
    if (mounted) {
      _codeController.text = content;
      setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      title: Text(
        widget.readOnly
            ? 'settings.skills.view_title'.tr(namedArgs: {'name': widget.name})
            : 'settings.skills.edit_title'.tr(namedArgs: {'name': widget.name}),
      ),
      content: SizedBox(
        width: 800,
        height: 600,
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : GhostCodeEditor(
                controller: _codeController,
                expands: true,
                readOnly: widget.readOnly,
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            widget.readOnly ? 'common.close'.tr() : 'common.cancel'.tr(),
            style: const TextStyle(color: AppColors.textDim),
          ),
        ),
        if (!widget.readOnly)
          AppSaveButton(
            onPressed: () async {
              setState(() => _isSaving = true);
              await ref
                  .read(configProvider.notifier)
                  .updateSkillMarkdown(widget.slug, _codeController.text);
              if (context.mounted) Navigator.pop(context);
            },
            label: 'common.save',
            isLoading: _isSaving,
          ),
      ],
    );
  }
}

class _SkillCreateDialog extends ConsumerStatefulWidget {
  const _SkillCreateDialog();

  @override
  ConsumerState<_SkillCreateDialog> createState() => _SkillCreateDialogState();
}

class _SkillCreateDialogState extends ConsumerState<_SkillCreateDialog> {
  final _nameController = TextEditingController();
  final _descController = TextEditingController();
  final _emojiController = TextEditingController(text: '🛠️');
  String _type = 'python';
  bool _isCreating = false;

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      title: Text('settings.skills.new_title'.tr()),
      content: SizedBox(
        width: 500,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameController,
              autofocus: true,
              style: const TextStyle(color: AppColors.white),
              decoration: AppInputDecoration.standard(
                'settings.skills.name_label'.tr(),
              ).copyWith(hintText: 'settings.skills.name_hint'.tr()),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _descController,
              style: const TextStyle(color: AppColors.white),
              decoration: AppInputDecoration.standard(
                'settings.skills.desc_label'.tr(),
              ).copyWith(hintText: 'settings.skills.desc_hint'.tr()),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _emojiController,
              style: const TextStyle(color: AppColors.white),
              decoration: AppInputDecoration.standard(
                'settings.skills.emoji_label'.tr(),
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'settings.skills.type_label'.tr(),
              style: const TextStyle(color: AppColors.textDim, fontSize: 13),
            ),
            const SizedBox(height: 8),
            RadioGroup<String>(
              groupValue: _type,
              onChanged: (val) => setState(() => _type = val!),
              child: Row(
                children: [
                  Expanded(
                    child: Material(
                      color: Colors.transparent,
                      child: RadioListTile<String>(
                        title: Text('settings.skills.type_python'.tr(), style: const TextStyle(color: AppColors.white, fontSize: 14)),
                        value: 'python',
                        activeColor: AppColors.primary,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Material(
                      color: Colors.transparent,
                      child: RadioListTile<String>(
                        title: Text('settings.skills.type_node'.tr(), style: const TextStyle(color: AppColors.white, fontSize: 14)),
                        value: 'node',
                        activeColor: AppColors.primary,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('common.cancel'.tr(), style: const TextStyle(color: AppColors.textDim)),
        ),
        AppSaveButton(
          onPressed: () async {
            if (_nameController.text.trim().isEmpty) return;
            
            setState(() => _isCreating = true);
            try {
              await ref.read(configProvider.notifier).createSkill(
                    name: _nameController.text.trim(),
                    description: _descController.text.trim(),
                    type: _type,
                    emoji: _emojiController.text.trim(),
                  );
              if (mounted) {
                AppSnackBar.showSuccess(context, 'settings.skills.create_success'.tr());
                Navigator.pop(context);
              }
            } catch (e) {
              if (mounted) {
                showAppErrorDialog(context, e.toString());
              }
            } finally {
              if (mounted) setState(() => _isCreating = false);
            }
          },
          label: 'settings.skills.create_button',
          isLoading: _isCreating,
        ),
      ],
    );
  }
}
