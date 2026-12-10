import 'package:flutter/material.dart';
import 'package:shopkeeper/cart/unknown_items.dart';
import 'package:shopkeeper/cart/unknown_items_ui.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/widgets/add_to_cart_dialog.dart';
import 'package:shopkeeper/widgets/edit_product_dialog.dart';
import 'package:shopkeeper/widgets/incremental_pager.dart';
import 'package:shopkeeper/widgets/product_list_tile_card.dart';
import 'package:shopkeeper/theme/app_theme.dart';

class ShowProducts extends StatefulWidget {
  const ShowProducts({
    super.key,
    required this.products,
    this.onTotalsChanged,
    this.onProductEdited,
    this.title = '',
    this.isForCart = false,
    this.subTitle = '',
    required this.filteredCondition,
    this.child,
    this.receipt = false,
    this.resetKey,
  });

  /// Product lists (not the cart) show 25 at a time; a new [resetKey]
  /// (e.g. the search text) goes back to the first 25.
  final Object? resetKey;

  final List products;
  final Function(Map<String, double>)? onTotalsChanged;
  final VoidCallback? onProductEdited;
  final String title;
  final String subTitle;
  final Widget? child;
  final bool Function(dynamic product) filteredCondition;
  final bool isForCart;

  /// Cart lines as compact receipt rows ("2x Tea  £5.00"), for the wide
  /// till's cart panel.
  final bool receipt;

  @override
  State<ShowProducts> createState() => _ShowProductsState();
}

class _ShowProductsState extends State<ShowProducts> {
  final List _allProducts = Products.products;
  double _grandTotal = 0.0;
  String? _selectedDiscountKey;

  @override
  void initState() {
    super.initState();
    _syncSelectedDiscountFromCart();
    _syncTotals();
  }

  @override
  void didUpdateWidget(covariant ShowProducts oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncSelectedDiscountFromCart();
    _syncTotals();
  }

  String _discountKey(Map discount, int index) {
    final String barcode = (discount['barcode']?.toString() ?? '').trim();
    if (barcode.isNotEmpty) return barcode;
    final String name = (discount['name']?.toString() ?? '').trim();
    return name.isNotEmpty ? '${name}_$index' : 'discount_$index';
  }

  bool _isAdditionalDiscountRow(dynamic item) {
    if (item is! Map) return false;
    final String barcode = (item['barcode']?.toString() ?? '')
        .trim()
        .toLowerCase();
    return barcode == Discounts.additionalDiscountBarcode ||
        barcode == 'discount' ||
        item['name'] == 'Additional Discount';
  }

  bool _isDiscountRow(dynamic item) {
    if (item is! Map) return false;
    final String type = (item['type'] ?? '').toString().toLowerCase().trim();
    return type == 'discount' || _isAdditionalDiscountRow(item);
  }

  bool _isPresetDiscountRow(dynamic item) {
    return _isDiscountRow(item) && !_isAdditionalDiscountRow(item);
  }

  bool _isAvailableDiscount(dynamic item) {
    if (item is! Map) return false;
    return !ProductPricingHelper.isDiscountExpired(item);
  }

  double _currentCartSubtotal() {
    double sum = 0.0;
    for (final item in Cart.cart) {
      if (item is! Map || item['isSelected'] == false || _isDiscountRow(item)) {
        continue;
      }
      final double unitPrice = ProductPricingHelper.toDouble(item['price']);
      final int qty = ProductPricingHelper.safeQuantity(item);
      sum += unitPrice * qty;
    }
    return sum;
  }

  void _syncSelectedDiscountFromCart() {
    final activePresetDiscount = Cart.cart.cast<dynamic>().firstWhere(
      (item) => _isPresetDiscountRow(item) && item['isSelected'] == true,
      orElse: () => null,
    );

    if (activePresetDiscount is Map &&
        _isAvailableDiscount(activePresetDiscount)) {
      final int idx = Discounts.discounts.indexWhere(
        (d) =>
            d is Map &&
            !_isAdditionalDiscountRow(d) &&
            (d['barcode']?.toString() ?? '') ==
                (activePresetDiscount['barcode']?.toString() ?? ''),
      );
      _selectedDiscountKey = _discountKey(
        activePresetDiscount,
        idx < 0 ? 0 : idx,
      );
    } else {
      _selectedDiscountKey = null;
    }
  }

