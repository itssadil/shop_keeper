import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/storage/shop_store.dart';

/// Browser storage version of [ShopStore] (web builds), one entry per record
/// so a save only rewrites the records that changed.
class PrefsShopStore implements ShopStore {
  SharedPreferences? _prefs;

  SharedPreferences get _p {
    final SharedPreferences? prefs = _prefs;
    if (prefs == null) throw StateError('ShopStore.open() must be awaited first.');
    return prefs;
  }

  static String _rowPrefix(String ns, String table) => 'db.$ns.$table.';
  static String _metaKey(String ns, String key) => 'dbmeta.$ns.$key';

  @override
  Future<void> open() async {
    _prefs ??= await SharedPreferences.getInstance();
  }

  @override
  Future<List<StoredRow>> readTable(String ns, String table) async {
    final String prefix = _rowPrefix(ns, table);
    final List<StoredRow> rows = [];
    for (final String key in _p.getKeys()) {
      if (!key.startsWith(prefix)) continue;
      final String? raw = _p.getString(key);
      if (raw == null) continue;
      try {
        final Map<String, dynamic> wrapper =
            jsonDecode(raw) as Map<String, dynamic>;
        rows.add(
          StoredRow(
            key.substring(prefix.length),
            wrapper['j'] as String,
            sort: (wrapper['s'] as num?)?.toInt() ?? 0,
          ),
        );
      } catch (_) {
        // Skip a damaged entry rather than losing everything.
      }
    }
    rows.sort((a, b) {
      final int bySort = a.sort.compareTo(b.sort);
      return bySort != 0 ? bySort : a.id.compareTo(b.id);
    });
    return rows;
  }

  @override
  Future<Map<String, String>> readMeta(String ns) async {
    final String prefix = 'dbmeta.$ns.';
    return {
      for (final String key in _p.getKeys())
        if (key.startsWith(prefix) && _p.getString(key) != null)
          key.substring(prefix.length): _p.getString(key)!,
    };
  }

  @override
  Future<bool> hasData(String ns) async =>
      _p.getKeys().any((k) => k.startsWith('db.$ns.'));

  @override
  Future<void> apply(String ns, StoreChanges changes) async {
    final List<Future<bool>> writes = [];
    changes.upserts.forEach((table, rows) {
      for (final StoredRow row in rows) {
        writes.add(
          _p.setString(
            '${_rowPrefix(ns, table)}${row.id}',
            jsonEncode({'s': row.sort, 'j': row.json}),
          ),
        );
      }
    });
    changes.deletes.forEach((table, ids) {
      for (final String id in ids) {
        writes.add(_p.remove('${_rowPrefix(ns, table)}$id'));
      }
    });
    changes.meta.forEach((key, value) {
      writes.add(
        value == null
            ? _p.remove(_metaKey(ns, key))
            : _p.setString(_metaKey(ns, key), value),
      );
    });
    await Future.wait(writes);
  }

  @override
  Future<void> close() async {}
}
