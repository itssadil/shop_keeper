import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/utils/amounts.dart';
import 'package:shopkeeper/utils/lists.dart';

class ProductPricingHelper {
  static double toDouble(dynamic value, [double fallback = 0.0]) {
    if (value == null) return fallback;
    if (value is num) return value.toDouble();
    final String cleaned = value
        .toString()
        .replaceAll(RegExp(r'[^0-9.\-]'), '')
        .trim();
    return double.tryParse(cleaned) ?? fallback;
  }

  static int toInt(dynamic value, [int fallback = 0]) {
    if (value == null) return fallback;
    if (value is int) return value;
    if (value is num) return value.toInt();
    final String cleaned = value
        .toString()
        .replaceAll(RegExp(r'[^0-9\-]'), '')
        .trim();
    return int.tryParse(cleaned) ?? fallback;
  }

  static int safeQuantity(dynamic item) {
    if (item is! Map) return 1;
    final int qty = toInt(item['quantity'], 1);
    return qty < 1 ? 1 : qty;
  }

  static bool isPercentageType(String? discountType) {
    final String normalized = (discountType ?? '').toLowerCase().trim();
    return normalized == 'percentages' ||
        normalized == 'percentage' ||
        normalized == 'percent';
  }

  static bool isDiscountRow(dynamic item) {
    if (item is! Map) return false;
    final String itemType = (item['type'] ?? '')
        .toString()
        .toLowerCase()
        .trim();
    final String barcode = (item['barcode']?.toString() ?? '')
        .trim()
        .toLowerCase();
    return itemType == 'discount' ||
        barcode == Discounts.additionalDiscountBarcode ||
        barcode == 'discount' ||
        item['name'] == 'Additional Discount';
  }

  static String expiryTypeFor(dynamic item) {
    if (item is! Map) return 'manual';
    final String raw = (item['expiryType']?.toString() ?? 'manual')
        .toLowerCase()
        .trim();
    if (raw == 'calendar' || raw == 'date') return 'calendar';
    if (raw == 'limited' || raw == 'stock' || raw == 'uses') return 'limited';
    return 'manual';
  }

  static DateTime? expiryDateFor(dynamic item) {
    if (item is! Map) return null;
    final dynamic raw = item['expiryDate'];
    if (raw is DateTime) return raw;
    if (raw is String && raw.trim().isNotEmpty) {
      return DateTime.tryParse(raw.trim());
    }
    return null;
  }

  static int remainingUsesFor(dynamic item) {
    if (item is! Map) return 0;
    final int uses = toInt(item['remainingUses'], 0);
    return uses < 0 ? 0 : uses;
  }

  static bool isDiscountExpired(dynamic item, {DateTime? now}) {
    if (!isDiscountRow(item)) return false;
    final Map map = item as Map;

    if (map['isActive'] == false) return true;

    final String mode = expiryTypeFor(map);
    if (mode == 'calendar') {
      final DateTime? exp = expiryDateFor(map);
      if (exp != null) {
        final DateTime ref = now ?? DateTime.now();
        final DateTime endOfExpiryDay = DateTime(
          exp.year,
          exp.month,
          exp.day,
          23,
          59,
          59,
          999,
        );
        if (ref.isAfter(endOfExpiryDay)) {
          return true;
        }
      }
    } else if (mode == 'limited') {
      if (remainingUsesFor(map) <= 0) {
        return true;
      }
    }

    return false;
  }

  static String discountExpiryReason(dynamic item, {DateTime? now}) {
    if (!isDiscountRow(item)) return '';
    final Map map = item as Map;
    if (map['isActive'] == false) return 'Discount is turned off';

    final String mode = expiryTypeFor(map);
    if (mode == 'calendar') {
      final DateTime? exp = expiryDateFor(map);
      if (exp != null) {
        final DateTime ref = now ?? DateTime.now();
        final DateTime endOfExpiryDay = DateTime(
          exp.year,
          exp.month,
          exp.day,
          23,
          59,
          59,
          999,
        );
        if (ref.isAfter(endOfExpiryDay)) {
          return 'Expired on ${exp.day.toString().padLeft(2, '0')}/${exp.month.toString().padLeft(2, '0')}/${exp.year}';
        }
      }
    } else if (mode == 'limited') {
      if (remainingUsesFor(map) <= 0) {
        return 'No remaining uses left';
      }
    }
    return '';
  }

