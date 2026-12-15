import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../../customers/domain/customer_models.dart';
import '../../customers/presentation/customer_labels.dart';
import '../application/outbox_controller.dart';
import '../domain/outbox_models.dart';

String outboxKindLabel(AppLocalizations l10n, OutboxKind k) => switch (k) {
      OutboxKind.contact => l10n.outboxKindContact,
      OutboxKind.activity => l10n.outboxKindActivity,
      OutboxKind.task => l10n.outboxKindTask,
    };

IconData outboxKindIcon(OutboxKind k) => switch (k) {
      OutboxKind.contact => Icons.person_add_alt,
      OutboxKind.activity => Icons.edit_note,
      OutboxKind.task => Icons.add_task,
    };

/// Everything saved on this device that has not reached the server yet.
class OutboxScreen extends ConsumerWidget {
  const OutboxScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(outboxProvider);
    final ctl = ref.read(outboxProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.outboxTitle),
        actions: [
          if (state.pending > 0)
            IconButton(
              tooltip: l10n.outboxSyncNow,
              icon: state.flushing
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.sync),
              onPressed: state.flushing ? null : () => ctl.flush(force: true),
            ),
        ],
      ),
      body: SafeArea(
        child: state.items.isEmpty
            ? Center(child: Padding(padding: const EdgeInsetsDirectional.all(24), child: Text(l10n.outboxEmpty)))
            : ListView(
                padding: const EdgeInsetsDirectional.all(8),
                children: [
                  for (final item in state.items) _OutboxTile(item: item),
                ],
              ),
      ),
    );
  }
}

class _OutboxTile extends ConsumerWidget {
  const _OutboxTile({required this.item});
  final OutboxItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final ctl = ref.read(outboxProvider.notifier);
    final failed = item.status == OutboxStatus.failed;
    final reason = item.lastError == null
        ? null
        : CustomersFailure.values.where((f) => f.name == item.lastError).firstOrNull;
    final scheme = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsetsDirectional.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Wraps instead of overflowing when the user has a large text size.
            Wrap(
              spacing: 8,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(outboxKindIcon(item.kind)),
                Text(outboxKindLabel(l10n, item.kind), style: Theme.of(context).textTheme.titleSmall),
                Text(
                  failed ? l10n.outboxStatusFailed : l10n.outboxStatusPending,
                  style: TextStyle(color: failed ? scheme.error : scheme.onSurfaceVariant),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            Text(formatWhen(context, item.createdAt), style: Theme.of(context).textTheme.bodySmall),
            if (failed && reason != null) ...[
              const SizedBox(height: 4),
              Text(saveFailureMessage(l10n, reason), style: TextStyle(color: scheme.error)),
            ] else if (reason != null) ...[
              const SizedBox(height: 4),
              Text(l10n.outboxWillRetry, style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                if (failed)
                  OutlinedButton(onPressed: () => ctl.retry(item.id), child: Text(l10n.retry)),
                TextButton(
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        content: Text(l10n.outboxDiscardConfirm),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
                          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.outboxDiscard)),
                        ],
                      ),
                    );
                    if (ok == true) await ctl.discard(item.id);
                  },
                  child: Text(l10n.outboxDiscard),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
