import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/history/adjust_reason.dart';
import 'package:shopkeeper/payments/due_payments.dart';
import 'package:shopkeeper/payments/split_payment.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// Kinds of money movements on an End-of-Day (Z) report.
/// [dueSettled]: a Due Payment sale paid later (money in on the paying
/// method, the same amount off "Due Payment").
enum EodKind { sale, refund, partialRefund, replacement, voided, dueSettled }

/// One sale or adjustment counted on the report.
class EodEvent {
  const EodEvent({
    required this.kind,
    required this.at,
    required this.amount,
    required this.method,
    required this.receipt,
    this.originalTill = '',
    this.processedTill = '',
    this.reason = '',
    this.till = '',
  });

  final EodKind kind;
  final DateTime at;

  /// Money into the till (negative when paid back).
  final double amount;
  final String method;
  final String receipt;

  /// For adjustments: the till the sale was made on, and the till that
  /// processed this adjustment.
  final String originalTill;
  final String processedTill;
  final String reason;

  /// The till this money counts on: the sale's till for a sale, the
  /// processing till for an adjustment.
  final String till;
}

/// One till's share of a Z report.
class TillBreakdown {
  TillBreakdown(this.till);
  final String till;
  int saleCount = 0;
  double sales = 0;
  int refundCount = 0;
  double refunds = 0;
  int voidCount = 0;
  double voids = 0;
  int replacementCount = 0;
  double replacements = 0;
  double cash = 0;
  double net = 0;
}

/// Whether the counted cash matches what should be in the drawer.
enum CashVariance { balanced, over, short }

/// End-of-Day (Z) report numbers for one till (or every till) over a time
/// window (a day or a shift).
class EodSummary {
  EodSummary({
    required this.tillName,
    required this.from,
    required this.to,
    this.tillId,
  });

  /// null: every till.
  final String? tillId;
  final String tillName;
  final DateTime from;
  final DateTime to;

  final List<EodEvent> events = [];

  int saleCount = 0;

  /// What customers paid at checkout (tax included either way).
  double grossSales = 0;
  double discounts = 0;

  /// Tax on the sales, by receipt label ("VAT (8%) included", "VAT (8%)").
  final Map<String, double> taxByLabel = {};

  /// Tax that was already inside the prices / added on top of them.
  double taxIncluded = 0;
  double taxAdded = 0;

  double openingFloat = 0;
  double cashIn = 0;
  double cashOut = 0;
  double expenses = 0;
  final List<CashEntry> cashEntries = [];

  /// Counted cash entered on the report (or at shift close), if any.
  double? countedCash;

  double get tax => taxIncluded + taxAdded;

  /// Sales without tax.
  double get netSalesExTax => grossSales - tax;

  Iterable<EodEvent> _of(EodKind k) => events.where((e) => e.kind == k);

  /// How many sales / adjustments of [k] (a split tender counts once).
  int countOf(EodKind k) =>
      _of(k)
          .map((e) => '${e.receipt}|${e.at.microsecondsSinceEpoch}')
          .toSet()
          .length;

  /// Total of [k] as a positive amount paid back (or, for replacements, the
  /// net price difference: positive when customers paid more).
  double totalOf(EodKind k) {
    final double sum = _of(k).fold(0.0, (s, e) => s + e.amount);
    return k == EodKind.replacement || k == EodKind.sale ? sum : -sum;
  }

  /// Money paid back for refunds, partial refunds and voids.
  double get moneyBack =>
      totalOf(EodKind.refund) +
      totalOf(EodKind.partialRefund) +
      totalOf(EodKind.voided);

  /// Money received for Due Payment sales paid in the window.
  double get dueReceived =>
      _of(EodKind.dueSettled)
          .where((e) => e.amount > 0)
          .fold(0.0, (s, e) => s + e.amount);

  /// Takings after refunds, voids and exchange differences.
  double get netTakings => events.fold(0.0, (s, e) => s + e.amount);

  /// Net takings per payment method.
  Map<String, double> get byMethod {
    final Map<String, double> out = {};
    for (final EodEvent e in events) {
      out[e.method] = (out[e.method] ?? 0) + e.amount;
    }
    return out;
  }

