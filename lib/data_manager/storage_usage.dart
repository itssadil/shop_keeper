import 'dart:convert';

import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/services/json_codec.dart';
import 'package:shopkeeper/sync/sync_logic.dart';
import 'package:shopkeeper/utils/lists.dart';

/// The kinds of store data kept in the store database.
enum DataCategory {
  sales('Sales receipts'),
  cash('Cash book entries'),
  products('Products'),
  discounts('Discounts'),
  members('Members');

  const DataCategory(this.label);
  final String label;
}

/// One category's share of the store database.
class CategoryUsage {
  const CategoryUsage({
    required this.category,
    required this.count,
    required this.bytes,
  });

  final DataCategory category;

  /// Records (a sale with refunds counts once).
  final int count;

  /// Estimated bytes in Firestore, documents plus their indexes.
  final int bytes;
}

/// Estimated Firestore storage of the store's data against the Spark
/// plan's free 1 GiB.
///
/// Uses Firestore's published size rules
/// (https://firebase.google.com/docs/firestore/storage-size): each document
/// is its name, field names and values plus 32 bytes, and every field also
/// has an ascending and a descending single-field index entry (document
/// name + value + 32 bytes; strings are indexed up to 1,500 bytes). The
/// documents are sized as the app uploads them, so the figure is close but
/// still an estimate: the Firebase console's usage page is the exact one.
class StorageUsage {
  const StorageUsage(this.categories);

  /// Spark (free) plan: 1 GiB of stored data.
  static const int quotaBytes = 1024 * 1024 * 1024;

  final List<CategoryUsage> categories;

  int get totalBytes => categories.fold(0, (s, c) => s + c.bytes);

  CategoryUsage of(DataCategory c) =>
      categories.firstWhere((u) => u.category == c);

  /// 0…1 (can pass 1 when over the free quota).
  double get fraction => totalBytes / quotaBytes;

  /// "14% full"; "<1% full" for a little data.
  String get percentLabel {
    final double pct = fraction * 100;
    if (totalBytes > 0 && pct < 1) return '<1% full';
    return '${pct.round()}% full';
  }

  /// "143.4 MB of 1.00 GB".
  String get sizeLabel => '${formatBytes(totalBytes)} of 1.00 GB';

  /// A category's share of the total, 0…1.
  double shareOf(DataCategory c) =>
      totalBytes == 0 ? 0 : of(c).bytes / totalBytes;

  static String formatBytes(int bytes) {
    const int kb = 1024, mb = 1024 * 1024, gb = 1024 * 1024 * 1024;
    if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
    if (bytes >= mb) {
      final double v = bytes / mb;
      return '${v.toStringAsFixed(v >= 100 ? 0 : 1)} MB';
    }
    if (bytes >= kb) return '${(bytes / kb).toStringAsFixed(1)} KB';
    return '$bytes B';
  }

  /// The current store's data.
  static StorageUsage current({String uid = _typicalUid}) => compute(
    products: Products.products,
    discounts: Discounts.discounts,
    members: Members.members,
    sales: History.historyNotifier.value,
    cash: CashBook.instance.entries.value,
    uid: uid,
  );

