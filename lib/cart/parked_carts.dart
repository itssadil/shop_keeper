import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// A sale put on hold ("parked") so the till can serve the next customer.
///
/// Parking never touches stock: stock is only taken when the sale is
/// completed at checkout, which checks it again then.
@immutable
class ParkedCart {
  const ParkedCart({
    required this.id,
    required this.parkedAt,
    required this.items,
    this.defaultDiscountApplied = false,
    this.member,
    this.note = '',
  });

  final String id;
  final DateTime parkedAt;
  final List<Map<String, dynamic>> items;
  final bool defaultDiscountApplied;

  /// The verified member of the sale (a copy), or null.
  final Map<String, dynamic>? member;
  final String note;

  /// Products (not discount rows) still selected in the cart.
  int get itemCount => items
      .where(
        (l) =>
            l['isSelected'] == true && !ProductPricingHelper.isDiscountRow(l),
      )
      .fold(0, (n, l) => n + ProductPricingHelper.safeQuantity(l));

  double get total =>
      ProductPricingHelper.computeCartTotals(items)['grandTotal'] ?? 0.0;

  String get memberName => member?['name']?.toString() ?? '';

  Map<String, dynamic> toJson() => {
    'id': id,
    'parkedAt': parkedAt.toIso8601String(),
    'items': items,
    'defaultDiscountApplied': defaultDiscountApplied,
    'member': ?member,
    if (note.isNotEmpty) 'note': note,
  };

  static ParkedCart? fromJson(dynamic json) {
    if (json is! Map) return null;
    final String id = json['id']?.toString() ?? '';
    final DateTime? at = DateTime.tryParse(json['parkedAt']?.toString() ?? '');
    final dynamic items = json['items'];
    if (id.isEmpty || at == null || items is! List) return null;
    final dynamic member = json['member'];
    return ParkedCart(
      id: id,
      parkedAt: at,
      items: [
        for (final dynamic l in items)
          if (l is Map) Map<String, dynamic>.from(l),
      ],
      defaultDiscountApplied: json['defaultDiscountApplied'] == true,
      member: member is Map ? Map<String, dynamic>.from(member) : null,
      note: json['note']?.toString() ?? '',
    );
  }
}

/// The parked sales of this till, oldest first.
class ParkedCarts {
  ParkedCarts._();

  /// At most this many sales can wait at once.
  static const int maxParked = 10;

  static final ValueNotifier<List<ParkedCart>> parked = ValueNotifier(const []);

  /// Called after every change (AppData saves the cart then).
  static VoidCallback? onChanged;

  static int get count => parked.value.length;

  static bool get isFull => count >= maxParked;

  static List<Map<String, dynamic>> _copy(List lines) => [
    for (final dynamic l in lines)
      if (l is Map)
        Map<String, dynamic>.from(jsonDecode(jsonEncode(l, toEncodable: _enc))),
  ];

  static Object? _enc(dynamic v) => v is DateTime ? v.toIso8601String() : '$v';

  static String _newId(DateTime at) {
    final Random rng = Random.secure();
    return 'park${at.millisecondsSinceEpoch}${rng.nextInt(1 << 20)}';
  }

  /// True when the current cart has something worth parking.
  static bool get canPark =>
      Cart.cart.any((l) => l is Map && l['isSelected'] == true);

  /// Parks the current cart (items, discounts, member, note) and empties it
  /// for the next customer. Null when the cart is empty or [maxParked]
  /// sales are already waiting.
  static ParkedCart? park({String note = '', DateTime? now}) {
    if (!canPark || isFull) return null;
    final DateTime at = now ?? DateTime.now();
    final Map<String, dynamic>? member = Cart.member;
    final ParkedCart cart = ParkedCart(
      id: _newId(at),
      parkedAt: at,
      items: _copy(Cart.cart),
      defaultDiscountApplied: Cart.defaultDiscountApplied,
      member: member == null ? null : Map<String, dynamic>.from(member),
      note: note.trim(),
    );
    parked.value = [...parked.value, cart];
    _clearCurrent();
    onChanged?.call();
    return cart;
  }

  static void _clearCurrent() {
    Cart.cart.clear();
    Cart.member = null;
    Cart.defaultDiscountApplied = false;
    for (final List list in [Products.products, Discounts.discounts]) {
      for (final dynamic item in list) {
        if (item is Map) item['isSelected'] = false;
      }
    }
  }

  /// Brings parked sale [id] back into the cart. A sale already in the cart
  /// is parked first, so nothing is lost. Lines get today's stock count
  /// (checkout checks it); the member is looked up again so an upgraded,
  /// expired or deleted card gives the right discounts. Returns the
  /// resumed cart, or null when [id] is unknown or the current sale could
  /// not be parked.
  static ParkedCart? resume(String id) {
    final ParkedCart? cart = parked.value.where((c) => c.id == id).firstOrNull;
    if (cart == null) return null;
    if (canPark) {
      // Swap: the sale on the till waits in the resumed one's place.
      parked.value = parked.value.where((c) => c.id != id).toList();
      if (park() == null) {
        parked.value = [...parked.value, cart];
        return null;
      }
    } else {
      parked.value = parked.value.where((c) => c.id != id).toList();
    }
    _clearCurrent();
    for (final Map<String, dynamic> line in _copy(cart.items)) {
      final String code = line['barcode']?.toString() ?? '';
      if (code.isNotEmpty && line['type'] != 'discount') {
        final dynamic product = Products.products.firstWhere(
          (p) => p is Map && p['barcode']?.toString() == code,
          orElse: () => null,
        );
        if (product is Map && product.containsKey('stock')) {
          line['stock'] = product['stock'];
        }
      }
      Cart.cart.add(line);
    }
    Cart.defaultDiscountApplied = cart.defaultDiscountApplied;
    final Map<String, dynamic>? saved = cart.member;
    if (saved != null) {
      final String memberId = saved[Membership.idKey]?.toString() ?? '';
      // Members on the books are current; a deleted member is dropped.
      Cart.member = memberId.isEmpty ? saved : Membership.findById(memberId);
    }
    onChanged?.call();
    return cart;
  }

  /// Deletes parked sale [id] (nothing else changes: no stock was taken).
  static bool remove(String id) {
    final int before = count;
    parked.value = parked.value.where((c) => c.id != id).toList();
    final bool removed = count != before;
    if (removed) onChanged?.call();
    return removed;
  }

  // Persistence (with the saved cart, see AppData).

  static List<Map<String, dynamic>> toJsonList() => [
    for (final ParkedCart c in parked.value) c.toJson(),
  ];

  static void load(dynamic list) {
    parked.value = [
      if (list is List)
        for (final dynamic raw in list) ?ParkedCart.fromJson(raw),
    ];
  }
}
