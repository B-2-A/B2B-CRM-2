import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../../outbox/application/outbox_controller.dart';
import '../application/customer_providers.dart';
import '../domain/customer_models.dart';
import 'customer_labels.dart';
import 'filters_sheet.dart';

class CustomersScreen extends ConsumerStatefulWidget {
  const CustomersScreen({super.key});

  @override
  ConsumerState<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends ConsumerState<CustomersScreen> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_maybeLoadMore);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onSearchChanged(String text) {
    setState(() {}); // shows/hides the clear button
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      ref.read(customerFiltersProvider.notifier).setQuery(text.trim());
    });
  }

  void _clearSearch() {
    _debounce?.cancel();
    _search.clear();
    setState(() {});
    ref.read(customerFiltersProvider.notifier).setQuery('');
  }

  /// Loads the next page when the user nears the end, and also when the
  /// loaded rows are too few to fill the screen (so there is nothing to scroll).
  void _maybeLoadMore() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 320) {
      ref.read(customerListProvider.notifier).loadMore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final list = ref.watch(customerListProvider);
    final filters = ref.watch(customerFiltersProvider);

    // After every list change, check whether the screen still needs more rows.
    ref.listen(customerListProvider, (_, next) {
      if (next.hasMore && !next.loading && !next.loadingMore && !next.loadMoreFailed) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _maybeLoadMore());
      }
    });

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.customersTitle),
        actions: [
          if (ref.watch(outboxProvider.select((s) => s.items.length)) > 0)
            IconButton(
              tooltip: l10n.outboxTitle,
              icon: Badge.count(
                count: ref.watch(outboxProvider.select((s) => s.items.length)),
                child: const Icon(Icons.cloud_upload_outlined),
              ),
              onPressed: () => context.push('/outbox'),
            ),
          IconButton(
            tooltip: l10n.tasksTitle,
            icon: const Icon(Icons.checklist),
            onPressed: () => context.push('/tasks'),
          ),
          IconButton(
            tooltip: l10n.settings,
            icon: const Icon(Icons.settings),
            onPressed: () => context.push('/settings'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      onChanged: _onSearchChanged,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: l10n.searchHint,
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: _search.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: l10n.clearSearch,
                                icon: const Icon(Icons.clear),
                                onPressed: _clearSearch,
                              ),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Always visible (a trailing chip in the scrolling row below
                  // would be off-screen on narrow phones).
                  IconButton.filledTonal(
                    tooltip: l10n.filters,
                    icon: Icon(filters.hasFilters ? Icons.filter_alt : Icons.filter_alt_outlined),
                    onPressed: () => showFiltersSheet(context),
                  ),
                ],
              ),
            ),
            _StatusRow(filters: filters),
            if (list.fromCache)
              InfoBanner(
                text: list.cachedAt == null
                    ? l10n.offlineListNoticeNoTime
                    : l10n.offlineListNotice(formatWhen(context, list.cachedAt!)),
              ),
            if (list.error != null && list.items.isNotEmpty)
              InfoBanner(text: l10n.refreshFailedBanner, isError: true),
            Expanded(child: _body(context, l10n, list, filters)),
          ],
        ),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    AppLocalizations l10n,
    CustomerListState list,
    CustomerFilters filters,
  ) {
    if (list.loading && list.items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (list.error != null && list.items.isEmpty) {
      return _Message(
        icon: Icons.cloud_off,
        title: customersFailureMessage(l10n, list.error!),
        action: FilledButton(
          onPressed: () => ref.read(customerListProvider.notifier).refresh(),
          child: Text(l10n.retry),
        ),
      );
    }
    if (list.items.isEmpty) {
      if (list.fromCache) {
        return _Message(
          icon: Icons.cloud_off,
          title: l10n.noResultsTitle,
          body: l10n.offlineEmptyBody,
          action: OutlinedButton(
            onPressed: () => ref.read(customerListProvider.notifier).refresh(),
            child: Text(l10n.retry),
          ),
        );
      }
      final filtered = !filters.isEmpty;
      return _Message(
        icon: filtered ? Icons.search_off : Icons.people_outline,
        title: filtered ? l10n.noResultsTitle : l10n.noCustomersTitle,
        body: filtered ? l10n.noResultsBody : l10n.noCustomersBody,
        action: filtered
            ? OutlinedButton(
                onPressed: () {
                  _search.clear();
                  ref.read(customerFiltersProvider.notifier).clearAll();
                },
                child: Text(l10n.clearFilters),
              )
            : null,
      );
    }

    final showFooter = list.loadingMore || list.loadMoreFailed;
    return RefreshIndicator(
      onRefresh: () => ref.read(customerListProvider.notifier).refresh(),
      child: ListView.separated(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: list.items.length + (showFooter ? 1 : 0),
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, i) {
          if (i >= list.items.length) {
            return list.loadMoreFailed
                ? TextButton(
                    onPressed: () => ref.read(customerListProvider.notifier).loadMore(),
                    child: Text(l10n.loadMoreFailed),
                  )
                : const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  );
          }
          return _CustomerTile(customer: list.items[i]);
        },
      ),
    );
  }
}

class _StatusRow extends ConsumerWidget {
  const _StatusRow({required this.filters});
  final CustomerFilters filters;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final notifier = ref.read(customerFiltersProvider.notifier);
    Widget chip(String label, String? value) => Padding(
          padding: const EdgeInsetsDirectional.only(end: 8),
          child: ChoiceChip(
            label: Text(label),
            selected: filters.status == value,
            onSelected: (_) => notifier.setStatus(value),
          ),
        );

    return SizedBox(
      height: 56,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
        children: [
          chip(l10n.statusAll, null),
          chip(l10n.statusLead, 'lead'),
          chip(l10n.statusActive, 'active'),
          chip(l10n.statusInactive, 'inactive'),
        ],
      ),
    );
  }
}

class _CustomerTile extends StatelessWidget {
  const _CustomerTile({required this.customer});
  final Customer customer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final sub = [customer.city, customer.category].whereType<String>().join(' • ');
    return ListTile(
      minTileHeight: 72,
      title: Text(customer.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: sub.isEmpty ? null : Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          StatusChip(status: customer.status),
          if (customer.isArchived) ...[
            const SizedBox(height: 4),
            Text(l10n.archivedBadge, style: Theme.of(context).textTheme.labelSmall),
          ],
        ],
      ),
      onTap: () => context.push('/customers/${Uri.encodeComponent(customer.id)}'),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.title, this.body, this.action});
  final IconData icon;
  final String title;
  final String? body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsetsDirectional.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: theme.colorScheme.outline),
            const SizedBox(height: 12),
            Text(title, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
            if (body != null) ...[
              const SizedBox(height: 8),
              Text(body!, textAlign: TextAlign.center),
            ],
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}
