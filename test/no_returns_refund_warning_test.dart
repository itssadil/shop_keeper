// History → Refund/Replace warns first when the store accepts no returns
// (Store setting "No returns accepted"); the user may still go ahead as an
// exception.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/screens/history_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    Currencies.selectByCode('GBP');
    History.historyNotifier.value = [
      {
        'receiptNumber': 'DM-0001',
        // Sold today: well inside any return period.
        'completedAt': DateTime.now(),
        'items': [
          {'name': 'Soap', 'barcode': 'S1', 'price': 2.0, 'quantity': 1},
        ],
        'subtotal': 2.0,
        'tax': 0.0,
        'grandTotal': 2.0,
        'paymentMethod': 'Cash',
      },
    ];
  });
  tearDown(() {
    History.historyNotifier.value = [];
    StoreProfileState.notifier.value = const StoreProfile();
  });

  Future<void> openRefund(
    WidgetTester tester, {
    required bool noReturns,
  }) async {
    StoreProfileState.notifier.value = StoreProfile(
      name: 'Corner Shop',
      returnDays: 30,
      noReturns: noReturns,
      setupComplete: true,
    );
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(body: HistoryScreen()),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('DM-0001'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Refund/Replace'));
    await tester.pumpAndSettle();
  }

  final Finder warning = find.byKey(const Key('no-returns-warning'));
  final Finder refundDialog = find.text('Refund / Replace');

  testWidgets('no returns: warns; Cancel stops the refund', (tester) async {
    await openRefund(tester, noReturns: true);
    expect(warning, findsOneWidget);
    expect(find.text('No returns accepted'), findsOneWidget);
    expect(
      find.textContaining('Your store does not accept returns'),
      findsOneWidget,
    );
    expect(refundDialog, findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(warning, findsNothing);
    expect(refundDialog, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no returns: Continue anyway opens Refund / Replace', (
    tester,
  ) async {
    await openRefund(tester, noReturns: true);
    await tester.tap(find.text('Continue anyway'));
    await tester.pumpAndSettle();
    expect(warning, findsNothing);
    expect(refundDialog, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('returns accepted, inside the period: no warning', (
    tester,
  ) async {
    await openRefund(tester, noReturns: false);
    expect(warning, findsNothing);
    expect(find.byKey(const Key('outside-return-period')), findsNothing);
    expect(refundDialog, findsOneWidget);
  });
}
