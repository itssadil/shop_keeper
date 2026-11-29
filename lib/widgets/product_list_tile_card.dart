import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_colors.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/product_promo_helper.dart';

class ProductListTileCard extends StatelessWidget {
  const ProductListTileCard({
    super.key,
    required this.item,
    required this.isForCart,
    this.isDiscountRow = false,
    required this.onTap,
    required this.onCartAction,
  });

  final dynamic item;
  final bool isForCart;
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
    final double discountVal = ProductPricingHelper.toDouble(
      item['discountValue'] ?? item['discount'],
      0.0,
    );
    final bool isPercent = ProductPricingHelper.isPercentageType(discountType);
    final bool isFree = _isFreeItemType(discountType);

    final double unitDiscountAmt = !isDiscount && !isFree && discountVal > 0
        ? (isPercent
        ? ProductPricingHelper.percentageToAmount(sellPrice, discountVal)
        : discountVal.clamp(0.0, sellPrice))
        : 0.0;
    final double discountedSellPrice =
    (sellPrice - unitDiscountAmt).clamp(0.0, sellPrice);
    final bool hasPriceDiscount = !isDiscount && !isFree && unitDiscountAmt > 0;

    final int freeCount = ProductPricingHelper.toInt(item['freeCount'], 0);
    final int freeProductQty =
    ProductPricingHelper.toInt(item['freeProductQty'], 1);
    final String freeProductName = item['freeProductName']?.toString() ?? '';
    final int freeSets = freeCount > 0 ? (qty ~/ freeCount) : 0;
    final int totalFreeQty = freeSets * freeProductQty;
    final double resolvedFreePrice =
    ProductPricingHelper.toDouble(item['freeProductPrice'], 0.0) > 0
        ? ProductPricingHelper.toDouble(item['freeProductPrice'], 0.0) *
        (isForCart ? totalFreeQty : freeProductQty)
        : ProductPromoHelper.resolveFreeProductPrice(
      freeProductName,
      isForCart ? totalFreeQty : freeProductQty,
    );

    final String valText = isPercent
        ? '${discountVal.toStringAsFixed(discountVal % 1 == 0 ? 0 : 1)}% OFF'
        : '$currency${discountVal.toStringAsFixed(2)} OFF';

    final String discountSummaryText = isFree
        ? (freeProductName.isNotEmpty
        ? 'Free: ${isForCart ? totalFreeQty : freeProductQty}x $freeProductName (buy ${freeCount > 0 ? freeCount : 1})'
        : 'Free Item Promo')
        : isDiscount
        ? 'Discount: $valText minimum: $currency${minSpend.toStringAsFixed(2)}'
        : 'Discount: $valText';

    final String trailingMainText = isDiscount
        ? (isPercent
        ? '-%${discountVal.toStringAsFixed(discountVal % 1 == 0 ? 0 : 1)}'
        : '-$currency${discountVal.toStringAsFixed(discountVal % 1 == 0 ? 0 : 2)}')
        : isForCart
        ? '$currency${(ProductPricingHelper.unitFinalPrice(item) * qty).toStringAsFixed(2)}'
        : hasPriceDiscount
        ? '$currency${discountedSellPrice.toStringAsFixed(2)}'
        : '$currency${sellPrice.toStringAsFixed(2)}';

    final String? trailingSubText = isDiscount
        ? '$currency${minSpend.toStringAsFixed(2)}'
        : isForCart
        ? '$currency${(sellPrice * qty).toStringAsFixed(2)}'
        : hasPriceDiscount
        ? '$currency${sellPrice.toStringAsFixed(2)}'
        : (ogPrice > sellPrice
        ? '$currency${ogPrice.toStringAsFixed(2)}'
        : null);

    final bool inCart = _isItemInCart(item);
    final bool canPressCart = inCart || !isOutOfStock;

    return Opacity(
      opacity: isInactiveDiscount ? 0.45 : 1.0,
      child: Card(
        margin: const EdgeInsets.symmetric(vertical: 5),
        color: isInactiveDiscount ? Colors.grey.shade100 : null,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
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
                            : isForCart
                            ? 'barcode: $barcode  •  qty: $qty'
                            : 'barcode: $barcode  •  stock: $stock',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade600,
                        ),
                      ),
                      if (isDiscount || discountVal > 0 || isFree) ...[
                        const SizedBox(height: 2),
                        Text(
                          discountSummaryText,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: isInactiveDiscount
                                ? Colors.grey.shade600
                                : Colors.green.shade700,
                          ),
                        ),
                        if (isDiscount) ...[
                          const SizedBox(height: 2),
                          Text(
                            _expiryLabel(item),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: isInactiveDiscount
                                  ? Colors.red.shade600
                                  : Colors.grey.shade700,
                            ),
                          ),
                        ],
                        if (isForCart && isFree && totalFreeQty > 0)
                          Text(
                            'Bonus: +$totalFreeQty $freeProductName${resolvedFreePrice > 0 ? ' (val $currency${resolvedFreePrice.toStringAsFixed(2)})' : ''}',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.green.shade800,
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      trailingMainText,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: isInactiveDiscount
                            ? Colors.grey.shade600
                            : (isDiscount
                            ? Colors.green.shade700
                            : CustomColors.primaryColor),
                      ),
                    ),
                    if (trailingSubText != null)
                      Text(
                        trailingSubText,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade600,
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
                      inCart
                          ? Icons.remove_shopping_cart
                          : Icons.add_shopping_cart,
                      color: inCart
                          ? Colors.red
                          : (isOutOfStock
                          ? Colors.grey.shade400
                          : CustomColors.primaryColor),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}