  static double minSpendFor(dynamic item) {
    if (item is! Map) return 0.0;
    final dynamic rawMin =
        item['minSpend'] ?? item['minimumSpend'] ?? item['min_spend'];
    final double val = toDouble(rawMin, 0.0);
    return val < 0 ? 0.0 : val;
  }

  static bool meetsMinSpend(dynamic item, double spendAmount) {
    final double minSpend = minSpendFor(item);
    if (minSpend <= 0.0) return true;
    return spendAmount + 0.0001 >= minSpend;
  }

  /// Converts a percentage discount into a currency amount based on [grossAmount].
  static double percentageToAmount(double grossAmount, double percentage) {
    if (grossAmount <= 0 || percentage <= 0) return 0.0;
    final double clampedPercent = percentage.clamp(0.0, 100.0);
    return (grossAmount * clampedPercent) / 100.0;
  }

  /// Converts an item's discount (percentage or fixed amount) into a monetary
  /// discount amount for its full line gross (`unitPrice * quantity`).
  static double lineDiscountAmount(
    dynamic item, {
    double? baseAmount,
    double? eligibilityAmount,
  }) {
    if (item is! Map) return 0.0;
    if (isDiscountExpired(item)) return 0.0;
    // A members-only discount needs a verified member card.
    if (!Membership.discountUnlocked(item)) return 0.0;

    final String discountType = item['discountType']?.toString() ?? '';
    final double discountValue = toDouble(
      item['discountValue'] ?? item['discount'],
    );
    if (discountValue <= 0) return 0.0;

    final int quantity = safeQuantity(item);
    final double unitPrice = toDouble(item['price']);
    final double gross = baseAmount ?? (unitPrice * quantity);
    if (gross <= 0) return 0.0;

    final double spendCheckBase = eligibilityAmount ?? gross;
    if (!meetsMinSpend(item, spendCheckBase)) return 0.0;

    // A member's tier adds its extra percent to a members-only discount.
    final double extra = Membership.extraPercentFor(item);
    final double convertedAmount = isPercentageType(discountType)
        ? percentageToAmount(gross, (discountValue + extra).clamp(0.0, 100.0))
        : discountValue + gross * extra / 100.0;

    return convertedAmount.clamp(0.0, gross);
  }

  /// A product's own discount per unit at [unitPrice] (members-only rule
  /// and the member's tier included; free-item promos excluded).
  static double unitDiscount(Map item, double unitPrice) {
    if (unitPrice <= 0 || !Membership.discountUnlocked(item)) return 0.0;
    final String type = (item['discountType'] ?? '').toString().toLowerCase();
    if (type == 'free item' || type == 'free') return 0.0;
    final double value = toDouble(item['discountValue'] ?? item['discount']);
    if (value <= 0) return 0.0;
    final double extra = Membership.extraPercentFor(item);
    final double off = isPercentageType(type)
        ? unitPrice * (value + extra).clamp(0.0, 100.0) / 100.0
        : value + unitPrice * extra / 100.0;
    return off.clamp(0.0, unitPrice);
  }

  /// The percent shown for a percentage discount (base + tier extra).
  static double shownPercent(Map item) {
    final double value = toDouble(item['discountValue'] ?? item['discount']);
    return (value + Membership.extraPercentFor(item)).clamp(0.0, 100.0);
  }

  static double unitFinalPrice(dynamic item) {
    if (item is! Map) return 0.0;
    final double unitPrice = toDouble(item['price']);
    final int quantity = safeQuantity(item);
    final double lineGross = unitPrice * quantity;
    final double totalLineDiscount = lineDiscountAmount(
      item,
      baseAmount: lineGross,
      eligibilityAmount: lineGross,
    );
    final double finalLineTotal = (lineGross - totalLineDiscount).clamp(
      0.0,
      lineGross,
    );
    return quantity > 0 ? finalLineTotal / quantity : finalLineTotal;
  }

