import 'package:flutter/foundation.dart';
import 'package:shopkeeper/tills/till_service.dart';

/// Which till a sale was rung up on and which till later refunded,
/// replaced or voided it, so receipts can show both.
///
/// A sale keeps `tillName` / `tillId` from when it was sold. The first
/// refund, partial refund, replacement or void copies them into
/// `originalTillName` / `originalTillId` (older sales only had
/// `deviceName`), and every such action records the till doing it in
/// `processedTillName` / `processedTillId` and on its own history entry.
class TillStamp {
  TillStamp._();

  /// Test hook for the till this device works as.
  @visibleForTesting
  static String? debugTillName;

  /// Test hook for the id of the till this device works as.
  @visibleForTesting
  static String? debugTillId;

  /// Shown when a sale saved before tills were recorded has none.
  static const String unknown = 'Not recorded';

  /// The till doing the refund / replacement / void now.
  static String get currentName =>
      debugTillName ?? TillService.instance.activeTillName;

  static String get currentId =>
      debugTillId ?? TillService.instance.activeTill?.id ?? '';

  static String _first(List<dynamic> values) {
    for (final dynamic v in values) {
      final String s = v?.toString().trim() ?? '';
      if (s.isNotEmpty) return s;
    }
    return '';
  }

  /// The till [sale] was sold on; '' when the sale never recorded one.
  static String originalName(Map sale) =>
      _first([sale['originalTillName'], sale['tillName'], sale['deviceName']]);

  /// The till that last refunded / replaced / voided [sale]; '' if none.
  static String processedName(Map sale) => _first([sale['processedTillName']]);

  /// `tillName` / `tillId` of the till acting now, for a history entry.
  static Map<String, String> entry() => {
    'tillName': currentName,
    'tillId': currentId,
  };

  /// Product keys: the till that added a product and the till that last
  /// changed it (edit, restock, stock adjustment).
  static const String addedOnTillKey = 'addedOnTill';
  static const String addedOnTillIdKey = 'addedOnTillId';
  static const String updatedOnTillKey = 'updatedOnTill';
  static const String updatedOnTillIdKey = 'updatedOnTillId';

  /// Stamps [product] with the till acting now: [created] products also get
  /// `addedOnTill` / `addedAt`; every change sets `updatedOnTill` /
  /// `updatedAt`. Products from before keep no "added" till.
  static void stampProduct(Map product, {bool created = false, DateTime? now}) {
    final String at = (now ?? DateTime.now()).toIso8601String();
    if (created) {
      product[addedOnTillKey] = currentName;
      product[addedOnTillIdKey] = currentId;
      product['addedAt'] = at;
    }
    product[updatedOnTillKey] = currentName;
    product[updatedOnTillIdKey] = currentId;
    product['updatedAt'] = at;
  }

  /// Records on [updated] (the adjusted copy of [original]) the till the
  /// sale was made on (kept from the first adjustment) and the till
  /// doing this adjustment.
  static void stamp(Map<String, dynamic> updated, Map original) {
    final String was = originalName(original);
    if (was.isNotEmpty) updated['originalTillName'] = was;
    final String wasId = _first([
      original['originalTillId'],
      original['tillId'],
    ]);
    if (wasId.isNotEmpty) updated['originalTillId'] = wasId;
    updated['processedTillName'] = currentName;
    updated['processedTillId'] = currentId;
  }
}
