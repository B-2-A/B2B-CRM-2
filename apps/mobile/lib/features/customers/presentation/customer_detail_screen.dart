import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../../crm/presentation/customer_sections.dart';
import '../application/customer_providers.dart';
import '../domain/customer_models.dart';
import 'customer_labels.dart';

class CustomerDetailScreen extends ConsumerWidget {
  const CustomerDetailScreen({super.key, required this.customerId});
  final String customerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final detail = ref.watch(customerDetailProvider(customerId));

    return Scaffold(
      appBar: AppBar(title: Text(l10n.customerDetailsTitle)),
      body: SafeArea(
        child: detail.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) {
            final kind = error is CustomersException ? error.kind : CustomersFailure.server;
            return Center(
              child: Padding(
                padding: const EdgeInsetsDirectional.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      customersFailureMessage(l10n, kind),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 16),
                    if (kind == CustomersFailure.notFound)
                      OutlinedButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        child: Text(l10n.backToList),
                      )
                    else
                      FilledButton(
                        onPressed: () => ref.invalidate(customerDetailProvider(customerId)),
                        child: Text(l10n.retry),
                      ),
                  ],
                ),
              ),
            );
          },
          data: (result) => RefreshIndicator(
            onRefresh: () => ref.refresh(customerDetailProvider(customerId).future),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                if (result.fromCache)
                  InfoBanner(
                    text: result.cachedAt == null
                        ? l10n.offlineListNoticeNoTime
                        : l10n.offlineDetailNotice(formatWhen(context, result.cachedAt!)),
                  ),
                Padding(
                  padding: const EdgeInsetsDirectional.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Details(customer: result.customer),
                      const Divider(height: 32),
                      CustomerCrmSections(
                        customerId: result.customer.id,
                        archived: result.customer.isArchived,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Details extends StatelessWidget {
  const _Details({required this.customer});
  final Customer customer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = customer;
    final theme = Theme.of(context);
    final address =
        [c.addressLine, c.city, c.country].whereType<String>().join(', ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(c.name, style: theme.textTheme.headlineSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusChip(status: c.status),
            if (c.isArchived) Text(l10n.archivedBadge, style: theme.textTheme.labelLarge),
          ],
        ),
        const SizedBox(height: 16),
        _Field(label: l10n.fieldPhone, value: c.phone, ltr: true),
        _Field(label: l10n.email, value: c.email, ltr: true),
        _Field(label: l10n.fieldWebsite, value: c.website, ltr: true),
        _Field(label: l10n.fieldAddress, value: address.isEmpty ? null : address),
        _Field(label: l10n.category, value: c.category),
        _Field(label: l10n.fieldSource, value: c.source),
        if (c.tags.isNotEmpty)
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.fieldTags, style: theme.textTheme.labelLarge),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [for (final t in c.tags) Chip(label: Text(t))],
                ),
              ],
            ),
          ),
        _Field(label: l10n.fieldNotes, value: c.notes),
        _Field(
          label: l10n.fieldCreated,
          value: c.createdAt == null ? null : formatWhen(context, c.createdAt!),
        ),
        _Field(
          label: l10n.fieldUpdated,
          value: c.updatedAt == null ? null : formatWhen(context, c.updatedAt!),
        ),
      ],
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({required this.label, required this.value, this.ltr = false});
  final String label;
  final String? value;

  /// Phone numbers, emails and URLs stay left-to-right even in Arabic.
  final bool ltr;

  @override
  Widget build(BuildContext context) {
    final v = value;
    if (v == null || v.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    Widget text = SelectableText(v, style: theme.textTheme.bodyLarge);
    if (ltr) {
      text = Directionality(textDirection: TextDirection.ltr, child: text);
    }
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelLarge),
          const SizedBox(height: 2),
          Align(alignment: AlignmentDirectional.centerStart, child: text),
        ],
      ),
    );
  }
}
