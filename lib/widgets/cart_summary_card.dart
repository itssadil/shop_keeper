import 'package:flutter/material.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/amounts.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/payments/split_payment.dart';
import 'package:shopkeeper/payments/split_payment_dialog.dart';
import 'package:shopkeeper/payments/vouchers.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/theme/app_theme.dart';

class CartSummaryCard extends StatefulWidget {
  final double subtotal;
  final double discounts;
  final double tax;
  final double grandTotal;
  final VoidCallback? onCartUpdated;
  final void Function(double amountTendered, String paymentMethod)
  onCompleteSale;

  /// Pays with several tenders (and gift vouchers / store credit).
  final void Function(List<TenderPart> tenders)? onCompleteSplitSale;

  const CartSummaryCard({
    super.key,
    required this.subtotal,
    required this.discounts,
    required this.tax,
    required this.grandTotal,
    this.onCartUpdated,
    required this.onCompleteSale,
    this.onCompleteSplitSale,
  });

  @override
  State<CartSummaryCard> createState() => _CartSummaryCardState();
}

class _CartSummaryCardState extends State<CartSummaryCard> {
  final TextEditingController _tenderedController = TextEditingController();
  final TextEditingController _extraDiscountController =
      TextEditingController();

  late String _selectedPaymentMethod;
  bool _extraIsPercent = false;
  bool _userEditedTendered = false;

  @override
  void initState() {
    super.initState();
    // Only the store's enabled methods; Cash first when it is one.
    _selectedPaymentMethod = PaymentMethods.methods.contains('Cash')
        ? 'Cash'
        : PaymentMethods.methods.first;
    // Methods changed in Profile (or on another device): refresh.
    PaymentMethods.notifier.addListener(_onMethodsChanged);
    _syncAdditionalDiscountFromCart();
    _tenderedController.text = widget.grandTotal.toStringAsFixed(2);
  }

  @override
  void didUpdateWidget(covariant CartSummaryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAdditionalDiscountFromCart();
    if (!_userEditedTendered &&
        (oldWidget.grandTotal - widget.grandTotal).abs() > 0.001) {
      _tenderedController.text = widget.grandTotal.toStringAsFixed(2);
    }
  }

