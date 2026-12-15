import 'package:field_crm/features/customers/data/customer_cache.dart';
import 'package:field_crm/features/customers/domain/customer_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../support/fakes.dart';

/// Runs the REAL SQLite cache implementation (via the FFI engine, in memory).
void main() {
  sqfliteFfiInit();
  late SqliteCustomerCache cache;
  var clock = DateTime.utc(2026, 6, 1, 10);

  setUp(() async {
    databaseFactory = databaseFactoryFfi;
    clock = DateTime.utc(2026, 6, 1, 10);
    final db = await SqliteCustomerCache.openAt(inMemoryDatabasePath);
    addTearDown(db.close);
    cache = SqliteCustomerCache(open: () async => db, now: () => clock);
  });

  test('first page round-trips in server order with its cursor and timestamp', () async {
    final items = [makeCustomer(3, city: 'Dubai', tags: ['vip']), makeCustomer(2), makeCustomer(1)];
    await cache.saveFirstPage('k', items, 'NEXT');
    final p = (await cache.readFirstPage('k'))!;
    expect(p.items.map((c) => c.id), items.map((c) => c.id));
    expect(p.items.first.tags, ['vip']);
    expect(p.items.first.city, 'Dubai');
    expect(p.nextCursor, 'NEXT');
    expect(p.fetchedAt, clock);
    expect(await cache.readFirstPage('other'), isNull);
  });

  test('upsert replaces by id; read/remove work', () async {
    final a = makeCustomer(1, name: 'Old');
    await cache.upsert([a]);
    await cache.upsert([makeCustomer(1, name: 'New')]);
    expect((await cache.read(a.id))!.customer.name, 'New');
    await cache.remove(a.id);
    expect(await cache.read(a.id), isNull);
  });

  test('a corrupt row is skipped, not fatal', () async {
    final db = await SqliteCustomerCache.openAt(inMemoryDatabasePath);
    addTearDown(db.close);
    final c = SqliteCustomerCache(open: () async => db);
    await c.saveFirstPage('k', [makeCustomer(1), makeCustomer(2)], null);
    await db.update('customers', {'json': '{not json'},
        where: 'id = ?', whereArgs: [makeCustomer(1).id]);
    final p = (await c.readFirstPage('k'))!;
    expect(p.items.map((x) => x.id), [makeCustomer(2).id]);
    expect((await c.searchLocal(const CustomerFilters())).items.length, 1);
  });

  test('keeps only the most recent 20 filter combinations', () async {
    for (var i = 0; i < 25; i++) {
      clock = clock.add(const Duration(minutes: 1));
      await cache.saveFirstPage('key$i', [makeCustomer(1)], null);
    }
    expect(await cache.readFirstPage('key0'), isNull);
    expect(await cache.readFirstPage('key4'), isNull);
    expect(await cache.readFirstPage('key5'), isNotNull);
    expect(await cache.readFirstPage('key24'), isNotNull);
  });

  group('searchLocal', () {
    setUp(() async {
      await cache.upsert([
        makeCustomer(1, name: 'Acme Trading', city: 'Dubai', category: 'Retail', tags: ['vip']),
        makeCustomer(2, name: 'Globex', city: 'Abu Dhabi', category: 'Wholesale', status: 'lead'),
        makeCustomer(3, name: 'Initech', city: 'dubai', status: 'inactive'),
        makeCustomer(4, name: 'Old Co', archivedAt: DateTime.utc(2026, 1, 1)),
      ]);
    });

    List<String> names(CachedPage p) => p.items.map((c) => c.name).toList();

    test('no filter: newest first, archived hidden', () async {
      expect(names(await cache.searchLocal(const CustomerFilters())),
          ['Initech', 'Globex', 'Acme Trading']);
    });

    test('include archived', () async {
      expect(names(await cache.searchLocal(const CustomerFilters(includeArchived: true))).first,
          'Old Co');
    });

    test('text search is case-insensitive over name/city', () async {
      expect(names(await cache.searchLocal(const CustomerFilters(query: 'ACME'))), ['Acme Trading']);
      expect(names(await cache.searchLocal(const CustomerFilters(query: 'abu'))), ['Globex']);
    });

    test('status, category, city (case-insensitive exact) and tag', () async {
      expect(names(await cache.searchLocal(const CustomerFilters(status: 'lead'))), ['Globex']);
      expect(names(await cache.searchLocal(const CustomerFilters(category: 'retail'))),
          ['Acme Trading']);
      expect(names(await cache.searchLocal(const CustomerFilters(city: 'DUBAI'))),
          ['Initech', 'Acme Trading']);
      expect(names(await cache.searchLocal(const CustomerFilters(tag: 'VIP'))), ['Acme Trading']);
    });

    test('filters combine; no match is an empty page', () async {
      expect((await cache.searchLocal(const CustomerFilters(city: 'dubai', status: 'lead'))).items,
          isEmpty);
    });
  });

  test('clear removes every customer and every list page', () async {
    await cache.saveFirstPage('k', [makeCustomer(1), makeCustomer(2)], 'N');
    await cache.clear();
    expect(await cache.readFirstPage('k'), isNull);
    expect(await cache.read(makeCustomer(1).id), isNull);
    expect((await cache.searchLocal(const CustomerFilters(includeArchived: true))).items, isEmpty);
  });
}
