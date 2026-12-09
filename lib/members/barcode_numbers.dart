import 'dart:math';

import 'package:shopkeeper/utils/lists.dart';

/// Barcode numbers used across the store:
///
/// - new products (barcode left blank): `P-` + yyMMddHHmmss + 2 random
///   digits (e.g. `P-26120914053207`); typed barcodes are kept as they are;
/// - discounts: `d-` + 12 digits (e.g. `d-672903877892`);
/// - membership cards: `m-` + 12 digits (e.g. `m-027828398290`).
///
/// A new number is never one already used by a product, a discount or a
/// membership card (case-insensitive); a clash just draws another number.
class BarcodeNumbers {
  BarcodeNumbers._();

  static const String discountPrefix = 'd-';
  static const String memberPrefix = 'm-';
  static const String productPrefix = 'P-';
  static const int digits = 12;

  /// Random source (replaceable in tests).
  static Random random = Random.secure();

  /// Clock for new product codes (replaceable in tests).
  static DateTime Function() clock = DateTime.now;

  static String _normalise(String code) => code.trim().toLowerCase();

  static bool isDiscountCode(String code) =>
      _normalise(code).startsWith(discountPrefix);

  static bool isMemberCode(String code) =>
      _normalise(code).startsWith(memberPrefix);

  /// Every barcode in use by products, discounts and membership cards.
  static Set<String> usedCodes() => {
    for (final List list in [
      Products.products,
      Discounts.discounts,
      Members.members,
    ])
      for (final dynamic row in list)
        if (row is Map && _normalise(row['barcode']?.toString() ?? '') != '')
          _normalise(row['barcode'].toString()),
  };

  /// True when [code] is used by a product, discount or membership card.
  static bool isTaken(String code, {Set<String>? used}) =>
      (used ?? usedCodes()).contains(_normalise(code));

  static String _randomDigits() =>
      List<String>.generate(digits, (_) => '${random.nextInt(10)}').join();

  /// A new unused barcode: [prefix] + 12 random digits.
  static String generate(String prefix, {Set<String>? used}) {
    final Set<String> taken = used ?? usedCodes();
    while (true) {
      final String code = '$prefix${_randomDigits()}';
      if (!taken.contains(_normalise(code))) return code;
    }
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  /// `yyMMddHHmmss` for [t].
  static String productStamp(DateTime t) =>
      '${_two(t.year % 100)}${_two(t.month)}${_two(t.day)}'
      '${_two(t.hour)}${_two(t.minute)}${_two(t.second)}';

  /// A new product barcode: `P-` + yyMMddHHmmss + 2 random digits (00–99),
  /// never one in use. A clash draws again; after 100 clashes in one
  /// second it moves on to the next second, so it always finishes.
  static String newProductCode({DateTime? at, Set<String>? used}) {
    final Set<String> taken = used ?? usedCodes();
    final DateTime start = at ?? clock();
    for (int attempt = 0; ; attempt++) {
      final DateTime t = start.add(Duration(seconds: attempt ~/ 100));
      final String code =
          '$productPrefix${productStamp(t)}${_two(random.nextInt(100))}';
      if (!taken.contains(_normalise(code))) return code;
    }
  }

  static String newDiscountCode() => generate(discountPrefix);
  static String newMemberCode() => generate(memberPrefix);

  /// Why [code] can't be a product's barcode, or null when it can.
  static String? productCodeProblem(String code) {
    if (isDiscountCode(code)) {
      return 'Barcodes starting with "d-" are for discounts.';
    }
    if (isMemberCode(code)) {
      return 'Barcodes starting with "m-" are for membership cards.';
    }
    return null;
  }

  /// Why [code] can't be a new discount's barcode, or null when it can.
  static String? discountCodeProblem(String code) {
    if (!isDiscountCode(code) || _normalise(code).length <= 2) {
      return 'Discount barcodes start with "d-" (e.g. d-672903877892). '
          'Leave it empty to get one automatically.';
    }
    if (isTaken(code)) return 'Barcode "${code.trim()}" is already in use.';
    return null;
  }
}
