import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/application/auth_controller.dart';
import '../data/customer_api.dart';
import '../data/customer_cache.dart';
import '../data/customer_repository.dart';
import '../domain/customer_models.dart';

final customerCacheProvider = Provider<CustomerCache>(
  (ref) => throw UnimplementedError('customerCacheProvider not overridden'),
);

final customerApiProvider = Provider<CustomerApi>(
  (ref) => DioCustomerApi(ref.watch(dioProvider)),
);

final customerRepositoryProvider = Provider<CustomerRepository>(
  (ref) => CustomerRepository(
    api: ref.watch(customerApiProvider),
    cache: ref.watch(customerCacheProvider),
  ),
);

/// Current search text + filters. Changing it reloads the list from page 1.
class CustomerFiltersController extends Notifier<CustomerFilters> {
  @override
  CustomerFilters build() {
    ref.watch(sessionKeyProvider); // a new user starts with no search/filters
    return const CustomerFilters();
  }

  void setQuery(String q) {
    if (q == state.query) return;
    state = state.copyWith(query: q);
  }

  void setStatus(String? status) => state =
      status == null ? state.copyWith(clearStatus: true) : state.copyWith(status: status);

  void apply({String? category, String? city, String? tag, bool? includeArchived}) =>
      state = state.copyWith(
        category: category,
        city: city,
        tag: tag,
        includeArchived: includeArchived,
      );

  /// Clears filters but keeps the search text.
  void clearFilters() => state = CustomerFilters(query: state.query);

  void clearAll() => state = const CustomerFilters();
}

final customerFiltersProvider =
    NotifierProvider<CustomerFiltersController, CustomerFilters>(
  CustomerFiltersController.new,
);

@immutable
class CustomerListState {
  const CustomerListState({
    this.items = const [],
    this.nextCursor,
    this.loading = true,
    this.loadingMore = false,
    this.error,
    this.loadMoreFailed = false,
    this.fromCache = false,
    this.cachedAt,
  });

  final List<Customer> items;
  final String? nextCursor;

  /// First load or pull-to-refresh in progress.
  final bool loading;
  final bool loadingMore;

  /// Failure of the first load / refresh (items may still show underneath).
  final CustomersFailure? error;
  final bool loadMoreFailed;
  final bool fromCache;
  final DateTime? cachedAt;

  bool get hasMore => nextCursor != null;

  CustomerListState copyWith({
    List<Customer>? items,
    String? nextCursor,
    bool clearCursor = false,
    bool? loading,
    bool? loadingMore,
    CustomersFailure? error,
    bool clearError = false,
    bool? loadMoreFailed,
    bool? fromCache,
    DateTime? cachedAt,
    bool clearCachedAt = false,
  }) {
    return CustomerListState(
      items: items ?? this.items,
      nextCursor: clearCursor ? null : (nextCursor ?? this.nextCursor),
      loading: loading ?? this.loading,
      loadingMore: loadingMore ?? this.loadingMore,
      error: clearError ? null : (error ?? this.error),
      loadMoreFailed: loadMoreFailed ?? this.loadMoreFailed,
      fromCache: fromCache ?? this.fromCache,
      cachedAt: clearCachedAt ? null : (cachedAt ?? this.cachedAt),
    );
  }
}

/// The paginated customer list for the current filters.
///
/// `build()` re-runs whenever the filters change, which resets the state and
/// starts a new load. A generation counter makes sure a slow response for old
/// filters can never overwrite the list for the new ones.
class CustomerListController extends Notifier<CustomerListState> {
  int _generation = 0;

  @override
  CustomerListState build() {
    final filters = ref.watch(customerFiltersProvider);
    final session = ref.watch(sessionKeyProvider);
    final gen = ++_generation; // also invalidates any request still in flight
    // Signed out: hold an empty state and do NOT call the API (it would 401).
    // The previous user's items are dropped by this rebuild.
    if (session == null) return const CustomerListState(loading: false);
    Future.microtask(() => _loadFirst(filters, gen));
    return const CustomerListState();
  }

  CustomerFilters get _filters => ref.read(customerFiltersProvider);

  /// Pull-to-refresh / retry: keeps the current items visible while loading.
  Future<void> refresh() async {
    final gen = ++_generation;
    state = state.copyWith(loading: true, clearError: true, loadMoreFailed: false);
    await _loadFirst(_filters, gen);
  }

  Future<void> _loadFirst(CustomerFilters filters, int gen) async {
    try {
      final r = await ref.read(customerRepositoryProvider).loadPage(filters);
      if (gen != _generation) return; // filters changed meanwhile
      state = CustomerListState(
        items: r.items,
        nextCursor: r.nextCursor,
        loading: false,
        fromCache: r.fromCache,
        cachedAt: r.cachedAt,
      );
    } on CustomersException catch (e) {
      if (gen != _generation) return;
      state = state.copyWith(loading: false, error: e.kind);
    }
  }

  Future<void> loadMore() async {
    final cursor = state.nextCursor;
    if (cursor == null || state.loading || state.loadingMore) return;
    final gen = _generation;
    state = state.copyWith(loadingMore: true, loadMoreFailed: false);
    try {
      final r = await ref.read(customerRepositoryProvider).loadPage(_filters, cursor: cursor);
      if (gen != _generation) return;
      final seen = state.items.map((c) => c.id).toSet();
      state = state.copyWith(
        items: [...state.items, ...r.items.where((c) => !seen.contains(c.id))],
        nextCursor: r.nextCursor,
        clearCursor: r.nextCursor == null,
        loadingMore: false,
      );
    } on CustomersException {
      if (gen != _generation) return;
      state = state.copyWith(loadingMore: false, loadMoreFailed: true);
    }
  }
}

final customerListProvider =
    NotifierProvider<CustomerListController, CustomerListState>(
  CustomerListController.new,
);

/// One customer. Failures are exposed as errors; automatic retry is disabled
/// so the screen's own Retry button is the only retry.
final customerDetailProvider =
    FutureProvider.autoDispose.family<CustomerDetailResult, String>(
  (ref, id) {
    ref.watch(sessionKeyProvider);
    return ref.watch(customerRepositoryProvider).detail(id);
  },
  retry: (_, _) => null,
);
