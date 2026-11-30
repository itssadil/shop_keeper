import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/utils/amounts.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/product_promo_helper.dart';

/// A label/value pair on the receipt ("Subtotal", "12.50").
class ReceiptRow {
  const ReceiptRow(this.label, this.value, {this.bold = false});
  final String label;
  final String value;
  final bool bold;
}

class ReceiptItem {
  const ReceiptItem({
    required this.name,
    required this.quantity,
    required this.total,
    this.notes = const [],
  });

  final String name;
  final int quantity;
  final String total;

  /// Extra lines under the item: unit price, discount, free item.
  final List<ReceiptRow> notes;
}

/// A titled block, used for refund and replacement history.
class ReceiptSection {
  const ReceiptSection(this.title, this.lines);
  final String title;
  final List<String> lines;
}

/// Everything printed on a receipt, independent of how it is printed.
///
/// The on-screen preview, the PDF (system printer) and the ESC/POS output
/// (thermal printer) are all built from this, so they always show the same
/// numbers.
class ReceiptData {
  const ReceiptData({
    required this.storeName,
    required this.headerLines,
    required this.seal,
    required this.meta,
    required this.items,
    required this.appliedDiscounts,
    required this.totals,
    required this.grandTotal,
    required this.payment,
    required this.sections,
    required this.footerLines,
    required this.barcode,
  });

  final String storeName;
  final List<String> headerLines;

  /// "REFUNDED" / "VOIDED", or null.
  final String? seal;
  final List<ReceiptRow> meta;
  final List<ReceiptItem> items;
  final List<ReceiptRow> appliedDiscounts;
  final List<ReceiptRow> totals;
  final ReceiptRow grandTotal;
  final List<ReceiptRow> payment;
  final List<ReceiptSection> sections;
  final List<String> footerLines;

  /// Receipt barcode value (CODE128), or empty.
  final String barcode;

  static String _two(int n) => n.toString().padLeft(2, '0');

  static String formatDate(DateTime d) =>
      '${_two(d.day)}/${_two(d.month)}/${d.year} ${_two(d.hour)}:${_two(d.minute)}';

  static DateTime? _parseDate(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw.toLocal();
    if (raw is int) return DateTime.fromMillisecondsSinceEpoch(raw).toLocal();
    return DateTime.tryParse(raw.toString())?.toLocal();
  }

  static String _taxLabel(double rate) {
    final double percent = rate * 100;
    return percent == percent.roundToDouble()
        ? '${percent.round()}%'
        : '${percent.toStringAsFixed(1)}%';
  }

  /// Selling price minus the item's own discount (matches the preview).
  static double _netUnit(Map item) {
    final double selling = ProductPricingHelper.toDouble(
      item['price'] ?? item['sellingPrice'],
    );
    final String type = item['discountType']?.toString() ?? '';
    final double value = ProductPricingHelper.toDouble(
      item['discount'] ?? item['discountValue'],
    );
    if (value > 0) {
      if (ProductPricingHelper.isPercentageType(type)) {
        return (selling - selling * (value / 100.0)).clamp(0.0, selling);
      }
      return (selling - value).clamp(0.0, selling);
    }
    final double helper = ProductPricingHelper.unitFinalPrice(item);
    return helper > 0 ? helper : selling;
  }

  static bool _isFreeType(String? type) {
    final String t = (type ?? '').toLowerCase().trim();
    return t == 'free item' || t == 'free';
  }

  /// Text shown for the store's return policy.
  static String returnPolicyText(StoreProfile profile) => profile.returnDays > 0
      ? 'Returns within ${profile.returnDays} days with receipt.'
      : 'Returns accepted with receipt (no time limit).';

