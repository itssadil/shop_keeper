part of '../home_screen.dart';

/// Completing a sale: stock and discount checks, the sale record, history.
extension _HomeCheckout on _HomeScreenState {
  void _resetItems(List items) {
    for (final item in items) {
      if (item is! Map) continue;
      // Only reset cart-selection state. Never touch discountValue here:
      // Discounts.discounts holds the saved discount definitions, and zeroing
      // their value would make every preset discount worthless after one sale.
      item['isSelected'] = false;
      item['quantity'] = 1;
    }
  }

  /// Returns a message for every product the cart asks more of than is in
  /// stock. Lines for the same product are added together first.
  List<String> _stockProblems() {
    final List selected = Cart.cart
        .where((item) => item is Map && item['isSelected'] == true)
        .toList();
    return StockHelper.shortages(StockHelper.deductMoves(selected));
  }

  /// Uses up one "limited uses" discount per completed sale, but only when the
  /// discount was actually applicable to that sale.
  void _consumeDiscountUses(List appliedDiscounts, double saleSubtotal) {
    for (final applied in appliedDiscounts) {
      if (applied is! Map) continue;
      if (ProductPricingHelper.expiryTypeFor(applied) != 'limited') continue;
      if (ProductPricingHelper.isDiscountExpired(applied)) continue;
      if (!ProductPricingHelper.meetsMinSpend(applied, saleSubtotal)) continue;

      final String barcode = (applied['barcode']?.toString() ?? '')
          .trim()
          .toLowerCase();
      if (barcode.isEmpty) continue;

      final int index = Discounts.discounts.indexWhere(
        (d) =>
            d is Map &&
            (d['barcode']?.toString() ?? '').trim().toLowerCase() == barcode,
      );
      if (index == -1 || Discounts.discounts[index] is! Map) continue;

      final Map target = Discounts.discounts[index] as Map;
      final int uses = ProductPricingHelper.remainingUsesFor(target);
      target['remainingUses'] = uses > 0 ? uses - 1 : 0;
    }
  }

