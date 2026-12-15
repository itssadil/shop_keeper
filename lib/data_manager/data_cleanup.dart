import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/cashbook/cashbook_math.dart';
import 'package:shopkeeper/data_manager/storage_usage.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/products/product_images.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/sync/cleanup_marks.dart';
import 'package:shopkeeper/sync/sync_logic.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// What a cleanup did.
class CleanupResult {
  const CleanupResult({
    required this.removed,
    required this.bytesFreed,
    this.cloudError,
    this.photoWarning,
    this.photosDeleted = 0,
  });

  final int removed;

  /// Estimated storage freed.
  final int bytesFreed;

  /// Set when the store database couldn't be updated yet (e.g. offline);
  /// the rest happens on a later sync.
  final String? cloudError;

  /// Deleted products' photos that are still in Google Drive, and why.
  final String? photoWarning;

  /// Deleted products' photos removed from Google Drive.
  final int photosDeleted;

  CleanupResult withPhotos(List<ImageDeleteResult> photos) => CleanupResult(
    removed: removed,
    bytesFreed: bytesFreed,
    cloudError: cloudError,
    photoWarning: ProductImages.warningFor(photos),
    photosDeleted: photos.where((r) => r.removed).length,
  );
}

/// Deletes store data the owner no longer needs, on this device and in the
/// store database (and so on every other till).
///
/// - Products, discounts and members: deleted any time, like deleting them
///   on their own screens (other devices get a "deleted" marker).
/// - Sales receipts and cash book entries are the shop's records: they can
///   only be deleted once they are more than a month old ([minAge]; the
///   store database's rules refuse anything newer than 30 days), cash
///   entries of an open shift never, and a cleanup never splits a shift.
/// - Nothing can be deleted in the demo.
class DataCleanup {
  DataCleanup._();

  /// Sales and cash entries younger than this are kept. One day more than
  /// the rules' 30 days, so a till whose clock is a little off isn't
  /// refused by the store database.
  static const Duration minAge = Duration(days: 31);

  static bool get allowed =>
      AppData.instance.namespace != AppData.demoNamespace;

  static void _checkAllowed() {
    if (!allowed) {
      throw StateError('The demo store\'s data can\'t be deleted.');
    }
  }

  /// The newest record time that may be deleted.
  static DateTime latestDeletable({DateTime? now}) =>
      (now ?? DateTime.now()).subtract(minAge);

  static DateTime soldAt(Map sale) {
    final dynamic v = sale['completedAt'] ?? sale['originalDate'];
    if (v is DateTime) return v;
    return DateTime.tryParse(v?.toString() ?? '') ?? DateTime(2000);
  }

  static bool canDeleteSale(Map sale, {DateTime? now}) =>
      soldAt(sale).isBefore(latestDeletable(now: now));

  static Set<String> _openShiftIds() => {
    for (final Shift s in shiftsFrom(CashBook.instance.entries.value))
      if (s.isOpen) s.id,
  };

  /// Single cash entries: old enough, not a shift's start or end (those go
  /// with the whole shift in a cleanup by date) and not in an open shift.
  static bool canDeleteCash(CashEntry e, {DateTime? now}) =>
      e.at.isBefore(latestDeletable(now: now)) &&
      e.type != CashEntryType.shiftOpen &&
      e.type != CashEntryType.shiftClose &&
      !_openShiftIds().contains(e.shiftId) &&
      !_takesBackKept(e);

  /// Deleting a removal before its expense would bring the expense back.
  static bool _takesBackKept(CashEntry e) =>
      e.removes.isNotEmpty &&
      CashBook.instance.entries.value.any((x) => x.id == e.removes);

