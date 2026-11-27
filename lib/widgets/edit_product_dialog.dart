import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_promo_helper.dart';
import 'package:shopkeeper/widgets/free_item_discount_section.dart';
import 'package:shopkeeper/widgets/quantity_stock_field.dart';

class EditProductDialog extends StatefulWidget {
  final int index;
  final List products;
  final bool isForCart;
  final VoidCallback onStateChanged;

  const EditProductDialog({
    super.key,
    required this.index,
    required this.isForCart,
    required this.onStateChanged,
    required this.products,
  });

  @override
  State<EditProductDialog> createState() => _EditProductDialogState();
}

class _EditProductDialogState extends State<EditProductDialog> {
  late final Map<String, dynamic> product = Map<String, dynamic>.from(
    widget.products[widget.index] as Map,
  );
  late final TextEditingController priceController;
  late final TextEditingController ogPriceController;
  late final TextEditingController qtyController;
  late final TextEditingController discountController;
  late final TextEditingController stockController;
  late final TextEditingController freeQtyController;
  late final TextEditingController freeCountController;

  late int selectedOption;
  late String discountType;
  String discountTitleName = 'Discount (%)';
  String? selectedFreeProductName;
  final List<String> options = ['%', '\$', 'Free Item'];

  @override
  void initState() {
    super.initState();
    priceController = TextEditingController(text: '${product['price'] ?? 0}');
    ogPriceController =
        TextEditingController(text: '${product['ogPrice'] ?? 0}');
    qtyController =
        TextEditingController(text: '${(product['quantity'] as int?) ?? 1}');
    discountController =
        TextEditingController(text: '${product['discountValue'] ?? 0}');
    stockController = TextEditingController(text: '${product['stock'] ?? 0}');

    final int freeQty = ((product['freeProductQty'] as num?)?.toInt() ?? 1)
        .clamp(1, 999999);
    final int freeCount = ((product['freeCount'] as num?)?.toInt() ?? 0)
        .clamp(0, 999999);
    freeQtyController = TextEditingController(text: '$freeQty');
    freeCountController = TextEditingController(text: '$freeCount');

    discountType = (product['discountType'] ?? 'percentage').toString();
    selectedOption = ProductPromoHelper.initialOption(discountType);
    discountTitleName = ProductPromoHelper.discountLabelForOption(selectedOption);

    final String existingFree = (product['freeProductName'] ?? '').toString();
    selectedFreeProductName = existingFree.isNotEmpty
        ? existingFree
        : (Products.products.isNotEmpty
        ? Products.products.first['name'].toString()
        : null);
  }

  void _stepCounter(TextEditingController ctrl, int delta) {
    final int next = (int.tryParse(ctrl.text.trim()) ?? 0) + delta;
    setState(() => ctrl.text = next.toString());
  }

  void _syncToMasterProducts(Map<String, dynamic> updated) {
    final String barcode = updated['barcode']?.toString() ?? '';
    final String name = updated['name']?.toString() ?? '';

    int targetIndex = -1;
    if (barcode.isNotEmpty) {
      targetIndex = Products.products.indexWhere(
            (item) => item is Map && item['barcode']?.toString() == barcode,
      );
    }
    if (targetIndex == -1 && name.isNotEmpty) {
      targetIndex = Products.products.indexWhere(
            (item) => item is Map && item['name']?.toString() == name,
      );
    }

    if (targetIndex != -1) {
      Products.products[targetIndex] = Map<String, dynamic>.from(updated);
    }
  }

