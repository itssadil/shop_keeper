import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/reports/sales_reports.dart';
import 'package:shopkeeper/utils/lists.dart';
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

/// What is left of the takings over one period: the Reports screen's revenue
/// and gross profit for it, and the expenses dated in it.
class ExpenseResult {
  ExpenseResult(SalesReport sales, Iterable<CashEntry> expenses)
    : revenue = _money(sales.revenue),
      grossProfit = _money(sales.profit),
      expenses = Expenses.total(expenses),
      stockPurchases = Expenses.total(
        expenses.where(
          (e) => CashBook.expenseCategory(e.category) == CashBook.stockPurchase,
        ),
      );

  /// Sales, refunds and cost come from [SalesReport], expenses from the cash
  /// book; both for exactly [from] to [to].
  factory ExpenseResult.between(DateTime from, DateTime to) => ExpenseResult(
    SalesReport.build(sales: History.historyNotifier.value, from: from, to: to),
    Expenses.between(from, to),
  );

  final double revenue;

  /// Revenue ex tax − cost of the units sold, before expenses.
  final double grossProfit;

  /// Every expense, stock purchases included.
  final double expenses;

  /// The part of [expenses] spent on stock ([CashBook.stockPurchase]).
  final double stockPurchases;

  /// Gross profit less the expenses other than [stockPurchases]. Below 0
  /// when those were more than the gross profit.
  double get grossAfterExpenses =>
      _money(grossProfit - (expenses - stockPurchases));

  static double _money(double v) =>
      v.isFinite ? ProductPricingHelper.roundMoney(v) : 0;
}

/// Which expenses the report shows.
enum ExpensePeriod {
  all('All'),
  today('Today'),
  month('This month'),
  lastMonth('Last month');

  const ExpensePeriod(this.label);
  final String label;

  /// The first and last moment of the period around [now].
  ({DateTime from, DateTime to}) window(DateTime now) {
    const Duration tick = Duration(microseconds: 1);
    return switch (this) {
      all => (from: DateTime(1), to: DateTime(9999)),
      today => (
        from: DateTime(now.year, now.month, now.day),
        to: DateTime(now.year, now.month, now.day + 1).subtract(tick),
      ),
      month => (
        from: DateTime(now.year, now.month),
        to: DateTime(now.year, now.month + 1).subtract(tick),
      ),
      lastMonth => (
        from: DateTime(now.year, now.month - 1),
        to: DateTime(now.year, now.month).subtract(tick),
      ),
    };
  }
}
