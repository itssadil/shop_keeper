import 'package:flutter/foundation.dart';

/// The open sale on this till.
class Cart {
  static final List cart = [];

  /// The store's default discount was already offered for this cart (so a
  /// cashier who clears it doesn't get it back on the next item).
  static bool defaultDiscountApplied = false;
}

/// Payment methods offered at checkout. They are app settings kept with the
/// Shopkeeper account; [defaults] apply until an account is loaded.
class PaymentMethods {
  static const List<String> defaults = ['Cash', 'bKash', 'Card', 'Bank Transfer'];

  static final List<String> methods = List.of(defaults);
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
