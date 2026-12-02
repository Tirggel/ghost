import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/constants.dart';
import '../../../../../core/models/ontology_ui_models.dart';
import '../../../../widgets/app_dialogs.dart';
import '../../../../widgets/app_snackbar.dart';
import '../../../../widgets/app_styles.dart';

typedef OntologyDatasetPreviewCallback = Future<OntologyDatasetExportResponseDto>
    Function(OntologyDatasetExportOptionsDto options);
typedef OntologyDatasetSaveCallback = Future<bool> Function(
  OntologyDatasetExportResponseDto data,
  OntologyDatasetExportOptionsDto options,
);
typedef OntologyDatasetImportCallback = Future<OntologyDatasetImportResponseDto?>
    Function();

class OntologyDatasetDialog extends StatefulWidget {
  const OntologyDatasetDialog({
    super.key,
    required this.onFetchPreview,
    required this.onSaveJsonl,
    required this.onImportJsonl,
    this.initialOptions = const OntologyDatasetExportOptionsDto.publicPreset(),
  });

  final OntologyDatasetPreviewCallback onFetchPreview;
  final OntologyDatasetSaveCallback onSaveJsonl;
  final OntologyDatasetImportCallback onImportJsonl;
  final OntologyDatasetExportOptionsDto initialOptions;

  @override
  State<OntologyDatasetDialog> createState() => _OntologyDatasetDialogState();
}

class _OntologyDatasetDialogState extends State<OntologyDatasetDialog> {
  late OntologyDatasetExportOptionsDto _options;
  OntologyDatasetExportResponseDto? _preview;
  bool _loading = true;
  bool _saving = false;
  bool _importing = false;
  int _requestGeneration = 0;

  @override
  void initState() {
    super.initState();
    _options = widget.initialOptions;
    _refreshPreview();
  }

