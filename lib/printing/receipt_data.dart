import 'package:shopkeeper/cart/unknown_items.dart';
import 'package:shopkeeper/payments/due_payments.dart';
import 'package:shopkeeper/payments/split_payment.dart';
import 'package:shopkeeper/history/adjust_reason.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/utils/amounts.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/product_promo_helper.dart';

/// How a receipt line is emphasised. The screen and the PDF use colours;
/// thermal printers print every tone in black.
enum ReceiptTone { normal, muted, discount, free, refund }

/// A label/value pair on the receipt ("Subtotal", "12.50").
class ReceiptRow {
  const ReceiptRow(
    this.label,
    this.value, {
    this.bold = false,
    this.tone = ReceiptTone.normal,
  });
  final String label;
  final String value;
  final bool bold;
  final ReceiptTone tone;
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

/// A titled block: refund and replacement history, report sections.
class ReceiptSection {
  const ReceiptSection(
    this.title,
    this.rows, {
    this.subtitle = '',
    this.tone = ReceiptTone.normal,
  });

  /// Plain lines, for report-style sections.
  ReceiptSection.lines(String title, List<String> lines)
    : this(title, [for (final String l in lines) ReceiptRow(l, '')]);

  final String title;

  /// Shown next to the title (e.g. the date of a refund).
  final String subtitle;
  final List<ReceiptRow> rows;
  final ReceiptTone tone;
}

/// Everything printed on a receipt, independent of how it is printed.
///
/// The on-screen receipt ([ReceiptView]), the PDF (print dialog, save and
/// share) and the ESC/POS output (thermal printers) are all drawn from one
/// [ReceiptData], line by line in the same order, so they always match.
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

  /// Every visible line as plain text, in order. Used to check that all
  /// outputs carry the same content.
  List<String> get plainLines => [
    storeName.toUpperCase(),
    ...headerLines,
    ?seal,
    for (final ReceiptRow r in meta) '${r.label} ${r.value}'.trim(),
    for (final ReceiptItem i in items) ...[
      '${i.name} ${i.quantity} ${i.total}',
      for (final ReceiptRow n in i.notes) '${n.label} ${n.value}'.trim(),
    ],
    for (final ReceiptRow r in appliedDiscounts) '${r.label} ${r.value}',
    for (final ReceiptRow r in totals) '${r.label} ${r.value}',
    '${grandTotal.label} ${grandTotal.value}',
    for (final ReceiptRow r in payment) '${r.label} ${r.value}',
    for (final ReceiptSection s in sections) ...[
      '${s.title} ${s.subtitle}'.trim(),
      for (final ReceiptRow r in s.rows) '${r.label} ${r.value}'.trim(),
    ],
    ...footerLines,
    if (barcode.isNotEmpty) barcode,
  ];

  static String _two(int n) => n.toString().padLeft(2, '0');

  /// Date and time, e.g. `15/12/2026 16:17`, with the time written the way
  /// the store chose (12hr / 24hr).
  static String formatDate(DateTime d) =>
      '${_two(d.day)}/${_two(d.month)}/${d.year} ${formatTime(d)}';

  /// The time only, the way the store chose.
  static String formatTime(DateTime d) =>
      StoreProfileState.current.timeFormat.time(d);

  static DateTime? _parseDate(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw.toLocal();
    if (raw is int) return DateTime.fromMillisecondsSinceEpoch(raw).toLocal();
    return DateTime.tryParse(raw.toString())?.toLocal();
  }

