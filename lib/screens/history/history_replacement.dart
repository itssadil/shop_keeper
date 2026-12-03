part of '../history_screen.dart';

/// Replacements (exchanges): building, checking and saving them.
extension _HistoryReplacements on _HistoryScreenState {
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
}
