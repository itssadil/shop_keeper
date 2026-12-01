import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/theme/app_theme.dart';

class AddToCartDialog extends StatefulWidget {
  final dynamic product;
  final void Function(int quantity) onConfirm;

  const AddToCartDialog({
    super.key,
    required this.product,
    required this.onConfirm,
  });

  @override
  State<AddToCartDialog> createState() => _AddToCartDialogState();
}

class _AddToCartDialogState extends State<AddToCartDialog> {
  int _selectedQty = 1;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String currency = Currencies.selectedSymbol;
    final String name = widget.product['name']?.toString() ?? 'Product';
    final double unitPrice = ProductPricingHelper.toDouble(
      widget.product['price'],
    );
    final int stock = ProductPricingHelper.toInt(widget.product['stock']);
    final int maxQty = stock > 0 ? stock : 99;

    return AlertDialog(
      title: Text('Add "$name"'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Unit Price: $currency${unitPrice.toStringAsFixed(2)}',
            style: TextStyle(fontSize: 13, color: p.textMuted),
          ),
          if (stock > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Available Stock: $stock',
                style: TextStyle(fontSize: 12, color: p.textMuted),
              ),
            ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                onPressed: _selectedQty > 1
                    ? () => setState(() => _selectedQty--)
                    : null,
                icon: const Icon(Icons.remove_circle_outline),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  '$_selectedQty',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              IconButton(
                onPressed: _selectedQty < maxQty
                    ? () => setState(() => _selectedQty++)
                    : null,
                icon: const Icon(Icons.add_circle_outline),
              ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () {
            widget.onConfirm(_selectedQty);
            Navigator.of(context).pop();
          },
          child: const Text('Add to Cart'),
        ),
      ],
    );
  }
}
