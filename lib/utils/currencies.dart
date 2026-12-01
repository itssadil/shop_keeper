class Currencies {
  static final List currencies = [
    {'symbol': '৳', 'code': 'BDT', 'isSelected': false},
    {'symbol': '\$', 'code': 'USD', 'isSelected': false},
    {'symbol': '£', 'code': 'GBP', 'isSelected': true},
    {'symbol': '€', 'code': 'EUR', 'isSelected': false},
  ];

  static String get selectedSymbol {
    for (final item in currencies) {
      if (item['isSelected'] == true) {
        final String symbol = item['symbol']?.toString() ?? '';
        if (symbol.isNotEmpty) return symbol;
      }
    }
    return '£';
  }

  /// Marks the currency with [code] as selected. Unknown codes are ignored.
  static void selectByCode(String code) {
    final String target = code.trim().toUpperCase();
    if (!currencies.any((c) => c['code'] == target)) return;
    for (final item in currencies) {
      item['isSelected'] = item['code'] == target;
    }
  }

  static String get selectedCode {
    for (final item in currencies) {
      if (item['isSelected'] == true) {
        final String code = item['code']?.toString() ?? '';
        if (code.isNotEmpty) return code;
      }
    }
    return 'GBP';
  }
}
