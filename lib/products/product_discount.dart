import 'package:flutter/material.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// A product's own discount as shown on catalogue cards (Sell grid and
/// Products list): the badge ("10% OFF", "£5.00 OFF"), the price before
/// and after. Uses the cart's rules for one unit ([ProductPricingHelper.
/// unitDiscount]): free-item promos, discount rows and a minimum spend
/// above one unit's price show no discounted price (they only apply in the
/// cart); members-only discounts need a verified member unless
/// [memberPreview] (the Products list shows them as a member price).
@immutable
class ProductDiscount {
  const ProductDiscount._({
    required this.price,
    required this.finalPrice,
    this.badge,
    this.membersOnly = false,
  });

  /// The regular selling price.
  final double price;

  /// The price after the discount (== [price] when none applies).
  final double finalPrice;

  /// "10% OFF" / "£5.00 OFF"; null when no discount applies.
  final String? badge;

  /// The discount is a members-only one.
  final bool membersOnly;

  bool get applies => badge != null;

  static ProductDiscount of(dynamic product, {bool memberPreview = false}) {
    final double price = product is Map
        ? ProductPricingHelper.toDouble(product['price'])
        : 0.0;
    final ProductDiscount none = ProductDiscount._(
      price: price,
      finalPrice: price,
    );
    if (product is! Map || price <= 0) return none;
    if (ProductPricingHelper.isDiscountRow(product)) return none;
    final String type = (product['discountType'] ?? '')
        .toString()
        .toLowerCase()
        .trim();
    if (type == 'free item' || type == 'free') return none;
    final double value = ProductPricingHelper.toDouble(
      product['discountValue'] ?? product['discount'],
    );
    if (value <= 0) return none;
    // A minimum spend above one unit: only a bigger cart line gets it.
    if (!ProductPricingHelper.meetsMinSpend(product, price)) return none;

    final bool membersOnly =
        product['membersOnly'] == true && Membership.isOn;
    final bool unlocked = Membership.discountUnlocked(product);
    if (!unlocked && !memberPreview) return none;

    final bool percent = ProductPricingHelper.isPercentageType(type);
    final double off;
    final double percentShown;
    if (unlocked) {
      // Exactly what the cart takes off (with the member's tier extra).
      off = ProductPricingHelper.unitDiscount(product, price);
      percentShown = ProductPricingHelper.shownPercent(product);
    } else {
      // Preview for a member: the offered discount.
      percentShown = value.clamp(0.0, 100.0);
      off = (percent ? price * percentShown / 100 : value).clamp(0.0, price);
    }
    if (off <= 0.0001) return none;
    final String cur = Currencies.selectedSymbol;
    return ProductDiscount._(
      price: price,
      finalPrice: (price - off).clamp(0.0, price),
      badge: percent
          ? '${percentShown.toStringAsFixed(percentShown % 1 == 0 ? 0 : 1)}% OFF'
          : '$cur${off.toStringAsFixed(2)} OFF',
      membersOnly: membersOnly,
    );
  }
}

/// A small filled "10% OFF" pill.
class DiscountBadge extends StatelessWidget {
  const DiscountBadge({super.key, required this.text, this.fontSize = 11});

  final String text;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: p.success,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        maxLines: 1,
        style: TextStyle(
          // White on the light theme's deep green; dark on the dark
          // theme's pale green.
          color: p.success.computeLuminance() > 0.4
              ? const Color(0xFF0B2E1C)
              : Colors.white,
          fontSize: fontSize,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}
