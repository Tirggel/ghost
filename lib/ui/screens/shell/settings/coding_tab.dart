import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../../../core/constants.dart';
import '../../../../providers/gateway_provider.dart';
import '../../../widgets/app_dialogs.dart';
import '../../../widgets/app_snackbar.dart';
import '../../../widgets/app_styles.dart';

/// Toolbox tab: activate and monitor the local coding engine.
///
/// Design follows "The Monolith": tonal surface cards ([AppSettingsTile]),
/// uppercase micro labels, zero-radius controls and the shared spacing tokens.
class CodingTab extends ConsumerStatefulWidget {
  const CodingTab({super.key, this.onBack, this.onNext, this.topPadding});

  final VoidCallback? onBack;
  final VoidCallback? onNext;
  final double? topPadding;

  @override
  ConsumerState<CodingTab> createState() => _CodingTabState();
}

class _CodingTabState extends ConsumerState<CodingTab>
    with SettingsSaveMixin {
  static const List<String> _providerTypes = [
    'ollama',
    'llama_cpp',
    'openai_compatible',
    'native_provider',
  ];
  static const List<String> _schemaModes = [
    'native_tools',
    'json_schema',
    'gbnf',
  ];

  bool _enabled = true;
  bool _loading = true;
  bool _probing = false;
  bool _refreshing = false;
  bool _endpointDialogOpen = false;
  List<Map<String, dynamic>> _endpoints = const [];
  List<Map<String, dynamic>> _servers = const [];

  late final TextEditingController _attemptsController;
  late final TextEditingController _idleController;
  Timer? _poller;

  @override
  void initState() {
    super.initState();
    final coding = ref.read(configProvider).coding;
    _enabled = coding.enabled;
    _attemptsController =
        TextEditingController(text: '${coding.maxVerifyAttempts}');
    _idleController = TextEditingController(
      text: '${coding.mcpIdleTimeoutSeconds}',
    );
    _load();
    _poller = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _refreshStatus(),
    );
  }

  @override
  void dispose() {
    _poller?.cancel();
    _attemptsController.dispose();
    _idleController.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent && mounted) setState(() => _loading = true);
    try {
      final client = ref.read(gatewayClientProvider);
      // Bound the wait so an unreachable gateway cannot keep the tab spinning.
      final results = await Future.wait([
        client.call('coding.endpoints.list'),
        client.call('coding.mcp.list'),
      ]).timeout(const Duration(seconds: 10));
      if (!mounted) return;
      setState(() {
        _endpoints = _asMapList((results[0] as Map?)?['endpoints']);
        _servers = _asMapList((results[1] as Map?)?['servers']);
      });
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(
          context,
          'settings.coding.load_error'.tr(),
        );
      }
    } finally {
      if (!silent && mounted) setState(() => _loading = false);
    }
  }

  Future<void> _refreshStatus() async {
    if (_refreshing || !mounted) return;
    _refreshing = true;
    try {
      await _load(silent: true);
    } finally {
      _refreshing = false;
    }
  }

  List<Map<String, dynamic>> _asMapList(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<void> _setEnabled(bool value) async {
    setState(() => _enabled = value);
    await handleSave(
      () => ref.read(configProvider.notifier).updateCoding({'enabled': value}),
      silent: true,
    );
    if (!mounted) return;
    final actual = ref.read(configProvider).coding.enabled;
    if (actual != _enabled) {
      setState(() => _enabled = actual);
    }
  }

  Future<void> _saveLimits() async {
    final attempts = int.tryParse(_attemptsController.text.trim()) ?? 2;
    final idle = int.tryParse(_idleController.text.trim()) ?? 120;
    await handleSave(
      () => ref.read(configProvider.notifier).updateCoding({
        'maxVerifyAttempts': attempts,
        'mcpIdleTimeoutSeconds': idle,
      }),
      successMessage: 'settings.coding.limits_saved'.tr(),
    );
    if (!mounted) return;
    final coding = ref.read(configProvider).coding;
    _attemptsController.text = '${coding.maxVerifyAttempts}';
    _idleController.text = '${coding.mcpIdleTimeoutSeconds}';
  }

  Future<void> _probeAll() async {
    setState(() => _probing = true);
    try {
      await ref.read(gatewayClientProvider).call('coding.endpoints.probe');
      await _load(silent: true);
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(context, e.toString());
      }
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  Future<void> _probeOne(String key) async {
    try {
      await ref.read(gatewayClientProvider).call(
        'coding.endpoints.probe',
        {'key': key},
      );
      await _load(silent: true);
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(context, e.toString());
      }
    }
  }

  Future<void> _toggleServer(String key, bool enabled) async {
    try {
      await ref.read(gatewayClientProvider).call(
        'coding.mcp.setEnabled',
        {'key': key, 'enabled': enabled},
      );
      await _load(silent: true);
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(context, e.toString());
      }
    }
  }

  Future<void> _stopServer(String key) async {
    try {
      await ref.read(gatewayClientProvider).call(
        'coding.mcp.stop',
        {'key': key},
      );
      if (mounted) {
        AppSnackBar.showSuccess(
          context,
          'settings.coding.mcp_stopped'.tr(),
        );
      }
      await _load(silent: true);
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(context, e.toString());
      }
    }
  }

  Future<void> _editEndpoint(Map<String, dynamic> endpoint) async {
    if (_endpointDialogOpen) return;
    _endpointDialogOpen = true;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => _EndpointEditDialog(
        endpoint: endpoint,
        providerTypes: _providerTypes,
        schemaModes: _schemaModes,
        onSave: (patch) async {
          await ref.read(gatewayClientProvider).call(
            'coding.endpoints.update',
            {'key': endpoint['key'], ...patch},
          );
        },
      ),
    );
    _endpointDialogOpen = false;
    if (saved == true && mounted) {
      AppSnackBar.showSuccess(
        context,
        'settings.coding.endpoint_saved'.tr(),
      );
      await _load(silent: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppSettingsPage(
      onBack: widget.onBack,
      onNext: widget.onNext,
      topPadding: widget.topPadding,
      onSave: _saveLimits,
      isSaveLoading: isSaveLoading,
      saveLabel: 'settings.coding.save_limits',
      children: [
        const AppSectionHeader('settings.coding.section', large: true),
        Text(
          'settings.coding.description'.tr(),
          style: const TextStyle(
            color: AppColors.textDim,
            fontSize: AppConstants.fontSizeBody,
            height: 1.5,
          ),
        ),
        const SizedBox(height: AppConstants.settingsContentSpacing),
        _buildMasterCard(),
        const SizedBox(height: AppConstants.settingsSectionSpacing),
        _buildEndpointsSection(),
        const SizedBox(height: AppConstants.settingsSectionSpacing),
        _buildMcpSection(),
        const SizedBox(height: AppConstants.settingsSectionSpacing),
        _buildLimitsSection(),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Master activation
  // ---------------------------------------------------------------------------

  Widget _buildMasterCard() {
    final online = _endpoints
        .where((e) => _endpointOnline(e) == true)
        .length;
    final running = _servers
        .where((s) => s['state'] == 'running')
        .length;

    return AppSettingsTile(
      leading: const Icon(
        Icons.terminal_rounded,
        color: AppColors.primary,
        size: AppConstants.iconSizeLarge,
      ),
      title: 'settings.coding.master_label'.tr(),
      subtitle: _enabled
          ? 'settings.coding.active'.tr()
          : 'settings.coding.inactive'.tr(),
      trailing: AppSwitch(
        value: _enabled,
        onChanged: _setEnabled,
      ),
      onTap: () => _setEnabled(!_enabled),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _statusChip(
            '${'settings.coding.summary_online'.tr()}: $online/${_endpoints.length}',
            online > 0 ? AppColors.success : AppColors.textDim,
          ),
          _statusChip(
            '${'settings.coding.summary_mcp'.tr()}: $running',
            running > 0 ? AppColors.primary : AppColors.textDim,
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Inference endpoints
  // ---------------------------------------------------------------------------

  Widget _buildEndpointsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AppSectionLabel('settings.coding.endpoints_section'),
        Text(
          'settings.coding.endpoints_hint'.tr(),
          style: const TextStyle(
            color: AppColors.textDim,
            fontSize: AppConstants.fontSizeSmall,
            height: 1.5,
          ),
        ),
        const SizedBox(height: 12),
        AppActionButton(
          label: 'settings.coding.probe_all',
          icon: Icons.sync_rounded,
          onPressed: _probing ? null : _probeAll,
          isLoading: _probing,
        ),
        const SizedBox(height: AppConstants.settingsElementSpacing),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.primary,
                ),
              ),
            ),
          )
        else if (_endpoints.isEmpty)
          Text(
            'settings.coding.endpoints_hint'.tr(),
            style: const TextStyle(
              color: AppColors.textDim,
              fontSize: AppConstants.fontSizeSmall,
            ),
          )
        else
          ..._endpoints.map(_buildEndpointCard),
      ],
    );
  }

  Widget _buildEndpointCard(Map<String, dynamic> endpoint) {
    final online = _endpointOnline(endpoint);
    final statusLabel = online == null
        ? 'settings.coding.unknown'.tr()
        : (online
            ? 'settings.coding.online'.tr()
            : 'settings.coding.offline'.tr());
    final statusColor = online == null
        ? AppColors.textDim
        : (online ? AppColors.success : AppColors.error);

    final providerType = '${endpoint['providerType'] ?? ''}';
    final baseUrl = '${endpoint['baseUrl'] ?? ''}';
    final detail = (endpoint['status'] as Map?)?['detail'];

    return AppSettingsTile(
      leading: Icon(
        _providerIcon(providerType),
        color: online == false ? AppColors.textDim : AppColors.primary,
        size: AppConstants.iconSizeLarge,
      ),
      title: '${endpoint['label'] ?? endpoint['key'] ?? ''}',
      subtitle: '${endpoint['modelId'] ?? ''} · ${_providerLabel(providerType)} · '
          'ctx ${endpoint['ctx'] ?? '-'} · ${endpoint['schemaMode'] ?? '-'}',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _statusChip(statusLabel, statusColor),
          const SizedBox(width: 4),
          AppAsyncIconButton(
            tooltip: 'settings.coding.probe'.tr(),
            icon: const Icon(
              Icons.refresh_rounded,
              size: AppConstants.settingsIconSize,
              color: AppColors.textDim,
            ),
            spinnerColor: AppColors.primary,
            onPressed: () => _probeOne('${endpoint['key']}'),
          ),
          IconButton(
            tooltip: 'settings.coding.edit'.tr(),
            icon: const Icon(
              Icons.edit_outlined,
              size: AppConstants.settingsIconSize,
              color: AppColors.primary,
            ),
            onPressed: () => _editEndpoint(endpoint),
          ),
        ],
      ),
      onTap: () => _editEndpoint(endpoint),
      child: Row(
        children: [
          Expanded(
            child: Text(
              baseUrl.isEmpty ? '—' : baseUrl,
              style: const TextStyle(
                color: AppColors.textDim,
                fontSize: AppConstants.fontSizeCaption,
                fontFamily: 'monospace',
              ),
            ),
          ),
          if (detail != null && online == false)
            Flexible(
              child: Text(
                '$detail',
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppColors.textDim,
                  fontSize: AppConstants.fontSizeCaption,
                ),
              ),
            ),
        ],
      ),
    );
  }

  bool? _endpointOnline(Map<String, dynamic> endpoint) {
    final status = endpoint['status'];
    if (status is! Map) return null;
    final online = status['online'];
    return online is bool ? online : null;
  }

  IconData _providerIcon(String providerType) {
    switch (providerType) {
      case 'ollama':
        return Icons.memory_rounded;
      case 'llama_cpp':
        return Icons.developer_board_rounded;
      case 'native_provider':
        return Icons.cloud_outlined;
      default:
        return Icons.dns_outlined;
    }
  }

  String _providerLabel(String providerType) {
    switch (providerType) {
      case 'ollama':
        return 'Ollama';
      case 'llama_cpp':
        return 'llama.cpp';
      case 'native_provider':
        return 'Online';
      default:
        return 'OpenAI-compatible';
    }
  }

  // ---------------------------------------------------------------------------
  // MCP servers
  // ---------------------------------------------------------------------------

  Widget _buildMcpSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AppSectionLabel('settings.coding.mcp_section'),
        Text(
          'settings.coding.mcp_hint'.tr(),
          style: const TextStyle(
            color: AppColors.textDim,
            fontSize: AppConstants.fontSizeSmall,
            height: 1.5,
          ),
        ),
        const SizedBox(height: 12),
        if (_servers.isEmpty && !_loading)
          Text(
            '—',
            style: TextStyle(
              color: AppColors.textDim,
              fontSize: AppConstants.fontSizeSmall,
            ),
          )
        else
          ..._servers.map(_buildMcpCard),
      ],
    );
  }

  Widget _buildMcpCard(Map<String, dynamic> server) {
    final enabled = server['enabled'] == true;
    final state = '${server['state'] ?? 'idle'}';
    final colour = _stateColour(state);
    final source = '${server['source'] ?? 'ontology'}'.toLowerCase();
    final sourceColor = source == 'plugin'
        ? AppColors.primary
        : source == 'skill'
            ? AppColors.warning
            : AppColors.textDim;
    final transport = '${server['transport'] ?? 'stdio'}';
    final command = '${server['command'] ?? ''}';
    final url = '${server['url'] ?? ''}';
    final languages = (server['languages'] as List?)
            ?.map((e) => '$e')
            .where((e) => e.isNotEmpty)
            .join(', ') ??
        '';
    final categories = (server['categories'] as List?)
            ?.map((e) => '$e')
            .where((e) => e.isNotEmpty)
            .join(', ') ??
        '';
    final missingKeys = (server['missingVaultKeys'] as List?)
            ?.map((e) => '$e')
            .where((e) => e.isNotEmpty)
            .toList() ??
        const <String>[];

    final tags = [
      if (languages.isNotEmpty) languages,
      if (categories.isNotEmpty && categories != languages) categories,
    ].join(' · ');

    final location = transport == 'http'
        ? url
        : [command, ...((server['args'] as List?)?.map((e) => '$e') ?? const [])]
            .where((e) => e.isNotEmpty)
            .join(' ');

    return AppSettingsTile(
      leading: const Icon(
        Icons.hub_outlined,
        color: AppColors.primary,
        size: AppConstants.iconSizeLarge,
      ),
      title: '${server['label'] ?? server['key'] ?? ''}',
      subtitle: '$transport · $location'
          '${tags.isEmpty ? '' : ' · $tags'}',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _statusChip(_stateLabel(state), colour),
          const SizedBox(width: 8),
          AppSwitch(
            value: enabled,
            onChanged: (value) =>
                _toggleServer('${server['key']}', value),
          ),
          if (state == 'running')
            IconButton(
              tooltip: 'settings.coding.mcp_stop'.tr(),
              icon: const Icon(
                Icons.stop_circle_outlined,
                size: AppConstants.settingsIconSize,
                color: AppColors.error,
              ),
              onPressed: () => _stopServer('${server['key']}'),
            ),
        ],
      ),
      onTap: () {},
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _statusChip(_sourceLabel(source), sourceColor),
              if (server['oauth'] is Map)
                _statusChip(
                  (server['oauth'] as Map)['connected'] == true
                      ? 'settings.coding.oauth_connected'.tr()
                      : 'settings.coding.oauth_required'.tr(),
                  (server['oauth'] as Map)['connected'] == true
                      ? AppColors.success
                      : AppColors.warning,
                ),
              Text(
                '${server['key']}',
                style: const TextStyle(
                  color: AppColors.textDim,
                  fontSize: AppConstants.fontSizeCaption,
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
          if (missingKeys.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'settings.coding.missing_vault_keys'.tr(
                namedArgs: {'keys': missingKeys.join(', ')},
              ),
              style: const TextStyle(
                color: AppColors.warning,
                fontSize: AppConstants.fontSizeCaption,
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _sourceLabel(String source) {
    switch (source) {
      case 'plugin':
        return 'settings.coding.source_plugin'.tr();
      case 'skill':
        return 'settings.coding.source_skill'.tr();
      default:
        return 'settings.coding.source_ontology'.tr();
    }
  }

  Color _stateColour(String state) {
    switch (state) {
      case 'running':
        return AppColors.success;
      case 'cooldown':
        return AppColors.warning;
      case 'idle':
        return AppColors.textDim;
      default:
        return AppColors.textDim;
    }
  }

  String _stateLabel(String state) {
    switch (state) {
      case 'running':
        return 'settings.coding.state_running'.tr();
      case 'cooldown':
        return 'settings.coding.state_cooldown'.tr();
      case 'disabled':
        return 'settings.coding.state_disabled'.tr();
      default:
        return 'settings.coding.state_idle'.tr();
    }
  }

  // ---------------------------------------------------------------------------
  // Verification / idle limits
  // ---------------------------------------------------------------------------

  Widget _buildLimitsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AppSectionLabel('settings.coding.limits_section'),
        Text(
          'settings.coding.max_verify_hint'.tr(),
          style: const TextStyle(
            color: AppColors.textDim,
            fontSize: AppConstants.fontSizeSmall,
            height: 1.5,
          ),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final fields = [
              AppFormField(
                controller: _attemptsController,
                label: 'settings.coding.max_verify_attempts',
                hint: '2',
                translateHint: false,
              ),
              AppFormField(
                controller: _idleController,
                label: 'settings.coding.mcp_idle_timeout',
                hint: '120',
                translateHint: false,
              ),
            ];
            if (constraints.maxWidth < 420) {
              return Column(children: fields);
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: fields[0]),
                const SizedBox(width: AppConstants.settingsElementSpacing),
                Expanded(child: fields[1]),
              ],
            );
          },
        ),
        Text(
          'settings.coding.mcp_idle_hint'.tr(),
          style: const TextStyle(
            color: AppColors.textDim,
            fontSize: AppConstants.fontSizeCaption,
            height: 1.5,
          ),
        ),
      ],
    );
  }

  Widget _statusChip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(2),
      ),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          color: color,
          fontSize: AppConstants.fontSizeLabelTiny,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Endpoint edit dialog
