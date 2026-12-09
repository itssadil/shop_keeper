import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shopkeeper/cart/quick_keys.dart';
import 'package:shopkeeper/products/catalog_widgets.dart';
import 'package:shopkeeper/products/product_discount.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/stock/stock_control.dart';
import 'package:shopkeeper/stock/stock_screen.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/stock_alerts.dart';
import 'package:shopkeeper/widgets/add_to_cart_dialog.dart';
import 'package:shopkeeper/widgets/edit_product_dialog.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// What a Products card's menu can do.
enum ProductCardAction { edit, quickKey, receive, adjust, delete }

/// The Products screen's product grid: the same cards as the Sell screen's
/// catalogue, with the stock line and a menu of management actions (edit,
/// quick key, receive / adjust stock, delete) instead of a cart stepper.
/// Tapping a card opens Edit Product.
class ProductsGrid extends StatelessWidget {
  const ProductsGrid({
    super.key,
    required this.category,
    required this.onChanged,
  });

  /// The category shown; null is all.
  final String? category;

  /// A product was edited, deleted or its stock / quick key changed.
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final List<Map> items = CatalogProducts.inCategory(category);
    if (items.isEmpty) {
      return Padding(
        key: const Key('products-grid-empty'),
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Text(
          category == null
              ? 'No products yet. Tap Add Product to add one.'
              : 'No products in $category',
          textAlign: TextAlign.center,
          style: TextStyle(color: p.textMuted),
        ),
      );
    }
    return GridView.builder(
      key: const Key('products-grid'),
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      gridDelegate: CatalogProducts.gridDelegate(CatalogCard.heightWithMeta),
      itemCount: items.length,
      itemBuilder: (context, i) =>
          ProductManageCard(product: items[i], onChanged: onChanged),
    );
  }
}

/// One Products card: tap to edit; the ⋮ menu for the other actions.
class ProductManageCard extends StatelessWidget {
  const ProductManageCard({
    super.key,
    required this.product,
    required this.onChanged,
  });

  final Map product;
  final VoidCallback onChanged;

  String get _code => product['barcode']?.toString() ?? '';
  String get _name => product['name']?.toString() ?? 'this product';

