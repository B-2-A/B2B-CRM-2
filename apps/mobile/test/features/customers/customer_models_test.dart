import 'package:field_crm/features/customers/domain/customer_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Customer.fromJson', () {
    test('parses a full server record (snake_case)', () {
      final c = Customer.fromJson({
        'id': 'a',
        'name': 'Acme',
        'status': 'lead',
        'version': 3,
        'owner_membership_id': 'm1',
        'created_at': '2026-01-02T03:04:05.000Z',
        'archived_at': null,
        'phone': '+971 4 123',
        'email': 'a@acme.test',
        'address_line': '1 Main St',
        'city': 'Dubai',
        'latitude': 25.2,
        'longitude': 55.3,
        'tags': ['vip', 'retail'],
      });
      expect(c.name, 'Acme');
      expect(c.version, 3);
      expect(c.addressLine, '1 Main St');
      expect(c.latitude, 25.2);
      expect(c.tags, ['vip', 'retail']);
      expect(c.isArchived, isFalse);
      expect(c.createdAt, DateTime.utc(2026, 1, 2, 3, 4, 5));
    });

    test('tolerates missing/odd optional fields but not a missing id or name', () {
      final c = Customer.fromJson({'id': 'a', 'name': 'X', 'tags': 5, 'version': 'x', 'latitude': 'n'});
      expect(c.tags, isEmpty);
      expect(c.version, 1);
      expect(c.latitude, isNull);
      expect(c.status, 'active');
      expect(() => Customer.fromJson({'name': 'X'}), throwsFormatException);
      expect(() => Customer.fromJson({'id': 'a'}), throwsFormatException);
      expect(() => Customer.fromJson('nope'), throwsFormatException);
      expect(() => Customer.fromJson(null), throwsFormatException);
    });

    test('toJson round-trips', () {
      final c = Customer.fromJson({
        'id': 'a', 'name': 'Acme', 'status': 'active', 'version': 2,
        'created_at': '2026-01-02T03:04:05.000Z', 'tags': ['x'], 'city': 'Dubai',
      });
      final again = Customer.fromJson(c.toJson());
      expect(again.toJson(), c.toJson());
    });
  });

  group('CustomerPage.fromJson', () {
    test('reads items and cursor; empty cursor means no more', () {
      final p = CustomerPage.fromJson({
        'items': [{'id': 'a', 'name': 'A'}],
        'next_cursor': 'abc',
      });
      expect(p.items.single.id, 'a');
      expect(p.nextCursor, 'abc');
      expect(CustomerPage.fromJson({'items': [], 'next_cursor': null}).nextCursor, isNull);
    });

    test('a malformed page is rejected', () {
      expect(() => CustomerPage.fromJson({'items': 'x'}), throwsFormatException);
      expect(() => CustomerPage.fromJson({'items': [{'id': 1}]}), throwsFormatException);
    });
  });

  group('CustomerFilters', () {
    test('toQuery only contains what is set, trimmed, tag lower-cased', () {
      expect(const CustomerFilters().toQuery(), isEmpty);
      final q = const CustomerFilters(
        query: '  acme ',
        status: 'lead',
        category: ' Retail ',
        city: 'Dubai',
        tag: ' VIP ',
        includeArchived: true,
      ).toQuery();
      expect(q, {
        'q': 'acme',
        'status': 'lead',
        'category': 'Retail',
        'city': 'Dubai',
        'tag': 'vip',
        'include_archived': 'true',
      });
    });

    test('whitespace-only values are treated as unset', () {
      expect(const CustomerFilters(query: '   ', category: ' ').toQuery(), isEmpty);
    });

    test('equal filters share a cache key regardless of construction', () {
      expect(const CustomerFilters(query: 'a', status: 'lead').cacheKey,
          const CustomerFilters(status: 'lead', query: 'a').cacheKey);
      expect(const CustomerFilters(query: 'a'), const CustomerFilters(query: 'a '));
      expect(const CustomerFilters(query: 'a').cacheKey,
          isNot(const CustomerFilters(query: 'b').cacheKey));
    });

    test('copyWith can clear the status; hasFilters ignores the search text', () {
      final f = const CustomerFilters(query: 'x', status: 'lead').copyWith(clearStatus: true);
      expect(f.status, isNull);
      expect(f.hasFilters, isFalse);
      expect(f.isEmpty, isFalse);
      expect(const CustomerFilters(includeArchived: true).hasFilters, isTrue);
    });
  });
}
