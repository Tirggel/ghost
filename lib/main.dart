import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_logger/easy_logger.dart';
import 'core/gateway.dart';
import 'core/constants.dart';
import 'core/theme.dart';
import 'providers/gateway_provider.dart';
import 'ui/screens/auth_screen.dart';
import 'ui/screens/shell_screen.dart';
import 'ui/widgets/app_styles.dart';
import 'core/internal_gateway.dart';

import 'package:easy_localization/easy_localization.dart';
import 'package:window_manager/window_manager.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await EasyLocalization.ensureInitialized();

  // window_manager 0.7: the window is addressed directly through the native
  // API. `ensureInitialized`/`waitUntilReadyToShow` no longer exist.
  final window = WindowManager.instance.getCurrent();
  if (window != null) {
    window.maximize();
    window.show();
    window.focus();
  }

  // Only show warnings and errors from easy_localization
  EasyLocalization.logger.enableLevels = [
    LevelMessages.warning,
    LevelMessages.error,
  ];

  // Initialize and start Internal Gateway if enabled
  final gatewayManager = InternalGatewayManager();
  await gatewayManager.initialize();
  if (await gatewayManager.isEnabled()) {
    try {
      await gatewayManager.start();
    } catch (_) {
      // Background start failure shouldn't crash the UI
    }
  }

  runApp(
    EasyLocalization(
      supportedLocales: const [Locale('en'), Locale('de')],
      path: 'assets/translations',
      fallbackLocale: const Locale('en'),
      child: const ProviderScope(child: MainApp()),
    ),
  );
}

class MainApp extends ConsumerStatefulWidget {
  const MainApp({super.key});

  /// Whether [MainApp] is mounted as the root host widget.
  /// Standalone widget tests without [MainApp] fall back to showing a dialog.
  static bool isActive = false;

  @override
  ConsumerState<MainApp> createState() => _MainAppState();
}

class _MainAppState extends ConsumerState<MainApp> {
  bool _isAutoConnecting = false;

  @override
  void initState() {
    super.initState();
    MainApp.isActive = true;
  }

  @override
  void dispose() {
    MainApp.isActive = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pendingRestart = ref.watch(pendingRestartProvider);
    final authStatus = ref.watch(connectionStatusProvider);
    final savedTokenAsync = ref.watch(authTokenProvider);
    final gatewayUrlAsync = ref.watch(gatewayUrlProvider);

    final savedToken = savedTokenAsync.value;
    final isInitializing =
        savedTokenAsync.isLoading || gatewayUrlAsync.isLoading;

    // Auto-connect if we have a token but are disconnected or in error state,
    // unless a reset/restore restart is already pending or an attempt is active.
    if (pendingRestart == null &&
        !_isAutoConnecting &&
        !isInitializing &&
        savedToken != null &&
        (authStatus.value == ConnectionStatus.disconnected ||
            authStatus.value == ConnectionStatus.error)) {
      _isAutoConnecting = true;
      Future.microtask(() async {
        try {
          // If it was an error, wait a bit before retrying to avoid spamming
          if (authStatus.value == ConnectionStatus.error) {
            await Future<void>.delayed(const Duration(seconds: 2));
          }
          if (ref.read(pendingRestartProvider) != null) return;

          final client = ref.read(gatewayClientProvider);
          await client.connect();
          if (ref.read(pendingRestartProvider) != null) return;
          if (client.currentStatus != ConnectionStatus.connected) return;
          final success = await client.login(savedToken);
          if (!success && ref.read(pendingRestartProvider) == null) {
            // Auto-login failed (e.g., token was reset) — clear token and show login screen.
            await ref.read(authTokenProvider.notifier).logout();
          }
        } catch (_) {
        } finally {
          _isAutoConnecting = false;
        }
      });
    }

    return MaterialApp(
      title: AppConstants.appName,
      navigatorKey: AppConstants.navigatorKey,
      theme: AppTheme.darkTheme,
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: AppConstants.snackbarKey,
      // easy_localization only contributes the legacy `flutter_localizations`
      // delegates, and material_ui's own fallback (`DefaultMaterialLocalizations`)
      // covers English only. Without the material_ui delegates every widget that
      // needs `MaterialLocalizations` (TextField, dialogs, …) throws for
      // non-English locales such as `de`.
      localizationsDelegates: [
        ...context.localizationDelegates,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: context.supportedLocales,
      locale: context.locale,
      builder: (context, child) {
        return Scaffold(
          body: pendingRestart != null
              ? RestartRequiredScreen(state: pendingRestart)
              : child!,
          resizeToAvoidBottomInset: false, // Inner screens handle this
        );
      },
      home: isInitializing
          ? const LoadingScreen()
          : _buildHome(authStatus, savedToken, ref),
    );
  }

  Widget _buildHome(
    AsyncValue<ConnectionStatus> status,
    String? token,
    WidgetRef ref,
  ) {
    if (token == null) return const AuthScreen();

    // If we have a token, we are trying to auto-connect.
    // Show loading while we are not yet authenticated.
    return status.when(
      data: (s) {
        if (s == ConnectionStatus.authenticated) {
          return const ShellScreen();
        }

        // If we've been trying to connect for a while and failed, show the error with an escape hatch
        if (s == ConnectionStatus.error) {
          return LoadingScreen(
            status: s,
            onAction: () => ref.read(authTokenProvider.notifier).logout(),
            actionLabel: 'auth.back_to_login'.tr(),
          );
        }

        // If we have a token but aren't authenticated yet (e.g. connecting, disconnected),
        // show a loading state instead of flashing the login screen.
        return LoadingScreen(status: s);
      },
      loading: () => const LoadingScreen(),
      error: (e, _) => LoadingScreen(
        error: e.toString(),
        onAction: () => ref.read(authTokenProvider.notifier).logout(),
        actionLabel: 'auth.back_to_login'.tr(),
      ),
    );
  }
}

class RestartRequiredScreen extends StatelessWidget {
  const RestartRequiredScreen({
    super.key,
    required this.state,
    this.onClose,
  });

