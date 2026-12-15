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
  const ShrinkingAmount(this.amount, {super.key, this.textKey, this.size = 14});
  final double amount;
  final Key? textKey;
  final double size;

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
          color: context.pal.textPrimary,
        ),
      ),
    ),
  );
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

  Widget _summary(List<CashEntry> shown) {
    final p = context.pal;
    final double total = Expenses.total(shown);
    return SurfaceCard(
      key: const Key('expenses-summary'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Total expenses',
                  style: TextStyle(color: p.textMuted, fontSize: 13),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ShrinkingAmount(
                  total,
                  textKey: const Key('expenses-total'),
                  size: 20,
                ),
              ),
            ],
          ),
          ExpenseCategories(shown),
        ],
      ),
    );
  }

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
          StoreProfileState.notifier, // currency, 12hr / 24hr
        ]),
        builder: (context, _) {
          final DateTime now = widget.now();
          final List<CashEntry> shown = [
            for (final CashEntry e in Expenses.of())
              if (_period.contains(e.at, now)) e,
          ];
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
                      _summary(shown),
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
