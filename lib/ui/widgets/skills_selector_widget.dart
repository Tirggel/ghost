import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_localization/easy_localization.dart';
import 'app_dialogs.dart';
import 'app_selectable_card.dart';
import 'app_snackbar.dart';
import 'app_styles.dart';
import '../../core/constants.dart';
import '../../engine/models/skill_policy.dart';
import '../../providers/gateway_provider.dart';

/// Callback for the per-skill HITL / System-1 toggles. Omitted parameters keep
/// the current state; `true` disables the respective check for this skill.
typedef SkillPolicyChanged = Future<void> Function(
  String slug, {
  bool? hitlExempt,
  bool? system1Exempt,
});

class SkillsSelector extends ConsumerWidget {
  const SkillsSelector({
    super.key,
    this.title,
    this.selectedSkills = const [],
    this.onChanged,
    this.isEditing = true,
    this.isManagement = false,
    this.onDelete,
    this.onTap,
    this.onPolicyChanged,
  });

  final String? title;
  final List<String> selectedSkills;
  final Function(List<String>)? onChanged;
  final bool isEditing;
  final bool isManagement;
  final Function(String slug)? onDelete;
  final Function(String slug)? onTap;
  final SkillPolicyChanged? onPolicyChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title == null || title!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8.0),
            child: AppSectionHeader(title ?? 'settings.agents.skills_section'),
          ),
        ref.watch(skillsProvider).when(
          skipLoadingOnReload: true,
          data: (skills) {
            if (skills.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  'settings.skills.no_skills'.tr(),
                  style: const TextStyle(color: AppColors.textDim),
                ),
              );
            }

            return Column(
              children: skills.map((skill) {
                final slug = skill['slug'] as String;
                final isEnabled = selectedSkills.contains(slug);

                return _SkillItem(
                  slug: slug,
                  name: (skill['name'] as String?) ?? slug,
                  description: (skill['description'] as String?) ?? '',
                  emoji: skill['emoji'] as String?,
                  category: (skill['category'] as String?) ?? 'general',
                  securityLevel:
                      (skill['securityLevel'] as String?) ?? 'standard',
                  hitlExempt: skill['hitlExempt'] as bool? ?? false,
                  system1Exempt: skill['system1Exempt'] as bool? ?? false,
                  source: (skill['source'] as String?) ?? 'user',
                  pluginName: skill['pluginName'] as String?,
                  isEnabled: isEnabled,
                  isEditing: isEditing,
                  isManagement: isManagement,
                  onChanged: (val) {
                    if (onChanged == null) return;
                    final next = List<String>.from(selectedSkills);
                    if (val == true) {
                      next.add(slug);
                    } else {
                      next.remove(slug);
                    }
                    onChanged!(next);
                  },
                  onDelete: onDelete != null ? () => onDelete!(slug) : null,
                  onTap: onTap != null ? () => onTap!(slug) : null,
                  onPolicyChanged: onPolicyChanged,
                );
              }).toList(),
            );
          },
          loading: () => const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ),
          error: (err, _) => Text('settings.skills.error_loading_generic'.tr()),
        ),
      ],
    );
  }
}

class _SkillSourceChip extends StatelessWidget {
  const _SkillSourceChip({required this.label});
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
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}

class _SkillItem extends StatefulWidget {
  const _SkillItem({
    required this.slug,
    required this.name,
    required this.description,
    this.emoji,
    required this.category,
    required this.securityLevel,
    required this.hitlExempt,
    required this.system1Exempt,
    this.source = 'user',
    this.pluginName,
    required this.isEnabled,
    required this.isEditing,
    this.isManagement = false,
    required this.onChanged,
    this.onDelete,
    this.onTap,
    this.onPolicyChanged,
  });

  final String slug;
  final String name;
  final String description;
  final String? emoji;
  final String category;
  final String securityLevel;
  final bool hitlExempt;
  final bool system1Exempt;
  final String source;
  final String? pluginName;
  final bool isEnabled;
  final bool isEditing;
  final bool isManagement;
  final ValueChanged<bool?> onChanged;
  final VoidCallback? onDelete;
  final VoidCallback? onTap;
  final SkillPolicyChanged? onPolicyChanged;

  @override
  State<_SkillItem> createState() => _SkillItemState();
}

class _SkillItemState extends State<_SkillItem> {
  late bool _hitlExempt = widget.hitlExempt;
  late bool _system1Exempt = widget.system1Exempt;

  bool get _isSensitive => SkillPolicy.isSensitiveSkill(
        category: widget.category,
        securityLevel: widget.securityLevel,
      );

  bool get _showPolicyToggles =>
      widget.isManagement && widget.onPolicyChanged != null;

