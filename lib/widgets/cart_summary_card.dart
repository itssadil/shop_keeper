import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/amounts.dart';
import 'package:shopkeeper/utils/custom_texts.dart';

class CartSummaryCard extends StatelessWidget {
  final double subtotal;
  final double discounts;
  final double tax;
  final double grandTotal;
  final VoidCallback onCompleteSale;

  const CartSummaryCard({
    super.key,
    required this.subtotal,
    required this.discounts,
    required this.tax,
    required this.grandTotal,
    required this.onCompleteSale,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.all(5),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CustomTexts.subTitleText(title: 'Subtotal '),
                    const SizedBox(height: 3),
                    CustomTexts.subTitleText(title: 'Discounts '),
                    const SizedBox(height: 3),
                    CustomTexts.subTitleText(
                      title: 'Tax(${Amounts.defaultTax * 100}%) ',
                    ),
                    const Divider(),
                    CustomTexts.titleText(title: 'GRAND TOTAL '),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    CustomTexts.subTitleText(
                      title: '\$${subtotal.toStringAsFixed(2)}',
                    ),
                    const SizedBox(height: 3),
                    CustomTexts.subTitleText(
                      title: '-\$${discounts.toStringAsFixed(2)}',
                    ),
                    const SizedBox(height: 3),
                    CustomTexts.subTitleText(
                      title: '\$${tax.toStringAsFixed(2)}',
                    ),
                    const Divider(),
                    CustomTexts.titleText(
                      title: '\$${grandTotal.toStringAsFixed(2)}',
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 5),
            ElevatedButton(
              onPressed: onCompleteSale,
              child: const Text('Print Receipt & Complete Sale'),
            ),
          ],
        ),
      ),
    );
  }
}