  /// "VAT (20%)" or, when prices include it, "VAT (20%) included".
  /// [rate] is a fraction.
  static String taxLineLabel(
    double rate, {
    required bool included,
    String word = 'VAT',
  }) {
    final double percent = rate * 100;
    final String shown = percent == percent.roundToDouble()
        ? '${percent.round()}%'
        : '${percent.toStringAsFixed(1)}%';
    return '$word ($shown)${included ? ' included' : ''}';
  }

  /// True when [sale] was rung up with tax-inclusive prices. Sales saved
  /// before the setting existed added tax on top, so they read as false.
  static bool taxIncludedOf(Map sale) => sale['taxIncluded'] == true;

  /// The tax inside [gross] when prices include tax at [rate] (a fraction).
  static double includedTax(double gross, double rate) =>
      rate <= 0 ? 0.0 : gross - gross / (1 + rate);

  /// Tax on an amount [net] after discounts: inside it when [included],
  /// otherwise added on top at [rate].
  static double taxOn(double net, double rate, {required bool included}) =>
      included ? includedTax(net, rate) : net * rate;

  /// What the customer pays for [net]: [net] itself when tax is included,
  /// otherwise [net] plus tax.
  static double grossOf(double net, double rate, {required bool included}) =>
      included ? net : net * (1 + rate);

  static Map<String, double> computeTotals(
    List products,
    bool Function(dynamic product) filteredCondition, {
    double? taxRate,
    bool? taxIncluded,
  }) {
    double subtotal = 0.0;
    double totalDiscount = 0.0;

    final List matchedItems = products.where(filteredCondition).toList();

    // First pass: sum product line items and convert line percentage discounts
    // into monetary discount amounts.
    for (final item in matchedItems) {
      if (item is! Map || isDiscountRow(item)) continue;

      final double unitPrice = toDouble(item['price']);
      final int quantity = safeQuantity(item);
      final double itemSubtotal = unitPrice * quantity;
      final double itemDiscount = lineDiscountAmount(
        item,
        baseAmount: itemSubtotal,
        eligibilityAmount: itemSubtotal,
      );

      subtotal += itemSubtotal;
      totalDiscount += itemDiscount;
    }

    // Second pass: apply cart discount rows only when active/not expired and
    // cart subtotal >= minSpend.
    for (final item in matchedItems) {
      if (item is! Map || !isDiscountRow(item)) continue;
      if (isDiscountExpired(item)) continue;
      if (!meetsMinSpend(item, subtotal)) continue;

      final double remainingBase = (subtotal - totalDiscount).clamp(
        0.0,
        double.infinity,
      );
      totalDiscount += lineDiscountAmount(
        item,
        baseAmount: remainingBase,
        eligibilityAmount: subtotal,
      );
    }

    totalDiscount = totalDiscount.clamp(0.0, subtotal);
    final double taxable = (subtotal - totalDiscount).clamp(
      0.0,
      double.infinity,
    );
    final double rate = taxRate ?? Amounts.defaultTax;
    final bool included = taxIncluded ?? Amounts.taxIncluded;
    final double tax = taxOn(taxable, rate, included: included);
    final double grandTotal = grossOf(taxable, rate, included: included);

    return {
      'subtotal': subtotal,
      'discounts': totalDiscount,
      'tax': tax,
      'grandTotal': grandTotal,
    };
  }

  /// Convenience helper specifically for `Cart.cart` items.
  static Map<String, double> computeCartTotals(List cartItems) {
    return computeTotals(
      cartItems,
      (item) => item is Map && item['isSelected'] != false,
    );
  }

  // ---------------------------------------------------------------------------
  // What the customer actually paid per line (for refunds and replacements)
  // ---------------------------------------------------------------------------

  /// Key on a sale line: amount paid per unit, after the line's own discount,
  /// its share of any cart-wide discount, and tax.
  static const String paidUnitPriceKey = 'paidUnitPrice';

