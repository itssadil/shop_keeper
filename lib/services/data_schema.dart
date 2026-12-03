/// Version of the shape of the data this app saves (store snapshots,
/// database meta and the saved cart).
///
/// Every saved shape carries `schemaVersion`. When it is loaded:
/// - an older version is upgraded one step at a time ([migrate]), never
///   dropping fields the app doesn't know;
/// - a newer version (saved by a newer app) is not rewritten: the app keeps
///   it as it is so nothing it can't understand gets lost ([isNewer]).
///
/// History:
/// 1. no version field (oldest saves);
/// 2. one database row per record, `schemaVersion` in the store meta;
/// 3. parked carts in the saved cart, refund / void reasons on sales,
///    versioned backups (backups have since been removed).
class DataSchema {
  DataSchema._();

  static const int current = 3;
  static const String key = 'schemaVersion';

  /// The version [raw] says (an int or a numeric string); 1 when missing or
  /// unreadable, since the first saves had no version.
  static int versionOf(dynamic raw) {
    if (raw is int) return raw < 1 ? 1 : raw;
    if (raw is num) return raw.toInt() < 1 ? 1 : raw.toInt();
    final int? parsed = int.tryParse(raw?.toString().trim() ?? '');
    return parsed == null || parsed < 1 ? 1 : parsed;
  }

  /// Saved by a newer version of the app.
  static bool isNewer(dynamic raw) => versionOf(raw) > current;

  static List<Map<String, dynamic>>? _maps(dynamic list) => list is List
      ? [
          for (final dynamic e in list)
            if (e is Map) Map<String, dynamic>.from(e),
        ]
      : null;

  /// One upgrade step per version: [_steps][v] turns version v into v + 1.
  static final Map<int, Map<String, dynamic> Function(Map<String, dynamic>)>
  _steps = {
    // 1 → 2: lists only ever hold records (drop stray non-map entries).
    1: (d) {
      for (final String k in const [
        'products',
        'discounts',
        'members',
        'history',
        'cashEntries',
      ]) {
        final List<Map<String, dynamic>>? clean = _maps(d[k]);
        if (clean != null) d[k] = clean;
      }
      return d;
    },
    // 2 → 3: a saved cart gets its list of parked sales.
    2: (d) {
      if (d.containsKey('items') && d['parked'] is! List) d['parked'] = [];
      return d;
    },
  };

  /// [data] upgraded to [current] (a copy; [data] isn't changed). Throws
  /// [SchemaTooNewException] for data saved by a newer app.
  static Map<String, dynamic> migrate(Map data) {
    int v = versionOf(data[key]);
    if (v > current) throw SchemaTooNewException(v);
    Map<String, dynamic> out = Map<String, dynamic>.from(data);
    while (v < current) {
      out = _steps[v]!(out);
      v++;
    }
    out[key] = current;
    return out;
  }
}

class SchemaTooNewException implements Exception {
  SchemaTooNewException(this.version);
  final int version;

  @override
  String toString() =>
      'This data was saved by a newer version of the app (schema $version, '
      'this app knows up to ${DataSchema.current}). Update the app to open it.';
}
