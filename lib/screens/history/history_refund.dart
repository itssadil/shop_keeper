part of '../history_screen.dart';

/// Refunds (full and partial) and voids.
extension _HistoryRefunds on _HistoryScreenState {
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
    RefundTenders.settle(
      sale,
      updatedSale,
      _saleTotal(sale),
      receipt: sale['receiptNumber']?.toString() ?? '',
    );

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
    bool toStoreCredit = false,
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
    // How the money goes back: store credit, or onto the vouchers / methods
    // the sale was paid with.
    final List chain = (updatedSale['receiptChain'] as List?) ?? const [];
    final Voucher? credit = chain.isNotEmpty && chain.last is Map
        ? RefundTenders.settle(
            sale,
            chain.last as Map<String, dynamic>,
            ProductPricingHelper.toDouble((chain.last as Map)['refundAmount']),
            toStoreCredit: toStoreCredit,
            receipt: sale['receiptNumber']?.toString() ?? '',
          )
        : null;
    if (credit != null) {
      final Map<String, dynamic> last = chain.last as Map<String, dynamic>;
      last['proof'] = '${last['proof'] ?? ''} — to store credit ${credit.code}';
    }
    _commitSaleChange(sale, updatedSale, moves);

    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          credit != null
              ? 'Refunded ${_formatMoney(credit.balance)} as store credit '
                    '${credit.code}. Stock restored.'
              : updatedSale['isRefunded'] == true
              ? 'Sale refunded and item stock restored.'
              : 'Return processed and stock restored for selected items.',
        ),
        duration: Duration(seconds: credit != null ? 6 : 2),
      ),
    );
  }
}
