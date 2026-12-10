part of '../history_screen.dart';

/// Return window checks, the sale details dialog, scanned receipts and
/// the search filter.
extension _HistorySaleDetails on _HistoryScreenState {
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
    // The store accepts no returns at all (its receipts say so): every
    // refund / replacement is an exception the user must confirm.
    if (StoreProfileState.current.noReturns) {
      if (!mounted) return false;
      final bool proceed = await _confirmReturnException(
        key: const Key('no-returns-warning'),
        title: 'No returns accepted',
        message:
            'Your store does not accept returns, and its receipts say '
            '"No returns accepted."\n\n'
            'Continue anyway as an exception?',
      );
      if (proceed) {
        _pendingPolicyOverride = {
          'saleKey': _HistoryScreenState._saleKey(sale),
          'noReturns': true,
        };
      }
      return proceed;
    }
    final DateTime? deadline = _returnDeadline(sale);
    if (deadline == null || !DateTime.now().isAfter(deadline)) return true;
    if (!mounted) return false;

    final int days = StoreProfileState.current.returnDays;
    final String lastDay =
        '${deadline.day.toString().padLeft(2, '0')}/'
        '${deadline.month.toString().padLeft(2, '0')}/${deadline.year}';
    final bool proceed = await _confirmReturnException(
      key: const Key('outside-return-period'),
      title: 'Outside return period',
      message:
          'Your store accepts returns within $days days. '
          'The last day for this receipt was $lastDay.\n\n'
          'Continue anyway as an exception?',
    );
    if (proceed) {
      _pendingPolicyOverride = {
        'saleKey': _HistoryScreenState._saleKey(sale),
        'lastReturnDay': deadline.toIso8601String(),
        'returnDays': days,
      };
      return true;
    }
    return false;
  }

  /// Asks whether to refund / replace against the store's return policy.
  Future<bool> _confirmReturnException({
    required Key key,
    required String title,
    required String message,
  }) async {
    final bool? proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: key,
        title: Text(title),
        content: Text(message),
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
    return proceed == true;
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
        // Scrolls as a whole on short screens (or with the keyboard up).
        scrollable: true,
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
              if (DuePayments.isDueSale(sale))
                Text(
                  [
                    'Customer: ${DuePayments.customerName(sale)}',
                    if (DuePayments.customerPhone(sale).isNotEmpty)
                      DuePayments.customerPhone(sale),
                  ].join(' · '),
                  key: const Key('history-due-customer'),
                ),
              if (DuePayments.isOutstanding(sale))
                Text(
                  'Due: $currency'
                  '${DuePayments.amountOf(sale).toStringAsFixed(2)} '
                  '(not paid yet)',
                  key: const Key('history-due-status'),
                  style: TextStyle(
                    color: p.warning,
                    fontWeight: FontWeight.w700,
                  ),
                )
              else if (DuePayments.isPaid(sale))
                Text(
                  'Paid later by ${DuePayments.paidMethod(sale)}'
                  '${DuePayments.paidAt(sale) == null ? '' : ' on ${_formatDateTime(DuePayments.paidAt(sale))}'}',
                  key: const Key('history-due-status'),
                  style: TextStyle(color: p.success),
                ),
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
            // Not paid yet: take the payment first (a refund would give
            // back money that never came in).
            if (DuePayments.isOutstanding(sale))
              TextButton(
                key: const Key('history-due-complete'),
                onPressed: () {
                  Navigator.of(dialogCtx).pop();
                  completeDuePayment(context, sale);
                },
                child: const Text('Complete payment'),
              )
            else
              TextButton(
                onPressed: () async {
                  Navigator.of(dialogCtx).pop();
                  if (await _confirmOutsideReturnWindow(sale)) {
                    _openRefundOrReplaceDialog(sale);
                  }
                },
                child: Text(
                  'Refund/Replace',
                  style: TextStyle(color: p.danger),
                ),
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

    _update(() {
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
}
