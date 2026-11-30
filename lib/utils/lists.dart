import 'package:flutter/foundation.dart';

class Cart {
  static final List cart = [];

  /// The store's default discount was already offered for this cart (so a
  /// cashier who clears it doesn't get it back on the next item).
  static bool defaultDiscountApplied = false;
}

class PaymentMethods {
  static final List<String> methods = [
    'Cash',
    'bKash',
    'Card',
    'Bank Transfer',
  ];
}

class History {
  static final ValueNotifier<List> historyNotifier =
  ValueNotifier<List>([]);

  static List get history => historyNotifier.value;
}

class Products {
  static final List products = [
    {
      'type': 'product',
      'name': 'Wireless Headphones',
      'barcode': '8901000000011',
      'ogPrice': 99.85,
      'price': 120.0,
      'discountType': 'percentage',
      'discountValue': 15,
      'freeCount': 0,
      'freeProductName': '',
      'freeProductPrice': 0.0,
      'freeProductQty': 0,
      'stock': 5,
      'isSelected': false,
    },
    {
      'type': 'product',
      'name': 'LED TV',
      'barcode': '8901000000028',
      'ogPrice': 2240.55,
      'price': 2540.0,
      'discountType': 'amount',
      'discountValue': 0,
      'freeCount': 0,
      'freeProductName': '',
      'freeProductPrice': 0.0,
      'freeProductQty': 0,
      'stock': 10,
      'isSelected': false,
    },
    {
      'type': 'product',
      'name': 'Smart Watch',
      'barcode': '8901000000035',
      'ogPrice': 200.0,
      'price': 250.0,
      'discountType': 'amount',
      'discountValue': 30.0,
      'freeCount': 0,
      'freeProductName': '',
      'freeProductPrice': 0.0,
      'freeProductQty': 0,
      'stock': 1,
      'isSelected': false,
    },
    {
      'type': 'product',
      'name': 'Rice Cooker',
      'barcode': '8901000000042',
      'ogPrice': 95.99,
      'price': 120.0,
      'discountType': 'free item',
      'discountValue': 0,
      'freeCount': 2,
      'freeProductName': 'CeraVe Cream 250g',
      'freeProductPrice': 80.0,
      'freeProductQty': 1,
      'stock': 5,
      'isSelected': false,
    },
    {
      'type': 'product',
      'name': 'Running Shoes',
      'barcode': '8901000000059',
      'ogPrice': 65.0,
      'price': 80.0,
      'discountType': 'percentage',
      'discountValue': 0,
      'freeCount': 0,
      'freeProductName': '',
      'freeProductPrice': 0.0,
      'freeProductQty': 0,
      'stock': 5,
      'isSelected': false,
    },
    {
      'type': 'product',
      'name': 'Backpack',
      'barcode': '8901000000066',
      'ogPrice': 30.0,
      'price': 45.0,
      'discountType': 'amount',
      'discountValue': 10.0,
      'freeCount': 0,
      'freeProductName': '',
      'freeProductPrice': 0.0,
      'freeProductQty': 0,
      'stock': 0,
      'isSelected': false,
    },
  ];
}

class Discounts {
  static const String additionalDiscountBarcode = 'additional_discount';

  static final List discounts = [
  {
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
  },
  {
  'type': 'discount',
  'name': 'Discount 20',
  'barcode': 'discount20',
  'minSpend': 50.0,
  'discountType': 'amount',
  'discountValue': 20.0,
  'quantity': 1,
  'isSelected': false,
  'isActive': true,
  'expiryType': 'manual',
  'expiryDate': null,
  'remainingUses': 10,
  },
  {
  'type': 'discount',
  'name': 'Discount 20%',
  'barcode': 'save20',
  'minSpend': 100.0,
  'discountType': 'percentages',
  'discountValue': 20.0,
  'quantity': 1,
  'isSelected': false,
  'isActive': true,
  'expiryType': 'manual',
  'expiryDate': null,
  'remainingUses': 10,
  },
  ];
}