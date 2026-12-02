import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/cashbook/cashbook_math.dart';
import 'package:shopkeeper/cashbook/eod_report_screen.dart';
import 'package:shopkeeper/cashbook/shift_report.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/printing/receipt_printer.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/receipt_view.dart';

/// Cash book: open/close shifts, cash in/out, expenses, end-of-day report.
class CashbookScreen extends StatefulWidget {
  const CashbookScreen({super.key});

  @override
  State<CashbookScreen> createState() => _CashbookScreenState();
}

class _CashbookScreenState extends State<CashbookScreen> {
  CashBook get _book => CashBook.instance;

  String _money(double v) {
    final String cur = Currencies.selectedSymbol;
    return v < 0
        ? '-$cur${(-v).toStringAsFixed(2)}'
        : '$cur${v.toStringAsFixed(2)}';
  }

  String _time(DateTime d) => ReceiptData.formatDate(d);

  String get _tillName {
    final String name = LocalStore.instance.deviceName;
    return name.isEmpty ? 'This till' : name;
  }

  // ---------------------------------------------------------------------------
  // Dialogs
  // ---------------------------------------------------------------------------

  /// Asks for an amount (and note / category). Returns null when cancelled.
  Future<({double amount, String note, String category})?> _askAmount({
    required String title,
    required String confirmLabel,
    String? help,
    double? initial,
    bool withCategory = false,
    bool allowZero = false,
    Widget Function(double amount)? extraBelow,
  }) {
    final TextEditingController amountCtrl = TextEditingController(
      text: initial == null ? '' : initial.toStringAsFixed(2),
    );
    final TextEditingController noteCtrl = TextEditingController();
    String category = CashBook.expenseCategories.first;
    String? error;

    return showDialog<({double amount, String note, String category})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final double typed = double.tryParse(amountCtrl.text.trim()) ?? 0;
          return AlertDialog(
            title: Text(title),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (help != null) ...[
                    Text(help, style: const TextStyle(fontSize: 12)),
                    const SizedBox(height: 10),
                  ],
                  TextField(
                    controller: amountCtrl,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                    ],
                    decoration: InputDecoration(
                      labelText: 'Amount',
                      prefixText: Currencies.selectedSymbol,
                      errorText: error,
                    ),
                    onChanged: (_) => setLocal(() => error = null),
                  ),
                  if (withCategory) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: category,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Category'),
                      items: [
                        for (final c in CashBook.expenseCategories)
                          DropdownMenuItem(value: c, child: Text(c)),
                      ],
                      onChanged: (v) => category = v ?? category,
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: noteCtrl,
                    maxLength: 120,
                    decoration: const InputDecoration(
                      labelText: 'Note (optional)',
                    ),
                  ),
                  ?extraBelow?.call(typed),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () {
                  final double? value = double.tryParse(amountCtrl.text.trim());
                  if (value == null ||
                      value < 0 ||
                      (!allowZero && value == 0)) {
                    setLocal(() => error = 'Enter an amount');
                    return;
                  }
                  Navigator.pop(ctx, (
                    amount: double.parse(value.toStringAsFixed(2)),
                    note: noteCtrl.text,
                    category: withCategory ? category : '',
                  ));
                },
                child: Text(confirmLabel),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openShift() async {
    // Suggest what was counted at the last close as the new float.
    final List<Shift> past = _book.shiftsOnThisTill;
    final double? lastCount = past.isNotEmpty ? past.first.close?.amount : null;
    final result = await _askAmount(
      title: 'Open shift',
      confirmLabel: 'Open shift',
      help: 'Count the cash in the drawer before you start selling.',
      initial: lastCount,
      allowZero: true,
    );
    if (result == null || !mounted) return;
    try {
      _book.openShift(result.amount, note: result.note);
      _snack('Shift opened with a float of ${_money(result.amount)}.');
    } on StateError catch (e) {
      _snack(e.message);
    }
  }

