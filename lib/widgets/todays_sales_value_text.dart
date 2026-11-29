import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

class TodaysSalesValueText extends StatelessWidget {
  final TextStyle? style;
  final DateTime? targetDate;

  const TodaysSalesValueText({
    super.key,
    this.style,
    this.targetDate,
  });

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  double _calculateSalesForDate(List sales, DateTime day) {
    double total = 0.0;
    for (final sale in sales) {
      if (sale is! Map) continue;
      final DateTime? completedAt = sale['completedAt'] as DateTime?;
      if (completedAt != null && _isSameDay(completedAt, day)) {
        total += (sale['grandTotal'] as num?)?.toDouble() ?? 0.0;
      }
    }
    return total;
  }

  @override
  Widget build(BuildContext context) {
    final String currency = Currencies.selectedSymbol;
    final DateTime day = targetDate ?? DateTime.now();

    return ValueListenableBuilder<List>(
      valueListenable: History.historyNotifier,
      builder: (context, sales, _) {
        final double total = _calculateSalesForDate(sales, day);
        return Text(
          '$currency${total.toStringAsFixed(2)}',
          style: style,
        );
      },
    );
  }
}