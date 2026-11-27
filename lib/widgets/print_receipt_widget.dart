import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/amounts.dart';
import 'package:shopkeeper/utils/custom_texts.dart';

class PrintReceiptWidget extends StatelessWidget {
  final Map<String, dynamic> sale;
  final String buttonLabel;
  final IconData buttonIcon;
  final Future<void> Function(Map<String, dynamic> sale)? onPrint;

  const PrintReceiptWidget({
    super.key,
    required this.sale,
    this.buttonLabel = 'Print Receipt',
    this.buttonIcon = Icons.print,
    this.onPrint,
  });

  String _formatDateTime(DateTime dt) {
    final String month = dt.month.toString().padLeft(2, '0');
    final String day = dt.day.toString().padLeft(2, '0');
    final String hour = dt.hour.toString().padLeft(2, '0');
    final String minute = dt.minute.toString().padLeft(2, '0');
    final String second = dt.second.toString().padLeft(2, '0');
    return '${dt.year}-$month-$day $hour:$minute:$second';
  }

  Future<void> _triggerPrint(BuildContext context) async {
    if (onPrint != null) {
      await onPrint!(sale);
    } else {
      debugPrint('Printing receipt barcode: ${sale['receiptBarcode']}');
    }

    if (!context.mounted) return;
    final String barcode = sale['receiptBarcode']?.toString() ?? '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Receipt sent to printer ($barcode)'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List items = (sale['items'] as List?) ?? const [];
    final String receiptBarcode = sale['receiptBarcode']?.toString() ?? '';
    final DateTime completedAt =
        (sale['completedAt'] as DateTime?) ?? DateTime.now();
    final double subtotal = (sale['subtotal'] as num?)?.toDouble() ?? 0.0;
    final double discounts = (sale['discounts'] as num?)?.toDouble() ?? 0.0;
    final double tax = (sale['tax'] as num?)?.toDouble() ?? 0.0;
    final double grandTotal = (sale['grandTotal'] as num?)?.toDouble() ?? 0.0;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CustomTexts.titleText(title: 'RECEIPT'),
            CustomTexts.subTitleText(
              title: 'Date: ${_formatDateTime(completedAt)}',
            ),
            const Divider(),
            ...items.map((item) {
              final String name = item['name']?.toString() ?? 'Item';
              final int qty = (item['quantity'] as num?)?.toInt() ?? 1;
              final double price = (item['price'] as num?)?.toDouble() ?? 0.0;
              final double lineTotal = price * qty;

              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    CustomTexts.subTitleText(title: '$name x$qty'),
                    CustomTexts.subTitleText(
                      title: '\$${lineTotal.toStringAsFixed(2)}',
                    ),
                  ],
                ),
              );
            }),
            const Divider(),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                CustomTexts.subTitleText(title: 'Subtotal'),
                CustomTexts.subTitleText(
                  title: '\$${subtotal.toStringAsFixed(2)}',
                ),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                CustomTexts.subTitleText(title: 'Discounts'),
                CustomTexts.subTitleText(
                  title: '-\$${discounts.toStringAsFixed(2)}',
                ),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                CustomTexts.subTitleText(
                  title: 'Tax(${Amounts.defaultTax * 100}%)',
                ),
                CustomTexts.subTitleText(title: '\$${tax.toStringAsFixed(2)}'),
              ],
            ),
            const Divider(),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                CustomTexts.titleText(title: 'GRAND TOTAL'),
                CustomTexts.titleText(
                  title: '\$${grandTotal.toStringAsFixed(2)}',
                ),
              ],
            ),
            if (receiptBarcode.isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: BarcodeWidget(
                  barcode: Barcode.code128(),
                  data: receiptBarcode,
                  height: 65,
                  drawText: true,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Colors.black,
                    letterSpacing: 1.5,
                  ),
                  errorBuilder: (context, error) => Center(
                    child: Text('Invalid barcode: $receiptBarcode'),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: () => _triggerPrint(context),
              icon: Icon(buttonIcon),
              label: Text(buttonLabel),
            ),
          ],
        ),
      ),
    );
  }
}