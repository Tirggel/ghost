import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_localization/easy_localization.dart';
import '../../../core/constants.dart';
import '../../../providers/gateway_provider.dart';
import '../../widgets/app_styles.dart';
import '../../widgets/app_dialogs.dart';
import '../../widgets/app_unified_picker.dart';
import '../../widgets/capability_labels.dart';
import '../../widgets/thinking_effort_selector.dart';

/// Lets the user pin a provider/model for one session.
///
/// A custom agent brings its own provider/model, so a session of that agent
/// keeps using the agent default until the user picks something here. The
/// toggle also writes the choice back to the agent, so new sessions of the
/// same agent use it from the start.
class SessionModelDialog extends ConsumerStatefulWidget {
  const SessionModelDialog({
    super.key,
    required this.sessionId,
    this.currentModel,
    this.currentProvider,
    this.applyToAgent = true,
  });

  final String sessionId;
  final String? currentModel;
  final String? currentProvider;

  /// Initial state of the "make this the agent default" toggle.
  final bool applyToAgent;

  @override
  ConsumerState<SessionModelDialog> createState() => _SessionModelDialogState();
}

class _SessionModelDialogState extends ConsumerState<SessionModelDialog> {
  String? _selectedProvider;
  String? _selectedModel;
  String _selectedThinkingEffort = 'auto';
  List<String> _availableModels = [];
  bool _loadingModels = false;
  bool _applyToAgent = true;

  /// Agent that runs [widget.sessionId] (`default-agent` for the identity).
  String _agentId = 'default-agent';
  String _agentName = 'Ghost';
  String? _agentModel;
  String? _agentProvider;
  String _agentThinkingMode = 'auto';

  /// Capability info of the currently selected model (null while loading).
  ModelCapabilityInfo? _capabilityInfo;
  bool _loadingCapabilities = false;
  bool _showCapabilityEditor = false;
  bool _hasCapabilityOverride = false;
  Map<String, dynamic> _draftCapabilities = const {};

  @override
  void initState() {
    super.initState();
    _applyToAgent = widget.applyToAgent;
    _resolveAgentDefaults();
  }

  /// A session without an explicit pin runs with its agent's provider/model —
  /// the dialog must show exactly that instead of a random provider.
  void _resolveAgentDefaults() {
    final config = ref.read(configProvider);
    final session = ref
        .read(sessionsProvider)
        .where((s) => s.id == widget.sessionId)
        .firstOrNull;

    final sessionAgentId = session?.agentId;
    final isCustom =
        sessionAgentId != null &&
        sessionAgentId.isNotEmpty &&
        sessionAgentId != 'default' &&
        sessionAgentId != 'default-agent';

    if (isCustom) {
      final custom = config.customAgents
          .where((a) => a.id == sessionAgentId)
          .firstOrNull;
      _agentId = sessionAgentId;
      _agentName = custom?.name ?? session?.agentName ?? sessionAgentId;
      _agentModel = custom?.model;
      _agentProvider = custom?.provider;
      _agentThinkingMode = custom?.thinkingMode ?? 'auto';
    } else {
      _agentId = 'default-agent';
      _agentName = config.identity.name.trim().isNotEmpty
          ? config.identity.name.trim()
          : 'Ghost';
      _agentModel = config.agent.model;
      _agentProvider = config.agent.provider;
      _agentThinkingMode = config.agent.thinkingMode;
    }

    _selectedProvider = widget.currentProvider ?? _agentProvider;
    _selectedModel = widget.currentModel ??
        (widget.currentProvider == null ? _agentModel : null);
    final sessionThinking = session?.thinkingEffort;
    _selectedThinkingEffort =
        (sessionThinking != null && sessionThinking.trim().isNotEmpty)
            ? sessionThinking.trim()
            : _agentThinkingMode;
    if (_selectedProvider != null) {
      _fetchModels();
    }
  }

