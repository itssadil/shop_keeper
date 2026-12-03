import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/stock_alerts.dart';
import 'package:shopkeeper/utils/stock_helper.dart';

/// One stock movement written to a product's audit log.
class StockLogEntry {
  const StockLogEntry({
    required this.at,
    required this.kind,
    required this.delta,
    required this.stockAfter,
    this.reason = '',
    this.note = '',
    this.supplier = '',
    this.reference = '',
    this.unitCost,
    this.previousUnitCost,
    this.till = '',
    this.tillId = '',
  });

  /// "receive" or "adjust".
  final String kind;
  final DateTime at;

  /// Units added (positive) or removed (negative).
  final int delta;
  final int stockAfter;
  final String reason;
  final String note;
  final String supplier;
  final String reference;
  final double? unitCost;
  final double? previousUnitCost;
  final String till;
  final String tillId;

  Map<String, dynamic> toJson() => {
    'at': at.toIso8601String(),
    'kind': kind,
    'delta': delta,
    'stockAfter': stockAfter,
    if (reason.isNotEmpty) 'reason': reason,
    if (note.isNotEmpty) 'note': note,
    if (supplier.isNotEmpty) 'supplier': supplier,
    if (reference.isNotEmpty) 'reference': reference,
    if (unitCost != null) 'unitCost': unitCost,
    if (previousUnitCost != null) 'previousUnitCost': previousUnitCost,
    'till': till,
    'tillId': tillId,
  };

  static StockLogEntry? fromJson(dynamic j) {
    if (j is! Map) return null;
    final DateTime? at = DateTime.tryParse('${j['at'] ?? ''}');
    if (at == null) return null;
    double? d(dynamic v) => v == null ? null : ProductPricingHelper.toDouble(v);
    return StockLogEntry(
      at: at,
      kind: '${j['kind'] ?? ''}',
      delta: ProductPricingHelper.toInt(j['delta'], 0),
      stockAfter: ProductPricingHelper.toInt(j['stockAfter'], 0),
      reason: '${j['reason'] ?? ''}',
      note: '${j['note'] ?? ''}',
      supplier: '${j['supplier'] ?? ''}',
      reference: '${j['reference'] ?? ''}',
      unitCost: d(j['unitCost']),
      previousUnitCost: d(j['previousUnitCost']),
      till: '${j['till'] ?? ''}',
      tillId: '${j['tillId'] ?? ''}',
    );
  }

  /// "Received 12 from Acme (INV-7)", "Damaged −2: dropped".
  String get summary {
    final String qty = delta > 0 ? '+$delta' : '$delta';
    if (kind == 'receive') {
      final List<String> from = [
        if (supplier.isNotEmpty) 'from $supplier',
        if (reference.isNotEmpty) '($reference)',
      ];
      return 'Received $qty${from.isEmpty ? '' : ' ${from.join(' ')}'}';
    }
    return '$reason $qty${note.isEmpty ? '' : ': $note'}';
  }
}

/// A product on the reorder list.
class ReorderLine {
  const ReorderLine({
    required this.product,
    required this.stock,
    required this.soldLast30Days,
    required this.suggested,
  });
  final Map product;
  final int stock;
  final int soldLast30Days;
  final int suggested;
  bool get isOut => stock <= 0;
  String get name => product['name']?.toString() ?? 'Product';
}

/// Receiving stock from suppliers, shrinkage / count adjustments with a
/// reason, an audit log per product (`stockLog`, newest last, capped) and
/// the reorder list.
class StockControl {
  StockControl._();

  static const String logKey = 'stockLog';

  /// Entries kept per product (older ones drop off; sales history keeps
  /// the long-term record).
  static const int maxLog = 50;

  /// Why stock was adjusted. Damaged, Theft and Expired only remove stock;
  /// Miscount sets it to what was counted.
  static const List<String> adjustReasons = [
    'Damaged',
    'Theft',
    'Expired',
    'Miscount',
  ];
  static const String miscount = 'Miscount';
  static const int maxNoteLength = 120;

  /// Products that track a unit count (not discounts, not weighed / untracked
  /// items).
  static bool tracksStock(dynamic p) =>
      p is Map && StockAlerts.stockOf(p) != null;

  static List<StockLogEntry> logOf(Map product) => [
    for (final dynamic j in (product[logKey] as List?) ?? const [])
      ?StockLogEntry.fromJson(j),
  ];

  static int _indexOf(Map product) =>
      StockHelper.findProductIndex(product, products: Products.products);

  static Map<String, dynamic> _write(
    int index,
    Map<String, dynamic> updated,
    StockLogEntry entry,
  ) {
    final List log = [
      ...((updated[logKey] as List?) ?? const []),
      entry.toJson(),
    ];
    updated[logKey] = log.length > maxLog
        ? log.sublist(log.length - maxLog)
        : log;
    TillStamp.stampProduct(updated, now: entry.at);
    Products.products[index] = updated;
    return updated;
  }

