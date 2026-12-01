import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../providers/shell_provider.dart';
import '../../../widgets/app_styles.dart';
import 'identity_tab.dart';
import 'custom_agents_tab.dart';
import 'active_subagents_tab.dart';

class AgentsTab extends ConsumerStatefulWidget {

  const AgentsTab({
    super.key,
    this.onBack,
    this.onNext,
  });
  final VoidCallback? onBack;
  final VoidCallback? onNext;

  @override
  ConsumerState<AgentsTab> createState() => _AgentsTabState();
}

class _AgentsTabState extends ConsumerState<AgentsTab> {
  final int _mainTabIndex = 1;

  final List<String> _subTabLabels = [
    'settings.identity.tab',
    'settings.agents.tab',
    'settings.agents.active_subagents_tab',
  ];

  @override
  Widget build(BuildContext context) {
    final currentIndex = ref.watch(shellProvider.select((s) => s.settingsSubTabIndices[_mainTabIndex] ?? 0));

    return AppSettingsPage(
      subTabLabels: _subTabLabels,
      currentSubTabIndex: currentIndex,
      onSubTabChanged: (index) => ref.read(shellProvider.notifier).setSettingsSubTabIndex(_mainTabIndex, index),
      body: IndexedStack(
        index: currentIndex,
        children: [
          IdentityTab(
            onBack: widget.onBack,
            onNext: () => ref.read(shellProvider.notifier).setSettingsSubTabIndex(_mainTabIndex, 1),
          ),
          CustomAgentsTab(
            onBack: () => ref.read(shellProvider.notifier).setSettingsSubTabIndex(_mainTabIndex, 0),
            onNext: () => ref.read(shellProvider.notifier).setSettingsSubTabIndex(_mainTabIndex, 2),
          ),
          ActiveSubagentsTab(
            onBack: () => ref.read(shellProvider.notifier).setSettingsSubTabIndex(_mainTabIndex, 1),
            onNext: widget.onNext,
          ),
        ],
      ),
    );
  }
}
