import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shopkeeper/cart/quick_keys.dart';
import 'package:shopkeeper/products/category_widgets.dart';
import 'package:shopkeeper/products/drive_images.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/products/product_image_file.dart';
import 'package:shopkeeper/products/product_image_widgets.dart';
import 'package:shopkeeper/products/product_images.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/product_promo_helper.dart';
import 'package:shopkeeper/widgets/free_item_discount_section.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/widgets/members_only_switch.dart';
import 'package:shopkeeper/widgets/print_barcode_sheet.dart';
import 'package:shopkeeper/widgets/quantity_stock_field.dart';
import 'package:shopkeeper/theme/app_theme.dart';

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
  late final TextEditingController nameController;
  late final TextEditingController priceController;
  late final TextEditingController ogPriceController;
  late final TextEditingController qtyController;
  late final TextEditingController discountController;
  late final TextEditingController stockController;
  late final TextEditingController freeQtyController;
  late final TextEditingController freeCountController;
  late final TextEditingController remainingUsesController;

  late int selectedOption;
  late String discountType;
  late String expiryType; // 'manual' | 'calendar' | 'limited'
  late bool isDiscountActive;

  /// The product's discount only applies with a verified member card.
  late bool membersOnly;
  late bool quickKey;

  /// Optional: none, one or more.
  late List<String> categories = ProductCategories.of(product);

  /// The lowest card tier that gets the members-only discount (older
  /// products without one: Blue).
  late MemberTier minTier;
  DateTime? selectedExpiryDate;
  String? errorMessage;

  /// A new photo, uploaded to Drive (as `<barcode>.jpg`) on Save.
  PreparedImage? pendingImage;
  bool uploading = false;
  String? imageError;
  String discountTitleName = 'Discount (%)';
  String? selectedFreeProductName;

  List<String> get _options => ['%', Currencies.selectedSymbol, 'Free Item'];

  @override
  void initState() {
    super.initState();
    nameController = TextEditingController(
      text: product['name']?.toString() ?? '',
    );
    priceController = TextEditingController(text: '${product['price'] ?? 0}');
    ogPriceController = TextEditingController(
      text:
          '${ProductPricingHelper.isDiscountRow(product) ? ProductPricingHelper.minSpendFor(product) : (product['ogPrice'] ?? 0)}',
    );
    qtyController = TextEditingController(
      text: '${(product['quantity'] as int?) ?? 1}',
    );
    discountController = TextEditingController(
      text: '${product['discountValue'] ?? product['discount'] ?? 0}',
    );
    stockController = TextEditingController(text: '${product['stock'] ?? 0}');
    remainingUsesController = TextEditingController(
      text: '${ProductPricingHelper.remainingUsesFor(product)}',
    );

    expiryType = ProductPricingHelper.expiryTypeFor(product);
    selectedExpiryDate = ProductPricingHelper.expiryDateFor(product);
    isDiscountActive = product['isActive'] != false;
    membersOnly = product['membersOnly'] == true;
    quickKey = QuickKeys.isQuickKey(product);
    minTier = Membership.minTierOf(product);

    final int freeQty = ((product['freeProductQty'] as num?)?.toInt() ?? 1)
        .clamp(1, 999999);
    final int freeCount = ((product['freeCount'] as num?)?.toInt() ?? 0).clamp(
      0,
      999999,
    );
    freeQtyController = TextEditingController(text: '$freeQty');
    freeCountController = TextEditingController(text: '$freeCount');

    final String rawType = (product['discountType'] ?? 'percentages')
        .toString();
    if (_isFreeItemType(rawType)) {
      discountType = 'free item';
    } else if (ProductPricingHelper.isPercentageType(rawType)) {
      discountType = 'percentages';
    } else {
      discountType = 'amount';
    }
    selectedOption = ProductPromoHelper.initialOption(discountType);
    discountTitleName = ProductPromoHelper.discountLabelForOption(
      selectedOption,
    );

    final String existingFree = (product['freeProductName'] ?? '').toString();
    selectedFreeProductName = existingFree.isNotEmpty
        ? existingFree
        : (Products.products.isNotEmpty
              ? Products.products.first['name']?.toString()
              : null);
  }

  bool _isFreeItemType(String? type) {
    final String normalized = (type ?? '').toLowerCase().trim();
    return normalized == 'free item' || normalized == 'free';
  }

  String _formatNumber(double val) {
    return val % 1 == 0 ? val.toStringAsFixed(0) : val.toString();
  }

  String _cartOriginalDiscountLabel(String currency) {
    if (_isFreeItemType(discountType)) {
      final int buyCount =
          ((product['freeCount'] as num?)?.toInt() ??
                  int.tryParse(freeCountController.text.trim()) ??
                  1)
              .clamp(1, 999999);
      final int getQty =
          ((product['freeProductQty'] as num?)?.toInt() ??
                  int.tryParse(freeQtyController.text.trim()) ??
                  1)
              .clamp(1, 999999);
      final String freeName =
          (product['freeProductName']?.toString().trim().isNotEmpty == true)
          ? product['freeProductName'].toString().trim()
          : (selectedFreeProductName ?? 'Item');
      return 'Buy $buyCount Get ${getQty}x $freeName';
    }

    final double val =
        double.tryParse(discountController.text.trim()) ??
        ProductPricingHelper.toDouble(
          product['discountValue'] ?? product['discount'],
          0.0,
        );
    if (ProductPricingHelper.isPercentageType(discountType)) {
      return '${_formatNumber(val)}%';
    }
    return '$currency${_formatNumber(val)}';
  }

  void _stepCounter(TextEditingController ctrl, int delta) {
    final int next = (int.tryParse(ctrl.text.trim()) ?? 0) + delta;
    setState(() => ctrl.text = next.toString());
  }

  Future<void> _pickExpiryDate() async {
    final DateTime now = DateTime.now();
    final DateTime initial = selectedExpiryDate ?? now;
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 10),
    );
    if (picked != null && mounted) {
      setState(() {
        selectedExpiryDate = picked;
        expiryType = 'calendar';
        errorMessage = null;
      });
    }
  }

  String _formatDate(DateTime dt) =>
      '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';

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

  Future<void> _saveProduct() async {
    if (uploading) return;
    final bool isDiscount = ProductPricingHelper.isDiscountRow(product);

    if (widget.isForCart) {
      final int nextQty = int.tryParse(qtyController.text.trim()) ?? 1;
      product['quantity'] = nextQty < 1 ? 1 : nextQty;

      final Map<String, dynamic> cartCopy = Map<String, dynamic>.from(product);
      if (widget.index >= 0 && widget.index < widget.products.length) {
        widget.products[widget.index] = cartCopy;
      }

      widget.onStateChanged();
      Navigator.pop(context);
      return;
    }

    if (isDiscount && expiryType == 'calendar' && selectedExpiryDate == null) {
      setState(() {
        errorMessage = 'Please select an expiry date for Calendar mode.';
      });
      return;
    }

    // A new photo first (straight from the Save tap, so the web can show
    // Google's Drive popup); it replaces the product's `<barcode>.jpg`.
    final PreparedImage? image = pendingImage;
    final String barcode = product['barcode']?.toString().trim() ?? '';
    if (!isDiscount && image != null && barcode.isNotEmpty) {
      setState(() {
        uploading = true;
        imageError = null;
      });
      try {
        final DriveImageRef ref = await ProductImages.upload(
          barcode: barcode,
          image: image,
          existingId: ProductImages.idOf(product),
        );
        ProductImages.set(product, ref);
        pendingImage = null;
      } on DriveImageException catch (e) {
        if (mounted) {
          setState(() {
            uploading = false;
            imageError =
                'Photo not uploaded: ${e.message} Save again to retry, or '
                'tap "Don\'t upload" to keep the current photo.';
          });
        }
        return;
      }
      if (!mounted) return;
      setState(() => uploading = false);
    }

    final String updatedTitle = nameController.text.trim();
    if (updatedTitle.isNotEmpty) {
      product['name'] = updatedTitle;
    }

    if (isDiscount) {
      final double parsedMinSpend =
          double.tryParse(ogPriceController.text.trim()) ??
          ProductPricingHelper.minSpendFor(product);
      product['minSpend'] = parsedMinSpend < 0 ? 0.0 : parsedMinSpend;
      product['expiryType'] = expiryType;
      product['isActive'] = isDiscountActive;
      product['expiryDate'] = selectedExpiryDate?.toIso8601String();
      final int parsedUses =
          int.tryParse(remainingUsesController.text.trim()) ?? 0;
      product['remainingUses'] = parsedUses < 0 ? 0 : parsedUses;
    } else {
      product['ogPrice'] =
          double.tryParse(ogPriceController.text.trim()) ?? product['ogPrice'];
      product['price'] =
          double.tryParse(priceController.text.trim()) ?? product['price'];
      product['stock'] = int.tryParse(stockController.text.trim()) ?? 0;
      product['membersOnly'] = membersOnly;
      QuickKeys.set(product, quickKey);
      product.remove('category');
      ProductCategories.set(product, categories);
      // Only a Free Product offer has a minimum card.
      product[Membership.minTierKey] = _isFreeItemType(discountType)
          ? minTier.name
          : MemberTier.blue.name;
    }

    product['discountType'] = discountType;
    product['discountValue'] =
        num.tryParse(discountController.text.trim()) ??
        product['discountValue'];

    if (!isDiscount && _isFreeItemType(discountType)) {
      final int freeQty = ProductPromoHelper.parseAndClamp(
        freeQtyController,
        minValue: 1,
      );
      final int minBuy = ProductPromoHelper.parseAndClamp(
        freeCountController,
        minValue: 0,
      );
      product['freeProductName'] = selectedFreeProductName ?? '';
      product['freeProductQty'] = freeQty;
      product['freeCount'] = minBuy;
      product['freeProductPrice'] = ProductPromoHelper.resolveFreeProductPrice(
        selectedFreeProductName,
        freeQty,
      );
      product['discountType'] = 'free item';
      product['discountValue'] = 0;
    } else if (!isDiscount) {
      product['freeProductName'] = '';
      product['freeProductQty'] = 0;
      product['freeCount'] = 0;
      product['freeProductPrice'] = 0.0;
    }

    final Map<String, dynamic> updatedCopy = Map<String, dynamic>.from(product);
    if (!isDiscount) TillStamp.stampProduct(updatedCopy);

    if (widget.index >= 0 && widget.index < widget.products.length) {
      widget.products[widget.index] = updatedCopy;
    }

    if (!identical(widget.products, Products.products) && !isDiscount) {
      _syncToMasterProducts(updatedCopy);
    }

    widget.onStateChanged();
    Navigator.pop(context);
  }

  Widget _buildDiscountTypeSelector(String currency) {
    final p = context.pal;
    final bool isPercent = ProductPricingHelper.isPercentageType(discountType);
    final List typeOptions = [
      {'label': '%', 'type': 'percentages'},
      {'label': currency, 'type': 'amount'},
    ];

    return Row(
      children: typeOptions.map((opt) {
        final String optType = opt['type']!;
        final bool selected =
            (optType == 'percentages' && isPercent) ||
            (optType == 'amount' && !isPercent);

        return Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: selected
                    ? Theme.of(context).colorScheme.primary
                    : p.surfaceAlt,
                foregroundColor: selected ? p.onPrimary : p.textPrimary,
                elevation: selected ? 2 : 0,
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
              onPressed: () {
                setState(() {
                  discountType = optType;
                });
              },
              child: Text(
                opt['label']!,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildDiscountExpirySection(String currency) {
    final p = context.pal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Discount Active'),
          subtitle: Text(
            isDiscountActive
                ? 'Enabled (still subject to expiry rule)'
                : 'Turned off (will not apply)',
          ),
          value: isDiscountActive,
          onChanged: (val) => setState(() => isDiscountActive = val),
        ),
        const SizedBox(height: 6),
        CustomTexts.subTitleText(title: 'Discount Expiry'),
        const SizedBox(height: 6),
        DropdownButtonFormField<String>(
          initialValue: expiryType,
          items: const [
            DropdownMenuItem(
              value: 'manual',
              child: Text('1. Until Turned Off'),
            ),
            DropdownMenuItem(
              value: 'calendar',
              child: Text('2. Calendar Date'),
            ),
            DropdownMenuItem(
              value: 'limited',
              child: Text('3. Limited Stock / Uses'),
            ),
          ],
          onChanged: (val) {
            if (val != null) {
              setState(() {
                expiryType = val;
                errorMessage = null;
              });
            }
          },
          decoration: const InputDecoration(labelText: 'Expiry Mode'),
        ),
        if (expiryType == 'calendar') ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _pickExpiryDate,
            icon: const Icon(Icons.calendar_today),
            label: Text(
              selectedExpiryDate != null
                  ? 'Expires on: ${_formatDate(selectedExpiryDate!)}'
                  : 'Pick Expiry Date *',
            ),
          ),
        ] else if (expiryType == 'limited') ...[
          const SizedBox(height: 8),
          TextField(
            controller: remainingUsesController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Remaining Uses / Stock',
              hintText: '0 = expired / exhausted',
            ),
          ),
        ],
        if (errorMessage != null) ...[
          const SizedBox(height: 8),
          Text(
            errorMessage!,
            style: TextStyle(
              color: p.danger,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: 8),
        TextField(
          controller: ogPriceController,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: 'Minimum Spend ($currency)'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String currency = Currencies.selectedSymbol;
    final int enteredQty = int.tryParse(qtyController.text.trim()) ?? 0;
    final int enteredStock = int.tryParse(stockController.text.trim()) ?? 0;
    final activeCtrl = widget.isForCart ? qtyController : stockController;
    final List<String> optionLabels = _options;
    final bool isDiscount = ProductPricingHelper.isDiscountRow(product);
    final bool isPercent = ProductPricingHelper.isPercentageType(discountType);

    if (widget.isForCart) {
      return AlertDialog(
        title: CustomTexts.titleText(title: 'Edit Cart Item', fontSize: 20),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CustomTexts.titleText(
                title: nameController.text,
                fontSize: 16,
                isLightColor: false,
              ),
              const SizedBox(height: 8),
              CustomTexts.subTitleText(
                title: 'Original Price: $currency${ogPriceController.text}',
              ),
              const SizedBox(height: 4),
              CustomTexts.subTitleText(
                title: 'Selling Price: $currency${priceController.text}',
              ),
              const SizedBox(height: 4),
              CustomTexts.subTitleText(
                title: 'Discount: ${_cartOriginalDiscountLabel(currency)}',
              ),
              const SizedBox(height: 12),
              QuantityStockField(
                controller: activeCtrl,
                isForCart: true,
                enteredQty: enteredQty,
                enteredStock: enteredStock,
                onChanged: (_) => setState(() {}),
                onIncrement: () => _stepCounter(activeCtrl, 1),
                onDecrement: () => _stepCounter(activeCtrl, -1),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ElevatedButton(onPressed: _saveProduct, child: const Text('Save')),
        ],
      );
    }

    return AlertDialog(
      title: CustomTexts.titleText(
        title: isDiscount ? 'Edit Discount' : 'Edit Product',
        fontSize: 20,
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: nameController,
              decoration: InputDecoration(
                labelText: isDiscount ? 'Discount Title' : 'Product Title',
              ),
            ),
            if ((product['barcode']?.toString() ?? '').isNotEmpty &&
                product['barcode'] != Discounts.additionalDiscountBarcode)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('print-barcode-button'),
                  onPressed: () => showPrintBarcodeSheet(
                    context,
                    name: nameController.text.trim(),
                    barcode: product['barcode'].toString(),
                    caption: isDiscount
                        ? ''
                        : '${Currencies.selectedSymbol}${priceController.text.trim()}',
                  ),
                  icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                  label: Text('Print barcode (${product['barcode']})'),
                ),
              ),
            const SizedBox(height: 10),
            if (isDiscount) ...[
              CustomTexts.subTitleText(title: 'Discount Type'),
              const SizedBox(height: 6),
              _buildDiscountTypeSelector(currency),
              const SizedBox(height: 10),
              TextField(
                controller: discountController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: isPercent
                      ? 'Discount (%)'
                      : 'Discount Amount ($currency)',
                ),
              ),
              _buildDiscountExpirySection(currency),
            ] else ...[
              CustomTexts.subTitleText(title: 'Prices'),
              const SizedBox(height: 8),
              TextField(
                controller: ogPriceController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Original Price ($currency)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: priceController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Selling Price ($currency)',
                ),
              ),
              const SizedBox(height: 10),
              QuantityStockField(
                controller: activeCtrl,
                isForCart: false,
                enteredQty: enteredQty,
                enteredStock: enteredStock,
                onChanged: (_) => setState(() {}),
                onIncrement: () => _stepCounter(activeCtrl, 1),
                onDecrement: () => _stepCounter(activeCtrl, -1),
              ),
              if (!widget.isForCart) ...[
                const SizedBox(height: 10),
                ProductCategoryPicker(
                  selected: categories,
                  onChanged: (v) => setState(() => categories = v),
                ),
                const SizedBox(height: 10),
                ProductImageField(
                  product: product,
                  barcode: product['barcode']?.toString() ?? '',
                  pending: pendingImage,
                  busy: uploading,
                  onChanged: (v) => setState(() {
                    pendingImage = v;
                    imageError = null;
                  }),
                ),
                if (imageError != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    imageError!,
                    key: const Key('edit-product-image-error'),
                    style: TextStyle(
                      color: p.danger,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                ProductTillOptions(
                  quickKey: quickKey,
                  onQuickKeyChanged: (v) => setState(() => quickKey = v),
                ),
              ],
              const SizedBox(height: 10),
              CustomTexts.subTitleText(title: 'Discounts'),
              const SizedBox(height: 8),
              if (Membership.isOn)
                MembersOnlySwitch(
                  value: membersOnly,
                  onChanged: (v) => setState(() => membersOnly = v),
                  minTier: minTier,
                  onMinTierChanged: (t) => setState(() => minTier = t),
                  showTier: selectedOption == 2,
                ),
              Row(
                children: List.generate(optionLabels.length, (i) {
                  final bool isSelected = selectedOption == i;
                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isSelected
                              ? Theme.of(context).colorScheme.primary
                              : p.surfaceAlt,
                          foregroundColor: isSelected
                              ? p.onPrimary
                              : p.textPrimary,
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
                          optionLabels[i],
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
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(labelText: discountTitleName),
                ),
            ],
          ],
        ),
      ),
      actions: [
        if (product['name'] != 'Additional Discount')
          TextButton(
            key: const Key('edit-product-delete'),
            onPressed: uploading
                ? null
                : () async {
                    if (!await _confirmDelete()) return;
                    if (!mounted) return;
                    final Map deleted =
                        widget.index >= 0 &&
                            widget.index < widget.products.length &&
                            widget.products[widget.index] is Map
                        ? widget.products[widget.index] as Map
                        : product;
                    if (widget.index >= 0 &&
                        widget.index < widget.products.length) {
                      widget.products.removeAt(widget.index);
                    }
                    widget.onStateChanged();
                    AppData.instance.saveSoon();
                    // The product is gone first; its photo in Drive follows
                    // (never holding the delete up), with a note either way.
                    final ScaffoldMessengerState? messenger =
                        ScaffoldMessenger.maybeOf(this.context);
                    final String name = product['name']?.toString() ?? '';
                    final List remaining = widget.products;
                    Navigator.pop(this.context);
                    if (ProductPricingHelper.isDiscountRow(deleted)) return;
                    unawaited(
                      deleteProductPhoto(
                        deleted,
                        remaining: remaining,
                        productName: name,
                        messenger: messenger,
                      ),
                    );
                  },
            child: Text('Delete', style: TextStyle(color: p.danger)),
          ),
        TextButton(
          onPressed: uploading ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          key: const Key('edit-product-save'),
          onPressed: uploading ? null : _saveProduct,
          child: uploading
              ? const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 8),
                    Text('Uploading photo…'),
                  ],
                )
              : const Text('Save'),
        ),
      ],
    );
  }

  /// Asks before deleting. Removing a line from the cart is easy to redo,
  /// deleting a product or discount from the catalogue is not.
  Future<bool> _confirmDelete() async {
    final bool isDiscount = ProductPricingHelper.isDiscountRow(product);
    final String name = product['name']?.toString() ?? 'this item';
    final String title = widget.isForCart
        ? 'Remove from cart?'
        : (isDiscount ? 'Delete discount?' : 'Delete product?');
    final String body = widget.isForCart
        ? '"$name" will be removed from the current sale.'
        : '"$name" will be deleted from your ${isDiscount ? 'discounts' : 'products'}. '
              'Past sales keep their records. This can\'t be undone.';
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: context.pal.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(widget.isForCart ? 'Remove' : 'Delete'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  @override
  void dispose() {
    nameController.dispose();
    priceController.dispose();
    ogPriceController.dispose();
    qtyController.dispose();
    discountController.dispose();
    stockController.dispose();
    freeQtyController.dispose();
    freeCountController.dispose();
    remainingUsesController.dispose();
    super.dispose();
  }
}

/// After a product is deleted: deletes its photo from Google Drive for good
/// and tells the owner how it went (nothing at all when it had no photo).
Future<ImageDeleteResult> deleteProductPhoto(
  Map deleted, {
  required Iterable remaining,
  required String productName,
  ScaffoldMessengerState? messenger,
}) async {
  final ImageDeleteResult result = await ProductImages.deleteImageOf(
    deleted,
    remaining: remaining,
  );
  final String who = productName.isEmpty ? 'The product' : '"$productName"';
  final String? text = switch (result.kind) {
    ImageDeleteKind.deleted ||
    ImageDeleteKind.alreadyGone => 'Deleted $who and its photo ${result.name}.',
    ImageDeleteKind.failed =>
      '$who was deleted, but its photo ${result.name} is still in Google '
          'Drive: ${result.error}',
    ImageDeleteKind.none || ImageDeleteKind.kept => null,
  };
  if (text != null && messenger != null && messenger.mounted) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: Key('product-photo-delete-${result.kind.name}'),
          content: Text(text),
          duration: Duration(seconds: result.isFailure ? 8 : 3),
        ),
      );
  }
  return result;
}
