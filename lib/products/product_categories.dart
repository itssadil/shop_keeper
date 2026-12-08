import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/utils/lists.dart';

/// Product categories: the store's list (in the store profile, shared by
/// every device) and each product's own (zero, one or more, under
/// [key]). Products saved before categories existed simply have none.
class ProductCategories {
  ProductCategories._();

  /// A product's categories (a list of names).
  static const String key = 'categories';

  /// The longest category name.
  static const int maxLength = 40;

  /// The store's categories, in the owner's order.
  static List<String> get all => StoreProfileState.current.productCategories;

  /// [product]'s categories (none for older products). Also reads a single
  /// `category` string, in case one was saved that way.
  static List<String> of(dynamic product) {
    if (product is! Map) return const [];
    final dynamic raw = product[key];
    final List<String> out = [];
    void add(dynamic v) {
      final String name = v?.toString().trim() ?? '';
      if (name.isNotEmpty && !_containsName(out, name)) out.add(name);
    }

    if (raw is List) {
      raw.forEach(add);
    } else if (raw is String) {
      add(raw);
    }
    if (product['category'] is String) add(product['category']);
    return out;
  }

  /// Sets [product]'s categories; none removes the field.
  static void set(Map product, Iterable<String> categories) {
    final List<String> clean = [];
    for (final String c in categories) {
      final String name = c.trim();
      if (name.isNotEmpty && !_containsName(clean, name)) clean.add(name);
    }
    if (clean.isEmpty) {
      product.remove(key);
    } else {
      product[key] = clean;
    }
  }

  /// [product] is in [category] (null: "All", every product).
  static bool matches(dynamic product, String? category) =>
      category == null || _containsName(of(product), category);

  /// How many products are in [category].
  static int countOf(String category) =>
      Products.products.where((p) => matches(p, category)).length;

  /// Why [name] can't be a new category (or the new name of [renaming]),
  /// or null when it can.
  static String? problemWith(String name, {String? renaming}) {
    final String clean = name.trim();
    if (clean.isEmpty) return 'Enter a category name.';
    if (clean.length > maxLength) {
      return 'Keep it to $maxLength characters.';
    }
    if (clean.toLowerCase() == 'all') return '"All" is already shown.';
    final bool taken = all.any(
      (c) =>
          c.toLowerCase() == clean.toLowerCase() &&
          c.toLowerCase() != renaming?.toLowerCase(),
    );
    return taken ? '"$clean" already exists.' : null;
  }

  /// Adds a category to the store's list. Returns a problem, or null.
  static Future<String?> add(String name) async {
    final String? problem = problemWith(name);
    if (problem != null) return problem;
    await _saveList([...all, name.trim()]);
    return null;
  }

  /// Renames a category here and on every product in it.
  static Future<String?> rename(String from, String to) async {
    final String? problem = problemWith(to, renaming: from);
    if (problem != null) return problem;
    final String clean = to.trim();
    await _saveList([for (final String c in all) _same(c, from) ? clean : c]);
    _updateProducts(
      (cats) => [for (final String c in cats) _same(c, from) ? clean : c],
    );
    return null;
  }

  /// Deletes a category; its products stay, just without it.
  static Future<void> delete(String name) async {
    await _saveList([
      for (final String c in all)
        if (!_same(c, name)) c,
    ]);
    _updateProducts(
      (cats) => [
        for (final String c in cats)
          if (!_same(c, name)) c,
      ],
    );
  }

  /// Puts exactly the products in [chosen] (by identity) in [category].
  static void assign(String category, Set<Map> chosen) {
    for (int i = 0; i < Products.products.length; i++) {
      final dynamic p = Products.products[i];
      if (p is! Map) continue;
      final List<String> cats = of(p);
      final bool inIt = _containsName(cats, category);
      final bool want = chosen.contains(p);
      if (inIt == want) continue;
      final Map<String, dynamic> copy = Map<String, dynamic>.from(p);
      set(
        copy,
        want
            ? [...cats, category]
            : [
                for (final String c in cats)
                  if (!_same(c, category)) c,
              ],
      );
      TillStamp.stampProduct(copy);
      Products.products[i] = copy;
    }
    AppData.instance.saveSoon();
  }

  static bool _same(String a, String b) => a.toLowerCase() == b.toLowerCase();

  static bool _containsName(List<String> list, String name) =>
      list.any((c) => _same(c, name));

  static Future<void> _saveList(List<String> list) =>
      AppData.instance.saveStoreProfile(
        StoreProfileState.current.copyWith(productCategories: list),
      );

  static void _updateProducts(List<String> Function(List<String>) change) {
    bool changed = false;
    for (int i = 0; i < Products.products.length; i++) {
      final dynamic p = Products.products[i];
      if (p is! Map) continue;
      final List<String> before = of(p);
      if (before.isEmpty) continue;
      final List<String> after = change(before);
      if (after.join('\n') == before.join('\n')) continue;
      final Map<String, dynamic> copy = Map<String, dynamic>.from(p);
      copy.remove('category');
      set(copy, after);
      TillStamp.stampProduct(copy);
      Products.products[i] = copy;
      changed = true;
    }
    if (changed) AppData.instance.saveSoon();
  }
}
