import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/members/barcode_numbers.dart';
import 'package:shopkeeper/members/member_codes.dart';
import 'package:shopkeeper/members/members_screen.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/printing/barcode_label.dart';
import 'package:shopkeeper/printing/receipt_printer.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/widgets/add_discount_sheet.dart';
import 'package:shopkeeper/widgets/add_product_sheet.dart';
import 'package:shopkeeper/widgets/edit_product_dialog.dart';
import 'package:shopkeeper/widgets/print_barcode_sheet.dart';

/// Digits from a fixed list, then repeats the last one.
class _ScriptedRandom implements Random {
  _ScriptedRandom(this.digits);
  final List<int> digits;
  int _i = 0;

  @override
  int nextInt(int max) =>
      digits[_i < digits.length ? _i++ : digits.length - 1] % max;

  @override
  bool nextBool() => false;

  @override
  double nextDouble() => 0;
}

/// Records codes instead of opening SMS / email apps.
class _FakeSender implements MemberCodeSender {
  final List<(MemberChannel, String, String)> sent = [];

  @override
  Future<String?> send(MemberChannel c, String address, String code) async {
    sent.add((c, address, code));
    return null;
  }
}

Map<String, dynamic> member({
  String name = 'Ann',
  String barcode = 'm-000000000001',
  String phone = '07700900123',
  String email = '',
  DateTime? joined,
  bool frozen = false,
}) => {
  Membership.idKey: 'id-$barcode',
  'barcode': barcode,
  'name': name,
  'phone': phone,
  'email': email,
  'frozen': frozen,
  'joinedAt': (joined ?? DateTime(2026, 1, 1)).toIso8601String(),
};

Map<String, dynamic> sale(
  String memberId,
  double total,
  DateTime at, {
  bool voided = false,
}) => {
  'memberId': memberId,
  'grandTotal': total,
  'completedAt': at,
  if (voided) 'isVoided': true,
};

Map<String, dynamic> soap({bool membersOnly = true}) => {
  'type': 'product',
  'name': 'Soap',
  'barcode': '501',
  'price': 10.0,
  'ogPrice': 5.0,
  'stock': 9,
  'quantity': 1,
  'isSelected': true,
  'discountType': 'percentages',
  'discountValue': 20,
  'membersOnly': membersOnly,
};

