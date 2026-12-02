import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shopkeeper/history/adjust_reason.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/amounts.dart';
import 'package:shopkeeper/utils/barcode_actions.dart';
import 'package:shopkeeper/utils/scanner_settings.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/stock_helper.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/sync/sync_logic.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/widgets/inline_barcode_scanner_box.dart';
import 'package:shopkeeper/widgets/print_receipt_widget.dart';
import 'package:shopkeeper/widgets/total_sales_filter_card.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final TextEditingController _searchController = TextEditingController();
  bool _showScanner = false;
  String _searchQuery = '';

  /// Date filter chosen in [TotalSalesFilterCard]; applied to the list below
  /// together with [_searchQuery].
  SalesFilter _salesFilter = SalesFilter.all;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text.trim().toLowerCase();
      });
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  DateTime? _parseSaleDate(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw;
    if (raw is int) return DateTime.fromMillisecondsSinceEpoch(raw);
    if (raw is num) return DateTime.fromMillisecondsSinceEpoch(raw.toInt());
    return DateTime.tryParse(raw.toString());
  }

  String _formatDateTime(dynamic rawDate) {
    final DateTime? dt = _parseSaleDate(rawDate);
    if (dt == null) return 'Unknown date';
    final String day = dt.day.toString().padLeft(2, '0');
    final String month = dt.month.toString().padLeft(2, '0');
    final String year = dt.year.toString();
    final String hour = dt.hour.toString().padLeft(2, '0');
    final String minute = dt.minute.toString().padLeft(2, '0');
    return '$day/$month/$year $hour:$minute';
  }

  String _formatMoney(double value) {
    final String currency = Currencies.selectedSymbol;
    return '$currency${value.toStringAsFixed(2)}';
  }

  /// Computes selling price minus any item-level discount (never uses ogPrice).
  double _effectiveUnitPrice(Map item) {
    final double sellingPrice = ProductPricingHelper.toDouble(
      item['price'] ?? item['sellingPrice'],
      0.0,
    );
    final double itemDiscount = ProductPricingHelper.unitDiscount(
      item,
      sellingPrice,
    );

    final double helperUnit = ProductPricingHelper.unitFinalPrice(item);
    final double candidate = helperUnit > 0
        ? helperUnit
        : (sellingPrice - itemDiscount);
    final double fallback = (sellingPrice - itemDiscount).clamp(
      0.0,
      sellingPrice,
    );
    return candidate > 0 ? candidate : fallback;
  }

  String _saleStatus(Map sale) {
    final String raw = (sale['status'] ?? sale['paymentStatus'] ?? 'paid')
        .toString()
        .trim();
    if (raw.isEmpty) return 'Paid';
    return '${raw[0].toUpperCase()}${raw.substring(1).toLowerCase()}';
  }

  bool _isRefundedOrVoided(Map sale) {
    if (sale['isRefunded'] == true || sale['isVoided'] == true) return true;
    final String lower = _saleStatus(sale).toLowerCase();
    return lower == 'refunded' ||
        lower == 'refund' ||
        lower == 'voided' ||
        lower == 'void';
  }

  double _saleTotal(Map sale) {
    final dynamic rawTotal =
        sale['grandTotal'] ??
        sale['total'] ??
        sale['amount'] ??
        sale['totalAmount'] ??
        0.0;
    return ProductPricingHelper.toDouble(rawTotal, 0.0);
  }

  List _saleItems(Map sale) {
    final dynamic rawItems = sale['items'] ?? sale['products'] ?? sale['cart'];
    if (rawItems is List) return rawItems;
    return const [];
  }

  /// Tax rate the sale was charged at (falls back to today's rate only for
  /// old sales that recorded no tax information at all).
  double _taxRate(Map sale) =>
      ProductPricingHelper.taxRateOf(sale, fallback: Amounts.defaultTax);

  /// The sale's lines with what the customer actually paid per unit
  /// (including their share of cart discounts and tax). Sales made before
  /// this was recorded at checkout get it worked out from their totals.
  List<Map<String, dynamic>> _paidItems(Map sale) =>
      ProductPricingHelper.withPaidAmounts(
        _saleItems(sale),
        grandTotal: _saleTotal(sale),
        tax: ProductPricingHelper.toDouble(sale['tax']),
      );

  double _paidUnit(Map item, {double taxRate = 0.0}) =>
      ProductPricingHelper.paidUnitPrice(item, taxRate: taxRate);

  /// The sale's prices included tax (saved at checkout; older sales added
  /// it on top).
  bool _taxIncluded(Map sale) => ProductPricingHelper.taxIncludedOf(sale);

  /// Price per unit of the product a customer swaps [oldItem] for: the same
  /// product keeps what they paid; a different one costs today's price plus
  /// the sale's tax rate (matches [_buildReplacementSale]).
  double _replacementUnit(
    Map oldItem,
    Map newProduct,
    double taxRate, {
    bool taxIncluded = false,
  }) {
    final int oldIdx = StockHelper.findProductIndex(oldItem);
    if (oldIdx != -1 && StockHelper.findProductIndex(newProduct) == oldIdx) {
      return _paidUnit(oldItem);
    }
    return ProductPricingHelper.paidUnitPrice(
      Map<String, dynamic>.from(newProduct)
        ..remove(ProductPricingHelper.paidUnitPriceKey)
        ..remove(ProductPricingHelper.paidUnitTaxKey),
      taxRate: taxRate,
      taxIncluded: taxIncluded,
    );
  }

  Map<String, dynamic>? _findProductByName(String name) =>
      StockHelper.findProductByName(name);

  Map<String, double> _computeCartSummary(List items, Map sale) {
    double itemsSubtotal = 0.0;
    double itemDiscounts = 0.0;

    for (final raw in items) {
      if (raw is! Map) continue;
      if (ProductPricingHelper.isDiscountRow(raw)) continue;
      final int qty = ProductPricingHelper.safeQuantity(raw);
      if (qty <= 0) continue;

      final double sellingPrice = ProductPricingHelper.toDouble(
        raw['price'] ?? raw['sellingPrice'],
        0.0,
      );
      final double unitFinal = _effectiveUnitPrice(raw);
      itemsSubtotal += sellingPrice * qty;
      itemDiscounts +=
          ((sellingPrice - unitFinal).clamp(0.0, sellingPrice)) * qty;
    }

    double extraDiscount = 0.0;
    for (final raw in items) {
      if (raw is! Map || !ProductPricingHelper.isDiscountRow(raw)) continue;
      if (raw['isSelected'] == false) continue;
      final double minSpend = ProductPricingHelper.minSpendFor(raw);
      final double eligibleSubtotal = (itemsSubtotal - itemDiscounts).clamp(
        0.0,
        double.infinity,
      );
      if (minSpend > 0 && eligibleSubtotal + 0.0001 < minSpend) continue;

      final double val = ProductPricingHelper.toDouble(
        raw['discountValue'] ?? raw['discount'],
        0.0,
      );
      final String dType = raw['discountType']?.toString() ?? 'amount';
      if (ProductPricingHelper.isPercentageType(dType)) {
        extraDiscount += ProductPricingHelper.percentageToAmount(
          eligibleSubtotal,
          val,
        );
      } else {
        extraDiscount += val;
      }
    }

    if (extraDiscount == 0.0 && items.isEmpty) {
      extraDiscount = ProductPricingHelper.toDouble(
        sale['discount'] ?? sale['discounts'] ?? sale['discountAmount'],
        0.0,
      );
    }

    final double totalDiscount = (itemDiscounts + extraDiscount).clamp(
      0.0,
      itemsSubtotal,
    );
    final double netSubtotal = (itemsSubtotal - totalDiscount).clamp(
      0.0,
      double.infinity,
    );

    return {
      'subtotal': itemsSubtotal,
      'discount': totalDiscount,
      'tax': 0.0,
      'grandTotal': netSubtotal,
    };
  }

  List _ensureReceiptChain(Map sale) {
    final List chain = [];
    final List existingChain = (sale['receiptChain'] as List?) ?? const [];
    if (existingChain.isNotEmpty) {
      for (final raw in existingChain) {
        if (raw is Map) {
          chain.add(Map<String, dynamic>.from(raw));
        }
      }
      return chain;
    }

    final String originalReceiptNo =
        (sale['originalReceiptNumber'] ?? sale['receiptNumber'] ?? '')
            .toString();
    final dynamic originalDate =
        sale['originalDate'] ??
        sale['date'] ??
        sale['createdAt'] ??
        sale['timestamp'];
    final List originalItems =
        (sale['originalItems'] as List?) ?? _saleItems(sale);

    chain.add({
      'stage': 'ORIGINAL RECEIPT',
      'receiptNumber': originalReceiptNo,
      'date':
          _parseSaleDate(originalDate)?.toIso8601String() ??
          DateTime.now().toIso8601String(),
      'proof': 'Original checkout transaction',
      'items': originalItems,
    });

    final List existingReplacements =
        (sale['replacementHistory'] as List?) ?? const [];
    for (int i = 0; i < existingReplacements.length; i++) {
      if (existingReplacements[i] is Map) {
        final Map rep = existingReplacements[i] as Map;
        chain.add({
          'stage': rep['stage']?.toString() ?? 'REPLACEMENT #${i + 1}',
          'receiptNumber':
              rep['receiptNumber']?.toString() ?? originalReceiptNo,
          'date': rep['date']?.toString() ?? DateTime.now().toIso8601String(),
          'proof': rep['proof']?.toString() ?? '',
          'oldItems': rep['oldItems'] ?? const [],
          'newItems': rep['newItems'] ?? const [],
          'oldAmount': rep['oldAmount'],
          'newAmount': rep['newAmount'],
          'owedBy': rep['owedBy'],
          'items': rep['items'] ?? const [],
        });
      }
    }

    return chain;
  }

  int _findSaleIndexInHistory(Map sale) {
    final List currentList = History.historyNotifier.value;
    final String targetReceiptNo = (sale['receiptNumber']?.toString() ?? '')
        .trim();
    final String targetOriginalReceiptNo =
        (sale['originalReceiptNumber']?.toString() ?? '').trim();
    final String targetBarcode = (sale['receiptBarcode']?.toString() ?? '')
        .trim();

    int foundIndex = currentList.indexWhere((entry) => identical(entry, sale));
    if (foundIndex == -1 && targetBarcode.isNotEmpty) {
      foundIndex = currentList.indexWhere(
        (entry) =>
            entry is Map &&
            (entry['receiptBarcode']?.toString() ?? '').trim() == targetBarcode,
      );
    }
    if (foundIndex == -1 && targetReceiptNo.isNotEmpty) {
      foundIndex = currentList.indexWhere(
        (entry) =>
            entry is Map &&
            ((entry['receiptNumber']?.toString() ?? '').trim() ==
                    targetReceiptNo ||
                (entry['originalReceiptNumber']?.toString() ?? '').trim() ==
                    targetReceiptNo),
      );
    }
    if (foundIndex == -1 && targetOriginalReceiptNo.isNotEmpty) {
      foundIndex = currentList.indexWhere(
        (entry) =>
            entry is Map &&
            ((entry['originalReceiptNumber']?.toString() ?? '').trim() ==
                    targetOriginalReceiptNo ||
                (entry['receiptNumber']?.toString() ?? '').trim() ==
                    targetOriginalReceiptNo),
      );
    }
    return foundIndex;
  }

  void _replaceHistoryEntry(Map originalSale, Map<String, dynamic> newSale) {
    final List<dynamic> currentList = List<dynamic>.from(
      History.historyNotifier.value,
    );
    // Every change is a new revision, so sync never overwrites a sale.
    newSale['revision'] = SyncLogic.revisionOf(originalSale) + 1;
    newSale['revisionDevice'] = LocalStore.instance.deviceId;
    final int idx = _findSaleIndexInHistory(originalSale);
    if (idx != -1) {
      currentList[idx] = newSale;
    } else {
      currentList.insert(0, newSale);
    }
    History.historyNotifier.value = currentList;
    AppData.instance.saveSoon();
    if (mounted) setState(() {});
  }

  /// True when [sale] is an old copy: the history already holds a newer
  /// version of the same receipt (for example a dialog opened before another
  /// refund or replacement was saved). Acting on it would apply stock twice.
  bool _isStale(Map sale) {
    final int idx = _findSaleIndexInHistory(sale);
    if (idx == -1) return false;
    final dynamic current = History.historyNotifier.value[idx];
    if (identical(current, sale)) return false;
    return current is Map && current['updatedAt'] != sale['updatedAt'];
  }

  void _showStaleMessage() {
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'This receipt changed since it was opened. Please open it again.',
        ),
        duration: Duration(seconds: 3),
      ),
    );
  }

  /// Saves an updated sale and applies its stock moves in one step, so stock
  /// only ever changes when the sale record changes with it.
  void _commitSaleChange(
    Map originalSale,
    Map<String, dynamic> updatedSale,
    List<StockMove> stockMoves,
  ) {
    _recordPolicyOverride(originalSale, updatedSale);
    StockHelper.apply(stockMoves);
    _replaceHistoryEntry(originalSale, updatedSale);
  }

  /// Raises the paid amounts of the kept product lines so they include
  /// [extra] (a cart discount they no longer qualify for), keeping the
  /// sale's totals equal to what the customer has now paid for them.
  void _repriceKeptLines(List keptLines, double extra) {
    double keptPaid = 0.0;
    for (final line in keptLines) {
      if (line is! Map || ProductPricingHelper.isDiscountRow(line)) continue;
      keptPaid += _paidUnit(line) * ProductPricingHelper.safeQuantity(line);
    }
    if (keptPaid <= 0) return;
    final double factor = (keptPaid + extra) / keptPaid;
    for (final line in keptLines) {
      if (line is! Map || ProductPricingHelper.isDiscountRow(line)) continue;
      line[ProductPricingHelper.paidUnitPriceKey] = _paidUnit(line) * factor;
      line[ProductPricingHelper.paidUnitTaxKey] =
          ProductPricingHelper.paidUnitTax(line) * factor;
    }
  }

  /// Set when the cashier chose "Continue anyway" for a sale outside the
  /// return period; written onto that sale when the refund/replacement is
  /// saved, so there's a record of every exception.
  Map<String, dynamic>? _pendingPolicyOverride;

  static String _saleKey(Map sale) =>
      (sale['receiptBarcode'] ?? sale['id'] ?? sale['receiptNumber'] ?? '')
          .toString();

  void _recordPolicyOverride(Map originalSale, Map<String, dynamic> updated) {
    final Map<String, dynamic>? pending = _pendingPolicyOverride;
    if (pending == null || pending['saleKey'] != _saleKey(originalSale)) {
      return;
    }
    _pendingPolicyOverride = null;
    final List overrides = List.from(
      (originalSale['returnPolicyOverrides'] as List?) ?? const [],
    );
    overrides.add({
      'at': DateTime.now().toIso8601String(),
      'lastReturnDay': pending['lastReturnDay'],
      'returnDays': pending['returnDays'],
      'action': updated['status'],
    });
    updated['returnPolicyOverrides'] = overrides;
    final String note =
        ' — outside the ${pending['returnDays']}-day return period (exception)';
    final String proof = updated['replacementProof']?.toString() ?? '';
    if (proof.isNotEmpty && !proof.endsWith('(exception)')) {
      updated['replacementProof'] = '$proof$note';
    }
  }

  String _generateReplacementReceiptNumber(
    String originalReceiptNo,
    int replacementIndex,
  ) {
    final String base = originalReceiptNo.trim().isNotEmpty
        ? originalReceiptNo.trim()
        : '${CustomTexts.storeNamePrefix}${DateTime.now().millisecondsSinceEpoch}';
    return '$base-REP$replacementIndex';
  }

  /// Builds the sale as it looks after a refund. Does not touch stock: the
  /// units going back on the shelf are added to [stockMoves] instead, and are
  /// only applied by [_commitSaleChange] when the refund is confirmed. That
  /// keeps the "Print Receipt" preview from changing stock.
  Map<String, dynamic> _buildRefundedSale(
    Map sale, {
    List? selectedReturnEntries,
    List<StockMove>? stockMoves,
    String? reason,
    String reasonNote = '',
  }) {
    final DateTime now = DateTime.now();
    final List chain = _ensureReceiptChain(sale);
    // Lines carry what was actually paid (cart discount share + tax), so the
    // refund matches the money taken at the till.
    final List allItems = _paidItems(sale);

    final List existingRefunds = [];
    final List rawExistingRefunds =
        (sale['refundHistory'] as List?) ?? const [];
    for (final raw in rawExistingRefunds) {
      if (raw is Map) {
        existingRefunds.add(Map<String, dynamic>.from(raw));
      }
    }

    final List productRows = [];
    for (int i = 0; i < allItems.length; i++) {
      final raw = allItems[i];
      if (raw is Map && !ProductPricingHelper.isDiscountRow(raw)) {
        productRows.add({'index': i, 'item': Map<String, dynamic>.from(raw)});
      }
    }

    final Map<int, int> returnQtyByIndex = {};
    if (selectedReturnEntries != null && selectedReturnEntries.isNotEmpty) {
      for (final entry in selectedReturnEntries) {
        final int idx = entry['itemIndex'] as int;
        final int qty = (entry['returnQty'] as int?) ?? 0;
        if (qty > 0) {
          returnQtyByIndex[idx] = qty;
        }
      }
    } else {
      for (final row in productRows) {
        final int idx = row['index'] as int;
        final Map item = row['item'] as Map;
        returnQtyByIndex[idx] = ProductPricingHelper.safeQuantity(item);
      }
    }

    final List returnedItemsList = [];
    final List remainingItemsList = [];
    final List<String> returnedSummaryParts = [];
    final List<StockMove> freeItemReturns = [];
    double refundedSubtotal = 0.0;
    int totalReturnedUnits = 0;
    int totalBoughtUnits = 0;

    for (int i = 0; i < allItems.length; i++) {
      final raw = allItems[i];
      if (raw is! Map) continue;

      if (ProductPricingHelper.isDiscountRow(raw)) {
        remainingItemsList.add(Map<String, dynamic>.from(raw));
        continue;
      }

      final Map<String, dynamic> itemMap = Map<String, dynamic>.from(raw);
      final int boughtQty = ProductPricingHelper.safeQuantity(itemMap);
      totalBoughtUnits += boughtQty;

      final int retQty = (returnQtyByIndex[i] ?? 0).clamp(0, boughtQty);
      final double unitPrice = _paidUnit(itemMap);
      final String itemName = itemMap['name']?.toString() ?? 'Item';
      // Returning qualifying units also returns the free items they earned.
      freeItemReturns.addAll(
        StockHelper.freeItemDelta(itemMap, boughtQty, boughtQty - retQty),
      );

      if (retQty > 0) {
        totalReturnedUnits += retQty;
        final double lineRefund = unitPrice * retQty;
        refundedSubtotal += lineRefund;
        returnedSummaryParts.add('$itemName (x$retQty)');

        final Map<String, dynamic> retEntry = Map<String, dynamic>.from(
          itemMap,
        );
        retEntry['quantity'] = retQty;
        retEntry['listPrice'] = itemMap['price'];
        retEntry['price'] = unitPrice; // shown on the refund slip
        retEntry['refundUnitPrice'] = unitPrice;
        returnedItemsList.add(retEntry);
      }

      final int keptQty = boughtQty - retQty;
      if (keptQty > 0) {
        final Map<String, dynamic> keptEntry = Map<String, dynamic>.from(
          itemMap,
        );
        keptEntry['quantity'] = keptQty;
        remainingItemsList.add(keptEntry);
      }
    }

    final bool isFullReturn =
        totalBoughtUnits > 0 && totalReturnedUnits >= totalBoughtUnits;
    // A cart discount with a minimum spend that the kept items no longer
    // reach stops applying: its share on the kept items is taken back out of
    // the refund, and the kept items are re-priced without it.
    final List<Map<String, dynamic>> lostDiscounts = isFullReturn
        ? const []
        : ProductPricingHelper.lostCartDiscounts(
            allLines: allItems,
            keptLines: remainingItemsList,
            taxRate: _taxRate(sale),
            taxIncluded: _taxIncluded(sale),
          );
    final double clawback = lostDiscounts
        .fold<double>(0.0, (s, d) => s + (d['clawback'] as double))
        .clamp(0.0, refundedSubtotal);
    if (clawback > 0) {
      _repriceKeptLines(remainingItemsList, clawback);
      final Set<String> lostNames = {
        for (final d in lostDiscounts) d['name'] as String,
      };
      for (final line in remainingItemsList) {
        if (line is Map &&
            ProductPricingHelper.isDiscountRow(line) &&
            lostNames.contains(line['name']?.toString())) {
          line['isSelected'] = false;
          line['lostOnReturn'] = true;
        }
      }
    }
    final String lostNote = lostDiscounts.isEmpty
        ? ''
        : ' — ${lostDiscounts.map((d) => '"${d['name']}" no longer applies (min spend ${_formatMoney(d['minSpend'] as double)})').join('; ')}, ${_formatMoney(clawback)} kept back';

    // A full return gives back exactly what is still owed on the sale, so
    // rounding of per-unit shares can never refund a penny too much or little.
    final double refundedTotal = isFullReturn
        ? ProductPricingHelper.roundMoney(_saleTotal(sale))
        : ProductPricingHelper.roundMoney(refundedSubtotal - clawback);

    final int nextRefundNumber = existingRefunds.length + 1;
    final String returnLabel = returnedSummaryParts.isNotEmpty
        ? returnedSummaryParts.join(', ')
        : 'All items';
    final String proof = isFullReturn
        ? 'Refunded on ${_formatDateTime(now)} (${sale['receiptNumber'] ?? 'Receipt'}) — $returnLabel (${_formatMoney(refundedTotal)})'
        : 'Partial Refund #$nextRefundNumber on ${_formatDateTime(now)} — $returnLabel (${_formatMoney(refundedTotal)})$lostNote';

    final Map<String, dynamic> refundRecord = {
      'stage': isFullReturn ? 'REFUNDED' : 'PARTIAL REFUND #$nextRefundNumber',
      'receiptNumber': sale['receiptNumber']?.toString() ?? '',
      'date': now.toIso8601String(),
      'proof': proof,
      'items': returnedItemsList,
      'refundAmount': refundedTotal,
      'deviceId': LocalStore.instance.deviceId,
      ...TillStamp.entry(),
    };

    if (!isFullReturn) {
      existingRefunds.add(refundRecord);
    }

    chain.add(refundRecord);

    final Map<String, dynamic> updatedSale = Map<String, dynamic>.from(sale);
    updatedSale['originalItems'] ??= List<dynamic>.from(allItems);
    updatedSale['originalReceiptNumber'] ??=
        (sale['receiptNumber']?.toString() ?? '');
    updatedSale['originalDate'] ??=
        _parseSaleDate(sale['date'] ?? sale['createdAt'] ?? sale['timestamp'])
            ?.toIso8601String() ??
        now.toIso8601String();
    updatedSale['originalGrandTotal'] ??= _saleTotal(sale);
    // Keep the receipt's original totals and the rate the sale was taxed at,
    // before the current totals change below.
    updatedSale['originalSubtotal'] ??= sale['subtotal'];
    updatedSale['originalDiscounts'] ??= sale['discounts'] ?? sale['discount'];
    updatedSale['originalTax'] ??= sale['tax'];
    updatedSale['taxRate'] ??= _taxRate(sale);

    // Only the returned units go back on the shelf. Units the customer keeps
    // stay in `items`, so a later refund or void can still return them.
    // Free items ("buy X get Y free") are handled per line below as the
    // difference in free units earned, so they're excluded here.
    stockMoves?.addAll(
      StockHelper.restoreMoves(returnedItemsList, includeFree: false),
    );
    stockMoves?.addAll(freeItemReturns);
    updatedSale.remove('stockRestored');

    updatedSale['returnedItems'] = returnedItemsList;
    updatedSale['refundAmount'] = refundedTotal;
    updatedSale['refundHistory'] = existingRefunds;

    if (isFullReturn) {
      updatedSale['status'] = 'Refunded';
      updatedSale['paymentStatus'] = 'Refunded';
      updatedSale['isRefunded'] = true;
      updatedSale['isVoided'] = false;
      updatedSale['refundedAt'] = now.toIso8601String();
    } else {
      // What the customer still owns, at the prices they actually paid
      // (tax included), so reports and later refunds stay correct.
      final Map<String, double> remSummary =
          ProductPricingHelper.totalsFromPaidLines(
            remainingItemsList,
            taxIncluded: _taxIncluded(sale),
          );
      updatedSale['items'] = remainingItemsList;
      updatedSale['subtotal'] = remSummary['subtotal'] ?? 0.0;
      updatedSale['discount'] = remSummary['discounts'] ?? 0.0;
      updatedSale['discounts'] = remSummary['discounts'] ?? 0.0;
      updatedSale['tax'] = remSummary['tax'] ?? 0.0;
      updatedSale['grandTotal'] = remSummary['grandTotal'] ?? 0.0;
      updatedSale['total'] = remSummary['grandTotal'] ?? 0.0;
      updatedSale['status'] = 'Partial Refund';
      updatedSale['paymentStatus'] = 'Partial Refund';
      updatedSale['isRefunded'] = false;
      updatedSale['isVoided'] = false;
      updatedSale['partialRefundedAt'] = now.toIso8601String();
    }

    updatedSale['replacementProof'] = proof;
    updatedSale['receiptChain'] = chain;
    updatedSale['updatedAt'] = now.toIso8601String();
    TillStamp.stamp(updatedSale, sale);
    if (isFullReturn) updatedSale['refundedTillName'] = TillStamp.currentName;
    AdjustReason.stampSale(
      updatedSale,
      kind: isFullReturn ? 'refund' : 'partialRefund',
      reason: reason,
      note: reasonNote,
      record: refundRecord,
    );
    return updatedSale;
  }

  Future<void> _confirmVoid(Map sale) async {
    final result = await askVoidReason(
      context,
      receipt: sale['receiptNumber']?.toString() ?? '',
    );
    if (result == null || !mounted) return;
    _applyVoid(sale, reason: result.reason, reasonNote: result.note);
  }

  void _applyVoid(Map sale, {String? reason, String reasonNote = ''}) {
    if (_isRefundedOrVoided(sale)) return; // stock already back on the shelf
    if (_isStale(sale)) {
      _showStaleMessage();
      return;
    }
    final Map<String, dynamic> updatedSale = Map<String, dynamic>.from(sale);
    // `items` always holds exactly what the customer still has (partial
    // refunds remove returned units, replacements swap lines), so restoring
    // it never double-counts units that were already returned.
    final List<StockMove> moves = StockHelper.restoreMoves(
      _saleItems(updatedSale),
    );
    updatedSale.remove('stockRestored');
    updatedSale['status'] = 'Voided';
    updatedSale['paymentStatus'] = 'Voided';
    updatedSale['isVoided'] = true;
    updatedSale['isRefunded'] = false;
    updatedSale['voidedAt'] = DateTime.now().toIso8601String();
    updatedSale['voidedOnDevice'] = LocalStore.instance.deviceId;
    TillStamp.stamp(updatedSale, sale);
    updatedSale['voidedTillName'] = TillStamp.currentName;
    updatedSale['voidedTillId'] = TillStamp.currentId;
    AdjustReason.stampSale(
      updatedSale,
      kind: 'void',
      reason: reason,
      note: reasonNote,
    );
    updatedSale['updatedAt'] = DateTime.now().toIso8601String();

    _commitSaleChange(sale, updatedSale, moves);

    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Sale voided and item stock restored.'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _applyRefund(
    Map sale, {
    List? selectedReturnEntries,
    String? reason,
    String reasonNote = '',
  }) {
    if (_isRefundedOrVoided(sale)) return;
    if (_isStale(sale)) {
      _showStaleMessage();
      return;
    }
    final List<StockMove> moves = [];
    final Map<String, dynamic> updatedSale = _buildRefundedSale(
      sale,
      selectedReturnEntries: selectedReturnEntries,
      stockMoves: moves,
      reason: reason,
      reasonNote: reasonNote,
    );
    _commitSaleChange(sale, updatedSale, moves);

    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          updatedSale['isRefunded'] == true
              ? 'Sale refunded and item stock restored.'
              : 'Return processed and stock restored for selected items.',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// Builds the sale as it looks after a replacement. Like
  /// [_buildRefundedSale] it never touches stock itself: each swapped line
  /// adds "+prevQty of the old product" and "-newQty of the new product" to
  /// [stockMoves]. Netting those per product handles every case the same way:
  /// a different product, the same product with a different quantity, and
  /// repeated replacements or returns on one receipt.
  Map<String, dynamic> _buildReplacementSale({
    required Map sale,
    required List replacementEntries,
    String? owedByOverride, // 'customer' | 'me' | null (auto from price diff)
    List<StockMove>? stockMoves,
    String? reason,
    String reasonNote = '',
  }) {
    final List chain = _ensureReceiptChain(sale);
    final List originalItemsList = List<dynamic>.from(
      (sale['originalItems'] as List?) ?? _saleItems(sale),
    );
    final String originalReceiptNo =
        (sale['originalReceiptNumber'] ??
                sale['receiptNumber'] ??
                chain.first['receiptNumber'] ??
                '')
            .toString()
            .trim();
    final dynamic rawOriginalDate =
        sale['originalDate'] ??
        sale['date'] ??
        sale['createdAt'] ??
        sale['timestamp'];
    final String originalDateIso =
        _parseSaleDate(rawOriginalDate)?.toIso8601String() ??
        DateTime.now().toIso8601String();

    final Map<String, double> originalSummary = _computeCartSummary(
      originalItemsList,
      sale,
    );
    // Prefer the totals recorded at checkout; the recomputed summary is only
    // a fallback for very old sales (it can't know the tax that was charged).
    final double origSubtotal = ProductPricingHelper.toDouble(
      sale['originalSubtotal'] ??
          sale['subtotal'] ??
          originalSummary['subtotal'],
    );
    final double origDiscounts = ProductPricingHelper.toDouble(
      sale['originalDiscounts'] ??
          sale['discounts'] ??
          sale['discount'] ??
          originalSummary['discount'],
    );
    final double origTax = ProductPricingHelper.toDouble(
      sale['originalTax'] ?? sale['tax'] ?? originalSummary['tax'],
    );
    final double origGrandTotal = sale['originalGrandTotal'] != null
        ? ProductPricingHelper.toDouble(sale['originalGrandTotal'])
        : (_saleTotal(sale) > 0
              ? _saleTotal(sale)
              : (originalSummary['grandTotal'] ?? 0.0));

    final String preservedBarcode = (sale['receiptBarcode']?.toString() ?? '')
        .trim();

    final List existingReplacements = [];
    final List rawExistingReps =
        (sale['replacementHistory'] as List?) ?? const [];
    for (final raw in rawExistingReps) {
      if (raw is Map) {
        existingReplacements.add(Map<String, dynamic>.from(raw));
      }
    }

    final int nextRepNumber = existingReplacements.length + 1;
    final String newReceiptNo = _generateReplacementReceiptNumber(
      originalReceiptNo,
      nextRepNumber,
    );
    final DateTime now = DateTime.now();

    final Map<int, List> entriesByItemIndex = {};
    for (final entry in replacementEntries) {
      final int idx = entry['itemIndex'] as int;
      entriesByItemIndex.putIfAbsent(idx, () => []).add(entry);
    }

    // Lines carry what was actually paid, so a swap credits the customer
    // with the real amount (cart discount share + tax), not the list price.
    final List rawSaleItems = _paidItems(sale);
    final double taxRate = _taxRate(sale);
    final List updatedItems = [];
    final List returnedItems = [];
    final List<String> proofLines = [];
    final List oldItemsSnapshot = [];
    final List newItemsSnapshot = [];

    double totalPrevPrice = 0.0;
    double totalNewPrice = 0.0;

    for (int i = 0; i < rawSaleItems.length; i++) {
      final raw = rawSaleItems[i];
      if (raw is! Map) continue;
      final Map<String, dynamic> baseItem = Map<String, dynamic>.from(raw);

      if (entriesByItemIndex.containsKey(i)) {
        final int totalItemQty = ProductPricingHelper.safeQuantity(baseItem);
        final double oldUnitEffective = _paidUnit(baseItem);
        final String origName = baseItem['name']?.toString() ?? 'Item';

        int totalPrevReplacedQty = 0;
        for (final repEntry in entriesByItemIndex[i]!) {
          final int pQty =
              ((repEntry['prevQty'] ?? repEntry['qty']) as int? ?? 1).clamp(
                1,
                totalItemQty,
              );
          totalPrevReplacedQty += pQty;
        }
        totalPrevReplacedQty = totalPrevReplacedQty.clamp(1, totalItemQty);

        final int remainingQty = (totalItemQty - totalPrevReplacedQty).clamp(
          0,
          totalItemQty,
        );
        // Free items earned by the swapped-out units come back too.
        stockMoves?.addAll(
          StockHelper.freeItemDelta(baseItem, totalItemQty, remainingQty),
        );
        if (remainingQty > 0) {
          final Map<String, dynamic> keptItem = Map<String, dynamic>.from(
            baseItem,
          );
          keptItem['quantity'] = remainingQty;
          updatedItems.add(keptItem);
        }

        int distributedPrevQty = 0;
        final List itemRepList = entriesByItemIndex[i]!;
        for (int r = 0; r < itemRepList.length; r++) {
          final Map<String, dynamic> repEntry = itemRepList[r];
          int prevQty = ((repEntry['prevQty'] ?? repEntry['qty']) as int? ?? 1)
              .clamp(1, totalPrevReplacedQty);
          if (r == itemRepList.length - 1) {
            prevQty = (totalPrevReplacedQty - distributedPrevQty).clamp(
              1,
              totalPrevReplacedQty,
            );
          } else {
            prevQty = prevQty.clamp(
              1,
              (totalPrevReplacedQty - distributedPrevQty).clamp(
                1,
                totalPrevReplacedQty,
              ),
            );
          }
          distributedPrevQty += prevQty;

          final int newQty =
              ((repEntry['newQty'] ?? repEntry['qty'] ?? prevQty) as int).clamp(
                1,
                999999,
              );

          final String replacedWithName =
              repEntry['replacementProduct']?.toString() ?? '';

          returnedItems.add({
            ...Map<String, dynamic>.from(baseItem),
            'quantity': prevQty,
          });

          final Map<String, dynamic>? matchedProduct = _findProductByName(
            replacedWithName,
          );
          Map<String, dynamic> replacedItem = Map<String, dynamic>.from(
            baseItem,
          );
          // Swapping for the same product (e.g. a faulty unit) keeps the price
          // the customer paid; a different product is charged at today's
          // price plus the sale's tax rate.
          final bool sameProduct =
              matchedProduct != null &&
              StockHelper.findProductIndex(matchedProduct) ==
                  StockHelper.findProductIndex(baseItem) &&
              StockHelper.findProductIndex(baseItem) != -1;

          if (matchedProduct != null && !sameProduct) {
            replacedItem['name'] = matchedProduct['name'] ?? replacedWithName;
            replacedItem['barcode'] =
                matchedProduct['barcode'] ?? replacedItem['barcode'];
            replacedItem['price'] =
                matchedProduct['price'] ?? replacedItem['price'];
            // Cost price of the new product, so profit stays correct.
            replacedItem['ogPrice'] =
                matchedProduct['ogPrice'] ?? replacedItem['ogPrice'];
            replacedItem['discountType'] =
                matchedProduct['discountType'] ?? 'amount';
            replacedItem['discountValue'] =
                matchedProduct['discountValue'] ?? 0.0;
            replacedItem['discount'] = replacedItem['discountValue'];
            replacedItem['freeCount'] = matchedProduct['freeCount'] ?? 0;
            replacedItem['freeProductName'] =
                matchedProduct['freeProductName'] ?? '';
            replacedItem['freeProductPrice'] =
                matchedProduct['freeProductPrice'] ?? 0.0;
            replacedItem['freeProductQty'] =
                matchedProduct['freeProductQty'] ?? 0;
            // The new product's own members-only rule, decided for the
            // card the sale was made with.
            replacedItem['membersOnly'] = matchedProduct['membersOnly'] == true;
            replacedItem[Membership.minTierKey] =
                matchedProduct[Membership.minTierKey];
            for (final String k in const [
              'memberUnlocked',
              'memberTier',
              'memberExtraPercent',
            ]) {
              replacedItem.remove(k);
            }
            if (replacedItem['membersOnly'] == true && Membership.isOn) {
              final String saleTier = sale['memberTier']?.toString() ?? '';
              Membership.stampLine(
                replacedItem,
                saleTier.isEmpty ? null : MemberTier.parse(saleTier),
              );
            }
          } else if (replacedWithName.isNotEmpty) {
            // Unknown product: keep a name-only line with no barcode so a later
            // void or refund can't put stock back on the old product.
            replacedItem['name'] = replacedWithName;
            replacedItem.remove('barcode');
          }

          replacedItem['quantity'] = newQty;
          if (!sameProduct) {
            replacedItem = ProductPricingHelper.stampAtCurrentPrice(
              replacedItem,
              taxRate: taxRate,
              taxIncluded: _taxIncluded(sale),
            );
          }
          updatedItems.add(replacedItem);

          stockMoves?.add(StockMove(baseItem, prevQty));
          if (matchedProduct != null) {
            stockMoves?.add(StockMove(replacedItem, -newQty));
            // The new product's own free-item offer, if it has one.
            stockMoves?.addAll(
              StockHelper.freeItemMoves(replacedItem, newQty, -1),
            );
          }

          final double newUnitEffective = _paidUnit(replacedItem);
          final double linePrevAmount = oldUnitEffective * prevQty;
          final double lineNewAmount = newUnitEffective * newQty;

          totalPrevPrice += linePrevAmount;
          totalNewPrice += lineNewAmount;

          oldItemsSnapshot.add({
            'name': origName,
            'quantity': prevQty,
            'price': oldUnitEffective,
          });

          newItemsSnapshot.add({
            'name': replacedItem['name']?.toString() ?? replacedWithName,
            'quantity': newQty,
            'price': newUnitEffective,
          });

          final double diff = (lineNewAmount - linePrevAmount).abs();
          final String resolvedOwer =
              owedByOverride ??
              (lineNewAmount > linePrevAmount
                  ? 'customer'
                  : lineNewAmount < linePrevAmount
                  ? 'me'
                  : 'even');
          final String owerLabel = resolvedOwer == 'customer'
              ? 'Balance Due:'
              : resolvedOwer == 'me'
              ? 'Refund Due:'
              : 'Even Exchange:';

          proofLines.add(
            'Replaced ${prevQty}x "$origName" -> ${newQty}x "${replacedItem['name']}" ($owerLabel ${_formatMoney(diff)})',
          );
        }
      } else {
        updatedItems.add(baseItem);
      }
    }

    // Totals of what the customer now holds, at the prices actually charged.
    final Map<String, double> summary =
        ProductPricingHelper.totalsFromPaidLines(
          updatedItems,
          taxIncluded: _taxIncluded(sale),
        );
    totalPrevPrice = ProductPricingHelper.roundMoney(totalPrevPrice);
    totalNewPrice = ProductPricingHelper.roundMoney(totalNewPrice);
    final double netDelta = totalNewPrice - totalPrevPrice;
    final String resolvedOwer =
        owedByOverride ??
        (netDelta > 0
            ? 'customer'
            : netDelta < 0
            ? 'me'
            : 'even');
    final String owerLabel = resolvedOwer == 'customer'
        ? 'Balance Due:'
        : resolvedOwer == 'me'
        ? 'Refund Due:'
        : 'Even Exchange:';

    final String singleEventProof =
        '${proofLines.join(' | ')} — $owerLabel ${_formatMoney(netDelta.abs())} (Date: ${_formatDateTime(now)})';

    final Map<String, dynamic> newRepRecord = {
      'stage': 'REPLACEMENT #$nextRepNumber',
      'receiptNumber': newReceiptNo,
      'date': now.toIso8601String(),
      'proof': singleEventProof,
      'oldItems': oldItemsSnapshot,
      'newItems': newItemsSnapshot,
      'oldAmount': totalPrevPrice,
      'newAmount': totalNewPrice,
      'owedBy': resolvedOwer,
      'items': newItemsSnapshot,
      'deviceId': LocalStore.instance.deviceId,
      ...TillStamp.entry(),
    };

    AdjustReason.stamp(newRepRecord, reason: reason, note: reasonNote);
    existingReplacements.add(newRepRecord);
    chain.add(newRepRecord);

    final String combinedProof = existingReplacements
        .map((e) => '[${e['stage']}] ${e['proof'] ?? ''}')
        .join('\n');

    final Map<String, dynamic> tills = {};
    TillStamp.stamp(tills, sale);
    AdjustReason.stampSale(
      tills,
      kind: 'replace',
      reason: reason,
      note: reasonNote,
    );
    return {
      ...Map<String, dynamic>.from(sale),
      ...tills,
      'items': updatedItems,
      'originalItems': originalItemsList,
      'originalReceiptNumber': originalReceiptNo,
      'originalDate': originalDateIso,
      'originalSubtotal': origSubtotal,
      'originalDiscounts': origDiscounts,
      'originalTax': origTax,
      'originalGrandTotal': origGrandTotal,
      'taxRate': taxRate,
      'subtotal': summary['subtotal'] ?? 0.0,
      'discount': summary['discounts'] ?? 0.0,
      'discounts': summary['discounts'] ?? 0.0,
      'tax': summary['tax'] ?? 0.0,
      'grandTotal': summary['grandTotal'] ?? 0.0,
      'total': summary['grandTotal'] ?? 0.0,
      'receiptNumber': newReceiptNo,
      'receiptBarcode': preservedBarcode,
      'status': 'Replaced',
      'paymentStatus': 'Replaced',
      'isReplaced': true,
      'isRefunded': false,
      'isVoided': false,
      'replacementProof': combinedProof,
      'receiptChain': chain,
      'replacementHistory': existingReplacements,
      'replacedAt': now.toIso8601String(),
      'updatedAt': now.toIso8601String(),
    };
  }

  /// Checks a planned replacement without changing anything. Returns an
  /// error message, or null when it is safe to apply.
  String? _validateReplacement(Map sale, List replacementEntries) {
    for (final entry in replacementEntries) {
      final String name = entry['replacementProduct']?.toString() ?? '';
      if (_findProductByName(name) == null) {
        return '"$name" is not in your product list.';
      }
    }
    final List<StockMove> moves = [];
    _buildReplacementSale(
      sale: sale,
      replacementEntries: replacementEntries,
      stockMoves: moves,
    );
    final List<String> shortages = StockHelper.shortages(moves);
    if (shortages.isNotEmpty) {
      return 'Not enough stock: ${shortages.join('; ')}';
    }
    return null;
  }

  void _applyReplacement({
    required Map sale,
    required List replacementEntries,
    String? owedByOverride,
    String? reason,
    String reasonNote = '',
  }) {
    if (_isRefundedOrVoided(sale)) return;
    if (_isStale(sale)) {
      _showStaleMessage();
      return;
    }
    final String? problem = _validateReplacement(sale, replacementEntries);
    if (problem != null) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(problem), duration: const Duration(seconds: 3)),
      );
      return;
    }

    final List<StockMove> moves = [];
    final Map<String, dynamic> replacementSale = _buildReplacementSale(
      sale: sale,
      replacementEntries: replacementEntries,
      owedByOverride: owedByOverride,
      stockMoves: moves,
      reason: reason,
      reasonNote: reasonNote,
    );

    _commitSaleChange(sale, replacementSale, moves);

    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Replacement receipt ${replacementSale['receiptNumber']} created with same barcode.',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _openReprintReceiptDialog(Map sale) {
    final Map<String, dynamic> saleMap = Map<String, dynamic>.from(sale);
    final List items = _saleItems(saleMap);
    final Map<String, double> summary = _computeCartSummary(items, saleMap);

    saleMap['items'] = items;
    saleMap['subtotal'] ??= summary['subtotal'] ?? 0.0;
    saleMap['discounts'] ??= summary['discount'] ?? 0.0;
    saleMap['tax'] ??= summary['tax'] ?? 0.0;
    saleMap['grandTotal'] = _saleTotal(saleMap) > 0
        ? _saleTotal(saleMap)
        : (summary['grandTotal'] ?? 0.0);
    saleMap['receiptChain'] = _ensureReceiptChain(saleMap);
    saleMap['refundHistory'] = List<dynamic>.from(
      (saleMap['refundHistory'] as List?) ?? const [],
    );

    showDialog(
      context: context,
      builder: (receiptCtx) => AlertDialog(
        title: CustomTexts.titleText(
          title: 'Receipt Preview',
          fontSize: 18,
          isLightColor: false,
        ),
        content: SizedBox(
          width: kIsWeb ? 380 : double.maxFinite,
          child: SingleChildScrollView(
            child: PrintReceiptWidget(sale: saleMap),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(receiptCtx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void _openRefundOrReplaceDialog(Map sale) {
    final p = context.pal;
    final List indexedSaleItems = [];
    final List allRawItems = _paidItems(sale);
    final double dialogTaxRate = _taxRate(sale);
    for (int i = 0; i < allRawItems.length; i++) {
      final raw = allRawItems[i];
      if (raw is Map && !ProductPricingHelper.isDiscountRow(raw)) {
        indexedSaleItems.add({'saleIndex': i, 'item': raw});
      }
    }

    final List<String> availableProductNames = Products.products
        .whereType()
        .map((p) => p['name']?.toString() ?? '')
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList();

    String mode = 'refund'; // 'refund' | 'replace'
    String owedBy = 'customer'; // 'customer' | 'me'
    bool userSelectedOwer = false;

    final Map<int, bool> selectedForReturn = {
      for (int i = 0; i < indexedSaleItems.length; i++) i: true,
    };
    final Map<int, int> returnQtyPerItem = {
      for (int i = 0; i < indexedSaleItems.length; i++)
        i: ProductPricingHelper.safeQuantity(indexedSaleItems[i]['item'] as Map)
            .clamp(1, 999999),
    };

    final Map<int, bool> selectedForReplace = {
      for (int i = 0; i < indexedSaleItems.length; i++) i: i == 0,
    };
    final Map<int, int> prevQtyPerItem = {
      for (int i = 0; i < indexedSaleItems.length; i++)
        i: 1.clamp(
          1,
          ProductPricingHelper.safeQuantity(indexedSaleItems[i]['item'] as Map),
        ),
    };
    final Map<int, int> newQtyPerItem = {
      for (int i = 0; i < indexedSaleItems.length; i++) i: 1,
    };
    final Map<int, String> chosenReplacementProduct = {
      for (int i = 0; i < indexedSaleItems.length; i++)
        i: (() {
          final String origName =
              (indexedSaleItems[i]['item'] as Map)['name']?.toString() ?? '';
          if (availableProductNames.contains(origName)) return origName;
          return availableProductNames.isNotEmpty
              ? availableProductNames.first
              : origName;
        })(),
    };
    String? validationError;
    String? adjReason;
    String adjNote = '';

    void syncAutoOwer(void Function(void Function()) setDialogState) {
      if (userSelectedOwer) return;
      double oldSum = 0.0;
      double newSum = 0.0;
      for (int i = 0; i < indexedSaleItems.length; i++) {
        if (selectedForReplace[i] != true) continue;
        final Map item = indexedSaleItems[i]['item'] as Map;
        final int maxPrev = ProductPricingHelper.safeQuantity(item)
            .clamp(1, 999999);
        final int pQty = (prevQtyPerItem[i] ?? 1).clamp(1, maxPrev);
        final int nQty = (newQtyPerItem[i] ?? 1).clamp(1, 999999);
        final double oldUnit = _paidUnit(item);
        final String repName = chosenReplacementProduct[i] ?? '';
        final Map<String, dynamic>? matched = _findProductByName(repName);
        final double newUnit = matched != null
            ? _replacementUnit(
                      item,
                      matched,
                      dialogTaxRate,
                      taxIncluded: _taxIncluded(sale),
                    )
            : oldUnit;
        oldSum += oldUnit * pQty;
        newSum += newUnit * nQty;
      }
      setDialogState(() {
        owedBy = newSum >= oldSum ? 'customer' : 'me';
      });
    }

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            if (!userSelectedOwer && mode == 'replace') {
              double oldSum = 0.0;
              double newSum = 0.0;
              for (int i = 0; i < indexedSaleItems.length; i++) {
                if (selectedForReplace[i] != true) continue;
                final Map item = indexedSaleItems[i]['item'] as Map;
                final int maxPrev = ProductPricingHelper.safeQuantity(item)
                    .clamp(1, 999999);
                final int pQty = (prevQtyPerItem[i] ?? 1).clamp(1, maxPrev);
                final int nQty = (newQtyPerItem[i] ?? 1).clamp(1, 999999);
                final double oldUnit = _paidUnit(item);
                final String repName = chosenReplacementProduct[i] ?? '';
                final Map<String, dynamic>? matched = _findProductByName(
                  repName,
                );
                final double newUnit = matched != null
                    ? _replacementUnit(
                      item,
                      matched,
                      dialogTaxRate,
                      taxIncluded: _taxIncluded(sale),
                    )
                    : oldUnit;
                oldSum += oldUnit * pQty;
                newSum += newUnit * nQty;
              }
              owedBy = newSum >= oldSum ? 'customer' : 'me';
            }

            List collectSelectedReturns() {
              final List pickedReturns = [];
              for (int i = 0; i < indexedSaleItems.length; i++) {
                if (selectedForReturn[i] == true) {
                  final Map item = indexedSaleItems[i]['item'] as Map;
                  final int maxQty = ProductPricingHelper.safeQuantity(item)
                      .clamp(1, 999999);
                  final int chosenQty = (returnQtyPerItem[i] ?? maxQty).clamp(
                    1,
                    maxQty,
                  );
                  pickedReturns.add({
                    'itemIndex': indexedSaleItems[i]['saleIndex'],
                    'item': item,
                    'returnQty': chosenQty,
                  });
                }
              }
              return pickedReturns;
            }

            List collectSelectedReplacements() {
              final List pickedEntries = [];
              for (int i = 0; i < indexedSaleItems.length; i++) {
                if (selectedForReplace[i] == true) {
                  final Map item = indexedSaleItems[i]['item'] as Map;
                  final int maxPrevQty = ProductPricingHelper.safeQuantity(item)
                      .clamp(1, 999999);
                  final int chosenPrevQty = (prevQtyPerItem[i] ?? 1).clamp(
                    1,
                    maxPrevQty,
                  );
                  final int chosenNewQty = (newQtyPerItem[i] ?? chosenPrevQty)
                      .clamp(1, 999999);
                  pickedEntries.add({
                    'itemIndex': indexedSaleItems[i]['saleIndex'],
                    'originalItem': item,
                    'replacementProduct':
                        chosenReplacementProduct[i] ??
                        (item['name']?.toString() ?? 'Item'),
                    'prevQty': chosenPrevQty,
                    'newQty': chosenNewQty,
                    'qty': chosenPrevQty,
                  });
                }
              }
              return pickedEntries;
            }

            double estimatedReturnSubtotal = 0.0;
            int totalPickedReturnQty = 0;
            int totalBoughtQtyAllItems = 0;
            for (int i = 0; i < indexedSaleItems.length; i++) {
              final Map item = indexedSaleItems[i]['item'] as Map;
              final int maxQty = ProductPricingHelper.safeQuantity(item)
                  .clamp(1, 999999);
              totalBoughtQtyAllItems += maxQty;
              if (selectedForReturn[i] == true) {
                final int rQty = (returnQtyPerItem[i] ?? maxQty).clamp(
                  1,
                  maxQty,
                );
                totalPickedReturnQty += rQty;
                estimatedReturnSubtotal += _paidUnit(item) * rQty;
              }
            }
            final double estimatedRefundTotal = estimatedReturnSubtotal;

            return AlertDialog(
              title: CustomTexts.titleText(
                title: 'Refund / Replace',
                fontSize: 18,
                isLightColor: false,
              ),
              content: SizedBox(
                width: kIsWeb ? 420 : double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: ChoiceChip(
                              label: const Center(child: Text('Refund')),
                              selected: mode == 'refund',
                              onSelected: (_) => setDialogState(() {
                                mode = 'refund';
                                validationError = null;
                              }),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ChoiceChip(
                              label: const Center(child: Text('Replace')),
                              selected: mode == 'replace',
                              onSelected: (_) => setDialogState(() {
                                mode = 'replace';
                                validationError = null;
                              }),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (mode == 'refund') ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Flexible(
                              child: Text(
                                'Select item(s) and quantity to return:',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (indexedSaleItems.isNotEmpty)
                              TextButton(
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(0, 28),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () {
                                  final bool allCurrentlySelected =
                                      totalPickedReturnQty >=
                                          totalBoughtQtyAllItems &&
                                      totalBoughtQtyAllItems > 0;
                                  setDialogState(() {
                                    for (
                                      int i = 0;
                                      i < indexedSaleItems.length;
                                      i++
                                    ) {
                                      final Map item =
                                          indexedSaleItems[i]['item'] as Map;
                                      final int maxQty =
                                          ProductPricingHelper.safeQuantity(
                                            item,
                                          ).clamp(1, 999999);
                                      selectedForReturn[i] =
                                          !allCurrentlySelected;
                                      returnQtyPerItem[i] = maxQty;
                                    }
                                    validationError = null;
                                  });
                                },
                                child: Text(
                                  totalPickedReturnQty >=
                                              totalBoughtQtyAllItems &&
                                          totalBoughtQtyAllItems > 0
                                      ? 'Unselect All'
                                      : 'Select All',
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (indexedSaleItems.isEmpty)
                          const Text(
                            'No items found in this sale. Confirm full refund?',
                          )
                        else ...[
                          ...List.generate(indexedSaleItems.length, (idx) {
                            final Map item =
                                indexedSaleItems[idx]['item'] as Map;
                            final String itemName =
                                item['name']?.toString() ?? 'Item';
                            final int maxQty =
                                ProductPricingHelper.safeQuantity(item)
                                    .clamp(1, 999999);
                            final int currentRetQty =
                                (returnQtyPerItem[idx] ?? maxQty).clamp(
                                  1,
                                  maxQty,
                                );
                            final bool checked = selectedForReturn[idx] == true;
                            final double unitPrice = _paidUnit(item);

                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    CheckboxListTile(
                                      contentPadding: EdgeInsets.zero,
                                      value: checked,
                                      title: Text(
                                        '$itemName (bought x$maxQty)',
                                        style: const TextStyle(fontSize: 13),
                                      ),
                                      subtitle: Text(
                                        '${_formatMoney(unitPrice)} each',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: p.textMuted,
                                        ),
                                      ),
                                      onChanged: (val) {
                                        setDialogState(() {
                                          selectedForReturn[idx] = val == true;
                                          if (val == true &&
                                              (returnQtyPerItem[idx] ?? 0) <=
                                                  0) {
                                            returnQtyPerItem[idx] = maxQty;
                                          }
                                          validationError = null;
                                        });
                                      },
                                    ),
                                    if (checked)
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          const Text(
                                            'Return Qty:',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                          Row(
                                            children: [
                                              IconButton(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                icon: const Icon(
                                                  Icons.remove_circle_outline,
                                                ),
                                                onPressed: currentRetQty > 1
                                                    ? () => setDialogState(() {
                                                        returnQtyPerItem[idx] =
                                                            currentRetQty - 1;
                                                      })
                                                    : null,
                                              ),
                                              Text(
                                                '$currentRetQty / $maxQty',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                              IconButton(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                icon: const Icon(
                                                  Icons.add_circle_outline,
                                                ),
                                                onPressed:
                                                    currentRetQty < maxQty
                                                    ? () => setDialogState(() {
                                                        returnQtyPerItem[idx] =
                                                            currentRetQty + 1;
                                                      })
                                                    : null,
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                  ],
                                ),
                              ),
                            );
                          }),
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: p.surfaceAlt,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Returning $totalPickedReturnQty / $totalBoughtQtyAllItems units:',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  _formatMoney(estimatedRefundTotal),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ] else ...[
                        const Text(
                          'Select item(s), previous & new quantities, and replacement product:',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (indexedSaleItems.isEmpty)
                          const Text('No items found in this sale.')
                        else
                          ...List.generate(indexedSaleItems.length, (idx) {
                            final Map item =
                                indexedSaleItems[idx]['item'] as Map;
                            final String itemName =
                                item['name']?.toString() ?? 'Item';
                            final int maxPrevQty =
                                ProductPricingHelper.safeQuantity(item)
                                    .clamp(1, 999999);
                            final int currentPrevQty =
                                (prevQtyPerItem[idx] ?? 1).clamp(1, maxPrevQty);
                            final int currentNewQty = (newQtyPerItem[idx] ?? 1)
                                .clamp(1, 999999);
                            final bool checked =
                                selectedForReplace[idx] == true;
                            final List<String> dropdownItems =
                                availableProductNames.isNotEmpty
                                ? availableProductNames
                                : [itemName];
                            final String currentDropdownVal =
                                dropdownItems.contains(
                                  chosenReplacementProduct[idx],
                                )
                                ? chosenReplacementProduct[idx]!
                                : dropdownItems.first;

                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    CheckboxListTile(
                                      contentPadding: EdgeInsets.zero,
                                      value: checked,
                                      title: Text(
                                        '$itemName (bought x$maxPrevQty)',
                                      ),
                                      onChanged: (val) {
                                        setDialogState(() {
                                          selectedForReplace[idx] = val == true;
                                          validationError = null;
                                        });
                                        syncAutoOwer(setDialogState);
                                      },
                                    ),
                                    if (checked) ...[
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          const Text(
                                            'Previous Item Qty:',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                          Row(
                                            children: [
                                              IconButton(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                icon: const Icon(
                                                  Icons.remove_circle_outline,
                                                ),
                                                onPressed: currentPrevQty > 1
                                                    ? () {
                                                        setDialogState(() {
                                                          prevQtyPerItem[idx] =
                                                              currentPrevQty -
                                                              1;
                                                        });
                                                        syncAutoOwer(
                                                          setDialogState,
                                                        );
                                                      }
                                                    : null,
                                              ),
                                              Text(
                                                '$currentPrevQty / $maxPrevQty',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                              IconButton(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                icon: const Icon(
                                                  Icons.add_circle_outline,
                                                ),
                                                onPressed:
                                                    currentPrevQty < maxPrevQty
                                                    ? () {
                                                        setDialogState(() {
                                                          prevQtyPerItem[idx] =
                                                              currentPrevQty +
                                                              1;
                                                        });
                                                        syncAutoOwer(
                                                          setDialogState,
                                                        );
                                                      }
                                                    : null,
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          const Text(
                                            'New Item Qty:',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                          Row(
                                            children: [
                                              IconButton(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                icon: const Icon(
                                                  Icons.remove_circle_outline,
                                                ),
                                                onPressed: currentNewQty > 1
                                                    ? () {
                                                        setDialogState(() {
                                                          newQtyPerItem[idx] =
                                                              currentNewQty - 1;
                                                        });
                                                        syncAutoOwer(
                                                          setDialogState,
                                                        );
                                                      }
                                                    : null,
                                              ),
                                              Text(
                                                'x$currentNewQty',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                              IconButton(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                icon: const Icon(
                                                  Icons.add_circle_outline,
                                                ),
                                                onPressed: () {
                                                  setDialogState(() {
                                                    newQtyPerItem[idx] =
                                                        currentNewQty + 1;
                                                  });
                                                  syncAutoOwer(setDialogState);
                                                },
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      DropdownButtonFormField<String>(
                                        isExpanded: true,
                                        initialValue: currentDropdownVal,
                                        decoration: const InputDecoration(
                                          labelText: 'Replace With Product',
                                          isDense: true,
                                        ),
                                        items: dropdownItems
                                            .map(
                                              (pName) =>
                                                  DropdownMenuItem<String>(
                                                    value: pName,
                                                    child: Text(
                                                      pName,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                            )
                                            .toList(),
                                        onChanged: (val) {
                                          if (val != null) {
                                            setDialogState(() {
                                              chosenReplacementProduct[idx] =
                                                  val;
                                            });
                                            syncAutoOwer(setDialogState);
                                          }
                                        },
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          }),
                        const SizedBox(height: 6),
                        const Text(
                          'Change Due / Who owes money:',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: ChoiceChip(
                                label: const Center(
                                  child: Text(
                                    'Balance Due',
                                    style: TextStyle(fontSize: 11),
                                  ),
                                ),
                                selected: owedBy == 'customer',
                                onSelected: (_) => setDialogState(() {
                                  owedBy = 'customer';
                                  userSelectedOwer = true;
                                }),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ChoiceChip(
                                label: const Center(
                                  child: Text(
                                    'Refund Due',
                                    style: TextStyle(fontSize: 11),
                                  ),
                                ),
                                selected: owedBy == 'me',
                                onSelected: (_) => setDialogState(() {
                                  owedBy = 'me';
                                  userSelectedOwer = true;
                                }),
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 12),
                      AdjustReasonPicker(
                        onChanged: (r, n) {
                          adjReason = r;
                          adjNote = n;
                        },
                      ),
                      if (validationError != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          validationError!,
                          style: TextStyle(
                            color: p.danger,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text('Cancel'),
                ),
                TextButton.icon(
                  onPressed: () {
                    if (mode == 'refund') {
                      if (indexedSaleItems.isNotEmpty) {
                        final List pickedReturns = collectSelectedReturns();
                        if (pickedReturns.isEmpty) {
                          setDialogState(() {
                            validationError =
                                'Please select at least one item to return.';
                          });
                          return;
                        }
                        final Map<String, dynamic> previewSale =
                            _buildRefundedSale(
                              sale,
                              selectedReturnEntries: pickedReturns,
                              reason: adjReason,
                              reasonNote: adjNote,
                            );
                        Navigator.of(dialogCtx).pop();
                        _openReprintReceiptDialog(previewSale);
                        return;
                      }
                      final Map<String, dynamic> previewSale =
                          _buildRefundedSale(
                            sale,
                            reason: adjReason,
                            reasonNote: adjNote,
                          );
                      Navigator.of(dialogCtx).pop();
                      _openReprintReceiptDialog(previewSale);
                      return;
                    }

                    final List pickedEntries = collectSelectedReplacements();
                    if (pickedEntries.isEmpty) {
                      setDialogState(() {
                        validationError =
                            'Please select at least one item to replace.';
                      });
                      return;
                    }

                    final Map<String, dynamic> previewSale =
                        _buildReplacementSale(
                          sale: sale,
                          replacementEntries: pickedEntries,
                          owedByOverride: userSelectedOwer ? owedBy : null,
                          reason: adjReason,
                          reasonNote: adjNote,
                        );
                    Navigator.of(dialogCtx).pop();
                    _openReprintReceiptDialog(previewSale);
                  },
                  icon: const Icon(Icons.print, size: 18),
                  label: const Text('Print Receipt'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: p.danger),
                  onPressed: () {
                    if (mode == 'refund') {
                      if (indexedSaleItems.isNotEmpty) {
                        final List pickedReturns = collectSelectedReturns();
                        if (pickedReturns.isEmpty) {
                          setDialogState(() {
                            validationError =
                                'Please select at least one item to return.';
                          });
                          return;
                        }
                        Navigator.of(dialogCtx).pop();
                        _applyRefund(
                          sale,
                          selectedReturnEntries: pickedReturns,
                              reason: adjReason,
                              reasonNote: adjNote,
                        );
                        return;
                      }
                      Navigator.of(dialogCtx).pop();
                      _applyRefund(
                        sale,
                        reason: adjReason,
                        reasonNote: adjNote,
                      );
                      return;
                    }

                    final List pickedEntries = collectSelectedReplacements();

                    if (pickedEntries.isEmpty) {
                      setDialogState(() {
                        validationError =
                            'Please select at least one item to replace.';
                      });
                      return;
                    }

                    final String? problem = _validateReplacement(
                      sale,
                      pickedEntries,
                    );
                    if (problem != null) {
                      setDialogState(() => validationError = problem);
                      return;
                    }

                    Navigator.of(dialogCtx).pop();
                    _applyReplacement(
                      sale: sale,
                      replacementEntries: pickedEntries,
                      owedByOverride: userSelectedOwer ? owedBy : null,
                          reason: adjReason,
                          reasonNote: adjNote,
                    );
                  },
                  child: Text(
                    mode == 'refund' ? 'Confirm Refund' : 'Confirm Replace',
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// Last day a sale can be returned, from the store's "returns within N
  /// days" setting. Null when returns have no time limit (0 days) or the
  /// sale date is unknown.
  DateTime? _returnDeadline(Map sale) {
    final int days = StoreProfileState.current.returnDays;
    if (days <= 0) return null;
    final DateTime? soldAt = SalesFilter.saleDate(sale);
    if (soldAt == null) return null;
    final DateTime lastDay = DateTime(
      soldAt.year,
      soldAt.month,
      soldAt.day + days,
    );
    return DateTime(lastDay.year, lastDay.month, lastDay.day, 23, 59, 59);
  }

  /// True when the refund/replace may go ahead: either the sale is inside
  /// the return window, or the user confirmed an exception.
  Future<bool> _confirmOutsideReturnWindow(Map sale) async {
    _pendingPolicyOverride = null;
    final DateTime? deadline = _returnDeadline(sale);
    if (deadline == null || !DateTime.now().isAfter(deadline)) return true;
    if (!mounted) return false;

    final int days = StoreProfileState.current.returnDays;
    final String lastDay =
        '${deadline.day.toString().padLeft(2, '0')}/'
        '${deadline.month.toString().padLeft(2, '0')}/${deadline.year}';
    final bool? proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Outside return period'),
        content: Text(
          'Your store accepts returns within $days days. '
          'The last day for this receipt was $lastDay.\n\n'
          'Continue anyway as an exception?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continue anyway'),
          ),
        ],
      ),
    );
    if (proceed == true) {
      _pendingPolicyOverride = {
        'saleKey': _saleKey(sale),
        'lastReturnDay': deadline.toIso8601String(),
        'returnDays': days,
      };
      return true;
    }
    return false;
  }

  void _showSaleDetailsDialog(Map sale) {
    final p = context.pal;
    final String currency = Currencies.selectedSymbol;
    final String receiptNumber =
        sale['receiptNumber']?.toString().trim().isNotEmpty == true
        ? sale['receiptNumber'].toString().trim()
        : 'N/A';
    final String receiptBarcode =
        sale['receiptBarcode']?.toString().trim().isNotEmpty == true
        ? sale['receiptBarcode'].toString().trim()
        : 'N/A';
    final String status = _saleStatus(sale);
    final bool alreadyClosed = _isRefundedOrVoided(sale);
    // Product lines at what was actually paid (discounts and tax included),
    // so the lines add up to the total shown below.
    final List items = _paidItems(sale)
        .where((i) => !ProductPricingHelper.isDiscountRow(i))
        .toList();
    final String? replacementProof = sale['replacementProof']?.toString();
    final List<String> reasonLines = AdjustReason.historyLines(sale);

    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: CustomTexts.titleText(
          title: 'Receipt $receiptNumber',
          fontSize: 18,
          isLightColor: false,
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Status: $status'),
              Text('Barcode: $receiptBarcode'),
              Text(
                'Date: ${_formatDateTime(sale['completedAt'] ?? sale['date'] ?? sale['createdAt'] ?? sale['timestamp'])}',
              ),
              Text('Payment: ${sale['paymentMethod'] ?? 'Cash'}'),
              if ((sale['memberName']?.toString() ?? '').isNotEmpty)
                Text(
                  'Member: ${sale['memberName']}'
                  '${sale['memberTier'] == null ? '' : ' · ${MemberTier.parse(sale['memberTier']).label}'}'
                  '${sale['memberCard'] == null ? '' : ' (${sale['memberCard']})'}',
                  key: const Key('history-member'),
                ),
              if (reasonLines.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  key: const Key('history-adjust-reasons'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: p.warning.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Reasons',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      for (final String l in reasonLines)
                        Text(l, style: const TextStyle(fontSize: 12)),
                    ],
                  ),
                ),
              ],
              if (replacementProof != null && replacementProof.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Replacement Proof:\n$replacementProof',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.primary,
                  ),
                ),
              ],
              const Divider(height: 16),
              const Text(
                'Items',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              if (items.isEmpty)
                const Text('No line items recorded.')
              else
                ...items.map((raw) {
                  if (raw is! Map) return const SizedBox.shrink();
                  final String name = raw['name']?.toString() ?? 'Item';
                  final int qty = ProductPricingHelper.safeQuantity(raw);
                  final double unitPrice = _paidUnit(raw);
                  // A member price is labelled with the member's tier.
                  final MemberTier? tier = Membership.lineTier(raw);
                  final double selling = ProductPricingHelper.toDouble(
                    raw['price'],
                  );
                  final bool tierOff =
                      tier != null &&
                      ProductPricingHelper.unitDiscount(raw, selling) > 0;
                  final bool percent = ProductPricingHelper.isPercentageType(
                    raw['discountType']?.toString(),
                  );
                  final double shown = ProductPricingHelper.shownPercent(raw);
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                '$name x$qty',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Text(
                              '$currency${(unitPrice * qty).toStringAsFixed(2)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                        if (tierOff)
                          Text(
                            percent
                                ? '  ${tier.discountLabel} (-${shown.toStringAsFixed(shown % 1 == 0 ? 0 : 1)}%)'
                                : '  ${tier.discountLabel}',
                            key: const Key('history-tier-discount'),
                            style: TextStyle(fontSize: 12, color: p.success),
                          ),
                      ],
                    ),
                  );
                }),
              const Divider(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Total',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    '$currency${_saleTotal(sale).toStringAsFixed(2)}',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: p.primary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              Navigator.of(dialogCtx).pop();
              _openReprintReceiptDialog(sale);
            },
            icon: const Icon(Icons.receipt_long, size: 18),
            label: const Text('Reprint Receipt'),
          ),
          if (!alreadyClosed) ...[
            TextButton(
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                _confirmVoid(sale);
              },
              child: Text('Void', style: TextStyle(color: p.warning)),
            ),
            TextButton(
              onPressed: () async {
                Navigator.of(dialogCtx).pop();
                if (await _confirmOutsideReturnWindow(sale)) {
                  _openRefundOrReplaceDialog(sale);
                }
              },
              child: Text('Refund/Replace', style: TextStyle(color: p.danger)),
            ),
          ],
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void _handleScannedReceiptCode(String code) {
    final String cleaned = code.trim();
    if (cleaned.isEmpty) return;

    setState(() {
      _showScanner = false;
      _searchController.text = cleaned;
    });

    final Map<String, dynamic>? matchedSale =
        BarcodeActions.findSaleByReceiptBarcode(cleaned);

    if (matchedSale != null) {
      _showSaleDetailsDialog(matchedSale);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No receipt found for barcode: $cleaned'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  bool _matchesQuery(Map sale) {
    if (_searchQuery.isEmpty) return true;
    final String receiptNo = (sale['receiptNumber']?.toString() ?? '')
        .toLowerCase();
    final String receiptBarcode = (sale['receiptBarcode']?.toString() ?? '')
        .toLowerCase();
    final String payment = (sale['paymentMethod']?.toString() ?? '')
        .toLowerCase();
    final String status = _saleStatus(sale).toLowerCase();

    return receiptNo.contains(_searchQuery) ||
        receiptBarcode.contains(_searchQuery) ||
        payment.contains(_searchQuery) ||
        status.contains(_searchQuery);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String currency = Currencies.selectedSymbol;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Text(
          'Sales History',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: p.textPrimary,
          ),
        ),
        const SizedBox(height: 12),
        TotalSalesFilterCard(
          initialFilter: _salesFilter.option,
          onChanged: (filter) {
            if (filter == _salesFilter) return;
            setState(() => _salesFilter = filter);
          },
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _searchController,
          decoration: InputDecoration(
            hintText: 'Search receipt number or barcode...',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_searchQuery.isNotEmpty)
                  IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.clear),
                    onPressed: () => _searchController.clear(),
                  ),
                // The camera only when this device uses it (Profile).
                if (ScannerSettings.cameraEnabled)
                  IconButton(
                    tooltip: 'Scan receipt barcode',
                    icon: Icon(
                      _showScanner ? Icons.videocam_off : Icons.qr_code_scanner,
                    ),
                    onPressed: () =>
                        setState(() => _showScanner = !_showScanner),
                  ),
              ],
            ),
          ),
        ),
        if (_showScanner && ScannerSettings.cameraEnabled) ...[
          const SizedBox(height: 10),
          InlineBarcodeScannerBox(
            height: 210,
            onClose: () => setState(() => _showScanner = false),
            onBarcodeDetected: _handleScannedReceiptCode,
          ),
        ],
        const SizedBox(height: 14),
        ValueListenableBuilder<List>(
          valueListenable: History.historyNotifier,
          builder: (context, historyItems, _) {
            final SalesFilter salesFilter = _salesFilter;
            final List filtered = historyItems
                .where(
                  (item) =>
                      item is Map &&
                      salesFilter.matches(item) &&
                      _matchesQuery(item),
                )
                .toList();

            if (filtered.isEmpty) {
              return SurfaceCard(
                padding: const EdgeInsets.all(28),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconBadge(
                        Icons.receipt_long_outlined,
                        size: 52,
                        color: p.textMuted,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        historyItems.isEmpty
                            ? 'No sales recorded yet.'
                            : 'No receipts match this filter or search.',
                        style: TextStyle(color: p.textMuted),
                      ),
                    ],
                  ),
                ),
              );
            }

            return Column(
              children: filtered.map((rawSale) {
                final Map sale = rawSale as Map;
                final String receiptNo =
                    sale['receiptNumber']?.toString().trim().isNotEmpty == true
                    ? sale['receiptNumber'].toString().trim()
                    : 'Receipt';
                final String receiptBarcode =
                    sale['receiptBarcode']?.toString().trim() ?? '';
                final String status = _saleStatus(sale);
                final bool closed = _isRefundedOrVoided(sale);
                final double total = _saleTotal(sale);
                final int itemCount = _saleItems(sale)
                    .where(
                      (i) => i is Map && !ProductPricingHelper.isDiscountRow(i),
                    )
                    .fold<int>(
                      0,
                      (sum, i) => sum + ProductPricingHelper.safeQuantity(i),
                    );

                return SurfaceCard(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  radius: 14,
                  onTap: () => _showSaleDetailsDialog(sale),
                  child: Row(
                    children: [
                      IconBadge(
                        closed
                            ? Icons.receipt_long_outlined
                            : Icons.receipt_long_rounded,
                        size: 40,
                        color: closed ? p.textMuted : p.primary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              receiptNo,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _formatDateTime(
                                sale['completedAt'] ??
                                    sale['date'] ??
                                    sale['createdAt'] ??
                                    sale['timestamp'],
                              ),
                              style: TextStyle(
                                fontSize: 12,
                                color: p.textMuted,
                              ),
                            ),
                            if (receiptBarcode.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                'code: $receiptBarcode  •  $itemCount items',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: p.textMuted,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            '$currency${total.toStringAsFixed(2)}',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: closed ? p.textMuted : p.textPrimary,
                              decoration: closed
                                  ? TextDecoration.lineThrough
                                  : TextDecoration.none,
                            ),
                          ),
                          const SizedBox(height: 4),
                          StatusPill(
                            status,
                            color: closed ? p.danger : p.success,
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }).toList(),
            );
          },
        ),
      ],
    );
  }
}
