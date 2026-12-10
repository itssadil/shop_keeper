import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// Items that aren't in the catalogue (forgotten, one-off or not set up
/// yet), added to the cart by hand from the Sell screen's "Unknown items"
/// box. They sell like any line (price, quantity, an optional discounted
/// price each) but never touch product stock.
///
/// Each line remembers the date it was sold at. A date in the past (a sale
/// made while the app was off or not working, or from home) dates the whole
/// sale: the sale's `completedAt` is that date, `recordedAt` when it was
/// entered, and `backdated` is true.
class UnknownItems {
  UnknownItems._();

  static const String flag = 'unknownItem';
  static const String soldAtKey = 'unknownSoldAt';
  static const String discountPriceKey = 'unknownDiscountPrice';

  /// Sale keys set when the sale is dated earlier than it was entered.
  static const String backdatedKey = 'backdated';
  static const String recordedAtKey = 'recordedAt';

  static const int maxNameLength = 60;
  static const int maxQuantity = 9999;

  /// How far back a sale can be dated.
  static const Duration maxBackdate = Duration(days: 366 * 2);

  /// Within this of now counts as "now" (the time it took to fill the form).
  static const Duration nowTolerance = Duration(minutes: 1);

  static bool isUnknown(dynamic item) => item is Map && item[flag] == true;

  /// "Item 1", then "Item 2"… for the next unknown item in [cart].
  static String nextName(List cart) {
    final Set<String> used = {
      for (final dynamic i in cart)
        if (isUnknown(i)) (i as Map)['name']?.toString().trim() ?? '',
    };
    int n = 1;
    while (used.contains('Item $n')) {
      n++;
    }
    return 'Item $n';
  }

  static double? parseMoney(String? text) {
    final String t = (text ?? '').trim().replaceAll(',', '');
    if (t.isEmpty) return null;
    return double.tryParse(t);
  }

  static String? validateName(String? name) {
    final String n = (name ?? '').trim();
    if (n.isEmpty) return 'Enter a name for the item.';
    if (n.length > maxNameLength) {
      return 'Keep the name under $maxNameLength characters.';
    }
    return null;
  }

  static String? validateQuantity(String? text) {
    final int? q = int.tryParse((text ?? '').trim());
    if (q == null || q <= 0) return 'Enter a quantity of 1 or more.';
    if (q > maxQuantity) return 'Enter at most $maxQuantity.';
    return null;
  }

  static String? validatePrice(String? text) {
    final double? v = parseMoney(text);
    if ((text ?? '').trim().isEmpty) return 'Enter the price.';
    if (v == null || v.isNaN || v.isInfinite) return 'Enter a number.';
    if (v <= 0) return 'The price must be more than 0.';
    return null;
  }

  /// Optional; when given it must be below [priceText]'s price.
  static String? validateDiscountPrice(String? text, String? priceText) {
    if ((text ?? '').trim().isEmpty) return null;
    final double? v = parseMoney(text);
    if (v == null || v.isNaN || v.isInfinite) return 'Enter a number.';
    if (v < 0) return 'The discount price can\'t be below 0.';
    final double? price = parseMoney(priceText);
    if (price != null && v >= price) {
      return 'It must be lower than the price (leave empty for no discount).';
    }
    return null;
  }

  /// The line total: [quantity] × the discount price each when given,
  /// otherwise × [price].
  static double lineTotal({
    required double price,
    required int quantity,
    double? discountPrice,
  }) => ProductPricingHelper.roundMoney(
    (discountPrice != null && discountPrice < price ? discountPrice : price) *
        quantity,
  );

  /// The cart line. Its discount is stored as a percentage so the line
  /// stays right if the quantity changes in the cart.
  static Map<String, dynamic> build({
    required String name,
    required int quantity,
    required double price,
    double? discountPrice,
    required DateTime soldAt,
    String? barcode,
  }) {
    final bool discounted =
        discountPrice != null && discountPrice >= 0 && discountPrice < price;
    return {
      'type': 'product',
      flag: true,
      'name': name.trim(),
      'barcode': barcode ?? 'unknown-${DateTime.now().microsecondsSinceEpoch}',
      'price': ProductPricingHelper.roundMoney(price),
      'quantity': quantity,
      'isSelected': true,
      'discountType': discounted ? 'percentages' : 'amount',
      'discountValue': discounted ? (price - discountPrice) / price * 100 : 0,
      discountPriceKey: discounted
          ? ProductPricingHelper.roundMoney(discountPrice)
          : null,
      soldAtKey: soldAt.toIso8601String(),
    };
  }

  static DateTime? soldAtOf(Map item) =>
      DateTime.tryParse(item[soldAtKey]?.toString() ?? '');

  static double? discountPriceOf(Map item) {
    final dynamic v = item[discountPriceKey];
    return v == null ? null : ProductPricingHelper.toDouble(v);
  }

  /// The date the sale in [cart] should carry, when an unknown item was
  /// dated earlier than [now]: the earliest such date. Null for "now".
  static DateTime? saleDateFor(List cart, DateTime now) {
    DateTime? earliest;
    for (final dynamic i in cart) {
      if (!isUnknown(i) || (i as Map)['isSelected'] == false) continue;
      final DateTime? at = soldAtOf(i);
      if (at == null || !at.isBefore(now.subtract(nowTolerance))) continue;
      if (earliest == null || at.isBefore(earliest)) earliest = at;
    }
    return earliest;
  }

  /// Dates [sale] (built at [recordedAt]) at [soldAt].
  static void backdate(
    Map<String, dynamic> sale, {
    required DateTime soldAt,
    required DateTime recordedAt,
  }) {
    sale['completedAt'] = soldAt;
    sale[backdatedKey] = true;
    sale[recordedAtKey] = recordedAt.toIso8601String();
    // Sync compares changes by when they were made, not the sale date.
    sale['updatedAt'] = recordedAt.toIso8601String();
  }

  static bool isBackdated(Map sale) => sale[backdatedKey] == true;

  static DateTime? recordedAtOf(Map sale) =>
      DateTime.tryParse(sale[recordedAtKey]?.toString() ?? '');
}