  /// [cutoff] moved earlier so that no shift is cut in two and no open
  /// shift is touched, and never later than [latestDeletable].
  static DateTime cashCutoff(DateTime cutoff, {DateTime? now}) {
    DateTime c = cutoff;
    final DateTime latest = latestDeletable(now: now);
    if (c.isAfter(latest)) c = latest;
    final List<Shift> shifts = shiftsFrom(CashBook.instance.entries.value);
    bool moved = true;
    while (moved) {
      moved = false;
      for (final Shift s in shifts) {
        final DateTime? closed = s.closedAt;
        final bool spans =
            s.openedAt.isBefore(c) && (closed == null || !closed.isBefore(c));
        if (spans) {
          c = s.openedAt;
          moved = true;
        }
      }
    }
    return c;
  }

  // ---------------------------------------------------------------------------
  // What a cleanup would remove
  // ---------------------------------------------------------------------------

  static List<Map> salesBefore(DateTime cutoff, {DateTime? now}) {
    final DateTime c = _salesCutoff(cutoff, now: now);
    return [
      for (final dynamic s in History.historyNotifier.value)
        if (s is Map && soldAt(s).isBefore(c)) s,
    ];
  }

  static List<CashEntry> cashBefore(DateTime cutoff, {DateTime? now}) {
    final DateTime c = cashCutoff(cutoff, now: now);
    return [
      for (final CashEntry e in CashBook.instance.entries.value)
        if (e.at.isBefore(c)) e,
    ];
  }

  static DateTime _salesCutoff(DateTime cutoff, {DateTime? now}) {
    final DateTime latest = latestDeletable(now: now);
    return cutoff.isAfter(latest) ? latest : cutoff;
  }

  /// Products that are out of stock and were never sold (in the sales kept).
  static List<Map> unusedProducts() {
    final Set<String> sold = {};
    for (final dynamic s in History.historyNotifier.value) {
      if (s is! Map) continue;
      final dynamic items = s['items'];
      if (items is! List) continue;
      for (final dynamic i in items) {
        if (i is Map) {
          final String code = '${i['barcode'] ?? ''}'.trim();
          if (code.isNotEmpty) sold.add(code);
        }
      }
    }
    return [
      for (final dynamic p in Products.products)
        if (p is Map &&
            ProductPricingHelper.toInt(p['stock']) <= 0 &&
            !sold.contains('${p['barcode'] ?? ''}'.trim()))
          p,
    ];
  }

  /// Discounts that are switched off, past their end date or used up.
  static List<Map> endedDiscounts({DateTime? now}) => [
    for (final dynamic d in Discounts.discounts)
      if (d is Map && ProductPricingHelper.isDiscountExpired(d, now: now)) d,
  ];

  /// Members whose card is frozen (by the owner or the activity rule).
  static List<Map> frozenMembers({DateTime? now}) => [
    for (final dynamic m in Members.members)
      if (m is Map &&
          Membership.statusOf(
            m,
            sales: History.historyNotifier.value,
            now: now,
          ).isFrozen)
        m,
  ];

  // ---------------------------------------------------------------------------
  // Deleting
  // ---------------------------------------------------------------------------

  static int _usage(DataCategory c) => StorageUsage.current().of(c).bytes;

  static Future<CleanupResult> _finish(
    DataCategory category,
    int bytesBefore,
    int removed,
    CleanupMarks? marks,
  ) async {
    final int freed = bytesBefore - _usage(category);
    await AppData.instance.saveNow();
    String? cloudError;
    if (marks != null && !marks.isEmpty) {
      cloudError = await CloudSync.instance.recordCleanup(marks);
    }
    AppData.instance.remoteChanges.value++;
    return CleanupResult(
      removed: removed,
      bytesFreed: freed < 0 ? 0 : freed,
      cloudError: cloudError,
    );
  }

