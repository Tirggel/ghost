// Ghost — Riverpod Providers for configured E-Mail accounts.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/gateway.dart';
import '../engine/email/email_models.dart';
import 'gateway_provider.dart';

/// All configured e-mail accounts (IMAP/SMTP), kept in sync with the gateway.
///
/// An empty list means that no mailbox has been set up yet. The UI uses this
/// to decide whether E-Mail surfaces (e.g. the sidebar entry) are offered.
final emailAccountsProvider =
    NotifierProvider<EmailAccountsNotifier, List<EmailAccount>>(() {
  return EmailAccountsNotifier();
});

class EmailAccountsNotifier extends Notifier<List<EmailAccount>> {
  @override
  List<EmailAccount> build() {
    ref.listen(connectionStatusProvider, (prev, next) {
      if (next.value == ConnectionStatus.authenticated) {
        refresh();
      }
    });

    final sub = ref.read(gatewayClientProvider).messages.listen((msg) {
      if (msg['method'] == 'email.accountsChanged') {
        refresh();
      }
    });
    ref.onDispose(() => sub.cancel());

    final status = ref.read(connectionStatusProvider).value;
    if (status == ConnectionStatus.authenticated) {
      Future.microtask(refresh);
    }
    return const [];
  }

  Future<void> refresh() async {
    final client = ref.read(gatewayClientProvider);
    try {
      final result = await client.call('email.listAccounts', {});
      final rawList = result['accounts'] as List<dynamic>? ?? const [];
      final accounts = <EmailAccount>[];
      for (final raw in rawList.whereType<Map<String, dynamic>>()) {
        try {
          accounts.add(EmailAccount.fromJson(raw));
        } catch (_) {
          // Skip malformed entries instead of dropping all valid accounts.
        }
      }
      state = accounts;
    } catch (_) {
      // Gateway unavailable — keep the last known state.
    }
  }
}

/// `true` as soon as at least one e-mail account is configured.
final hasEmailAccountsProvider = Provider<bool>((ref) {
  return ref.watch(
    emailAccountsProvider.select((accounts) => accounts.isNotEmpty),
  );
});