  void _saveProduct() {
    product['ogPrice'] =
        double.tryParse(ogPriceController.text.trim()) ?? product['ogPrice'];
    product['price'] =
        double.tryParse(priceController.text.trim()) ?? product['price'];

    if (widget.isForCart) {
      product['quantity'] = int.tryParse(qtyController.text.trim()) ?? 1;
    } else {
      product['stock'] = int.tryParse(stockController.text.trim()) ?? 0;
    }

    product['discountType'] = discountType;
    product['discountValue'] =
        num.tryParse(discountController.text.trim()) ?? product['discountValue'];

    if (discountType == 'free' || discountType == 'free item') {
      final int freeQty =
      ProductPromoHelper.parseAndClamp(freeQtyController, minValue: 1);
      final int minBuy =
      ProductPromoHelper.parseAndClamp(freeCountController, minValue: 0);
      product['freeProductName'] = selectedFreeProductName ?? '';
      product['freeProductQty'] = freeQty;
      product['freeCount'] = minBuy;
      product['freeProductPrice'] = ProductPromoHelper.resolveFreeProductPrice(
        selectedFreeProductName,
        freeQty,
      );
      product['discountType'] = 'free item';
      product['discountValue'] = 0;
    } else {
      product['freeProductName'] = '';
      product['freeProductQty'] = 0;
      product['freeCount'] = 0;
      product['freeProductPrice'] = 0.0;
    }

    final Map<String, dynamic> updatedCopy = Map<String, dynamic>.from(product);

    if (widget.index >= 0 && widget.index < widget.products.length) {
      widget.products[widget.index] = updatedCopy;
    }

    if (!identical(widget.products, Products.products) &&
        updatedCopy['type'] != 'discount') {
      _syncToMasterProducts(updatedCopy);
    }

    widget.onStateChanged();
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final int enteredQty = int.tryParse(qtyController.text.trim()) ?? 0;
    final int enteredStock = int.tryParse(stockController.text.trim()) ?? 0;
    final activeCtrl = widget.isForCart ? qtyController : stockController;

    return AlertDialog(
      title: CustomTexts.titleText(
        title: 'Edit ${product['name']}',
        fontSize: 20,
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.isForCart)
              CustomTexts.titleText(
                title: product['type'] != 'discount'
                    ? 'Original Price: \$${ogPriceController.text}'
                    : 'Minimum Spend: \$${ogPriceController.text}',
              )
            else ...[
              CustomTexts.subTitleText(title: 'Prices'),
              const SizedBox(height: 10),
              TextField(
                controller: ogPriceController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: product['type'] != 'discount'
                      ? 'Original Price (\$)'
                      : 'Minimum Spend',
                ),
              ),
            ],
            const SizedBox(height: 10),
            if (product['type'] != 'discount')
              widget.isForCart
                  ? CustomTexts.titleText(
                title: 'Selling Price: \$${priceController.text}',
              )
                  : TextField(
                controller: priceController,
                keyboardType: TextInputType.number,
                decoration:
                const InputDecoration(labelText: 'Selling Price (\$)'),
              ),
            const SizedBox(height: 10),
            QuantityStockField(
              controller: activeCtrl,
              isForCart: widget.isForCart,
              enteredQty: enteredQty,
              enteredStock: enteredStock,
              onChanged: (_) => setState(() {}),
              onIncrement: () => _stepCounter(activeCtrl, 1),
              onDecrement: () => _stepCounter(activeCtrl, -1),
            ),
            const SizedBox(height: 10),
            CustomTexts.subTitleText(title: 'Discounts'),
            const SizedBox(height: 10),
            if (!widget.isForCart) ...[
              Row(
                children: List.generate(options.length, (i) {
                  final bool isSelected = selectedOption == i;
                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isSelected
                              ? Theme.of(context).colorScheme.primary
                              : Colors.grey.shade200,
                          foregroundColor:
                          isSelected ? Colors.white : Colors.black87,
                          elevation: isSelected ? 2 : 0,
                          padding: EdgeInsets.zero,
                        ),
                        onPressed: () => setState(() {
                          selectedOption = i;
                          discountType =
                              ProductPromoHelper.discountTypeForOption(i);
                          discountTitleName =
                              ProductPromoHelper.discountLabelForOption(i);
                        }),
                        child: Text(
                          options[i],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 10),
              if (selectedOption == 2)
                FreeItemDiscountSection(
                  freeQtyController: freeQtyController,
                  freeCountController: freeCountController,
                  selectedFreeProductName: selectedFreeProductName,
                  onProductChanged: (val) =>
                      setState(() => selectedFreeProductName = val),
                )
              else
                TextField(
                  controller: discountController,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: discountTitleName),
                ),
            ] else if (product['type'] == 'discount')
              TextField(
                controller: discountController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Discount'),
              )
            else
              CustomTexts.titleText(
                title: discountType == 'percentage'
                    ? '${discountController.text}%'
                    : '\$${discountController.text}',
              ),
          ],
        ),
      ),
      actions: [
        if (!widget.isForCart && product['name'] != 'Additional Discount')
          TextButton(
            onPressed: () {
              if (widget.index >= 0 && widget.index < widget.products.length) {
                widget.products.removeAt(widget.index);
              }
              widget.onStateChanged();
              Navigator.pop(context);
            },
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(onPressed: _saveProduct, child: const Text('Save')),
      ],
    );
  }

  @override
  void dispose() {
    for (final c in [
      priceController,
      ogPriceController,
      qtyController,
      discountController,
      stockController,
      freeQtyController,
      freeCountController,
    ]) {
      c.dispose();
    }
    super.dispose();
  }
}

