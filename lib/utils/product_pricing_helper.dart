import 'package:shopkeeper/utils/amounts.dart';
import 'package:shopkeeper/utils/lists.dart';

class ProductPricingHelper {
  static double toDouble(dynamic value, [double fallback = 0.0]) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? fallback;
  }

  static int toInt(dynamic value, [int fallback = 0]) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  static int safeQuantity(dynamic item) {
    final int qty = toInt(item['quantity'], 1);
    return qty < 1 ? 1 : qty;
  }

  static double unitFinalPrice(dynamic item) {
    final double unitPrice = toDouble(item['price']);
    final String discountType = item['discountType']?.toString() ?? '';
    final double discountValue = toDouble(item['discountValue']);

    double price = unitPrice;
    if (discountType == 'percentage') {
      price = unitPrice - (unitPrice * (discountValue / 100.0));
    } else if (discountType == 'amount') {
      price = unitPrice - discountValue;
    }
    return price < 0 ? 0.0 : price;
  }

  static Map<String, double> computeTotals(
      List products,
      bool Function(dynamic product) filteredCondition,
      ) {
    double subtotal = 0.0;
    double totalDiscount = 0.0;

    for (final product in products.where(filteredCondition)) {
      final double unitPrice = toDouble(product['price']);
      final int quantity = safeQuantity(product);
      final double itemSubtotal = unitPrice * quantity;
      final double itemFinal = unitFinalPrice(product) * quantity;

      subtotal += itemSubtotal;
      totalDiscount += (itemSubtotal - itemFinal);
    }

    for (final discount in Discounts.discounts) {
      if (discount['isSelected'] != true) continue;
      final String type = discount['discountType']?.toString() ?? 'amount';
      final double value = toDouble(discount['discountValue']);
      final double base = subtotal - totalDiscount;
      final double extra = type == 'percentage' ? base * (value / 100.0) : value;
      totalDiscount += extra < 0 ? 0.0 : extra;
    }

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
}