  /// Takings per till (by name), in till-name order.
  List<TillBreakdown> get byTill {
    final Map<String, TillBreakdown> out = {};
    final Set<String> counted = {};
    for (final EodEvent e in events) {
      final String name = e.till.isEmpty ? TillStamp.unknown : e.till;
      final TillBreakdown t = out.putIfAbsent(name, () => TillBreakdown(name));
      t.net += e.amount;
      if (isCash(e.method)) t.cash += e.amount;
      switch (e.kind) {
        case EodKind.sale:
          // A split sale has one event per tender: count the sale once.
          if (counted.add('${e.receipt}|${e.at.microsecondsSinceEpoch}')) {
            t.saleCount++;
          }
          t.sales += e.amount;
        case EodKind.refund:
        case EodKind.partialRefund:
          if (counted.add('r|${e.receipt}|${e.at.microsecondsSinceEpoch}')) {
            t.refundCount++;
          }
          t.refunds -= e.amount;
        case EodKind.voided:
          if (counted.add('v|${e.receipt}')) t.voidCount++;
          t.voids -= e.amount;
        case EodKind.replacement:
          if (counted.add('x|${e.receipt}|${e.at.microsecondsSinceEpoch}')) {
            t.replacementCount++;
          }
          t.replacements += e.amount;
        case EodKind.dueSettled:
          break;
      }
    }
    return out.values.toList()..sort((a, b) => a.till.compareTo(b.till));
  }

  static bool isCash(String method) => method.trim().toLowerCase() == 'cash';

  double get cashTakings =>
      events.where((e) => isCash(e.method)).fold(0.0, (s, e) => s + e.amount);

  double get nonCashTakings => netTakings - cashTakings;

  /// Cash that should be in the drawer: float + net cash takings + cash in
  /// − cash out − expenses paid from the drawer.
  double get expectedCash => ProductPricingHelper.roundMoney(
    openingFloat + cashTakings + cashIn - cashOut - expenses,
  );

  /// counted − expected (positive: over; negative: short).
  double? get variance {
    final double? c = countedCash;
    return c == null ? null : ProductPricingHelper.roundMoney(c - expectedCash);
  }

  CashVariance? get varianceStatus {
    final double? v = variance;
    if (v == null) return null;
    if (v.abs() < 0.005) return CashVariance.balanced;
    return v > 0 ? CashVariance.over : CashVariance.short;
  }
}

DateTime? _date(dynamic raw) =>
    raw is DateTime ? raw : DateTime.tryParse(raw?.toString() ?? '');

String _s(dynamic v) => v?.toString().trim() ?? '';

/// The window from midnight to the end of [day].
({DateTime from, DateTime to}) dayWindow(DateTime day) => (
  from: DateTime(day.year, day.month, day.day),
  to: DateTime(day.year, day.month, day.day, 23, 59, 59, 999),
);

