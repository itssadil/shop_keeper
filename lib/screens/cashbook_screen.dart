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

part 'cashbook/cashbook_amount_dialog.dart';
part 'cashbook/cashbook_cards.dart';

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
    // Rounding then + 0.0 turns -0.0 into 0.0, so nothing shows "-0.00".
    final double r = (v * 100).roundToDouble() / 100 + 0.0;
    return r < 0
        ? '-$cur${(-r).toStringAsFixed(2)}'
        : '$cur${r.toStringAsFixed(2)}';
  }

  String _time(DateTime d) => ReceiptData.formatDate(d);

  String get _tillName {
    final String name = LocalStore.instance.deviceName;
    return name.isEmpty ? 'This till' : name;
  }

  // ---------------------------------------------------------------------------
  // Shift actions
  // ---------------------------------------------------------------------------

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
