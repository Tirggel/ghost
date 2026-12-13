import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_localization/easy_localization.dart';
import '../../../../core/constants.dart';
import '../../../../providers/gateway_provider.dart';
import '../../../widgets/app_styles.dart';
import '../../../widgets/app_dialogs.dart';
import '../../../widgets/thinking_effort_selector.dart';

class NewChatDialog extends ConsumerStatefulWidget {
  const NewChatDialog({super.key});

  @override
  ConsumerState<NewChatDialog> createState() => _NewChatDialogState();
}

class _NewChatDialogState extends ConsumerState<NewChatDialog> {
  String? _selectedProvider;
  String? _selectedModel;
  String _selectedThinkingEffort = 'auto';
  List<String> _availableModels = [];
  bool _isLoadingModels = false;
  final Set<String> _activeLocalProviders = {};

  @override
  void initState() {
    super.initState();
    _checkLocalProviders();
    final config = ref.read(configProvider);
    _selectedProvider = config.agent.provider;
    _selectedThinkingEffort = config.agent.thinkingMode;
    if (_selectedProvider != null) {
      _fetchModels();
    }
  }

  Future<void> _checkLocalProviders() async {
    for (final p in AppConstants.aiProviders) {
      if (AppConstants.isLocalProvider(p['id'] ?? '')) {
        try {
          final models = await ref.read(configProvider.notifier).listModels(p['id']!, null);
          if (models.isNotEmpty && mounted) {
            setState(() => _activeLocalProviders.add(p['id']!));
          }
        } catch (_) {}
      }
    }
  }

  Future<void> _fetchModels() async {
    if (_selectedProvider == null) return;
    setState(() {
      _isLoadingModels = true;
      _selectedModel = null;
      _availableModels = [];
    });

    final models = await ref.read(configProvider.notifier).listModels(_selectedProvider!, null);

    if (mounted) {
      setState(() {
        _availableModels = models;
        final config = ref.read(configProvider);
        final defaultModel = config.agent.model;
        if (defaultModel != null && models.contains(defaultModel)) {
          _selectedModel = defaultModel;
        } else if (models.isNotEmpty) {
          _selectedModel = models.first;
        }
        _isLoadingModels = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(configProvider);

    final activeProviders = config.getAvailableProviders(AppConstants.aiProviders).where((p) {
      final id = p['id']!;
      if (AppConstants.isLocalProvider(id)) {
        return _activeLocalProviders.contains(id);
      }
      return true;
    }).toList();

    return AppAlertDialog(
      title: Text('settings.new_chat.title'.tr()),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'settings.new_chat.desc'.tr(),
              style: const TextStyle(color: AppColors.textDim, fontSize: 13),
            ),
            const SizedBox(height: 20),
            if (activeProviders.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Center(
                  child: Text(
                    'settings.new_chat.no_keys'.tr(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.errorDark,
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              )
            else ...[
              AppUnifiedPicker<String>(
                value: _selectedProvider,
                label: 'settings.new_chat.choose_provider',
                hint: 'settings.new_chat.choose_provider',
                items: activeProviders.map((p) => p['id']!).toList(),
                displayValue: (v) => AppConstants.getProviderLabel(v),
                itemPrefixIcon: (id) => Image.asset(
                  AppConstants.getProviderIcon(id),
                  width: 18,
                  height: 18,
                  errorBuilder: (context, error, stackTrace) =>
                      const Icon(Icons.psychology, size: AppConstants.iconSizeSmall, color: AppColors.primary),
                ),
                onChanged: (val) {
                  setState(() => _selectedProvider = val);
                  _fetchModels();
                },
              ),
              const SizedBox(height: 16),
              if (_selectedProvider != null) ...[
                AppUnifiedPicker<String>(
                  value: _selectedModel,
                  items: _availableModels,
                  label: 'settings.new_chat.choose_model',
                  hint: 'settings.new_chat.choose_model',
                  displayValue: (v) => v,
                  onChanged: (val) => setState(() => _selectedModel = val),
                  loading: _isLoadingModels,
                ),
                if (_selectedModel != null && _selectedModel!.isNotEmpty)
                  ThinkingEffortSelector(
                    support: ThinkingSupportResolver.resolve(
                      _selectedProvider!,
                      _selectedModel!,
                    ),
                    value: _selectedThinkingEffort,
                    onChanged: (effort) =>
                        setState(() => _selectedThinkingEffort = effort),
                  ),
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('common.cancel'.tr(), style: const TextStyle(color: AppColors.textDim)),
        ),
        ElevatedButton(
          onPressed: (_selectedProvider != null && _selectedModel != null)
              ? () => Navigator.pop(context, {
                    'provider': _selectedProvider!,
                    'model': _selectedModel!,
                    if (_selectedThinkingEffort != 'auto')
                      'thinkingEffort': _selectedThinkingEffort,
                  })
              : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: AppColors.black,
            shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
          ),
          child: Text('settings.new_chat.start_chat'.tr()),
        ),
      ],
    );
  }
}