  void _deductStockFromProducts(List soldItems) {
    StockHelper.apply(StockHelper.deductMoves(soldItems));
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// This till's sale number for today (other tills count separately; their
  /// receipt numbers carry a different device code, so they never clash).
  int _getTodaySaleSequence(DateTime now) {
    final String device = LocalStore.instance.deviceId;
    int highest = 0;
    for (final dynamic sale in History.historyNotifier.value) {
      if (sale is! Map || sale['deviceId'] != device) continue;
      final dynamic at = sale['completedAt'];
      if (at is! DateTime || !_isSameDay(at, now)) continue;
      final String number = sale['receiptNumber']?.toString() ?? '';
      final int seq =
          int.tryParse(number.substring(number.lastIndexOf('-') + 1)) ?? 0;
      if (seq > highest) highest = seq;
    }
    return highest + 1;
  }

  ({String receiptNumber, String receiptBarcode, String saleId})
  _generateReceiptIdentifiers(DateTime dateTime) {
    return SyncLogic.receiptIdentifiers(
      at: dateTime,
      prefix: CustomTexts.storeNamePrefix,
      deviceId: LocalStore.instance.deviceId,
      sequence: _getTodaySaleSequence(dateTime),
    );
  }

  Map<String, dynamic> _buildSaleRecord(
    DateTime now, {
    required double amountTendered,
    required String paymentMethod,
  }) {
    final identifiers = _generateReceiptIdentifiers(now);

    // Each product line records what the customer actually paid for it
    // (its share of cart discounts and tax), so refunds and replacements
    // later return exactly that amount.
    final List soldItems = ProductPricingHelper.withPaidAmounts(
      Cart.cart
          .where((item) => item is Map && item['isSelected'] == true)
          .toList(),
      grandTotal: _grandTotal,
      tax: _tax,
    );

    final List appliedDiscounts = Cart.cart
        .where(
          (item) =>
              item is Map && item['isSelected'] == true && _isDiscountRow(item),
        )
        .map((d) => Map<String, dynamic>.from(d as Map))
        .toList();

    final Map<String, dynamic> sale = {
      'id': identifiers.saleId,
      'receiptNumber': identifiers.receiptNumber,
      'receiptBarcode': identifiers.receiptBarcode,
      'revision': 0,
      'completedAt': now,
      'updatedAt': now.toIso8601String(),
      'items': soldItems,
      'discountsList': appliedDiscounts,
      'subtotal': _subtotal,
      'discounts': _discounts,
      'tax': _tax,
      'taxRate': Amounts.defaultTax,
      // Receipts of this sale always show the tax the way it was charged.
      'taxIncluded': Amounts.taxIncluded,
      // The till that took the money (for its cash drawer and receipt ids).
      'deviceId': LocalStore.instance.deviceId,
      'deviceName': TillService.instance.activeTillName,
      'tillId': TillStamp.currentId,
      'tillName': TillStamp.currentName,
      'grandTotal': _grandTotal,
      'amountTendered': amountTendered,
      'paymentMethod': paymentMethod,
    };
    Membership.stampSale(sale);
    return sale;
  }

  Future<void> _completeSale(
    double amountTendered,
    String paymentMethod, {
    List<TenderPart>? tenders,
  }) async {
    // A Bronze / Gold card being bought needs the member it is for.
    final MemberTier? cardTier = Membership.cardTierIn(Cart.cart);
    if (cardTier != null && Cart.member == null) {
      final bool linked = await linkMemberForCard(context, cardTier);
      if (!mounted) return;
      if (!linked) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Link a member to sell a ${cardTier.label} card '
              '(or remove the card from the cart).',
            ),
          ),
        );
        return;
      }
      _update(_recomputeCartTotals);
    }
    // The card must be an upgrade for the member on the sale.
    if (cardTier != null) {
      final String? problem = Membership.cardPurchaseProblem(
        Cart.member,
        cardTier,
      );
      if (problem != null) {
        _cardRefused(
          '$problem Remove the ${cardTier.label} card to finish '
          'the sale.',
        );
        return;
      }
    }

    final List<String> stockProblems = _stockProblems();
    if (stockProblems.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Not enough stock: ${stockProblems.join('; ')}'),
          duration: const Duration(seconds: 4),
        ),
      );
      return;
    }

    // Split tenders must add up to the total (checked again here: the cart
    // may have changed).
    if (tenders != null) {
      final String? problem = SalePayments.validate(tenders, _grandTotal);
      if (problem != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(problem)));
        return;
      }
    }

    // Due Payment: the customer pays later. Ask who owes it.
    final bool due = tenders == null && DuePayments.isMethod(paymentMethod);
    DueCustomer? customer;
    if (due) {
      customer = await showDueCustomerDialog(context, amount: _grandTotal);
      if (!mounted || customer == null) return;
    }

    final double tendered = due ? 0.0 : amountTendered;
    final DateTime now = DateTime.now();
    // An unknown item dated earlier (a sale made while the app was off, or
    // from home) dates the whole sale; its receipt number is from that day.
    final DateTime? soldAt = UnknownItems.saleDateFor(Cart.cart, now);
    final Map<String, dynamic> saleRecord = _buildSaleRecord(
      soldAt ?? now,
      amountTendered: tendered,
      paymentMethod: paymentMethod,
    );
    if (soldAt != null) {
      UnknownItems.backdate(saleRecord, soldAt: soldAt, recordedAt: now);
    }
    if (tenders != null) SalePayments.write(saleRecord, tenders);
    if (customer != null) {
      DuePayments.stamp(saleRecord, name: customer.name, phone: customer.phone);
    }
    // Customer displays switch to "thank you" (before the cart is cleared,
    // while members-only discounts are still recognised).
    CustomerDisplay.instance.publishSale(saleRecord);
    final List soldItems = (saleRecord['items'] as List?) ?? const [];
    final List appliedDiscounts =
        (saleRecord['discountsList'] as List?) ?? const [];
    final double saleSubtotal =
        (saleRecord['subtotal'] as num?)?.toDouble() ?? 0.0;

    // The member now holds the card that was bought.
    final Map<String, dynamic>? buyer = Cart.member;
    String? upgraded;
    if (cardTier != null && buyer != null) {
      final Map<String, dynamic> member =
          Membership.findById(buyer[Membership.idKey]?.toString() ?? '') ??
          buyer;
      Membership.expireIfDue(member);
      final MemberTier before = Membership.tierOf(member);
      if (Membership.upgrade(member, cardTier)) {
        final String until = Membership.formatDay(
          Membership.expiresAt(member)!,
        );
        upgraded = before == cardTier
            ? "${member['name']}'s ${cardTier.label} card is renewed "
                  'until $until.'
            : '${member['name']} is now a ${cardTier.label} member '
                  'until $until.';
      }
    }

    _update(() {
      History.historyNotifier.value = [
        saleRecord,
        ...History.historyNotifier.value,
      ];
      _consumeDiscountUses(appliedDiscounts, saleSubtotal);
      _deductStockFromProducts(soldItems);
      _resetItems(Products.products);
      _resetItems(Discounts.discounts);
      Cart.cart.clear();
      Cart.member = null;
      Cart.defaultDiscountApplied = false;
      _subtotal = 0.0;
      _discounts = 0.0;
      _tax = 0.0;
      _grandTotal = 0.0;
      _activeCart = 0;
    });
    if (upgraded != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(upgraded)));
    }
    AppData.instance.saveSoon();
    AppData.instance.saveCartSoon();

    // Print straight away when the till is set up to do so.
    if (PrinterSettingsStore.current.autoPrint) {
      final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
      ReceiptPrinter.instance
          .printSale(
            saleRecord,
            amountTendered: tendered,
            fallbackPaymentMethod: paymentMethod,
          )
          .then((result) {
            if (!result.success) {
              messenger.showSnackBar(SnackBar(content: Text(result.message)));
            }
          });
    }

    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        contentPadding: const EdgeInsets.all(8),
        content: SizedBox(
          width: kIsWeb ? 380 : double.maxFinite,
          child: SingleChildScrollView(
            child: PrintReceiptWidget(
              sale: saleRecord,
              buttonLabel: 'Print Receipt',
              amountTendered: tendered,
              paymentMethod: paymentMethod,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }
}
