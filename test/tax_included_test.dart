import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/screens/store_profile_setup_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/widgets/receipt_view.dart';

/// "VAT / Tax included in product price" (on by default).
void main() {
  Map<String, dynamic> line(String name, double price, int qty) => {
    'type': 'product',
    'name': name,
    'barcode': name.toLowerCase(),
    'price': price,
    'discountType': 'amount',
    'discountValue': 0,
    'quantity': qty,
    'stock': 10,
    'isSelected': true,
  };

  group('setting', () {
    test('on by default, also for stores saved before it existed', () {
      expect(const StoreProfile().taxIncluded, isTrue);
      expect(StoreProfile.fromJson(const {'name': 'Old'}).taxIncluded, isTrue);
    });

    test('off is saved and read back', () {
      final StoreProfile off = const StoreProfile().copyWith(
        taxIncluded: false,
      );
      expect(off.toJson()['taxIncluded'], isFalse);
      expect(StoreProfile.fromJson(off.toJson()).taxIncluded, isFalse);
    });
  });

  group('math', () {
    final List cart = [line('Shoes', 50, 2)];

    test('included: total stays at the prices, tax is taken out of it', () {
      final t = ProductPricingHelper.computeTotals(
        cart,
        (_) => true,
        taxRate: 0.08,
        taxIncluded: true,
      );
      expect(t['subtotal'], 100);
      expect(t['grandTotal'], 100);
      expect(t['tax'], closeTo(100 - 100 / 1.08, 1e-9)); // 7.41
    });

    test('not included: tax is added on top', () {
      final t = ProductPricingHelper.computeTotals(
        cart,
        (_) => true,
        taxRate: 0.08,
        taxIncluded: false,
      );
      expect(t['tax'], closeTo(8, 1e-9));
      expect(t['grandTotal'], closeTo(108, 1e-9));
    });

    test('a 0% rate has no tax either way', () {
      expect(ProductPricingHelper.includedTax(100, 0), 0);
    });

    test('labels', () {
      expect(
        ProductPricingHelper.taxLineLabel(0.08, included: true),
        'VAT (8%) included',
      );
      expect(
        ProductPricingHelper.taxLineLabel(0.08, included: false),
        'VAT (8%)',
      );
      expect(
        ProductPricingHelper.taxLineLabel(0.075, included: true, word: 'Tax'),
        'Tax (7.5%) included',
      );
    });

    test('a partial refund rebuilds inclusive totals without a discount', () {
      final List lines = ProductPricingHelper.withPaidAmounts(
        [line('Shoes', 50, 1)],
        grandTotal: 50,
        tax: ProductPricingHelper.includedTax(50, 0.08),
      );
      final t = ProductPricingHelper.totalsFromPaidLines(
        lines,
        taxIncluded: true,
      );
      expect(t['grandTotal'], 50);
      expect(t['discounts'], 0);
      expect(t['tax'], closeTo(3.70, 0.001));
    });

    test('a new product in a replacement costs its shelf price', () {
      final Map stamped = ProductPricingHelper.stampAtCurrentPrice(
        line('Hat', 20, 1),
        taxRate: 0.08,
        taxIncluded: true,
      );
      expect(stamped[ProductPricingHelper.paidUnitPriceKey], 20);
      expect(
        stamped[ProductPricingHelper.paidUnitTaxKey],
        closeTo(20 - 20 / 1.08, 1e-9),
      );
    });
  });

  group('receipts', () {
    Map<String, dynamic> sale({bool? included}) => {
      'receiptNumber': 'TS1',
      'items': [line('Shoes', 50, 2)],
      'subtotal': 100.0,
      'discounts': 0.0,
      'tax': included == true ? 7.41 : 8.0,
      'taxRate': 0.08,
      'taxIncluded': ?included,
      'grandTotal': included == true ? 100.0 : 108.0,
      'amountTendered': 120.0,
      'paymentMethod': 'Cash',
    };

    test('"VAT (8%) included" on screen data and both paper widths', () {
      final ReceiptData r = ReceiptData.fromSale(sale(included: true));
      final ReceiptRow vat = r.totals.last;
      expect(vat.label, 'VAT (8%) included');
      expect(vat.value, '7.41');
      expect(r.grandTotal.value, endsWith('100.00'));
      for (final PaperWidth paper in PaperWidth.values) {
        final String text = String.fromCharCodes(buildEscPosReceipt(r, paper));
        expect(text, contains('VAT (8%) included'));
      }
    });

    test('tax on top, and older sales without the flag: "VAT (8%)"', () {
      for (final bool? included in [false, null]) {
        final ReceiptData r = ReceiptData.fromSale(sale(included: included));
        expect(r.totals.last.label, 'VAT (8%)');
        expect(r.grandTotal.value, endsWith('108.00'));
        final String text = String.fromCharCodes(
          buildEscPosReceipt(r, PaperWidth.mm58),
        );
        expect(text, isNot(contains('included')));
      }
    });

    testWidgets('the on-screen receipt shows the included label', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ReceiptView(
                data: ReceiptData.fromSale(sale(included: true)),
              ),
            ),
          ),
        ),
      );
      expect(find.text('VAT (8%) included'), findsOneWidget);
    });
  });

  group('checkout', () {
    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<Map> checkout(WidgetTester tester, {required bool included}) async {
      SharedPreferences.setMockInitialValues({});
      await LocalStore.instance.init();
      StoreProfileState.notifier.value = StoreProfile(
        receiptPrefix: 'TS',
        taxPercent: 10,
        taxIncluded: included,
        setupComplete: true,
      );
      Currencies.selectByCode('GBP');
      Products.products
        ..clear()
        ..add({...line('Shoes', 50, 1), 'quantity': 1, 'isSelected': false});
      Discounts.discounts.clear();
      History.historyNotifier.value = [];
      Cart.cart
        ..clear()
        ..add(line('Shoes', 50, 2));
      Cart.defaultDiscountApplied = false;
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: HomeScreen()),
        ),
      );
      await settle(tester);
      expect(
        find.text(included ? 'Tax (10%) included' : 'Tax (10%)'),
        findsOneWidget,
      );
      final Finder pay = find.text('Print Receipt & Complete Sale');
      await tester.ensureVisible(pay);
      await tester.tap(pay);
      await settle(tester);
      await tester.tap(find.text('Done'));
      await settle(tester);
      return History.historyNotifier.value.single as Map;
    }

    testWidgets('included: £100 paid, tax inside it, saved as inclusive', (
      tester,
    ) async {
      final Map sale = await checkout(tester, included: true);
      expect(sale['taxIncluded'], isTrue);
      expect(sale['grandTotal'], closeTo(100, 0.001));
      expect(sale['tax'], closeTo(100 - 100 / 1.1, 0.001));
      expect(
        ReceiptData.fromSale(sale).totals.last.label,
        'VAT (10%) included',
      );
      // The receipt keeps its mode after the store setting changes.
      StoreProfileState.notifier.value = StoreProfileState.current.copyWith(
        taxIncluded: false,
      );
      expect(
        ReceiptData.fromSale(sale).totals.last.label,
        'VAT (10%) included',
      );
    });

    testWidgets('not included: £110 paid, saved as exclusive', (tester) async {
      final Map sale = await checkout(tester, included: false);
      expect(sale['taxIncluded'], isFalse);
      expect(sale['grandTotal'], closeTo(110, 0.001));
      expect(sale['tax'], closeTo(10, 0.001));
      expect(ReceiptData.fromSale(sale).totals.last.label, 'VAT (10%)');
    });
  });

  testWidgets('Edit Profile: checked by default, toggles and saves', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile(
      name: 'Corner Shop',
      setupComplete: true,
    );
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const StoreProfileSetupScreen(isEditing: true),
      ),
    );
    await tester.pumpAndSettle();
    CheckboxListTile box() =>
        tester.widget<CheckboxListTile>(find.byKey(const Key('tax-included')));
    expect(box().value, isTrue);
    expect(find.text('VAT / Tax included in product price'), findsOneWidget);

    await tester.tap(find.byKey(const Key('tax-included')));
    await tester.pump();
    expect(box().value, isFalse);
    expect(
      tester.widget<Text>(find.byKey(const Key('tax-included-help'))).data,
      contains('added on top'),
    );

    await tester.ensureVisible(find.text('Save changes'));
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(StoreProfileState.current.taxIncluded, isFalse);
    expect(
      StoreProfile.fromJson(StoreProfileState.current.toJson()).taxIncluded,
      isFalse,
    );
  });
}
