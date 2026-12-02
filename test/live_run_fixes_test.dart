import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/branding/brand.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/screens/history_screen.dart';
import 'package:shopkeeper/screens/profile_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_promo_helper.dart';
import 'package:shopkeeper/widgets/receipt_view.dart';

/// Fixes found while running the app on the Android emulator.
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    Currencies.selectByCode('GBP');
    Cart.member = null;
    History.historyNotifier.value = [];
    Membership.policy.value = const MembershipPolicy(membershipOn: true);
  });

  test('the fixed-amount discount label uses the store currency', () {
    expect(ProductPromoHelper.discountLabelForOption(1), 'Discount (£)');
    Currencies.selectByCode('USD');
    expect(ProductPromoHelper.discountLabelForOption(1), r'Discount ($)');
  });

  group('Brand name override', () {
    tearDown(Brand.reset);

    test('deleting config/brand brings the built-in name back', () async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      await db.collection('config').doc('brand').set({'name': 'Live'});
      await Brand.load(db);
      expect(Brand.name, 'Live');
      await db.collection('config').doc('brand').delete();
      await Brand.load(db);
      expect(Brand.name, Brand.defaultName);
    });
  });

  testWidgets('Appearance labels stay on one line on a 360 px phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    StoreProfileState.notifier.value = const StoreProfile(
      name: 'Demo Corner Shop',
      setupComplete: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(body: ProfileScreen()),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.scrollUntilVisible(find.text('System'), 300);
    final Text system = tester.widget<Text>(find.text('System'));
    expect(system.maxLines, 1);
    expect(system.softWrap, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('receipt amounts sit at the right edge', (tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final ReceiptData data = ReceiptData.fromSale({
      'receiptNumber': 'R-1',
      'completedAt': DateTime(2026, 12, 2, 14),
      'items': [
        {'name': 'LED TV', 'price': 100.0, 'quantity': 1},
      ],
      'subtotal': 100.0,
      'tax': 0.0,
      'grandTotal': 100.0,
      'amountTendered': 100.0,
      'memberName': 'Ann',
      'memberTier': 'gold',
      'memberCard': 'm-071231446248',
    }, currencySymbol: '£');
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(child: ReceiptView(data: data)),
        ),
      ),
    );
    final double subtotalRight = tester
        .getTopRight(find.text('100.00').first)
        .dx;
    final double tillRight = tester.getTopRight(find.text('R-1')).dx;
    expect(subtotalRight, closeTo(tillRight, 1));
    // The long member value wraps rather than overflowing.
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Ann · Gold'), findsOneWidget);
  });

  testWidgets('Sales History shows the member and the tier discount', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final Map<String, dynamic> line = {
      'name': 'LED TV',
      'barcode': 'TV1',
      'price': 2540.0,
      'quantity': 1,
      'discountType': 'percentages',
      'discountValue': 10,
      'membersOnly': true,
      'memberUnlocked': true,
      'memberTier': 'gold',
      'memberExtraPercent': 10.0,
    };
    History.historyNotifier.value = [
      {
        'id': 's1',
        'receiptNumber': 'DM-0002',
        'receiptBarcode': '0002',
        'completedAt': DateTime(2026, 12, 2, 14, 50),
        'items': [line],
        'subtotal': 2540.0,
        'discounts': 508.0,
        'tax': 0.0,
        'grandTotal': 2032.0,
        'paymentMethod': 'Cash',
        'memberId': 'id-ann',
        'memberName': 'Ann',
        'memberTier': 'gold',
        'memberCard': 'm-071231446248',
      },
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(body: HistoryScreen()),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.ensureVisible(find.text('DM-0002'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DM-0002'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('history-member'))).data,
      'Member: Ann · Gold (m-071231446248)',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('history-tier-discount'))).data,
      '  Gold Discount (-20%)',
    );
  });
}
