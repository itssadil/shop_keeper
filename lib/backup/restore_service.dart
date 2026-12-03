import 'dart:convert';

import 'package:shopkeeper/backup/backup_format.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/services/data_schema.dart';

/// What a backup file holds, shown before anything is restored.
class BackupPreview {
  const BackupPreview({
    required this.backup,
    required this.data,
    required this.exportedAt,
    required this.schemaVersion,
    required this.storeName,
    required this.counts,
  });

  /// The whole (migrated) backup document.
  final Map<String, dynamic> backup;

  /// The store data inside it (what [AppData.applySnapshot] takes).
  final Map<String, dynamic> data;
  final DateTime? exportedAt;

  /// The version the file was written with (before upgrading).
  final int schemaVersion;
  final String storeName;

  /// products / discounts / members / sales / cash book entries.
  final Map<String, int> counts;

  static const List<String> _lists = [
    'products',
    'discounts',
    'members',
    'history',
    'cashEntries',
  ];

  /// Reads and checks a backup file. Throws [FormatException] (not a
  /// backup, damaged, or the wrong shape) or [SchemaTooNewException] (made
  /// by a newer app). Nothing in the app changes.
  static BackupPreview parse(String source) {
    final int written;
    final Map<String, dynamic> backup;
    try {
      backup = BackupFormat.readJson(source);
      final dynamic raw = jsonDecode(source);
      written = DataSchema.versionOf(raw is Map ? raw[DataSchema.key] : null);
    } on SchemaTooNewException {
      rethrow;
    } on FormatException {
      rethrow;
    } catch (e) {
      throw FormatException('The backup file could not be read: $e');
    }
    final dynamic data = backup['data'];
    if (data is! Map) {
      throw const FormatException('The backup has no store data in it.');
    }
    final Map<String, dynamic> map = Map<String, dynamic>.from(data);
    for (final String key in _lists) {
      if (map.containsKey(key) && map[key] is! List) {
        throw FormatException('The backup\'s "$key" is damaged.');
      }
    }
    if (map['products'] is! List && map['history'] is! List) {
      throw const FormatException('The backup has no products or sales in it.');
    }
    int count(String key) =>
        map[key] is List ? (map[key] as List).whereType<Map>().length : 0;
    final dynamic store = backup['store'];
    return BackupPreview(
      backup: backup,
      data: map,
      exportedAt: DateTime.tryParse('${backup['exportedAt'] ?? ''}'),
      schemaVersion: written,
      storeName: store is Map ? '${store['name'] ?? ''}' : '',
      counts: {
        'products': count('products'),
        'discounts': count('discounts'),
        'members': count('members'),
        'sales': count('history'),
        'cash book entries': count('cashEntries'),
      },
    );
  }
}

/// Restores a backup over this store's data.
///
/// The store's settings, tills and PINs on this device are kept; products,
/// discounts, members, sales and the cash book are replaced. When anything
/// goes wrong the data from before is put back. When the store syncs with
/// the cloud, the restored data is then merged with it (see
/// [CloudSync.resyncAfterRestore]).
class RestoreService {
  RestoreService._();

  /// Replaces the store's data with [preview]'s. Refused in the demo.
  static Future<void> restore(BackupPreview preview) async {
    final AppData app = AppData.instance;
    if (app.namespace == AppData.demoNamespace) {
      throw StateError('Restoring is not available in the demo.');
    }
    if (app.newerSchema.value != null) {
      throw StateError(
        'This store was saved by a newer app. Update the app first.',
      );
    }
    final Map<String, dynamic> before = app.snapshot();
    try {
      app.applySnapshot(preview.data);
      if (app.newerSchema.value != null) {
        throw const FormatException('The backup is from a newer app.');
      }
      await app.saveNow(force: true);
    } catch (e) {
      app.newerSchema.value = null;
      app.applySnapshot(before);
      await app.saveNow(force: true);
      rethrow;
    }
    app.remoteChanges.value++;
    await CloudSync.instance.resyncAfterRestore();
  }
}
