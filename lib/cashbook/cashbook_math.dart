import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cart/unknown_items.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/payments/due_payments.dart';
import 'package:shopkeeper/payments/split_payment.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// [dueSettled]: a Due Payment sale paid later (money in on the paying
/// method, the same amount off what was owed).
enum SaleMoneyKind { sale, refund, voided, exchange, dueSettled }

/// One movement of money caused by a sale: the checkout itself, a refund, a
/// void, or the price difference of an exchange. [amount] is what came into
/// the till (negative when money was paid back).
class SaleMoneyEvent {
  const SaleMoneyEvent({
    required this.at,
    required this.amount,
    required this.method,
    required this.kind,
    required this.deviceId,
    required this.receipt,
  });

  final DateTime at;
  final double amount;
  final String method;
  final SaleMoneyKind kind;

  /// Till where it happened ('' for older records made before tills were
  /// tracked; those count on every till).
  final String deviceId;
  final String receipt;
}

DateTime? _date(dynamic raw) {
  if (raw is DateTime) return raw;
  return DateTime.tryParse(raw?.toString() ?? '');
}

/// Every money movement recorded on [sale], in time order. A sale paid
/// with several tenders gives one event per tender; refunds, voids and
/// exchange differences are shared over them (or go to the refund's own
/// method on older refunds that went to store credit).
List<SaleMoneyEvent> saleMoneyEvents(Map sale) {
  final List<TenderPart> tenders = SalePayments.of(sale);
  final String saleDevice = sale['deviceId']?.toString() ?? '';
  final String receipt =
      (sale['originalReceiptNumber'] ?? sale['receiptNumber'] ?? '').toString();
  final List<SaleMoneyEvent> events = [];

  void add(
    DateTime at,
    List<TenderPart> parts,
    SaleMoneyKind kind,
    String device,
  ) {
    for (final TenderPart p in parts) {
      events.add(
        SaleMoneyEvent(
          at: at,
          amount: p.amount,
          method: p.method,
          kind: kind,
          deviceId: device,
          receipt: receipt,
        ),
      );
    }
  }

  List<TenderPart> back(Map entry, double amount) {
    final String to =
        entry[SalePayments.refundMethodKey]?.toString().trim() ?? '';
    if (to.isNotEmpty) return [TenderPart(to, amount)];
    // A Due Payment sale paid since: money goes back the way it came in.
    if (DuePayments.isPaid(sale) && DuePayments.paidMethod(sale).isNotEmpty) {
      return [TenderPart(DuePayments.paidMethod(sale), amount)];
    }
    return SalePayments.share(sale, amount);
  }

  // A sale entered later with an earlier date (Unknown items) counts in
  // the drawer when it was entered, so a closed shift never changes.
  final DateTime? soldAt = UnknownItems.isBackdated(sale)
      ? (UnknownItems.recordedAtOf(sale) ??
            _date(sale['completedAt'] ?? sale['originalDate']))
      : _date(sale['completedAt'] ?? sale['originalDate']);
  if (soldAt != null) {
    final double paid = SalePayments.paidOf(sale);
    add(
      soldAt,
      tenders.length == 1 ? [TenderPart(tenders.single.method, paid)] : tenders,
      SaleMoneyKind.sale,
      saleDevice,
    );
  }

  for (final dynamic raw in (sale['receiptChain'] as List?) ?? const []) {
    if (raw is! Map) continue;
    final String stage = raw['stage']?.toString() ?? '';
    final DateTime? at = _date(raw['date']);
    if (at == null) continue;
    final String device = raw['deviceId']?.toString() ?? saleDevice;
    if (stage == 'REFUNDED' || stage.startsWith('PARTIAL REFUND')) {
      add(
        at,
        back(raw, -ProductPricingHelper.toDouble(raw['refundAmount'])),
        SaleMoneyKind.refund,
        device,
      );
    } else if (stage.startsWith('REPLACEMENT')) {
      final double delta =
          ProductPricingHelper.toDouble(raw['newAmount']) -
          ProductPricingHelper.toDouble(raw['oldAmount']);
      if (delta.abs() > 0.004) {
        add(
          at,
          back(raw, ProductPricingHelper.roundMoney(delta)),
          SaleMoneyKind.exchange,
          device,
        );
      }
    }
  }

  if (sale['isVoided'] == true) {
    final DateTime? at = _date(sale['voidedAt'] ?? sale['updatedAt']);
    if (at != null) {
      add(
        at,
        back(sale, -ProductPricingHelper.toDouble(sale['grandTotal'])),
        SaleMoneyKind.voided,
        sale['voidedOnDevice']?.toString() ?? saleDevice,
      );
    }
  }

  final DateTime? duePaidAt = DuePayments.isPaid(sale)
      ? DuePayments.paidAt(sale)
      : null;
  if (duePaidAt != null && DuePayments.paidMethod(sale).isNotEmpty) {
    final double owed = DuePayments.amountOf(sale);
    add(
      duePaidAt,
      [
        TenderPart(DuePayments.paidMethod(sale), owed),
        TenderPart(DuePayments.method, -owed),
      ],
      SaleMoneyKind.dueSettled,
      sale[DuePayments.paidDeviceKey]?.toString() ?? saleDevice,
    );
  }

  events.sort((a, b) => a.at.compareTo(b.at));
  return events;
}

