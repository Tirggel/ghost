// Ghost — Toolbox Plugins & Lifecycle Hooks Tab ("The Monolith").

import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/constants.dart';
import '../../../../providers/gateway_provider.dart';
import '../../../widgets/app_dialogs.dart';
import '../../../widgets/app_snackbar.dart';
import '../../../widgets/app_styles.dart';

class PluginsTab extends ConsumerStatefulWidget {
  const PluginsTab({super.key, this.onBack, this.onNext, this.topPadding});

  final VoidCallback? onBack;
  final VoidCallback? onNext;
  final double? topPadding;

  @override
  ConsumerState<PluginsTab> createState() => _PluginsTabState();
}

class _PluginsTabState extends ConsumerState<PluginsTab> {
  bool _loading = true;
  bool _busy = false;
  bool _hooksEnabled = true;
  bool _rulesEnabled = true;
  List<String> _trustedWorkspaces = const [];
  List<Map<String, dynamic>> _plugins = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final client = ref.read(gatewayClientProvider);
      final res = await client.call('plugins.list');
      final list = (res['plugins'] as List<dynamic>?)
              ?.whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList() ??
          const <Map<String, dynamic>>[];
      if (mounted) {
        setState(() {
          _plugins = list;
          _hooksEnabled = res['hooksEnabled'] as bool? ?? true;
          _rulesEnabled = res['loadWorkspaceRules'] as bool? ?? true;
          _trustedWorkspaces = (res['trustedWorkspaceHooks'] as List<dynamic>?)
                  ?.map((e) => e.toString())
                  .toList() ??
              const [];
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '$e';
        });
      }
    }
  }

  Future<void> _importZip() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['zip'],
      withData: kIsWeb,
    );
    if (result == null || result.files.isEmpty) return;
    final picked = result.files.first;
    final bytes = picked.bytes ??
        (!kIsWeb && picked.path != null
            ? await File(picked.path!).readAsBytes()
            : await picked.xFile.readAsBytes());
    final client = ref.read(gatewayClientProvider);
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await client.call('plugins.importZip', {
        'zipBase64': base64Encode(bytes),
      });
      if (mounted) {
        AppSnackBar.showSuccess(context, 'settings.plugins.import_success'.tr());
      }
      await _load();
    } catch (e) {
      if (mounted) showAppErrorDialog(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _togglePlugin(String name, bool enabled) async {
    final client = ref.read(gatewayClientProvider);
    setState(() => _busy = true);
    try {
      await client.call('plugins.setEnabled', {
        'name': name,
        'enabled': enabled,
      });
      await _load();
    } catch (e) {
      if (mounted) AppSnackBar.showError(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removePlugin(String name, String displayName) async {
    final confirmed = await AppAlertDialog.showConfirmation(
      context: context,
      title: 'settings.plugins.remove_title'.tr(),
      content: 'settings.plugins.remove_content'.tr(
        namedArgs: {'name': displayName},
      ),
      confirmLabel: 'common.delete'.tr(),
      isDestructive: true,
    );
    if (confirmed != true) return;
    final client = ref.read(gatewayClientProvider);
    setState(() => _busy = true);
    try {
      await client.call('plugins.remove', {'name': name});
      await _load();
    } catch (e) {
      if (mounted) AppSnackBar.showError(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleHooks(bool enabled) async {
    final client = ref.read(gatewayClientProvider);
    setState(() => _hooksEnabled = enabled);
    try {
      await client.call('plugins.setHooksEnabled', {'enabled': enabled});
    } catch (e) {
      if (mounted) {
        setState(() => _hooksEnabled = !enabled);
        AppSnackBar.showError(context, '$e');
      }
    }
  }

  Future<void> _toggleRules(bool enabled) async {
    final client = ref.read(gatewayClientProvider);
    setState(() => _rulesEnabled = enabled);
    try {
      await client.call('plugins.setRulesEnabled', {'enabled': enabled});
    } catch (e) {
      if (mounted) {
        setState(() => _rulesEnabled = !enabled);
        AppSnackBar.showError(context, '$e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.only(top: widget.topPadding ?? 0, bottom: 32),
      children: [
        AppSectionHeader('settings.plugins.title'.tr()),
        const SizedBox(height: AppConstants.settingsHeaderSpacing),
        Text(
          'settings.plugins.subtitle'.tr(),
          style: const TextStyle(
            color: AppColors.textDim,
            fontSize: AppConstants.fontSizeBody,
          ),
        ),
        const SizedBox(height: AppConstants.settingsContentSpacing),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            AppActionButton(
              label: 'settings.plugins.import_zip',
              icon: Icons.upload_file_outlined,
              isLoading: _busy,
              onPressed: _busy ? null : _importZip,
            ),
            AppActionButton(
              label: 'common.refresh',
              icon: Icons.refresh_rounded,
              onPressed: _loading ? null : _load,
            ),
          ],
        ),
        const SizedBox(height: AppConstants.settingsSectionSpacing),
        AppSectionLabel('settings.plugins.hooks_section'.tr()),
        const SizedBox(height: AppConstants.settingsHeaderSpacing),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border.all(color: AppColors.border, width: 0.5),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'settings.plugins.hooks_toggle'.tr(),
                      style: const TextStyle(
                        color: AppColors.textMain,
                        fontSize: AppConstants.fontSizeBody,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'settings.plugins.hooks_desc'.tr(),
                      style: const TextStyle(
                        color: AppColors.textDim,
                        fontSize: AppConstants.fontSizeSmall,
                      ),
                    ),
                  ],
                ),
              ),
              AppSwitch(
                value: _hooksEnabled,
                onChanged: _toggleHooks,
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border.all(color: AppColors.border, width: 0.5),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'settings.plugins.rules_toggle'.tr(),
                      style: const TextStyle(
                        color: AppColors.textMain,
                        fontSize: AppConstants.fontSizeBody,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'settings.plugins.rules_desc'.tr(),
                      style: const TextStyle(
                        color: AppColors.textDim,
                        fontSize: AppConstants.fontSizeSmall,
                      ),
                    ),
                  ],
                ),
              ),
              AppSwitch(
                value: _rulesEnabled,
                onChanged: _toggleRules,
              ),
            ],
          ),
        ),
        if (_trustedWorkspaces.isNotEmpty) ...[
          const SizedBox(height: 8),
          ..._trustedWorkspaces.map(
            (ws) => Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              color: AppColors.surface,
              child: Row(
                children: [
                  const Icon(
                    Icons.verified_user_outlined,
                    size: 14,
                    color: AppColors.success,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      ws,
                      style: const TextStyle(
                        color: AppColors.textMain,
                        fontSize: AppConstants.fontSizeSmall,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 14),
                    tooltip: 'settings.plugins.revoke_trust'.tr(),
                    onPressed: () async {
                      final client = ref.read(gatewayClientProvider);
                      await client.call('plugins.trustWorkspaceHooks', {
                        'workspaceDir': ws,
                        'trusted': false,
                      });
                      await _load();
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: AppConstants.settingsSectionSpacing),
        AppSectionLabel('settings.plugins.installed_section'.tr()),
        const SizedBox(height: AppConstants.settingsHeaderSpacing),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (_error != null)
          Text(
            _error!,
            style: const TextStyle(color: AppColors.error, fontSize: 13),
          )
        else if (_plugins.isEmpty)
          Container(
            padding: const EdgeInsets.all(20),
            color: AppColors.surface,
            child: Text(
              'settings.plugins.empty'.tr(),
              style: const TextStyle(
                color: AppColors.textDim,
                fontSize: AppConstants.fontSizeBody,
              ),
            ),
          )
        else
          ..._plugins.map((pl) {
            final name = (pl['name'] as String?) ?? '';
            final displayName = (pl['displayName'] as String?) ?? name;
            final desc = (pl['description'] as String?) ?? '';
            final version = (pl['version'] as String?) ?? '1.0.0';
            final enabled = pl['enabled'] as bool? ?? true;
            final skills = (pl['skillSlugs'] as List<dynamic>?) ?? const [];
            final hasHooks = pl['hasHooks'] as bool? ?? false;
            final mcpCount = pl['mcpServerCount'] as int? ?? 0;

            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.surface,
                border: Border.all(color: AppColors.border, width: 0.5),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              displayName,
                              style: const TextStyle(
                                color: AppColors.textMain,
                                fontSize: AppConstants.fontSizeBody,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'v$version',
                              style: const TextStyle(
                                color: AppColors.textDim,
                                fontSize: AppConstants.fontSizeCaption,
                              ),
                            ),
                          ],
                        ),
                        if (desc.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            desc,
                            style: const TextStyle(
                              color: AppColors.textDim,
                              fontSize: AppConstants.fontSizeSmall,
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            _MetaChip(
                              label: 'settings.plugins.skills_count'.tr(
                                namedArgs: {'count': '${skills.length}'},
                              ),
                            ),
                            if (hasHooks)
                              _MetaChip(
                                label: 'settings.plugins.hooks_badge'.tr(),
                              ),
                            if (mcpCount > 0)
                              _MetaChip(
                                label: 'MCP: $mcpCount',
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppSwitch(
                        value: enabled,
                        onChanged: _busy
                            ? null
                            : (val) => _togglePlugin(name, val),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        icon: const Icon(Icons.delete_outline, size: 16),
                        color: AppColors.textDim,
                        tooltip: 'common.delete'.tr(),
                        onPressed: _busy
                            ? null
                            : () => _removePlugin(name, displayName),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.08),
        border: Border.all(color: AppColors.border, width: 0.5),
        borderRadius: BorderRadius.circular(2),
      ),
      child: Text(
        label.toUpperCase(),
        style: const TextStyle(
          color: AppColors.textDim,
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}
