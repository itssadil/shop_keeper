import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/cashbook/cashbook_math.dart';
import 'package:shopkeeper/cashbook/eod_report.dart';
import 'package:shopkeeper/payments/split_payment.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/utils/currencies.dart';

/// The till as the cashier's identity: on products, and the Z report's
/// breakdown by till (with split tenders).
void main() {
  final DateTime day = DateTime(2026, 11, 20);
  DateTime at(int h) => DateTime(day.year, day.month, day.day, h);

  setUp(() {
    Currencies.selectByCode('GBP');
    StoreProfileState.notifier.value = const StoreProfile(
      name: 'Corner Shop',
      setupComplete: true,
    );
    TillStamp.debugTillName = 'Front';
    TillStamp.debugTillId = 'A';
  });

  tearDown(() {
    TillStamp.debugTillName = null;
    TillStamp.debugTillId = null;
  });

  group('products', () {
    test('a new product records the till that added it', () {
      final Map<String, dynamic> p = {'name': 'Tea'};
      TillStamp.stampProduct(p, created: true, now: at(9));
      expect(p[TillStamp.addedOnTillKey], 'Front');
      expect(p[TillStamp.addedOnTillIdKey], 'A');
      expect(p['addedAt'], at(9).toIso8601String());
      expect(p[TillStamp.updatedOnTillKey], 'Front');
    });

    test('a later edit on another till keeps who added it', () {
      final Map<String, dynamic> p = {'name': 'Tea'};
      TillStamp.stampProduct(p, created: true, now: at(9));
      TillStamp.debugTillName = 'Back';
      TillStamp.debugTillId = 'B';
      TillStamp.stampProduct(p, now: at(11));
      expect(p[TillStamp.addedOnTillKey], 'Front');
      expect(p[TillStamp.updatedOnTillKey], 'Back');
      expect(p[TillStamp.updatedOnTillIdKey], 'B');
      expect(p['updatedAt'], at(11).toIso8601String());
    });
  });

  Map<String, dynamic> sale(
    String receipt,
    String till,
    String tillId,
    double total, {
    String method = 'Cash',
    List<TenderPart>? split,
  }) {
    final Map<String, dynamic> s = {
      'receiptNumber': receipt,
      'completedAt': at(10).toIso8601String(),
      'paymentMethod': method,
      'grandTotal': total,
      'tax': 0.0,
      'taxRate': 0.0,
      'tillName': till,
      'tillId': tillId,
      'deviceId': 'dev-$tillId',
      'items': const [],
    };
    if (split != null) SalePayments.write(s, split);
    return s;
  }

  List<Map<String, dynamic>> history() => [
    sale('A1', 'Front', 'A', 40),
    sale('A2', 'Front', 'A', 60, method: 'Card'),
    {
      ...sale('B1', 'Back', 'B', 50),
      // Refunded on till A.
      'originalGrandTotal': 50.0,
      'grandTotal': 30.0,
      'receiptChain': [
        {
          'stage': 'PARTIAL REFUND #1',
          'date': at(14).toIso8601String(),
          'refundAmount': 20.0,
          'tillName': 'Front',
          'tillId': 'A',
        },
      ],
    },
    {
      ...sale('B2', 'Back', 'B', 25),
      'isVoided': true,
      'voidedAt': at(16).toIso8601String(),
      'voidedTillName': 'Back',
      'voidedTillId': 'B',
    },
    // Split: £30 cash + £20 card, on till B.
    sale(
      'B3',
      'Back',
      'B',
      50,
      split: const [TenderPart('Cash', 30), TenderPart('Card', 20)],
    ),
  ];

  EodSummary all() => summarizeDay(
    sales: history(),
    entries: const [],
    from: dayWindow(day).from,
    to: dayWindow(day).to,
  );

  group('Z report by till', () {
    test('sales on the selling till; refunds and voids on the processing '
        'till', () {
      final Map<String, TillBreakdown> by = {
        for (final TillBreakdown t in all().byTill) t.till: t,
      };
      final TillBreakdown front = by['Front']!;
      expect(front.saleCount, 2);
      expect(front.sales, 100);
      expect(front.refundCount, 1);
      expect(front.refunds, 20);
      expect(front.cash, 40 - 20);
      expect(front.net, 80);

      final TillBreakdown back = by['Back']!;
      expect(back.saleCount, 3, reason: 'the split sale counts once');
      expect(back.sales, 125);
      expect(back.voidCount, 1);
      expect(back.voids, 25);
      expect(back.cash, 50 + 25 + 30 - 25);
      expect(back.net, 100);
    });

    test('split tenders: one event per method, counted once', () {
      final EodSummary s = all();
      expect(s.saleCount, 5);
      expect(s.countOf(EodKind.sale), 5);
      expect(s.byMethod['Card'], 60 + 20);
      expect(s.cashTakings, 40 + 50 + 25 + 30 - 20 - 25);
      expect(s.netTakings, 180);
    });

    test('the printed report has a BY TILL section (all tills only)', () {
      final ReceiptData r = buildEodReport(all(), printedAt: at(20));
      final ReceiptSection byTill = r.sections.firstWhere(
        (x) => x.title == 'BY TILL',
      );
      final List<String> lines = [
        for (final ReceiptRow row in byTill.rows) '${row.label}|${row.value}',
      ];
      expect(lines, contains('Back|£100.00'));
      expect(lines, contains('Front|£80.00'));
      expect(lines, contains('  Sales (3)|£125.00'));
      expect(lines, contains('  Refunds (1)|-£20.00'));
      expect(lines, contains('  Voids (1)|-£25.00'));

      final EodSummary oneTill = summarizeDay(
        sales: history(),
        entries: const [],
        from: dayWindow(day).from,
        to: dayWindow(day).to,
        tillId: 'A',
        tillName: 'Front',
      );
      expect(
        buildEodReport(oneTill).sections.map((x) => x.title),
        isNot(contains('BY TILL')),
      );
    });

    test('an older refund to store credit takes no cash from the drawer', () {
      final Map<String, dynamic> s = {
        ...sale('C1', 'Front', 'A', 40),
        'receiptChain': [
          {
            'stage': 'REFUNDED',
            'date': at(12).toIso8601String(),
            'refundAmount': 40.0,
            'tillName': 'Front',
            'tillId': 'A',
            SalePayments.refundMethodKey: 'Store credit',
          },
        ],
      };
      final EodSummary sum = summarizeDay(
        sales: [s],
        entries: const [],
        from: dayWindow(day).from,
        to: dayWindow(day).to,
      );
      expect(sum.cashTakings, 40);
      expect(sum.byMethod['Store credit'], -40);
    });
  });

  group('shift cash (cash book)', () {
    test('a split sale and its void move each tender', () {
      final Map<String, dynamic> s = {
        ...sale(
          'D1',
          'Front',
          'A',
          100,
          split: const [TenderPart('Cash', 60), TenderPart('Card', 40)],
        ),
        'isVoided': true,
        'voidedAt': at(11).toIso8601String(),
      };
      final List<SaleMoneyEvent> e = saleMoneyEvents(s);
      double sum(String m) =>
          e.where((x) => x.method == m).fold(0.0, (t, x) => t + x.amount);
      expect(e, hasLength(4));
      expect(sum('Cash'), 0);
      expect(sum('Card'), 0);
      expect(
        e.where((x) => x.kind == SaleMoneyKind.voided).map((x) => x.amount),
        [-60, -40],
      );
    });
  });
}
