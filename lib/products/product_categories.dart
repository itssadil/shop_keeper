import 'package:flutter/foundation.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/json_codec.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/utils/lists.dart';

/// Product categories: the store's list and each product's own (zero, one
/// or more, under [key]). Products saved before categories existed simply
/// have none.
///
/// The list is kept as one record per category in [records], saved on
/// this device with the store's data and synced to the store database
/// (`users/{uid}/productCategories/{id}`) like products: each category
/// merges on its own and a deleted one leaves a marker, so two devices
/// never overwrite each other's list. The id comes from the name, so the
/// same category made on two devices is one record.
class ProductCategories {
  ProductCategories._();

  /// A product's categories (a list of names).
  static const String key = 'categories';

  /// A category record's id (also its store database document id).
  static const String idKey = 'categoryId';

  /// The longest category name.
  static const int maxLength = 40;

  /// One map per category: [idKey], `name`, `createdAt`.
  static final List records = [];

  /// Bumped when the list changes here (the cloud bumps
  /// AppData.remoteChanges).
  static final ValueNotifier<int> changed = ValueNotifier<int>(0);

  /// The document id for [name].
  static String idFor(String name) =>
      'c_${Uri.encodeComponent(name.trim().toLowerCase())}';

  static String _createdAt(Map r) => r['createdAt']?.toString() ?? '';

  /// The store's categories, oldest first. Also any category a product
  /// already has whose record hasn't arrived yet, so a product's category
  /// always shows.
  static List<String> get all {
    final List<Map> sorted =
        [
          for (final dynamic r in records)
            if (r is Map) r,
        ]..sort((a, b) {
          final int byDate = _createdAt(a).compareTo(_createdAt(b));
          return byDate != 0
              ? byDate
              : (a['name']?.toString() ?? '').toLowerCase().compareTo(
                  (b['name']?.toString() ?? '').toLowerCase(),
                );
        });
    final List<String> out = [];
    void add(String name) {
      if (name.trim().isNotEmpty && !_containsName(out, name)) {
        out.add(name.trim());
      }
    }

    for (final Map r in sorted) {
      add(r['name']?.toString() ?? '');
    }
    for (final dynamic p in Products.products) {
      of(p).forEach(add);
    }
    return out;
  }

  /// The records as saved on this device.
  static String encode() => AppJson.encode([
    for (final dynamic r in records)
      if (r is Map)
        {
          idKey: r[idKey],
          'name': r['name'],
          'createdAt': r['createdAt'],
          if (r['updatedAt'] != null) 'updatedAt': r['updatedAt'],
        },
  ]);

  /// Loads the records saved on this device (none: an empty list).
  static void load(String? encoded) {
    records.clear();
    if (encoded != null && encoded.isNotEmpty) {
      try {
        final dynamic list = AppJson.decode(encoded);
        if (list is List) {
          for (final dynamic r in list) {
            if (r is Map && (r['name']?.toString().trim() ?? '').isNotEmpty) {
              records.add(Map<String, dynamic>.from(r));
            }
          }
        }
      } catch (_) {
        // A damaged copy: the store database has the list.
      }
    }
    changed.value++;
  }

  /// Categories from before they were synced on their own (kept in the
  /// store profile): added as records once. True when any was added.
  static bool adoptLegacy(List<String> names) {
    bool added = false;
    int n = 0;
    for (final String name in names) {
      if (name.trim().isEmpty || _record(name) != null) continue;
      records.add(_newRecord(name, DateTime(2000).add(Duration(seconds: n++))));
      added = true;
    }
    if (added) changed.value++;
    return added;
  }

  static Map<String, dynamic> _newRecord(String name, DateTime createdAt) => {
    idKey: idFor(name),
    'name': name.trim(),
    'createdAt': createdAt.toIso8601String(),
  };

  static Map? _record(String name) {
    for (final dynamic r in records) {
      if (r is Map && _same(r['name']?.toString() ?? '', name)) return r;
    }
    return null;
  }

  /// A change made here: saved on this device, then uploaded.
  static void _saved() {
    changed.value++;
    AppData.instance.saveSoon();
  }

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
    // Only real records: a name only on products gets its record here.
    final bool taken = records.any((r) {
      final String c = r is Map ? (r['name']?.toString() ?? '') : '';
      return c.toLowerCase() == clean.toLowerCase() &&
          c.toLowerCase() != renaming?.toLowerCase();
    });
    return taken ? '"$clean" already exists.' : null;
  }

  /// Adds a category to the store's list. Returns a problem, or null.
  static Future<String?> add(String name) async {
    final String? problem = problemWith(name);
    if (problem != null) return problem;
    records.add(_newRecord(name, DateTime.now()));
    _saved();
    return null;
  }

  /// Renames a category here and on every product in it.
  static Future<String?> rename(String from, String to) async {
    final String? problem = problemWith(to, renaming: from);
    if (problem != null) return problem;
    final String clean = to.trim();
    final Map? old = _record(from);
    final DateTime createdAt =
        DateTime.tryParse(old == null ? '' : _createdAt(old)) ?? DateTime.now();
    records.removeWhere(
      (r) => r is Map && _same(r['name']?.toString() ?? '', from),
    );
    records.add(_newRecord(clean, createdAt));
    _updateProducts(
      (cats) => [for (final String c in cats) _same(c, from) ? clean : c],
    );
    _saved();
    return null;
  }

  /// Deletes a category; its products stay, just without it.
  static Future<void> delete(String name) async {
    records.removeWhere(
      (r) => r is Map && _same(r['name']?.toString() ?? '', name),
    );
    _updateProducts(
      (cats) => [
        for (final String c in cats)
          if (!_same(c, name)) c,
      ],
    );
    _saved();
  }

  /// Puts exactly the products in [chosen] (by identity) in [category].
  static void assign(String category, Set<Map> chosen) {
    if (_record(category) == null) {
      records.add(_newRecord(category, DateTime.now()));
    }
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
    _saved();
  }

  static bool _same(String a, String b) => a.toLowerCase() == b.toLowerCase();

  static bool _containsName(List<String> list, String name) =>
      list.any((c) => _same(c, name));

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
