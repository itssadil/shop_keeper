import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

class ProductListTileCard extends StatelessWidget {
  final dynamic item;
  final bool isForCart;
  final bool isDiscountRow;
  final VoidCallback onTap;
  final VoidCallback? onCartAction;

  const ProductListTileCard({
    super.key,
    required this.item,
    required this.isForCart,
    required this.onTap,
    this.isDiscountRow = false,
    this.onCartAction,
  });

  @override
  Widget build(BuildContext context) {
    final String name =
        item['name']?.toString() ?? (isDiscountRow ? 'Discount' : 'Product');
    final int quantity = ProductPricingHelper.safeQuantity(item);
    final double unitPrice = ProductPricingHelper.toDouble(item['price']);
    final String discountType = item['discountType']?.toString() ?? '';
    final double discountValue = ProductPricingHelper.toDouble(
      item['discountValue'],
    );
    final int stock = ProductPricingHelper.toInt(item['stock']);
    final bool isSelected = item['isSelected'] == true;

    final double unitFinal = ProductPricingHelper.unitFinalPrice(item);
    final double totalFinal = unitFinal * quantity;
    final double totalOriginal = unitPrice * quantity;

    String strikeThrough = '';
    String promoLabel = '';

    if (discountValue != 0) {
      final String minSpend = 'minimum: \$${item['ogPrice']}';
      strikeThrough = '\$${totalOriginal.toStringAsFixed(2)}';
      promoLabel = discountType == 'percentage'
          ? 'Discount: ${discountValue.toStringAsFixed(discountValue % 1 == 0 ? 0 : 1)}% OFF $minSpend'
          : 'Discount: \$${discountValue.toStringAsFixed(2)} OFF $minSpend';
    }

    if (discountType == 'free item') {
      final int freeCount = ProductPricingHelper.toInt(item['freeCount']);
      final double freePrice = ProductPricingHelper.toDouble(
        item['freeProductPrice'],
      );
      final int freeQty = ProductPricingHelper.toInt(item['freeProductQty']);
      final String freeName = item['freeProductName']?.toString() ?? '';

      if (freeCount > 0) {
        final int freeSets = quantity ~/ freeCount;
        final double freeValue = freeSets * freePrice;
        promoLabel =
            'Buy: $freeCount Get $freeName (x$freeQty) (\$${freeValue.toStringAsFixed(2)})';
        if (freeSets > 0 && freeValue > 0) {
          strikeThrough = '\$${(totalOriginal + freeValue).toStringAsFixed(2)}';
        }
      }
    }

    if (isDiscountRow) {
      final String code = item['barcode']?.toString() ?? '';
      final String valueLabel = discountType == 'percentage'
          ? '${discountValue.toStringAsFixed(discountValue % 1 == 0 ? 0 : 1)}% OFF'
          : '-\$${discountValue.toStringAsFixed(2)}';

      return Card(
        margin: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: ListTile(
                onTap: onTap,
                title: Text(
                  name,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                subtitle: code.isNotEmpty
                    ? Text(
                        'Code: $code',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.black54,
                        ),
                      )
                    : null,
                trailing: Text(
                  valueLabel,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Colors.green,
                  ),
                ),
              ),
            ),
            if (onCartAction != null)
              IconButton(
                onPressed: onCartAction,
                icon: Icon(isSelected ? Icons.check : Icons.add),
              ),
          ],
        ),
      );
    }

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: ListTile(
              onTap: onTap,
              title: Text(
                name,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 4),
                  if (item['type'] != 'discount')
                    Text(
                      isForCart ? 'Qty: $quantity' : 'Stock : $stock',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.black54,
                      ),
                    ),
                  if (!isForCart)
                    Text(
                      'code: ${item['barcode'] ?? ''}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.black54,
                      ),
                    ),
                  if (promoLabel.isNotEmpty)
                    Text(
                      promoLabel,
                      style: const TextStyle(
                        fontSize: 10,
                        color: Colors.green,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                ],
              ),
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (item['type'] == 'discount')
                    Text(
                      item['discountType'] == 'amount'?
                      '-\$${item['discountValue']}' : '-%${item['discountValue']}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.green,
                      ),
                    ),
                  if (item['type'] != 'discount')
                    Text(
                      isForCart
                          ? '\$${totalFinal.toStringAsFixed(2)}'
                          : '\$${unitFinal.toStringAsFixed(2)}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.blue,
                      ),
                    ),
                  if (strikeThrough.isNotEmpty && name != 'Additional Discount')
                    Text(
                      isForCart
                          ? strikeThrough
                          : '\$${unitPrice.toStringAsFixed(2)}',
                      style: const TextStyle(
                        decoration: TextDecoration.lineThrough,
                        color: Colors.grey,
                        fontSize: 10,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (stock != 0 && onCartAction != null)
            IconButton(
              onPressed: onCartAction,
              icon: Icon(isSelected ? Icons.check : Icons.add),
            ),
        ],
      ),
    );
  }
}