  static String _number(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  static double _discountValue(Map item) => Membership.discountUnlocked(item)
      ? ProductPricingHelper.toDouble(item['discount'] ?? item['discountValue'])
      : 0.0;

  /// Selling price minus the item's own discount.
  static double netUnit(Map item) {
    final double selling = ProductPricingHelper.toDouble(
      item['price'] ?? item['sellingPrice'],
    );
    // The product's own discount (members-only rule and tier included).
    final double off = ProductPricingHelper.unitDiscount(item, selling);
    if (off > 0) return selling - off;
    final double helper = ProductPricingHelper.unitFinalPrice(item);
    return helper > 0 ? helper : selling;
  }

  static bool _isFreeType(String? type) {
    final String t = (type ?? '').toLowerCase().trim();
    return t == 'free item' || t == 'free';
  }

  /// Text shown for the store's return policy.
  static const String noReturnsText = 'No returns accepted.';

  /// Payment lines of a Due Payment sale: who owes it, and either the
  /// amount still due or how and when it was paid.
  static List<ReceiptRow> duePaymentRows(
    Map sale,
    String Function(double) money,
  ) {
    final String phone = DuePayments.customerPhone(sale);
    final double owed = DuePayments.amountOf(sale);
    final DateTime? paidAt = DuePayments.paidAt(sale);
    return [
      const ReceiptRow('Payment', DuePayments.method),
      ReceiptRow('Customer', DuePayments.customerName(sale)),
      if (phone.isNotEmpty) ReceiptRow('Phone', phone),
      if (DuePayments.isPaid(sale)) ...[
        ReceiptRow('Paid by', DuePayments.paidMethod(sale)),
        if (paidAt != null) ReceiptRow('Paid on', formatDate(paidAt)),
        ReceiptRow('Amount paid', money(owed), bold: true),
        ReceiptRow('Balance due', money(0)),
      ] else
        ReceiptRow('AMOUNT DUE', money(owed), bold: true),
    ];
  }

  static String returnPolicyText(StoreProfile profile) => profile.noReturns
      ? noReturnsText
      : profile.returnDays > 0
      ? 'Returns within ${profile.returnDays} days with receipt.'
      : 'Returns accepted with receipt (no time limit).';

  /// Builds the receipt for [sale].
  ///
  /// [amountTendered], [fallbackPaymentMethod], [cashier] and [tillName]
  /// are only used when the sale doesn't record them itself.
  factory ReceiptData.fromSale(
    Map sale, {
    StoreProfile? profile,
    String? currencySymbol,
    String fallbackPaymentMethod = 'Cash',
    double? amountTendered,
    String cashier = '',
    String tillName = '',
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

    final String barcode = sale['receiptBarcode']?.toString().trim() ?? '';
    String firstNonEmpty(List<dynamic> values) {
      for (final dynamic v in values) {
        final String s = v?.toString().trim() ?? '';
        if (s.isNotEmpty) return s;
      }
      return '';
    }

    final String receiptNumber = firstNonEmpty([
      sale['originalReceiptNumber'],
      sale['receiptNumber'],
      if (barcode.isNotEmpty) '${store.receiptPrefix}$barcode',
    ]);
    final DateTime completedAt =
        _parseDate(sale['originalDate']) ??
        _parseDate(sale['completedAt']) ??
        DateTime.now();
    final String till = firstNonEmpty([
      sale['cashier'],
      [
        if (cashier.isNotEmpty) cashier,
        if (tillName.isNotEmpty) tillName,
      ].join(' · '),
      sale['tillName'],
      sale['deviceName'],
    ]);

    final List rawItems =
        (sale['originalItems'] ?? sale['items']) as List? ?? const [];
    // Cart discounts are rows among the items; older sales may only list
    // them in discountsList.
    final List discountRows = rawItems.any(ProductPricingHelper.isDiscountRow)
        ? const []
        : [
            for (final d in (sale['discountsList'] as List?) ?? const [])
              if (d is Map) {...d, 'type': 'discount'},
          ];

    final List<ReceiptItem> items = [];
    final List<ReceiptRow> appliedDiscounts = [];
    for (final raw in [...rawItems, ...discountRows]) {
      if (raw is! Map) continue;
      if (ProductPricingHelper.isDiscountRow(raw)) {
        final String name = raw['name']?.toString() ?? 'Discount';
        final String type = raw['discountType']?.toString() ?? 'amount';
        final double value = _discountValue(raw);
        if (value <= 0) continue;
        final String suffix = ProductPricingHelper.isPercentageType(type)
            ? ' (${_number(value)}%)'
            : '';
        appliedDiscounts.add(
          ReceiptRow('$name$suffix', 'Applied', tone: ReceiptTone.discount),
        );
        continue;
      }

      final String name = raw['name']?.toString() ?? 'Item';
      final int qty = ProductPricingHelper.safeQuantity(raw);
      final double selling = ProductPricingHelper.toDouble(
        raw['price'] ?? raw['sellingPrice'],
      );
      final double net = netUnit(raw);
      final double itemDiscount =
          (selling - net).clamp(0.0, selling).toDouble() * qty;
      final String type = raw['discountType']?.toString() ?? '';
      final double discountValue = ProductPricingHelper.isPercentageType(type)
          ? ProductPricingHelper.shownPercent(raw)
          : _discountValue(raw);
      // A member price is labelled with the member's tier.
      final MemberTier? tier = Membership.lineTier(raw);
      final bool percent =
          ProductPricingHelper.isPercentageType(type) && discountValue > 0;

      final List<ReceiptRow> notes = [];
      if (itemDiscount > 0) {
        final String off = percent
            ? '${_number(discountValue)}%'
            : (selling - net).toStringAsFixed(2);
        notes.add(
          ReceiptRow(
            '  @ ${selling.toStringAsFixed(2)} - $off '
                '(${net.toStringAsFixed(2)} ea)',
            '',
            tone: ReceiptTone.muted,
          ),
        );
        notes.add(
          ReceiptRow(
            tier != null
                ? (percent
                      ? '  ${tier.discountLabel} (-${_number(discountValue)}%)'
                      : '  ${tier.discountLabel}')
                : (percent
                      ? '  Disc (-${_number(discountValue)}%)'
                      : '  Item disc'),
            '-${itemDiscount.toStringAsFixed(2)}',
            tone: ReceiptTone.discount,
          ),
        );
      } else if (qty > 1) {
        notes.add(
          ReceiptRow(
            '  @ ${net.toStringAsFixed(2)} ea',
            '',
            tone: ReceiptTone.muted,
          ),
        );
      }

      final int freeCount = ProductPricingHelper.toInt(raw['freeCount']);
      final String freeName = raw['freeProductName']?.toString() ?? '';
      final int freeSets = freeCount > 0 ? qty ~/ freeCount : 0;
      final int freeQty =
          freeSets * ProductPricingHelper.toInt(raw['freeProductQty'], 1);
      if (_isFreeType(type) &&
          freeSets > 0 &&
          freeName.isNotEmpty &&
          Membership.discountUnlocked(raw)) {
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
            tone: ReceiptTone.free,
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

    double lineValue(Map item) =>
        netUnit(item) * ProductPricingHelper.safeQuantity(item);
    double listValue(List list) =>
        list.whereType<Map>().fold(0.0, (sum, i) => sum + lineValue(i));

    // The till a refund / replacement entry was done on, when recorded.
    ReceiptRow? tillRow(Map entry) {
      final String name = entry['tillName']?.toString().trim() ?? '';
      return name.isEmpty
          ? null
          : ReceiptRow('Till', name, tone: ReceiptTone.muted);
    }

    final List<ReceiptSection> sections = [];
    final List refunds = (sale['refundHistory'] as List?) ?? const [];
    for (int i = 0; i < refunds.length; i++) {
      final dynamic e = refunds[i];
      if (e is! Map) continue;
      final DateTime at = _parseDate(e['date']) ?? completedAt;
      final List returned = (e['items'] as List?) ?? const [];
      final double amount = e['refundAmount'] != null
          ? ProductPricingHelper.toDouble(e['refundAmount'])
          : listValue(returned);
      sections.add(
        ReceiptSection(
          'PARTIAL REFUND #${i + 1}',
          [
            for (final it in returned)
              if (it is Map)
                ReceiptRow(
                  '${it['name'] ?? 'Item'} '
                  '(x${ProductPricingHelper.safeQuantity(it)})',
                  money(lineValue(it)),
                ),
            ?tillRow(e),
            ...AdjustReason.rows(e),
            ReceiptRow(
              'Refunded',
              money(amount),
              bold: true,
              tone: ReceiptTone.refund,
            ),
          ],
          subtitle: formatDate(at),
          tone: ReceiptTone.refund,
        ),
      );
    }

    final List<Map> replacements = [
      for (final e in (sale['replacementHistory'] as List?) ?? const [])
        if (e is Map) e,
    ];
    if (replacements.isEmpty) {
      for (final e in (sale['receiptChain'] as List?) ?? const []) {
        if (e is Map &&
            (e['stage']?.toString() ?? '').startsWith('REPLACEMENT')) {
          replacements.add(e);
        }
      }
    }
    for (int i = 0; i < replacements.length; i++) {
      final Map e = replacements[i];
      final DateTime at = _parseDate(e['date']) ?? completedAt;
      final List oldItems = (e['oldItems'] as List?) ?? const [];
      final List newItems = (e['newItems'] as List?) ?? const [];
      final double oldAmount = e['oldAmount'] != null
          ? ProductPricingHelper.toDouble(e['oldAmount'])
          : listValue(oldItems);
      final double newAmount = e['newAmount'] != null
          ? ProductPricingHelper.toDouble(e['newAmount'])
          : listValue(newItems);
      final double delta = newAmount - oldAmount;
      final String owedBy = (e['owedBy']?.toString() ?? '').toLowerCase();
      final bool customerPays =
          owedBy == 'customer' || (owedBy.isEmpty && delta > 0.004);
      final bool storeRefunds =
          owedBy == 'me' || (owedBy.isEmpty && delta < -0.004);
      final String receiptNo = e['receiptNumber']?.toString().trim() ?? '';
      sections.add(
        ReceiptSection(
          'REPLACEMENT #${i + 1}${receiptNo.isEmpty ? '' : ' - $receiptNo'}',
          [
            for (final it in oldItems)
              if (it is Map)
                ReceiptRow(
                  'Returned: ${it['name'] ?? 'Item'} '
                  '(x${ProductPricingHelper.safeQuantity(it)})',
                  money(lineValue(it)),
                ),
            for (final it in newItems)
              if (it is Map)
                ReceiptRow(
                  'New: ${it['name'] ?? 'Item'} '
                  '(x${ProductPricingHelper.safeQuantity(it)})',
                  money(lineValue(it)),
                ),
            ?tillRow(e),
            ...AdjustReason.rows(e),
            ReceiptRow('Returned value', money(oldAmount)),
            ReceiptRow('New value', money(newAmount)),
            customerPays
                ? ReceiptRow('Balance due', money(delta.abs()), bold: true)
                : storeRefunds
                ? ReceiptRow(
                    'Refund due',
                    money(delta.abs()),
                    bold: true,
                    tone: ReceiptTone.refund,
                  )
                : ReceiptRow('Even exchange', money(0), bold: true),
          ],
          subtitle: formatDate(at),
        ),
      );
    }

    // Refunded, partly refunded, replaced or voided: the till it was sold
    // on and the till that processed the change, both always shown.
    final bool adjusted =
        refunded ||
        voided ||
        refunds.isNotEmpty ||
        replacements.isNotEmpty ||
        sale['isReplaced'] == true ||
        status == 'partial refund' ||
        status == 'replaced' ||
        TillStamp.processedName(sale).isNotEmpty;
    final String originalTill = TillStamp.originalName(sale);
    final String processedTill = TillStamp.processedName(sale);
    final String cashierName = sale['cashier']?.toString().trim() ?? '';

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
        ReceiptRow('Receipt', receiptNumber.isEmpty ? 'N/A' : receiptNumber),
        ReceiptRow('Date', formatDate(completedAt)),
        if (UnknownItems.isBackdated(sale) &&
            UnknownItems.recordedAtOf(sale) != null)
          ReceiptRow('Recorded', formatDate(UnknownItems.recordedAtOf(sale)!)),
        if (adjusted) ...[
          if (cashierName.isNotEmpty) ReceiptRow('Cashier', cashierName),
          ReceiptRow(
            'Original Till',
            originalTill.isEmpty ? TillStamp.unknown : originalTill,
          ),
          ReceiptRow(
            'Processed Till',
            processedTill.isEmpty ? TillStamp.unknown : processedTill,
          ),
        ] else if (till.isNotEmpty)
          ReceiptRow('Till', till),
        ...AdjustReason.saleRows(sale),
        // The member on its own full-width line, no "Member" label:
        // "Sami · Gold (m-945432610519)". A row with no value prints as
        // one left-aligned line that wraps, on 58 mm too.
        if ((sale['memberName']?.toString() ?? '').isNotEmpty)
          ReceiptRow(
            '${[sale['memberName'], if (sale['memberTier'] != null) MemberTier.parse(sale['memberTier']).label].join(' · ')} (${sale['memberCard'] ?? ''})',
            '',
          ),
      ],
      items: items,
      appliedDiscounts: appliedDiscounts,
      totals: [
        ReceiptRow('Subtotal', subtotal.toStringAsFixed(2)),
        if (discounts > 0)
          ReceiptRow(
            'Discounts',
            '-${discounts.toStringAsFixed(2)}',
            tone: ReceiptTone.discount,
          ),
        ReceiptRow(
          ProductPricingHelper.taxLineLabel(
            rate,
            included: ProductPricingHelper.taxIncludedOf(sale),
          ),
          tax.toStringAsFixed(2),
        ),
      ],
      grandTotal: ReceiptRow('TOTAL', money(grand), bold: true),
      payment: DuePayments.isDueSale(sale)
          ? duePaymentRows(sale, money)
          : [
              ReceiptRow(
                'Payment',
                sale['paymentMethod']?.toString() ?? fallbackPaymentMethod,
              ),
              if (SalePayments.isSplit(sale))
                for (final TenderPart t in SalePayments.of(sale))
                  ReceiptRow('  ${t.method}', money(t.amount)),
              ReceiptRow('Tendered', money(tendered)),
              ReceiptRow('Change due', money(change)),
            ],
      sections: sections,
      footerLines: [
        returnPolicyText(store),
        'Thank you for shopping at',
        '${store.name}!',
      ],
      barcode: barcode,
    );
  }
}
