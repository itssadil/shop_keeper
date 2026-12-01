import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/theme/app_theme.dart';

class QuantityStockField extends StatelessWidget {
  final TextEditingController controller;
  final bool isForCart;
  final int enteredQty;
  final int enteredStock;
  final ValueChanged<String> onChanged;
  final VoidCallback onIncrement;
  final VoidCallback onDecrement;

  const QuantityStockField({
    super.key,
    required this.controller,
    required this.isForCart,
    required this.enteredQty,
    required this.enteredStock,
    required this.onChanged,
    required this.onIncrement,
    required this.onDecrement,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final int remaining = isForCart
        ? (enteredStock - enteredQty).clamp(0, enteredStock)
        : enteredStock;
    final bool plusDisabled = isForCart && enteredQty >= enteredStock;
    final bool minusDisabled = isForCart ? enteredQty <= 1 : enteredStock <= 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CustomTexts.subTitleText(
          title: 'Stock left: $remaining',
          color: remaining <= 5 ? p.danger : null,
        ),
        const SizedBox(height: 10),
        TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          onChanged: onChanged,
          decoration: InputDecoration(
            labelText: isForCart ? 'Quantity' : 'Stock',
            suffixIcon: IconButton(
              onPressed: plusDisabled ? null : onIncrement,
              icon: Icon(
                plusDisabled ? Icons.production_quantity_limits : Icons.add,
                color: plusDisabled ? p.danger : null,
              ),
            ),
            prefixIcon: IconButton(
              onPressed: minusDisabled ? null : onDecrement,
              icon: const Icon(Icons.remove),
            ),
          ),
        ),
      ],
    );
  }
}
