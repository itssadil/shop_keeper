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