  /// Key on a sale line: the tax included in [paidUnitPriceKey].
  static const String paidUnitTaxKey = 'paidUnitTax';

  static double roundMoney(double value) => (value * 100).roundToDouble() / 100;

  /// Tax rate used for [sale]: the rate saved at checkout, or worked out from
  /// the sale's own totals for older sales.
  static double taxRateOf(Map sale, {double? fallback}) {
    final dynamic saved = sale['taxRate'];
    if (saved is num && saved >= 0) return saved.toDouble();

    final double subtotal = toDouble(
      sale['originalSubtotal'] ?? sale['subtotal'],
    );
    final double discounts = toDouble(
      sale['originalDiscounts'] ?? sale['discounts'] ?? sale['discount'],
    );
    final double tax = toDouble(sale['originalTax'] ?? sale['tax']);
    final double taxable = subtotal - discounts;
    if (taxable > 0 && tax > 0) return tax / taxable;
    return fallback ?? 0.0;
  }

  /// Returns copies of [items] where every product line carries
  /// [paidUnitPriceKey] and [paidUnitTaxKey].
  ///
  /// Lines that already have them (stamped at checkout) are left alone. The
  /// rest of [grandTotal] / [tax] is shared across the remaining lines in
  /// proportion to their price after line discounts. That spreads cart
  /// discounts and tax the same way the checkout applied them, so the paid
  /// amounts always add up to what the customer paid.
  static List<Map<String, dynamic>> withPaidAmounts(
    List items, {
    required double grandTotal,
    required double tax,
  }) {
    final List<Map<String, dynamic>> result = [
      for (final raw in items)
        if (raw is Map) Map<String, dynamic>.from(raw),
    ];

    double stampedPaid = 0.0;
    double stampedTax = 0.0;
    double unstampedNet = 0.0;
    final List<Map<String, dynamic>> unstamped = [];

    for (final Map<String, dynamic> line in result) {
      if (isDiscountRow(line)) continue;
      final int qty = safeQuantity(line);
      if (line[paidUnitPriceKey] is num) {
        stampedPaid += toDouble(line[paidUnitPriceKey]) * qty;
        stampedTax += toDouble(line[paidUnitTaxKey]) * qty;
      } else {
        unstamped.add(line);
        unstampedNet += unitFinalPrice(line) * qty;
      }
    }
    if (unstamped.isEmpty) return result;

    final double paidLeft = (grandTotal - stampedPaid).clamp(
      0.0,
      double.infinity,
    );
    final double taxLeft = (tax - stampedTax).clamp(0.0, paidLeft);

    for (final Map<String, dynamic> line in unstamped) {
      final double unitNet = unitFinalPrice(line);
      if (unstampedNet <= 0) {
        line[paidUnitPriceKey] = 0.0;
        line[paidUnitTaxKey] = 0.0;
        continue;
      }
      final double share = unitNet / unstampedNet;
      line[paidUnitPriceKey] = paidLeft * share;
      line[paidUnitTaxKey] = taxLeft * share;
    }
    return result;
  }

  /// Paid amount per unit for a line stamped by [withPaidAmounts]. For an
  /// unstamped line (e.g. a new product chosen in a replacement) this is the
  /// current price after its own discount, plus tax at [taxRate].
  static double paidUnitPrice(
    Map line, {
    double taxRate = 0.0,
    bool taxIncluded = false,
  }) {
    if (line[paidUnitPriceKey] is num) return toDouble(line[paidUnitPriceKey]);
    return grossOf(unitFinalPrice(line), taxRate, included: taxIncluded);
  }

  static double paidUnitTax(
    Map line, {
    double taxRate = 0.0,
    bool taxIncluded = false,
  }) {
    if (line[paidUnitTaxKey] is num) return toDouble(line[paidUnitTaxKey]);
    return taxOn(unitFinalPrice(line), taxRate, included: taxIncluded);
  }

