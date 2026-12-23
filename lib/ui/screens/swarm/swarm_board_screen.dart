// Ghost — Shared Swarm Board Screen v2 ("The Monolith" Noir Design).
// Tabs: Overview | Board (with channels + @mentions) | Members | Hive (@mention graph).

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/constants.dart';
import '../../../engine/swarm/swarm_models.dart';
import '../../../providers/shell_provider.dart';
import '../../../providers/swarm_provider.dart';
import '../../widgets/app_styles.dart';

class SwarmBoardScreen extends ConsumerStatefulWidget {
  const SwarmBoardScreen({super.key});

  @override
  ConsumerState<SwarmBoardScreen> createState() => _SwarmBoardScreenState();
}

class _SwarmBoardScreenState extends ConsumerState<SwarmBoardScreen> {
  final TextEditingController _steeringController = TextEditingController();
  int _activeTab = 0; // 0: Overview, 1: Board, 2: Members, 3: Hive
  String _selectedChannel = 'all';

  @override
  void dispose() {
    _steeringController.dispose();
    super.dispose();
  }

  Future<void> _sendSteering(String swarmId) async {
    final text = _steeringController.text.trim();
    if (text.isEmpty) return;
    _steeringController.clear();
    await ref
        .read(swarmRunsProvider.notifier)
        .postSteeringMessage(swarmId, text);
  }

