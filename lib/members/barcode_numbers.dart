import 'dart:math';

import 'package:shopkeeper/utils/lists.dart';

/// Barcode numbers used across the store:
///
/// - products and receipts: plain numbers, no prefix;
/// - discounts: `d-` + 12 digits (e.g. `d-672903877892`);
/// - membership cards: `m-` + 12 digits (e.g. `m-027828398290`).
///
/// A new number is never one already used by a product, a discount or a
/// membership card (case-insensitive); a clash just draws another number.
class BarcodeNumbers {
  BarcodeNumbers._();

  static const String discountPrefix = 'd-';
  static const String memberPrefix = 'm-';
  static const int digits = 12;

  /// Random source (replaceable in tests).
  static Random random = Random.secure();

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

  /// A new unused barcode with [prefix] ('' for products).
  static String generate(String prefix, {Set<String>? used}) {
    final Set<String> taken = used ?? usedCodes();
    while (true) {
      final String code = '$prefix${_randomDigits()}';
      if (!taken.contains(_normalise(code))) return code;
    }
  }

  static String newProductCode() => generate('');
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
