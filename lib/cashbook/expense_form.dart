import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/cart/unknown_items.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/cashbook/cashbook_math.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/stock/stock_value.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/widgets/past_date_time_picker.dart';

/// The fields of an expense: category, amount, note, date and whether it
/// was paid from the cash drawer. Used in the cart's Unknown item popup and
/// on the Expenses report. Call [ExpenseFormState.save] through a key.
class ExpenseForm extends StatefulWidget {
  const ExpenseForm({super.key, this.existing, this.now = DateTime.now});

  /// The expense to change; null for a new one.
  final CashEntry? existing;
  final DateTime Function() now;

  @override
  State<ExpenseForm> createState() => ExpenseFormState();
}

class ExpenseFormState extends State<ExpenseForm> {
  static const int maxNoteLength = 120;

  final GlobalKey<FormState> _form = GlobalKey<FormState>();
  late final TextEditingController _amount;
  late final TextEditingController _note;
  late String _category;
  late DateTime _at;
  late bool _fromDrawer;

  @override
  void initState() {
    super.initState();
    final CashEntry? e = widget.existing;
    _amount = TextEditingController(text: e?.amount.toStringAsFixed(2) ?? '');
    _note = TextEditingController(text: e?.note ?? '');
    _category = e == null
        ? CashBook.expenseCategories.first
        : CashBook.expenseCategory(e.category);
    _at = e?.at ?? widget.now();
    // Like the Cash Book's Expense button: cash from the drawer, while a
    // shift is open.
    _fromDrawer = e == null || e.shiftId == CashBook.instance.currentShift?.id;
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  /// The drawer only counts while this till's shift was open.
  bool get _drawerPossible {
    final Shift? shift = CashBook.instance.currentShift;
    return shift != null && !_at.isBefore(shift.openedAt);
  }

  static String? _validateAmount(String? text) {
    final double? v = UnknownItems.parseMoney(text);
    if ((text ?? '').trim().isEmpty) return 'Enter the amount.';
    if (v == null || !v.isFinite) return 'Enter a number.';
    if (v < 0.01) return 'The amount must be more than 0.';
    return null;
  }

  /// Records the expense and returns it, or null when a field is wrong.
  CashEntry? save() {
    if (!(_form.currentState?.validate() ?? false)) return null;
    final CashEntry saved = CashBook.instance.recordExpense(
      amount: double.parse(
        UnknownItems.parseMoney(_amount.text)!.toStringAsFixed(2),
      ),
      category: _category,
      note: _note.text,
      at: _at,
      fromDrawer: _fromDrawer && _drawerPossible,
    );
    // Records are never edited: the new one replaces the old one.
    final CashEntry? old = widget.existing;
    if (old != null) CashBook.instance.removeExpense(old.id);
    return saved;
  }

  Future<void> _pickDate() async {
    final DateTime now = widget.now();
    DateTime earliest = now.subtract(UnknownItems.maxBackdate);
    // Records before a cleanup are deleted on every device, new ones too.
    final DateTime? deleted = CloudSync.instance.cashDeletedBefore;
    if (deleted != null && deleted.isAfter(earliest)) earliest = deleted;
    final DateTime? picked = await pickPastDateTime(
      context,
      initial: _at,
      now: now,
      earliest: earliest,
      of: 'expense',
    );
    if (picked != null && mounted) setState(() => _at = picked);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            key: const Key('expense-category'),
            initialValue: _category,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Expense for'),
            items: [
              for (final String c in {
                ...CashBook.expenseCategories,
                _category, // from another app version
              })
                DropdownMenuItem(value: c, child: Text(c)),
            ],
            onChanged: (v) => setState(() => _category = v ?? _category),
          ),
          const SizedBox(height: 8),
          TextFormField(
            key: const Key('expense-amount'),
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
            ],
            decoration: InputDecoration(
              labelText: 'Amount *',
              prefixText: Currencies.selectedSymbol,
            ),
            validator: _validateAmount,
          ),
          const SizedBox(height: 8),
          TextFormField(
            key: const Key('expense-note'),
            controller: _note,
            maxLength: maxNoteLength,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Note (optional)',
              counterText: '',
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'Expense date',
            style: TextStyle(fontSize: 12, color: p.textMuted),
          ),
          const SizedBox(height: 4),
          OutlinedButton.icon(
            key: const Key('expense-date'),
            onPressed: _pickDate,
            icon: const Icon(Icons.event_rounded, size: 18),
            label: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                ReceiptData.formatDate(_at),
                key: const Key('expense-date-text'),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          if (_drawerPossible)
            SwitchListTile(
              key: const Key('expense-from-drawer'),
              value: _fromDrawer,
              onChanged: (v) => setState(() => _fromDrawer = v),
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Paid from the cash drawer'),
              subtitle: Text(
                _fromDrawer
                    ? 'Lowers the cash expected in this shift.'
                    : 'Bank or other money: the drawer stays the same.',
                style: TextStyle(fontSize: 11, color: p.textMuted),
              ),
            ),
          const SizedBox(height: 4),
          Text(
            'Not added to the cart: stock and sales stay the same.',
            style: TextStyle(fontSize: 11, color: p.textMuted),
          ),
        ],
      ),
    );
  }
}

/// "Rent expense of £500.00 saved."
String expenseSavedText(CashEntry e) =>
    '${CashBook.expenseCategory(e.category)} expense of '
    '${StockValue.money(e.amount)} saved.';

/// Adds an expense, or changes [existing].
Future<void> showExpenseDialog(
  BuildContext context, {
  CashEntry? existing,
  DateTime Function() now = DateTime.now,
}) async {
  final GlobalKey<ExpenseFormState> form = GlobalKey<ExpenseFormState>();
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  final CashEntry? saved = await showDialog<CashEntry>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('expense-dialog'),
      scrollable: true,
      title: Text(existing == null ? 'Add expense' : 'Edit expense'),
      content: SizedBox(
        width: 380,
        child: ExpenseForm(key: form, existing: existing, now: now),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('expense-save'),
          onPressed: () {
            final CashEntry? e = form.currentState?.save();
            if (e != null) Navigator.of(context).pop(e);
          },
          child: const Text('Save'),
        ),
      ],
    ),
  );
  if (saved != null) {
    messenger.showSnackBar(SnackBar(content: Text(expenseSavedText(saved))));
  }
}