  Future<void> _refreshPreview() async {
    final gen = ++_requestGeneration;
    setState(() => _loading = true);
    try {
      final result = await widget.onFetchPreview(_options);
      if (!mounted || gen != _requestGeneration) return;
      setState(() {
        _preview = result;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || gen != _requestGeneration) return;
      setState(() => _loading = false);
      showAppErrorDialog(context, e.toString());
    }
  }

  void _updateOptions(OntologyDatasetExportOptionsDto next) {
    setState(() => _options = next);
    _refreshPreview();
  }

  bool _isPredicateIncluded(String predicate) {
    if (OntologyDatasetExportOptionsDto.contactDetailPredicates
            .contains(predicate) &&
        !_options.includeContactDetails) {
      return false;
    }
    if (OntologyDatasetExportOptionsDto.governancePredicates
            .contains(predicate) &&
        !_options.includeGovernance) {
      return false;
    }
    if (!OntologyDatasetExportOptionsDto.contactDetailPredicates
            .contains(predicate) &&
        !OntologyDatasetExportOptionsDto.governancePredicates
            .contains(predicate) &&
        !_options.includePersonalFacts) {
      return false;
    }
    if (_options.excludedPredicates.contains(predicate)) {
      return false;
    }
    if (_options.allowedPredicates.isNotEmpty &&
        !_options.allowedPredicates.contains(predicate)) {
      return false;
    }
    return true;
  }

  void _togglePredicateChip(String predicate) {
    final isContact =
        OntologyDatasetExportOptionsDto.contactDetailPredicates.contains(predicate);
    final isGov =
        OntologyDatasetExportOptionsDto.governancePredicates.contains(predicate);
    final isPersonal = !isContact && !isGov;

    var nextIncludePersonal = _options.includePersonalFacts;
    var nextIncludeContact = _options.includeContactDetails;
    var nextIncludeGov = _options.includeGovernance;
    final nextAllowed = Set<String>.from(_options.allowedPredicates);
    final nextExcluded = Set<String>.from(_options.excludedPredicates);

    if (isContact && !nextIncludeContact) {
      nextIncludeContact = true;
      nextExcluded.remove(predicate);
      if (nextAllowed.isNotEmpty) nextAllowed.add(predicate);
    } else if (isGov && !nextIncludeGov) {
      nextIncludeGov = true;
      nextExcluded.remove(predicate);
      if (nextAllowed.isNotEmpty) nextAllowed.add(predicate);
    } else if (isPersonal && !nextIncludePersonal) {
      nextIncludePersonal = true;
      nextExcluded.remove(predicate);
      if (nextAllowed.isNotEmpty) nextAllowed.add(predicate);
    } else if (_isPredicateIncluded(predicate)) {
      nextExcluded.add(predicate);
      nextAllowed.remove(predicate);
    } else {
      nextExcluded.remove(predicate);
      if (nextAllowed.isNotEmpty) {
        nextAllowed.add(predicate);
      }
    }

    _updateOptions(
      _options.copyWith(
        includePersonalFacts: nextIncludePersonal,
        includeContactDetails: nextIncludeContact,
        includeGovernance: nextIncludeGov,
        allowedPredicates: nextAllowed,
        excludedPredicates: nextExcluded,
      ),
    );
  }

  Future<void> _handleSaveExport() async {
    final data = _preview;
    if (data == null || data.totalExamples == 0) return;

    setState(() => _saving = true);
    try {
      final saved = await widget.onSaveJsonl(data, _options);
      if (!mounted) return;
      setState(() => _saving = false);
      if (saved) {
        AppSnackBar.showSuccess(
          context,
          'settings.memory.ontology_dataset_export_success'.tr(
            namedArgs: {'count': '${data.totalExamples}'},
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppErrorDialog(
        context,
        'settings.memory.ontology_dataset_export_failed'.tr(
          namedArgs: {'error': e.toString()},
        ),
      );
    }
  }

  Future<void> _handleImport() async {
    setState(() => _importing = true);
    try {
      final res = await widget.onImportJsonl();
      if (!mounted) return;
      setState(() => _importing = false);
      if (res == null) return;

      await _refreshPreview();
      if (!mounted) return;
      AppSnackBar.showSuccess(
        context,
        'settings.memory.ontology_dataset_import_success'.tr(
          namedArgs: {
            'imported': '${res.importedFacts}',
            'duplicates': '${res.duplicateFacts}',
          },
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _importing = false);
      showAppErrorDialog(
        context,
        'settings.memory.ontology_dataset_import_failed'.tr(
          namedArgs: {'error': e.toString()},
        ),
      );
    }
  }

  String _formatPreviewLine(String rawLine) {
    try {
      final decoded = jsonDecode(rawLine);
      return const JsonEncoder.withIndent('  ').convert(decoded);
    } catch (_) {
      return rawLine;
    }
  }

  @override
  Widget build(BuildContext context) {
    context.locale;
    final preview = _preview;
    final predicates = preview?.availablePredicates ?? const <String>[];
    final hasCustomPredicateFilter = _options.allowedPredicates.isNotEmpty ||
        _options.excludedPredicates.isNotEmpty;

    return AppAlertDialog(
      title: Row(
        children: [
          const Icon(Icons.model_training, size: 18, color: AppColors.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text('settings.memory.ontology_dataset_dialog_title'.tr()),
          ),
        ],
      ),
      content: SizedBox(
        width: 640,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.72,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'settings.memory.ontology_dataset_dialog_desc'.tr(),
                  style: const TextStyle(
                    color: AppColors.textDim,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 14),

                // Quick Presets
                const AppFormLabel('settings.memory.ontology_dataset_presets'),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _PresetCard(
                        title: 'settings.memory.ontology_dataset_preset_public'
                            .tr(),
                        subtitle:
                            'settings.memory.ontology_dataset_preset_public_desc'
                                .tr(),
                        icon: Icons.shield_outlined,
                        selected: _options.isPublicPreset,
                        onTap: () => _updateOptions(
                          const OntologyDatasetExportOptionsDto.publicPreset(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _PresetCard(
                        title: 'settings.memory.ontology_dataset_preset_private'
                            .tr(),
                        subtitle:
                            'settings.memory.ontology_dataset_preset_private_desc'
                                .tr(),
                        icon: Icons.lock_outline,
                        selected: _options.isPrivatePreset,
                        onTap: () => _updateOptions(
                          const OntologyDatasetExportOptionsDto.privatePreset(),
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 16),

                // Individual Filters Container
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    border: Border.all(color: AppColors.border, width: 0.5),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const AppFormLabel(
                        'settings.memory.ontology_dataset_filters',
                      ),
                      const SizedBox(height: 6),
                      AppSwitchListTile(
                        value: _options.anonymizePii,
                        onChanged: (v) => _updateOptions(
                          _options.copyWith(anonymizePii: v),
                        ),
                        title: Text(
                          'settings.memory.ontology_dataset_anonymize'.tr(),
                          style: const TextStyle(
                            color: AppColors.textMain,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          'settings.memory.ontology_dataset_anonymize_desc'
                              .tr(),
                          style: const TextStyle(
                            color: AppColors.textDim,
                            fontSize: 11,
                          ),
                        ),
                      ),
                      AppSwitchListTile(
                        value: _options.includePersonalFacts,
                        onChanged: (v) => _updateOptions(
                          _options.copyWith(includePersonalFacts: v),
                        ),
                        title: Text(
                          'settings.memory.ontology_dataset_include_personal'
                              .tr(),
                          style: const TextStyle(
                            color: AppColors.textMain,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      AppSwitchListTile(
                        value: _options.includeContactDetails,
                        onChanged: (v) => _updateOptions(
                          _options.copyWith(includeContactDetails: v),
                        ),
                        title: Text(
                          'settings.memory.ontology_dataset_include_contacts'
                              .tr(),
                          style: const TextStyle(
                            color: AppColors.textMain,
                            fontSize: 13,
                          ),
                        ),
                        subtitle: const Text(
                          'HAT_ADRESSE, HAT_TELEFON, HAT_EMAIL, HAT_GEBURTSTAG',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            color: AppColors.textDim,
                            fontSize: 10,
                          ),
                        ),
                      ),
                      AppSwitchListTile(
                        value: _options.includeGovernance,
                        onChanged: (v) => _updateOptions(
                          _options.copyWith(includeGovernance: v),
                        ),
                        title: Text(
                          'settings.memory.ontology_dataset_include_governance'
                              .tr(),
                          style: const TextStyle(
                            color: AppColors.textMain,
                            fontSize: 13,
                          ),
                        ),
                        subtitle: const Text(
                          'DARF_NUTZEN, HAT_KOMPETENZ, GEHOERT_ZU_DOMAIN, BENOETIGT_SKILL, ERFORDERT_HITL',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            color: AppColors.textDim,
                            fontSize: 10,
                          ),
                        ),
                      ),

                      const SizedBox(height: 10),

                      // Task Types
                      const AppFormLabel(
                        'settings.memory.ontology_dataset_tasks',
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _MonolithFilterChip(
                            label: 'settings.memory.ontology_dataset_task_extraction'
                                .tr(),
                            selected: _options.includeExtractionTasks,
                            onTap: () => _updateOptions(
                              _options.copyWith(
                                includeExtractionTasks:
                                    !_options.includeExtractionTasks,
                              ),
                            ),
                          ),
                          _MonolithFilterChip(
                            label: 'settings.memory.ontology_dataset_task_qa'.tr(),
                            selected: _options.includeQaTasks,
                            onTap: () => _updateOptions(
                              _options.copyWith(
                                includeQaTasks: !_options.includeQaTasks,
                              ),
                            ),
                          ),
                          _MonolithFilterChip(
                            label:
                                'settings.memory.ontology_dataset_task_negative'
                                    .tr(),
                            selected: _options.includeNegativeExamples,
                            onTap: () => _updateOptions(
                              _options.copyWith(
                                includeNegativeExamples:
                                    !_options.includeNegativeExamples,
                              ),
                            ),
                          ),
                        ],
                      ),

                      if (predicates.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const AppFormLabel(
                              'settings.memory.ontology_dataset_predicates',
                            ),
                            if (hasCustomPredicateFilter)
                              InkWell(
                                onTap: () => _updateOptions(
                                  _options.copyWith(
                                    allowedPredicates: const {},
                                    excludedPredicates: const {},
                                  ),
                                ),
                                child: Text(
                                  'settings.memory.ontology_dataset_predicates_reset'
                                      .tr(),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: AppColors.primary,
                                    decoration: TextDecoration.underline,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: predicates.map((pred) {
                            return _MonolithFilterChip(
                              label: pred,
                              monospace: true,
                              selected: _isPredicateIncluded(pred),
                              onTap: () => _togglePredicateChip(pred),
                            );
                          }).toList(),
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                // Live Preview Section
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const AppFormLabel(
                      'settings.memory.ontology_dataset_preview',
                    ),
                    if (_loading)
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          color: AppColors.primary,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),

                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    border: Border.all(color: AppColors.border, width: 0.5),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _StatPill(
                            label: 'settings.memory.ontology_dataset_total_examples'
                                .tr(
                              namedArgs: {
                                'count': '${preview?.totalExamples ?? 0}',
                              },
                            ),
                            highlight: true,
                          ),
                          _StatPill(
                            label:
                                'Extraction: ${preview?.extractionCount ?? 0}',
                          ),
                          _StatPill(label: 'Q&A: ${preview?.qaCount ?? 0}'),
                          _StatPill(
                            label: 'Negative: ${preview?.negativeCount ?? 0}',
                          ),
                          _StatPill(
                            label:
                                'settings.memory.ontology_dataset_triples_count'
                                    .tr(
                              namedArgs: {
                                'included':
                                    '${preview?.includedTriplesCount ?? 0}',
                                'total': '${preview?.sourceTriplesCount ?? 0}',
                              },
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: _options.anonymizePii
                                    ? AppColors.success.withValues(alpha: 0.5)
                                    : AppColors.warning.withValues(alpha: 0.5),
                                width: 0.5,
                              ),
                            ),
                            child: Text(
                              _options.anonymizePii
                                  ? 'settings.memory.ontology_dataset_badge_masked'
                                      .tr()
                                  : 'settings.memory.ontology_dataset_badge_raw'
                                      .tr(),
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: _options.anonymizePii
                                    ? AppColors.success
                                    : AppColors.warning,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (preview == null || preview.previewLines.isEmpty)
                        Text(
                          'settings.memory.ontology_dataset_preview_empty'.tr(),
                          style: const TextStyle(
                            color: AppColors.textDim,
                            fontSize: 12,
                          ),
                        )
                      else
                        Container(
                          width: double.infinity,
                          constraints: const BoxConstraints(maxHeight: 190),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            border: Border.all(
                              color: AppColors.border,
                              width: 0.5,
                            ),
                          ),
                          child: SingleChildScrollView(
                            child: SelectableText(
                              _formatPreviewLine(preview.previewLines.first),
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                color: AppColors.textMain,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        OutlinedButton.icon(
          onPressed: (_importing || _saving) ? null : _handleImport,
          icon: _importing
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 1.5),
                )
              : const Icon(Icons.upload_file, size: 16),
          label: Text(
            'settings.memory.ontology_dataset_import_button'.tr(),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.textMain,
            side: const BorderSide(color: AppColors.border),
            shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
          ),
        ),
        const SizedBox(width: 8),
        TextButton(
          onPressed: (_saving || _importing)
              ? null
              : () => Navigator.of(context).pop(),
          child: Text(
            'common.cancel'.tr(),
            style: const TextStyle(color: AppColors.textDim),
          ),
        ),
        ElevatedButton.icon(
          onPressed: (_saving ||
                  _importing ||
                  _loading ||
                  (preview?.totalExamples ?? 0) == 0)
              ? null
              : _handleSaveExport,
          icon: _saving
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.background,
                  ),
                )
              : const Icon(Icons.download, size: 16),
          label: Text(
            'settings.memory.ontology_dataset_export_button'
                .tr()
                .toUpperCase(),
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 12,
            ),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: AppColors.background,
            shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
          ),
        ),
      ],
    );
  }
}

class _PresetCard extends StatelessWidget {
  const _PresetCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.background,
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
            width: selected ? 1.0 : 0.5,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              icon,
              size: 16,
              color: selected ? AppColors.background : AppColors.textDim,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color:
                          selected ? AppColors.background : AppColors.textMain,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 11,
                      color: selected
                          ? AppColors.background.withValues(alpha: 0.78)
                          : AppColors.textDim,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MonolithFilterChip extends StatelessWidget {
  const _MonolithFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.monospace = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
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
            fontFamily: monospace ? 'monospace' : null,
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? AppColors.background : AppColors.textDim,
          ),
        ),
      ),
    );
  }
}

class _StatPill extends StatelessWidget {
  const _StatPill({required this.label, this.highlight = false});

  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: highlight ? AppColors.surfaceLight : AppColors.surface,
        border: Border.all(color: AppColors.border, width: 0.5),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 11,
          fontWeight: highlight ? FontWeight.w800 : FontWeight.w500,
          color: highlight ? AppColors.primary : AppColors.textDim,
        ),
      ),
    );
  }
}
