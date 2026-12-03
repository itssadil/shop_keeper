import 'dart:convert';

import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/data_schema.dart';
import 'package:shopkeeper/services/store_profile.dart';

/// The backup document stored in Google Drive: the whole store as one JSON
/// file, versioned with [DataSchema] so older backups can be upgraded.
class BackupFormat {
  BackupFormat._();

  /// Marks a ShopKeeper backup.
  static const String kind = 'shopkeeper-backup';

  static Object? _enc(dynamic v) => v is DateTime ? v.toIso8601String() : '$v';

  /// The whole store as one JSON document.
  static Map<String, dynamic> buildJson({DateTime? now}) {
    final Map<String, dynamic> profile = Map<String, dynamic>.from(
      StoreProfileState.current.toJson(),
    );
    // Till PINs never leave the device in a backup.
    final dynamic tills = profile['tills'];
    if (tills is List) {
      profile['tills'] = [
        for (final dynamic t in tills)
          if (t is Map) {'id': t['id'], 'name': t['name']},
      ];
    }
    return {
      'kind': kind,
      DataSchema.key: DataSchema.current,
      'exportedAt': (now ?? DateTime.now()).toIso8601String(),
      'store': profile,
      'data': AppData.instance.snapshot(),
    };
  }

  static String encodeJson(Map<String, dynamic> backup) =>
      const JsonEncoder.withIndent('  ', _enc).convert(backup);

  /// Reads a backup, upgrading older versions. Throws [FormatException] for
  /// documents that aren't backups and [SchemaTooNewException] for backups
  /// from a newer app.
  static Map<String, dynamic> readJson(String source) {
    final dynamic decoded = jsonDecode(source);
    if (decoded is! Map || decoded['kind'] != kind) {
      throw const FormatException('Not a ShopKeeper backup file.');
    }
    final Map<String, dynamic> out = DataSchema.migrate(decoded);
    final dynamic data = out['data'];
    if (data is Map) {
      out['data'] = DataSchema.migrate({
        ...data,
        DataSchema.key: data[DataSchema.key] ?? decoded[DataSchema.key],
      });
    }
    return out;
  }
}
