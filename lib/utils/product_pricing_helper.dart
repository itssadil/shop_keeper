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
    final String itemType = (item['type'] ?? '').toString().toLowerCase().trim();
    final String barcode =
    (item['barcode']?.toString() ?? '').trim().toLowerCase();
    return itemType == 'discount' ||
        barcode == Discounts.additionalDiscountBarcode ||
        barcode == 'discount' ||
        item['name'] == 'Additional Discount';
  }

  static String expiryTypeFor(dynamic item) {
    if (item is! Map) return 'manual';
    final String raw =
    (item['expiryType']?.toString() ?? 'manual').toLowerCase().trim();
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
        final DateTime endOfExpiryDay =
        DateTime(exp.year, exp.month, exp.day, 23, 59, 59, 999);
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
        final DateTime endOfExpiryDay =
        DateTime(exp.year, exp.month, exp.day, 23, 59, 59, 999);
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

    final double convertedAmount = isPercentageType(discountType)
        ? percentageToAmount(gross, discountValue)
        : discountValue;

    return convertedAmount.clamp(0.0, gross);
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
    final double finalLineTotal =
    (lineGross - totalLineDiscount).clamp(0.0, lineGross);
    return quantity > 0 ? finalLineTotal / quantity : finalLineTotal;
  }

  static Map<String, double> computeTotals(
      List products,
      bool Function(dynamic product) filteredCondition,
      ) {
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

      final double remainingBase =
      (subtotal - totalDiscount).clamp(0.0, double.infinity);
      totalDiscount += lineDiscountAmount(
        item,
        baseAmount: remainingBase,
        eligibilityAmount: subtotal,
      );
    }

    totalDiscount = totalDiscount.clamp(0.0, subtotal);
    final double taxable = (subtotal - totalDiscount).clamp(0.0, double.infinity);
    final double tax = taxable * Amounts.defaultTax;
    final double grandTotal = taxable + tax;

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
}