  Future<void> _fetchModels({bool forceRefresh = false}) async {
    final provider = _selectedProvider;
    if (provider == null) return;
    setState(() {
      _availableModels = [];
      _loadingModels = true;
    });

    try {
      final models = await ref
          .read(configProvider.notifier)
          .listModels(provider, null, forceRefresh: forceRefresh);
      if (mounted) {
        setState(() {
          _availableModels = models;
          _loadingModels = false;
          // The pinned/agent model may not be part of the list (e.g. a stale
          // entry) — never preselect something the server does not offer.
          if (_selectedModel != null && !models.contains(_selectedModel)) {
            _selectedModel = null;
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loadingModels = false);
      }
      // The empty-state hint below explains what to check.
    }
    if (_selectedModel != null) {
      await _loadCapabilities(forceRefresh: forceRefresh);
    }
  }

  String get _capabilityKey =>
      '${(_selectedProvider ?? '').toLowerCase()}/${_selectedModel ?? ''}';

  /// Loads the detected capabilities plus a possible stored override.
  Future<void> _loadCapabilities({bool forceRefresh = false}) async {
    final provider = _selectedProvider;
    final model = _selectedModel;
    if (provider == null || model == null) return;

    setState(() => _loadingCapabilities = true);
    final info = await ref
        .read(configProvider.notifier)
        .getModelCapabilities(provider, model, forceRefresh: forceRefresh);
    final overrides =
        await ref.read(configProvider.notifier).getModelCapabilitiesOverrides();
    final rawOverride = overrides[_capabilityKey];
    Map<String, dynamic> draft = info.capabilities.toJson();
    var hasOverride = false;
    if (rawOverride is Map) {
      final rawCaps = rawOverride['capabilities'];
      if (rawCaps is Map) {
        draft = Map<String, dynamic>.from(rawCaps);
        hasOverride = true;
      }
    }

    if (!mounted) return;
    setState(() {
      _loadingCapabilities = false;
      _capabilityInfo = info;
      _hasCapabilityOverride = hasOverride;
      _draftCapabilities = draft;
    });
  }

  Future<void> _saveCapabilityOverride(
    Map<String, dynamic> capabilities,
  ) async {
    final provider = _selectedProvider;
    final model = _selectedModel;
    if (provider == null || model == null) return;

    try {
      await ref.read(configProvider.notifier).setModelCapabilitiesOverride(
            provider,
            model,
            capabilities,
          );
      await _loadCapabilities();
      ref.invalidate(currentModelCapabilitiesProvider);
      ref.invalidate(sessionModelCapabilitiesProvider(widget.sessionId));
    } catch (_) {
      // Keep the dialog usable; the next attempt can retry.
    }
  }

  Future<void> _resetCapabilityOverride() async {
    final provider = _selectedProvider;
    final model = _selectedModel;
    if (provider == null || model == null) return;
    try {
      await ref.read(configProvider.notifier).setModelCapabilitiesOverride(
            provider,
            model,
            null,
          );
      await _loadCapabilities(forceRefresh: true);
      ref.invalidate(currentModelCapabilitiesProvider);
      ref.invalidate(sessionModelCapabilitiesProvider(widget.sessionId));
    } catch (_) {}
  }

  /// Clears the explicit model override so `Auto (Ontology)` can route again.
  Future<void> _resetToAuto() async {
    try {
      await ref
          .read(sessionsProvider.notifier)
          .setSessionModel(widget.sessionId, 'auto', null);
    } catch (_) {
      // Non-fatal: the user can retry from the dialog.
    }
    if (mounted) Navigator.pop(context);
  }

  /// Pins the session, and optionally makes the choice the agent default
  /// (otherwise every new session of a custom agent falls back to its own
  /// provider — e.g. Ollama although llama.cpp was picked here).
  Future<void> _apply() async {
    final provider = _selectedProvider;
    final model = _selectedModel;
    if (provider == null || model == null) return;

    try {
      await ref.read(sessionsProvider.notifier).setSessionModel(
            widget.sessionId,
            model,
            provider,
            thinkingEffort: _selectedThinkingEffort,
          );
    } catch (_) {
      // Still try the agent update below; the next turn falls back to it.
    }

    if (_applyToAgent) {
      try {
        if (_agentId == 'default-agent') {
          await ref.read(configProvider.notifier).updateAgent({
            'provider': provider,
            'model': model,
            'thinkingMode': _selectedThinkingEffort,
          });
        } else {
          final custom = ref
              .read(configProvider)
              .customAgents
              .where((a) => a.id == _agentId)
              .firstOrNull;
          if (custom != null) {
            await ref.read(configProvider.notifier).updateCustomAgent(
                  custom
                      .copyWith(
                        provider: provider,
                        model: model,
                        thinkingMode: _selectedThinkingEffort,
                      )
                      .toJson(),
                );
          }
        }
      } catch (_) {
        // The session pin above already applies to this conversation.
      }
    }

    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(configProvider);
    final activeProviders = config.getAvailableProviders(
      AppConstants.aiProviders,
    );
    final selectedProviderData = activeProviders
        .where((p) => p['id'] == _selectedProvider)
        .firstOrNull;
    final canApply = _selectedProvider != null && _selectedModel != null;

    return AppAlertDialog(
      title: Text('chat.change_model_title'.tr()),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
            _sectionTitle('chat.provider_label'.tr()),
            const SizedBox(height: 8),
            AppUnifiedPicker<Map<String, String>>(
              value: selectedProviderData,
              items: activeProviders,
              displayValue: (p) => p['label'] ?? '',
              hint: 'chat.provider_label',
              itemPrefixIcon: (p) => Image.asset(
                AppConstants.getProviderIcon(p['id']!),
                width: 16,
                height: 16,
                errorBuilder: (context, error, stackTrace) =>
                    const Icon(Icons.psychology, size: 16),
              ),
              onChanged: (val) {
                if (val != null) {
                  setState(() {
                    _selectedProvider = val['id'];
                    _selectedModel = null;
                  });
                  _fetchModels();
                }
              },
            ),
            const SizedBox(height: 20),
            if (_selectedProvider != null) ...[
              Row(
                children: [
                  Expanded(child: _sectionTitle('chat.model_label'.tr())),
                  InkWell(
                    onTap: _loadingModels
                        ? null
                        : () => _fetchModels(forceRefresh: true),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.refresh_rounded,
                            size: 13,
                            color: _loadingModels
                                ? AppColors.textDim
                                : AppColors.primary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'chat.models_refresh'.tr(),
                            style: TextStyle(
                              fontSize: 10,
                              color: _loadingModels
                                  ? AppColors.textDim
                                  : AppColors.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              AppUnifiedPicker<String>(
                value: _selectedModel,
                items: _availableModels,
                hint: 'chat.model_label',
                loading: _loadingModels,
                displayValue: (v) => v,
                onChanged: (val) {
                  setState(() => _selectedModel = val);
                  if (val != null) _loadCapabilities();
                },
              ),
              if (_availableModels.isEmpty && !_loadingModels) ...[
                const SizedBox(height: 8),
                Text(
                  AppConstants.isLocalProvider(_selectedProvider!)
                      ? 'chat.model_empty_local'.tr()
                      : 'chat.model_empty'.tr(),
                  style: const TextStyle(
                    fontSize: 11,
                    height: 1.4,
                    color: AppColors.textDim,
                  ),
                ),
              ],
              if (_selectedModel != null && _selectedModel!.isNotEmpty) ...[
                const SizedBox(height: 10),
                ThinkingEffortSelector(
                  support: (_capabilityInfo != null &&
                          _capabilityInfo!.thinking.supported)
                      ? _capabilityInfo!.thinking
                      : ThinkingSupportResolver.resolve(
                          _selectedProvider!,
                          _selectedModel!,
                        ),
                  value: _selectedThinkingEffort,
                  onChanged: (effort) =>
                      setState(() => _selectedThinkingEffort = effort),
                  bottomSpacing: 4,
                ),
                _buildCapabilitySection(),
              ],
            ],
            const SizedBox(height: 12),
            InkWell(
              onTap: () => setState(() => _applyToAgent = !_applyToAgent),
              borderRadius: BorderRadius.circular(
                AppConstants.borderRadiusSmall,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: Checkbox(
                      value: _applyToAgent,
                      onChanged: (value) =>
                          setState(() => _applyToAgent = value ?? false),
                      side: const BorderSide(color: AppColors.textDim),
                      activeColor: AppColors.primary,
                      checkColor: AppColors.black,
                      materialTapTargetSize:
                          MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'chat.apply_to_agent'.tr(
                            namedArgs: {'agent': _agentName},
                          ),
                          style: const TextStyle(
                            fontSize: 12,
                            height: 1.3,
                            color: AppColors.white,
                          ),
                        ),
                        if (_agentProvider != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            'chat.agent_default_current'.tr(
                              namedArgs: {
                                'provider': AppConstants.getProviderLabel(
                                  _agentProvider!,
                                ),
                                'model': _agentModel ?? '–',
                              },
                            ),
                            style: const TextStyle(
                              fontSize: 10,
                              height: 1.3,
                              color: AppColors.textDim,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'chat.model_auto_hint'.tr(),
              style: const TextStyle(
                fontSize: 11,
                height: 1.4,
                color: AppColors.textDim,
              ),
            ),
          ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _resetToAuto,
          child: Text(
            'chat.model_auto'.tr(),
            style: const TextStyle(color: AppColors.primary),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            'common.cancel'.tr(),
            style: const TextStyle(color: AppColors.textDim),
          ),
        ),
        ElevatedButton(
          onPressed: canApply ? _apply : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: AppColors.black,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.zero,
            ),
          ),
          child: Text('common.apply'.tr()),
        ),
      ],
    );
  }

  Widget _buildCapabilitySection() {
    final info = _capabilityInfo;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_loadingCapabilities)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 4),
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.primary,
                ),
              ),
            )
          else if (info != null) ...[
            Wrap(
              spacing: 10,
              runSpacing: 6,
              children: _capabilityChips(info.capabilities),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    capabilitySourceLabel(info),
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppColors.textDim,
                    ),
                  ),
                ),
                InkWell(
                  onTap: () => _loadCapabilities(forceRefresh: true),
                  child: Text(
                    'chat.capabilities.refresh'.tr(),
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppColors.primary,
                    ),
                  ),
                ),
              ],
            ),
            if (!info.capabilities.isKnown) ...[
              const SizedBox(height: 4),
              Text(
                'chat.capabilities.unknown_hint'.tr(),
                style: const TextStyle(
                  fontSize: 10,
                  height: 1.35,
                  color: AppColors.textDim,
                ),
              ),
            ],
            const SizedBox(height: 8),
            InkWell(
              onTap: () => setState(
                () => _showCapabilityEditor = !_showCapabilityEditor,
              ),
              borderRadius: BorderRadius.circular(
                AppConstants.borderRadiusSmall,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _showCapabilityEditor
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 16,
                    color: AppColors.primary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'chat.capabilities.override_title'.tr(),
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.primary,
                    ),
                  ),
                ],
              ),
            ),
            if (_showCapabilityEditor) _buildCapabilityEditor(),
          ],
        ],
      ),
    );
  }

  List<Widget> _capabilityChips(ModelCapabilities capabilities) {
    Widget chip(IconData icon, String labelKey, bool supported) {
      final color = supported ? AppColors.primary : AppColors.textDim;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Text(
            labelKey.tr(),
            style: TextStyle(fontSize: 11, color: color),
          ),
        ],
      );
    }

    return [
      chip(Icons.text_fields_rounded, 'chat.capabilities.text',
          capabilities.supportsText),
      chip(Icons.image_outlined, 'chat.capabilities.image',
          capabilities.supportsImage),
      chip(Icons.audiotrack_outlined, 'chat.capabilities.audio',
          capabilities.supportsAudio),
      chip(Icons.video_library_outlined, 'chat.capabilities.video',
          capabilities.supportsVideo),
      chip(Icons.picture_as_pdf_outlined, 'chat.capabilities.pdf',
          capabilities.supportsPdf),
    ];
  }

  Widget _buildCapabilityEditor() {
    Widget toggle(String labelKey, String key) {
      final value = _draftCapabilities[key] == true;
      return InkWell(
        onTap: () {
          final next = Map<String, dynamic>.from(_draftCapabilities);
          next[key] = !value;
          setState(() => _draftCapabilities = next);
          _saveCapabilityOverride(next);
        },
        borderRadius: BorderRadius.circular(AppConstants.borderRadiusSmall),
        child: SizedBox(
          height: 30,
          child: Row(
            children: [
              SizedBox(
                width: 28,
                height: 28,
                child: Checkbox(
                  value: value,
                  onChanged: (checked) {
                    final next = Map<String, dynamic>.from(_draftCapabilities);
                    next[key] = checked ?? false;
                    setState(() => _draftCapabilities = next);
                    _saveCapabilityOverride(next);
                  },
                  side: const BorderSide(color: AppColors.textDim),
                  activeColor: AppColors.primary,
                  checkColor: AppColors.black,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                labelKey.tr(),
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.white,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 6, left: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          toggle('chat.capabilities.image', 'image'),
          toggle('chat.capabilities.audio', 'audio'),
          toggle('chat.capabilities.video', 'video'),
          toggle('chat.capabilities.pdf', 'pdf'),
          if (_hasCapabilityOverride)
            TextButton(
              onPressed: _resetCapabilityOverride,
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                'chat.capabilities.override_reset'.tr(),
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.primary,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String title) {
    return Text(
      title.toUpperCase(),
      style: const TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.bold,
        color: AppColors.primary,
        letterSpacing: 1.1,
      ),
    );
  }
}
