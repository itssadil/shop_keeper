import 'package:shopkeeper/cart/unknown_items.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:flutter/material.dart';
import 'package:shopkeeper/products/product_discount.dart';
import 'package:shopkeeper/products/product_image_widgets.dart';
import 'package:shopkeeper/products/product_images.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/product_promo_helper.dart';
import 'package:shopkeeper/theme/app_theme.dart';

class ProductListTileCard extends StatelessWidget {
  const ProductListTileCard({
    super.key,
    required this.item,
    required this.isForCart,
    this.isDiscountRow = false,
    required this.onTap,
    required this.onCartAction,
    this.receipt = false,
  });

  final dynamic item;
  final bool isForCart;

  /// A cart line as a compact receipt row: "2x Tea", the line total and a
  /// remove button (tap the row to change quantity or discount).
  final bool receipt;
  final bool isDiscountRow;
  final VoidCallback onTap;
  final VoidCallback onCartAction;

  bool _isFreeItemType(String? type) {
    final String normalized = (type ?? '').toLowerCase().trim();
    return normalized == 'free item' || normalized == 'free';
  }

  bool _isItemInCart(dynamic target) {
    if (target is! Map) return false;
    final String barcode = target['barcode']?.toString() ?? '';
    if (barcode.isNotEmpty) {
      return Cart.cart.any(
        (c) =>
            c is Map &&
            c['isSelected'] == true &&
            c['barcode']?.toString() == barcode,
      );
    }
    return target['isSelected'] == true;
  }

