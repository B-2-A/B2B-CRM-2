import '../domain/customer_models.dart';
import 'customer_api.dart';
import 'customer_cache.dart';

/// Online-first reads with an offline fallback.
///
///  * Online: always the server's answer, which is also written to the cache.
///  * Offline (network failure only): the cached copy, flagged `fromCache`.
///  * Any other failure (404, 403, 5xx, 429) is NOT masked by the cache; in
///    particular a 404 removes the stale cached record, because the customer
///    was deleted or is no longer visible to this user.
class CustomerRepository {
  CustomerRepository({required this._api, required this._cache});

  final CustomerApi _api;
  final CustomerCache _cache;

  Future<CustomerListResult> loadPage(CustomerFilters filters, {String? cursor}) async {
    try {
      final page = await _api.list(filters, cursor: cursor);
      if (cursor == null) {
        await _safe(() => _cache.saveFirstPage(filters.cacheKey, page.items, page.nextCursor));
      } else {
        await _safe(() => _cache.upsert(page.items));
      }
      return CustomerListResult(items: page.items, nextCursor: page.nextCursor);
    } on CustomersException catch (e) {
      // Only the first page can be served offline; "load more" just fails.
      if (e.kind != CustomersFailure.network || cursor != null) rethrow;
      final exact = await _safeRead(() => _cache.readFirstPage(filters.cacheKey));
      if (exact != null) {
        return CustomerListResult(
          items: exact.items,
          nextCursor: null, // no paging while offline
          fromCache: true,
          cachedAt: exact.fetchedAt,
        );
      }
      final local = await _safeRead(() => _cache.searchLocal(filters));
      return CustomerListResult(
        items: local?.items ?? const [],
        nextCursor: null,
        fromCache: true,
        cachedAt: local?.fetchedAt,
      );
    }
  }

  Future<CustomerDetailResult> detail(String id) async {
    try {
      final customer = await _api.get(id);
      await _safe(() => _cache.upsert([customer]));
      return CustomerDetailResult(customer: customer);
    } on CustomersException catch (e) {
      if (e.kind == CustomersFailure.notFound) {
        await _safe(() => _cache.remove(id));
        rethrow;
      }
      if (e.kind != CustomersFailure.network) rethrow;
      final cached = await _safeRead(() => _cache.read(id));
      if (cached == null) rethrow;
      return CustomerDetailResult(
        customer: cached.customer,
        fromCache: true,
        cachedAt: cached.fetchedAt,
      );
    }
  }

  Future<void> _safe(Future<void> Function() op) async {
    try {
      await op();
    } catch (_) {
      // The cache is an optimisation. A failure must never break an online read.
    }
  }

  Future<T?> _safeRead<T>(Future<T?> Function() op) async {
    try {
      return await op();
    } catch (_) {
      return null;
    }
  }
}