  @override
  Widget build(BuildContext context) {
    context.locale;

    final runs = ref.watch(swarmRunsProvider);
    final selectedId = ref.watch(selectedSwarmIdProvider);
    final isFullscreen = ref.watch(
      shellProvider.select((s) => s.swarmBoardFullscreen),
    );

    final SwarmRun? currentRun = runs.isEmpty
        ? null
        : runs.where((r) => r.id == selectedId).firstOrNull ??
            runs.where((r) => r.isActive).firstOrNull ??
            runs.first;

    return Container(
      color: AppColors.background,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildToolbar(currentRun, runs, isFullscreen),
          if (currentRun != null) _buildSubTabBar(currentRun),
          Expanded(
            child: currentRun == null
                ? _buildEmptyState()
                : switch (_activeTab) {
                    0 => _buildOverviewPane(currentRun),
                    1 => _buildBoardPane(currentRun),
                    2 => _buildMembersPane(currentRun),
                    _ => _buildHivePane(currentRun),
                  },
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar(
    SwarmRun? currentRun,
    List<SwarmRun> runs,
    bool isFullscreen,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      decoration: const BoxDecoration(
        color: AppColors.background,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.hub_outlined, color: AppColors.primary, size: 16),
              const SizedBox(width: 8),
              Text(
                'swarm.title_board'.tr(),
                style: const TextStyle(
                  color: AppColors.textMain,
                  fontSize: AppConstants.fontSizeTitle,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.2,
                ),
              ),
              if (currentRun != null) ...[
                const SizedBox(width: 12),
                _StatusBadge(status: currentRun.status),
              ],
            ],
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              if (runs.length > 1 && currentRun != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.border),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: currentRun.id,
                      dropdownColor: AppColors.surface,
                      style: const TextStyle(
                        color: AppColors.textMain,
                        fontSize: AppConstants.fontSizeBody,
                      ),
                      items: runs
                          .map(
                            (r) => DropdownMenuItem(
                              value: r.id,
                              child: SizedBox(
                                width: 220,
                                child: Text(
                                  r.title,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (id) {
                        setState(() => _selectedChannel = 'all');
                        ref.read(selectedSwarmIdProvider.notifier).select(id);
                      },
                    ),
                  ),
                ),
              if (currentRun != null && currentRun.isActive)
                AppActionButton(
                  label: 'common.stop',
                  icon: Icons.stop_circle_outlined,
                  onPressed: () => ref
                      .read(swarmRunsProvider.notifier)
                      .cancelSwarm(currentRun.id),
                ),
              AppActionButton(
                label: isFullscreen
                    ? 'swarm.exit_fullscreen'
                    : 'swarm.fullscreen',
                icon: isFullscreen
                    ? Icons.fullscreen_exit_rounded
                    : Icons.fullscreen_rounded,
                onPressed: () => ref
                    .read(shellProvider.notifier)
                    .toggleSwarmBoardFullscreen(),
              ),
              AppAsyncIconButton(
                tooltip: 'common.refresh'.tr(),
                icon: const Icon(Icons.refresh_rounded, color: AppColors.textDim),
                spinnerColor: AppColors.primary,
                onPressed: () => ref.read(swarmRunsProvider.notifier).refresh(),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSubTabBar(SwarmRun run) {
    final attentionCount = run.overview.attention.length;
    final tabs = [
      (label: 'swarm.tab_overview'.tr(), badge: attentionCount > 0 ? '$attentionCount' : null),
      (label: 'swarm.tab_board'.tr(), badge: run.messages.isNotEmpty ? '${run.messages.length}' : null),
      (label: 'swarm.tab_members'.tr(), badge: '${run.members.length}'),
      (label: 'swarm.tab_hive'.tr(), badge: null),
    ];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: const BoxDecoration(
        color: AppColors.background,
        border: Border(bottom: BorderSide(color: AppColors.border, width: 0.5)),
      ),
      child: Row(
        children: [
          for (var i = 0; i < tabs.length; i++)
            InkWell(
              onTap: () => setState(() => _activeTab = i),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: _activeTab == i
                          ? AppColors.primary
                          : Colors.transparent,
                      width: 2,
                    ),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tabs[i].label,
                      style: TextStyle(
                        color: _activeTab == i
                            ? AppColors.textMain
                            : AppColors.textDim,
                        fontSize: AppConstants.fontSizeSmall,
                        fontWeight: _activeTab == i
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                    if (tabs[i].badge != null) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        color: (i == 0 && attentionCount > 0)
                            ? AppColors.warning.withValues(alpha: 0.16)
                            : AppColors.surfaceLight,
                        child: Text(
                          tabs[i].badge!,
                          style: TextStyle(
                            color: (i == 0 && attentionCount > 0)
                                ? AppColors.warning
                                : AppColors.textDim,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildOverviewPane(SwarmRun run) {
    final overview = run.overview;
    final attention = overview.sortedAttention;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        // Headline + Phase Strip
        Container(
          padding: const EdgeInsets.all(16),
          color: AppColors.surface,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                overview.headline.isNotEmpty ? overview.headline : run.title,
                style: const TextStyle(
                  color: AppColors.textMain,
                  fontSize: AppConstants.fontSizeTitle,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 12,
                runSpacing: 6,
                children: [
                  if (overview.phaseLabel.isNotEmpty)
                    Text(
                      '${'swarm.phase_label'.tr()}: ${overview.phaseLabel} (${overview.phaseIndex}/${overview.phaseTotal})',
                      style: const TextStyle(
                        color: AppColors.textDim,
                        fontSize: AppConstants.fontSizeSmall,
                      ),
                    ),
                  Text(
                    'seq #${run.headSeq}',
                    style: const TextStyle(
                      color: AppColors.textDim,
                      fontSize: AppConstants.fontSizeCaption,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (attention.isNotEmpty) ...[
          const SizedBox(height: 16),
          AppSectionLabel('swarm.attention_header'.tr()),
          const SizedBox(height: 8),
          ...attention.map((item) => _AttentionStripCard(item: item)),
        ],
        const SizedBox(height: 20),
        AppSectionLabel('swarm.workstreams_header'.tr()),
        const SizedBox(height: 8),
        if (overview.workstreams.isEmpty)
          Text(
            'swarm.no_workstreams'.tr(),
            style: const TextStyle(color: AppColors.textDim, fontSize: 13),
          )
        else
          ...overview.workstreams.map(
            (ws) => Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              color: AppColors.surface,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _MiniChip(label: ws.state.toUpperCase()),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ws.title,
                          style: const TextStyle(
                            color: AppColors.textMain,
                            fontSize: AppConstants.fontSizeBody,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (ws.note.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            ws.note,
                            style: const TextStyle(
                              color: AppColors.textDim,
                              fontSize: AppConstants.fontSizeSmall,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  Text(
                    ws.owners.join(', '),
                    style: const TextStyle(
                      color: AppColors.textDim,
                      fontSize: AppConstants.fontSizeCaption,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (overview.milestones.isNotEmpty) ...[
          const SizedBox(height: 16),
          AppSectionLabel('swarm.milestones_header'.tr()),
          const SizedBox(height: 8),
          ...overview.milestones.map(
            (m) => Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '• $m',
                style: const TextStyle(
                  color: AppColors.textMain,
                  fontSize: AppConstants.fontSizeSmall,
                ),
              ),
            ),
          ),
        ],
        if (overview.risks.isNotEmpty) ...[
          const SizedBox(height: 16),
          AppSectionLabel('swarm.risks_header'.tr()),
          const SizedBox(height: 8),
          ...overview.risks.map(
            (r) => Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '• $r',
                style: const TextStyle(
                  color: AppColors.warning,
                  fontSize: AppConstants.fontSizeSmall,
                ),
              ),
            ),
          ),
        ],
        if (overview.feedbackAckText.isNotEmpty) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            color: AppColors.surface,
            child: Text(
              overview.feedbackAckText,
              style: const TextStyle(
                color: AppColors.textDim,
                fontSize: AppConstants.fontSizeSmall,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildBoardPane(SwarmRun run) {
    final channels = ['all', ...run.channels];
    final filteredMessages = _selectedChannel == 'all'
        ? run.messages
        : run.messages.where((m) => m.channel == _selectedChannel).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Channel selector bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          color: AppColors.surface,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: channels.map((ch) {
                final selected = ch == _selectedChannel;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: InkWell(
                    onTap: () => setState(() => _selectedChannel = ch),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? AppColors.primary.withValues(alpha: 0.14)
                            : Colors.transparent,
                        border: Border.all(
                          color:
                              selected ? AppColors.primary : AppColors.border,
                          width: 0.5,
                        ),
                      ),
                      child: Text(
                        ch == 'all' ? '#all' : '#$ch',
                        style: TextStyle(
                          color:
                              selected ? AppColors.textMain : AppColors.textDim,
                          fontSize: AppConstants.fontSizeCaption,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
        Expanded(
          child: filteredMessages.isEmpty
              ? Center(
                  child: Text(
                    'swarm.no_messages'.tr(),
                    style: const TextStyle(color: AppColors.textDim),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(20),
                  itemCount: filteredMessages.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) =>
                      _BoardMessageCard(message: filteredMessages[index]),
                ),
        ),
        // Steering composer
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _steeringController,
                  style: const TextStyle(
                    color: AppColors.textMain,
                    fontSize: AppConstants.fontSizeBody,
                  ),
                  decoration: AppInputDecoration.standard(
                    'swarm.steering_hint'.tr(),
                  ),
                  onSubmitted: (_) => _sendSteering(run.id),
                ),
              ),
              const SizedBox(width: 8),
              AppActionButton(
                label: 'swarm.send_steering',
                icon: Icons.send_outlined,
                onPressed: () => _sendSteering(run.id),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMembersPane(SwarmRun run) {
    return ListView.separated(
      padding: const EdgeInsets.all(20),
      itemCount: run.members.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final m = run.members[index];
        return _MemberCard(
          member: m,
          unreadCount: run.unreadCountFor(m),
        );
      },
    );
  }

  Widget _buildHivePane(SwarmRun run) {
    final nodes = run.members.where((m) => !m.isAuxiliaryRole).toList();
    final edgeWeights = <(String, String), int>{};
    for (final msg in run.messages) {
      final from = msg.senderName.toLowerCase();
      for (final mention in msg.mentions) {
        final to = mention.toLowerCase();
        if (to == from) continue;
        final key = (from, to);
        edgeWeights[key] = (edgeWeights[key] ?? 0) + 1;
      }
    }

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionLabel('swarm.hive_header'.tr()),
          const SizedBox(height: 6),
          Text(
            'swarm.hive_subtitle'.tr(),
            style: const TextStyle(
              color: AppColors.textDim,
              fontSize: AppConstants.fontSizeSmall,
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: AppColors.surface,
                border: Border.all(color: AppColors.border, width: 0.5),
              ),
              child: nodes.isEmpty
                  ? Center(
                      child: Text(
                        'swarm.no_messages'.tr(),
                        style: const TextStyle(color: AppColors.textDim),
                      ),
                    )
                  : CustomPaint(
                      painter: _HiveGraphPainter(
                        nodes: nodes,
                        edgeWeights: edgeWeights,
                      ),
                      child: const SizedBox.expand(),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.hub_outlined, size: 48, color: AppColors.textDim),
            const SizedBox(height: 16),
            Text(
              'swarm.empty_title'.tr(),
              style: const TextStyle(
                color: AppColors.textMain,
                fontSize: AppConstants.fontSizeTitle,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'swarm.empty_subtitle'.tr(),
              style: const TextStyle(
                color: AppColors.textDim,
                fontSize: AppConstants.fontSizeBody,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _AttentionStripCard extends StatelessWidget {
  const _AttentionStripCard({required this.item});
  final SwarmAttentionItem item;

  @override
  Widget build(BuildContext context) {
    final accent = switch (item.severity) {
      'high' => AppColors.error,
      'med' => AppColors.warning,
      _ => AppColors.textDim,
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(left: BorderSide(color: accent, width: 2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _MiniChip(label: item.kind.name.toUpperCase(), color: accent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  style: const TextStyle(
                    color: AppColors.textMain,
                    fontSize: AppConstants.fontSizeBody,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (item.why.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    item.why,
                    style: const TextStyle(
                      color: AppColors.textDim,
                      fontSize: AppConstants.fontSizeSmall,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MemberCard extends StatelessWidget {
  const _MemberCard({required this.member, required this.unreadCount});
  final SwarmMember member;
  final int unreadCount;

  @override
  Widget build(BuildContext context) {
    final stateColor = switch (member.state) {
      SwarmMemberState.working => AppColors.warning,
      SwarmMemberState.done => AppColors.success,
      SwarmMemberState.failed => AppColors.error,
      SwarmMemberState.cancelled => AppColors.textDim,
      SwarmMemberState.waiting => AppColors.textDim,
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(width: 6, height: 6, color: stateColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  member.name,
                  style: const TextStyle(
                    color: AppColors.textMain,
                    fontSize: AppConstants.fontSizeBody,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              _MiniChip(label: member.role.name.toUpperCase()),
              if (unreadCount > 0) ...[
                const SizedBox(width: 6),
                _MiniChip(
                  label: '$unreadCount unread',
                  color: AppColors.primary,
                ),
              ],
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${member.agentName} · ${member.specialty}',
            style: const TextStyle(
              color: AppColors.textDim,
              fontSize: AppConstants.fontSizeSmall,
            ),
          ),
          if (member.lastActivity.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              member.lastActivity,
              style: const TextStyle(
                color: AppColors.textDim,
                fontSize: AppConstants.fontSizeCaption,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}

class _BoardMessageCard extends StatelessWidget {
  const _BoardMessageCard({required this.message});
  final SwarmBoardMessage message;

  @override
  Widget build(BuildContext context) {
    final accent = switch (message.kind) {
      SwarmMessageKind.verdict => AppColors.success,
      SwarmMessageKind.finding => AppColors.warning,
      SwarmMessageKind.userSteering => AppColors.primary,
      _ => AppColors.border,
    };
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(left: BorderSide(color: accent, width: 2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                message.senderName,
                style: const TextStyle(
                  color: AppColors.textMain,
                  fontSize: AppConstants.fontSizeSmall,
                  fontWeight: FontWeight.w600,
                ),
              ),
              _MiniChip(label: '#${message.channel}'),
              _MiniChip(label: message.kind.name.toUpperCase()),
              if (message.seq > 0)
                Text(
                  '#${message.seq}',
                  style: const TextStyle(
                    color: AppColors.textDim,
                    fontSize: AppConstants.fontSizeCaption,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          SelectableText(
            message.content,
            style: const TextStyle(
              color: AppColors.textMain,
              fontSize: AppConstants.fontSizeBody,
              height: 1.45,
            ),
          ),
          if (message.mentions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: message.mentions
                  .map((m) => _MiniChip(label: '@$m'))
                  .toList(),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});
  final SwarmStatus status;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      SwarmStatus.completed => AppColors.success,
      SwarmStatus.failed => AppColors.error,
      SwarmStatus.running || SwarmStatus.verifying || SwarmStatus.planning =>
        AppColors.warning,
      SwarmStatus.cancelled => AppColors.textDim,
    };
    return _MiniChip(label: status.name.toUpperCase(), color: color);
  }
}

class _MiniChip extends StatelessWidget {
  const _MiniChip({required this.label, this.color});
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final fg = color ?? AppColors.textDim;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: 0.08),
        border: Border.all(color: fg.withValues(alpha: 0.35), width: 0.5),
        borderRadius: BorderRadius.circular(2),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: fg,
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

class _HiveGraphPainter extends CustomPainter {
  _HiveGraphPainter({
    required this.nodes,
    required this.edgeWeights,
  });

  final List<SwarmMember> nodes;
  final Map<(String, String), int> edgeWeights;

  @override
  void paint(Canvas canvas, Size size) {
    if (nodes.isEmpty) return;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) * 0.34;
    final positions = <String, Offset>{};

    for (var i = 0; i < nodes.length; i++) {
      final angle = -math.pi / 2 + (2 * math.pi * i / nodes.length);
      final pos = nodes.length == 1
          ? center
          : Offset(
              center.dx + radius * math.cos(angle),
              center.dy + radius * math.sin(angle),
            );
      positions[nodes[i].name.toLowerCase()] = pos;
    }

    // Draw edges
    for (final entry in edgeWeights.entries) {
      final fromPos = positions[entry.key.$1];
      final toPos = positions[entry.key.$2];
      if (fromPos == null || toPos == null) continue;
      final stroke = (1.0 + entry.value * 0.6).clamp(1.0, 4.0);
      final paint = Paint()
        ..color = AppColors.textDim.withValues(alpha: 0.45)
        ..strokeWidth = stroke;
      canvas.drawLine(fromPos, toPos, paint);
    }

    // Draw nodes
    for (final member in nodes) {
      final pos = positions[member.name.toLowerCase()]!;
      final nodeColor = switch (member.state) {
        SwarmMemberState.working => AppColors.warning,
        SwarmMemberState.done => AppColors.success,
        SwarmMemberState.failed => AppColors.error,
        _ => AppColors.primary,
      };
      final fill = Paint()..color = AppColors.background;
      final ring = Paint()
        ..color = nodeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2;
      canvas.drawCircle(pos, 24, fill);
      canvas.drawCircle(pos, 24, ring);

      final tp = TextPainter(
        text: TextSpan(
          text: member.name,
          style: const TextStyle(
            color: AppColors.textMain,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout(maxWidth: 120);
      tp.paint(canvas, Offset(pos.dx - tp.width / 2, pos.dy + 30));
    }
  }

  @override
  bool shouldRepaint(covariant _HiveGraphPainter oldDelegate) =>
      oldDelegate.nodes != nodes || oldDelegate.edgeWeights != edgeWeights;
}