  /// Gives a line taken at today's price its paid amounts: price after its
  /// own discount, plus tax at [taxRate]. Used for replacement products.
  static Map<String, dynamic> stampAtCurrentPrice(
    Map line, {
    required double taxRate,
    bool taxIncluded = false,
  }) {
    final Map<String, dynamic> copy = Map<String, dynamic>.from(line)
      ..remove(paidUnitPriceKey)
      ..remove(paidUnitTaxKey);
    final double unitNet = unitFinalPrice(copy);
    copy[paidUnitPriceKey] = grossOf(unitNet, taxRate, included: taxIncluded);
    copy[paidUnitTaxKey] = taxOn(unitNet, taxRate, included: taxIncluded);
    return copy;
  }

  /// Cart-wide discounts that stop qualifying after a partial return.
  ///
  /// A cart discount with a minimum spend (e.g. "£20 off over £50") was
  /// earned by the whole basket. When the items the customer keeps no longer
  /// reach that minimum, the discount no longer applies to them, so its share
  /// on the kept items (plus the tax on it) is taken back out of the refund.
  ///
  /// [allLines] are the sale's lines before the return (including discount
  /// rows); [keptLines] the product lines the customer keeps. Returns one
  /// entry per lost discount: `name`, `minSpend`, `clawback`.
  static List<Map<String, dynamic>> lostCartDiscounts({
    required List allLines,
    required List keptLines,
    required double taxRate,
    bool taxIncluded = false,
  }) {
    double gross(List lines) => lines
        .where((l) => l is Map && !isDiscountRow(l))
        .fold(0.0, (s, l) => s + toDouble(l['price']) * safeQuantity(l));
    double net(List lines) => lines
        .where((l) => l is Map && !isDiscountRow(l))
        .fold(0.0, (s, l) => s + unitFinalPrice(l) * safeQuantity(l));

    final double originalGross = gross(allLines);
    final double originalNet = net(allLines);
    final double keptGross = gross(keptLines);
    final double keptNet = net(keptLines);
    if (originalNet <= 0 || keptNet <= 0) return const [];

    final List<Map<String, dynamic>> lost = [];
    double runningBase = originalNet;
    for (final raw in allLines) {
      if (raw is! Map || !isDiscountRow(raw) || raw['isSelected'] == false) {
        continue;
      }
      final double minSpend = minSpendFor(raw);
      // Discounts that didn't apply at checkout can't be lost now.
      if (!meetsMinSpend(raw, originalGross)) continue;

      final double value = toDouble(raw['discountValue'] ?? raw['discount']);
      if (value <= 0) continue;
      final double amount =
          (isPercentageType(raw['discountType']?.toString())
                  ? percentageToAmount(runningBase, value)
                  : value)
              .clamp(0.0, runningBase);
      runningBase -= amount;

      if (minSpend <= 0 || meetsMinSpend(raw, keptGross)) continue;
      final double share = amount * (keptNet / originalNet);
      lost.add({
        'name': raw['name']?.toString() ?? 'Discount',
        'minSpend': minSpend,
        'clawback': roundMoney(grossOf(share, taxRate, included: taxIncluded)),
      });
    }
    return lost;
  }

  /// Sale totals rebuilt from stamped lines, so they always match the paid
  /// amounts used for refunds: subtotal (list prices), discounts, tax, total.
  static Map<String, double> totalsFromPaidLines(
    List items, {
    bool taxIncluded = false,
  }) {
    double subtotal = 0.0;
    double tax = 0.0;
    double grandTotal = 0.0;
    for (final raw in items) {
      if (raw is! Map || isDiscountRow(raw)) continue;
      final int qty = safeQuantity(raw);
      subtotal += toDouble(raw['price']) * qty;
      tax += toDouble(raw[paidUnitTaxKey]) * qty;
      grandTotal += toDouble(raw[paidUnitPriceKey]) * qty;
    }
    // Tax-inclusive list prices compare with the total paid; otherwise
    // with the total before tax.
    final double net = taxIncluded ? grandTotal : grandTotal - tax;
    final double discounts = (subtotal - net).clamp(0.0, double.infinity);
    return {
      'subtotal': roundMoney(subtotal),
      'discounts': roundMoney(discounts),
      'tax': roundMoney(tax),
      'grandTotal': roundMoney(grandTotal),
    };
  }
}
