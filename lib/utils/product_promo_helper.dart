import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

class ProductPromoHelper {
  static int parseAndClamp(
    TextEditingController controller, {
    required int minValue,
  }) {
    final int parsed = int.tryParse(controller.text.trim()) ?? minValue;
    final int clamped = parsed < minValue ? minValue : parsed;
    controller.text = '$clamped';
    return clamped;
  }

  static int initialOption(String type) {
    if (type == '%' || type == 'percentages') return 0;
    if (type == '\$' || type == 'amount') return 1;
    if (type == 'free item' || type == 'free') return 2;
    return 0;
  }

  static String discountTypeForOption(int optionIndex) {
    if (optionIndex == 0) return 'percentages';
    if (optionIndex == 1) return 'amount';
    return 'free';
  }

  static String discountLabelForOption(int optionIndex) {
    if (optionIndex == 0) return 'Discount (%)';
    // The store's currency (was always "$", even for £ / ৳ stores).
    if (optionIndex == 1) return 'Discount (${Currencies.selectedSymbol})';
    return 'Select Free Item';
  }

  static double resolveFreeProductPrice(String? freeProductName, int freeQty) {
    if (freeProductName == null || freeProductName.isEmpty) return 0.0;

    final matched = Products.products.cast().firstWhere(
      (item) => item?['name']?.toString() == freeProductName,
      orElse: () => null,
    );

    final double unitPrice = (matched?['price'] as num?)?.toDouble() ?? 0.0;
    return unitPrice * freeQty;
  }
}