  String _expiryLabel(dynamic target) {
    final String mode = ProductPricingHelper.expiryTypeFor(target);
    if (mode == 'calendar') {
      final DateTime? dt = ProductPricingHelper.expiryDateFor(target);
      if (dt != null) {
        final String d =
            '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
        return 'Expiry: Calendar ($d)';
      }
      return 'Expiry: Calendar (No date)';
    }
    if (mode == 'limited') {
      final int uses = ProductPricingHelper.remainingUsesFor(target);
      return 'Expiry: Limited ($uses left)';
    }
    final bool isActive = target is Map ? target['isActive'] != false : true;
    return isActive
        ? 'Expiry: Until turned off (Active)'
        : 'Expiry: Turned off';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    if (item is! Map) return const SizedBox.shrink();

    final String currency = Currencies.selectedSymbol;
    final bool isDiscount =
        isDiscountRow || ProductPricingHelper.isDiscountRow(item);
    final bool isInactiveDiscount =
        isDiscount && ProductPricingHelper.isDiscountExpired(item);

    final String name = item['name']?.toString() ?? 'Item';
    final String barcode = item['barcode']?.toString() ?? '';
    final int qty = ProductPricingHelper.safeQuantity(item);
    final int stock = ProductPricingHelper.toInt(item['stock'], 0);
    final bool isOutOfStock = !isDiscount && !isForCart && stock <= 0;

    final double sellPrice = ProductPricingHelper.toDouble(item['price'], 0.0);
    final double ogPrice = ProductPricingHelper.toDouble(
      item['ogPrice'],
      sellPrice,
    );
    final double minSpend = ProductPricingHelper.minSpendFor(item);

    final String discountType = item['discountType']?.toString() ?? '';
    // Members-only discounts show in the catalogue like any discount (as a
    // member price); in the cart they count only once a member is verified.
    final bool membersOnly =
        !isDiscount && item['membersOnly'] == true && Membership.isOn;
    // In the cart: the verified member's tier (Blue / Bronze / Gold).
    final MemberTier? tier = isForCart ? Membership.lineTier(item) : null;
    final bool unlocked = Membership.discountUnlocked(item);
    final double offeredVal = ProductPricingHelper.toDouble(
      item['discountValue'] ?? item['discount'],
      0.0,
    );
    final double discountVal = isForCart && !unlocked ? 0.0 : offeredVal;
    final bool isPercent = ProductPricingHelper.isPercentageType(discountType);
    final bool isFree = _isFreeItemType(discountType);
    final bool lockedMemberOffer =
        isForCart && membersOnly && !unlocked && (offeredVal > 0 || isFree);
    // The card a members-only offer needs (Blue: any member card).
    final String cardNeeded = Membership.minTierOf(item).cardNeeded;

    // Catalogue (Products list): the same card rule as the Sell grid, with
    // a members-only discount shown as a member price.
    final ProductDiscount deal = ProductDiscount.of(item, memberPreview: true);
    final bool hasPriceDiscount = !isDiscount && !isForCart && deal.applies;
    final double discountedSellPrice = deal.finalPrice;

    final int freeCount = ProductPricingHelper.toInt(item['freeCount'], 0);
    final int freeProductQty = ProductPricingHelper.toInt(
      item['freeProductQty'],
      1,
    );
    final String freeProductName = item['freeProductName']?.toString() ?? '';
    final int freeSets = freeCount > 0 && !lockedMemberOffer
        ? (qty ~/ freeCount)
        : 0;
    final int totalFreeQty = freeSets * freeProductQty;
    final double resolvedFreePrice =
        ProductPricingHelper.toDouble(item['freeProductPrice'], 0.0) > 0
        ? ProductPricingHelper.toDouble(item['freeProductPrice'], 0.0) *
              (isForCart ? totalFreeQty : freeProductQty)
        : ProductPromoHelper.resolveFreeProductPrice(
            freeProductName,
            isForCart ? totalFreeQty : freeProductQty,
          );

    final double shownVal = tier != null && isPercent
        ? ProductPricingHelper.shownPercent(item)
        : offeredVal;
    final String valText = isPercent
        ? '${shownVal.toStringAsFixed(shownVal % 1 == 0 ? 0 : 1)}% OFF'
        : '$currency${offeredVal.toStringAsFixed(2)} OFF';

    final String freeText = freeProductName.isNotEmpty
        ? 'Free: ${isForCart && !lockedMemberOffer ? totalFreeQty : freeProductQty}x $freeProductName (buy ${freeCount > 0 ? freeCount : 1})'
        : 'Free Item Promo';
    final bool unknown = item[UnknownItems.flag] == true;
    final double? unknownDiscount = unknown
        ? UnknownItems.discountPriceOf(item as Map)
        : null;
    final String discountSummaryText = unknown
        ? (unknownDiscount != null
              ? 'Unknown item • $currency${unknownDiscount.toStringAsFixed(2)} each'
              : 'Unknown item')
        : isFree
        ? (lockedMemberOffer
              ? 'Membership $freeText with $cardNeeded'
              : membersOnly
              ? 'Membership $freeText'
              : freeText)
        : isDiscount
        ? 'Discount: $valText minimum: $currency${minSpend.toStringAsFixed(2)}'
        : membersOnly
        ? (lockedMemberOffer
              ? 'Membership Discount: $valText with $cardNeeded'
              : tier != null
              ? '${tier.discountLabel}: $valText'
              : 'Membership Discount: $valText')
        : 'Discount: $valText';

    // The cart line before and after its own discount.
    final double cartGross = sellPrice * qty;
    final double cartNet = ProductPricingHelper.unitFinalPrice(item) * qty;
    final bool cartDiscounted = cartNet < cartGross - 0.0001;
    final String trailingMainText = isDiscount
        ? (isPercent
              ? '-%${discountVal.toStringAsFixed(discountVal % 1 == 0 ? 0 : 1)}'
              : '-$currency${discountVal.toStringAsFixed(discountVal % 1 == 0 ? 0 : 2)}')
        : isForCart
        ? '$currency${cartNet.toStringAsFixed(2)}'
        : hasPriceDiscount
        ? '$currency${discountedSellPrice.toStringAsFixed(2)}'
        : '$currency${sellPrice.toStringAsFixed(2)}';

    final String? trailingSubText = isDiscount
        ? '$currency${minSpend.toStringAsFixed(2)}'
        : isForCart
        ? (cartDiscounted ? '$currency${cartGross.toStringAsFixed(2)}' : null)
        : hasPriceDiscount
        ? '$currency${sellPrice.toStringAsFixed(2)}'
        : (ogPrice > sellPrice
              ? '$currency${ogPrice.toStringAsFixed(2)}'
              : null);

    final bool inCart = _isItemInCart(item);
    final bool canPressCart = inCart || !isOutOfStock;

    if (receipt && isForCart) {
      final bool showNote =
          unknown ||
          isDiscount ||
          discountVal > 0 ||
          isFree ||
          lockedMemberOffer;
      return Opacity(
        opacity: isInactiveDiscount ? 0.45 : 1.0,
        child: Material(
          key: ValueKey('receipt-line-$barcode'),
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: p.border)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isDiscount ? name : '${qty}x $name',
                          key: ValueKey('receipt-line-name-$barcode'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: Color.lerp(p.textPrimary, p.textMuted, 0.35),
                          ),
                        ),
                        if (showNote) ...[
                          const SizedBox(height: 2),
                          Text(
                            discountSummaryText,
                            key: membersOnly
                                ? const ValueKey('membership-discount')
                                : null,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: isInactiveDiscount || lockedMemberOffer
                                  ? p.textMuted
                                  : p.success,
                            ),
                          ),
                        ],
                        if (isFree && totalFreeQty > 0)
                          Text(
                            'Bonus: +$totalFreeQty $freeProductName${resolvedFreePrice > 0 ? ' (val $currency${resolvedFreePrice.toStringAsFixed(2)})' : ''}',
                            style: TextStyle(fontSize: 11, color: p.success),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        trailingMainText,
                        key: ValueKey('receipt-line-total-$barcode'),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: isDiscount ? p.success : p.textPrimary,
                        ),
                      ),
                      if (!isDiscount && trailingSubText != null)
                        Text(
                          trailingSubText,
                          key: const ValueKey('struck-price'),
                          style: TextStyle(
                            fontSize: 11.5,
                            color: p.textMuted,
                            decoration: TextDecoration.lineThrough,
                          ),
                        ),
                    ],
                  ),
                  if (!isDiscount)
                    IconButton(
                      key: ValueKey('receipt-line-remove-$barcode'),
                      tooltip: 'Remove from cart',
                      visualDensity: VisualDensity.compact,
                      onPressed: onCartAction,
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: p.danger,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Opacity(
      opacity: isInactiveDiscount ? 0.45 : 1.0,
      child: SurfaceCard(
        margin: const EdgeInsets.symmetric(vertical: 5),
        color: isInactiveDiscount ? p.surfaceAlt : null,
        radius: 14,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        onTap: onTap,
        child: Row(
          children: [
            // The product photo, a placeholder when there is none. Products
            // list / search: 48 px. Sell cart: a smaller 40 px (the line's
            // current catalogue photo), so quantity and discount lines stay
            // roomy. Not on discounts or membership card lines.
            if (!isDiscount && !isForCart) ...[
              ProductThumbnail(product: item as Map, size: 48),
              const SizedBox(width: 12),
            ] else if (!isDiscount && !Membership.isCardLine(item)) ...[
              ProductThumbnail(
                key: const Key('cart-line-thumbnail'),
                product: ProductImages.photoSourceFor(item as Map),
                size: 40,
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CustomTexts.titleText(
                    title: isForCart && !isDiscount ? '$name (x$qty)' : name,
                    fontSize: 15,
                    isLightColor: false,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    isDiscount
                        ? 'code: $barcode'
                        : isForCart && item[UnknownItems.flag] == true
                        ? 'Unknown item  •  qty: $qty'
                        : isForCart
                        ? 'barcode: $barcode  •  qty: $qty'
                        : 'barcode: $barcode  •  stock: $stock',
                    style: TextStyle(fontSize: 12, color: p.textMuted),
                  ),
                  if (isDiscount ||
                      discountVal > 0 ||
                      isFree ||
                      lockedMemberOffer) ...[
                    const SizedBox(height: 2),
                    Text(
                      discountSummaryText,
                      key: membersOnly
                          ? const ValueKey('membership-discount')
                          : null,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: isInactiveDiscount || lockedMemberOffer
                            ? p.textMuted
                            : p.success,
                      ),
                    ),
                    if (isDiscount) ...[
                      const SizedBox(height: 2),
                      Text(
                        _expiryLabel(item),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: isInactiveDiscount ? p.danger : p.textMuted,
                        ),
                      ),
                    ],
                    if (isForCart && isFree && totalFreeQty > 0)
                      Text(
                        'Bonus: +$totalFreeQty $freeProductName${resolvedFreePrice > 0 ? ' (val $currency${resolvedFreePrice.toStringAsFixed(2)})' : ''}',
                        style: TextStyle(fontSize: 11, color: p.success),
                      ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (hasPriceDiscount) ...[
                  DiscountBadge(
                    key: const ValueKey('product-discount-badge'),
                    text: deal.badge!,
                  ),
                  const SizedBox(height: 4),
                ],
                // A members-only discount: "Ⓜ £4.00", the member price.
                if (hasPriceDiscount && deal.membersOnly)
                  MemberPrice(
                    price: trailingMainText,
                    badgeKey: const ValueKey('product-member-badge'),
                    priceKey: const ValueKey('product-member-price'),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: p.primary,
                    ),
                  )
                else
                  Text(
                    trailingMainText,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: isInactiveDiscount
                          ? p.textMuted
                          : (isDiscount ? p.success : p.primary),
                    ),
                  ),
                if (trailingSubText != null)
                  Text(
                    trailingSubText,
                    key: isDiscount ? null : const ValueKey('struck-price'),
                    style: TextStyle(
                      fontSize: 12,
                      color: p.textMuted,
                      decoration: isDiscount
                          ? TextDecoration.none
                          : TextDecoration.lineThrough,
                    ),
                  ),
              ],
            ),
            if (!isDiscount) ...[
              const SizedBox(width: 8),
              IconButton(
                tooltip: inCart
                    ? 'Remove from cart'
                    : (isOutOfStock ? 'Out of stock' : 'Add to cart'),
                onPressed: canPressCart ? onCartAction : null,
                icon: Icon(
                  inCart ? Icons.remove_shopping_cart : Icons.add_shopping_cart,
                  color: inCart
                      ? p.danger
                      : (isOutOfStock ? p.textMuted : p.primary),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