// A shift: its opening entry, and its closing entry once closed.
class Shift {
  const Shift({required this.open, this.close});

  final CashEntry open;
  final CashEntry? close;

  String get id => open.id;
  bool get isOpen => close == null;
  DateTime get openedAt => open.at;
  DateTime? get closedAt => close?.at;
  String get deviceId => open.deviceId;
}

/// All shifts in [entries], newest first.
List<Shift> shiftsFrom(List<CashEntry> entries, {String? deviceId}) {
  final Map<String, CashEntry> closes = {
    for (final e in entries)
      if (e.type == CashEntryType.shiftClose) e.shiftId: e,
  };
  final List<Shift> shifts = [
    for (final e in entries)
      if (e.type == CashEntryType.shiftOpen &&
          (deviceId == null || e.deviceId == deviceId))
        Shift(open: e, close: closes[e.id]),
  ];
  shifts.sort((a, b) => b.openedAt.compareTo(a.openedAt));
  return shifts;
}

/// End-of-shift (Z) report numbers.
class ShiftSummary {
  ShiftSummary({required this.shift, required this.from, required this.to});

  final Shift shift;
  final DateTime from;
  final DateTime to;

  double openingFloat = 0;
  double cashIn = 0;
  double cashOut = 0;
  double expenses = 0;
  final Map<String, double> expensesByCategory = {};

  /// Takings per payment method (sales only).
  final Map<String, double> salesByMethod = {};

  /// Money paid back per payment method (refunds and voids, as positives).
  final Map<String, double> refundsByMethod = {};

  /// Exchange price differences per method (positive: customer paid more).
  final Map<String, double> exchangesByMethod = {};

  /// Due Payment sales paid in this shift: money in per paying method, and
  /// the same total off "Due Payment" (negative).
  final Map<String, double> dueSettledByMethod = {};
  int dueSettledCount = 0;

  int saleCount = 0;
  int refundCount = 0;
  int voidCount = 0;
  double tax = 0;
  double discounts = 0;

  final List<CashEntry> entries = [];

  double netFor(String method) =>
      (salesByMethod[method] ?? 0) -
      (refundsByMethod[method] ?? 0) +
      (exchangesByMethod[method] ?? 0) +
      (dueSettledByMethod[method] ?? 0);

  Set<String> get methods => {
    ...salesByMethod.keys,
    ...refundsByMethod.keys,
    ...exchangesByMethod.keys,
    ...dueSettledByMethod.keys,
  };