  @override
  void didUpdateWidget(covariant _SkillItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hitlExempt != widget.hitlExempt) {
      _hitlExempt = widget.hitlExempt;
    }
    if (oldWidget.system1Exempt != widget.system1Exempt) {
      _system1Exempt = widget.system1Exempt;
    }
  }

  Future<void> _handlePolicyToggle({
    bool? hitlExempt,
    bool? system1Exempt,
  }) async {
    final disablingGate = hitlExempt == true || system1Exempt == true;
    if (disablingGate && _isSensitive) {
      final gateLabel = hitlExempt == true
          ? 'settings.skills.hitl_toggle'.tr()
          : 'settings.skills.system1_toggle'.tr();
      final confirmed = await AppAlertDialog.showConfirmation(
        context: context,
        title: 'settings.skills.policy_confirm_title'.tr(
          namedArgs: {'gate': gateLabel},
        ),
        content: 'settings.skills.policy_confirm_content'.tr(
          namedArgs: {'name': widget.name, 'gate': gateLabel},
        ),
        confirmLabel: 'settings.skills.policy_confirm_disable'.tr(),
        isDestructive: true,
      );
      if (confirmed != true || !mounted) return;
    }
    await _applyPolicy(hitlExempt: hitlExempt, system1Exempt: system1Exempt);
  }

  Future<void> _applyPolicy({bool? hitlExempt, bool? system1Exempt}) async {
    final previousHitl = _hitlExempt;
    final previousSystem1 = _system1Exempt;
    setState(() {
      if (hitlExempt != null) _hitlExempt = hitlExempt;
      if (system1Exempt != null) _system1Exempt = system1Exempt;
    });
    try {
      await widget.onPolicyChanged!(
        widget.slug,
        hitlExempt: hitlExempt,
        system1Exempt: system1Exempt,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _hitlExempt = previousHitl;
        _system1Exempt = previousSystem1;
      });
      AppSnackBar.showError(
        context,
        'settings.skills.policy_save_failed'.tr(namedArgs: {'error': '$e'}),
      );
    }
  }

  Widget _policyToggle({
    required Key key,
    required String label,
    required String tooltip,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    return Tooltip(
      message: tooltip,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: AppConstants.fontSizeCaption,
              fontWeight: FontWeight.w500,
              letterSpacing: 0.2,
              color: value ? AppColors.success : AppColors.textDim,
            ),
          ),
          const SizedBox(width: 6),
          AppSwitch(key: key, value: value, onChanged: onChanged),
        ],
      ),
    );
  }

  Widget _buildPolicyRow() {
    final sensitiveHint = 'settings.skills.policy_sensitive_hint'.tr();
    return Wrap(
      spacing: 18,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _policyToggle(
          key: Key('skill-hitl-toggle-${widget.slug}'),
          label: 'settings.skills.hitl_toggle'.tr(),
          tooltip: _isSensitive
              ? sensitiveHint
              : 'settings.skills.hitl_toggle_hint'.tr(),
          value: !_hitlExempt,
          onChanged: (enabled) => _handlePolicyToggle(hitlExempt: !enabled),
        ),
        _policyToggle(
          key: Key('skill-system1-toggle-${widget.slug}'),
          label: 'settings.skills.system1_toggle'.tr(),
          tooltip: _isSensitive
              ? sensitiveHint
              : 'settings.skills.system1_toggle_hint'.tr(),
          value: !_system1Exempt,
          onChanged: (enabled) => _handlePolicyToggle(system1Exempt: !enabled),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool canToggle = widget.isEditing;

    return AppSelectableCard(
      isSelected: widget.isEnabled,
      onTap: widget.isManagement
          ? widget.onTap
          : (canToggle ? () => widget.onChanged(!widget.isEnabled) : null),
      leading: (widget.emoji != null && widget.emoji!.isNotEmpty)
          ? Text(
              widget.emoji!,
              style: const TextStyle(
                fontSize: 20,
                fontFamilyFallback: [
                  'Apple Color Emoji',
                  'Segoe UI Emoji',
                  'Noto Color Emoji',
                  'Android Emoji',
                  'EmojiSymbols',
                ],
              ),
            )
          : const Icon(
              Icons.psychology,
              color: AppConstants.iconColorPrimary,
              size: AppConstants.iconSizeMedium,
            ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              widget.name,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                color: AppColors.textMain,
                fontSize: AppConstants.fontSizeBody,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (widget.source == 'builtin') ...[
            const SizedBox(width: 8),
            _SkillSourceChip(label: 'settings.skills.source_builtin'.tr()),
          ] else if (widget.source == 'plugin') ...[
            const SizedBox(width: 8),
            _SkillSourceChip(
              label: widget.pluginName?.isNotEmpty == true
                  ? widget.pluginName!
                  : 'settings.skills.source_plugin'.tr(),
            ),
          ],
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.description,
            style: const TextStyle(
              fontSize: AppConstants.fontSizeSmall,
              color: AppColors.textDim,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (_showPolicyToggles) ...[
            const SizedBox(height: 6),
            _buildPolicyRow(),
          ],
        ],
      ),
      trailing: widget.isManagement
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // View / Edit Button (read-only view for builtin/plugin)
                IconButton(
                  icon: Icon(
                    widget.source == 'user'
                        ? Icons.edit_outlined
                        : Icons.visibility_outlined,
                    size: 16,
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                  style: IconButton.styleFrom(
                    foregroundColor: AppColors.textDim,
                  ).copyWith(
                    foregroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
                      if (states.contains(WidgetState.hovered)) {
                        return AppColors.primary;
                      }
                      return AppColors.textDim;
                    }),
                  ),
                  onPressed: widget.onTap,
                  tooltip: widget.source == 'user'
                      ? 'common.edit'.tr()
                      : 'settings.skills.view_readonly'.tr(),
                ),
                if (widget.source == 'user') ...[
                  const SizedBox(width: 2),
                  // Delete Button (only for user-managed skills)
                  IconButton(
                    icon: const Icon(Icons.delete_outline, size: 16),
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints(minWidth: 30, minHeight: 30),
                    style: IconButton.styleFrom(
                      foregroundColor: AppColors.textDim,
                    ).copyWith(
                      foregroundColor:
                          WidgetStateProperty.resolveWith<Color?>((states) {
                        if (states.contains(WidgetState.hovered)) {
                          return AppColors.error;
                        }
                        return AppColors.textDim;
                      }),
                    ),
                    onPressed: widget.onDelete,
                    tooltip: 'common.delete'.tr(),
                  ),
                ],
              ],
            )
          : Checkbox(
              value: widget.isEnabled,
              activeColor: AppColors.primary,
              checkColor: AppColors.black,
              onChanged: canToggle ? widget.onChanged : null,
            ),
    );
  }
}