  /// Adds [qty] units received from a supplier; a new [unitCost] becomes
  /// the product's cost price. Throws [ArgumentError] for bad input.
  static StockLogEntry receive(
    Map product, {
    required int qty,
    String supplier = '',
    String reference = '',
    double? unitCost,
    DateTime? now,
  }) {
    if (qty <= 0) throw ArgumentError('Enter how many units arrived.');
    if (unitCost != null && unitCost < 0) {
      throw ArgumentError('The cost price can\'t be negative.');
    }
    final int i = _indexOf(product);
    if (i == -1 || !tracksStock(Products.products[i])) {
      throw ArgumentError('This product does not track stock.');
    }
    final Map<String, dynamic> updated = Map<String, dynamic>.from(
      Products.products[i] as Map,
    );
    final int stock = ProductPricingHelper.toInt(updated['stock'], 0) + qty;
    final double previous = ProductPricingHelper.toDouble(updated['ogPrice']);
    updated['stock'] = stock;
    if (unitCost != null) {
      updated['ogPrice'] = ProductPricingHelper.roundMoney(unitCost);
    }
    final StockLogEntry entry = StockLogEntry(
      at: now ?? DateTime.now(),
      kind: 'receive',
      delta: qty,
      stockAfter: stock,
      supplier: supplier.trim(),
      reference: reference.trim(),
      unitCost: unitCost == null
          ? null
          : ProductPricingHelper.roundMoney(unitCost),
      previousUnitCost: unitCost == null ? null : previous,
      till: TillStamp.currentName,
      tillId: TillStamp.currentId,
    );
    _write(i, updated, entry);
    return entry;
  }

  /// Checks an adjustment. [qty] is units lost (Damaged / Theft / Expired)
  /// or the counted stock (Miscount). Returns a message, or null when OK.
  static String? validateAdjust(
    Map product, {
    required String reason,
    required int? qty,
  }) {
    if (!adjustReasons.contains(reason)) return 'Pick a reason.';
    if (!tracksStock(product)) return 'This product does not track stock.';
    final int stock = StockAlerts.stockOf(product)!;
    if (qty == null) {
      return reason == miscount
          ? 'Enter the stock you counted.'
          : 'Enter how many units to remove.';
    }
    if (reason == miscount) {
      if (qty < 0) return 'The count can\'t be negative.';
      if (qty == stock) return 'The count matches the stock already.';
      return null;
    }
    if (qty <= 0) return 'Enter how many units to remove.';
    if (qty > stock) return 'Only $stock in stock.';
    return null;
  }

  /// Applies a validated adjustment (see [validateAdjust]). Throws
  /// [ArgumentError] when invalid.
  static StockLogEntry adjust(
    Map product, {
    required String reason,
    required int qty,
    String note = '',
    DateTime? now,
  }) {
    final int i = _indexOf(product);
    final Map? current = i == -1 ? null : Products.products[i] as Map?;
    final String? problem = current == null
        ? 'Product not found.'
        : validateAdjust(current, reason: reason, qty: qty);
    if (problem != null) throw ArgumentError(problem);
    final Map<String, dynamic> updated = Map<String, dynamic>.from(current!);
    final int stock = ProductPricingHelper.toInt(updated['stock'], 0);
    final int after = reason == miscount ? qty : stock - qty;
    updated['stock'] = after;
    final String cleanNote = note.trim();
    final StockLogEntry entry = StockLogEntry(
      at: now ?? DateTime.now(),
      kind: 'adjust',
      delta: after - stock,
      stockAfter: after,
      reason: reason,
      note: cleanNote.length > maxNoteLength
          ? cleanNote.substring(0, maxNoteLength)
          : cleanNote,
      till: TillStamp.currentName,
      tillId: TillStamp.currentId,
    );
    _write(i, updated, entry);
    return entry;
  }

  /// Units of [product] sold in the [days] before [now] (refunds taken off
  /// because sale lines are kept net; voided sales skipped).
  static int soldRecently(
    Map product, {
    List? sales,
    int days = 30,
    DateTime? now,
  }) {
    final DateTime from = (now ?? DateTime.now()).subtract(
      Duration(days: days),
    );
    final String code = '${product['barcode'] ?? ''}'.trim().toLowerCase();
    final String name = '${product['name'] ?? ''}'.trim().toLowerCase();
    int sold = 0;
    for (final dynamic s in sales ?? History.historyNotifier.value) {
      if (s is! Map || s['isVoided'] == true) continue;
      final DateTime? at = DateTime.tryParse(
        '${s['completedAt'] ?? s['originalDate'] ?? ''}',
      );
      if (at == null || at.isBefore(from)) continue;
      for (final dynamic line in (s['items'] as List?) ?? const []) {
        if (line is! Map || ProductPricingHelper.isDiscountRow(line)) continue;
        final String lc = '${line['barcode'] ?? ''}'.trim().toLowerCase();
        final bool match = code.isNotEmpty
            ? lc == code
            : '${line['name'] ?? ''}'.trim().toLowerCase() == name;
        if (match) sold += ProductPricingHelper.safeQuantity(line);
      }
    }
    return sold;
  }

  /// Out-of-stock and low-stock products (at or below the bell's
  /// [StockAlerts.lowStockLimit]; untracked products never appear), out of
  /// stock first, with a suggested order: enough for the last 30 days'
  /// sales, and at least twice the low-stock limit.
  static List<ReorderLine> reorderList({
    List? products,
    List? sales,
    DateTime? now,
  }) {
    final List<Map> due = [
      ...StockAlerts.outOfStock(products),
      ...StockAlerts.lowStock(products),
    ];
    return [
      for (final Map p in due)
        () {
          final int stock = StockAlerts.stockOf(p) ?? 0;
          final int sold = soldRecently(p, sales: sales, now: now);
          final int target = sold > StockAlerts.lowStockLimit * 2
              ? sold
              : StockAlerts.lowStockLimit * 2;
          final int suggested = target - (stock < 0 ? 0 : stock);
          return ReorderLine(
            product: p,
            stock: stock,
            soldLast30Days: sold,
            suggested: suggested < 1 ? 1 : suggested,
          );
        }(),
    ];
  }
}