  void _snack(BuildContext context, String message) =>
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            duration: const Duration(seconds: 2),
          ),
        );

  /// Edit Product (the same dialog as before; it also deletes).
  void _edit(BuildContext context) {
    final int index = Products.products.indexWhere(
      (p) => identical(p, product),
    );
    if (index < 0) return;
    showDialog<void>(
      context: context,
      builder: (_) => EditProductDialog(
        index: index,
        products: Products.products,
        isForCart: false,
        onStateChanged: onChanged,
      ),
    );
  }

  void _toggleQuickKey(BuildContext context) {
    final bool on = !QuickKeys.isQuickKey(product);
    if (product is Map<String, dynamic>) {
      QuickKeys.set(product as Map<String, dynamic>, on);
    } else {
      on ? product[QuickKeys.key] = true : product.remove(QuickKeys.key);
    }
    AppData.instance.saveSoon();
    onChanged();
    _snack(
      context,
      on ? '$_name is now a quick key.' : '$_name removed from quick keys.',
    );
  }

  Future<void> _stock(BuildContext context, {required bool receive}) async {
    final StockLogEntry? e = await showDialog<StockLogEntry>(
      context: context,
      builder: (_) => receive
          ? ReceiveStockDialog(product: product)
          : AdjustStockDialog(product: product),
    );
    if (e == null || !context.mounted) return;
    AppData.instance.saveSoon();
    onChanged();
    _snack(
      context,
      receive
          ? '$_name: +${e.delta}, now ${e.stockAfter}'
          : '$_name: ${e.summary}, now ${e.stockAfter}',
    );
  }

  /// Add to cart: the same quantity dialog and stock rule as before. The
  /// chosen quantity is added to any already in the cart, up to the stock.
  void _addToCart(BuildContext context) {
    if (CatalogCard.isOut(product)) {
      _snack(context, '$_name is out of stock');
      return;
    }
    showDialog<void>(
      context: context,
      builder: (_) => AddToCartDialog(
        product: product,
        onConfirm: (qty) {
          final int total = addProductToCart(product, qty);
          onChanged();
          _snack(
            context,
            'Added $qty × $_name to the cart'
            '${total > qty ? ' ($total in the cart)' : ''}.',
          );
        },
      ),
    );
  }

  Future<void> _delete(BuildContext context) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete product?'),
        content: Text(
          '"$_name" will be deleted from your products. Past sales keep '
          'their records. This can\'t be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            key: const Key('product-delete-confirm'),
            style: ElevatedButton.styleFrom(
              backgroundColor: ctx.pal.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    Products.products.removeWhere((p) => identical(p, product));
    AppData.instance.saveSoon();
    onChanged();
    // As in Edit Product: the product goes first; its Drive photo follows.
    unawaited(
      deleteProductPhoto(
        product,
        remaining: Products.products,
        productName: _name,
        messenger: messenger,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final int? stock = StockAlerts.stockOf(product);
    final bool quickKey = QuickKeys.isQuickKey(product);
    final ({String text, Color color}) stockLine = stock == null
        ? (text: 'Stock not tracked', color: p.textMuted)
        : stock <= 0
        ? (text: 'Out of stock', color: p.danger)
        : stock <= StockAlerts.lowStockLimit
        ? (text: 'Low stock: $stock', color: p.warning)
        : (text: 'Stock: $stock', color: p.textMuted);

    return CatalogCard(
      product: product,
      keyPrefix: 'product-card',
      // The Products list shows a members-only discount as a member price.
      deal: ProductDiscount.of(product, memberPreview: true),
      onTap: () => _edit(context),
      showOutBadge: false,
      meta: Row(
        children: [
          Expanded(
            child: Text(
              stockLine.text,
              key: Key('product-card-stock-$_code'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: stockLine.color,
              ),
            ),
          ),
          if (quickKey)
            Tooltip(
              message: 'Quick key on the till',
              child: Icon(
                Icons.bolt_rounded,
                key: Key('product-card-quickkey-$_code'),
                size: 16,
                color: p.primary,
              ),
            ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 32,
            height: 32,
            child: IconButton.filledTonal(
              key: Key('product-card-cart-$_code'),
              tooltip: CatalogCard.isOut(product)
                  ? 'Out of stock'
                  : 'Add to cart',
              padding: EdgeInsets.zero,
              iconSize: 18,
              onPressed: CatalogCard.isOut(product)
                  ? null
                  : () => _addToCart(context),
              icon: const Icon(Icons.add_shopping_cart_rounded),
            ),
          ),
          _menu(context, p, quickKey),
        ],
      ),
    );
  }

  Widget _menu(BuildContext context, AppPalette p, bool quickKey) =>
      PopupMenuButton<ProductCardAction>(
        key: Key('product-card-menu-$_code'),
        tooltip: 'Product actions',
        icon: Icon(Icons.more_vert_rounded, color: p.textMuted, size: 20),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 200),
        style: IconButton.styleFrom(
          minimumSize: const Size(32, 32),
          fixedSize: const Size(32, 32),
        ),
        onSelected: (a) => switch (a) {
          ProductCardAction.edit => _edit(context),
          ProductCardAction.quickKey => _toggleQuickKey(context),
          ProductCardAction.receive => _stock(context, receive: true),
          ProductCardAction.adjust => _stock(context, receive: false),
          ProductCardAction.delete => _delete(context),
        },
        itemBuilder: (_) => [
          _item(ProductCardAction.edit, Icons.edit_outlined, 'Edit'),
          _item(
            ProductCardAction.quickKey,
            quickKey ? Icons.bolt_outlined : Icons.bolt_rounded,
            quickKey ? 'Remove quick key' : 'Make quick key',
          ),
          if (StockControl.tracksStock(product)) ...[
            _item(
              ProductCardAction.receive,
              Icons.move_to_inbox_outlined,
              'Receive stock',
            ),
            _item(ProductCardAction.adjust, Icons.tune_rounded, 'Adjust stock'),
          ],
          _item(
            ProductCardAction.delete,
            Icons.delete_outline_rounded,
            'Delete',
            color: p.danger,
          ),
        ],
      );

  PopupMenuItem<ProductCardAction> _item(
    ProductCardAction a,
    IconData icon,
    String label, {
    Color? color,
  }) => PopupMenuItem<ProductCardAction>(
    key: Key('product-action-${a.name}'),
    value: a,
    child: Row(
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 12),
        Text(label, style: TextStyle(color: color)),
      ],
    ),
  );
}

/// Adds [qty] of [product] to the cart (a copy of the product as a cart
/// line, as the Products list always did), on top of any already there,
/// up to its stock. Returns the line's new quantity.
int addProductToCart(Map product, int qty) {
  final int stock = ProductPricingHelper.toInt(product['stock'], 0);
  final String code = product['barcode']?.toString() ?? '';
  final int at = code.isEmpty
      ? -1
      : Cart.cart.indexWhere(
          (c) =>
              c is Map &&
              c['isSelected'] == true &&
              c['barcode']?.toString() == code,
        );
  final int already = at < 0
      ? 0
      : ProductPricingHelper.safeQuantity(Cart.cart[at]);
  int total = already + (qty < 1 ? 1 : qty);
  if (stock >= 1 && total > stock) total = stock;
  final Map<String, dynamic> line = Map<String, dynamic>.from(product)
    ..['quantity'] = total
    ..['isSelected'] = true;
  if (at < 0) {
    Cart.cart.add(line);
  } else {
    Cart.cart[at] = line;
  }
  AppData.instance.saveCartSoon();
  return total;
}