// ---------------------------------------------------------------------------

class _EndpointEditDialog extends StatefulWidget {
  const _EndpointEditDialog({
    required this.endpoint,
    required this.providerTypes,
    required this.schemaModes,
    required this.onSave,
  });

  final Map<String, dynamic> endpoint;
  final List<String> providerTypes;
  final List<String> schemaModes;
  final Future<void> Function(Map<String, dynamic> patch) onSave;

  @override
  State<_EndpointEditDialog> createState() => _EndpointEditDialogState();
}

class _EndpointEditDialogState extends State<_EndpointEditDialog> {
  late String _providerType;
  late String _schemaMode;
  late final TextEditingController _baseUrlController;
  late final TextEditingController _modelIdController;
  late final TextEditingController _ctxController;
  late final TextEditingController _providerIdController;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final endpoint = widget.endpoint;
    _providerType = '${endpoint['providerType'] ?? 'ollama'}';
    _schemaMode = '${endpoint['schemaMode'] ?? 'native_tools'}';
    _baseUrlController =
        TextEditingController(text: '${endpoint['baseUrl'] ?? ''}');
    _modelIdController =
        TextEditingController(text: '${endpoint['modelId'] ?? ''}');
    _ctxController =
        TextEditingController(text: '${endpoint['ctx'] ?? 8192}');
    _providerIdController =
        TextEditingController(text: '${endpoint['providerId'] ?? ''}');
  }

  @override
  void dispose() {
    _baseUrlController.dispose();
    _modelIdController.dispose();
    _ctxController.dispose();
    _providerIdController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final modelId = _modelIdController.text.trim();
    final baseUrl = _baseUrlController.text.trim();
    final ctx = int.tryParse(_ctxController.text.trim()) ?? 8192;

    if (modelId.isEmpty || (_providerType != 'native_provider' && baseUrl.isEmpty)) {
      setState(() {
        _error = 'settings.coding.invalid_endpoint'.tr();
      });
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave({
        'providerType': _providerType,
        'baseUrl': baseUrl,
        'modelId': modelId,
        'ctx': ctx,
        'schemaMode': _schemaMode,
        if (_providerType == 'native_provider')
          'providerId': _providerIdController.text.trim(),
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '${'settings.coding.invalid_endpoint'.tr()}: $e';
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      title: Text(
        'settings.coding.edit'.tr(),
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
                '${widget.endpoint['key'] ?? ''}',
                style: const TextStyle(
                  color: AppColors.textDim,
                  fontSize: AppConstants.fontSizeCaption,
                  fontFamily: 'monospace',
                ),
              ),
              const SizedBox(height: 12),
              AppUnifiedPicker<String>(
                items: widget.providerTypes,
                value: _providerType,
                label: 'settings.coding.provider_type',
                displayValue: (value) => value,
                onChanged: (value) {
                  if (value == null) return;
                  setState(() => _providerType = value);
                },
              ),
              AppFormField(
                controller: _baseUrlController,
                label: 'settings.coding.base_url',
                hint: 'http://localhost:11434',
                translateHint: false,
              ),
              AppFormField(
                controller: _modelIdController,
                label: 'settings.coding.model_id',
                hint: 'qwen2.5-coder:3b',
                translateHint: false,
              ),
              AppFormField(
                controller: _ctxController,
                label: 'settings.coding.ctx',
                hint: '8192',
                translateHint: false,
              ),
              AppUnifiedPicker<String>(
                items: widget.schemaModes,
                value: _schemaMode,
                label: 'settings.coding.schema_mode',
                displayValue: (value) => value,
                onChanged: (value) {
                  if (value == null) return;
                  setState(() => _schemaMode = value);
                },
              ),
              if (_providerType == 'native_provider')
                AppFormField(
                  controller: _providerIdController,
                  label: 'settings.coding.provider_id',
                  hint: 'openai',
                  translateHint: false,
                ),
              if (_error != null)
                Text(
                  _error!,
                  style: const TextStyle(
                    color: AppColors.error,
                    fontSize: AppConstants.fontSizeSmall,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: Text(
            'common.cancel'.tr(),
            style: const TextStyle(color: AppColors.textDim),
          ),
        ),
        AppSaveButton(
          label: 'settings.coding.save_endpoint',
          icon: Icons.save_outlined,
          isLoading: _saving,
          onPressed: _saving ? null : _save,
        ),
      ],
    );
  }
}
