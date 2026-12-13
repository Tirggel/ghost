import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/gateway_provider.dart';
import '../screens/shell/session_model_dialog.dart';
import 'capability_labels.dart';
import 'thinking_effort_selector.dart';
import '../../core/constants.dart';
import '../../core/models/session_target.dart';

class ModelInfoBadge extends ConsumerWidget {
  const ModelInfoBadge({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Watch both sources; session-specific overrides global config
    final sessions = ref.watch(sessionsProvider);
    final config = ref.watch(configProvider);
    final skillsAsync = ref.watch(skillsProvider);

    final currentSession = sessions.where((s) => s.id == sessionId).firstOrNull;

    // Session pin, else the defaults of the agent that runs this session.
    final target = resolveSessionTarget(
      session: currentSession,
      config: config,
    );
    final rawModel = target.model ?? 'Unknown';
    final rawProvider = target.provider;

    // Derive display strings
    String providerLabel = rawProvider?.toUpperCase() ?? 'AI';
    String modelLabel = rawModel;
    if (rawModel.contains('/')) {
      final parts = rawModel.split('/');
      if (rawProvider == null) providerLabel = parts[0].toUpperCase();
      modelLabel = parts.last;
    }

    // Get active skills display names (opt-out model)
    String skillsLabel = '';
    final allSkills = skillsAsync.value ?? [];
    final activeSkillSlugs = allSkills.isNotEmpty
        ? allSkills
            .map((s) => s['slug'] as String)
            .where((slug) => !config.agent.disabledSkills.contains(slug))
            .toList()
        : config.agent.skills;

    if (activeSkillSlugs.isNotEmpty) {
      final skillNames = <String>[];
      for (final slug in activeSkillSlugs) {
        final skill = allSkills.where((s) => s['slug'] == slug).firstOrNull;
        if (skill != null) {
          skillNames.add(skill['name'] as String? ?? slug);
        } else {
          skillNames.add(slug);
        }
      }
      if (skillNames.length > 3) {
        skillsLabel =
            '${skillNames.take(3).join(', ')} (+${skillNames.length - 3})';
      } else {
        skillsLabel = skillNames.join(', ');
      }
    }

    final iconPath = AppConstants.getProviderIcon(rawProvider ?? '');

    final capabilityInfo =
        ref.watch(sessionModelCapabilitiesProvider(sessionId)).value;
    final thinkingSupport = (capabilityInfo != null &&
            capabilityInfo.thinking.supported)
        ? capabilityInfo.thinking
        : ThinkingSupportResolver.resolve(rawProvider ?? '', rawModel);
    String? effortBadge;
    if (thinkingSupport.supported) {
      final parsed = ThinkingEffort.fromString(target.thinkingEffort);
      final displayEffort = parsed == ThinkingEffort.auto
          ? thinkingSupport.defaultLevel
          : thinkingSupport.clamp(parsed);
      if (displayEffort != ThinkingEffort.auto) {
        effortBadge = thinkingEffortDisplayLabel(displayEffort);
      }
    }

    return InkWell(
      onTap: () {
        showDialog<void>(
          context: context,
          builder: (context) => SessionModelDialog(
            sessionId: sessionId,
            currentModel: currentSession?.model,
            currentProvider: currentSession?.provider,
          ),
        );
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  providerLabel,
                  style: const TextStyle(
                    fontSize: 10,
                    color: AppColors.primary,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.1,
                  ),
                ),
                Text(
                  effortBadge != null
                      ? '$modelLabel · $effortBadge'
                      : modelLabel,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.white,
                    fontWeight: FontWeight.w500,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                if (capabilityInfo != null)
                  _CapabilityRow(info: capabilityInfo),
                if (skillsLabel.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      skillsLabel,
                      style: TextStyle(
                        fontSize: 9,
                        color: AppColors.textDim.withValues(alpha: 0.8),
                        fontStyle: FontStyle.italic,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
          ),
          if (iconPath.isNotEmpty) ...[
            const SizedBox(width: 12),
            Container(
              width: 32,
              height: 32,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(
                  AppConstants.borderRadiusSmall,
                ),
                border: Border.all(color: AppColors.border),
              ),
              child: Image.asset(
                iconPath,
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) => const Icon(
                  Icons.psychology,
                  size: 20,
                  color: AppColors.primary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Small icon row showing which input modalities the model accepts.
class _CapabilityRow extends StatelessWidget {
  const _CapabilityRow({required this.info});

  final ModelCapabilityInfo info;

  @override
  Widget build(BuildContext context) {
    final capabilities = info.capabilities;
    final icons = <Widget>[];

    void add(IconData icon, String labelKey) {
      icons.add(
        Padding(
          padding: const EdgeInsets.only(left: 6),
          child: Icon(icon, size: 11, color: AppColors.textDim),
        ),
      );
    }

    if (capabilities.supportsImage) {
      add(Icons.image_outlined, 'chat.capabilities.image');
    }
    if (capabilities.supportsAudio) {
      add(Icons.audiotrack_outlined, 'chat.capabilities.audio');
    }
    if (capabilities.supportsVideo) {
      add(Icons.video_library_outlined, 'chat.capabilities.video');
    }
    if (capabilities.supportsPdf) {
      add(Icons.picture_as_pdf_outlined, 'chat.capabilities.pdf');
    }
    if (icons.isEmpty) {
      icons.add(
        Padding(
          padding: const EdgeInsets.only(left: 6),
          child: Icon(
            capabilities.isKnown
                ? Icons.text_fields_rounded
                : Icons.help_outline_rounded,
            size: 11,
            color: AppColors.textDim,
          ),
        ),
      );
    }

    return Tooltip(
      message: '${capabilitySourceLabel(info)} · ${'chat.capabilities.tools_tooltip'.tr()}',
      child: Row(mainAxisSize: MainAxisSize.min, children: icons),
    );
  }

}
