part of '../history_screen.dart';

/// Shared helpers of the History screen: dates, money, totals, the receipt
/// chain, saving a changed sale with its stock moves.
extension _HistoryHelpers on _HistoryScreenState {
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
    if (mounted) _update(() {});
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

  void _recordPolicyOverride(Map originalSale, Map<String, dynamic> updated) {
    final Map<String, dynamic>? pending = _pendingPolicyOverride;
    if (pending == null ||
        pending['saleKey'] != _HistoryScreenState._saleKey(originalSale)) {
      return;
    }
    _pendingPolicyOverride = null;
    final List overrides = List.from(
      (originalSale['returnPolicyOverrides'] as List?) ?? const [],
    );
    final bool noReturns = pending['noReturns'] == true;
    overrides.add({
      'at': DateTime.now().toIso8601String(),
      if (noReturns)
        'noReturns': true
      else ...{
        'lastReturnDay': pending['lastReturnDay'],
        'returnDays': pending['returnDays'],
      },
      'action': updated['status'],
    });
    updated['returnPolicyOverrides'] = overrides;
    final String note = noReturns
        ? ' — store accepts no returns (exception)'
        : ' — outside the ${pending['returnDays']}-day return period '
              '(exception)';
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
}
