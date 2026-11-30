import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/printing/receipt_printer.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/amounts.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/product_promo_helper.dart';

class PrintReceiptWidget extends StatelessWidget {
  final Map<String, dynamic> sale;
  final String buttonLabel;
  final IconData buttonIcon;
  final String cashierName;
  final String tillId;
  final String paymentMethod;
  final double? amountTendered;
  final Future<void> Function(Map<String, dynamic> sale)? onPrint;

  const PrintReceiptWidget({
    super.key,
    required this.sale,
    this.buttonLabel = 'Print Receipt',
    this.buttonIcon = Icons.print,
    this.cashierName = '',
    this.tillId = '',
    this.paymentMethod = 'Cash',
    this.amountTendered,
    this.onPrint,
  });

  String _padTwoDigits(int number) => number.toString().padLeft(2, '0');

  DateTime? _parseDate(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw.toLocal();
    if (raw is int) return DateTime.fromMillisecondsSinceEpoch(raw).toLocal();
    return DateTime.tryParse(raw.toString())?.toLocal();
  }

  String _formatReceiptDate(DateTime dateTime) =>
      '${_padTwoDigits(dateTime.day)}/${_padTwoDigits(dateTime.month)}/${dateTime.year} ${_padTwoDigits(dateTime.hour)}:${_padTwoDigits(dateTime.minute)}';

  String _formatCurrency(double value, String currency) =>
      '$currency${value.toStringAsFixed(2)}';

  String _formatTaxRateLabel(double rate) {
    final double percent = rate * 100;
    final bool isWholeNumber = percent == percent.roundToDouble();
    return isWholeNumber
        ? '${percent.round()}%'
        : '${percent.toStringAsFixed(1)}%';
  }

  bool _isFreeItemType(String? type) {
    final String normalized = (type ?? '').toLowerCase().trim();
    return normalized == 'free item' || normalized == 'free';
  }

  bool _isRefundedSale() {
    if (sale['isRefunded'] == true) return true;
    final String status = (sale['status'] ?? sale['paymentStatus'] ?? '')
        .toString()
        .toLowerCase();
    return status == 'refund' || status == 'refunded';
  }

  bool _isVoidedSale() {
    if (sale['isVoided'] == true) return true;
    final String status =
    (sale['status'] ?? sale['paymentStatus'] ?? '').toString().toLowerCase();
    return status == 'void' || status == 'voided';
  }


  /// Selling price (`price` / `sellingPrice`) minus discount (never uses `ogPrice`).
  double _sellingMinusDiscountUnitPrice(Map rawItem) {
    final double sellingPrice = ProductPricingHelper.toDouble(
      rawItem['price'] ?? rawItem['sellingPrice'],
    );
    final String discountType =
        (rawItem['discountType'] ?? rawItem['discount'] ?? '').toString();
    final double discountVal = ProductPricingHelper.toDouble(
      rawItem['discountValue'] ?? rawItem['discount'],
    );

    if (discountVal > 0) {
      if (ProductPricingHelper.isPercentageType(discountType)) {
        return (sellingPrice - sellingPrice * (discountVal / 100.0)).clamp(
          0.0,
          sellingPrice,
        );
      }
      return (sellingPrice - discountVal).clamp(0.0, sellingPrice);
    }

    final double helperUnit = ProductPricingHelper.unitFinalPrice(rawItem);
    return helperUnit > 0 ? helperUnit : sellingPrice;
  }

