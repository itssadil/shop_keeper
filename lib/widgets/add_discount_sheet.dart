import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/custom_texts.dart';

class AddDiscountSheet extends StatefulWidget {
  final void Function({
  required String name,
  required String barcode,
  required double ogPrice,
  required String discountType,
  required double discountValue,
  }) onAddDiscount;

  const AddDiscountSheet({super.key, required this.onAddDiscount});

  @override
  State<AddDiscountSheet> createState() => _AddDiscountSheetState();
}

class _AddDiscountSheetState extends State<AddDiscountSheet> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _barcodeController = TextEditingController();
  final TextEditingController _minSpendController =
  TextEditingController(text: '0.0');
  final TextEditingController _valueController = TextEditingController();
  String _selectedType = 'amount';

  @override
  void dispose() {
    _nameController.dispose();
    _barcodeController.dispose();
    _minSpendController.dispose();
    _valueController.dispose();
    super.dispose();
  }

  void _submit() {
    final String rawName = _nameController.text.trim();
    final double value = double.tryParse(_valueController.text.trim()) ?? 0.0;
    final double minSpend =
        double.tryParse(_minSpendController.text.trim()) ?? 0.0;
    final String finalName = rawName.isNotEmpty
        ? rawName
        : (_selectedType == 'percentage'
        ? 'Discount ${value.toStringAsFixed(0)}%'
        : 'Discount \$${value.toStringAsFixed(0)}');
    final String finalBarcode = _barcodeController.text.trim().isNotEmpty
        ? _barcodeController.text.trim()
        : 'discount_${DateTime.now().millisecondsSinceEpoch}';

    widget.onAddDiscount(
      name: finalName,
      barcode: finalBarcode,
      ogPrice: minSpend,
      discountType: _selectedType,
      discountValue: value,
    );

    FocusScope.of(context).unfocus();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final double bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(15, 15, 15, bottomInset + 15),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CustomTexts.titleText(title: 'Add Discount', fontSize: 18),
            const SizedBox(height: 12),
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Discount Name',
                hintText: 'e.g. Discount \$10 or VIP 10%',
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _selectedType,
              items: const [
                DropdownMenuItem(
                  value: 'amount',
                  child: Text('Fixed Amount (\$)'),
                ),
                DropdownMenuItem(
                  value: 'percentage',
                  child: Text('Percentage (%)'),
                ),
              ],
              onChanged: (val) {
                if (val != null) {
                  setState(() => _selectedType = val);
                }
              },
              decoration: const InputDecoration(
                labelText: 'Discount Type',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _valueController,
              keyboardType:
              const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: _selectedType == 'percentage'
                    ? 'Discount (%)'
                    : 'Discount Amount (\$)',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _minSpendController,
              keyboardType:
              const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Minimum Spend (\$)',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _barcodeController,
              decoration: const InputDecoration(
                labelText: 'Barcode / Key (optional)',
                hintText: 'Auto-generated if empty',
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () {
                    FocusScope.of(context).unfocus();
                    Navigator.of(context).pop();
                  },
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _submit,
                  child: const Text('Add'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}