import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// The shop's expenses: every expense in the cash book of every till,
/// whether paid from a drawer or not, without the ones taken back.
abstract final class Expenses {
  /// Newest first.
  static List<CashEntry> of([List<CashEntry>? entries]) {
    final List<CashEntry> all = entries ?? CashBook.instance.entries.value;
    final Set<String> removed = {
      for (final CashEntry e in all)
        if (e.removes.isNotEmpty) e.removes,
    };
    return [
      for (final CashEntry e in all)
        if (e.type == CashEntryType.expense && !removed.contains(e.id)) e,
    ]..sort((a, b) => b.at.compareTo(a.at));
  }

  /// The expenses dated [from] to [to], both included.
  static List<CashEntry> between(DateTime from, DateTime to) => [
    for (final CashEntry e in of())
      if (!e.at.isBefore(from) && !e.at.isAfter(to)) e,
  ];

  /// Anything that isn't a real amount counts as 0.
  static double total(Iterable<CashEntry> expenses) =>
      ProductPricingHelper.roundMoney(
        expenses.fold(0.0, (t, e) => t + (e.amount.isFinite ? e.amount : 0)),
      );

  /// Total per category, the largest first.
  static List<(String category, double total)> byCategory(
    Iterable<CashEntry> expenses,
  ) {
    final Map<String, List<CashEntry>> groups = {};
    for (final CashEntry e in expenses) {
      (groups[CashBook.expenseCategory(e.category)] ??= []).add(e);
    }
    return [for (final g in groups.entries) (g.key, total(g.value))]
      ..sort((a, b) => b.$2.compareTo(a.$2));
  }
}

/// Which expenses the report shows.
enum ExpensePeriod {
  all('All'),
  today('Today'),
  month('This month'),
  lastMonth('Last month');

  const ExpensePeriod(this.label);
  final String label;

  bool contains(DateTime at, DateTime now) => switch (this) {
    all => true,
    today => at.year == now.year && at.month == now.month && at.day == now.day,
    month => at.year == now.year && at.month == now.month,
    lastMonth =>
      !at.isBefore(DateTime(now.year, now.month - 1)) &&
          at.isBefore(DateTime(now.year, now.month)),
  };
}
