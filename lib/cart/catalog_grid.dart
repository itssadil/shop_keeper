import 'package:flutter/material.dart';
import 'package:shopkeeper/products/catalog_widgets.dart';
import 'package:shopkeeper/products/product_discount.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/widgets/incremental_pager.dart';

export 'package:shopkeeper/products/catalog_widgets.dart' show CategoryStrip;

/// The till's product catalogue (wide screens): the shared category strip
/// and a grid of every product as shared [CatalogCard]s, each with a
/// −/qty/+ stepper.
class SellCatalog {
  SellCatalog._();

  /// The products the till can sell (no discount rows or membership cards),
  /// by name.
  static List<Map> products([List? list]) => CatalogProducts.all(list);

  /// How many of [barcode] are in the cart (0 when it isn't).
  static int qtyInCart(String barcode) {
    if (barcode.isEmpty) return 0;
    int n = 0;
    for (final dynamic c in Cart.cart) {
      if (c is Map &&
          c['isSelected'] == true &&
          c['barcode']?.toString() == barcode &&
          !ProductPricingHelper.isDiscountRow(c)) {
        n += ProductPricingHelper.safeQuantity(c);
      }
    }
    return n;
  }

  /// [selected] if it's still one of the store's categories, else null
  /// ("All"), e.g. after it was renamed or deleted.
  static String? effective(String? selected) =>
      CatalogProducts.effective(selected);
}

/// Every product in [category] (null: all) as a responsive grid of cards:
/// photo, category, name, price and a −/qty/+ stepper. Adding uses the
/// till's scan rules (stock limits); sold-out products can't be added.
class CatalogGrid extends StatelessWidget {
  const CatalogGrid({
    super.key,
    required this.category,
    required this.onAdd,
    required this.onRemoveOne,
    this.query = '',
  });

  final String? category;

  /// The till's search text: only products whose name or barcode has it
  /// (from the whole catalogue, not just the cards shown so far).
  final String query;

  /// [items] whose name or barcode contains [query] (any case).
  static List<Map> matching(List<Map> items, String query) {
    final String q = query.trim().toLowerCase();
    if (q.isEmpty) return items;
    return items.where((p) {
      final String name = (p['name']?.toString() ?? '').toLowerCase();
      final String code = (p['barcode']?.toString() ?? '').toLowerCase();
      return name.contains(q) || code.contains(q);
    }).toList();
  }

  /// Add one of this product (the till's scan: stock rules apply).
  final void Function(Map product) onAdd;

  /// Take one of this product off the cart (the line goes at 0).
  final void Function(Map product) onRemoveOne;

  static const double cardHeight = CatalogCard.height;
  static const double photoHeight = CatalogCard.photoHeight;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final List<Map> items = matching(
      CatalogProducts.inCategory(category),
      query,
    );
    if (items.isEmpty) {
      return Padding(
        key: const Key('catalog-empty'),
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Text(
          Products.products.isEmpty
              ? 'No products yet. Add them in Products.'
              : query.trim().isNotEmpty
              ? 'No products match "${query.trim()}"'
              : 'No products in $category',
          textAlign: TextAlign.center,
          style: TextStyle(color: p.textMuted),
        ),
      );
    }
    // 25 cards at a time, more as the pane scrolls (back to 25 when the
    // category or search changes).
    return IncrementalPager(
      key: const Key('catalog-pager'),
      keyPrefix: 'catalog-page',
      total: items.length,
      resetKey: '${category ?? ''}\u0000${query.trim().toLowerCase()}',
      builder: (context, shown) => _grid(items, shown),
    );
  }

  Widget _grid(List<Map> items, int shown) {
    return GridView.builder(
      key: const Key('catalog-grid'),
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      gridDelegate: CatalogProducts.gridDelegate(cardHeight),
      itemCount: shown,
      itemBuilder: (context, i) {
        final Map product = items[i];
        final String code = product['barcode']?.toString() ?? '';
        final int qty = SellCatalog.qtyInCart(code);
        final bool canAdd = !CatalogCard.isOut(product);
        return CatalogCard(
          product: product,
          keyPrefix: 'catalog',
          deal: ProductDiscount.of(product),
          highlighted: qty > 0,
          onTap: canAdd ? () => onAdd(product) : null,
          trailing: _Stepper(
            code: code,
            qty: qty,
            onAdd: canAdd ? () => onAdd(product) : null,
            onRemoveOne: () => onRemoveOne(product),
          ),
        );
      },
    );
  }
}

/// Not in the cart: a single +. In the cart: − qty +.
class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.code,
    required this.qty,
    required this.onAdd,
    required this.onRemoveOne,
  });

  final String code;
  final int qty;
  final VoidCallback? onAdd;
  final VoidCallback onRemoveOne;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    Widget button(Key key, IconData icon, String tip, VoidCallback? onTap) =>
        SizedBox(
          width: 30,
          height: 30,
          child: IconButton.filledTonal(
            key: key,
            tooltip: tip,
            padding: EdgeInsets.zero,
            iconSize: 18,
            onPressed: onTap,
            icon: Icon(icon),
          ),
        );

    if (qty == 0) {
      return button(Key('catalog-add-$code'), Icons.add, 'Add', onAdd);
    }
    return Container(
      key: Key('catalog-stepper-$code'),
      decoration: BoxDecoration(
        color: p.primarySoft,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(
            Key('catalog-minus-$code'),
            Icons.remove,
            'Remove one',
            onRemoveOne,
          ),
          SizedBox(
            width: 26,
            child: Text(
              '$qty',
              key: Key('catalog-qty-$code'),
              textAlign: TextAlign.center,
              style: TextStyle(fontWeight: FontWeight.w800, color: p.primary),
            ),
          ),
          button(Key('catalog-plus-$code'), Icons.add, 'Add one', onAdd),
        ],
      ),
    );
  }
}
