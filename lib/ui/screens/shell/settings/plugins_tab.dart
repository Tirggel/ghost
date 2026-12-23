// Ghost — Toolbox Plugins & Lifecycle Hooks Tab ("The Monolith").

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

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
  List<Map<String, dynamic>> _catalog = const [];
  String _catalogFilter = 'all';
  String? _error;
  Timer? _oauthPoller;
  int _oauthPollTicks = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _oauthPoller?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final client = ref.read(gatewayClientProvider);
      final res = await client.call('plugins.list');
      List<Map<String, dynamic>> catalogList = const [];
      try {
        final catRes = await client.call('mcp.catalog.list');
        if (catRes is Map) {
          catalogList = (catRes['presets'] as List<dynamic>?)
                  ?.whereType<Map>()
                  .map((m) => Map<String, dynamic>.from(m))
                  .toList() ??
              const <Map<String, dynamic>>[];
        }
      } catch (_) {}
      final list = (res['plugins'] as List<dynamic>?)
              ?.whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList() ??
          const <Map<String, dynamic>>[];
      if (mounted) {
        setState(() {
          _plugins = list;
          _catalog = catalogList;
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

  Future<void> _connectOAuth(
    String serverKey,
    String serverLabel, {
    String? clientId,
    String? clientSecret,
  }) async {
    final client = ref.read(gatewayClientProvider);
    setState(() => _busy = true);
    try {
      final res = await client.call('mcp.oauth.start', {
        'serverKey': serverKey,
        if (clientId != null && clientId.isNotEmpty) 'clientId': clientId,
        if (clientSecret != null && clientSecret.isNotEmpty)
          'clientSecret': clientSecret,
      });
      final authUrl = (res['authorizationUrl'] as String?)?.trim() ?? '';
      if (authUrl.isEmpty) {
        throw StateError('Missing authorization URL.');
      }
      final uri = Uri.tryParse(authUrl);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      if (mounted) {
        AppSnackBar.showSuccess(
          context,
          'settings.plugins.oauth_browser_hint'.tr(
            namedArgs: {'name': serverLabel},
          ),
        );
      }
      _startOAuthPolling(serverKey);
      await _load();
    } catch (e) {
      final msg = '$e';
      if (mounted &&
          clientId == null &&
          msg.toLowerCase().contains('client id')) {
        setState(() => _busy = false);
        final creds = await showDialog<Map<String, String>>(
          context: context,
          builder: (context) => _OAuthClientIdDialog(serverLabel: serverLabel),
        );
        if (creds != null &&
            (creds['clientId']?.isNotEmpty ?? false) &&
            mounted) {
          await _connectOAuth(
            serverKey,
            serverLabel,
            clientId: creds['clientId'],
            clientSecret: creds['clientSecret'],
          );
        }
        return;
      }
      if (mounted) {
        AppSnackBar.showError(
          context,
          'settings.plugins.oauth_error'.tr(namedArgs: {'error': msg}),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _startOAuthPolling(String serverKey) {
    _oauthPoller?.cancel();
    _oauthPollTicks = 0;
    _oauthPoller = Timer.periodic(const Duration(seconds: 2), (timer) async {
      _oauthPollTicks++;
      if (!mounted || _oauthPollTicks > 60) {
        timer.cancel();
        return;
      }
      try {
        final client = ref.read(gatewayClientProvider);
        final res = await client.call('mcp.oauth.status', {
          'serverKey': serverKey,
        });
        final oauth = res is Map ? res['oauth'] : null;
        if (oauth is Map &&
            (oauth['connected'] == true || oauth['pending'] == false)) {
          timer.cancel();
          if (mounted) await _load();
        }
      } catch (_) {}
    });
  }

  Future<void> _disconnectOAuth(String serverKey) async {
    final client = ref.read(gatewayClientProvider);
    setState(() => _busy = true);
    try {
      await client.call('mcp.oauth.disconnect', {'serverKey': serverKey});
      await _load();
    } catch (e) {
      if (mounted) AppSnackBar.showError(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _togglePluginMcpServer(String serverKey, bool enabled) async {
    final client = ref.read(gatewayClientProvider);
    setState(() => _busy = true);
    try {
      await client.call('coding.mcp.setEnabled', {
        'key': serverKey,
        'enabled': enabled,
      });
      await _load();
    } catch (e) {
      if (mounted) AppSnackBar.showError(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _installCatalogPreset(Map<String, dynamic> preset) async {
    final vaultKeys = (preset['vaultKeys'] as List<dynamic>?)
            ?.whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList() ??
        const <Map<String, dynamic>>[];
    final id = '${preset['id'] ?? ''}';
    final displayName = '${preset['displayName'] ?? id}';

    Map<String, String> secrets = const {};
    if (vaultKeys.isNotEmpty) {
      final result = await showDialog<Map<String, String>>(
        context: context,
        builder: (context) => _CatalogInstallDialog(
          displayName: displayName,
          vaultKeys: vaultKeys,
        ),
      );
      if (result == null) return;
      secrets = result;
    }

    if (!mounted) return;
    final client = ref.read(gatewayClientProvider);
    setState(() => _busy = true);
    try {
      await client.call('mcp.catalog.install', {
        'id': id,
        if (secrets.isNotEmpty) 'secrets': secrets,
      });
      if (mounted) {
        AppSnackBar.showSuccess(
          context,
          'settings.plugins.catalog_install_success'.tr(
            namedArgs: {'name': displayName},
          ),
        );
      }
      await _load();
    } catch (e) {
      if (mounted) showAppErrorDialog(context, '$e');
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
        _buildCatalogSection(),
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
            final mcpServers = (pl['mcpServers'] as List<dynamic>?)
                    ?.whereType<Map>()
                    .map((m) => Map<String, dynamic>.from(m))
                    .toList() ??
                const <Map<String, dynamic>>[];

            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.surface,
                border: Border.all(color: AppColors.border, width: 0.5),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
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
                                if (mcpCount > 0 && mcpServers.isEmpty)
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
                  if (mcpServers.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    ...mcpServers.map((srv) {
                      final srvKey = '${srv['key'] ?? ''}';
                      final srvLabel = '${srv['label'] ?? srvKey}';
                      final srvEnabled = srv['enabled'] == true;
                      final missing = (srv['missingVaultKeys'] as List?)
                              ?.map((e) => '$e')
                              .where((e) => e.isNotEmpty)
                              .toList() ??
                          const <String>[];
                      final hasOAuth = srv['authRef'] != null;
                      final oauthMap = srv['oauth'] is Map
                          ? Map<String, dynamic>.from(srv['oauth'] as Map)
                          : const <String, dynamic>{};
                      final oauthConnected = oauthMap['connected'] == true;
                      final oauthPending = oauthMap['pending'] == true;
                      return Container(
                        margin: const EdgeInsets.only(top: 6),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.background,
                          border: Border.all(
                            color: AppColors.border,
                            width: 0.5,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.hub_outlined,
                                  size: 14,
                                  color: AppColors.textDim,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        srvLabel,
                                        style: const TextStyle(
                                          color: AppColors.textMain,
                                          fontSize: AppConstants.fontSizeSmall,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      if (missing.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          'settings.plugins.mcp_missing_keys'.tr(
                                            namedArgs: {
                                              'keys': missing.join(', '),
                                            },
                                          ),
                                          style: const TextStyle(
                                            color: AppColors.warning,
                                            fontSize:
                                                AppConstants.fontSizeCaption,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                _MetaChip(
                                  label: srvEnabled
                                      ? 'settings.plugins.mcp_server_active'
                                          .tr()
                                      : 'settings.plugins.mcp_server_disabled'
                                          .tr(),
                                  color: srvEnabled
                                      ? AppColors.success
                                      : AppColors.textDim,
                                ),
                                const SizedBox(width: 8),
                                AppSwitch(
                                  value: srvEnabled,
                                  onChanged: (_busy || !enabled)
                                      ? null
                                      : (val) =>
                                          _togglePluginMcpServer(srvKey, val),
                                ),
                              ],
                            ),
                            if (hasOAuth) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  _MetaChip(
                                    label: oauthConnected
                                        ? 'settings.plugins.oauth_connected'
                                            .tr()
                                        : oauthPending
                                            ? 'settings.plugins.oauth_pending'
                                                .tr()
                                            : 'settings.plugins.oauth_missing'
                                                .tr(),
                                    color: oauthConnected
                                        ? AppColors.success
                                        : AppColors.warning,
                                  ),
                                  if (oauthConnected)
                                    AppActionButton(
                                      label: 'settings.plugins.oauth_disconnect',
                                      icon: Icons.link_off_rounded,
                                      onPressed: _busy
                                          ? null
                                          : () => _disconnectOAuth(srvKey),
                                    )
                                  else
                                    AppActionButton(
                                      label: 'settings.plugins.oauth_connect',
                                      icon: Icons.open_in_new_rounded,
                                      onPressed: _busy
                                          ? null
                                          : () => _connectOAuth(
                                                srvKey,
                                                srvLabel,
                                              ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      );
                    }),
                  ],
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _buildCatalogSection() {
    if (_catalog.isEmpty && !_loading) {
      return const SizedBox.shrink();
    }
    final isDe = context.locale.languageCode == 'de';
    final filtered = _catalogFilter == 'all'
        ? _catalog
        : _catalog.where((p) => p['category'] == _catalogFilter).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppSectionLabel('settings.plugins.catalog_section'.tr()),
        const SizedBox(height: 4),
        Text(
          'settings.plugins.catalog_hint'.tr(),
          style: const TextStyle(
            color: AppColors.textDim,
            fontSize: AppConstants.fontSizeSmall,
            height: 1.5,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _FilterChipButton(
              label: 'settings.plugins.catalog_all'.tr(),
              selected: _catalogFilter == 'all',
              onTap: () => setState(() => _catalogFilter = 'all'),
            ),
            _FilterChipButton(
              label: 'settings.plugins.catalog_developer'.tr(),
              selected: _catalogFilter == 'developer',
              onTap: () => setState(() => _catalogFilter = 'developer'),
            ),
            _FilterChipButton(
              label: 'settings.plugins.catalog_database'.tr(),
              selected: _catalogFilter == 'database',
              onTap: () => setState(() => _catalogFilter = 'database'),
            ),
            _FilterChipButton(
              label: 'settings.plugins.catalog_comms'.tr(),
              selected: _catalogFilter == 'comms',
              onTap: () => setState(() => _catalogFilter = 'comms'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ...filtered.map((preset) {
          final displayName = '${preset['displayName'] ?? preset['id'] ?? ''}';
          final description = isDe
              ? '${preset['descriptionDe'] ?? preset['descriptionEn'] ?? ''}'
              : '${preset['descriptionEn'] ?? preset['descriptionDe'] ?? ''}';
          final transport = '${preset['transport'] ?? 'stdio'}';
          final installed = preset['installed'] == true;
          final requiresOAuth = preset['requiresOAuth'] == true;
          final missing = (preset['missingVaultKeys'] as List?)
                  ?.map((e) => '$e')
                  .where((e) => e.isNotEmpty)
                  .toList() ??
              const <String>[];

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
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            displayName,
                            style: const TextStyle(
                              color: AppColors.textMain,
                              fontSize: AppConstants.fontSizeBody,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          _MetaChip(label: transport),
                          if (installed)
                            _MetaChip(
                              label: 'settings.plugins.catalog_installed'.tr(),
                              color: AppColors.success,
                            )
                          else if (requiresOAuth)
                            _MetaChip(
                              label:
                                  'settings.plugins.catalog_oauth_required'.tr(),
                              color: AppColors.warning,
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        description,
                        style: const TextStyle(
                          color: AppColors.textDim,
                          fontSize: AppConstants.fontSizeSmall,
                          height: 1.4,
                        ),
                      ),
                      if (installed && missing.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          'settings.plugins.mcp_missing_keys'.tr(
                            namedArgs: {'keys': missing.join(', ')},
                          ),
                          style: const TextStyle(
                            color: AppColors.warning,
                            fontSize: AppConstants.fontSizeCaption,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                if (!installed &&
                    (!requiresOAuth || preset['authRef'] != null))
                  AppActionButton(
                    label: 'settings.plugins.catalog_install',
                    icon: Icons.add_rounded,
                    isLoading: _busy,
                    onPressed:
                        _busy ? null : () => _installCatalogPreset(preset),
                  ),
              ],
            ),
          );
        }),
      ],
    );
  }
}

class _FilterChipButton extends StatelessWidget {
  const _FilterChipButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.surface,
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
            width: 0.5,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? AppColors.background : AppColors.textDim,
            fontSize: AppConstants.fontSizeCaption,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _CatalogInstallDialog extends StatefulWidget {
  const _CatalogInstallDialog({
    required this.displayName,
    required this.vaultKeys,
  });

  final String displayName;
  final List<Map<String, dynamic>> vaultKeys;

  @override
  State<_CatalogInstallDialog> createState() => _CatalogInstallDialogState();
}

class _CatalogInstallDialogState extends State<_CatalogInstallDialog> {
  late final Map<String, TextEditingController> _controllers;

  @override
  void initState() {
    super.initState();
    _controllers = {
      for (final item in widget.vaultKeys)
        '${item['key']}': TextEditingController(),
    };
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final secrets = <String, String>{};
    for (final entry in _controllers.entries) {
      final value = entry.value.text.trim();
      if (value.isNotEmpty) secrets[entry.key] = value;
    }
    Navigator.pop(context, secrets);
  }

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      title: Text(
        'settings.plugins.catalog_install_title'.tr(
          namedArgs: {'name': widget.displayName},
        ),
        style: const TextStyle(
          fontSize: AppConstants.fontSizeSubhead,
          fontWeight: FontWeight.w600,
          color: AppColors.primary,
        ),
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'settings.plugins.catalog_install_hint'.tr(),
                style: const TextStyle(
                  color: AppColors.textDim,
                  fontSize: AppConstants.fontSizeSmall,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 14),
              ...widget.vaultKeys.map((item) {
                final key = '${item['key']}';
                final label = '${item['label'] ?? key}';
                final hint = '${item['hint'] ?? ''}';
                final isRequired = item['required'] == true;
                final isSecret = item['secret'] != false;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: const TextStyle(
                          color: AppColors.textMain,
                          fontSize: AppConstants.fontSizeSmall,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _controllers[key],
                        obscureText: isSecret,
                        style: const TextStyle(
                          color: AppColors.textMain,
                          fontSize: AppConstants.fontSizeBody,
                        ),
                        decoration: AppInputDecoration.standard(hint),
                      ),
                      if (isRequired) ...[
                        const SizedBox(height: 4),
                        Text(
                          'settings.plugins.catalog_key_required'.tr(),
                          style: const TextStyle(
                            color: AppColors.textDim,
                            fontSize: AppConstants.fontSizeCaption,
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            'common.cancel'.tr(),
            style: const TextStyle(color: AppColors.textDim),
          ),
        ),
        AppSaveButton(
          label: 'settings.plugins.catalog_install',
          icon: Icons.add_rounded,
          onPressed: _submit,
        ),
      ],
    );
  }
}

class _OAuthClientIdDialog extends StatefulWidget {
  const _OAuthClientIdDialog({required this.serverLabel});

  final String serverLabel;

  @override
  State<_OAuthClientIdDialog> createState() => _OAuthClientIdDialogState();
}

class _OAuthClientIdDialogState extends State<_OAuthClientIdDialog> {
  final _clientIdController = TextEditingController();
  final _clientSecretController = TextEditingController();

  @override
  void dispose() {
    _clientIdController.dispose();
    _clientSecretController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      title: Text(
        'settings.plugins.oauth_connect'.tr(),
        style: const TextStyle(
          fontSize: AppConstants.fontSizeSubhead,
          fontWeight: FontWeight.w600,
          color: AppColors.primary,
        ),
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'settings.plugins.oauth_client_id_hint'.tr(
                namedArgs: {'name': widget.serverLabel},
              ),
              style: const TextStyle(
                color: AppColors.textDim,
                fontSize: AppConstants.fontSizeSmall,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _clientIdController,
              style: const TextStyle(
                color: AppColors.textMain,
                fontSize: AppConstants.fontSizeBody,
              ),
              decoration: AppInputDecoration.standard('Client ID'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _clientSecretController,
              obscureText: true,
              style: const TextStyle(
                color: AppColors.textMain,
                fontSize: AppConstants.fontSizeBody,
              ),
              decoration:
                  AppInputDecoration.standard('Client Secret (optional)'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            'common.cancel'.tr(),
            style: const TextStyle(color: AppColors.textDim),
          ),
        ),
        AppSaveButton(
          label: 'settings.plugins.oauth_connect',
          icon: Icons.open_in_new_rounded,
          onPressed: () => Navigator.pop(context, {
            'clientId': _clientIdController.text.trim(),
            'clientSecret': _clientSecretController.text.trim(),
          }),
        ),
      ],
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.label, this.color});
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? AppColors.textDim;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: (color ?? AppColors.primary).withValues(alpha: 0.08),
        border: Border.all(color: AppColors.border, width: 0.5),
        borderRadius: BorderRadius.circular(2),
      ),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          color: tint,
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}
