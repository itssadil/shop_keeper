import 'package:flutter/foundation.dart';

/// The open sale on this till.
class Cart {
  static final List cart = [];

  /// The store's default discount was already offered for this cart (so a
  /// cashier who clears it doesn't get it back on the next item).
  static bool defaultDiscountApplied = false;

  /// The member whose card was verified for this sale (by a confirmation
  /// code), or null. Unlocks members-only product discounts.
  static Map<String, dynamic>? member;
}

/// Sales of the loaded store, newest first.
class History {
  static final ValueNotifier<List> historyNotifier = ValueNotifier<List>([]);
}

/// Products of the loaded store.
class Products {
  static final List products = [];
}

/// Discounts of the loaded store.
class Discounts {
  static const String additionalDiscountBarcode = 'additional_discount';

  /// The "Additional Discount" row every store has: the cashier types an
  /// amount for a one-off discount at checkout.
  static Map<String, dynamic> additionalDiscountRow() => {
    'type': 'discount',
    'name': 'Additional Discount',
    'barcode': additionalDiscountBarcode,
    'minSpend': 0.0,
    'discountType': 'amount',
    'discountValue': 0.0,
    'quantity': 1,
    'isSelected': false,
    'isActive': true,
    'expiryType': 'manual', // 'manual' | 'calendar' | 'limited'
    'expiryDate': null,
    'remainingUses': 0,
  };

  static final List discounts = [];
}

/// Membership cards of the loaded store (`m-…` card barcodes).
class Members {
  static final List members = [];
}
