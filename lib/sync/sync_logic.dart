import 'dart:math';

import 'package:shopkeeper/services/json_codec.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// Pure merge rules for multi-device sync, kept free of Firestore so they can
/// be unit tested. The Firestore side lives in CloudSync.
class SyncLogic {
  SyncLogic._();

  static const String productIdKey = 'productId';
  static const String discountIdKey = 'discountId';

  /// Fields that change per sale or per screen and must not be synced as
  /// catalogue edits (stock and uses are synced as atomic counters).
  static const Set<String> _transientKeys = {
    'stock',
    'remainingUses',
    'isSelected',
    'quantity',
    'updatedAt',
  };

  static String newId(String prefix) {
    final Random rng = Random.secure();
    const String chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return '$prefix${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}'
        '${List.generate(6, (_) => chars[rng.nextInt(chars.length)]).join()}';
  }

  /// Gives every row in [rows] a stable id under [key] (products/discounts
  /// created before sync existed have none). Returns true if any changed.
  static bool ensureIds(List rows, String key, String prefix) {
    bool changed = false;
    for (final dynamic row in rows) {
      if (row is! Map) continue;
      final String id = row[key]?.toString() ?? '';
      if (id.isNotEmpty) continue;
      // The cart's "Additional Discount" row gets a fixed id everywhere.
      row[key] = row['barcode'] == 'additional_discount'
          ? 'additional_discount'
          : newId(prefix);
      changed = true;
    }
    return changed;
  }

  /// The catalogue fields of a product/discount, without counters and
  /// per-sale state, as stable JSON for change detection.
  static String fingerprint(Map row) {
    final Map<String, dynamic> copy = {
      for (final e in row.entries)
        if (!_transientKeys.contains(e.key.toString()))
          e.key.toString(): e.value,
    };
    final List<String> keys = copy.keys.toList()..sort();
    return AppJson.encode({for (final k in keys) k: copy[k]});
  }

  /// Catalogue fields only (what is stored in the document's `json`).
  static Map<String, dynamic> catalogueFields(Map row) => {
    for (final e in row.entries)
      if (!_transientKeys.contains(e.key.toString()) ||
          e.key.toString() == 'updatedAt')
        e.key.toString(): e.value,
  };

  /// Local counter after a cloud update.
  ///
  /// [local] is the value on this device, [baseline] the cloud value it was
  /// last in sync with, [cloud] the new cloud value. Changes made here that
  /// haven't been uploaded yet (local − baseline) are kept on top of the
  /// cloud value, so no device's sales are lost.
  static int mergeCounter({
    required int local,
    required int? baseline,
    required int cloud,
  }) {
    final int unsynced = baseline == null ? 0 : local - baseline;
    final int merged = cloud + unsynced;
    return merged;
  }

  /// Change to upload for a counter: local − baseline (0 when in sync).
  static int counterDelta({required int local, required int? baseline}) =>
      baseline == null ? 0 : local - baseline;

  /// Whether a remote catalogue version should replace the local one.
  /// The newer edit wins; with no local edits since the last sync, the
  /// remote always wins.
  static bool remoteFieldsWin({
    required Map local,
    required Map remote,
    required String? lastSyncedFingerprint,
  }) {
    if (lastSyncedFingerprint != null &&
        fingerprint(local) == lastSyncedFingerprint) {
      return true; // nothing changed here since the last sync
    }
    final DateTime? l = DateTime.tryParse(local['updatedAt']?.toString() ?? '');
    final DateTime? r = DateTime.tryParse(
      remote['updatedAt']?.toString() ?? '',
    );
    if (r == null) return false;
    if (l == null) return true;
    return r.isAfter(l);
  }

  /// Stable id for a sale: checkout ids, else the receipt barcode/number.
  static String saleId(Map sale) {
    final String raw =
        (sale['id'] ?? sale['receiptBarcode'] ?? sale['receiptNumber'] ?? '')
            .toString()
            .trim();
    final String safe = raw.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    if (safe.isNotEmpty) return safe;
    final dynamic at = sale['completedAt'] ?? sale['originalDate'];
    final DateTime when = at is DateTime
        ? at
        : (DateTime.tryParse(at?.toString() ?? '') ?? DateTime(2000));
    return 'sale_${when.millisecondsSinceEpoch}';
  }

  /// A sale's revision number (0 for the original checkout).
  static int revisionOf(Map sale) =>
      ProductPricingHelper.toInt(sale['revision'], 0);

  /// Whether [incoming] should replace [current] for the same sale: higher
  /// revision wins; for the same revision the later change wins.
  static bool incomingSaleWins(Map current, Map incoming) {
    final int a = revisionOf(current);
    final int b = revisionOf(incoming);
    if (b != a) return b > a;
    final DateTime? ca = DateTime.tryParse(
      current['updatedAt']?.toString() ?? '',
    );
    final DateTime? cb = DateTime.tryParse(
      incoming['updatedAt']?.toString() ?? '',
    );
    if (cb == null) return false;
    if (ca == null) return true;
    return cb.isAfter(ca);
  }

  /// Short code for a device id, used in receipt numbers so two tills never
  /// produce the same number ("K3P9").
  static String deviceCode(String deviceId) {
    final String clean = deviceId
        .replaceAll(RegExp(r'[^A-Za-z0-9]'), '')
        .toUpperCase();
    if (clean.isEmpty) return 'D000';
    return clean.length >= 4 ? clean.substring(0, 4) : clean.padRight(4, '0');
  }

  /// A receipt's barcode: yyMMdd + the 4-character device code + today's
  /// sale number on this device, at least 3 digits ("261209UORB015"; a
  /// 1000th sale gives "261209UORB1000"). 13 characters, so it prints with
  /// wide, easy-to-scan bars on a 58 mm roll. Older receipts keep their
  /// 18-character barcodes (ddMMyyHHmm + device + 4 digits).
  static String receiptBarcode({
    required DateTime at,
    required String deviceCode,
    required int sequence,
  }) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(at.year % 100)}${two(at.month)}${two(at.day)}'
        '$deviceCode${sequence.toString().padLeft(3, '0')}';
  }

  /// Receipt number and barcode for this device's [sequence]th sale today.
  static ({String receiptNumber, String receiptBarcode, String saleId})
  receiptIdentifiers({
    required DateTime at,
    required String prefix,
    required String deviceId,
    required int sequence,
  }) {
    String two(int n) => n.toString().padLeft(2, '0');
    final String code = deviceCode(deviceId);
    final String date = '${two(at.day)}${two(at.month)}${two(at.year % 100)}';
    final String seq = sequence.toString().padLeft(4, '0');
    // The shop prefix is at most two letters or digits.
    final String shop = StoreProfile.cleanPrefix(prefix);
    return (
      receiptNumber: '$shop$date-$code-$seq',
      receiptBarcode: receiptBarcode(
        at: at,
        deviceCode: code,
        sequence: sequence,
      ),
      saleId: '${at.millisecondsSinceEpoch}-$code',
    );
  }
}