  /// Prints with the printer chosen in Printer settings (system dialog,
  /// Bluetooth or network thermal printer), unless a custom [onPrint] is set.
  Future<void> _triggerPrint(BuildContext context) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    String message;
    if (onPrint != null) {
      await onPrint!(sale);
      message = 'Receipt sent to the printer.';
    } else {
      final PrintResult result = await ReceiptPrinter.instance.printSale(
        sale,
        amountTendered: amountTendered,
        fallbackPaymentMethod: paymentMethod,
      );
      message = result.message;
    }
    messenger.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
    );
  }

  Future<void> _sharePdf(BuildContext context) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      await ReceiptPrinter.instance.shareSalePdf(sale);
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not create the PDF: $e')),
      );
    }
  }

  Widget _thermalRule({double vertical = 6, bool solid = false}) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: vertical),
      child: solid
          ? Container(height: 1.4, color: Colors.black87)
          : LayoutBuilder(
              builder: (context, constraints) {
                const double dashW = 4;
                const double gapW = 3;
                final int dashes = (constraints.maxWidth / (dashW + gapW))
                    .floor()
                    .clamp(1, 200);
                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: List.generate(
                    dashes,
                    (_) => Container(
                      width: dashW,
                      height: 1,
                      color: Colors.grey.shade400,
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _buildReceiptDetailRow(
    String label,
    String value, {
    bool isBold = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: isBold ? 14 : 12,
                color: isBold ? Colors.black : Colors.grey.shade800,
                fontWeight: isBold ? FontWeight.w900 : FontWeight.w500,
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: isBold ? 15 : 12,
              color: isBold ? Colors.black : Colors.grey.shade900,
              fontWeight: isBold ? FontWeight.w900 : FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRefundOrVoidSeal(String label) {
    return Align(
      alignment: Alignment.center,
      child: Container(
        margin: const EdgeInsets.only(top: 6, bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.red.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: Colors.red.shade700, width: 1.8),
        ),
        child: Text(
          label.toUpperCase(),
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.red.shade700,
            fontSize: 11,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.2,
          ),
        ),
      ),
    );
  }


  String _formatLineTag(Map raw, String currency) {
    final String name = raw['name']?.toString() ?? 'Item';
    final int qty = ProductPricingHelper.safeQuantity(raw);
    final double lineTotal =
        _sellingMinusDiscountUnitPrice(raw) * (qty > 0 ? qty : 1);
    return '$name(x$qty)($currency${lineTotal.toStringAsFixed(0)})';
  }

  Widget _buildRefundEventCard({
    required Map<String, dynamic> event,
    required int refundNumber,
    required String currency,
  }) {
    final DateTime eventDate = _parseDate(event['date']) ?? DateTime.now();
    final List refundedItems = (event['items'] as List?) ?? const [];
    final double refundAmount = event['refundAmount'] != null
        ? ProductPricingHelper.toDouble(event['refundAmount'])
        : refundedItems.whereType().fold<double>(
            0.0,
            (sum, item) =>
                sum +
                _sellingMinusDiscountUnitPrice(item) *
                    ProductPricingHelper.safeQuantity(item),
          );

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.red.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'PARTIAL REFUND #$refundNumber',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.red.shade700,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                _formatReceiptDate(eventDate),
                style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
              ),
            ],
          ),
          if (refundedItems.isNotEmpty) ...[
            _thermalRule(vertical: 4),
            ...refundedItems.map((raw) {
              if (raw is! Map) return const SizedBox.shrink();
              final String name = raw['name']?.toString() ?? 'Item';
              final int qty = ProductPricingHelper.safeQuantity(raw);
              final double lineTotal =
                  _sellingMinusDiscountUnitPrice(raw) * (qty > 0 ? qty : 1);
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 1.5),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        '$name (x$qty)',
                        style: const TextStyle(fontSize: 10.5),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      _formatCurrency(lineTotal, currency),
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
          _thermalRule(vertical: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.red.shade50,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              'Refunded: ${_formatCurrency(refundAmount, currency)}',
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: Colors.red.shade700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRefundHistorySection(List refundEvents, String currency) {
    if (refundEvents.isEmpty) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.red.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.red.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'REFUND HISTORY',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w900,
              fontSize: 10.5,
              letterSpacing: 1.0,
              color: Colors.red.shade800,
            ),
          ),
          const SizedBox(height: 6),
          ...List.generate(
            refundEvents.length,
            (index) => _buildRefundEventCard(
              event: refundEvents[index],
              refundNumber: index + 1,
              currency: currency,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReplacementEventCard({
    required Map<String, dynamic> event,
    required int replacementNumber,
    required String currency,
  }) {
    final String eventReceiptNo = event['receiptNumber']?.toString() ?? '';
    final DateTime eventDate = _parseDate(event['date']) ?? DateTime.now();

    final List oldItems = (event['oldItems'] as List?) ?? const [];
    final List newItems = (event['newItems'] as List?) ?? const [];

    final double oldAmount = event['oldAmount'] != null
        ? ProductPricingHelper.toDouble(event['oldAmount'])
        : oldItems.whereType().fold<double>(
            0.0,
            (sum, item) =>
                sum +
                _sellingMinusDiscountUnitPrice(item) *
                    ProductPricingHelper.safeQuantity(item),
          );

    final double newAmount = event['newAmount'] != null
        ? ProductPricingHelper.toDouble(event['newAmount'])
        : newItems.whereType().fold<double>(
            0.0,
            (sum, item) =>
                sum +
                _sellingMinusDiscountUnitPrice(item) *
                    ProductPricingHelper.safeQuantity(item),
          );

    final int rowCount = oldItems.length > newItems.length
        ? oldItems.length
        : newItems.length;
    final int middleRowIndex = rowCount > 0 ? (rowCount ~/ 2) : 0;

    final double delta = newAmount - oldAmount;
    final String owedBy = (event['owedBy']?.toString() ?? '').toLowerCase();
    final bool isCustomerPaying =
        owedBy == 'customer' || (owedBy.isEmpty && delta > 0);
    final bool isStoreRefunding =
        owedBy == 'me' || (owedBy.isEmpty && delta < 0);

    final String summaryLine = isCustomerPaying
        ? 'Balance Due: ${_formatCurrency(delta.abs(), currency)}'
        : isStoreRefunding
        ? 'Refund Due: ${_formatCurrency(delta.abs(), currency)}'
        : 'Even Exchange: ${_formatCurrency(0.0, currency)}';

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'REP #$replacementNumber${eventReceiptNo.isNotEmpty ? ' • $eventReceiptNo' : ''}',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.black,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                _formatReceiptDate(eventDate),
                style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
              ),
            ],
          ),
          _thermalRule(vertical: 4),
          ...List.generate(rowCount, (idx) {
            final String leftText =
                idx < oldItems.length && oldItems[idx] is Map
                ? _formatLineTag(oldItems[idx] as Map, currency)
                : '';
            final String rightText =
                idx < newItems.length && newItems[idx] is Map
                ? _formatLineTag(newItems[idx] as Map, currency)
                : '';
            final String centerText = idx == middleRowIndex ? 'Replaced' : '';

            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 1.5),
              child: Row(
                children: [
                  Expanded(
                    flex: 4,
                    child: Text(
                      leftText,
                      style: const TextStyle(fontSize: 10.5),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Expanded(
                    flex: 3,
                    child: Text(
                      centerText,
                      textAlign: TextAlign.center,
                      softWrap: false,
                      maxLines: 1,
                      overflow: TextOverflow.visible,
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  ),
                  Expanded(
                    flex: 4,
                    child: Text(
                      rightText,
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 10.5),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            );
          }),
          _thermalRule(vertical: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'Amt ${_formatCurrency(oldAmount, currency)}',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  'Amt ${_formatCurrency(newAmount, currency)}',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.grey.shade100,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              summaryLine,
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: Colors.black,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReceiptChainHistory(List replacementEvents, String currency) {
    if (replacementEvents.isEmpty) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'REPLACEMENT HISTORY',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w900,
              fontSize: 10.5,
              letterSpacing: 1.0,
              color: Colors.black87,
            ),
          ),
          const SizedBox(height: 6),
          ...List.generate(
            replacementEvents.length,
            (index) => _buildReplacementEventCard(
              event: replacementEvents[index],
              replacementNumber: index + 1,
              currency: currency,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final String currency = Currencies.selectedSymbol;
    final List items =
        (sale['originalItems'] as List?) ??
        (sale['items'] as List?) ??
        const [];
    final List appliedDiscounts = (sale['discountsList'] as List?) ?? const [];
    final bool isRefunded = _isRefundedSale();
    final bool isVoided = _isVoidedSale();

    final String barcodeNumber = sale['receiptBarcode']?.toString() ?? '';
    final String receiptNumber =
        sale['originalReceiptNumber']?.toString() ??
        sale['receiptNumber']?.toString() ??
        (barcodeNumber.isNotEmpty
            ? '${CustomTexts.storeNamePrefix}$barcodeNumber'
            : 'N/A');
    final DateTime completedAt =
        _parseDate(sale['originalDate']) ??
        _parseDate(sale['completedAt']) ??
        DateTime.now();

    final double subtotal = ProductPricingHelper.toDouble(
      sale['originalSubtotal'] ?? sale['subtotal'],
    );
    final double discounts = ProductPricingHelper.toDouble(
      sale['originalDiscounts'] ?? sale['discounts'],
    );
    final double grandTotal = ProductPricingHelper.toDouble(
      sale['originalGrandTotal'] ?? sale['grandTotal'],
    );
    // Tax charged on this sale (added on top of subtotal − discounts).
    final double taxAmount = ProductPricingHelper.toDouble(
      sale['originalTax'] ?? sale['tax'],
    );

    final double tendered = sale['amountTendered'] != null
        ? ProductPricingHelper.toDouble(sale['amountTendered'])
        : (amountTendered ?? grandTotal);
    final double changeDue = (tendered - grandTotal) > 0
        ? (tendered - grandTotal)
        : 0.0;
    final String resolvedPaymentMethod =
        sale['paymentMethod']?.toString() ?? paymentMethod;
    final String resolvedCashier =
        sale['cashier']?.toString() ??
        [
          if (cashierName.isNotEmpty) cashierName,
          if (tillId.isNotEmpty) 'Till $tillId',
          if (cashierName.isEmpty && tillId.isEmpty)
            (sale['deviceName']?.toString() ?? ''),
        ].where((s) => s.isNotEmpty).join(' · ');

    // The rate this sale was charged at, not today's setting.
    final String taxRateLabel = _formatTaxRateLabel(
      ProductPricingHelper.taxRateOf(sale, fallback: Amounts.defaultTax),
    );

    final List refundEvents = [];
    final List rawRefunds = (sale['refundHistory'] as List?) ?? const [];
    for (final raw in rawRefunds) {
      if (raw is Map) {
        refundEvents.add(Map<String, dynamic>.from(raw));
      }
    }

    final List replacementEvents = [];
    final List rawReplacements =
        (sale['replacementHistory'] as List?) ?? const [];
    for (final raw in rawReplacements) {
      if (raw is Map) {
        replacementEvents.add(Map<String, dynamic>.from(raw));
      }
    }
    if (replacementEvents.isEmpty && sale['receiptChain'] is List) {
      for (final raw in (sale['receiptChain'] as List)) {
        if (raw is Map &&
            (raw['stage']?.toString() ?? '').startsWith('REPLACEMENT')) {
          replacementEvents.add(Map<String, dynamic>.from(raw));
        }
      }
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          decoration: BoxDecoration(
            color: const Color(0xFFFFFDF9),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: Colors.grey.shade300),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: Colors.black87),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                /// Compact Store Header
                Text(
                  CustomTexts.storeName.toUpperCase(),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 15,
                    letterSpacing: 0.7,
                    color: Colors.black,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  CustomTexts.storeAddress,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                ),
                Text(
                  'Tel: ${CustomTexts.storePhoneNumber} | VAT:${CustomTexts.storeVatNo}',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
                ),
                if (isRefunded) _buildRefundOrVoidSeal('Refunded'),
                if (isVoided) _buildRefundOrVoidSeal('Voided'),

                _thermalRule(vertical: 6),

                /// Compact Receipt Meta
                _buildReceiptDetailRow('Receipt', receiptNumber),
                _buildReceiptDetailRow('Date', _formatReceiptDate(completedAt)),
                if (resolvedCashier.isNotEmpty)
                  _buildReceiptDetailRow('Till', resolvedCashier),

                _thermalRule(vertical: 6),

                /// Column Headers
                Row(
                  children: [
                    Expanded(
                      flex: 5,
                      child: Text(
                        'ITEM',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.5,
                          color: Colors.grey.shade700,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: Text(
                        'QTY',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.5,
                          color: Colors.grey.shade700,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: Text(
                        'TOTAL',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.5,
                          color: Colors.grey.shade700,
                        ),
                      ),
                    ),
                  ],
                ),
                _thermalRule(vertical: 4),

                /// Items
                ...items.map((rawItem) {
                  if (rawItem is! Map) return const SizedBox.shrink();
                  if ((rawItem['type']?.toString() ?? '') == 'discount') {
                    return const SizedBox.shrink();
                  }

                  final String itemName = rawItem['name']?.toString() ?? 'Item';
                  final int quantity = ProductPricingHelper.safeQuantity(
                    rawItem,
                  );
                  final double sellingPrice = ProductPricingHelper.toDouble(
                    rawItem['price'] ?? rawItem['sellingPrice'],
                  );
                  final double netUnitPrice = _sellingMinusDiscountUnitPrice(
                    rawItem,
                  );
                  final double lineSubtotal = netUnitPrice * quantity;

                  final String discountType =
                      rawItem['discountType']?.toString() ?? '';
                  final double discountValue = ProductPricingHelper.toDouble(
                    rawItem['discount'] ?? rawItem['discountValue'],
                  );
                  final double itemDiscountAmount =
                      ((sellingPrice - netUnitPrice).clamp(0.0, sellingPrice)) *
                      quantity;

                  final String itemDiscountLabel =
                      ProductPricingHelper.isPercentageType(discountType) &&
                          discountValue > 0
                      ? 'Disc (-${discountValue.toStringAsFixed(0)}%)'
                      : 'Item Disc';

                  final int freeCount = ProductPricingHelper.toInt(
                    rawItem['freeCount'],
                  );
                  final int freeSets = freeCount > 0
                      ? (quantity ~/ freeCount)
                      : 0;
                  final String freeProductName =
                      rawItem['freeProductName']?.toString() ?? '';
                  final int freeProductQty = ProductPricingHelper.toInt(
                    rawItem['freeProductQty'],
                    1,
                  );
                  final int totalFreeQty = freeSets * freeProductQty;
                  final bool hasFreePromo =
                      _isFreeItemType(discountType) &&
                      freeSets > 0 &&
                      freeProductName.isNotEmpty;
                  final double resolvedFreePrice =
                      ProductPricingHelper.toDouble(
                            rawItem['freeProductPrice'],
                          ) >
                          0
                      ? ProductPricingHelper.toDouble(
                              rawItem['freeProductPrice'],
                            ) *
                            totalFreeQty
                      : ProductPromoHelper.resolveFreeProductPrice(
                          freeProductName,
                          totalFreeQty,
                        );

                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2.5),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 5,
                              child: Text(
                                itemName,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                '$quantity',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 3,
                              child: Text(
                                lineSubtotal.toStringAsFixed(2),
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (quantity > 1 || itemDiscountAmount > 0)
                          Text(
                            itemDiscountAmount > 0
                                ? '  @ ${sellingPrice.toStringAsFixed(2)} - ${discountValue.toStringAsFixed(2)} (${netUnitPrice.toStringAsFixed(2)} ea)'
                                : '  @ ${netUnitPrice.toStringAsFixed(2)} ea',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: Colors.grey.shade600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        if (itemDiscountAmount > 0)
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '  $itemDiscountLabel',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: Colors.green.shade700,
                                ),
                              ),
                              Text(
                                '-${itemDiscountAmount.toStringAsFixed(2)}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.green.shade700,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        if (hasFreePromo)
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  '  FREE: $freeProductName (x$totalFreeQty)',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppPalette.light.primary,
                                  ),
                                ),
                              ),
                              Text(
                                resolvedFreePrice > 0
                                    ? 'FREE ($currency${resolvedFreePrice.toStringAsFixed(2)})'
                                    : 'FREE',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppPalette.light.primary,
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  );
                }),

                if (appliedDiscounts.isNotEmpty) ...[
                  _thermalRule(vertical: 4),
                  ...appliedDiscounts.map((rawDiscount) {
                    if (rawDiscount is! Map) return const SizedBox.shrink();
                    final String dName =
                        rawDiscount['name']?.toString() ?? 'Discount';
                    final String dType =
                        rawDiscount['discountType']?.toString() ?? 'amount';
                    final double dVal = ProductPricingHelper.toDouble(
                      rawDiscount['discount'] ?? rawDiscount['discountValue'],
                    );
                    final String suffix =
                        ProductPricingHelper.isPercentageType(dType)
                        ? ' (${dVal.toStringAsFixed(0)}%)'
                        : '';
                    return _buildReceiptDetailRow('$dName$suffix', 'Applied');
                  }),
                ],

                _thermalRule(vertical: 6),

                /// Totals
                _buildReceiptDetailRow('Subtotal', subtotal.toStringAsFixed(2)),
                if (discounts > 0)
                  _buildReceiptDetailRow(
                    'Discounts',
                    '-${discounts.toStringAsFixed(2)}',
                  ),
                _buildReceiptDetailRow(
                  'VAT ($taxRateLabel)',
                  taxAmount.toStringAsFixed(2),
                ),

                _thermalRule(vertical: 5, solid: true),
                _buildReceiptDetailRow(
                  'TOTAL',
                  _formatCurrency(grandTotal, currency),
                  isBold: true,
                ),
                _thermalRule(vertical: 5, solid: true),

                /// Payment
                _buildReceiptDetailRow('Payment', resolvedPaymentMethod),
                _buildReceiptDetailRow(
                  'Tendered',
                  _formatCurrency(tendered, currency),
                ),
                _buildReceiptDetailRow(
                  'Change Due',
                  _formatCurrency(changeDue, currency),
                ),

                /// Refund & Replacement History
                _buildRefundHistorySection(refundEvents, currency),
                _buildReceiptChainHistory(replacementEvents, currency),

                _thermalRule(vertical: 6),

                /// Footer & Barcode
                Text(
                  ReceiptData.returnPolicyText(StoreProfileState.current),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
                ),
                const SizedBox(height: 6),
                Text(
                  'Thank you for shopping at\n${CustomTexts.storeName}!',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                if (barcodeNumber.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: Colors.grey.shade300),
                    ),
                    child: BarcodeWidget(
                      barcode: Barcode.code128(),
                      data: barcodeNumber,
                      height: 52,
                      drawText: true,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.black,
                        letterSpacing: 1.4,
                      ),
                      errorBuilder: (_, _) => Center(
                        child: Text('Invalid barcode: $barcodeNumber'),
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: 10),
                ElevatedButton.icon(
                  onPressed: () => _triggerPrint(context),
                  icon: Icon(buttonIcon, size: 18),
                  label: Text(buttonLabel),
                ),
                TextButton.icon(
                  onPressed: () => _sharePdf(context),
                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                  label: const Text('Save / share PDF'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
