import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/amounts.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_colors.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

class CartSummaryCard extends StatefulWidget {
  final double subtotal;
  final double discounts;
  final double tax;
  final double grandTotal;
  final VoidCallback? onCartUpdated;
  final void Function(double amountTendered, String paymentMethod)
  onCompleteSale;

  const CartSummaryCard({
    super.key,
    required this.subtotal,
    required this.discounts,
    required this.tax,
    required this.grandTotal,
    this.onCartUpdated,
    required this.onCompleteSale,
  });

  @override
  State<CartSummaryCard> createState() => _CartSummaryCardState();
}

class _CartSummaryCardState extends State<CartSummaryCard> {
  final TextEditingController _tenderedController = TextEditingController();
  final TextEditingController _extraDiscountController = TextEditingController();

  late String _selectedPaymentMethod;
  bool _extraIsPercent = false;
  bool _userEditedTendered = false;

  @override
  void initState() {
    super.initState();
    _selectedPaymentMethod = PaymentMethods.methods.contains('Cash')
        ? 'Cash'
        : (PaymentMethods.methods.isNotEmpty
        ? PaymentMethods.methods.first
        : 'Cash');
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

  @override
  void dispose() {
    _tenderedController.dispose();
    _extraDiscountController.dispose();
    super.dispose();
  }

  bool _isAdditionalDiscountItem(dynamic item) {
    if (item is! Map) return false;
    final String barcode =
    (item['barcode']?.toString() ?? '').trim().toLowerCase();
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
      final String type =
      (existing['discountType']?.toString() ?? '').toLowerCase().trim();
      _extraIsPercent = type == 'percentages' ||
          type == 'percentage' ||
          type == 'percent';
      final double val =
          (existing['discountValue'] as num?)?.toDouble() ?? 0.0;
      final String formatted = val > 0
          ? (val % 1 == 0 ? val.toStringAsFixed(0) : val.toString())
          : '';
      if (_extraDiscountController.text != formatted) {
        _extraDiscountController.text = formatted;
      }
    } else if (_extraDiscountController.text.isNotEmpty) {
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

  IconData _iconForMethod(String method) {
    switch (method.toLowerCase()) {
      case 'cash':
        return Icons.payments_outlined;
      case 'bkash':
        return Icons.phone_android;
      case 'card':
        return Icons.credit_card;
      default:
        return Icons.account_balance_outlined;
    }
  }

  String _formatTaxRateLabel(double rate) {
    final double percent = rate * 100;
    final bool isWholeNumber = percent == percent.roundToDouble();
    return isWholeNumber
        ? '${percent.round()}%'
        : '${percent.toStringAsFixed(1)}%';
  }

  List<String> _ineligibleDiscountMessages(String currency) {
    final List<String> messages = [];
    for (final item in Cart.cart) {
      if (item is! Map || item['isSelected'] == false) continue;
      if (!ProductPricingHelper.isDiscountRow(item)) continue;
      final double minSpend = ProductPricingHelper.minSpendFor(item);
      if (minSpend > 0 && !ProductPricingHelper.meetsMinSpend(item, widget.subtotal)) {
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
              color: isBold ? CustomColors.primaryColor : Colors.black87,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: isBold ? FontWeight.bold : FontWeight.w600,
              color: valueColor ??
                  (isBold ? CustomColors.primaryColor : Colors.black87),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final String currency = Currencies.selectedSymbol;
    final String taxLabel = _formatTaxRateLabel(Amounts.defaultTax);
    final List<String> ineligibleMsgs = _ineligibleDiscountMessages(currency);

    final List<String> availableMethods = PaymentMethods.methods.isNotEmpty
        ? PaymentMethods.methods
        : ['Cash'];
    final String activeMethod = availableMethods.contains(_selectedPaymentMethod)
        ? _selectedPaymentMethod
        : availableMethods.first;

    final bool isCash = activeMethod.toLowerCase() == 'cash';
    final double parsedTendered =
        double.tryParse(_tenderedController.text.trim()) ?? 0.0;
    final bool isShortCash =
        isCash && (parsedTendered + 0.0001) < widget.grandTotal;
    final double effectiveTendered =
    isCash ? parsedTendered : widget.grandTotal;
    final double changeDue =
    isCash && (parsedTendered - widget.grandTotal) > 0
        ? (parsedTendered - widget.grandTotal)
        : 0.0;

    final double nextFive = ((widget.grandTotal / 5).ceil() * 5).toDouble();
    final double nextTen = ((widget.grandTotal / 10).ceil() * 10).toDouble();

    return Card(
      margin: EdgeInsets.zero,
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(14),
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
                color: Colors.grey.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.grey.shade200),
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
                    valueColor:
                    widget.discounts > 0 ? Colors.green.shade700 : null,
                  ),
                  _buildAmountRow(
                    label: 'Tax ($taxLabel)',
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
                      color: Colors.orange.shade800,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.grey.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.grey.shade200),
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
                          color: Colors.grey.shade700,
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
                                    ? Colors.white
                                    : Colors.black87,
                              ),
                            ),
                            selected: !_extraIsPercent,
                            showCheckmark: false,
                            visualDensity: VisualDensity.compact,
                            selectedColor: CustomColors.primaryColor,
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
                                    ? Colors.white
                                    : Colors.black87,
                              ),
                            ),
                            selected: _extraIsPercent,
                            showCheckmark: false,
                            visualDensity: VisualDensity.compact,
                            selectedColor: CustomColors.primaryColor,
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
                    keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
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
                      fillColor: Colors.white,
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
                color: Colors.grey.shade700,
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
                    _iconForMethod(method),
                    size: 16,
                    color: selected ? Colors.white : CustomColors.primaryColor,
                  ),
                  label: Text(method),
                  labelStyle: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.white : Colors.black87,
                  ),
                  selectedColor: CustomColors.primaryColor,
                  backgroundColor: Colors.grey.shade100,
                  side: BorderSide(
                    color: selected
                        ? CustomColors.primaryColor
                        : Colors.grey.shade300,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  onSelected: (_) {
                    setState(() {
                      _selectedPaymentMethod = method;
                      if (method.toLowerCase() == 'cash' &&
                          !_userEditedTendered) {
                        _tenderedController.text =
                            widget.grandTotal.toStringAsFixed(2);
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
                  color: Colors.grey.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _tenderedController,
                      keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) =>
                          setState(() => _userEditedTendered = true),
                      decoration: InputDecoration(
                        labelText: 'Cash Tendered',
                        prefixText: '$currency ',
                        prefixStyle: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: Colors.black87,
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
                        fillColor: Colors.white,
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
                        color: CustomColors.primaryColor.withValues(alpha: 0.08),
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
                              color: CustomColors.primaryColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (isShortCash) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Cash tendered is less than total ($currency${widget.grandTotal.toStringAsFixed(2)}).',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.red,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            SizedBox(
              height: 46,
              child: ElevatedButton.icon(
                onPressed: isShortCash
                    ? null
                    : () => widget.onCompleteSale(
                  effectiveTendered,
                  activeMethod,
                ),
                icon: const Icon(Icons.receipt_long),
                label: const Text('Print Receipt & Complete Sale'),
                style: ElevatedButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}