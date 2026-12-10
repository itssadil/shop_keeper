import 'package:shopkeeper/cart/unknown_items.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// One planned stock change. [delta] is positive when units go back on the
/// shelf (refund, void, the old item in a replacement) and negative when they
/// leave it (checkout, the new item in a replacement).
class StockMove {
  const StockMove(this.item, this.delta);

  /// A sale line or product map; matched to [Products.products] by barcode,
  /// then by a unique name.
  final Map item;
  final int delta;

  @override
  String toString() => 'StockMove(${item['name']}, $delta)';
}

/// Single place where product stock is looked up and changed, so checkout,
/// refunds, replacements and voids all match products the same way.
class StockHelper {
  StockHelper._();

  static String _norm(dynamic v) => (v?.toString() ?? '').trim().toLowerCase();

  /// Index of [item] in [products] (default [Products.products]), or -1.
  ///
  /// Barcode wins. A name is only used when the barcode is missing or no
  /// longer exists, and only when exactly one product has that name, so two
  /// products with the same name can never have the wrong stock changed.
  static int findProductIndex(dynamic item, {List? products}) {
    if (item is! Map || item[UnknownItems.flag] == true) return -1;
    final List list = products ?? Products.products;

    final String barcode = _norm(item['barcode']);
    if (barcode.isNotEmpty) {
      final int byBarcode = list.indexWhere(
        (p) => p is Map && _norm(p['barcode']) == barcode,
      );
      if (byBarcode != -1) return byBarcode;
    }

    final String name = _norm(item['name']);
    if (name.isEmpty) return -1;
    int found = -1;
    for (int i = 0; i < list.length; i++) {
      final dynamic p = list[i];
      if (p is Map && _norm(p['name']) == name) {
        if (found != -1) return -1; // ambiguous name
        found = i;
      }
    }
    return found;
  }

  /// Finds a product by its exact (case-insensitive) name.
  static Map<String, dynamic>? findProductByName(String name) {
    final int idx = findProductIndex({'name': name});
    if (idx == -1 || Products.products[idx] is! Map) return null;
    return Map<String, dynamic>.from(Products.products[idx] as Map);
  }

  static int stockAt(int index, {List? products}) {
    final List list = products ?? Products.products;
    if (index < 0 || index >= list.length || list[index] is! Map) return 0;
    return ProductPricingHelper.toInt((list[index] as Map)['stock'], 0);
  }

  /// Sums moves per product. Moves that match no product are dropped.
  static Map<int, int> netByProduct(
    Iterable<StockMove> moves, {
    List? products,
  }) {
    final Map<int, int> net = {};
    for (final StockMove move in moves) {
      if (move.delta == 0) continue;
      if (ProductPricingHelper.isDiscountRow(move.item)) continue;
      // Items not in the catalogue have no stock (and must never match a
      // product by name).
      if (move.item[UnknownItems.flag] == true) continue;
      final int idx = findProductIndex(move.item, products: products);
      if (idx == -1) continue;
      net[idx] = (net[idx] ?? 0) + move.delta;
    }
    return net;
  }

  /// Human readable problems for moves that would take stock below zero.
  /// An empty list means the moves are safe to [apply].
  static List<String> shortages(Iterable<StockMove> moves, {List? products}) {
    final List list = products ?? Products.products;
    final List<String> problems = [];
    netByProduct(moves, products: list).forEach((idx, delta) {
      final int stock = stockAt(idx, products: list);
      if (stock + delta < 0) {
        final String name = (list[idx] as Map)['name']?.toString() ?? 'Item';
        problems.add('$name (only $stock in stock, needs ${-delta})');
      }
    });
    return problems;
  }

  /// Applies the moves, netted per product, never letting stock drop below 0.
  static void apply(Iterable<StockMove> moves, {List? products}) {
    final List list = products ?? Products.products;
    netByProduct(moves, products: list).forEach((idx, delta) {
      final Map<String, dynamic> updated = Map<String, dynamic>.from(
        list[idx] as Map,
      );
      final int current = ProductPricingHelper.toInt(updated['stock'], 0);
      final int next = current + delta;
      updated['stock'] = next < 0 ? 0 : next;
      list[idx] = updated;
    });
  }

  /// Moves that put every product line in [items] back on the shelf,
  /// including the free items each line earned ("buy X get Y free").
  static List<StockMove> restoreMoves(List items, {bool includeFree = true}) =>
      [
        for (final raw in items)
          if (raw is Map && !ProductPricingHelper.isDiscountRow(raw)) ...[
            StockMove(raw, ProductPricingHelper.safeQuantity(raw)),
            if (includeFree)
              ...freeItemMoves(raw, ProductPricingHelper.safeQuantity(raw), 1),
          ],
      ];

  /// Moves that take every product line in [items] off the shelf,
  /// including the free items each line gives away.
  static List<StockMove> deductMoves(List items, {bool includeFree = true}) => [
    for (final raw in items)
      if (raw is Map && !ProductPricingHelper.isDiscountRow(raw)) ...[
        StockMove(raw, -ProductPricingHelper.safeQuantity(raw)),
        if (includeFree)
          ...freeItemMoves(raw, ProductPricingHelper.safeQuantity(raw), -1),
      ],
  ];

  static bool _isFreeType(Map item) {
    final String t = (item['discountType']?.toString() ?? '')
        .toLowerCase()
        .trim();
    return t == 'free item' || t == 'free';
  }

  /// How many free units [line] gives when [quantity] units are bought:
  /// one free set per `freeCount` bought, `freeProductQty` units per set.
  static int freeUnits(Map line, int quantity) {
    if (!_isFreeType(line)) return 0;
    // A members-only free item needs a card of the product's minimum tier.
    if (!Membership.discountUnlocked(line)) return 0;
    final int every = ProductPricingHelper.toInt(line['freeCount']);
    final String freeName = line['freeProductName']?.toString().trim() ?? '';
    if (every <= 0 || freeName.isEmpty || quantity <= 0) return 0;
    final int perSet = ProductPricingHelper.toInt(line['freeProductQty'], 1);
    return (quantity ~/ every) * (perSet < 1 ? 1 : perSet);
  }

  /// Stock move for the free product of [line]: [sign] −1 when it leaves the
  /// shelf, +1 when it comes back. Empty when the line has no free offer.
  static List<StockMove> freeItemMoves(Map line, int quantity, int sign) {
    final int units = freeUnits(line, quantity);
    if (units <= 0) return const [];
    final String freeName = line['freeProductName'].toString().trim();
    return [
      StockMove({'name': freeName}, sign * units),
    ];
  }

  /// Free units to put back when a line goes from [before] to [after] units
  /// (partial refund or replacement): the difference in free items earned.
  static List<StockMove> freeItemDelta(Map line, int before, int after) {
    final int diff = freeUnits(line, before) - freeUnits(line, after);
    if (diff == 0) return const [];
    final String freeName = line['freeProductName'].toString().trim();
    return [
      StockMove({'name': freeName}, diff),
    ];
  }
}
