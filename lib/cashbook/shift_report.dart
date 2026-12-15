import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/cashbook/cashbook_math.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/utils/currencies.dart';

/// The end-of-day (Z) report laid out like a receipt, so it prints on the
/// same printers (system/PDF, Bluetooth or network thermal).
ReceiptData buildShiftReport(
  ShiftSummary s, {
  StoreProfile? profile,
  String? currencySymbol,
  String tillName = '',
}) {
  final StoreProfile store = profile ?? StoreProfileState.current;
  final String cur = currencySymbol ?? Currencies.selectedSymbol;
  String money(double v) {
    // Rounding then + 0.0 turns -0.0 into 0.0, so nothing shows "-0.00".
    final double r = (v * 100).roundToDouble() / 100 + 0.0;
    return r < 0
        ? '-$cur${(-r).toStringAsFixed(2)}'
        : '$cur${r.toStringAsFixed(2)}';
  }

  final List<String> methods = s.methods.toList()..sort();
  final List<ReceiptRow> byMethod = [
    for (final String m in methods) ReceiptRow(m, money(s.netFor(m))),
  ];

  final List<ReceiptSection> sections = [
    ReceiptSection.lines('SALES', [
      'Sales: ${s.saleCount}   Refunds: ${s.refundCount}   Voids: ${s.voidCount}',
      'Gross takings: ${money(s.totalSales)}',
      'Refunded / voided: ${money(-s.totalRefunds)}',
      'Discounts given: ${money(s.discounts)}',
      'Tax collected: ${money(s.tax)}',
    ]),
    ReceiptSection.lines('CASH DRAWER', [
      'Opening float: ${money(s.openingFloat)}',
      'Cash takings (net): ${money(s.netFor('Cash'))}',
      'Cash in: ${money(s.cashIn)}',
      'Cash out: ${money(-s.cashOut)}',
      'Expenses: ${money(-s.expenses)}',
    ]),
    if (s.expensesByCategory.isNotEmpty)
      ReceiptSection.lines('EXPENSES', [
        for (final e in s.expensesByCategory.entries)
          '${e.key}: ${money(e.value)}',
      ]),
    if (s.entries.any(
      (e) =>
          e.type != CashEntryType.shiftOpen &&
          e.type != CashEntryType.shiftClose,
    ))
      ReceiptSection.lines('CASH BOOK', [
        for (final CashEntry e in s.entries)
          if (e.type != CashEntryType.shiftOpen &&
              e.type != CashEntryType.shiftClose)
            '${ReceiptData.formatTime(e.at)} '
                '${_label(e)} ${money(e.drawerEffect)}'
                '${e.note.isEmpty ? '' : ' - ${e.note}'}',
      ]),
  ];

  final double? counted = s.countedCash;
  final double? diff = s.overShort;
  return ReceiptData(
    storeName: store.name,
    headerLines: [
      s.shift.isOpen
          ? 'SHIFT REPORT (X) - shift still open'
          : 'END OF DAY REPORT (Z)',
      if (tillName.isNotEmpty) tillName,
    ],
    seal: null,
    meta: [
      ReceiptRow('Opened', ReceiptData.formatDate(s.from)),
      ReceiptRow(
        s.shift.isOpen ? 'Printed' : 'Closed',
        ReceiptData.formatDate(s.to),
      ),
    ],
    items: const [],
    appliedDiscounts: const [],
    totals: [
      ...byMethod,
      ReceiptRow('Net takings', money(s.netTakings), bold: true),
    ],
    grandTotal: ReceiptRow('EXPECTED CASH', money(s.expectedCash), bold: true),
    payment: [
      if (counted != null) ReceiptRow('Counted cash', money(counted)),
      if (diff != null)
        ReceiptRow(
          diff.abs() < 0.005 ? 'Balanced' : (diff > 0 ? 'Over' : 'Short'),
          money(diff),
          bold: true,
        ),
    ],
    sections: sections,
    footerLines: [
      if (s.shift.close?.note.isNotEmpty ?? false)
        'Note: ${s.shift.close!.note}',
      'Report printed ${ReceiptData.formatDate(DateTime.now())}',
    ],
    barcode: '',
  );
}

String _label(CashEntry e) => switch (e.type) {
  CashEntryType.cashIn when e.removes.isNotEmpty => 'Expense removed',
  CashEntryType.cashIn => 'Cash in',
  CashEntryType.cashOut => 'Cash out',
  CashEntryType.expense =>
    'Expense${e.category.isEmpty ? '' : ' (${e.category})'}',
  CashEntryType.shiftOpen => 'Opened',
  CashEntryType.shiftClose => 'Closed',
};