  void _applyDiscountSelection(String? selectedKey) {
    Cart.cart.removeWhere((item) => _isPresetDiscountRow(item));

    if (selectedKey != null && selectedKey.isNotEmpty) {
      Map<String, dynamic>? matchedDiscount;
      for (int i = 0; i < Discounts.discounts.length; i++) {
        final raw = Discounts.discounts[i];
        if (raw is Map &&
            !_isAdditionalDiscountRow(raw) &&
            _isAvailableDiscount(raw) &&
            _discountKey(raw, i) == selectedKey) {
          matchedDiscount = Map<String, dynamic>.from(raw);
          break;
        }
      }

      if (matchedDiscount != null) {
        final double minSpend = ProductPricingHelper.minSpendFor(
          matchedDiscount,
        );
        final double subtotal = _currentCartSubtotal();
        matchedDiscount['type'] = 'discount';
        matchedDiscount['minSpend'] = minSpend;
        matchedDiscount['isSelected'] = true;
        matchedDiscount['quantity'] = 1;
        Cart.cart.add(matchedDiscount);

        if (minSpend > 0 && subtotal + 0.0001 < minSpend) {
          final String currency = Currencies.selectedSymbol;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Requires min spend of $currency${minSpend.toStringAsFixed(2)} (current subtotal: $currency${subtotal.toStringAsFixed(2)})',
              ),
              duration: const Duration(seconds: 2),
            ),
          );
        }
      }
    }

    setState(() {
      _selectedDiscountKey = selectedKey;
    });
    _syncTotals();
    widget.onProductEdited?.call();
  }

  void _syncTotals({bool notifyParent = true}) {
    final totals = ProductPricingHelper.computeTotals(
      widget.products,
      widget.filteredCondition,
    );
    final nextGrandTotal = totals['grandTotal'] ?? 0.0;

    if (mounted) {
      setState(() => _grandTotal = nextGrandTotal);
    } else {
      _grandTotal = nextGrandTotal;
    }

    if (notifyParent && widget.onTotalsChanged != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onTotalsChanged?.call(totals);
      });
    }
  }

  int _findIndexInList(List targetList, dynamic item) {
    final String barcode = item['barcode']?.toString() ?? '';
    final String name = item['name']?.toString() ?? '';

    if (barcode.isNotEmpty) {
      final int byBarcode = targetList.indexWhere(
        (p) => p is Map && p['barcode']?.toString() == barcode,
      );
      if (byBarcode != -1) return byBarcode;
    }

    if (name.isNotEmpty) {
      final int byName = targetList.indexWhere(
        (p) => p is Map && p['name']?.toString() == name,
      );
      if (byName != -1) return byName;
    }

    return targetList.indexOf(item);
  }

  void _cartChanged() {
    _syncTotals();
    if (mounted) setState(() {});
    widget.onProductEdited?.call();
  }

  void _addUnknownItem(Map<String, dynamic> item) {
    Cart.cart.add(item);
    _cartChanged();
  }

  /// An unknown item opens its own form again (it has no product to edit).
  Future<void> _editUnknownItem(Map item) async {
    final Map<String, dynamic>? changed = await showUnknownItemDialog(
      context,
      existing: item,
    );
    if (changed == null) return;
    final int i = Cart.cart.indexOf(item);
    if (i == -1) return;
    Cart.cart[i] = changed;
    _cartChanged();
  }

  void _showEditDialog(dynamic item, {bool fromDiscount = false}) {
    if (widget.isForCart && UnknownItems.isUnknown(item)) {
      _editUnknownItem(item as Map);
      return;
    }
    final bool treatAsDiscount =
        fromDiscount || (item is Map && item['type'] == 'discount');
    final List targetList = widget.isForCart
        ? Cart.cart
        : (treatAsDiscount ? Discounts.discounts : Products.products);

    final int targetIndex = _findIndexInList(targetList, item);
    if (targetIndex < 0) return;

    showDialog(
      context: context,
      builder: (_) => EditProductDialog(
        index: targetIndex,
        products: targetList,
        isForCart: widget.isForCart,
        onStateChanged: () {
          _syncSelectedDiscountFromCart();
          _syncTotals();
          if (mounted) setState(() {});
          widget.onProductEdited?.call();
        },
      ),
    );
  }

  void _addItemToCart(dynamic item, int quantity) {
    if (item is! Map) return;
    final bool isDiscount = _isDiscountRow(item);
    final int stock = ProductPricingHelper.toInt(item['stock'], 0);
    if (!isDiscount && !widget.isForCart && stock <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${item['name'] ?? 'Item'} is out of stock'),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }

    final int safeQty = quantity < 1 ? 1 : quantity;
    final Map<String, dynamic> cartItem = Map<String, dynamic>.from(item);
    // clamp(1, stock) throws an ArgumentError when stock < 1, so guard it.
    cartItem['quantity'] = (isDiscount || stock < 1)
        ? safeQty
        : safeQty.clamp(1, stock);
    cartItem['isSelected'] = true;

    final String barcode = cartItem['barcode']?.toString() ?? '';
    final int existingIndex = barcode.isNotEmpty
        ? Cart.cart.indexWhere(
            (c) => c is Map && c['barcode']?.toString() == barcode,
          )
        : -1;

    if (existingIndex != -1) {
      Cart.cart[existingIndex] = cartItem;
    } else {
      Cart.cart.add(cartItem);
    }

    _syncTotals();
    if (mounted) setState(() {});
    widget.onProductEdited?.call();
  }

  bool _isItemInCart(dynamic item) {
    if (item is! Map) return false;
    final String barcode = item['barcode']?.toString() ?? '';
    if (barcode.isNotEmpty) {
      return Cart.cart.any(
        (c) =>
            c is Map &&
            c['isSelected'] == true &&
            c['barcode']?.toString() == barcode,
      );
    }
    return item['isSelected'] == true;
  }

  void _handleCartButton(dynamic item) {
    if (_isItemInCart(item)) {
      _showDeleteDialog(item['barcode']?.toString() ?? '');
    } else if (_isDiscountRow(item)) {
      _addItemToCart(item, 1);
    } else {
      final int stock = ProductPricingHelper.toInt(item['stock'], 0);
      if (!widget.isForCart && stock <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${item['name'] ?? 'Item'} is out of stock'),
            duration: const Duration(seconds: 2),
          ),
        );
        return;
      }
      showDialog(
        context: context,
        builder: (_) => AddToCartDialog(
          product: item,
          onConfirm: (qty) => _addItemToCart(item, qty),
        ),
      );
    }
  }

  void _showDeleteDialog(String barcode) {
    final int cIdx = Cart.cart.indexWhere(
      (i) => i is Map && i['barcode']?.toString() == barcode,
    );
    final int pIdx = _allProducts.indexWhere(
      (i) => i is Map && i['barcode']?.toString() == barcode,
    );
    final int dIdx = Discounts.discounts.indexWhere(
      (i) => i is Map && i['barcode']?.toString() == barcode,
    );

    final String name = cIdx != -1
        ? (Cart.cart[cIdx]['name']?.toString() ?? 'this item')
        : pIdx != -1
        ? (_allProducts[pIdx]['name']?.toString() ?? 'this item')
        : dIdx != -1
        ? (Discounts.discounts[dIdx]['name']?.toString() ?? 'this item')
        : 'this item';

    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Remove From Cart'),
        content: Text('Are you sure you want to remove "$name"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: context.pal.danger),
            onPressed: () {
              if (widget.isForCart) {
                if (cIdx != -1) {
                  Cart.cart.removeAt(cIdx);
                }
              } else {
                if (pIdx != -1) {
                  _allProducts[pIdx]['isSelected'] = false;
                  _allProducts[pIdx]['quantity'] = 1;
                  if (_isAdditionalDiscountRow(_allProducts[pIdx])) {
                    _allProducts[pIdx]['discountValue'] = 0.0;
                  }
                }
                if (dIdx != -1) {
                  Discounts.discounts[dIdx]['isSelected'] = false;
                  if (_isAdditionalDiscountRow(Discounts.discounts[dIdx])) {
                    Discounts.discounts[dIdx]['discountValue'] = 0.0;
                  }
                }
                if (cIdx != -1) Cart.cart.removeAt(cIdx);
              }

              Navigator.of(dialogCtx).pop();
              _syncSelectedDiscountFromCart();
              _syncTotals();
              if (mounted) setState(() {});
              widget.onProductEdited?.call();
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  Widget _buildCartDiscountDropdown(String currency) {
    final p = context.pal;
    final List<DropdownMenuItem<String?>> discountItems = [
      const DropdownMenuItem<String?>(
        value: null,
        child: Text('Select Discount', overflow: TextOverflow.ellipsis),
      ),
      ...List.generate(Discounts.discounts.length, (i) {
        final raw = Discounts.discounts[i];
        if (raw is! Map ||
            _isAdditionalDiscountRow(raw) ||
            !_isAvailableDiscount(raw)) {
          return null;
        }
        final String key = _discountKey(raw, i);
        final String name = raw['name']?.toString() ?? 'Discount';
        final String type = raw['discountType']?.toString() ?? 'amount';
        final double val = ProductPricingHelper.toDouble(
          raw['discountValue'] ?? raw['discount'],
        );
        final double minSpend = ProductPricingHelper.minSpendFor(raw);
        final String valuePart = ProductPricingHelper.isPercentageType(type)
            ? '${val.toStringAsFixed(val % 1 == 0 ? 0 : 1)}%'
            : '-$currency${val.toStringAsFixed(2)}';
        final String minSpendPart = minSpend > 0
            ? ' (Min $currency${minSpend.toStringAsFixed(minSpend % 1 == 0 ? 0 : 2)})'
            : '';
        final String label = '$name ($valuePart)$minSpendPart';

        return DropdownMenuItem<String?>(
          value: key,
          child: Text(label, overflow: TextOverflow.ellipsis),
        );
      }).whereType<DropdownMenuItem<String?>>(),
    ];

    final bool hasSelectedKey =
        _selectedDiscountKey == null ||
        discountItems.any((item) => item.value == _selectedDiscountKey);

    return Flexible(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 165),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: p.surfaceAlt,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: p.border),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String?>(
            value: hasSelectedKey ? _selectedDiscountKey : null,
            isDense: true,
            isExpanded: true,
            icon: const SizedBox.shrink(),
            items: discountItems,
            onChanged: _applyDiscountSelection,
            dropdownColor: p.surface,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: p.textPrimary,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final String currency = Currencies.selectedSymbol;
    final visible = widget.products
        .where(widget.filteredCondition)
        .where((item) => !(widget.isForCart && _isDiscountRow(item)))
        .toList();

    final visibleCount = visible
        .where((p) => !_isAdditionalDiscountRow(p))
        .length;

    Widget tile(dynamic item) => ProductListTileCard(
      item: item,
      isForCart: widget.isForCart,
      receipt: widget.receipt,
      onTap: () => _showEditDialog(item),
      onCartAction: () => _handleCartButton(item),
    );

    final String subtitle = widget.subTitle.isNotEmpty
        ? widget.subTitle
        : (widget.products.isNotEmpty
              ? '$currency${_grandTotal.toStringAsFixed(2)}'
              : '');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: CustomTexts.titleText(
                title: '${widget.title} ($visibleCount)',
              ),
            ),
            if (widget.isForCart) ...[
              const SizedBox(width: 8),
              _buildCartDiscountDropdown(currency),
            ] else ...[
              ?widget.child,
              CustomTexts.subTitleText(title: subtitle),
            ],
          ],
        ),
        if (widget.isForCart) UnknownItemsCheckbox(onAdd: _addUnknownItem),
        if (widget.isForCart)
          ...visible.map(tile)
        else
          // Product lists (search, low / out of stock) 25 at a time, more
          // as the sheet scrolls; back to 25 when the search changes.
          IncrementalPager(
            key: const Key('show-products-pager'),
            keyPrefix: 'show-products-page',
            total: visible.length,
            resetKey: widget.resetKey,
            builder: (context, shown) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: visible.take(shown).map(tile).toList(),
            ),
          ),
        if (widget.isForCart)
          ...Cart.cart
              .where(
                (d) => d is Map && d['isSelected'] == true && _isDiscountRow(d),
              )
              .map(
                (discount) => ProductListTileCard(
                  item: discount,
                  isForCart: widget.isForCart,
                  receipt: widget.receipt,
                  isDiscountRow: true,
                  onTap: () => _showEditDialog(discount, fromDiscount: true),
                  onCartAction: () => _handleCartButton(discount),
                ),
              ),
      ],
    );
  }
}