/// Builds the report for [tillId] (null: every till) between [from] and
/// [to] from the sales history and the cash book.
///
/// Sales count on the till they were sold on; refunds, replacements and
/// voids count on the till that processed them (receipts still show both).
/// Records saved before tills were tracked count on a till when they were
/// made on one of its devices ([deviceIds]).
EodSummary summarizeDay({
  required List sales,
  required List<CashEntry> entries,
  required DateTime from,
  required DateTime to,
  String? tillId,
  String tillName = 'All tills',
  Set<String> deviceIds = const {},
  double? countedCash,
}) {
  final EodSummary s = EodSummary(
    tillId: tillId,
    tillName: tillName,
    from: from,
    to: to,
  )..countedCash = countedCash;
  bool inWindow(DateTime? t) =>
      t != null && !t.isBefore(from) && !t.isAfter(to);
  bool onTill(String till, String device) {
    if (tillId == null) return true;
    if (till.isNotEmpty) return till == tillId;
    return device.isNotEmpty && deviceIds.contains(device);
  }

  for (final dynamic raw in sales) {
    if (raw is! Map) continue;
    final Map sale = raw;
    final List<TenderPart> tenders = SalePayments.of(sale);
    final String receipt = _s(
      sale['originalReceiptNumber'] ?? sale['receiptNumber'],
    );
    final String device = _s(sale['deviceId']);
    final String originalTill = TillStamp.originalName(sale);
    List<TenderPart> refundParts(Map entry, double amount) {
      final String to = _s(entry[SalePayments.refundMethodKey]);
      if (to.isNotEmpty) return [TenderPart(to, amount)];
      // A Due Payment sale paid since: back the way the money came in.
      if (DuePayments.isPaid(sale) && DuePayments.paidMethod(sale).isNotEmpty) {
        return [TenderPart(DuePayments.paidMethod(sale), amount)];
      }
      return SalePayments.share(sale, amount);
    }

    // 1. The checkout.
    final DateTime? soldAt = _date(
      sale['completedAt'] ?? sale['originalDate'] ?? sale['date'],
    );
    final String soldTill = _s(sale['originalTillId']).isNotEmpty
        ? _s(sale['originalTillId'])
        : _s(sale['tillId']);
    if (inWindow(soldAt) && onTill(soldTill, device)) {
      final double paid = ProductPricingHelper.toDouble(
        sale['originalGrandTotal'] ?? sale['grandTotal'],
      );
      final double tendered = tenders.fold(0.0, (t, p) => t + p.amount);
      for (final TenderPart p in tenders) {
        s.events.add(
          EodEvent(
            kind: EodKind.sale,
            at: soldAt!,
            // A one-method sale counts exactly what was paid.
            amount: tenders.length == 1 || tendered <= 0 ? paid : p.amount,
            method: p.method,
            receipt: receipt,
            till: originalTill,
          ),
        );
      }
      s.saleCount++;
      s.grossSales += paid;
      s.discounts += ProductPricingHelper.toDouble(
        sale['originalDiscounts'] ?? sale['discounts'],
      );
      final double tax = ProductPricingHelper.toDouble(
        sale['originalTax'] ?? sale['tax'],
      );
      final bool included = ProductPricingHelper.taxIncludedOf(sale);
      final double rate = ProductPricingHelper.toDouble(sale['taxRate']);
      if (included) {
        s.taxIncluded += tax;
      } else {
        s.taxAdded += tax;
      }
      final String label = ProductPricingHelper.taxLineLabel(
        rate,
        included: included,
      );
      s.taxByLabel[label] = (s.taxByLabel[label] ?? 0) + tax;
    }

    // 2. Refunds, partial refunds and replacements (one chain entry each).
    for (final dynamic e in (sale['receiptChain'] as List?) ?? const []) {
      if (e is! Map) continue;
      final String stage = _s(e['stage']);
      final DateTime? at = _date(e['date']);
      if (!inWindow(at)) continue;
      if (!onTill(_s(e['tillId']), _s(e['deviceId']))) continue;
      final EodKind? kind = stage == 'REFUNDED'
          ? EodKind.refund
          : stage.startsWith('PARTIAL REFUND')
          ? EodKind.partialRefund
          : stage.startsWith('REPLACEMENT')
          ? EodKind.replacement
          : null;
      if (kind == null) continue;
      final double amount = kind == EodKind.replacement
          ? ProductPricingHelper.toDouble(e['newAmount']) -
                ProductPricingHelper.toDouble(e['oldAmount'])
          : -ProductPricingHelper.toDouble(e['refundAmount']);
      for (final TenderPart p in refundParts(
        e,
        ProductPricingHelper.roundMoney(amount),
      )) {
        s.events.add(
          EodEvent(
            kind: kind,
            at: at!,
            amount: p.amount,
            method: p.method,
            receipt: receipt,
            originalTill: originalTill,
            processedTill: _s(e['tillName']),
            reason: AdjustReason.reasonOf(e),
            till: _s(e['tillName']),
          ),
        );
      }
    }

    // 3. A void gives back what the customer still had paid for.
    if (sale['isVoided'] == true) {
      final DateTime? at = _date(sale['voidedAt'] ?? sale['updatedAt']);
      final String till = _s(sale['voidedTillId']).isNotEmpty
          ? _s(sale['voidedTillId'])
          : _s(sale['processedTillId']);
      final String voidDevice = _s(sale['voidedOnDevice']).isNotEmpty
          ? _s(sale['voidedOnDevice'])
          : device;
      if (inWindow(at) && onTill(till, voidDevice)) {
        final String processed = _s(sale['voidedTillName']).isNotEmpty
            ? _s(sale['voidedTillName'])
            : TillStamp.processedName(sale);
        for (final TenderPart p in refundParts(
          sale,
          -ProductPricingHelper.toDouble(sale['grandTotal']),
        )) {
          s.events.add(
            EodEvent(
              kind: EodKind.voided,
              at: at!,
              amount: p.amount,
              method: p.method,
              receipt: receipt,
              originalTill: originalTill,
              processedTill: processed,
              reason: _s(sale['voidReason']),
              till: processed,
            ),
          );
        }
      }
    }

    // 4. A Due Payment sale paid later counts where and when it was paid.
    final DateTime? duePaidAt = DuePayments.isPaid(sale)
        ? DuePayments.paidAt(sale)
        : null;
    final String paidTill = _s(sale[DuePayments.paidTillIdKey]);
    final String paidDevice = _s(sale[DuePayments.paidDeviceKey]);
    if (DuePayments.paidMethod(sale).isNotEmpty &&
        inWindow(duePaidAt) &&
        onTill(paidTill, paidDevice.isEmpty ? device : paidDevice)) {
      final double owed = DuePayments.amountOf(sale);
      final String tillName = _s(sale[DuePayments.paidTillNameKey]);
      for (final TenderPart p in [
        TenderPart(DuePayments.paidMethod(sale), owed),
        TenderPart(DuePayments.method, -owed),
      ]) {
        s.events.add(
          EodEvent(
            kind: EodKind.dueSettled,
            at: duePaidAt!,
            amount: p.amount,
            method: p.method,
            receipt: receipt,
            originalTill: originalTill,
            processedTill: tillName,
            till: tillName,
          ),
        );
      }
    }
  }
  s.events.sort((a, b) => a.at.compareTo(b.at));

  // 5. The cash book of the till's devices.
  for (final CashEntry e in entries) {
    // Expenses not paid from a drawer are not part of any till's cash.
    if (!e.inDrawer || !inWindow(e.at)) continue;
    if (tillId != null && !deviceIds.contains(e.deviceId)) continue;
    s.cashEntries.add(e);
    switch (e.type) {
      case CashEntryType.shiftOpen:
        s.openingFloat += e.amount;
      case CashEntryType.cashIn:
        if (e.removes.isEmpty) {
          s.cashIn += e.amount;
        } else {
          s.expenses -= e.amount; // an expense taken back
        }
      case CashEntryType.cashOut:
        s.cashOut += e.amount;
      case CashEntryType.expense:
        s.expenses += e.amount;
      case CashEntryType.shiftClose:
        break;
    }
  }
  s.cashEntries.sort((a, b) => a.at.compareTo(b.at));
  return s;
}