Future<void> pumpHost(
  WidgetTester tester,
  Widget Function(BuildContext) b,
) async {
  tester.view.physicalSize = const Size(700, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(
        body: Builder(builder: (c) => Center(child: b(c))),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder field(String labelStart) => find.byWidgetPredicate(
  (w) =>
      w is TextField && (w.decoration?.labelText ?? '').startsWith(labelStart),
);

void main() {
  late _FakeSender sender;

  setUp(() {
    Products.products.clear();
    Discounts.discounts.clear();
    Members.members.clear();
    History.historyNotifier.value = [];
    Cart.cart.clear();
    Cart.member = null;
    Membership.policy.value =
        // No activity rule: these tests aren't about auto-freezing.
        const MembershipPolicy(membershipOn: true, minSpend: 0);
    BarcodeNumbers.random = Random.secure();
    sender = _FakeSender();
    MemberCodes.sender = sender;
  });

  group('Barcode numbers', () {
    test('discounts get d-, members m-, products P-yyMMddHHmmss + 2', () {
      final String d = BarcodeNumbers.newDiscountCode();
      final String m = BarcodeNumbers.newMemberCode();
      final String p = BarcodeNumbers.newProductCode();
      expect(d, matches(RegExp(r'^d-\d{12}$')));
      expect(m, matches(RegExp(r'^m-\d{12}$')));
      expect(p, matches(RegExp(r'^P-\d{14}$')));
    });

    test('product code: P- + yyMMddHHmmss + 2 zero-padded random digits', () {
      final DateTime at = DateTime(2026, 3, 7, 9, 5, 4);
      expect(BarcodeNumbers.productStamp(at), '260307090504');
      BarcodeNumbers.random = _ScriptedRandom([7]);
      expect(BarcodeNumbers.newProductCode(at: at), 'P-26030709050407');
      BarcodeNumbers.random = _ScriptedRandom([0]);
      expect(BarcodeNumbers.newProductCode(at: at), 'P-26030709050400');
      BarcodeNumbers.random = _ScriptedRandom([99]);
      expect(BarcodeNumbers.newProductCode(at: at), 'P-26030709050499');
      // Year 2100 still gives two digits.
      expect(
        BarcodeNumbers.productStamp(DateTime(2100, 12, 31, 23, 59, 59)),
        '001231235959',
      );
    });

    test('a product code clash draws again, then moves to the next second', () {
      final DateTime at = DateTime(2026, 12, 9, 14, 5, 32);
      // Two quick adds in the same second, both drawing 07 first.
      Products.products.add({'barcode': 'p-26120914053207'}); // any case
      BarcodeNumbers.random = _ScriptedRandom([7, 7, 8]);
      expect(BarcodeNumbers.newProductCode(at: at), 'P-26120914053208');
      // All 100 codes in that second taken: the next second is used.
      final Set<String> full = {
        for (int i = 0; i < 100; i++)
          'p-261209140532${i.toString().padLeft(2, '0')}',
      };
      BarcodeNumbers.random = Random(1);
      expect(
        BarcodeNumbers.newProductCode(at: at, used: full),
        startsWith('P-261209140533'),
      );
    });

    test('a number used by a product, discount or member is never reused', () {
      Products.products.add({'barcode': 'P-26120914053211'});
      Discounts.discounts.add({'barcode': 'd-222222222222'});
      Members.members.add({'barcode': 'M-333333333333'});
      // The first draws collide; the generator keeps drawing.
      BarcodeNumbers.clock = () => DateTime(2026, 12, 9, 14, 5, 32);
      addTearDown(() => BarcodeNumbers.clock = DateTime.now);
      BarcodeNumbers.random = _ScriptedRandom([11, 44]);
      expect(BarcodeNumbers.newProductCode(), 'P-26120914053244');
      BarcodeNumbers.random = _ScriptedRandom([
        ...List.filled(12, 2),
        ...List.filled(12, 5),
      ]);
      expect(BarcodeNumbers.newDiscountCode(), 'd-555555555555');
      BarcodeNumbers.random = _ScriptedRandom([
        ...List.filled(12, 3),
        ...List.filled(12, 6),
      ]);
      expect(BarcodeNumbers.newMemberCode(), 'm-666666666666');
      expect(BarcodeNumbers.isTaken('m-333333333333'), isTrue);
    });

    test('reserved prefixes and discount validation', () {
      expect(BarcodeNumbers.productCodeProblem('d-123'), isNotNull);
      expect(BarcodeNumbers.productCodeProblem('M-123'), isNotNull);
      expect(BarcodeNumbers.productCodeProblem('5012345'), isNull);
      expect(BarcodeNumbers.discountCodeProblem('SUMMER10'), isNotNull);
      expect(BarcodeNumbers.discountCodeProblem('d-'), isNotNull);
      expect(BarcodeNumbers.discountCodeProblem('d-672903877892'), isNull);
      Products.products.add({'barcode': 'd-672903877892'});
      expect(
        BarcodeNumbers.discountCodeProblem('d-672903877892'),
        contains('already in use'),
      );
    });

    testWidgets('Add Discount generates a d- number and rejects others', (
      tester,
    ) async {
      final List<String> added = [];
      await pumpHost(
        tester,
        (context) => ElevatedButton(
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            builder: (_) => AddDiscountSheet(
              onAddDiscount: ({
                required name,
                required barcode,
                required minSpend,
                required discountType,
                required discountValue,
              }) => added.add(barcode),
            ),
          ),
          child: const Text('open'),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(field('Discount Name'), 'VIP');
      await tester.enterText(field('Discount Amount'), '5');
      await tester.enterText(field('Barcode'), 'VIP5');
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(added, isEmpty);
      expect(find.textContaining('start with "d-"'), findsOneWidget);

      await tester.enterText(field('Barcode'), '');
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(added.single, matches(RegExp(r'^d-\d{12}$')));
    });
  });

  group('Print barcode', () {
    test('label count defaults to 1 and is clamped', () {
      expect(BarcodeLabel.copiesFrom(''), 1);
      expect(BarcodeLabel.copiesFrom(null), 1);
      expect(BarcodeLabel.copiesFrom('0'), 1);
      expect(BarcodeLabel.copiesFrom('3'), 3);
      expect(BarcodeLabel.copiesFrom('5000'), BarcodeLabel.maxCopies);
    });

    test('thermal labels: one cut per copy', () {
      const BarcodeLabel label = BarcodeLabel(name: 'Soap', barcode: '501');
      int cuts(List<int> b) {
        int n = 0;
        for (int i = 0; i + 1 < b.length; i++) {
          if (b[i] == 0x1D && b[i + 1] == 0x56) n++;
        }
        return n;
      }

      expect(cuts(buildEscPosLabels(label)), 1);
      expect(cuts(buildEscPosLabels(label, copies: 3)), 3);
    });

    test('PDF labels build', () async {
      final bytes = await buildPdfLabels(
        const BarcodeLabel(name: 'Soap', barcode: 'd-672903877892'),
        copies: 2,
      );
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    });

    testWidgets('Edit Product opens Print barcode with 1 label', (
      tester,
    ) async {
      Products.products.add(soap(membersOnly: false));
      final List<int> printed = [];
      await pumpHost(
        tester,
        (context) => ElevatedButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => EditProductDialog(
              index: 0,
              isForCart: false,
              onStateChanged: () {},
              products: Products.products,
            ),
          ),
          child: const Text('open'),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('print-barcode-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('print-barcode-sheet')), findsOneWidget);
      // Name and barcode only: the price is not on the label.
      final Finder sheet = find.byKey(const Key('print-barcode-sheet'));
      expect(
        find.descendant(of: sheet, matching: find.text('Soap')),
        findsWidgets,
      );
      expect(
        find.descendant(of: sheet, matching: find.textContaining('10')),
        findsNothing,
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('print-count')))
            .controller!
            .text,
        '1',
      );
      expect(find.text('Print 1'), findsOneWidget);
      // The sheet's own printer hook is not reachable here; check the count
      // stepper instead.
      await tester.tap(find.byKey(const Key('print-count-plus')));
      await tester.pump();
      expect(find.text('Print 2'), findsOneWidget);
      expect(printed, isEmpty);
    });

    testWidgets('Print sends the chosen count', (tester) async {
      final List<int> printed = [];
      await pumpHost(
        tester,
        (context) => PrintBarcodeSheet(
          label: const BarcodeLabel(name: 'VIP', barcode: 'd-672903877892'),
          printer: (label, copies) async {
            printed.add(copies);
            return const PrintResult.ok('ok');
          },
        ),
      );
      await tester.enterText(find.byKey(const Key('print-count')), '4');
      await tester.pump();
      await tester.tap(find.byKey(const Key('print-barcode-confirm')));
      await tester.pumpAndSettle();
      expect(printed, [4]);
    });
  });

  group('Members-only discounts', () {
    test('no discount without a verified member; full discount with one', () {
      final Map<String, dynamic> line = soap();
      expect(ProductPricingHelper.lineDiscountAmount(line), 0);
      expect(ProductPricingHelper.computeCartTotals([line])['discounts'], 0);
      Membership.attachToCart(member());
      expect(ProductPricingHelper.lineDiscountAmount(line), 2);
      expect(ProductPricingHelper.computeCartTotals([line])['discounts'], 2);
    });

    test('an ordinary discount applies to everyone', () {
      expect(
        ProductPricingHelper.lineDiscountAmount(soap(membersOnly: false)),
        2,
      );
    });

    test('a completed sale keeps what was decided at checkout', () {
      Membership.attachToCart(member());
      final Map<String, dynamic> s = {
        'items': [soap()],
        'grandTotal': 8.0,
      };
      Membership.stampSale(s);
      expect(s['memberId'], 'id-m-000000000001');
      final Map line = (s['items'] as List).single as Map;
      expect(line['memberUnlocked'], isTrue);
      Membership.detachFromCart();
      expect(ProductPricingHelper.lineDiscountAmount(line), 2);

      final Map<String, dynamic> noMember = {
        'items': [soap()],
      };
      Membership.stampSale(noMember);
      expect(noMember.containsKey('memberId'), isFalse);
      final Map plain = (noMember['items'] as List).single as Map;
      Membership.attachToCart(member());
      expect(
        ProductPricingHelper.lineDiscountAmount(plain),
        0,
        reason: 'sold without a member',
      );
    });

    testWidgets('Add Product saves the Members-only toggle', (tester) async {
      await pumpHost(
        tester,
        (context) => ElevatedButton(
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            builder: (_) =>
                AddProductSheet(onAddProduct: (p) => Products.products.add(p)),
          ),
          child: const Text('open'),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Every customer gets this discount.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('members-only-toggle')));
      await tester.pump();
      await tester.enterText(field('Product Name'), 'Soap');
      await tester.enterText(field('Original Price'), '5');
      await tester.enterText(field('Selling Price'), '10');
      await tester.tap(find.text('Save Product'));
      await tester.pumpAndSettle();
      final Map p = Products.products.single as Map;
      expect(p['membersOnly'], isTrue);
      expect(p['barcode'], matches(RegExp(r'^P-\d{14}$')));
    });

    testWidgets('Add Product: blank barcode gets P-…, two quick adds differ, '
        'a typed barcode is kept', (tester) async {
      BarcodeNumbers.clock = () => DateTime(2026, 12, 9, 14, 5, 32);
      addTearDown(() => BarcodeNumbers.clock = DateTime.now);
      // Both adds draw 07 first: the second must draw again.
      BarcodeNumbers.random = _ScriptedRandom([7, 7, 7, 8]);
      Future<void> add(String name, {String barcode = ''}) async {
        await pumpHost(
          tester,
          (context) => ElevatedButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => AddProductSheet(
                onAddProduct: (p) => Products.products.add(p),
              ),
            ),
            child: const Text('open'),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.enterText(field('Product Name'), name);
        await tester.enterText(field('Original Price'), '5');
        await tester.enterText(field('Selling Price'), '10');
        if (barcode.isNotEmpty) {
          await tester.enterText(field('Barcode'), barcode);
        }
        await tester.tap(find.text('Save Product'));
        await tester.pumpAndSettle();
      }

      await add('Soap');
      await add('Shampoo');
      await add('Tea', barcode: '5012345678900');
      expect(
        [for (final p in Products.products) (p as Map)['barcode']],
        ['P-26120914053207', 'P-26120914053208', '5012345678900'],
      );
    });

    testWidgets('Add Product refuses d- and m- barcodes', (tester) async {
      await pumpHost(
        tester,
        (context) => ElevatedButton(
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            builder: (_) =>
                AddProductSheet(onAddProduct: (p) => Products.products.add(p)),
          ),
          child: const Text('open'),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(field('Barcode'), 'm-123456789012');
      await tester.enterText(field('Product Name'), 'Soap');
      await tester.enterText(field('Original Price'), '5');
      await tester.enterText(field('Selling Price'), '10');
      await tester.tap(find.text('Save Product'));
      await tester.pumpAndSettle();
      expect(Products.products, isEmpty);
      expect(find.textContaining('membership cards'), findsOneWidget);
    });
  });

  group('Membership policy', () {
    final DateTime now = DateTime(2026, 12, 1);
    const MembershipPolicy rule = MembershipPolicy(minSpend: 1500, months: 3);

    test('defaults: 1000 minimum spend over 3 months, the rule on', () {
      const MembershipPolicy d = MembershipPolicy();
      expect(d.minSpend, 1000);
      expect(d.months, 3);
      expect(d.autoFreezeOn, isTrue);
      expect(MembershipPolicy.defaultMinSpend, 1000);
      expect(MembershipPolicy.defaultMonths, 3);
      // A missing or broken saved policy also starts from the defaults.
      final MembershipPolicy fromEmpty = MembershipPolicy.fromJson(const {});
      expect(fromEmpty.minSpend, 1000);
      expect(fromEmpty.months, 3);
      // The 0 "rule off" still turns it off.
      expect(const MembershipPolicy(minSpend: 0).autoFreezeOn, isFalse);
    });

    test('periods: 1 to 12 months, labelled', () {
      expect(MembershipPolicy.periods, [for (int m = 1; m <= 12; m++) m]);
      expect(MembershipPolicy.periodLabel(1), '1 month');
      expect(MembershipPolicy.periodLabel(3), '3 months');
      expect(MembershipPolicy.periodLabel(12), '12 months');
    });

    test('the default rule judges Blue, Bronze and Gold cards alike: '
        'under 1000 in 3 months freezes, 1000 or more keeps it active', () {
      Membership.policy.value = const MembershipPolicy(membershipOn: true);
      for (final MemberTier tier in MemberTier.values) {
        final Map<String, dynamic> m = member(barcode: 'm-${tier.name}')
          ..['tier'] = tier.name;
        final String id = m[Membership.idKey];
        expect(
          Membership.statusOf(
            m,
            sales: [sale(id, 999.99, DateTime(2026, 10, 1))],
            now: now,
          ),
          MemberStatus.autoFrozen,
          reason: '${tier.name} under 1000',
        );
        expect(
          Membership.statusOf(
            m,
            sales: [
              sale(id, 600, DateTime(2026, 10, 1)),
              sale(id, 400, DateTime(2026, 11, 20)),
            ],
            now: now,
          ),
          MemberStatus.active,
          reason: '${tier.name} 1000 in 3 months',
        );
        // Spend older than 3 months doesn't count.
        expect(
          Membership.statusOf(
            m,
            sales: [sale(id, 5000, DateTime(2026, 8, 1))],
            now: now,
          ),
          MemberStatus.autoFrozen,
          reason: '${tier.name} spend too old',
        );
      }
    });

    for (final int months in [1, 2, 7, 12]) {
      test('a $months-month period counts exactly $months months', () {
        final MembershipPolicy p = MembershipPolicy(
          minSpend: 100,
          months: months,
        );
        final Map<String, dynamic> m = member(joined: DateTime(2020));
        final String id = m[Membership.idKey];
        // Just inside the window, then just outside it.
        final DateTime inside = DateTime(2026, 12 - months, 2);
        final DateTime outside = DateTime(
          2026,
          12 - months,
          1,
        ).subtract(const Duration(days: 1));
        expect(
          Membership.statusOf(
            m,
            rule: p,
            sales: [sale(id, 100, inside)],
            now: now,
          ),
          MemberStatus.active,
        );
        expect(
          Membership.statusOf(
            m,
            rule: p,
            sales: [sale(id, 100, outside)],
            now: now,
          ),
          MemberStatus.autoFrozen,
        );
      });
    }

    test('saved policies load as saved (any 1–12 period, 0 = off)', () {
      for (final int months in MembershipPolicy.periods) {
        final MembershipPolicy p = MembershipPolicy.fromJson({
          'minSpend': 250,
          'months': months,
        });
        expect(p.months, months);
        expect(p.minSpend, 250);
      }
      final MembershipPolicy off = MembershipPolicy.fromJson({
        'minSpend': 0,
        'months': 6,
      });
      expect(off.minSpend, 0, reason: 'an owner who turned it off');
      expect(off.autoFreezeOn, isFalse);
      // Out of range: the default period.
      for (final dynamic bad in [0, 13, -1, 'x']) {
        expect(
          MembershipPolicy.fromJson({'minSpend': 1, 'months': bad}).months,
          3,
        );
      }
    });

    test('low spend over the period freezes the card automatically', () {
      final Map<String, dynamic> m = member();
      final List sales = [
        sale(m[Membership.idKey], 1000, DateTime(2026, 11, 1)),
        sale(m[Membership.idKey], 900, DateTime(2026, 6, 1)), // too old
        sale(m[Membership.idKey], 900, DateTime(2026, 11, 2), voided: true),
      ];
      expect(
        Membership.recentSpend(m, rule: rule, sales: sales, now: now),
        1000,
      );
      expect(
        Membership.statusOf(m, rule: rule, sales: sales, now: now),
        MemberStatus.autoFrozen,
      );
      sales.add(sale(m[Membership.idKey], 600, DateTime(2026, 10, 1)));
      expect(
        Membership.statusOf(m, rule: rule, sales: sales, now: now),
        MemberStatus.active,
      );
    });

    test('6 months counts older sales too', () {
      final Map<String, dynamic> m = member();
      final List sales = [
        sale(m[Membership.idKey], 1500, DateTime(2026, 7, 1)),
      ];
      expect(
        Membership.statusOf(m, rule: rule, sales: sales, now: now),
        MemberStatus.autoFrozen,
      );
      expect(
        Membership.statusOf(
          m,
          rule: rule.copyWith(months: 6),
          sales: sales,
          now: now,
        ),
        MemberStatus.active,
      );
    });

    test('a new or just unfrozen card gets a full period', () {
      final Map<String, dynamic> fresh = member(joined: DateTime(2026, 11, 1));
      expect(
        Membership.statusOf(fresh, rule: rule, sales: const [], now: now),
        MemberStatus.active,
      );
      final Map<String, dynamic> old = member();
      expect(
        Membership.statusOf(old, rule: rule, sales: const [], now: now),
        MemberStatus.autoFrozen,
      );
      Membership.setFrozen(old, false, now: DateTime(2026, 11, 20));
      expect(
        Membership.statusOf(old, rule: rule, sales: const [], now: now),
        MemberStatus.active,
      );
      Membership.setFrozen(old, true);
      expect(
        Membership.statusOf(old, rule: rule, sales: const [], now: now),
        MemberStatus.frozen,
      );
    });

    test('policy round-trips and is stamped newer on every change', () {
      Membership.setPolicy(minSpend: 1500, months: 6);
      final MembershipPolicy saved = Membership.policy.value;
      expect(MembershipPolicy.decode(saved.encode()), saved);
      Membership.setPolicy(minSpend: 10, months: 3);
      expect(
        Membership.policy.value.updatedAt.isAfter(saved.updatedAt),
        isTrue,
      );
      for (final int months in MembershipPolicy.periods) {
        Membership.setPolicy(minSpend: 10, months: months);
        expect(Membership.policy.value.months, months);
        expect(
          MembershipPolicy.decode(Membership.policy.value.encode())!.months,
          months,
        );
      }
      Membership.setPolicy(minSpend: 10, months: 13);
      expect(Membership.policy.value.months, 3, reason: 'only 1 to 12');
    });

    Future<void> openPolicy(WidgetTester tester) async {
      await pumpHost(
        tester,
        (context) => ElevatedButton(
          onPressed: () => showMembershipPolicyDialog(context),
          child: const Text('open'),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> pickPeriod(WidgetTester tester, int months) async {
      await tester.tap(find.byType(DropdownButton<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(MembershipPolicy.periodLabel(months)).last);
      await tester.pumpAndSettle();
    }

    testWidgets('a new store\'s policy dialog starts at 1000 and 3 months, '
        'and the period dropdown offers 1 to 12 months', (tester) async {
      Membership.policy.value = const MembershipPolicy(membershipOn: true);
      await openPolicy(tester);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('policy-min-spend')))
            .controller!
            .text,
        '1000',
      );
      final DropdownButton<int> period = tester.widget<DropdownButton<int>>(
        find.descendant(
          of: find.byKey(const Key('policy-period')),
          matching: find.byType(DropdownButton<int>),
        ),
      );
      expect(period.value, 3);
      expect(period.items!.map((i) => i.value), [
        for (int m = 1; m <= 12; m++) m,
      ]);
      expect(find.text('3 months'), findsOneWidget);

      // All twelve, labelled, in the open menu.
      await tester.tap(find.byType(DropdownButton<int>));
      await tester.pumpAndSettle();
      for (final int m in MembershipPolicy.periods) {
        expect(
          find.text(MembershipPolicy.periodLabel(m)),
          findsWidgets,
          reason: MembershipPolicy.periodLabel(m),
        );
      }
      expect(find.text('1 month'), findsWidgets);
      await tester.tap(find.text('3 months').last);
      await tester.pumpAndSettle();

      // Saving untouched keeps the defaults.
      await tester.tap(find.byKey(const Key('policy-save')));
      await tester.pumpAndSettle();
      expect(Membership.policy.value.minSpend, 1000);
      expect(Membership.policy.value.months, 3);
    });

    testWidgets('policy dialog saves minimum spend and any 1–12 period', (
      tester,
    ) async {
      for (final (double min, int months) in [(1500.0, 1), (250.0, 12)]) {
        await openPolicy(tester);
        await tester.enterText(
          find.byKey(const Key('policy-min-spend')),
          min.toStringAsFixed(0),
        );
        await pickPeriod(tester, months);
        await tester.tap(find.byKey(const Key('policy-save')));
        await tester.pumpAndSettle();
        expect(Membership.policy.value.minSpend, min);
        expect(Membership.policy.value.months, months);
      }
    });

    testWidgets('an existing policy opens with its own values, not the '
        'defaults', (tester) async {
      Membership.policy.value = const MembershipPolicy(
        membershipOn: true,
        minSpend: 0,
        months: 7,
      );
      await openPolicy(tester);
      expect(
        tester
            .widget<DropdownButton<int>>(
              find.descendant(
                of: find.byKey(const Key('policy-period')),
                matching: find.byType(DropdownButton<int>),
              ),
            )
            .value,
        7,
      );
      expect(find.text('7 months'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('policy-min-spend')))
            .controller!
            .text,
        '',
        reason: '0 (rule off) shows empty, as before',
      );
      await tester.tap(find.byKey(const Key('policy-save')));
      await tester.pumpAndSettle();
      expect(Membership.policy.value.minSpend, 0);
      expect(Membership.policy.value.months, 7);
    });
  });

  group('Registering a member', () {
    Future<void> openRegister(WidgetTester tester) async {
      await pumpHost(
        tester,
        (context) => ElevatedButton(
          onPressed: () => registerMember(context),
          child: const Text('open'),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> fill(
      WidgetTester tester, {
      String phone = '',
      String email = '',
    }) async {
      await tester.enterText(find.byKey(const Key('member-name')), 'Ann Lee');
      await tester.enterText(find.byKey(const Key('member-phone')), phone);
      await tester.enterText(find.byKey(const Key('member-email')), email);
      await tester.tap(find.byKey(const Key('member-submit')));
      await tester.pumpAndSettle();
    }

    Future<void> enterCode(WidgetTester tester, String code) async {
      await tester.enterText(find.byKey(const Key('member-code-field')), code);
      await tester.tap(find.byKey(const Key('member-code-confirm')));
      await tester.pumpAndSettle();
    }

    testWidgets('phone only: code goes by text, card is created', (
      tester,
    ) async {
      await openRegister(tester);
      final String card = tester
          .widget<Text>(find.byKey(const Key('new-member-card')))
          .data!
          .replaceFirst('Card ', '');
      expect(card, matches(RegExp(r'^m-\d{12}$')));
      await fill(tester, phone: '07700 900123');
      // A phone gets the chooser (SMS / WhatsApp / QR); SMS here.
      expect(find.byKey(const Key('member-channel-chooser')), findsOneWidget);
      expect(find.byKey(const Key('channel-email')), findsNothing);
      await tester.tap(find.byKey(const Key('channel-phone')));
      await tester.pumpAndSettle();
      expect(sender.sent.single.$1, MemberChannel.phone);
      expect(sender.sent.single.$2, '07700 900123');
      expect(Members.members, isEmpty, reason: 'not before the code');
      await enterCode(tester, '000000x');
      expect(find.byKey(const Key('member-code-error')), findsOneWidget);
      await enterCode(tester, sender.sent.single.$3);
      final Map m = Members.members.single as Map;
      expect(m['barcode'], card);
      expect(m['verifiedVia'], 'phone');
    });

    testWidgets('email only: code goes by email', (tester) async {
      await openRegister(tester);
      await fill(tester, email: 'ann@example.com');
      expect(find.byKey(const Key('member-channel-chooser')), findsNothing);
      expect(sender.sent.single.$1, MemberChannel.email);
      expect(sender.sent.single.$2, 'ann@example.com');
      await enterCode(tester, sender.sent.single.$3);
      final Map m = Members.members.single as Map;
      expect(m['verifiedVia'], 'email');
      expect(m['email'], 'ann@example.com');
    });

    testWidgets('both: the member chooses phone or email', (tester) async {
      await openRegister(tester);
      await fill(tester, phone: '07700900123', email: 'ann@example.com');
      expect(find.byKey(const Key('member-channel-chooser')), findsOneWidget);
      expect(find.text('Send via SMS'), findsOneWidget);
      expect(find.text('Send via Email'), findsOneWidget);
      expect(sender.sent, isEmpty);
      await tester.tap(find.byKey(const Key('channel-email')));
      await tester.pumpAndSettle();
      expect(sender.sent.single.$1, MemberChannel.email);
      await enterCode(tester, sender.sent.single.$3);
      final Map m = Members.members.single as Map;
      expect(m['phone'], '07700900123');
      expect(m['email'], 'ann@example.com');
    });

    testWidgets('needs a name and a phone or email', (tester) async {
      await openRegister(tester);
      await fill(tester);
      expect(find.textContaining('phone number, an email'), findsOneWidget);
      expect(sender.sent, isEmpty);
    });

    testWidgets('one member per phone number and per email', (tester) async {
      Members.members.add(
        member(phone: '+44 7700 900123', email: 'Ann@Example.com'),
      );
      await openRegister(tester);
      await fill(tester, phone: '+447700900123', email: 'ann@example.com');
      expect(find.textContaining('this phone number already'), findsOneWidget);
      expect(find.textContaining('this email address already'), findsOneWidget);
      expect(sender.sent, isEmpty);
    });

    test('validation', () {
      expect(Membership.validate(name: '', phone: ''), [
        'Enter the member\'s name.',
        'Enter a phone number, an email address, or both.',
      ]);
      expect(
        Membership.validate(name: 'Ann', phone: 'abc'),
        contains('The phone number doesn\'t look right.'),
      );
      expect(
        Membership.validate(name: 'Ann', phone: '', email: 'ann@'),
        contains('The email address doesn\'t look right.'),
      );
      // Numbers without a country code are fine for sms: links.
      expect(Membership.validate(name: 'Ann', phone: '07700900123'), isEmpty);
      expect(
        Membership.validate(name: 'Ann', phone: '', email: 'ann@example.com'),
        isEmpty,
      );
    });
  });

  group('See members', () {
    Future<void> openList(WidgetTester tester) async {
      await pumpHost(
        tester,
        (context) => ElevatedButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const MembersScreen()),
          ),
          child: const Text('open'),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('search by name, card, phone or email; freeze and delete', (
      tester,
    ) async {
      Members.members.addAll([
        member(name: 'Ann', barcode: 'm-000000000001'),
        member(
          name: 'Bob',
          barcode: 'm-000000000002',
          phone: '07700900456',
          email: 'bob@shop.co',
        ),
      ]);
      await openList(tester);
      expect(find.text('Ann'), findsOneWidget);
      expect(find.text('Bob'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('member-search')), 'bob');
      await tester.pump();
      expect(find.text('Ann'), findsNothing);
      await tester.enterText(
        find.byKey(const Key('member-search')),
        '000000000001',
      );
      await tester.pump();
      expect(find.text('Ann'), findsOneWidget);
      expect(find.text('Bob'), findsNothing);
      await tester.enterText(find.byKey(const Key('member-search')), '0123');
      await tester.pump();
      expect(find.text('Ann'), findsOneWidget, reason: 'by phone');
      expect(find.text('Bob'), findsNothing);
      await tester.enterText(find.byKey(const Key('member-search')), 'bob@');
      await tester.pump();
      expect(find.text('Bob'), findsOneWidget, reason: 'by email');
      expect(find.text('Ann'), findsNothing);
      await tester.enterText(find.byKey(const Key('member-search')), '');
      await tester.pump();

      await tester.tap(find.byKey(const Key('freeze-m-000000000001')));
      await tester.pump();
      expect(find.textContaining('Frozen'), findsOneWidget);
      expect((Members.members.first as Map)['frozen'], isTrue);
      await tester.tap(find.byKey(const Key('freeze-m-000000000001')));
      await tester.pump();
      expect((Members.members.first as Map)['frozen'], isFalse);

      await tester.tap(find.byKey(const Key('delete-m-000000000001')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm-delete-member')));
      await tester.pumpAndSettle();
      expect(Members.members, hasLength(1));
      expect((Members.members.single as Map)['name'], 'Bob');
    });
  });

  group('Member card at checkout', () {
    Future<void> openCheckout(WidgetTester tester, String code) async {
      await pumpHost(
        tester,
        (context) => ElevatedButton(
          onPressed: () => applyMemberCard(context, code),
          child: const Text('scan'),
        ),
      );
      await tester.tap(find.text('scan'));
      await tester.pumpAndSettle();
    }

    Future<void> enterCode(WidgetTester tester) async {
      await tester.enterText(
        find.byKey(const Key('member-code-field')),
        sender.sent.single.$3,
      );
      await tester.tap(find.byKey(const Key('member-code-confirm')));
      await tester.pumpAndSettle();
    }

    testWidgets('a frozen card is refused with a warning', (tester) async {
      Members.members.add(member(frozen: true));
      await openCheckout(tester, 'm-000000000001');
      expect(find.byKey(const Key('member-warning')), findsOneWidget);
      expect(find.textContaining('frozen'), findsOneWidget);
      expect(sender.sent, isEmpty);
      expect(Cart.member, isNull);
    });

    testWidgets('an unknown or deleted card is refused', (tester) async {
      await openCheckout(tester, 'm-999999999999');
      expect(find.textContaining('No membership card'), findsOneWidget);
      expect(Cart.member, isNull);
    });

    testWidgets('phone only: Send via SMS, the code goes by text', (
      tester,
    ) async {
      Members.members.add(member());
      await openCheckout(tester, 'M-000000000001');
      expect(find.byKey(const Key('member-channel-chooser')), findsOneWidget);
      await tester.tap(find.byKey(const Key('channel-phone')));
      await tester.pumpAndSettle();
      expect(sender.sent.single.$1, MemberChannel.phone);
      await enterCode(tester);
      expect(Cart.member?['name'], 'Ann');
      expect(find.byKey(const Key('member-ok')), findsOneWidget);
      expect(ProductPricingHelper.lineDiscountAmount(soap()), 2);
    });

    testWidgets('phone and email: the customer chooses', (tester) async {
      Members.members.add(member(email: 'ann@example.com'));
      await openCheckout(tester, 'm-000000000001');
      expect(find.byKey(const Key('member-channel-chooser')), findsOneWidget);
      await tester.tap(find.byKey(const Key('channel-email')));
      await tester.pumpAndSettle();
      expect(sender.sent.single.$1, MemberChannel.email);
      expect(sender.sent.single.$2, 'ann@example.com');
      await enterCode(tester);
      expect(Cart.member?['name'], 'Ann');
    });

    testWidgets('a card with no phone or email can\'t be confirmed', (
      tester,
    ) async {
      Members.members.add(member(phone: ''));
      await openCheckout(tester, 'm-000000000001');
      expect(find.textContaining('no phone or email'), findsOneWidget);
      expect(sender.sent, isEmpty);
      expect(Cart.member, isNull);
    });

    testWidgets('cancelling the code leaves the sale without a member', (
      tester,
    ) async {
      Members.members.add(member());
      await openCheckout(tester, 'm-000000000001');
      await tester.tap(find.byKey(const Key('channel-phone')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(Cart.member, isNull);
    });
  });

  test('codes expire and lock after too many wrong tries', () {
    final PendingCode code = PendingCode('123456');
    for (int i = 0; i < MemberCodes.maxAttempts - 1; i++) {
      expect(code.check('000000'), isNotNull);
    }
    expect(code.check('000000'), contains('Too many'));
    expect(code.check('123456'), contains('Too many'));
    final PendingCode old = PendingCode(
      '123456',
      sentAt: DateTime.now().subtract(const Duration(minutes: 11)),
    );
    expect(old.check('123456'), contains('expired'));
  });
}
