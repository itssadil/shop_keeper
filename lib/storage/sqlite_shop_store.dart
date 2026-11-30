import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:shopkeeper/storage/shop_store.dart';

/// SQLite storage: `rows(ns, tbl, id, sort, json)` and `meta(ns, key, value)`.
class SqliteShopStore implements ShopStore {
  // A named parameter can't be private, so it's assigned here.
  // ignore: prefer_initializing_formals
  SqliteShopStore({this.path, DatabaseFactory? factory}) : _factory = factory;

  /// Database file; defaults to the app's support folder. Use
  /// [inMemoryDatabasePath] in tests.
  final String? path;
  DatabaseFactory? _factory;
  Database? _db;

  static const int _version = 1;

  Database get _open {
    final Database? db = _db;
    if (db == null) throw StateError('ShopStore.open() must be awaited first.');
    return db;
  }

  @override
  Future<void> open() async {
    if (_db != null) return;
    if (_factory == null) {
      if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
        _factory = sqflite.databaseFactory;
      } else {
        // Windows / Linux desktop: SQLite through dart:ffi.
        sqfliteFfiInit();
        _factory = databaseFactoryFfi;
      }
    }
    String file = path ?? '';
    if (file.isEmpty) {
      final Directory dir = await getApplicationSupportDirectory();
      await dir.create(recursive: true);
      file = p.join(dir.path, 'shopkeeper.db');
    }
    _db = await _factory!.openDatabase(
      file,
      options: OpenDatabaseOptions(
        version: _version,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE rows (
              ns TEXT NOT NULL,
              tbl TEXT NOT NULL,
              id TEXT NOT NULL,
              sort INTEGER NOT NULL DEFAULT 0,
              json TEXT NOT NULL,
              PRIMARY KEY (ns, tbl, id)
            )''');
          await db.execute('''
            CREATE TABLE meta (
              ns TEXT NOT NULL,
              key TEXT NOT NULL,
              value TEXT,
              PRIMARY KEY (ns, key)
            )''');
        },
      ),
    );
  }

  @override
  Future<List<StoredRow>> readTable(String ns, String table) async {
    final rows = await _open.query(
      'rows',
      columns: ['id', 'sort', 'json'],
      where: 'ns = ? AND tbl = ?',
      whereArgs: [ns, table],
      orderBy: 'sort ASC, id ASC',
    );
    return [
      for (final r in rows)
        StoredRow(
          r['id'] as String,
          r['json'] as String,
          sort: (r['sort'] as int?) ?? 0,
        ),
    ];
  }

  @override
  Future<Map<String, String>> readMeta(String ns) async {
    final rows = await _open.query(
      'meta',
      where: 'ns = ?',
      whereArgs: [ns],
    );
    return {
      for (final r in rows)
        if (r['value'] != null) r['key'] as String: r['value'] as String,
    };
  }

  @override
  Future<bool> hasData(String ns) async {
    final rows = await _open.rawQuery(
      'SELECT 1 FROM rows WHERE ns = ? LIMIT 1',
      [ns],
    );
    return rows.isNotEmpty;
  }

  @override
  Future<void> apply(String ns, StoreChanges changes) async {
    if (changes.isEmpty) return;
    await _open.transaction((txn) async {
      final Batch batch = txn.batch();
      changes.upserts.forEach((table, rows) {
        for (final StoredRow row in rows) {
          batch.insert('rows', {
            'ns': ns,
            'tbl': table,
            'id': row.id,
            'sort': row.sort,
            'json': row.json,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      });
      changes.deletes.forEach((table, ids) {
        for (final String id in ids) {
          batch.delete(
            'rows',
            where: 'ns = ? AND tbl = ? AND id = ?',
            whereArgs: [ns, table, id],
          );
        }
      });
      changes.meta.forEach((key, value) {
        if (value == null) {
          batch.delete(
            'meta',
            where: 'ns = ? AND key = ?',
            whereArgs: [ns, key],
          );
        } else {
          batch.insert('meta', {
            'ns': ns,
            'key': key,
            'value': value,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      });
      await batch.commit(noResult: true);
    });
  }

  @override
  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}
