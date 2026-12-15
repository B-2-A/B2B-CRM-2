import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../../customers/presentation/customer_labels.dart';
import '../application/crm_providers.dart';
import '../domain/crm_models.dart';
import 'crm_labels.dart';

/// Contacts + activity timeline + quick actions, shown under a customer's details.
class CustomerCrmSections extends ConsumerWidget {
  const CustomerCrmSections({super.key, required this.customerId, required this.archived});
  final String customerId;

  /// The server refuses new records on an archived customer, so do not offer them.
  final bool archived;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final perms = ref.watch(permissionsProvider);
    final cid = Uri.encodeComponent(customerId);
    final canLog = !archived && perms.contains('activities.write');
    final canTask = !archived && perms.contains('tasks.write');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (canLog || canTask)
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (canLog)
                  FilledButton.icon(
                    icon: const Icon(Icons.edit_note),
                    label: Text(l10n.logActivity),
                    onPressed: () => context.push('/customers/$cid/log'),
                  ),
                if (canTask)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.add_task),
                    label: Text(l10n.addTask),
                    onPressed: () => context.push('/tasks/new?customer=$cid'),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        _ContactsSection(customerId: customerId, canWrite: !archived && perms.contains('contacts.write')),
        const SizedBox(height: 16),
        _ActivitySection(customerId: customerId),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(child: Text(text, style: Theme.of(context).textTheme.titleMedium)),
          ?trailing,
        ],
      );
}

class _RetryLine extends StatelessWidget {
  const _RetryLine({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onRetry,
        child: Text(AppLocalizations.of(context).errSectionLoad),
      );
}

class _ContactsSection extends ConsumerWidget {
  const _ContactsSection({required this.customerId, required this.canWrite});
  final String customerId;
  final bool canWrite;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final contacts = ref.watch(contactsProvider(customerId));
    final cid = Uri.encodeComponent(customerId);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(
          l10n.contactsTitle,
          trailing: canWrite
              ? IconButton(
                  tooltip: l10n.addContact,
                  icon: const Icon(Icons.person_add_alt),
                  onPressed: () => context.push('/customers/$cid/contacts/new'),
                )
              : null,
        ),
        contacts.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(12),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (_, _) => _RetryLine(onRetry: () => ref.invalidate(contactsProvider(customerId))),
          data: (list) => list.isEmpty
              ? Padding(
                  padding: const EdgeInsetsDirectional.symmetric(vertical: 8),
                  child: Text(l10n.noContacts),
                )
              : Column(
                  children: [
                    for (final c in list)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        minTileHeight: 56,
                        leading: const Icon(Icons.person_outline),
                        title: Text(c.fullName),
                        subtitle: _contactSubtitle(c),
                        trailing: c.isPrimary
                            ? Text(l10n.primaryBadge, style: Theme.of(context).textTheme.labelMedium)
                            : null,
                        onTap: canWrite
                            ? () => context.push(
                                '/customers/$cid/contacts/${Uri.encodeComponent(c.id)}/edit')
                            : null,
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget? _contactSubtitle(Contact c) {
    final parts = [c.jobTitle, c.phone, c.email].whereType<String>().toList();
    if (parts.isEmpty) return null;
    // Phone/email are LTR data even inside an Arabic page.
    // Align outside the LTR scope so the block still starts on the page's
    // start edge (right in Arabic) while the digits/e-mail read left-to-right.
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Text(parts.join(' • '), maxLines: 2, overflow: TextOverflow.ellipsis),
      ),
    );
  }
}

class _ActivitySection extends ConsumerWidget {
  const _ActivitySection({required this.customerId});
  final String customerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final s = ref.watch(activityListProvider(customerId));
    final ctl = ref.read(activityListProvider(customerId).notifier);

    Widget body;
    if (s.loading && s.items.isEmpty) {
      body = const Padding(
        padding: EdgeInsets.all(12),
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (s.error != null && s.items.isEmpty) {
      body = _RetryLine(onRetry: ctl.refresh);
    } else if (s.items.isEmpty) {
      body = Padding(
        padding: const EdgeInsetsDirectional.symmetric(vertical: 8),
        child: Text(l10n.noActivity),
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final a in s.items) _ActivityTile(activity: a),
          if (s.loadMoreFailed)
            _RetryLine(onRetry: ctl.loadMore)
          else if (s.loadingMore)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (s.nextCursor != null)
            TextButton(onPressed: ctl.loadMore, child: Text(l10n.loadMore)),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [_SectionTitle(l10n.activityTitle), body],
    );
  }
}

class _ActivityTile extends StatelessWidget {
  const _ActivityTile({required this.activity});
  final Activity activity;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(activityTypeIcon(activity.type)),
      title: Text(activity.summary),
      subtitle: Text([
        activityTypeLabel(l10n, activity.type),
        formatWhen(context, activity.occurredAt),
        if (activity.outcome != null) activity.outcome!,
      ].join(' • ')),
      titleTextStyle: theme.textTheme.bodyLarge,
    );
  }
}