/// The Z report laid out like a receipt (screen, PDF and 58 / 80 mm
/// thermal printers all print from it).
ReceiptData buildEodReport(
  EodSummary s, {
  StoreProfile? profile,
  String? currencySymbol,
  DateTime? printedAt,
}) {
  final StoreProfile store = profile ?? StoreProfileState.current;
  final String cur = currencySymbol ?? Currencies.selectedSymbol;
  String money(double v) {
    // + 0.0 turns -0.0 into 0.0, so nothing prints as "-0.00".
    final double r = ProductPricingHelper.roundMoney(v) + 0.0;
    return r < 0
        ? '-$cur${(-r).toStringAsFixed(2)}'
        : '$cur${r.toStringAsFixed(2)}';
  }

  ReceiptRow row(String l, double v, {bool bold = false}) =>
      ReceiptRow(l, money(v), bold: bold);

  final Map<String, double> methods = s.byMethod;
  final List<String> methodNames = methods.keys.toList()
    ..sort((a, b) {
      if (EodSummary.isCash(a)) return -1;
      if (EodSummary.isCash(b)) return 1;
      return a.compareTo(b);
    });

  final List<EodEvent> adjustments = [
    for (final EodEvent e in s.events)
      if (e.kind != EodKind.sale) e,
  ];
  String kindLabel(EodKind k) => switch (k) {
    EodKind.sale => 'Sale',
    EodKind.refund => 'Refund',
    EodKind.partialRefund => 'Partial refund',
    EodKind.replacement => 'Replacement',
    EodKind.voided => 'Void',
    EodKind.dueSettled => 'Due paid',
  };

  final CashVariance? status = s.varianceStatus;
  final double? variance = s.variance;

  return ReceiptData(
    storeName: store.name,
    headerLines: ['END OF DAY REPORT (Z)', s.tillName],
    seal: null,
    meta: [
      ReceiptRow('From', ReceiptData.formatDate(s.from)),
      ReceiptRow('To', ReceiptData.formatDate(s.to)),
    ],
    items: const [],
    appliedDiscounts: const [],
    totals: [
      ReceiptRow('Sales', '${s.saleCount}'),
      row('Gross sales', s.grossSales),
      row('Discounts given', s.discounts),
      row('Net sales (ex tax)', s.netSalesExTax),
      for (final MapEntry<String, double> t in s.taxByLabel.entries)
        row(t.key, t.value),
      row('Refunds (${s.countOf(EodKind.refund)})', -s.totalOf(EodKind.refund)),
      row(
        'Partial refunds (${s.countOf(EodKind.partialRefund)})',
        -s.totalOf(EodKind.partialRefund),
      ),
      row(
        'Replacements (${s.countOf(EodKind.replacement)})',
        s.totalOf(EodKind.replacement),
      ),
      row('Voids (${s.countOf(EodKind.voided)})', -s.totalOf(EodKind.voided)),
      if (s.dueReceived > 0)
        row(
          'Due payments received (${s.countOf(EodKind.dueSettled)})',
          s.dueReceived,
        ),
    ],
    grandTotal: row('NET TAKINGS', s.netTakings, bold: true),
    payment: [
      for (final String m in methodNames) row(m, methods[m]!),
      row('Cash total', s.cashTakings),
      row('Non-cash total', s.nonCashTakings),
    ],
    sections: [
      ReceiptSection('CASH DRAWER', [
        row('Opening float', s.openingFloat),
        row('Cash takings (net)', s.cashTakings),
        row('Cash in', s.cashIn),
        row('Cash out', -s.cashOut),
        row('Expenses', -s.expenses),
        row('EXPECTED CASH', s.expectedCash, bold: true),
        if (s.countedCash != null) row('Counted cash', s.countedCash!),
        if (variance != null && status != null)
          ReceiptRow(
            switch (status) {
              CashVariance.balanced => 'Balanced',
              CashVariance.over => 'Over',
              CashVariance.short => 'Short',
            },
            money(variance),
            bold: true,
          ),
      ]),
      if (s.cashEntries.any((e) => e.type != CashEntryType.shiftClose))
        ReceiptSection('CASH BOOK', [
          for (final CashEntry e in s.cashEntries)
            if (e.type != CashEntryType.shiftClose)
              ReceiptRow(
                '${ReceiptData.formatTime(e.at)} '
                '${_entryLabel(e)}${e.note.isEmpty ? '' : ' - ${e.note}'}',
                money(e.drawerEffect),
              ),
        ]),
      if (s.tillId == null && s.events.isNotEmpty)
        ReceiptSection('BY TILL', [
          for (final TillBreakdown t in s.byTill) ...[
            ReceiptRow(t.till, money(t.net), bold: true),
            row('  Sales (${t.saleCount})', t.sales),
            if (t.refundCount > 0)
              row('  Refunds (${t.refundCount})', -t.refunds),
            if (t.voidCount > 0) row('  Voids (${t.voidCount})', -t.voids),
            if (t.replacementCount > 0)
              row('  Replacements (${t.replacementCount})', t.replacements),
            row('  Cash (net)', t.cash),
          ],
        ]),
      if (adjustments.isNotEmpty)
        ReceiptSection('ADJUSTMENTS', [
          for (final EodEvent e in adjustments) ...[
            ReceiptRow(
              '${ReceiptData.formatTime(e.at)} '
              '${kindLabel(e.kind)} ${e.receipt}',
              money(e.amount),
            ),
            if (e.originalTill.isNotEmpty || e.processedTill.isNotEmpty)
              ReceiptRow(
                '  Till: ${e.originalTill.isEmpty ? TillStamp.unknown : e.originalTill}'
                    ' > ${e.processedTill.isEmpty ? TillStamp.unknown : e.processedTill}',
                '',
                tone: ReceiptTone.muted,
              ),
            if (e.reason.isNotEmpty)
              ReceiptRow('  Reason: ${e.reason}', '', tone: ReceiptTone.muted),
          ],
        ]),
    ],
    footerLines: [
      'Printed ${ReceiptData.formatDate(printedAt ?? DateTime.now())}',
    ],
    barcode: '',
  );
}

String _entryLabel(CashEntry e) => switch (e.type) {
  CashEntryType.cashIn when e.removes.isNotEmpty => 'Expense removed',
  CashEntryType.cashIn => 'Cash in',
  CashEntryType.cashOut => 'Cash out',
  CashEntryType.expense =>
    'Expense${e.category.isEmpty ? '' : ' (${e.category})'}',
  CashEntryType.shiftOpen => 'Opening float',
  CashEntryType.shiftClose => 'Closed',
};
