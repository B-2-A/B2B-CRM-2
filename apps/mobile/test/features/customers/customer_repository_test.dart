import 'package:field_crm/features/customers/data/customer_repository.dart';
import 'package:field_crm/features/customers/domain/customer_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';

const _offline = CustomersException(CustomersFailure.network);

void main() {
  late FakeCustomerApi api;
  late InMemoryCustomerCache cache;
  late CustomerRepository repo;

  setUp(() {
    api = FakeCustomerApi();
    cache = InMemoryCustomerCache();
    repo = CustomerRepository(api: api, cache: cache);
  });

  group('list', () {
    test('online: returns the server page and caches the first page', () async {
      final items = [makeCustomer(2), makeCustomer(1)];
      api.onList = (_, _) async => CustomerPage(items: items, nextCursor: 'N');
      final r = await repo.loadPage(const CustomerFilters());
      expect(r.fromCache, isFalse);
      expect(r.nextCursor, 'N');
      expect(cache.pages[const CustomerFilters().cacheKey]!.items.length, 2);
      expect(cache.rows.length, 2);
    });

    test('later pages are upserted but do not replace the first-page entry', () async {
      api.onList = (_, cursor) async => cursor == null
          ? CustomerPage(items: [makeCustomer(3)], nextCursor: 'N')
          : CustomerPage(items: [makeCustomer(2)], nextCursor: null);
      await repo.loadPage(const CustomerFilters());
      await repo.loadPage(const CustomerFilters(), cursor: 'N');
      expect(cache.pages[const CustomerFilters().cacheKey]!.items.length, 1);
      expect(cache.rows.length, 2);
    });

    test('offline: serves the exact cached first page, flagged, without paging', () async {
      api.onList = (_, _) async => CustomerPage(items: [makeCustomer(1)], nextCursor: 'N');
      await repo.loadPage(const CustomerFilters());
      api.onList = (_, _) async => throw _offline;
      final r = await repo.loadPage(const CustomerFilters());
      expect(r.fromCache, isTrue);
      expect(r.items.single.name, 'Customer 1');
      expect(r.nextCursor, isNull);
      expect(r.cachedAt, cache.stamp);
    });

    test('offline with a never-seen filter: falls back to local search', () async {
      api.onList = (_, _) async => CustomerPage(
          items: [makeCustomer(1, name: 'Acme'), makeCustomer(2, name: 'Globex')], nextCursor: null);
      await repo.loadPage(const CustomerFilters());
      api.onList = (_, _) async => throw _offline;
      final r = await repo.loadPage(const CustomerFilters(query: 'glob'));
      expect(r.fromCache, isTrue);
      expect(r.items.map((c) => c.name), ['Globex']);
    });

    test('offline with an empty cache: empty list flagged as cached, not an error', () async {
      api.onList = (_, _) async => throw _offline;
      final r = await repo.loadPage(const CustomerFilters());
      expect(r.items, isEmpty);
      expect(r.fromCache, isTrue);
    });

    test('load-more while offline fails instead of showing cache', () async {
      api.onList = (_, _) async => throw _offline;
      await expectLater(
        repo.loadPage(const CustomerFilters(), cursor: 'N'),
        throwsA(isA<CustomersException>()),
      );
    });

    test('non-network failures are NOT masked by the cache', () async {
      api.onList = (_, _) async => CustomerPage(items: [makeCustomer(1)], nextCursor: null);
      await repo.loadPage(const CustomerFilters());
      for (final kind in [
        CustomersFailure.server,
        CustomersFailure.forbidden,
        CustomersFailure.throttled,
        CustomersFailure.unauthorized,
      ]) {
        api.onList = (_, _) async => throw CustomersException(kind);
        await expectLater(
          repo.loadPage(const CustomerFilters()),
          throwsA(isA<CustomersException>().having((e) => e.kind, 'kind', kind)),
        );
      }
    });

    test('a broken cache never breaks an online read or an offline one', () async {
      cache.failing = true;
      api.onList = (_, _) async => CustomerPage(items: [makeCustomer(1)], nextCursor: null);
      expect((await repo.loadPage(const CustomerFilters())).items.length, 1);
      api.onList = (_, _) async => throw _offline;
      final r = await repo.loadPage(const CustomerFilters());
      expect(r.items, isEmpty);
      expect(r.fromCache, isTrue);
    });
  });

  group('detail', () {
    test('online: returns and caches', () async {
      final c = makeCustomer(1);
      api.onGet = (_) async => c;
      final r = await repo.detail(c.id);
      expect(r.fromCache, isFalse);
      expect(cache.rows[c.id], isNotNull);
    });

    test('offline: serves the cached copy, flagged with its age', () async {
      final c = makeCustomer(1);
      api.onGet = (_) async => c;
      await repo.detail(c.id);
      api.onGet = (_) async => throw _offline;
      final r = await repo.detail(c.id);
      expect(r.fromCache, isTrue);
      expect(r.cachedAt, cache.stamp);
      expect(r.customer.id, c.id);
    });

    test('offline and never cached: the network error surfaces', () async {
      api.onGet = (_) async => throw _offline;
      await expectLater(repo.detail('x'), throwsA(isA<CustomersException>()));
    });

    test('404 removes the stale cached record and is not masked', () async {
      final c = makeCustomer(1);
      api.onGet = (_) async => c;
      await repo.detail(c.id);
      api.onGet = (_) async => throw const CustomersException(CustomersFailure.notFound);
      await expectLater(
        repo.detail(c.id),
        throwsA(isA<CustomersException>().having((e) => e.kind, 'kind', CustomersFailure.notFound)),
      );
      expect(cache.rows.containsKey(c.id), isFalse);
      // ...so going offline afterwards cannot resurrect a customer the server denied
      api.onGet = (_) async => throw _offline;
      await expectLater(repo.detail(c.id), throwsA(isA<CustomersException>()));
    });
  });
}