  Future<void> _record(CashEntryType type) async {
    final String title = switch (type) {
      CashEntryType.cashIn => 'Cash in',
      CashEntryType.cashOut => 'Cash out',
      _ => 'Expense',
    };
    final result = await _askAmount(
      title: title,
      confirmLabel: 'Save',
      help: switch (type) {
        CashEntryType.cashIn => 'Money added to the drawer, e.g. change.',
        CashEntryType.cashOut => 'Money taken out, e.g. banking takings.',
        _ => 'A business cost paid from the drawer.',
      },
      withCategory: type == CashEntryType.expense,
    );
    if (result == null || !mounted) return;
    try {
      _book.record(
        type,
        result.amount,
        note: result.note,
        category: result.category,
      );
      _snack('$title of ${_money(result.amount)} saved.');
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _closeShift() async {
    final Shift? shift = _book.currentShift;
    if (shift == null) return;
    final double expected = _book.summaryFor(shift).expectedCash;
    final result = await _askAmount(
      title: 'Close shift',
      confirmLabel: 'Close shift',
      help: 'Count all the cash in the drawer. Expected: ${_money(expected)}.',
      allowZero: true,
      extraBelow: (counted) {
        final double diff = counted - expected;
        final bool balanced = diff.abs() < 0.005;
        return Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            balanced
                ? 'Balanced'
                : (diff > 0
                      ? 'Over by ${_money(diff)}'
                      : 'Short by ${_money(-diff)}'),
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: balanced
                  ? context.pal.success
                  : (diff > 0 ? context.pal.warning : context.pal.danger),
            ),
          ),
        );
      },
    );
    if (result == null || !mounted) return;
    final ShiftSummary summary = _book.closeShift(
      result.amount,
      note: result.note,
    );
    if (!mounted) return;
    await _showReport(summary);
  }

  Future<void> _showReport(ShiftSummary summary) async {
    final ReceiptData data = buildShiftReport(
      summary,
      tillName: LocalStore.instance.deviceName,
    );
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        contentPadding: const EdgeInsets.all(10),
        content: SingleChildScrollView(child: ReceiptView(data: data)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          ElevatedButton.icon(
            onPressed: () async {
              final PrintResult r = await ReceiptPrinter.instance.printData(
                data,
                jobName: summary.shift.isOpen ? 'Shift report' : 'Z report',
              );
              _snack(r.message);
            },
            icon: const Icon(Icons.print_rounded, size: 18),
            label: const Text('Print'),
          ),
        ],
      ),
    );
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  Widget _line(String label, double value, {bool bold = false, Color? color}) {
    final p = context.pal;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: bold ? p.textPrimary : p.textMuted,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
          Text(
            _money(value),
            style: TextStyle(
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: color ?? p.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _openShiftCard(Shift shift, ShiftSummary s) {
    final p = context.pal;
    final List<String> methods = s.methods.toList()..sort();
    return SurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              StatusPill('Shift open', color: p.success),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'since ${_time(shift.openedAt)}',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            'Expected in drawer',
            style: TextStyle(fontSize: 12, color: p.textMuted),
          ),
          Text(
            _money(s.expectedCash),
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              color: p.primary,
            ),
          ),
          const SizedBox(height: 10),
          _line('Opening float', s.openingFloat),
          _line('Cash takings (net)', s.netFor('Cash')),
          _line('Cash in', s.cashIn),
          _line('Cash out', -s.cashOut),
          _line('Expenses', -s.expenses),
          if (methods.isNotEmpty) ...[
            const Divider(height: 20),
            Text(
              'Takings by payment method',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: p.textMuted,
              ),
            ),
            const SizedBox(height: 4),
            for (final m in methods) _line(m, s.netFor(m)),
            _line('Total', s.netTakings, bold: true),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => _record(CashEntryType.cashIn),
                icon: const Icon(Icons.add_circle_outline, size: 18),
                label: const Text('Cash in'),
              ),
              OutlinedButton.icon(
                onPressed: () => _record(CashEntryType.cashOut),
                icon: const Icon(Icons.remove_circle_outline, size: 18),
                label: const Text('Cash out'),
              ),
              OutlinedButton.icon(
                onPressed: () => _record(CashEntryType.expense),
                icon: const Icon(Icons.receipt_outlined, size: 18),
                label: const Text('Expense'),
              ),
              TextButton.icon(
                onPressed: () => _showReport(s),
                icon: const Icon(Icons.summarize_outlined, size: 18),
                label: const Text('Report so far'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: p.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: _closeShift,
            icon: const Icon(Icons.lock_clock_rounded),
            label: const Text('Close shift & count cash'),
          ),
        ],
      ),
    );
  }

  Widget _closedCard() {
    final p = context.pal;
    return SurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              StatusPill('No open shift', color: p.textMuted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _tillName,
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.textMuted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Open a shift to track the cash drawer: the opening float, cash '
            'sales, cash in/out and expenses, and an end-of-day report.',
            style: TextStyle(fontSize: 13, color: p.textMuted),
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: _openShift,
            icon: const Icon(Icons.lock_open_rounded),
            label: const Text('Open shift'),
          ),
        ],
      ),
    );
  }

  Widget _entryTile(CashEntry e) {
    final p = context.pal;
    final (IconData icon, String label) = switch (e.type) {
      CashEntryType.shiftOpen => (Icons.lock_open_rounded, 'Shift opened'),
      CashEntryType.shiftClose => (Icons.lock_rounded, 'Shift closed'),
      CashEntryType.cashIn => (Icons.add_circle_outline, 'Cash in'),
      CashEntryType.cashOut => (Icons.remove_circle_outline, 'Cash out'),
      CashEntryType.expense => (
        Icons.receipt_outlined,
        e.category.isEmpty ? 'Expense' : 'Expense · ${e.category}',
      ),
    };
    final double effect = e.type == CashEntryType.shiftClose
        ? e.amount
        : e.drawerEffect;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: p.primary),
      title: Text(label),
      subtitle: Text(
        '${_time(e.at)}${e.note.isEmpty ? '' : ' · ${e.note}'}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(
        _money(effect),
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: effect < 0 ? p.danger : p.textPrimary,
        ),
      ),
    );
  }

  Widget _pastShiftTile(Shift shift) {
    final p = context.pal;
    final ShiftSummary s = _book.summaryFor(shift);
    final double? diff = s.overShort;
    final bool balanced = diff == null || diff.abs() < 0.005;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: () => _showReport(s),
      leading: Icon(Icons.history_rounded, color: p.textMuted),
      title: Text(
        '${_time(shift.openedAt)} – ${_time(shift.closedAt!).substring(11)}',
      ),
      subtitle: Text(
        'Takings ${_money(s.netTakings)} · counted ${_money(s.countedCash ?? 0)}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(
        balanced ? 'Balanced' : (diff > 0 ? '+${_money(diff)}' : _money(diff)),
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: balanced ? p.success : (diff > 0 ? p.warning : p.danger),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return ListenableBuilder(
      listenable: Listenable.merge([_book.entries, History.historyNotifier]),
      builder: (context, _) {
        final Shift? shift = _book.currentShift;
        final ShiftSummary? summary = shift == null
            ? null
            : _book.summaryFor(shift);
        final List<Shift> past = _book.shiftsOnThisTill
            .where((s) => !s.isOpen)
            .take(20)
            .toList();

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Cash Book',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: p.textPrimary,
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  key: const Key('open-eod'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const EodReportScreen(),
                    ),
                  ),
                  icon: const Icon(Icons.summarize_rounded, size: 18),
                  label: const Text('End of Day (Z)'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (shift != null && summary != null)
              _openShiftCard(shift, summary)
            else
              _closedCard(),
            if (summary != null &&
                summary.entries.any(
                  (e) => e.type != CashEntryType.shiftOpen,
                )) ...[
              const SizedBox(height: 18),
              Text(
                'This shift',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
              SurfaceCard(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(
                  children: [
                    for (final e in summary.entries.reversed) _entryTile(e),
                  ],
                ),
              ),
            ],
            if (past.isNotEmpty) ...[
              const SizedBox(height: 18),
              Text(
                'Past shifts',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
              SurfaceCard(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(
                  children: [for (final s in past) _pastShiftTile(s)],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