  void _onMethodsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    PaymentMethods.notifier.removeListener(_onMethodsChanged);
    _tenderedController.dispose();
    _extraDiscountController.dispose();
    super.dispose();
  }

  bool _isAdditionalDiscountItem(dynamic item) {
    if (item is! Map) return false;
    final String barcode = (item['barcode']?.toString() ?? '')
        .trim()
        .toLowerCase();
    return barcode == Discounts.additionalDiscountBarcode ||
        barcode == 'discount' ||
        item['name'] == 'Additional Discount';
  }

  void _syncAdditionalDiscountFromCart() {
    final existing = Cart.cart.cast<dynamic>().firstWhere(
      (item) => _isAdditionalDiscountItem(item) && item['isSelected'] == true,
      orElse: () => null,
    );

    if (existing is Map) {
      final String type = (existing['discountType']?.toString() ?? '')
          .toLowerCase()
          .trim();
      _extraIsPercent =
          type == 'percentages' || type == 'percentage' || type == 'percent';
      final double val = (existing['discountValue'] as num?)?.toDouble() ?? 0.0;
      final String formatted = val > 0
          ? (val % 1 == 0 ? val.toStringAsFixed(0) : val.toString())
          : '';
      // Compare numerically so a half-typed value like "5." or "5.50" is not
      // rewritten under the user's cursor while they are still typing.
      final double typed =
          double.tryParse(_extraDiscountController.text.trim()) ?? 0.0;
      if ((typed - val).abs() > 0.0001) {
        _extraDiscountController.text = formatted;
      }
    } else if ((double.tryParse(_extraDiscountController.text.trim()) ?? 0.0) >
        0) {
      // The discount was removed elsewhere (e.g. sale completed): clear the
      // field. Text that parses to zero, like "0" or "0.", is mid-typing.
      _extraDiscountController.clear();
    }
  }

  void _applyAdditionalDiscount() {
    final double rawVal =
        double.tryParse(_extraDiscountController.text.trim()) ?? 0.0;
    final double clampedVal = rawVal < 0
        ? 0.0
        : (_extraIsPercent ? rawVal.clamp(0.0, 100.0) : rawVal);

    Cart.cart.removeWhere((item) => _isAdditionalDiscountItem(item));

    if (clampedVal > 0) {
      Map<String, dynamic> template = {
        'type': 'discount',
        'name': 'Additional Discount',
        'barcode': Discounts.additionalDiscountBarcode,
        'minSpend': 0.0,
        'quantity': 1,
      };

      final foundTemplate = Discounts.discounts.cast<dynamic>().firstWhere(
        (d) => _isAdditionalDiscountItem(d),
        orElse: () => null,
      );
      if (foundTemplate is Map) {
        template = Map<String, dynamic>.from(foundTemplate);
      }

      template['type'] = 'discount';
      template['name'] = 'Additional Discount';
      template['barcode'] = Discounts.additionalDiscountBarcode;
      template['minSpend'] = ProductPricingHelper.minSpendFor(template);
      template['discountType'] = _extraIsPercent ? 'percentages' : 'amount';
      template['discountValue'] = clampedVal;
      template['quantity'] = 1;
      template['isSelected'] = true;

      Cart.cart.add(template);
    }

    setState(() {
      _userEditedTendered = false;
    });
    widget.onCartUpdated?.call();
  }

  void _clearAdditionalDiscount() {
    _extraDiscountController.clear();
    Cart.cart.removeWhere((item) => _isAdditionalDiscountItem(item));
    setState(() {
      _userEditedTendered = false;
    });
    widget.onCartUpdated?.call();
  }

  void _setQuickCash(double amount) {
    _tenderedController.text = amount.toStringAsFixed(2);
    setState(() => _userEditedTendered = true);
  }

  List<String> _ineligibleDiscountMessages(String currency) {
    final List<String> messages = [];
    for (final item in Cart.cart) {
      if (item is! Map || item['isSelected'] == false) continue;
      if (!ProductPricingHelper.isDiscountRow(item)) continue;
      final double minSpend = ProductPricingHelper.minSpendFor(item);
      if (minSpend > 0 &&
          !ProductPricingHelper.meetsMinSpend(item, widget.subtotal)) {
        final String dName = item['name']?.toString() ?? 'Discount';
        messages.add(
          '$dName requires min spend $currency${minSpend.toStringAsFixed(2)}',
        );
      }
    }
    return messages;
  }

  Widget _buildAmountRow({
    required String label,
    required String value,
    Color? valueColor,
    bool isBold = false,
    double fontSize = 13,
  }) {
    final p = context.pal;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: isBold ? FontWeight.bold : FontWeight.w500,
              color: isBold ? p.primary : p.textPrimary,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: isBold ? FontWeight.bold : FontWeight.w600,
              color: valueColor ?? (isBold ? p.primary : p.textPrimary),
            ),
          ),
        ],
      ),
    );
  }

  /// "Gold Discount (-20%)": the part of the discounts that comes from the
  /// verified member's tier price, shown under Discounts.
  List<Widget> _memberDiscountRows(String currency) {
    MemberTier? tier;
    double amount = 0;
    final Set<double> percents = {};
    for (final dynamic line in Cart.cart) {
      if (line is! Map || line['isSelected'] == false) continue;
      final MemberTier? t = Membership.lineTier(line);
      if (t == null) continue;
      final double off = ProductPricingHelper.lineDiscountAmount(line);
      if (off <= 0) continue;
      tier = t;
      amount += off;
      if (ProductPricingHelper.isPercentageType(
        line['discountType']?.toString(),
      )) {
        percents.add(ProductPricingHelper.shownPercent(line));
      }
    }
    if (tier == null || amount <= 0) return const [];
    final String pct = percents.length == 1
        ? ' (-${percents.single.toStringAsFixed(percents.single % 1 == 0 ? 0 : 1)}%)'
        : '';
    return [
      KeyedSubtree(
        key: const ValueKey('tier-discount-row'),
        child: _buildAmountRow(
          label: '  ${tier.discountLabel}$pct',
          value: '-$currency${amount.toStringAsFixed(2)}',
          valueColor: context.pal.success,
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String currency = Currencies.selectedSymbol;
    final List<String> ineligibleMsgs = _ineligibleDiscountMessages(currency);

    final List<String> availableMethods = PaymentMethods.methods;
    final String activeMethod =
        availableMethods.contains(_selectedPaymentMethod)
        ? _selectedPaymentMethod
        : availableMethods.first;

    final bool isCash = activeMethod.toLowerCase() == 'cash';
    final bool voucherPicked =
        widget.onCompleteSplitSale != null &&
        Vouchers.isVoucherLikeMethod(activeMethod);
    Future<void> openSplit() async {
      final List<TenderPart>? parts = await showSplitPayment(
        context,
        total: widget.grandTotal,
        memberId: Cart.member?[Membership.idKey]?.toString() ?? '',
      );
      if (parts != null) widget.onCompleteSplitSale!(parts);
    }

    final double parsedTendered =
        double.tryParse(_tenderedController.text.trim()) ?? 0.0;
    final bool isShortCash =
        isCash && (parsedTendered + 0.0001) < widget.grandTotal;
    final double effectiveTendered = isCash
        ? parsedTendered
        : widget.grandTotal;
    final double changeDue = isCash && (parsedTendered - widget.grandTotal) > 0
        ? (parsedTendered - widget.grandTotal)
        : 0.0;

    final double nextFive = ((widget.grandTotal / 5).ceil() * 5).toDouble();
    final double nextTen = ((widget.grandTotal / 10).ceil() * 10).toDouble();

    return SurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CustomTexts.titleText(
            title: 'Order Summary',
            fontSize: 15,
            isLightColor: false,
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: p.surfaceAlt,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.border),
            ),
            child: Column(
              children: [
                _buildAmountRow(
                  label: 'Subtotal',
                  value: '$currency${widget.subtotal.toStringAsFixed(2)}',
                ),
                _buildAmountRow(
                  label: 'Discounts',
                  value: '-$currency${widget.discounts.toStringAsFixed(2)}',
                  valueColor: widget.discounts > 0 ? p.success : null,
                ),
                ..._memberDiscountRows(currency),
                _buildAmountRow(
                  label: ProductPricingHelper.taxLineLabel(
                    Amounts.defaultTax,
                    included: Amounts.taxIncluded,
                    word: 'Tax',
                  ),
                  value: '$currency${widget.tax.toStringAsFixed(2)}',
                ),
                const Divider(height: 14),
                _buildAmountRow(
                  label: 'GRAND TOTAL',
                  value: '$currency${widget.grandTotal.toStringAsFixed(2)}',
                  isBold: true,
                  fontSize: 16,
                ),
              ],
            ),
          ),
          if (ineligibleMsgs.isNotEmpty) ...[
            const SizedBox(height: 8),
            ...ineligibleMsgs.map(
              (msg) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  msg,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: p.warning,
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: p.surfaceAlt,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Additional Discount',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: p.textMuted,
                      ),
                    ),
                    Row(
                      children: [
                        ChoiceChip(
                          label: Text(
                            currency,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: !_extraIsPercent
                                  ? p.onPrimary
                                  : p.textPrimary,
                            ),
                          ),
                          selected: !_extraIsPercent,
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          selectedColor: p.primary,
                          onSelected: (_) {
                            setState(() => _extraIsPercent = false);
                            _applyAdditionalDiscount();
                          },
                        ),
                        const SizedBox(width: 6),
                        ChoiceChip(
                          label: Text(
                            '%',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: _extraIsPercent
                                  ? p.onPrimary
                                  : p.textPrimary,
                            ),
                          ),
                          selected: _extraIsPercent,
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          selectedColor: p.primary,
                          onSelected: (_) {
                            setState(() => _extraIsPercent = true);
                            _applyAdditionalDiscount();
                          },
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _extraDiscountController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) => _applyAdditionalDiscount(),
                  decoration: InputDecoration(
                    hintText: _extraIsPercent
                        ? 'Enter % (e.g. 10)'
                        : 'Enter amount (e.g. 5.00)',
                    prefixText: _extraIsPercent ? '' : '$currency ',
                    suffixText: _extraIsPercent ? '%' : '',
                    suffixIcon: _extraDiscountController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: _clearAdditionalDiscount,
                          )
                        : null,
                    filled: true,
                    fillColor: p.surface,
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'Payment Method',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: p.textMuted,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: availableMethods.map((method) {
              final bool selected = method == activeMethod;
              return ChoiceChip(
                selected: selected,
                showCheckmark: false,
                avatar: Icon(
                  PaymentMethods.iconFor(method),
                  size: 16,
                  color: selected ? p.onPrimary : p.primary,
                ),
                label: Text(method),
                labelStyle: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: selected ? p.onPrimary : p.textPrimary,
                ),
                selectedColor: p.primary,
                backgroundColor: p.surfaceAlt,
                side: BorderSide(color: selected ? p.primary : p.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                onSelected: (_) {
                  setState(() {
                    _selectedPaymentMethod = method;
                    if (method.toLowerCase() == 'cash' &&
                        !_userEditedTendered) {
                      _tenderedController.text = widget.grandTotal
                          .toStringAsFixed(2);
                    }
                  });
                },
              );
            }).toList(),
          ),
          if (isCash) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: p.surfaceAlt,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _tenderedController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) =>
                        setState(() => _userEditedTendered = true),
                    decoration: InputDecoration(
                      labelText: 'Cash Tendered',
                      prefixText: '$currency ',
                      prefixStyle: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: p.textPrimary,
                      ),
                      suffixIcon: _tenderedController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () {
                                _tenderedController.clear();
                                setState(() => _userEditedTendered = true);
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: p.surface,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          'Exact ($currency${widget.grandTotal.toStringAsFixed(2)})',
                          style: const TextStyle(fontSize: 11),
                        ),
                        onPressed: () => _setQuickCash(widget.grandTotal),
                      ),
                      if (nextFive > widget.grandTotal)
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            '$currency${nextFive.toStringAsFixed(0)}',
                            style: const TextStyle(fontSize: 11),
                          ),
                          onPressed: () => _setQuickCash(nextFive),
                        ),
                      if (nextTen > widget.grandTotal && nextTen != nextFive)
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            '$currency${nextTen.toStringAsFixed(0)}',
                            style: const TextStyle(fontSize: 11),
                          ),
                          onPressed: () => _setQuickCash(nextTen),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: p.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Change Due',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '$currency${changeDue.toStringAsFixed(2)}',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: p.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (isShortCash) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Cash tendered is less than total ($currency${widget.grandTotal.toStringAsFixed(2)}).',
                      style: TextStyle(
                        fontSize: 11,
                        color: p.danger,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (widget.onCompleteSplitSale != null) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const Key('split-payment'),
              onPressed: widget.grandTotal <= 0 ? null : openSplit,
              icon: const Icon(Icons.call_split_rounded, size: 18),
              label: const Text('Split payment / gift voucher'),
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            height: 46,
            child: voucherPicked
                // A "Gift Voucher" style method: check and use a real
                // voucher (and take any rest another way) instead of
                // completing the sale on the name alone.
                ? ElevatedButton.icon(
                    key: const Key('voucher-checkout'),
                    onPressed: widget.grandTotal <= 0 ? null : openSplit,
                    icon: const Icon(Icons.card_giftcard_rounded),
                    label: const Text('Enter voucher code'),
                  )
                : ElevatedButton.icon(
                    onPressed: isShortCash
                        ? null
                        : () => widget.onCompleteSale(
                            effectiveTendered,
                            activeMethod,
                          ),
                    icon: const Icon(Icons.receipt_long),
                    label: const Text('Print Receipt & Complete Sale'),
                  ),
          ),
        ],
      ),
    );
  }
}
