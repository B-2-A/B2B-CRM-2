import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../domain/customer_models.dart';

class CachedPage {
  const CachedPage({required this.items, required this.nextCursor, required this.fetchedAt});
  final List<Customer> items;
  final String? nextCursor;
  final DateTime? fetchedAt;
}

class CachedCustomer {
  const CachedCustomer({required this.customer, required this.fetchedAt});
  final Customer customer;
  final DateTime fetchedAt;
}

/// Offline read cache. Best-effort by design: the server is always the source
/// of truth, and callers treat any cache failure as "no cache".
abstract interface class CustomerCache {
  /// Remembers the first page shown for a filter combination.
  Future<void> saveFirstPage(String key, List<Customer> items, String? nextCursor);
  Future<CachedPage?> readFirstPage(String key);
  Future<void> upsert(List<Customer> customers);
  Future<CachedCustomer?> read(String id);
  Future<void> remove(String id);

  /// Offline search over everything cached, applying the same filters.
  Future<CachedPage> searchLocal(CustomerFilters filters);

  /// Removes ALL cached customer data (called on sign-out / session expiry).
  Future<void> clear();
}

/// SQLite implementation (Android: the app's private storage, excluded from
/// backups). Stores the server's JSON verbatim per customer. NOT encrypted at
/// rest: a documented Phase 3 gap (see the plan / ADR 0005).
class SqliteCustomerCache implements CustomerCache {
  SqliteCustomerCache({
    Future<Database> Function()? open,
    DateTime Function()? now,
  })  : _open = open ?? _defaultOpen,
        _now = now ?? DateTime.now;

  static const _maxListKeys = 20;

  final Future<Database> Function() _open;
  final DateTime Function() _now;
  Database? _db;

  static Future<Database> _defaultOpen() async {
    final dir = await getDatabasesPath();
    return _openAt('$dir/crm_cache.db');
  }

  /// Opens (creating if needed) the cache schema at [path]. Exposed for tests.
  static Future<Database> openAt(String path) => _openAt(path);

  static Future<Database> _openAt(String path) {
    return openDatabase(
      path,
      version: 1,
      onConfigure: (db) async {
        // Overwrite deleted content with zeros so a wiped cache is not
        // recoverable from free pages.
        await db.rawQuery('PRAGMA secure_delete = ON');
      },
      onCreate: (db, _) async {
        await db.execute(
          'CREATE TABLE customers (id TEXT PRIMARY KEY, json TEXT NOT NULL, fetched_at INTEGER NOT NULL)',
        );
        await db.execute(
          'CREATE TABLE list_pages (key TEXT PRIMARY KEY, ids TEXT NOT NULL, next_cursor TEXT, fetched_at INTEGER NOT NULL)',
        );
      },
    );
  }

  Future<Database> get _database async => _db ??= await _open();

  int get _stamp => _now().millisecondsSinceEpoch;

  @override
  Future<void> saveFirstPage(String key, List<Customer> items, String? nextCursor) async {
    final db = await _database;
    await db.transaction((txn) async {
      final ts = _stamp;
      final batch = txn.batch();
      for (final c in items) {
        batch.insert(
          'customers',
          {'id': c.id, 'json': jsonEncode(c.toJson()), 'fetched_at': ts},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      batch.insert(
        'list_pages',
        {
          'key': key,
          'ids': jsonEncode([for (final c in items) c.id]),
          'next_cursor': nextCursor,
          'fetched_at': ts,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      // Bound growth: keep only the most recent filter combinations.
      batch.execute(
        'DELETE FROM list_pages WHERE key NOT IN '
        '(SELECT key FROM list_pages ORDER BY fetched_at DESC LIMIT $_maxListKeys)',
      );
      await batch.commit(noResult: true);
    });
  }

  @override
  Future<CachedPage?> readFirstPage(String key) async {
    final db = await _database;
    final rows = await db.query('list_pages', where: 'key = ?', whereArgs: [key]);
    if (rows.isEmpty) return null;
    final ids = (jsonDecode(rows.first['ids']! as String) as List).cast<String>();
    final byId = await _readMany(db, ids);
    return CachedPage(
      items: [for (final id in ids) if (byId[id] != null) byId[id]!.customer],
      nextCursor: rows.first['next_cursor'] as String?,
      fetchedAt: _fromStamp(rows.first['fetched_at']! as int),
    );
  }

  static DateTime _fromStamp(int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);

  Future<Map<String, CachedCustomer>> _readMany(Database db, List<String> ids) async {
    if (ids.isEmpty) return {};
    final marks = List.filled(ids.length, '?').join(',');
    final rows = await db.rawQuery('SELECT * FROM customers WHERE id IN ($marks)', ids);
    return {
      for (final c in rows.map(_decode).nonNulls) c.customer.id: c,
    };
  }

  CachedCustomer? _decode(Map<String, Object?> row) {
    try {
      return CachedCustomer(
        customer: Customer.fromJson(jsonDecode(row['json']! as String)),
        fetchedAt: _fromStamp(row['fetched_at']! as int),
      );
    } catch (_) {
      return null; // a corrupt row is ignored, never fatal
    }
  }

  @override
  Future<void> upsert(List<Customer> customers) async {
    if (customers.isEmpty) return;
    final db = await _database;
    final ts = _stamp;
    final batch = db.batch();
    for (final c in customers) {
      batch.insert(
        'customers',
        {'id': c.id, 'json': jsonEncode(c.toJson()), 'fetched_at': ts},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<CachedCustomer?> read(String id) async {
    final db = await _database;
    final rows = await db.query('customers', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : _decode(rows.first);
  }

  @override
  Future<void> remove(String id) async {
    final db = await _database;
    await db.delete('customers', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<CachedPage> searchLocal(CustomerFilters f) async {
    final db = await _database;
    final rows = await db.query('customers');
    final all = [for (final r in rows) ?_decode(r)];

    final q = f.query.trim().toLowerCase();
    bool matches(Customer c) {
      if (!f.includeArchived && c.isArchived) return false;
      if (f.status != null && c.status != f.status) return false;
      if (f.category.trim().isNotEmpty &&
          (c.category ?? '').toLowerCase() != f.category.trim().toLowerCase()) {
        return false;
      }
      if (f.city.trim().isNotEmpty &&
          (c.city ?? '').toLowerCase() != f.city.trim().toLowerCase()) {
        return false;
      }
      if (f.tag.trim().isNotEmpty && !c.tags.contains(f.tag.trim().toLowerCase())) {
        return false;
      }
      if (q.isNotEmpty) {
        final hay = [c.name, c.city, c.email, c.phone]
            .whereType<String>()
            .map((s) => s.toLowerCase());
        if (!hay.any((s) => s.contains(q))) return false;
      }
      return true;
    }

    final hits = all.where((c) => matches(c.customer)).toList()
      ..sort((a, b) {
        final at = a.customer.createdAt, bt = b.customer.createdAt;
        if (at == null || bt == null) return at == null ? (bt == null ? 0 : 1) : -1;
        return bt.compareTo(at); // newest first, like the server
      });
    DateTime? newest;
    for (final h in hits) {
      if (newest == null || h.fetchedAt.isAfter(newest)) newest = h.fetchedAt;
    }
    return CachedPage(
      items: [for (final h in hits) h.customer],
      nextCursor: null,
      fetchedAt: newest,
    );
  }

  @override
  Future<void> clear() async {
    final db = await _database;
    await db.transaction((txn) async {
      await txn.delete('customers');
      await txn.delete('list_pages');
    });
    await db.execute('VACUUM');
  }
}
