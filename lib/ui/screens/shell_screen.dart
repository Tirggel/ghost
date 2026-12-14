import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:logging/logging.dart';

import '../../providers/gateway_provider.dart';
import '../../providers/chat_provider.dart';
import '../../providers/auth_provider.dart';
import '../../core/constants.dart';
import 'chat_screen.dart';
import 'automations/automations_screen.dart';
import 'kanban/kanban_screen.dart';
import 'swarm/swarm_board_screen.dart';
import 'email/email_screen.dart';
import 'setup_wizard_screen.dart';
import '../../providers/shell_provider.dart';
import '../../core/models/chat_session.dart';
import 'shell/settings/settings_dialog.dart';
import 'shell/widgets/new_chat_dialog.dart';
import 'shell/widgets/main_sidebar.dart';
import '../widgets/app_dialogs.dart';
import '../widgets/app_styles.dart';

class ShellScreen extends ConsumerStatefulWidget {
  const ShellScreen({super.key});

  @override
  ConsumerState<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends ConsumerState<ShellScreen> {
  final _log = Logger('Ghost.ShellScreen');
  StreamSubscription<Map<String, dynamic>>? _messageSub;
  final TextEditingController _searchController = TextEditingController();
  bool _isCheckingConfig = true;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      if (mounted) {
        ref.read(shellProvider.notifier).setSearchQuery(_searchController.text);
      }
    });

    _messageSub = ref.read(gatewayClientProvider).messages.listen((msg) {
      if (msg['method'] == 'gateway.error') {
        final errorMsg = (msg['params']?['message'] as String?) ?? 'Unknown error';
        _showErrorOverlay(errorMsg);
      }
    });

    Future.microtask(() async {
      if (!mounted) return;
      final List<String> startupErrors = [];

      // 1. Connection errors from channels
      try {
        final result = await ref.read(gatewayClientProvider).call(
          'channels.getErrors',
          {'clear': false},
        );
        if (!mounted) return;
        if (result != null && result['errors'] != null) {
          final errors = result['errors'] as List<dynamic>;
          for (final err in errors) {
            final msg = err['message'] as String? ?? 'Unknown error';
            startupErrors.add(msg);
          }
        }
      } catch (e) {
        // Ignore errors fetching channel errors
      }

      if (!mounted) return;

      // 2. Always force a full config refresh from backend.
      // This is critical after a restore, where the gateway has restarted
      // with a new vault and the local configProvider cache is stale.
      await ref.read(configProvider.notifier).refresh();

      if (!mounted) return;

      // Sync language from backend on startup
      {
        final currentConfig = ref.read(configProvider);
        final backendLang = currentConfig.user.language;
        if (backendLang != null && backendLang.isNotEmpty) {
          final locale = Locale(backendLang);
          if (context.locale != locale) {
            _log.info('Syncing locale from backend: $backendLang');
            unawaited(context.setLocale(locale));
          }
        }
      }

      // 2b. Show setup wizard if no provider is configured.
      // If the config is still empty after the first refresh (e.g. gateway is
      // still warming up after a restore), wait briefly and retry once before
      // concluding that the provider is genuinely unconfigured.
      var currentConfig = ref.read(configProvider);
      if (currentConfig.agent.provider == null ||
          currentConfig.agent.provider!.isEmpty) {
        // Retry once after a short delay to handle post-restore timing
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!mounted) return;
        await ref.read(configProvider.notifier).refresh();
        if (!mounted) return;
        currentConfig = ref.read(configProvider);
      }

      if (currentConfig.agent.provider == null ||
          currentConfig.agent.provider!.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              fullscreenDialog: true,
              builder: (_) => const SetupWizardScreen(),
            ),
          ).then((_) {
            if (mounted) {
              setState(() {
                _isCheckingConfig = false;
              });
            }
          });
        });
        return;
      }

      // 3. Local startup checks (Auth & API Keys)
      if (!mounted) return;
      startupErrors.addAll(_performStartupChecks());

      if (startupErrors.isNotEmpty) {
        _showErrorOverlay(startupErrors.join('\n\n'));
      }

      if (mounted) {
        setState(() {
          _isCheckingConfig = false;
        });
      }
    });
  }

  @override
  void dispose() {
    _messageSub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  List<String> _performStartupChecks() {
    final List<String> errors = [];
    final config = ref.read(configProvider);
    final googleUser = ref.read(authStateProvider);
    final vaultKeys = config.vaultKeys;

    // 1. Google Auth Check
    final hasWebId = vaultKeys.contains('google_client_id_web');
    final hasDesktopId = vaultKeys.contains('google_client_id_desktop');
    final isGoogleConfigured = kIsWeb ? hasWebId : hasDesktopId;

    if (isGoogleConfigured && googleUser == null) {
      errors.add('settings.integrations.google_startup_warning'.tr());
    }

    // 2. API Key Check (skip local providers, which do not use API keys)
    if (config.isMissingRequiredApiKey) {
      final provider = config.agent.provider ?? 'openai';
      errors.add(
        'settings.api_keys.startup_warning'.tr(
          namedArgs: {'provider': provider},
        ),
      );
    }

    // 3. Telegram Token Check
    if (config.integrations['channels']?['telegram']?['enabled'] == true) {
      if (!vaultKeys.contains('telegram_bot_token')) {
        errors.add('settings.integrations.tg_startup_warning'.tr());
      }
    }

    return errors;
  }

  void _showErrorOverlay(String errorMessage, {VoidCallback? onOk}) {
    if (!mounted) return;
    final lines = errorMessage.split('\n');
    final formattedMessage = lines.take(2).join('\n');

    AppAlertDialog.showError(
      context: context,
      message: formattedMessage,
      onOk: onOk,
    );
  }

  void _newChat() async {
    final result = await showDialog<Map<String, String>>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const NewChatDialog(),
    );

    if (result != null) {
      final shellNotifier = ref.read(shellProvider.notifier);
      final sessionsNotifier = ref.read(sessionsProvider.notifier);
      final config = ref.read(configProvider);
      final identityName = config.identity.name;
      final activeWorkspace = ref.read(workspacesProvider).activeProject;

      shellNotifier.setShowKanban(false);
      shellNotifier.setShowEmail(false);
      shellNotifier.setShowAutomations(false);
      shellNotifier.setShowSwarmBoard(false);
      if (activeWorkspace != null) {
        shellNotifier.setProjectExpanded(activeWorkspace.id, true);
      }

      final reusable = sessionsNotifier.findReusableEmptySession(
        agentId: 'default-agent',
        agentName: identityName,
        workspaceId: activeWorkspace?.id,
      );
      final targetId = reusable?.id ?? const Uuid().v4();
      shellNotifier.setActiveSession(targetId);

      if (reusable == null) {
        // Optimistically add to list
        sessionsNotifier.addPendingSession(
          ChatSession(
            id: targetId,
            model: result['model'],
            provider: result['provider'],
            workspaceId: activeWorkspace?.id,
            workspaceName: activeWorkspace?.name,
            messageCount: 0,
            agentId: 'default-agent',
            agentName: identityName,
            createdAt: DateTime.now(),
            lastActiveAt: DateTime.now(),
          ),
        );
      }

      // Persist the chosen model as the session pin, then reload the list so
      // the summary shows it (and the first turn already runs with it).
      unawaited(() async {
        try {
          await sessionsNotifier.setSessionModel(
            targetId,
            result['model']!,
            result['provider'],
            thinkingEffort: result['thinkingEffort'],
          );
        } catch (_) {
          // Non-fatal: the agent default is used for this session.
        }
        if (mounted) {
          await sessionsNotifier.refresh();
        }
      }());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isCheckingConfig) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Image.asset(
                'assets/icons/logo/ghost.png',
                height: 120,
                width: 120,
              ),
              const SizedBox(height: 32),
              const CircularProgressIndicator(),
              const SizedBox(height: 24),
              const Text(
                'Ghost is loading...',
                style: TextStyle(
                  color: AppColors.textDim,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 1.2,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final shellState = ref.watch(shellProvider);
    final activeSessionId = shellState.activeSessionId;

    ref.listen<String?>(authErrorProvider, (previous, next) {
      if (next != null) {
        final isSessionExpired = next == 'settings.integrations.google_session_expired';
        
        if (isSessionExpired) {
          _showErrorOverlay(
            next.tr(),
            onOk: () {
              // Navigate to Integrations tab and signal to open Settings
              ref.read(shellProvider.notifier).setSettingsTabIndex(3);
              ref.read(shellProvider.notifier).setPendingSettingsOpen(true);
            },
          );
        } else {
          // If it looks like a translation key, translate it, otherwise show as is
          final message = next.contains('.') ? next.tr() : next;
          _showErrorOverlay(message);
        }

        Future.microtask(
          () => ref.read(authErrorProvider.notifier).setError(null),
        );
      }
    });

    // React to pendingSettingsOpen: triggered after error dialog is dismissed
    if (shellState.pendingSettingsOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.read(shellProvider.notifier).setPendingSettingsOpen(false);
          showDialog<void>(
            context: context,
            barrierDismissible: false,
            builder: (ctx) => const SettingsDialog(),
          );
        }
      });
    }

    final sessions = ref.watch(sessionsProvider);
    final storedIds = sessions.map((s) => s.id).toSet();
    final showPendingNew =
        activeSessionId != null && !storedIds.contains(activeSessionId);

    final isSwarmFullscreen =
        shellState.showSwarmBoard && shellState.swarmBoardFullscreen;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, alt: true): () {
          ref.read(shellProvider.notifier).toggleSwarmBoardFullscreen();
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (shellState.swarmBoardFullscreen) {
            ref
                .read(shellProvider.notifier)
                .setShowSwarmBoard(true, fullscreen: false);
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Row(
            children: [
              if (!isSwarmFullscreen)
                MainSidebar(
                  searchController: _searchController,
                  onShowSettings: () => _showSettings(context),
                  onConfirmDeleteFolder: (agentName, sessions) =>
                      _confirmDeleteFolder(agentName, sessions, showPendingNew),
                ),
              Expanded(
                child: shellState.showEmail
                    ? const EmailScreen()
                    : shellState.showKanban
                        ? const KanbanScreen()
                        : shellState.showSwarmBoard
                            ? const SwarmBoardScreen()
                            : shellState.showAutomations
                                ? const AutomationsScreen()
                                : activeSessionId == null
                                    ? _buildEmptyState()
                                    : ChatScreen(
                                        key: ValueKey(activeSessionId),
                                        sessionId: activeSessionId,
                                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDeleteFolder(
    String agentName,
    List<ChatSession> folderSessions,
    bool showPendingNew,
  ) async {
    final confirmed = await AppAlertDialog.showConfirmation(
      context: context,
      title: 'sidebar.delete_folder_title'.tr(namedArgs: {'name': agentName}),
      content: 'sidebar.delete_folder_content'.tr(
        namedArgs: {'count': folderSessions.length.toString()},
      ),
      confirmLabel: 'common.delete'.tr(),
      isDestructive: true,
    );

    if (confirmed == true) {
      final provider = ref.read(sessionsProvider.notifier);
      final shellNotifier = ref.read(shellProvider.notifier);
      final activeSessionId = ref.read(shellProvider).activeSessionId;

      final idsToDelete = <String>[];
      for (final s in folderSessions) {
        final id = s.id;
        final isPending = showPendingNew && id == activeSessionId;
        if (!isPending) {
          idsToDelete.add(id);
        }
        if (activeSessionId == id) {
          shellNotifier.setActiveSession(null);
        }
      }

      if (idsToDelete.isNotEmpty) {
        ref.read(chatProvider.notifier).removeSessions(idsToDelete);
        await provider.deleteSessions(idsToDelete);
      }
    }
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Image.asset(
              'assets/icons/logo/ghost.png',
              height: 112,
              width: 112,
            ),
            const SizedBox(height: 24),
            Text(
              'chat.welcome_headline'.tr(),
              style: const TextStyle(
                fontSize: 34.0,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.5,
                color: AppColors.textMain,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Text(
              'sidebar.start_conversation'.tr(),
              style: const TextStyle(
                fontSize: 16.0,
                color: AppColors.textDim,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 28),
            AppActionButton(
              label: 'common.new_chat',
              icon: Icons.add,
              isPrimary: true,
              onPressed: _newChat,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: AppColors.black,
                elevation: 0,
                minimumSize: const Size(150, 40),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.zero,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showSettings(BuildContext context) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const SettingsDialog(),
    );
  }
}
