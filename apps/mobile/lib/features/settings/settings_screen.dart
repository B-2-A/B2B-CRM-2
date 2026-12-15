import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/widgets/language_switcher.dart';
import '../../l10n/app_localizations.dart';
import '../auth/application/auth_controller.dart';
import '../outbox/application/outbox_controller.dart';

/// Role keys of the three built-in roles, translated; an unknown (custom) role
/// shows its key.
String _roleName(AppLocalizations l10n, String key) => switch (key) {
      'admin' => l10n.roleAdmin,
      'manager' => l10n.roleManager,
      'rep' => l10n.roleRep,
      _ => key,
    };

/// Account, language and server status. Reached from the customers screen.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final health = ref.watch(apiHealthProvider);
    final auth = ref.watch(authControllerProvider);
    final mode = kReleaseMode ? 'release' : (kDebugMode ? 'debug' : 'profile');

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settings)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 24),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsetsDirectional.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (auth is AuthSignedIn) ...[
                      Text(l10n.roleLabel(_roleName(l10n, auth.user.role)),
                          style: Theme.of(context).textTheme.titleMedium),
                      if (!auth.verified) ...[
                        const SizedBox(height: 8),
                        Text(l10n.offlineAccountNotice),
                      ],
                      const SizedBox(height: 12),
                    ],
                    OutlinedButton(
                      onPressed: () async {
                        // Unsent work is deleted by an explicit sign-out, so
                        // the user must agree first.
                        final unsent = ref.read(outboxProvider).items.length;
                        if (unsent > 0) {
                          final ok = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              content: Text(l10n.outboxSignOutWarning(unsent)),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: Text(l10n.cancel),
                                ),
                                FilledButton(
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: Text(l10n.outboxSignOutAnyway),
                                ),
                              ],
                            ),
                          );
                          if (ok != true) return;
                        }
                        await ref.read(authControllerProvider.notifier).signOut();
                      },
                      child: Text(l10n.signOut),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsetsDirectional.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.language,
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 12),
                    const LanguageSwitcher(),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsetsDirectional.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.apiStatusTitle,
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    health.when(
                      loading: () => Text(l10n.apiChecking),
                      error: (_, _) => Text(l10n.apiUnreachable),
                      data: (ok) =>
                          Text(ok ? l10n.apiReachable : l10n.apiUnreachable),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: () => ref.invalidate(apiHealthProvider),
                      child: Text(l10n.retry),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(l10n.buildLabel(mode),
                style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