  static StorageUsage compute({
    required List products,
    required List discounts,
    required List members,
    required List sales,
    required List<CashEntry> cash,
    String uid = _typicalUid,
  }) {
    int catalogue(List rows, String collection, String idKey, String? counter) {
      int total = 0;
      for (final dynamic row in rows) {
        if (row is! Map) continue;
        total += FirestoreSize.document(
          ['users', uid, collection, '${row[idKey] ?? 'x' * 20}'],
          {
            'json': AppJson.encode(SyncLogic.catalogueFields(row)),
            'updatedAt': _isoStamp,
            'deleted': false,
            'serverUpdatedAt': FirestoreSize.timestamp,
            if (counter != null && row.containsKey(counter)) counter: 0,
          },
        );
      }
      return total;
    }

    int saleBytes = 0;
    int saleCount = 0;
    for (final dynamic raw in sales) {
      if (raw is! Map) continue;
      saleCount++;
      final String id = SyncLogic.saleId(raw);
      final Map<String, Object?> fields = {
        'saleId': id,
        'revision': 0,
        'json': AppJson.encode(raw),
        'completedAt': FirestoreSize.timestamp,
        'updatedAt': raw['updatedAt']?.toString(),
        'serverUpdatedAt': FirestoreSize.timestamp,
      };
      final int one = FirestoreSize.document([
        'users',
        uid,
        'sales',
        id,
      ], fields);
      // Each refund / replacement / void is another full copy.
      final int revisions = SyncLogic.revisionOf(raw);
      saleBytes += one * (1 + (revisions < 0 ? 0 : revisions));
    }

    int cashBytes = 0;
    for (final CashEntry e in cash) {
      cashBytes += FirestoreSize.document(
        ['users', uid, 'cashEntries', e.id],
        {
          'json': AppJson.encode(e.toJson()),
          'type': e.type.name,
          'deviceId': e.deviceId,
          'at': FirestoreSize.timestamp,
          'serverUpdatedAt': FirestoreSize.timestamp,
        },
      );
    }

    return StorageUsage([
      CategoryUsage(
        category: DataCategory.sales,
        count: saleCount,
        bytes: saleBytes,
      ),
      CategoryUsage(
        category: DataCategory.cash,
        count: cash.length,
        bytes: cashBytes,
      ),
      CategoryUsage(
        category: DataCategory.products,
        count: products.whereType<Map>().length,
        bytes: catalogue(products, 'products', SyncLogic.productIdKey, 'stock'),
      ),
      CategoryUsage(
        category: DataCategory.discounts,
        count: discounts.whereType<Map>().length,
        bytes: catalogue(
          discounts,
          'discounts',
          SyncLogic.discountIdKey,
          'remainingUses',
        ),
      ),
      CategoryUsage(
        category: DataCategory.members,
        count: members.whereType<Map>().length,
        bytes: catalogue(members, 'members', Membership.idKey, null),
      ),
    ]);
  }

  static const String _typicalUid = 'abcdefghijklmnopqrstuvwxyz12';
  static const String _isoStamp = '2026-01-01T00:00:00.000';
}

/// Firestore's storage size rules.
class FirestoreSize {
  FirestoreSize._();

  /// Marks a timestamp value (8 bytes).
  static const Object timestamp = _Timestamp();

  /// Indexed strings are truncated to this many bytes.
  static const int indexedStringLimit = 1500;

  static int string(String s) => utf8.encode(s).length + 1;

  static int value(Object? v, {bool forIndex = false}) {
    if (v == null) return 1;
    if (v is bool) return 1;
    if (v is num || v is _Timestamp || v is DateTime) return 8;
    if (v is String) {
      final int size = string(v);
      return forIndex && size > indexedStringLimit + 1
          ? indexedStringLimit + 1
          : size;
    }
    if (v is Map) {
      int total = 0;
      v.forEach((k, val) => total += string('$k') + value(val));
      return total;
    }
    if (v is Iterable) return v.fold(0, (s, e) => s + value(e));
    return string('$v');
  }

  /// Document name: each path segment's string size, plus 16.
  static int name(List<String> path) =>
      path.fold(16, (s, segment) => s + string(segment));

  /// A document plus its automatic single-field index entries.
  static int document(List<String> path, Map<String, Object?> fields) {
    final int nameSize = name(path);
    int doc = nameSize + 32;
    int index = 0;
    fields.forEach((field, v) {
      doc += string(field) + value(v);
      // Ascending and descending entries per field.
      index += 2 * (nameSize + value(v, forIndex: true) + 32);
    });
    return doc + index;
  }
}

class _Timestamp {
  const _Timestamp();
}
