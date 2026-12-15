import 'package:sqflite/sqflite.dart';

import '../domain/outbox_models.dart';

/// Durable queue of unsent creates. Rows are kept per session (`tenant/user`).
abstract interface class OutboxStore {
  Future<List<OutboxItem>> list(String sessionKey);
  Future<void> insert(OutboxItem item);
  Future<void> update(OutboxItem item);
  Future<void> delete(String id);

  /// Removes every item of one session (explicit sign-out only).
  Future<void> deleteSession(String sessionKey);
}

/// SQLite implementation in its OWN database file, deliberately separate from
/// the read cache: wiping the cache must never delete unsent user work.
/// NOT encrypted at rest (same documented gap as the cache).
class SqliteOutboxStore implements OutboxStore {
  SqliteOutboxStore({Future<Database> Function()? open}) : _open = open ?? _defaultOpen;

  final Future<Database> Function() _open;
  Database? _db;

  static Future<Database> _defaultOpen() async {
    final dir = await getDatabasesPath();
    return openAt('$dir/crm_outbox.db');
  }

  /// Opens (creating if needed) the outbox schema at [path]. Exposed for tests.
  static Future<Database> openAt(String path) => openDatabase(
        path,
        version: 1,
        onConfigure: (db) async {
          await db.rawQuery('PRAGMA secure_delete = ON');
        },
        onCreate: (db, _) => db.execute(
          'CREATE TABLE outbox ('
          'id TEXT PRIMARY KEY, session_key TEXT NOT NULL, kind TEXT NOT NULL, '
          'customer_id TEXT, path TEXT NOT NULL, body TEXT NOT NULL, '
          'status TEXT NOT NULL, attempts INTEGER NOT NULL, next_attempt_at INTEGER, '
          'last_error TEXT, created_at INTEGER NOT NULL)',
        ),
      );

  Future<Database> get _database async => _db ??= await _open();

  @override
  Future<List<OutboxItem>> list(String sessionKey) async {
    final db = await _database;
    final rows = await db.query(
      'outbox',
      where: 'session_key = ?',
      whereArgs: [sessionKey],
      orderBy: 'created_at ASC, id ASC',
    );
    return [for (final r in rows) ?OutboxItem.fromRow(r)];
  }

  @override
  Future<void> insert(OutboxItem item) async {
    final db = await _database;
    await db.insert('outbox', item.toRow());
  }

  @override
  Future<void> update(OutboxItem item) async {
    final db = await _database;
    await db.update('outbox', item.toRow(), where: 'id = ?', whereArgs: [item.id]);
  }

  @override
  Future<void> delete(String id) async {
    final db = await _database;
    await db.delete('outbox', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<void> deleteSession(String sessionKey) async {
    final db = await _database;
    await db.delete('outbox', where: 'session_key = ?', whereArgs: [sessionKey]);
    await db.execute('VACUUM');
  }
}