  /// Deletes single sales (each must be older than [minAge]).
  static Future<CleanupResult> deleteSales(
    Iterable<String> ids, {
    DateTime? now,
  }) async {
    _checkAllowed();
    final Set<String> wanted = ids.toSet();
    final int before = _usage(DataCategory.sales);
    final Set<String> deleted = {};
    for (final dynamic s in History.historyNotifier.value) {
      if (s is! Map) continue;
      final String id = SyncLogic.saleId(s);
      if (!wanted.contains(id)) continue;
      if (!canDeleteSale(s, now: now)) {
        throw StateError(
          'Sales from the last 30 days can\'t be deleted (receipt '
          '${s['receiptNumber'] ?? id}).',
        );
      }
      deleted.add(id);
    }
    final CleanupMarks marks = CleanupMarks(saleIds: deleted);
    CloudSync.removeCoveredLocally(marks);
    return _finish(DataCategory.sales, before, deleted.length, marks);
  }

  /// Deletes every sale completed before [cutoff] (at most [minAge] ago).
  static Future<CleanupResult> deleteSalesBefore(
    DateTime cutoff, {
    DateTime? now,
  }) async {
    _checkAllowed();
    final DateTime c = _salesCutoff(cutoff, now: now);
    final int before = _usage(DataCategory.sales);
    final int count = salesBefore(c, now: now).length;
    final CleanupMarks marks = CleanupMarks(salesBefore: c);
    CloudSync.removeCoveredLocally(marks);
    return _finish(DataCategory.sales, before, count, marks);
  }

  /// Deletes single cash book entries (see [canDeleteCash]).
  static Future<CleanupResult> deleteCash(
    Iterable<String> ids, {
    DateTime? now,
  }) async {
    _checkAllowed();
    final Set<String> wanted = ids.toSet();
    final int before = _usage(DataCategory.cash);
    final Set<String> deleted = {};
    for (final CashEntry e in CashBook.instance.entries.value) {
      if (!wanted.contains(e.id)) continue;
      if (!canDeleteCash(e, now: now)) {
        throw StateError(
          'That cash book entry can\'t be deleted: it is from the last 30 '
          'days, part of an open shift, or a shift\'s start or end.',
        );
      }
      deleted.add(e.id);
    }
    final CleanupMarks marks = CleanupMarks(cashIds: deleted);
    CloudSync.removeCoveredLocally(marks);
    return _finish(DataCategory.cash, before, deleted.length, marks);
  }

  /// Deletes cash book entries before [cutoff], moved earlier so whole
  /// shifts are kept together ([cashCutoff]).
  static Future<CleanupResult> deleteCashBefore(
    DateTime cutoff, {
    DateTime? now,
  }) async {
    _checkAllowed();
    final DateTime c = cashCutoff(cutoff, now: now);
    final int before = _usage(DataCategory.cash);
    final int count = cashBefore(c, now: now).length;
    final CleanupMarks marks = CleanupMarks(cashBefore: c);
    CloudSync.removeCoveredLocally(marks);
    return _finish(DataCategory.cash, before, count, marks);
  }

  /// The list a catalogue category lives in.
  static List catalogueList(DataCategory category) => switch (category) {
    DataCategory.products => Products.products,
    DataCategory.discounts => Discounts.discounts,
    DataCategory.members => Members.members,
    _ => throw ArgumentError('$category is not a catalogue'),
  };

  /// Deletes products, discounts or members (these exact rows). Synced to
  /// other devices as "deleted" markers, like deleting them on their own
  /// screens.
  static Future<CleanupResult> deleteCatalogue(
    DataCategory category,
    Iterable<Map> rows,
  ) async {
    _checkAllowed();
    final List list = catalogueList(category);
    final Set<Map> wanted = Set<Map>.identity()..addAll(rows);
    final int before = _usage(category);
    final int count = list.length;
    final List<Map> deleted = [
      for (final dynamic r in list)
        if (r is Map && wanted.contains(r)) r,
    ];
    list.removeWhere((r) => r is Map && wanted.contains(r));
    final CleanupResult result = await _finish(
      category,
      before,
      count - list.length,
      null,
    );
    if (category != DataCategory.products) return result;
    // The products are deleted and saved; their photos in Google Drive
    // follow (none asked about when they had no photo).
    return result.withPhotos(
      await ProductImages.deleteImagesOf(deleted, remaining: list),
    );
  }
}
