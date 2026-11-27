import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/barcode_actions.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_promo_helper.dart';
import 'package:shopkeeper/widgets/clearable_text_field.dart';
import 'package:shopkeeper/widgets/free_item_discount_section.dart';
import 'package:shopkeeper/widgets/inline_barcode_scanner_box.dart';

class AddProductSheet extends StatefulWidget {
  final ValueChanged onAddProduct;

  const AddProductSheet({super.key, required this.onAddProduct});

  @override
  State<AddProductSheet> createState() => _AddProductSheetState();
}

class _AddProductSheetState extends State<AddProductSheet> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _barcodeController = TextEditingController();
  final TextEditingController _stockController = TextEditingController(
    text: '1',
  );
  final TextEditingController _ogPriceController = TextEditingController(
    text: '0.0',
  );
  final TextEditingController _sellPriceController = TextEditingController(
    text: '0.0',
  );
  final TextEditingController _discountController = TextEditingController(
    text: '0',
  );
  final TextEditingController _freeQtyController = TextEditingController(
    text: '1',
  );
  final TextEditingController _freeCountController = TextEditingController(
    text: '1',
  );

  String _discountType = 'percentage';
  String? _selectedFreeProductName;

  @override
  void initState() {
    super.initState();
    if (Products.products.isNotEmpty) {
      _selectedFreeProductName = Products.products.first['name'].toString();
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _barcodeController.dispose();
    _stockController.dispose();
    _ogPriceController.dispose();
    _sellPriceController.dispose();
    _discountController.dispose();
    _freeQtyController.dispose();
    _freeCountController.dispose();
    super.dispose();
  }

  void _submitProduct() {
    final String name = _nameController.text.trim();
    if (name.isEmpty) return;

    final String barcode = _barcodeController.text.trim().isNotEmpty
        ? _barcodeController.text.trim()
        : '${DateTime.now().millisecondsSinceEpoch}';
    final int stock = int.tryParse(_stockController.text.trim()) ?? 0;
    final double ogPrice =
        double.tryParse(_ogPriceController.text.trim()) ?? 0.0;
    final double sellPrice =
        double.tryParse(_sellPriceController.text.trim()) ?? 0.0;

    String resolvedDiscountType = _discountType;
    num discountValue = num.tryParse(_discountController.text.trim()) ?? 0;
    String freeProductName = '';
    int freeProductQty = 0;
    int freeCount = 0;
    double freeProductPrice = 0.0;

    if (_discountType == 'free') {
      freeProductQty = ProductPromoHelper.parseAndClamp(
        _freeQtyController,
        minValue: 1,
      );
      freeCount = ProductPromoHelper.parseAndClamp(
        _freeCountController,
        minValue: 1,
      );
      freeProductName = _selectedFreeProductName ?? '';
      freeProductPrice = ProductPromoHelper.resolveFreeProductPrice(
        _selectedFreeProductName,
        freeProductQty,
      );
      resolvedDiscountType = 'free item';
      discountValue = 0;
    }

    final Map<String, dynamic> newProduct = {
      'type': 'product',
      'name': name,
      'barcode': barcode,
      'ogPrice': ogPrice,
      'price': sellPrice,
      'discountType': resolvedDiscountType,
      'discountValue': discountValue,
      'freeCount': freeCount,
      'freeProductName': freeProductName,
      'freeProductPrice': freeProductPrice,
      'freeProductQty': freeProductQty,
      'stock': stock,
      'isSelected': false,
    };

    widget.onAddProduct(newProduct);
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop();
  }

  bool _showScanner = false;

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
            CustomTexts.titleText(title: 'Add Product', fontSize: 18),
            const SizedBox(height: 12),
            if (_showScanner) ...[
              const SizedBox(height: 10),
              InlineBarcodeScannerBox(
                height: 210,
                onClose: () => setState(() => _showScanner = false),
                onBarcodeDetected: (code) {
                  final existing = BarcodeActions.applyScannedCodeToForm(
                    code: code,
                    barcodeController: _barcodeController,
                    nameController: _nameController,
                    ogPriceController: _ogPriceController,
                    sellPriceController: _sellPriceController,
                    stockController: _stockController,
                    discountController: _discountController,
                    onDiscountTypeChanged: (newType) {
                      setState(() => _discountType = newType);
                    },
                  );

                  if (existing != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Auto-filled: ${existing['name']}')),
                    );
                  }
                },
              ),
            ],
            const SizedBox(height: 10),
            CustomTexts.subTitleText(title: 'Product Name'),
            const SizedBox(height: 5),
            ClearableTextField(
              controller: _nameController,
              labelText: 'Product Name',
            ),
            const SizedBox(height: 10),
            CustomTexts.subTitleText(title: 'Barcode & Stock'),
            const SizedBox(height: 5),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextFormField(
                    controller: _barcodeController,
                    decoration: InputDecoration(
                      labelText: 'Barcode',
                      suffixIcon: IconButton(
                        onPressed: () {
                          setState(() => _showScanner = !_showScanner);
                        },
                        icon: Icon(
                          _showScanner ? Icons.close : Icons.document_scanner,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _stockController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Stock'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            CustomTexts.subTitleText(title: 'Pricing (Original & Selling)'),
            const SizedBox(height: 5),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _ogPriceController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(labelText: 'Original'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _sellPriceController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(labelText: 'Selling'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            CustomTexts.subTitleText(title: 'Discount'),
            const SizedBox(height: 5),
            if (_discountType == 'free') ...[
              DropdownButtonFormField<String>(
                initialValue: _discountType,
                isExpanded: true,
                items: const [
                  DropdownMenuItem(
                    value: 'percentage',
                    child: Text('Percent (%)', overflow: TextOverflow.ellipsis),
                  ),
                  DropdownMenuItem(
                    value: 'amount',
                    child: Text('Amount (\$)', overflow: TextOverflow.ellipsis),
                  ),
                  DropdownMenuItem(
                    value: 'free',
                    child: Text('Free Item', overflow: TextOverflow.ellipsis),
                  ),
                ],
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _discountType = val);
                  }
                },
                decoration: const InputDecoration(labelText: 'Type'),
              ),
              const SizedBox(height: 10),
              FreeItemDiscountSection(
                freeQtyController: _freeQtyController,
                freeCountController: _freeCountController,
                selectedFreeProductName: _selectedFreeProductName,
                onProductChanged: (val) {
                  setState(() => _selectedFreeProductName = val);
                },
              ),
            ] else
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _discountType,
                      isExpanded: true,
                      items: const [
                        DropdownMenuItem(
                          value: 'percentage',
                          child: Text(
                            'Percent (%)',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'amount',
                          child: Text(
                            'Amount (\$)',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'free',
                          child: Text(
                            'Free Item',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          setState(() => _discountType = val);
                        }
                      },
                      decoration: const InputDecoration(labelText: 'Type'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _discountController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(labelText: 'Value'),
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 14),
            ElevatedButton(
              onPressed: _submitProduct,
              child: const Text('Add Product'),
            ),
          ],
        ),
      ),
    );
  }
}
