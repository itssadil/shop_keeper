import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/theme/app_theme.dart';

class AddDiscountSheet extends StatefulWidget {
  final void Function({
  required String name,
  required String barcode,
  required double minSpend,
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
  TextEditingController(text: '0');
  final TextEditingController _valueController = TextEditingController();
  String _selectedType = 'amount';
  String? _errorMessage;

  @override
  void dispose() {
    _nameController.dispose();
    _barcodeController.dispose();
    _minSpendController.dispose();
    _valueController.dispose();
    super.dispose();
  }

  bool _isDuplicateBarcode(String barcodeLower) {
    final bool inDiscounts = Discounts.discounts.any(
          (d) =>
      d is Map &&
          (d['barcode']?.toString() ?? '').trim().toLowerCase() == barcodeLower,
    );
    if (inDiscounts) return true;

    return Products.products.any(
          (p) =>
      p is Map &&
          (p['barcode']?.toString() ?? '').trim().toLowerCase() == barcodeLower,
    );
  }

  void _submit() {
    final String name = _nameController.text.trim();
    final double? parsedValue = double.tryParse(_valueController.text.trim());
    final double? parsedMinSpend = _minSpendController.text.trim().isEmpty
        ? 0.0
        : double.tryParse(_minSpendController.text.trim());

    if (name.isEmpty) {
      setState(() => _errorMessage = 'Discount name is required.');
      return;
    }
    if (parsedValue == null || parsedValue <= 0) {
      setState(
            () => _errorMessage = 'Discount value must be greater than 0.',
      );
      return;
    }
    if (_selectedType == 'percentage' && parsedValue > 100) {
      setState(
            () => _errorMessage = 'Percentage discount cannot exceed 100%.',
      );
      return;
    }
    if (parsedMinSpend == null || parsedMinSpend < 0) {
      setState(
            () => _errorMessage = 'Minimum spend must be 0 or a positive number.',
      );
      return;
    }

    final String finalBarcode = _barcodeController.text.trim().isNotEmpty
        ? _barcodeController.text.trim()
        : 'discount_${DateTime.now().millisecondsSinceEpoch}';

    if (_isDuplicateBarcode(finalBarcode.toLowerCase())) {
      setState(
            () => _errorMessage = 'Barcode "$finalBarcode" already exists.',
      );
      return;
    }

    widget.onAddDiscount(
      name: name,
      barcode: finalBarcode,
      minSpend: parsedMinSpend,
      discountType: _selectedType == 'percentage' ? 'percentages' : 'amount',
      discountValue: parsedValue,
    );

    FocusScope.of(context).unfocus();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String currency = Currencies.selectedSymbol;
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
              onChanged: (_) {
                if (_errorMessage != null) setState(() => _errorMessage = null);
              },
              decoration: InputDecoration(
                labelText: 'Discount Name *',
                hintText: 'e.g. Discount ${currency}10 or VIP 10%',
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _selectedType,
              items: [
                DropdownMenuItem(
                  value: 'amount',
                  child: Text('Fixed Amount ($currency)'),
                ),
                const DropdownMenuItem(
                  value: 'percentage',
                  child: Text('Percentage (%)'),
                ),
              ],
              onChanged: (val) {
                if (val != null) {
                  setState(() {
                    _selectedType = val;
                    _errorMessage = null;
                  });
                }
              },
              decoration: const InputDecoration(
                labelText: 'Discount Type *',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _valueController,
              keyboardType:
              const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) {
                if (_errorMessage != null) setState(() => _errorMessage = null);
              },
              decoration: InputDecoration(
                labelText: _selectedType == 'percentage'
                    ? 'Discount (%) *'
                    : 'Discount Amount ($currency) *',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _minSpendController,
              keyboardType:
              const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) {
                if (_errorMessage != null) setState(() => _errorMessage = null);
              },
              decoration: InputDecoration(
                labelText: 'Minimum Spend ($currency)',
                hintText: '0 = no minimum spend',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _barcodeController,
              onChanged: (_) {
                if (_errorMessage != null) setState(() => _errorMessage = null);
              },
              decoration: const InputDecoration(
                labelText: 'Barcode / Key (optional)',
                hintText: 'Auto-generated if empty',
              ),
            ),
            if (_errorMessage != null) ...[
              const SizedBox(height: 10),
              Text(
                _errorMessage!,
                style: TextStyle(
                  color: p.danger,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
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