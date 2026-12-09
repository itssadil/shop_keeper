import 'package:flutter/material.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/products/product_discount.dart';
import 'package:shopkeeper/products/product_image_widgets.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/stock_alerts.dart';

/// The till's product catalogue (wide screens): a strip of categories and a
/// grid of every product, each with a −/qty/+ stepper.
class SellCatalog {
  SellCatalog._();

  /// The products the till can sell (no discount rows or membership cards),
  /// by name.
  static List<Map> products([List? list]) =>
      (list ?? Products.products)
          .whereType<Map>()
          .where(
            (p) =>
                !ProductPricingHelper.isDiscountRow(p) &&
                !Membership.isCardLine(p),
          )
          .toList()
        ..sort(
          (a, b) => '${a['name']}'.toLowerCase().compareTo(
            '${b['name']}'.toLowerCase(),
          ),
        );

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
      selected != null && ProductCategories.all.contains(selected)
      ? selected
      : null;
}

/// "All" and the store's categories as a horizontal strip of pills, each
/// with its product count; the chosen one is filled.
class CategoryStrip extends StatelessWidget {
  const CategoryStrip({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  /// The chosen category; null is "All".
  final String? selected;
  final ValueChanged<String?> onSelected;

  static const double height = 42;

  @override
  Widget build(BuildContext context) {
    final List<String?> options = [null, ...ProductCategories.all];
    return SizedBox(
      height: height,
      child: ListView.separated(
        key: const Key('sell-category-strip'),
        scrollDirection: Axis.horizontal,
        itemCount: options.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final String? c = options[i];
          return _CategoryPill(
            label: c ?? 'All',
            count: c == null
                ? SellCatalog.products().length
                : ProductCategories.countOf(c),
            on: c == selected,
            onTap: () => onSelected(c),
          );
        },
      ),
    );
  }
}

class _CategoryPill extends StatelessWidget {
  const _CategoryPill({
    required this.label,
    required this.count,
    required this.on,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final Color fg = on ? p.onPrimary : p.textPrimary;
    return Semantics(
      selected: on,
      button: true,
      child: Material(
        key: Key('sell-category-$label'),
        color: on ? p.primary : p.surface,
        shape: StadiumBorder(
          side: BorderSide(color: on ? p.primary : p.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: on ? FontWeight.w800 : FontWeight.w600,
                    color: fg,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  key: Key('sell-category-count-$label'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: on
                        ? p.onPrimary.withValues(alpha: 0.22)
                        : p.surfaceAlt,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: on ? p.onPrimary : p.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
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
  });

  final String? category;

  /// Add one of this product (the till's scan: stock rules apply).
  final void Function(Map product) onAdd;

  /// Take one of this product off the cart (the line goes at 0).
  final void Function(Map product) onRemoveOne;

  /// The widest a card gets; the grid fits as many columns as it can.
  static const double maxCardWidth = 190;
  static const double cardHeight = 232;
  static const double photoHeight = 110;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final List<Map> items = SellCatalog.products()
        .where((product) => ProductCategories.matches(product, category))
        .toList();
    if (items.isEmpty) {
      return Padding(
        key: const Key('catalog-empty'),
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Text(
          Products.products.isEmpty
              ? 'No products yet. Add them in Products.'
              : 'No products in $category',
          textAlign: TextAlign.center,
          style: TextStyle(color: p.textMuted),
        ),
      );
    }
    return GridView.builder(
      key: const Key('catalog-grid'),
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: maxCardWidth,
        mainAxisExtent: cardHeight,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      ),
      itemCount: items.length,
      itemBuilder: (context, i) => _CatalogCard(
        product: items[i],
        onAdd: () => onAdd(items[i]),
        onRemoveOne: () => onRemoveOne(items[i]),
      ),
    );
  }
}

class _CatalogCard extends StatelessWidget {
  const _CatalogCard({
    required this.product,
    required this.onAdd,
    required this.onRemoveOne,
  });

  final Map product;
  final VoidCallback onAdd;
  final VoidCallback onRemoveOne;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final String code = product['barcode']?.toString() ?? '';
    final String name = product['name']?.toString() ?? 'Item';
    final List<String> cats = ProductCategories.of(product);
    final ProductDiscount deal = ProductDiscount.of(product);
    String money(double v) =>
        '${Currencies.selectedSymbol}${v.toStringAsFixed(2)}';
    final int? stock = StockAlerts.stockOf(product);
    final bool out = stock != null && stock <= 0;
    final int qty = SellCatalog.qtyInCart(code);
    final bool canAdd = !out;

    Widget photo = ProductThumbnail.background(product: product);
    if (out) {
      photo = Opacity(
        opacity: 0.45,
        child: ColorFiltered(
          colorFilter: const ColorFilter.matrix(<double>[
            0.2126, 0.7152, 0.0722, 0, 0, //
            0.2126, 0.7152, 0.0722, 0, 0, //
            0.2126, 0.7152, 0.0722, 0, 0, //
            0, 0, 0, 1, 0,
          ]),
          child: photo,
        ),
      );
    }

    return Material(
      key: Key('catalog-card-$code'),
      color: p.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: qty > 0 ? p.primary : p.border,
          width: qty > 0 ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        key: Key('catalog-tap-$code'),
        onTap: canAdd ? onAdd : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: CatalogGrid.photoHeight,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  photo,
                  if (out)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        key: Key('catalog-out-$code'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: p.danger,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Text(
                          'Out of stock',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  if (deal.applies)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: DiscountBadge(
                        key: Key('catalog-discount-$code'),
                        text: deal.badge!,
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      cats.isEmpty ? 'Uncategorised' : cats.first,
                      key: Key('catalog-category-$code'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.3,
                        color: p.textMuted,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      name,
                      key: Key('catalog-name-$code'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.2,
                        fontWeight: FontWeight.w700,
                        color: out ? p.textMuted : p.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    Row(
                      children: [
                        Expanded(
                          // Discounted: the new price over the old one,
                          // struck through. Scaled down rather than cut off
                          // beside the stepper.
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  money(deal.finalPrice),
                                  key: Key('catalog-price-$code'),
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: out ? p.textMuted : p.primary,
                                  ),
                                ),
                              ),
                              if (deal.applies)
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    money(deal.price),
                                    key: Key('catalog-was-$code'),
                                    maxLines: 1,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: p.textMuted,
                                      decoration: TextDecoration.lineThrough,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        _Stepper(
                          code: code,
                          qty: qty,
                          onAdd: canAdd ? onAdd : null,
                          onRemoveOne: onRemoveOne,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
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