  final PendingRestartState state;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final showToken =
        !InternalGatewayManager().isRunning &&
        state.token != null &&
        state.token!.isNotEmpty;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 460),
          margin: const EdgeInsets.all(24),
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppConstants.buttonBorderRadius),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    state.isReset
                        ? Icons.restart_alt_rounded
                        : Icons.check_circle_outline_rounded,
                    color: AppColors.primary,
                    size: 24,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      state.title,
                      style: const TextStyle(
                        fontSize: AppConstants.fontSizeHeading,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textMain,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                state.message,
                style: const TextStyle(
                  fontSize: AppConstants.fontSizeBody,
                  color: AppColors.textDim,
                  height: 1.45,
                ),
              ),
              if (showToken) ...[
                const SizedBox(height: 16),
                Text(
                  'settings.maintenance.restore_token_label'.tr(),
                  style: const TextStyle(
                    fontSize: AppConstants.fontSizeSmall,
                    color: AppColors.textDim,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    border: Border.all(color: AppColors.border),
                  ),
                  child: SelectableText(
                    state.token!,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: AppConstants.fontSizeSmall,
                      color: AppColors.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 24),
              AppSaveButton(
                label: state.isReset
                    ? 'settings.maintenance.restart_button'
                    : 'settings.maintenance.close_app_button',
                icon: Icons.power_settings_new_rounded,
                expand: true,
                onPressed: onClose ?? () => exit(0),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class LoadingScreen extends StatelessWidget {
  const LoadingScreen({
    super.key,
    this.status,
    this.error,
    this.onAction,
    this.actionLabel,
    this.message,
    this.showLoader = true,
  });

  final ConnectionStatus? status;
  final String? error;
  final VoidCallback? onAction;
  final String? actionLabel;
  final String? message;
  final bool showLoader;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (showLoader) ...[
              const CircularProgressIndicator(),
              const SizedBox(height: 32),
            ],
            if (message != null)
              Text(
                message!,
                style: const TextStyle(
                  color: AppColors.white,
                  fontSize: AppConstants.fontSizeTitle,
                  fontWeight: FontWeight.bold,
                ),
                textAlign: TextAlign.center,
              ),
            if (status != null && message == null)
              Text(
                '${'common.status'.tr()}: ${status!.name}',
                style: const TextStyle(color: AppColors.textDim),
              ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  error!,
                  style: const TextStyle(color: AppColors.error),
                  textAlign: TextAlign.center,
                ),
              ),
            if (onAction != null) ...[
              const SizedBox(height: 24),
              TextButton(
                onPressed: onAction,
                child: Text(actionLabel ?? 'common.cancel'.tr()),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