  factory ReceiptData.fromSale(
    Map sale, {
    StoreProfile? profile,
    String? currencySymbol,
    String fallbackPaymentMethod = 'Cash',
    double? amountTendered,
    String cashier = '',
  }) {
    final StoreProfile store = profile ?? StoreProfileState.current;
    final String cur = currencySymbol ?? Currencies.selectedSymbol;
    String money(double v) => '$cur${v.toStringAsFixed(2)}';

    final String status = (sale['status'] ?? sale['paymentStatus'] ?? '')
        .toString()
        .toLowerCase();
    final bool refunded =
        sale['isRefunded'] == true ||
        status == 'refunded' ||
        status == 'refund';
    final bool voided =
        sale['isVoided'] == true || status == 'voided' || status == 'void';

    final String receiptNumber =
        (sale['receiptNumber']?.toString().trim().isNotEmpty ?? false)
        ? sale['receiptNumber'].toString().trim()
        : 'N/A';
    final DateTime completedAt =
        _parseDate(sale['originalDate']) ??
        _parseDate(sale['completedAt']) ??
        DateTime.now();

    final List rawItems =
        (sale['originalItems'] ?? sale['items']) as List? ?? const [];

    final List<ReceiptItem> items = [];
    final List<ReceiptRow> appliedDiscounts = [];
    for (final raw in rawItems) {
      if (raw is! Map) continue;
      if (ProductPricingHelper.isDiscountRow(raw)) {
        final String name = raw['name']?.toString() ?? 'Discount';
        final String type = raw['discountType']?.toString() ?? 'amount';
        final double value = ProductPricingHelper.toDouble(
          raw['discount'] ?? raw['discountValue'],
        );
        if (value <= 0) continue;
        final String suffix = ProductPricingHelper.isPercentageType(type)
            ? ' (${value.toStringAsFixed(0)}%)'
            : '';
        appliedDiscounts.add(ReceiptRow('$name$suffix', 'Applied'));
        continue;
      }

      final String name = raw['name']?.toString() ?? 'Item';
      final int qty = ProductPricingHelper.safeQuantity(raw);
      final double selling = ProductPricingHelper.toDouble(
        raw['price'] ?? raw['sellingPrice'],
      );
      final double net = _netUnit(raw);
      final double itemDiscount =
          (selling - net).clamp(0.0, selling).toDouble() * qty;
      final String type = raw['discountType']?.toString() ?? '';
      final double discountValue = ProductPricingHelper.toDouble(
        raw['discount'] ?? raw['discountValue'],
      );

      final List<ReceiptRow> notes = [];
      if (qty > 1 || itemDiscount > 0) {
        notes.add(ReceiptRow('  @ ${net.toStringAsFixed(2)} ea', ''));
      }
      if (itemDiscount > 0) {
        final String label =
            ProductPricingHelper.isPercentageType(type) && discountValue > 0
            ? '  Disc (-${discountValue.toStringAsFixed(0)}%)'
            : '  Item disc';
        notes.add(ReceiptRow(label, '-${itemDiscount.toStringAsFixed(2)}'));
      }

      final int freeCount = ProductPricingHelper.toInt(raw['freeCount']);
      final String freeName = raw['freeProductName']?.toString() ?? '';
      final int freeSets = freeCount > 0 ? qty ~/ freeCount : 0;
      final int freeQty =
          freeSets * ProductPricingHelper.toInt(raw['freeProductQty'], 1);
      if (_isFreeType(type) && freeSets > 0 && freeName.isNotEmpty) {
        final double unitFree = ProductPricingHelper.toDouble(
          raw['freeProductPrice'],
        );
        final double freeValue = unitFree > 0
            ? unitFree * freeQty
            : ProductPromoHelper.resolveFreeProductPrice(freeName, freeQty);
        notes.add(
          ReceiptRow(
            '  FREE: $freeName (x$freeQty)',
            freeValue > 0 ? 'FREE (${money(freeValue)})' : 'FREE',
          ),
        );
      }

      items.add(
        ReceiptItem(
          name: name,
          quantity: qty,
          total: (net * qty).toStringAsFixed(2),
          notes: notes,
        ),
      );
    }

    final double subtotal = ProductPricingHelper.toDouble(
      sale['originalSubtotal'] ?? sale['subtotal'],
    );
    final double discounts = ProductPricingHelper.toDouble(
      sale['originalDiscounts'] ?? sale['discounts'],
    );
    final double tax = ProductPricingHelper.toDouble(
      sale['originalTax'] ?? sale['tax'],
    );
    final double grand = ProductPricingHelper.toDouble(
      sale['originalGrandTotal'] ?? sale['grandTotal'],
    );
    final double tendered = sale['amountTendered'] != null
        ? ProductPricingHelper.toDouble(sale['amountTendered'])
        : (amountTendered ?? grand);
    final double change = tendered - grand > 0 ? tendered - grand : 0.0;
    final double rate = ProductPricingHelper.taxRateOf(
      sale,
      fallback: Amounts.defaultTax,
    );

    final List<ReceiptSection> sections = [];
    final List refunds = (sale['refundHistory'] as List?) ?? const [];
    for (int i = 0; i < refunds.length; i++) {
      final dynamic e = refunds[i];
      if (e is! Map) continue;
      final DateTime at = _parseDate(e['date']) ?? completedAt;
      final List<String> lines = [formatDate(at)];
      for (final it in (e['items'] as List?) ?? const []) {
        if (it is Map) {
          lines.add(
            '${it['name'] ?? 'Item'} x${ProductPricingHelper.safeQuantity(it)}',
          );
        }
      }
      lines.add(
        'Refunded: ${money(ProductPricingHelper.toDouble(e['refundAmount']))}',
      );
      sections.add(ReceiptSection('PARTIAL REFUND #${i + 1}', lines));
    }
    final List replacements = (sale['replacementHistory'] as List?) ?? const [];
    for (int i = 0; i < replacements.length; i++) {
      final dynamic e = replacements[i];
      if (e is! Map) continue;
      final DateTime at = _parseDate(e['date']) ?? completedAt;
      final List<String> lines = [
        '${e['receiptNumber'] ?? ''}  ${formatDate(at)}',
      ];
      for (final it in (e['oldItems'] as List?) ?? const []) {
        if (it is Map) lines.add('Returned: ${it['name']} x${it['quantity']}');
      }
      for (final it in (e['newItems'] as List?) ?? const []) {
        if (it is Map) lines.add('New: ${it['name']} x${it['quantity']}');
      }
      final double delta =
          ProductPricingHelper.toDouble(e['newAmount']) -
          ProductPricingHelper.toDouble(e['oldAmount']);
      lines.add(
        delta > 0.004
            ? 'Balance due: ${money(delta)}'
            : delta < -0.004
            ? 'Refund due: ${money(-delta)}'
            : 'Even exchange',
      );
      sections.add(ReceiptSection('REPLACEMENT #${i + 1}', lines));
    }

    return ReceiptData(
      storeName: store.name,
      headerLines: [
        if (store.address.trim().isNotEmpty) store.address.trim(),
        [
          if (store.phone.trim().isNotEmpty) 'Tel: ${store.phone.trim()}',
          if (store.vatNumber.trim().isNotEmpty)
            'VAT: ${store.vatNumber.trim()}',
        ].join(' | '),
      ].where((l) => l.isNotEmpty).toList(),
      seal: voided ? 'VOIDED' : (refunded ? 'REFUNDED' : null),
      meta: [
        ReceiptRow('Receipt', receiptNumber),
        ReceiptRow('Date', formatDate(completedAt)),
        if (cashier.isNotEmpty)
          ReceiptRow('Cashier', cashier)
        else if ((sale['deviceName']?.toString() ?? '').isNotEmpty)
          ReceiptRow('Till', sale['deviceName'].toString()),
      ],
      items: items,
      appliedDiscounts: appliedDiscounts,
      totals: [
        ReceiptRow('Subtotal', subtotal.toStringAsFixed(2)),
        if (discounts > 0)
          ReceiptRow('Discounts', '-${discounts.toStringAsFixed(2)}'),
        ReceiptRow('VAT (${_taxLabel(rate)})', tax.toStringAsFixed(2)),
      ],
      grandTotal: ReceiptRow('TOTAL', money(grand), bold: true),
      payment: [
        ReceiptRow(
          'Payment',
          sale['paymentMethod']?.toString() ?? fallbackPaymentMethod,
        ),
        ReceiptRow('Tendered', money(tendered)),
        ReceiptRow('Change due', money(change)),
      ],
      sections: sections,
      footerLines: [
        returnPolicyText(store),
        'Thank you for shopping at',
        '${store.name}!',
      ],
      barcode: sale['receiptBarcode']?.toString().trim() ?? '',
    );
  }
}