  double get totalSales => salesByMethod.values.fold(0.0, (a, b) => a + b);
  double get totalRefunds => refundsByMethod.values.fold(0.0, (a, b) => a + b);
  double get netTakings => methods.fold(0.0, (sum, m) => sum + netFor(m));

  /// Cash that should be in the drawer.
  double get expectedCash =>
      openingFloat + netFor('Cash') + cashIn - cashOut - expenses;

  /// Cash counted at close (null while the shift is open).
  double? get countedCash => shift.close?.amount;

  /// Positive: more cash than expected; negative: cash missing.
  double? get overShort {
    final double? counted = countedCash;
    return counted == null
        ? null
        : ProductPricingHelper.roundMoney(counted - expectedCash);
  }
}

/// Builds the report for [shift] from the cash book and the sales history.
ShiftSummary summarizeShift({
  required Shift shift,
  required List<CashEntry> entries,
  required List sales,
  DateTime? now,
}) {
  final DateTime from = shift.openedAt;
  final DateTime to = shift.closedAt ?? (now ?? DateTime.now());
  final ShiftSummary s = ShiftSummary(shift: shift, from: from, to: to);
  bool inWindow(DateTime t) => !t.isBefore(from) && !t.isAfter(to);
  bool onThisTill(String device) => device.isEmpty || device == shift.deviceId;

  for (final CashEntry e in entries) {
    if (e.shiftId != shift.id) continue;
    s.entries.add(e);
    switch (e.type) {
      case CashEntryType.shiftOpen:
        s.openingFloat += e.amount;
      case CashEntryType.cashIn:
        if (e.removes.isEmpty) {
          s.cashIn += e.amount;
        } else {
          // An expense taken back.
          s.expenses -= e.amount;
          final String c = CashBook.expenseCategory(e.category);
          s.expensesByCategory[c] = (s.expensesByCategory[c] ?? 0) - e.amount;
        }
      case CashEntryType.cashOut:
        s.cashOut += e.amount;
      case CashEntryType.expense:
        s.expenses += e.amount;
        final String c = CashBook.expenseCategory(e.category);
        s.expensesByCategory[c] = (s.expensesByCategory[c] ?? 0) + e.amount;
      case CashEntryType.shiftClose:
        break;
    }
  }
  s.expensesByCategory.removeWhere((_, v) => v.abs() < 0.005);
  s.entries.sort((a, b) => a.at.compareTo(b.at));

  for (final dynamic raw in sales) {
    if (raw is! Map) continue;
    for (final SaleMoneyEvent ev in saleMoneyEvents(raw)) {
      if (!inWindow(ev.at) || !onThisTill(ev.deviceId)) continue;
      switch (ev.kind) {
        case SaleMoneyKind.sale:
          s.salesByMethod[ev.method] =
              (s.salesByMethod[ev.method] ?? 0) + ev.amount;
          s.saleCount++;
          s.tax += ProductPricingHelper.toDouble(
            raw['originalTax'] ?? raw['tax'],
          );
          s.discounts += ProductPricingHelper.toDouble(
            raw['originalDiscounts'] ?? raw['discounts'],
          );
        case SaleMoneyKind.refund:
          s.refundsByMethod[ev.method] =
              (s.refundsByMethod[ev.method] ?? 0) - ev.amount;
          s.refundCount++;
        case SaleMoneyKind.voided:
          s.refundsByMethod[ev.method] =
              (s.refundsByMethod[ev.method] ?? 0) - ev.amount;
          s.voidCount++;
        case SaleMoneyKind.exchange:
          s.exchangesByMethod[ev.method] =
              (s.exchangesByMethod[ev.method] ?? 0) + ev.amount;
        case SaleMoneyKind.dueSettled:
          s.dueSettledByMethod[ev.method] =
              (s.dueSettledByMethod[ev.method] ?? 0) + ev.amount;
          if (ev.amount > 0) s.dueSettledCount++;
      }
    }
  }
  return s;
}
