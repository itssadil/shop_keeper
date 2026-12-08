import 'package:flutter/material.dart';
import 'package:shopkeeper/cart/quick_keys.dart';
import 'package:shopkeeper/products/category_widgets.dart';
import 'package:shopkeeper/products/drive_images.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/products/product_image_file.dart';
import 'package:shopkeeper/products/product_image_widgets.dart';
import 'package:shopkeeper/products/product_images.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/product_promo_helper.dart';
import 'package:shopkeeper/utils/scanner_settings.dart';
import 'package:shopkeeper/members/barcode_numbers.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/widgets/free_item_discount_section.dart';
import 'package:shopkeeper/widgets/members_only_switch.dart';
import 'package:shopkeeper/widgets/inline_barcode_scanner_box.dart';
import 'package:shopkeeper/theme/app_theme.dart';

class AddProductSheet extends StatefulWidget {
  final void Function(Map<String, dynamic> newProduct) onAddProduct;
  final List? products;
  final VoidCallback? onProductUpdated;

  const AddProductSheet({
    super.key,
    required this.onAddProduct,
    this.products,
    this.onProductUpdated,
  });

  @override
  State<AddProductSheet> createState() => _AddProductSheetState();
}

class _AddProductSheetState extends State<AddProductSheet> {
  final TextEditingController _barcodeController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _ogPriceController = TextEditingController();
  final TextEditingController _sellPriceController = TextEditingController();
  final TextEditingController _stockController = TextEditingController(
    text: '1',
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

  int _selectedOption = 0;
  String _discountType = 'percentages';
  String _discountTitleName = 'Discount (%)';
  String? _selectedFreeProductName;
  bool _membersOnly = false;
  bool _quickKey = false;
  MemberTier _minTier = MemberTier.blue;
  bool _showScanner = false;
  String? _errorMessage;

  /// Optional: none, one or more.
  List<String> _categories = const [];

  /// Optional photo, uploaded to Drive as `<barcode>.jpg` on Save.
  PreparedImage? _image;
  bool _uploading = false;

  List<String> get _options => ['%', Currencies.selectedSymbol, 'Free Item'];

  @override
  void initState() {
    super.initState();
    _discountTitleName = ProductPromoHelper.discountLabelForOption(
      _selectedOption,
    );
    if (Products.products.isNotEmpty) {
      _selectedFreeProductName = Products.products.first['name']?.toString();
    }
  }

  @override
  void dispose() {
    _barcodeController.dispose();
    _nameController.dispose();
    _ogPriceController.dispose();
    _sellPriceController.dispose();
    _stockController.dispose();
    _discountController.dispose();
    _freeQtyController.dispose();
    _freeCountController.dispose();
    super.dispose();
  }

  void _stepStock(int delta) {
    final int current = int.tryParse(_stockController.text.trim()) ?? 0;
    final int next = (current + delta) < 0 ? 0 : (current + delta);
    setState(() {
      _stockController.text = '$next';
      _errorMessage = null;
    });
  }

  bool _matchesDiscountBarcode(String barcodeLower) {
    if (barcodeLower.isEmpty) return false;
    return Discounts.discounts.any(
      (d) =>
          d is Map &&
          (d['barcode']?.toString() ?? '').trim().toLowerCase() == barcodeLower,
    );
  }

  int _findExistingProductIndex(String barcodeLower) {
    if (barcodeLower.isEmpty) return -1;
    final List targetList = widget.products ?? Products.products;
    return targetList.indexWhere(
      (p) =>
          p is Map &&
          (p['barcode']?.toString() ?? '').trim().toLowerCase() == barcodeLower,
    );
  }

  /// The values filled in from an existing product, so they can be cleared
  /// again (only if still unchanged) when the barcode stops matching.
  Map<TextEditingController, String>? _autofilled;

  /// An existing product's barcode fills in its name and prices; Initial
  /// Stock stays as entered (the amount to add) and the discount section is
  /// locked. Another barcode unlocks it and clears what was filled in.
  void _onBarcodeChanged(String value) {
    final int index = _findExistingProductIndex(value.trim().toLowerCase());
    final List list = widget.products ?? Products.products;
    setState(() {
      _errorMessage = null;
      if (index != -1 && list[index] is Map) {
        final Map product = list[index] as Map;
        String text(dynamic v) => v == null ? '' : v.toString();
        final Map<TextEditingController, String> filled = {
          _nameController: text(product['name']),
          _ogPriceController: text(product['ogPrice']),
          _sellPriceController: text(product['price']),
        };
        filled.forEach((controller, v) => controller.text = v);
        _autofilled = filled;
        return;
      }
      final Map<TextEditingController, String>? filled = _autofilled;
      if (filled != null) {
        filled.forEach((controller, v) {
          if (controller.text == v) controller.clear();
        });
        _autofilled = null;
      }
    });
  }

  Future<void> _submit() async {
    if (_uploading) return;
    final String rawBarcode = _barcodeController.text.trim();
    final String name = _nameController.text.trim();

    if (name.isEmpty) {
      setState(() => _errorMessage = 'Product name is required.');
      return;
    }

    final double? parsedOgPrice = double.tryParse(
      _ogPriceController.text.trim(),
    );
    if (parsedOgPrice == null || parsedOgPrice < 0) {
      setState(() => _errorMessage = 'Original price is required (0 or more).');
      return;
    }

    final double? parsedSellPrice = double.tryParse(
      _sellPriceController.text.trim(),
    );
    if (parsedSellPrice == null || parsedSellPrice < 0) {
      setState(
        () => _errorMessage = 'Please enter a valid selling price (0 or more).',
      );
      return;
    }

    final String barcodeLower = rawBarcode.toLowerCase();

    // 1. Block if barcode matches an existing discount barcode
    if (_matchesDiscountBarcode(barcodeLower)) {
      setState(
        () => _errorMessage =
            'Warning: Barcode "$rawBarcode" is already used by a discount and cannot be added as a product.',
      );
      return;
    }

    // Reserved prefixes: d- discounts, m- membership cards.
    final String? reserved = rawBarcode.isEmpty
        ? null
        : BarcodeNumbers.productCodeProblem(rawBarcode);
    if (reserved != null || Membership.find(rawBarcode) != null) {
      setState(
        () => _errorMessage =
            reserved ?? 'Barcode "$rawBarcode" is a membership card.',
      );
      return;
    }

    // 2. If the barcode already exists, restock that product by the Initial
    // Stock entered (1 when empty, zero or invalid) instead of duplicating.
    final List targetList = widget.products ?? Products.products;
    final int existingIndex = _findExistingProductIndex(barcodeLower);
    if (existingIndex != -1 && targetList[existingIndex] is Map) {
      final Map<String, dynamic> existingProduct = Map<String, dynamic>.from(
        targetList[existingIndex] as Map,
      );
      final int currentStock = ProductPricingHelper.toInt(
        existingProduct['stock'],
        0,
      );
      final int? typed = int.tryParse(_stockController.text.trim());
      final int addStock = (typed != null && typed > 0) ? typed : 1;
      final int updatedStock = currentStock + addStock;
      existingProduct['stock'] = updatedStock;
      TillStamp.stampProduct(existingProduct);

      targetList[existingIndex] = existingProduct;

      if (!identical(targetList, Products.products)) {
        final int masterIdx = Products.products.indexWhere(
          (p) =>
              p is Map &&
              (p['barcode']?.toString() ?? '').trim().toLowerCase() ==
                  barcodeLower,
        );
        if (masterIdx != -1) {
          final Map<String, dynamic> masterCopy = Map<String, dynamic>.from(
            Products.products[masterIdx] as Map,
          );
          masterCopy['stock'] = updatedStock;
          TillStamp.stampProduct(masterCopy);
          Products.products[masterIdx] = masterCopy;
        }
      }

      widget.onProductUpdated?.call();
      FocusScope.of(context).unfocus();
      Navigator.of(context).pop();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Barcode already exists: "${existingProduct['name']}" stock +$addStock, now $updatedStock.',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }

    final int? parsedStock = int.tryParse(_stockController.text.trim());
    if (parsedStock == null || parsedStock < 0) {
      setState(() => _errorMessage = 'Stock must be 0 or a positive number.');
      return;
    }

    // 3. Build and add new product (auto-generate barcode if left blank)
    final String finalBarcode = rawBarcode.isNotEmpty
        ? rawBarcode
        : BarcodeNumbers.newProductCode();

    final double discountVal =
        double.tryParse(_discountController.text.trim()) ?? 0.0;
    final bool isFree = _selectedOption == 2;
    final int freeQty = isFree
        ? ProductPromoHelper.parseAndClamp(_freeQtyController, minValue: 1)
        : 0;
    final int freeCount = isFree
        ? ProductPromoHelper.parseAndClamp(_freeCountController, minValue: 1)
        : 0;
    final String freeName = isFree ? (_selectedFreeProductName ?? '') : '';
    final double freePrice = isFree
        ? ProductPromoHelper.resolveFreeProductPrice(freeName, freeQty)
        : 0.0;

    final Map<String, dynamic> newProduct = {
      'type': 'product',
      'name': name,
      'barcode': finalBarcode,
      'ogPrice': parsedOgPrice,
      'price': parsedSellPrice,
      'stock': parsedStock,
      'quantity': 1,
      'discountType': isFree ? 'free item' : _discountType,
      'discountValue': isFree ? 0.0 : (discountVal < 0 ? 0.0 : discountVal),
      'freeCount': freeCount,
      'freeProductName': freeName,
      'freeProductPrice': freePrice,
      'freeProductQty': freeQty,
      'membersOnly': _membersOnly,
      // Only a Free Product offer has a minimum card.
      Membership.minTierKey: isFree ? _minTier.name : MemberTier.blue.name,
      'isSelected': false,
    };
    QuickKeys.set(newProduct, _quickKey);
    ProductCategories.set(newProduct, _categories);
    TillStamp.stampProduct(newProduct, created: true);

    // The photo first (straight from the Save tap, so the web can show
    // Google's Drive popup): the product is only added once it's in Drive.
    final PreparedImage? image = _image;
    if (image != null) {
      setState(() {
        _uploading = true;
        _errorMessage = null;
      });
      try {
        final DriveImageRef ref = await ProductImages.upload(
          barcode: finalBarcode,
          image: image,
        );
        ProductImages.set(newProduct, ref);
      } on DriveImageException catch (e) {
        if (mounted) {
          setState(() {
            _uploading = false;
            _errorMessage =
                'Photo not uploaded: ${e.message} Save again to retry, or '
                'tap "Don\'t upload" to save without it.';
          });
        }
        return;
      }
      if (mounted) setState(() => _uploading = false);
    }

    widget.onAddProduct(newProduct);
    widget.onProductUpdated?.call();
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    // An existing product's barcode: saving restocks it, so its discount
    // can't be set here.
    final int existingIndex = _findExistingProductIndex(
      _barcodeController.text.trim().toLowerCase(),
    );
    final bool restock = existingIndex != -1;
    final List targetList = widget.products ?? Products.products;
    final Map existing = restock && targetList[existingIndex] is Map
        ? targetList[existingIndex] as Map
        : const {};
    final String currency = Currencies.selectedSymbol;
    final double bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(15, 15, 15, bottomInset + 15),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CustomTexts.titleText(title: 'Add New Product', fontSize: 18),
            const SizedBox(height: 12),
            TextField(
              controller: _nameController,
              onChanged: (_) {
                if (_errorMessage != null) setState(() => _errorMessage = null);
              },
              decoration: const InputDecoration(
                labelText: 'Product Name *',
                hintText: 'Required',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('product-barcode'),
              controller: _barcodeController,
              // Typed, or from a physical scanner (it types like a
              // keyboard): an existing barcode fills in that product.
              onChanged: _onBarcodeChanged,
              onSubmitted: _onBarcodeChanged,
              decoration: InputDecoration(
                labelText: 'Barcode (Optional)',
                hintText: 'Auto-generated if left empty',
                // The camera only when this device uses it (Profile).
                suffixIcon: ScannerSettings.cameraEnabled
                    ? IconButton(
                        key: const ValueKey('product-camera-scan'),
                        tooltip: 'Scan with camera',
                        icon: Icon(
                          _showScanner
                              ? Icons.videocam_off
                              : Icons.qr_code_scanner,
                        ),
                        onPressed: () {
                          setState(() => _showScanner = !_showScanner);
                        },
                      )
                    : null,
              ),
            ),
            if (_showScanner && ScannerSettings.cameraEnabled) ...[
              const SizedBox(height: 10),
              InlineBarcodeScannerBox(
                height: 210,
                onClose: () => setState(() => _showScanner = false),
                onBarcodeDetected: (code) {
                  final String cleaned = code.trim();
                  if (cleaned.isEmpty) return;
                  _barcodeController.text = cleaned;
                  _showScanner = false;
                  _onBarcodeChanged(cleaned);
                },
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _ogPriceController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) {
                      if (_errorMessage != null) {
                        setState(() => _errorMessage = null);
                      }
                    },
                    decoration: InputDecoration(
                      labelText: 'Original Price ($currency) *',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _sellPriceController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) {
                      if (_errorMessage != null) {
                        setState(() => _errorMessage = null);
                      }
                    },
                    decoration: InputDecoration(
                      labelText: 'Selling Price ($currency) *',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _stockController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Initial Stock *',
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => _stepStock(-1),
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                IconButton(
                  onPressed: () => _stepStock(1),
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (!restock) ...[
              ProductCategoryPicker(
                selected: _categories,
                onChanged: (v) => setState(() => _categories = v),
              ),
              const SizedBox(height: 10),
              ProductImageField(
                barcode: _barcodeController.text,
                pending: _image,
                busy: _uploading,
                onChanged: (v) => setState(() {
                  _image = v;
                  _errorMessage = null;
                }),
              ),
              const SizedBox(height: 10),
            ],
            if (restock) ...[
              ExistingProductImage(product: existing),
              const SizedBox(height: 10),
            ],
            if (restock)
              Padding(
                key: const ValueKey('restock-note'),
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  'This barcode belongs to an existing product: saving adds the '
                  'Initial Stock to it. Discounts are edited on the product.',
                  style: TextStyle(fontSize: 12, color: p.warning),
                ),
              ),
            IgnorePointer(
              ignoring: restock,
              child: Opacity(
                key: const ValueKey('discount-section'),
                opacity: restock ? 0.35 : 1,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ProductTillOptions(
                      quickKey: _quickKey,
                      onQuickKeyChanged: (v) => setState(() => _quickKey = v),
                    ),
                    CustomTexts.subTitleText(
                      title: 'Promotion / Discount (Optional)',
                    ),
                    if (Membership.isOn)
                      MembersOnlySwitch(
                        value: _membersOnly,
                        onChanged: (v) => setState(() => _membersOnly = v),
                        minTier: _minTier,
                        onMinTierChanged: (t) => setState(() => _minTier = t),
                        showTier: _selectedOption == 2,
                      ),
                    const SizedBox(height: 6),
                    Row(
                      children: List.generate(_options.length, (i) {
                        final bool isSelected = _selectedOption == i;
                        return Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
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
                                _selectedOption = i;
                                _discountType =
                                    ProductPromoHelper.discountTypeForOption(i);
                                _discountTitleName =
                                    ProductPromoHelper.discountLabelForOption(
                                      i,
                                    );
                              }),
                              child: Text(
                                _options[i],
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 10),
                    if (_selectedOption == 2)
                      FreeItemDiscountSection(
                        freeQtyController: _freeQtyController,
                        freeCountController: _freeCountController,
                        selectedFreeProductName: _selectedFreeProductName,
                        onProductChanged: (val) =>
                            setState(() => _selectedFreeProductName = val),
                      )
                    else
                      TextField(
                        controller: _discountController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: _discountTitleName,
                        ),
                      ),
                  ],
                ),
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
                  key: const Key('add-product-save'),
                  onPressed: _uploading ? null : _submit,
                  child: _uploading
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
                      : const Text('Save Product'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
