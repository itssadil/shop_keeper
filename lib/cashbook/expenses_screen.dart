import 'package:flutter/material.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/cashbook/expense_form.dart';
import 'package:shopkeeper/cashbook/expenses.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/stock/stock_value.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/lists.dart';

/// Products screen: the total of every recorded expense. Opens the report.
class ExpensesButton extends StatelessWidget {
  const ExpensesButton({super.key, this.onTap});
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return ValueListenableBuilder<List<CashEntry>>(
      valueListenable: CashBook.instance.entries,
      builder: (context, entries, _) => Semantics(
        button: true,
        child: SurfaceCard(
          key: const Key('products-expenses'),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          radius: 14,
          onTap: onTap,
          child: Row(
            children: [
              const IconBadge(Icons.payments_outlined, size: 36),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Expenses',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: ShrinkingAmount(
                  Expenses.total(Expenses.of(entries)),
                  textKey: const Key('products-expenses-total'),
                  size: 16,
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, size: 20, color: p.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// Money on the right, shrinking rather than overflowing.
class ShrinkingAmount extends StatelessWidget {
  const ShrinkingAmount(
    this.amount, {
    super.key,
    this.textKey,
    this.size = 14,
    this.color,
  });
  final double amount;
  final Key? textKey;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: Text(
        StockValue.money(amount),
        key: textKey,
        maxLines: 1,
        style: TextStyle(
          fontSize: size,
          fontWeight: FontWeight.w800,
          color: color ?? context.pal.textPrimary,
        ),
      ),
    ),
  );
}

/// Total revenue, total expenses and what is left of the gross profit after
/// them. Value keys: [keyPrefix] + `revenue`, `total` and `net`.
class ExpenseTotals extends StatelessWidget {
  const ExpenseTotals(this.result, {super.key, this.keyPrefix = 'expenses-'});
  final ExpenseResult result;
  final String keyPrefix;

  Widget _row(
    BuildContext context,
    String label,
    String key,
    double amount, {
    bool strong = false,
  }) {
    final p = context.pal;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: strong ? FontWeight.w700 : null,
                color: strong ? p.textPrimary : p.textMuted,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 4,
            child: ShrinkingAmount(
              amount,
              textKey: Key('$keyPrefix$key'),
              size: strong ? 18 : 16,
              color: strong && amount < 0 ? p.danger : null,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _row(context, 'Total revenue', 'revenue', result.revenue),
        _row(context, 'Total expenses', 'total', result.expenses),
        Divider(height: 12, color: p.border),
        _row(
          context,
          'Gross after expenses',
          'net',
          result.grossAfterExpenses,
          strong: true,
        ),
        const SizedBox(height: 4),
        Text(
          'Gross profit of ${StockValue.money(result.grossProfit)} less rent, '
          'bills, salaries and other recorded expenses.'
          '${result.stockPurchases > 0 ? ' Stock purchases of '
                    '${StockValue.money(result.stockPurchases)} are not taken '
                    'off: the cost of goods sold already is.' : ''}',
          key: Key('${keyPrefix}note'),
          style: TextStyle(fontSize: 12, color: p.textMuted),
        ),
      ],
    );
  }
}

/// The total per category of [expenses], the largest first, with a bar for
/// its share. Shown on the Expenses and the main Reports screen.
class ExpenseCategories extends StatelessWidget {
  const ExpenseCategories(this.expenses, {super.key});
  final List<CashEntry> expenses;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final double total = Expenses.total(expenses);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (String category, double amount) in Expenses.byCategory(
          expenses,
        ))
          Padding(
            key: Key('expenses-category-$category'),
            padding: const EdgeInsets.only(top: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        category,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.textPrimary, fontSize: 14),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: ShrinkingAmount(amount)),
                  ],
                ),
                const SizedBox(height: 4),
                LinearProgressIndicator(
                  value: total <= 0 ? 0 : (amount / total).clamp(0.0, 1.0),
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(3),
                  color: p.primary,
                  backgroundColor: p.border,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Every recorded expense, with the total per category. Expenses can be
/// added, changed and removed here.
class ExpensesScreen extends StatefulWidget {
  const ExpensesScreen({super.key, this.now = DateTime.now});
  final DateTime Function() now;

  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends State<ExpensesScreen> {
  ExpensePeriod _period = ExpensePeriod.all;

  Future<void> _remove(CashEntry e) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove this expense?'),
        content: Text(
          '${CashBook.expenseCategory(e.category)} · '
          '${StockValue.money(e.amount)} · ${ReceiptData.formatDate(e.at)}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('expense-remove-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    CashBook.instance.removeExpense(e.id);
    messenger.showSnackBar(const SnackBar(content: Text('Expense removed.')));
  }

  Widget _summary(ExpenseResult result, List<CashEntry> shown) => SurfaceCard(
    key: const Key('expenses-summary'),
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [ExpenseTotals(result), ExpenseCategories(shown)],
    ),
  );

  Widget _entry(CashEntry e) {
    final p = context.pal;
    return Padding(
      key: Key('expense-${e.id}'),
      padding: const EdgeInsets.only(bottom: 8),
      child: SurfaceCard(
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    CashBook.expenseCategory(e.category),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    ReceiptData.formatDate(e.at),
                    style: TextStyle(fontSize: 12, color: p.textMuted),
                  ),
                  if (e.note.isNotEmpty)
                    Text(
                      e.note,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                    ),
                  if (e.inDrawer)
                    Text(
                      'From the cash drawer'
                      '${e.deviceName.isEmpty ? '' : ' · ${e.deviceName}'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: p.textMuted),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(flex: 2, child: ShrinkingAmount(e.amount)),
            PopupMenuButton<String>(
              key: Key('expense-menu-${e.id}'),
              tooltip: 'Manage expense',
              onSelected: (v) => v == 'edit'
                  ? showExpenseDialog(context, existing: e, now: widget.now)
                  : _remove(e),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit')),
                PopupMenuItem(value: 'remove', child: Text('Remove')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Scaffold(
      appBar: AppBar(title: const Text('Expenses')),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('expenses-add'),
        onPressed: () => showExpenseDialog(context, now: widget.now),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add expense'),
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([
          CashBook.instance.entries,
          History.historyNotifier,
          StoreProfileState.notifier, // currency, 12hr / 24hr
        ]),
        builder: (context, _) {
          final w = _period.window(widget.now());
          final List<CashEntry> shown = Expenses.between(w.from, w.to);
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView.builder(
                key: const Key('expenses-list'),
                // Room for the button below the last entry.
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                itemCount: shown.length + 1,
                itemBuilder: (context, i) {
                  if (i > 0) return _entry(shown[i - 1]);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final ExpensePeriod per in ExpensePeriod.values)
                            ChoiceChip(
                              key: Key('expenses-period-${per.name}'),
                              label: Text(per.label),
                              selected: _period == per,
                              onSelected: (_) => setState(() => _period = per),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _summary(ExpenseResult.between(w.from, w.to), shown),
                      const SizedBox(height: 12),
                      if (shown.isEmpty)
                        Padding(
                          key: const Key('expenses-empty'),
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            'No expenses here yet. Add rent, bills, staff '
                            'salary and other costs with the button below, '
                            'or from Unknown items in the cart.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: p.textMuted),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }
}
