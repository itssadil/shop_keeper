import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/widgets/add_to_cart_dialog.dart';
import 'package:shopkeeper/widgets/edit_product_dialog.dart';
import 'package:shopkeeper/widgets/product_list_tile_card.dart';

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
  });

  final List products;
  final Function(Map<String, double>)? onTotalsChanged;
  final VoidCallback? onProductEdited;
  final String title;
  final String subTitle;
  final Widget? child;
  final bool Function(dynamic product) filteredCondition;
  final bool isForCart;

  @override
  State<ShowProducts> createState() => _ShowProductsState();
}

class _ShowProductsState extends State<ShowProducts> {
  final List _allProducts = Products.products;
  double _grandTotal = 0.0;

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

  @override
  void initState() {
    super.initState();
    _syncTotals();
  }

  @override
  void didUpdateWidget(covariant ShowProducts oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTotals();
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

  void _showEditDialog(dynamic item, {bool fromDiscount = false}) {
    final List targetList = fromDiscount
        ? Discounts.discounts
        : (widget.isForCart ? widget.products : Products.products);

    final int targetIndex = _findIndexInList(targetList, item);
    if (targetIndex < 0) return;

    showDialog(
      context: context,
      builder: (_) => EditProductDialog(
        index: targetIndex,
        products: targetList,
        isForCart: widget.isForCart,
        onStateChanged: () {
          _syncTotals();
          if (mounted) setState(() {});
          widget.onProductEdited?.call();
        },
      ),
    );
  }

  void _addItemToCart(dynamic item, int quantity) {
    final int safeQty = quantity < 1 ? 1 : quantity;
    final Map<String, dynamic> cartItem = Map<String, dynamic>.from(item as Map);
    cartItem['quantity'] = safeQty;
    cartItem['isSelected'] = true;

    item['quantity'] = safeQty;
    item['isSelected'] = true;

    final String barcode = item['barcode']?.toString() ?? '';
    final int existingIndex = barcode.isNotEmpty
        ? Cart.cart.indexWhere((c) => c['barcode']?.toString() == barcode)
        : -1;

    if (existingIndex != -1) {
      Cart.cart[existingIndex] = cartItem;
    } else {
      Cart.cart.add(cartItem);
    }
    _syncTotals();
    widget.onProductEdited?.call();
  }

  void _handleCartButton(dynamic item) {
    if (item['isSelected'] == true) {
      _showDeleteDialog(item['barcode']?.toString() ?? '');
    } else if ((item['type']?.toString() ?? 'product') == 'discount') {
      _addItemToCart(item, 1);
    } else {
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
    final int pIdx =
    _allProducts.indexWhere((i) => i['barcode']?.toString() == barcode);
    final int cIdx =
    Cart.cart.indexWhere((i) => i['barcode']?.toString() == barcode);
    final int dIdx = Discounts.discounts
        .indexWhere((i) => i['barcode']?.toString() == barcode);

    final String name = pIdx != -1
        ? (_allProducts[pIdx]['name']?.toString() ?? 'this item')
        : dIdx != -1
        ? (Discounts.discounts[dIdx]['name']?.toString() ?? 'this item')
        : cIdx != -1
        ? (Cart.cart[cIdx]['name']?.toString() ?? 'this item')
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
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            onPressed: () {
              if (pIdx != -1) {
                _allProducts[pIdx]['isSelected'] = false;
                _allProducts[pIdx]['quantity'] = 1;
                if (_allProducts[pIdx]['name'] == 'Additional Discount' ||
                    _allProducts[pIdx]['barcode'] == 'discount') {
                  _allProducts[pIdx]['discountValue'] = 0.0;
                }
              }
              if (dIdx != -1) {
                Discounts.discounts[dIdx]['isSelected'] = false;
                if (Discounts.discounts[dIdx]['name'] == 'Additional Discount' ||
                    Discounts.discounts[dIdx]['barcode'] == 'discount') {
                  Discounts.discounts[dIdx]['discountValue'] = 0.0;
                }
              }
              if (cIdx != -1) Cart.cart.removeAt(cIdx);
              Navigator.of(dialogCtx).pop();
              _syncTotals();
              widget.onProductEdited?.call();
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = widget.products
        .where(widget.filteredCondition)
        .where((item) => !(widget.isForCart && item['type'] == 'discount'))
        .toList();

    final visibleCount =
        visible.where((p) => p['name'] != 'Additional Discount').length;

    final String subtitle = widget.subTitle.isNotEmpty
        ? widget.subTitle
        : (widget.products.isNotEmpty
        ? '\$${_grandTotal.toStringAsFixed(2)}'
        : '');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            CustomTexts.titleText(title: '${widget.title} ($visibleCount)'),
            ?widget.child,
            CustomTexts.subTitleText(title: subtitle),
          ],
        ),
        ...visible.map(
              (item) => ProductListTileCard(
            item: item,
            isForCart: widget.isForCart,
            onTap: () => _showEditDialog(item),
            onCartAction: () => _handleCartButton(item),
          ),
        ),
        if (widget.isForCart)
          ...Discounts.discounts
              .where((d) => d['isSelected'] == true)
              .map(
                (discount) => ProductListTileCard(
              item: discount,
              isForCart: widget.isForCart,
              isDiscountRow: true,
              onTap: () => _showEditDialog(discount, fromDiscount: true),
              onCartAction: () => _handleCartButton(discount),
            ),
          ),
      ],
    );
  }
}
