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

/// The pieces the Sell screen's catalogue and the Products screen share, so
/// both look the same: the category strip, the product card and the grid.
class CatalogProducts {
  CatalogProducts._();

  /// The store's products (no discount rows or membership cards), by name.
  static List<Map> all([List? list]) =>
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

  /// The products in [category] (null: all).
  static List<Map> inCategory(String? category) => all()
      .where((product) => ProductCategories.matches(product, category))
      .toList();

  /// [selected] if it's still one of the store's categories (any case),
  /// else null ("All"), e.g. after it was renamed or deleted.
  static String? effective(String? selected) {
    if (selected == null) return null;
    for (final String c in ProductCategories.all) {
      if (c.toLowerCase() == selected.toLowerCase()) return c;
    }
    return null;
  }

  /// The grid both screens use: as many columns as fit, each card at most
  /// [CatalogCard.maxWidth] wide (2 on a phone, 3–4 on a tablet, more on
  /// a desktop).
  static SliverGridDelegate gridDelegate(double cardHeight) =>
      SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: CatalogCard.maxWidth,
        mainAxisExtent: cardHeight,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      );
}

/// "All" and the store's categories as a horizontal strip of pills, each
/// with its product count; the chosen one is filled. Keys:
/// `[keyPrefix]-[label]` per pill and `[keyPrefix]-count-[label]` per
/// count, [stripKey] on the strip.
class CategoryStrip extends StatelessWidget {
  const CategoryStrip({
    super.key,
    required this.selected,
    required this.onSelected,
    this.keyPrefix = 'sell-category',
    this.stripKey = 'sell-category-strip',
  });

  /// The chosen category; null is "All".
  final String? selected;
  final ValueChanged<String?> onSelected;
  final String keyPrefix;
  final String stripKey;

  static const double height = 42;

  @override
  Widget build(BuildContext context) {
    final List<String?> options = [null, ...ProductCategories.all];
    return SizedBox(
      height: height,
      child: ListView.separated(
        key: Key(stripKey),
        scrollDirection: Axis.horizontal,
        itemCount: options.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final String? c = options[i];
          final String label = c ?? 'All';
          return _CategoryPill(
            label: label,
            pillKey: Key('$keyPrefix-$label'),
            countKey: Key('$keyPrefix-count-$label'),
            count: c == null
                ? CatalogProducts.all().length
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
    required this.pillKey,
    required this.countKey,
    required this.count,
    required this.on,
    required this.onTap,
  });

  final String label;
  final Key pillKey;
  final Key countKey;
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
        key: pillKey,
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
                  key: countKey,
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

/// A product card: the photo on top (greyed with an "Out of stock" badge
/// when sold out, a discount badge when discounted), the category in small
/// grey text, the name, an optional [meta] line (e.g. stock), then the
/// price (discounted over the struck original) beside [trailing] (the
/// till's stepper, or the Products screen's actions). Keys are
/// `[keyPrefix]-card-[barcode]`, `-name-`, `-price-`, `-was-`, etc.
class CatalogCard extends StatelessWidget {
  const CatalogCard({
    super.key,
    required this.product,
    required this.keyPrefix,
    required this.deal,
    required this.trailing,
    this.onTap,
    this.meta,
    this.highlighted = false,
    this.showOutBadge = true,
  });

  final Map product;
  final String keyPrefix;
  final ProductDiscount deal;
  final Widget trailing;
  final VoidCallback? onTap;
  final Widget? meta;

  /// An outline in the primary colour (e.g. the product is in the cart).
  final bool highlighted;

  /// The red "Out of stock" badge on a sold-out card's photo (the Sell
  /// catalogue; the Products screen says it in its stock line instead).
  final bool showOutBadge;

  /// The widest a card gets in the grid.
  static const double maxWidth = 190;
  static const double photoHeight = 110;

  /// A card's height without / with a [meta] line.
  static const double height = 232;
  static const double heightWithMeta = 252;

  static String money(double v) =>
      '${Currencies.selectedSymbol}${v.toStringAsFixed(2)}';

  /// A sold-out photo: greyscale, faded to [opacity]. One filter (no
  /// Opacity on top), so it costs one offscreen layer, not two.
  static ColorFilter soldOutFilter(double opacity) =>
      ColorFilter.matrix(<double>[
        0.2126, 0.7152, 0.0722, 0, 0, //
        0.2126, 0.7152, 0.0722, 0, 0, //
        0.2126, 0.7152, 0.0722, 0, 0, //
        0, 0, 0, opacity, 0, //
      ]);

  /// Sold out: the stock is tracked and at 0 or below.
  static bool isOut(Map product) {
    final int? stock = StockAlerts.stockOf(product);
    return stock != null && stock <= 0;
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final String code = product['barcode']?.toString() ?? '';
    final String name = product['name']?.toString() ?? 'Item';
    final List<String> cats = ProductCategories.of(product);
    final bool out = isOut(product);
    String k(String part) => '$keyPrefix-$part-$code';
    final ProductDiscount? member = memberOffer(product);
    final TextStyle priceStyle = TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w800,
      color: out ? p.textMuted : p.primary,
    );

    Widget photo = ProductThumbnail.background(product: product);
    if (out) {
      photo = ColorFiltered(colorFilter: soldOutFilter(0.45), child: photo);
    }

    return Material(
      key: Key(k('card')),
      color: p.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: highlighted ? p.primary : p.border,
          width: highlighted ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        key: Key(k('tap')),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: photoHeight,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  photo,
                  if (out && showOutBadge)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        key: Key(k('out')),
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
                        key: Key(k('discount')),
                        text: deal.badge!,
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 6, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      cats.isEmpty ? 'Uncategorised' : cats.first,
                      key: Key(k('category')),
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
                      key: Key(k('name')),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.2,
                        fontWeight: FontWeight.w700,
                        color: out ? p.textMuted : p.textPrimary,
                      ),
                    ),
                    if (meta != null) ...[const SizedBox(height: 3), meta!],
                    const Spacer(),
                    Row(
                      children: [
                        Expanded(
                          // Discounted: the new price over the old one,
                          // struck through. Scaled down rather than cut off
                          // beside [trailing].
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                // The price shown is the member price: "Ⓜ".
                                child: member != null && deal.membersOnly
                                    ? MemberPrice(
                                        price: money(deal.finalPrice),
                                        style: priceStyle,
                                        badgeKey: Key(k('member')),
                                        priceKey: Key(k('price')),
                                      )
                                    : Text(
                                        money(deal.finalPrice),
                                        key: Key(k('price')),
                                        maxLines: 1,
                                        style: priceStyle,
                                      ),
                              ),
                              // The till price is the regular one until a
                              // member is on the sale: the member price
                              // under it.
                              if (member != null && !deal.membersOnly)
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: MemberPrice(
                                    price: money(member.finalPrice),
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: out ? p.textMuted : p.primary,
                                    ),
                                    badgeKey: Key(k('member')),
                                    priceKey: Key(k('member-price')),
                                  ),
                                ),
                              if (deal.applies)
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    money(deal.price),
                                    key: Key(k('was')),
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
                        trailing,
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
