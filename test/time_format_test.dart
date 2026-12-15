// Time format (12hr / 24hr): a store setting on Edit store details that
// decides how every time is written on receipts and across the app.
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cart/unknown_items_ui.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/cashbook/cashbook_math.dart';
import 'package:shopkeeper/cashbook/shift_report.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/print_html.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/reports/reports_screen.dart';
import 'package:shopkeeper/screens/cashbook_screen.dart';
import 'package:shopkeeper/screens/history_screen.dart';
import 'package:shopkeeper/screens/store_profile_setup_screen.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/shopkeeper_accounts.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/time_format.dart';

const StoreProfile shop = StoreProfile(
  name: 'Corner Shop',
  setupComplete: true,
);

final DateTime at = DateTime(2026, 12, 9, 16, 17);

void use(TimeFormat f) =>
    StoreProfileState.notifier.value = shop.copyWith(timeFormat: f);

Map<String, dynamic> sale() => {
  'id': 's1',
  'receiptNumber': 'R-1',
  'completedAt': at,
  'items': [
    {'name': 'Soap', 'price': 2.0, 'quantity': 1},
  ],
  'subtotal': 2.0,
  'tax': 0.0,
  'grandTotal': 2.0,
  'amountTendered': 2.0,
  'paymentMethod': 'Cash',
};

Future<void> pumpAt(
  WidgetTester tester,
  Widget home, {
  Size size = const Size(800, 2400),
  bool dark = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(theme: dark ? AppTheme.dark() : AppTheme.light(), home: home),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = shop;
  });

  tearDown(() {
    StoreProfileState.notifier.value = const StoreProfile();
    History.historyNotifier.value = [];
    CashBook.instance.load(const []);
  });

  group('writing a time', () {
    for (final (int h, int m, String h12, String h24) in const [
      (0, 0, '12:00 AM', '00:00'),
      (0, 5, '12:05 AM', '00:05'),
      (9, 7, '9:07 AM', '09:07'),
      (11, 59, '11:59 AM', '11:59'),
      (12, 0, '12:00 PM', '12:00'),
      (16, 17, '4:17 PM', '16:17'),
      (23, 59, '11:59 PM', '23:59'),
    ]) {
      test('$h24 = $h12', () {
        final DateTime t = DateTime(2026, 12, 9, h, m);
        expect(TimeFormat.h12.time(t), h12);
        expect(TimeFormat.h24.time(t), h24);
      });
    }

    test('with seconds, and whole hours', () {
      final DateTime t = DateTime(2026, 12, 9, 16, 17, 5);
      expect(TimeFormat.h12.time(t, seconds: true), '4:17:05 PM');
      expect(TimeFormat.h24.time(t, seconds: true), '16:17:05');
      expect([0, 9, 12, 16].map(TimeFormat.h12.hour), [
        '12 AM',
        '9 AM',
        '12 PM',
        '4 PM',
      ]);
      expect([0, 9, 12, 16].map(TimeFormat.h24.hour), [
        '00:00',
        '09:00',
        '12:00',
        '16:00',
      ]);
    });

    test('the shared helpers follow the store at once', () {
      expect(ReceiptData.formatDate(at), '09/12/2026 16:17');
      use(TimeFormat.h12);
      expect(ReceiptData.formatDate(at), '09/12/2026 4:17 PM');
      expect(ReceiptData.formatTime(at), '4:17 PM');
      use(TimeFormat.h24);
      expect(ReceiptData.formatTime(at), '16:17');
    });
  });

  group('the setting', () {
    test('24hr by default, when missing or unreadable', () {
      expect(const StoreProfile().timeFormat, TimeFormat.h24);
      final Map<String, dynamic> old = shop.toJson()..remove('timeFormat');
      expect(StoreProfile.fromJson(old).timeFormat, TimeFormat.h24);
      for (final dynamic bad in [null, '', 'xx', 7]) {
        expect(
          StoreProfile.fromJson({'timeFormat': bad}).timeFormat,
          TimeFormat.h24,
        );
      }
    });

    test('toJson / fromJson / copyWith keep it', () {
      for (final TimeFormat f in TimeFormat.values) {
        final StoreProfile p = shop.copyWith(timeFormat: f);
        expect(p.toJson()['timeFormat'], f.code);
        expect(StoreProfile.fromJson(p.toJson()).timeFormat, f);
        expect(p.copyWith(name: 'X').timeFormat, f);
      }
    });

    test(
      'saved on the device and to the account, and received from it',
      () async {
        final FakeFirebaseFirestore db = FakeFirebaseFirestore();
        final ShopkeeperAccounts accounts = ShopkeeperAccounts.instance;
        accounts.debugFirestore = db;
        AppData.instance.onProfileSaved = accounts.onProfileSaved;
        final String ns = AppData.instance.namespace;
        accounts.start(ns);
        addTearDown(() {
          accounts.stop();
          accounts.debugFirestore = null;
          AppData.instance.onProfileSaved = null;
          AppData.instance.disposeForTest();
        });

        await AppData.instance.saveStoreProfile(
          shop.copyWith(timeFormat: TimeFormat.h12),
        );
        expect(
          StoreProfile.fromJson(LocalStore.instance.readStoreProfile(ns)!)
              .timeFormat,
          TimeFormat.h12,
        );
        final doc = db.collection('users').doc(ns);
        Map<String, dynamic> cloud = Map<String, dynamic>.from(
          (await doc.get()).data()!['storeProfile'] as Map,
        );
        expect(cloud['timeFormat'], '12hr');
        expect(cloud['name'], 'Corner Shop');

        // Another device switches it back.
        cloud = {
          ...cloud,
          'timeFormat': '24hr',
          'updatedAt': DateTime.now()
              .add(const Duration(minutes: 1))
              .toIso8601String(),
        };
        await doc.set({'storeProfile': cloud, 'storeSetupComplete': true});
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(StoreProfileState.current.timeFormat, TimeFormat.h24);
        expect(LocalStore.instance.readStoreProfile(ns)!['timeFormat'], '24hr');
      },
    );
  });

  group('Edit store details', () {
    Set<TimeFormat> selected(WidgetTester tester) => tester
        .widget<SegmentedButton<TimeFormat>>(
          find.byKey(const Key('time-format')),
        )
        .selected;
    String help(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const Key('time-format-help'))).data!;

    Future<void> choose(WidgetTester tester, String code) async {
      await tester.ensureVisible(find.byKey(const Key('time-format')));
      await tester.pump();
      await tester.tap(find.text(code));
      await tester.pumpAndSettle();
    }

    Future<void> save(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Save changes'));
      await tester.pump();
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
    }

    testWidgets('toggles, saves and reloads both ways', (tester) async {
      await pumpAt(tester, const StoreProfileSetupScreen(isEditing: true));
      expect(find.text('Time format'), findsOneWidget);
      expect(selected(tester), {TimeFormat.h24});
      expect(help(tester), contains('16:17'));

      await choose(tester, '12hr');
      expect(selected(tester), {TimeFormat.h12});
      expect(help(tester), contains('4:17 PM'));
      expect(
        StoreProfileState.current.timeFormat,
        TimeFormat.h24,
        reason: 'nothing changes until it is saved',
      );
      await save(tester);
      expect(StoreProfileState.current.timeFormat, TimeFormat.h12);
      expect(StoreProfileState.current.name, 'Corner Shop');

      // Reopened from what was stored on the device.
      StoreProfileState.notifier.value = StoreProfile.fromJson(
        LocalStore.instance.readStoreProfile(AppData.instance.namespace)!,
      );
      await tester.pumpWidget(const SizedBox());
      await pumpAt(tester, const StoreProfileSetupScreen(isEditing: true));
      expect(selected(tester), {TimeFormat.h12});

      await choose(tester, '24hr');
      await save(tester);
      expect(StoreProfileState.current.timeFormat, TimeFormat.h24);
      AppData.instance.disposeForTest();
    });

    for (final double width in const [320, 360, 768, 1280]) {
      for (final bool dark in const [false, true]) {
        testWidgets('fits ${width.toInt()} px (${dark ? 'dark' : 'light'})', (
          tester,
        ) async {
          await pumpAt(
            tester,
            const StoreProfileSetupScreen(isEditing: true),
            size: Size(width, 700),
            dark: dark,
          );
          for (final String code in ['12hr', '24hr']) {
            await choose(tester, code);
            expect(tester.takeException(), isNull);
            final Rect label = tester.getRect(find.text(code));
            expect(label.left, greaterThanOrEqualTo(0));
            expect(label.right, lessThanOrEqualTo(width));
          }
        });
      }
    }
  });

  group('across the app', () {
    for (final (TimeFormat f, String time, String other, String hour) in const [
      (TimeFormat.h12, '4:17 PM', '16:17', '4 PM'),
      (TimeFormat.h24, '16:17', '4:17 PM', '16:00'),
    ]) {
      test('${f.code}: receipts on screen, web print and thermal', () {
        use(f);
        final ReceiptData r = ReceiptData.fromSale(
          sale(),
          profile: StoreProfileState.current,
          currencySymbol: '£',
        );
        final String text = r.plainLines.join('\n');
        expect(text, contains('09/12/2026 $time'));
        expect(text, isNot(contains(other)));
        for (final PaperWidth paper in PaperWidth.values) {
          expect(PrintHtml.receipt(r, paper), contains(time));
          expect(
            String.fromCharCodes(buildEscPosReceipt(r, paper)),
            contains('09/12/2026 $time'),
            reason: 'one line on ${paper.name}',
          );
        }
      });

      List<CashEntry> entries() => [
        for (final (CashEntryType type, double amount) in const [
          (CashEntryType.shiftOpen, 50),
          (CashEntryType.expense, 10),
          (CashEntryType.shiftClose, 40),
        ])
          CashEntry(
            id: type == CashEntryType.shiftOpen ? 'shift1' : type.name,
            type: type,
            at: at,
            deviceId: LocalStore.instance.deviceId,
            shiftId: 'shift1',
            amount: amount,
          ),
      ];

      test('${f.code}: shift report', () {
        use(f);
        final ReceiptData r = buildShiftReport(
          summarizeShift(
            shift: shiftsFrom(entries()).single,
            entries: entries(),
            sales: const [],
          ),
        );
        final String text = r.plainLines.join('\n');
        expect(text, contains('Opened 09/12/2026 $time'));
        expect(text, contains('$time Expense'));
      });

      testWidgets('${f.code}: cash book, history and reports', (tester) async {
        use(f);
        CashBook.instance.mergeRemote(entries());
        History.historyNotifier.value = [sale()];
        await pumpAt(tester, const Scaffold(body: CashbookScreen()));
        expect(find.textContaining('09/12/2026 $time – $time'), findsWidgets);

        await pumpAt(tester, const Scaffold(body: HistoryScreen()));
        expect(find.textContaining('09/12/2026 $time'), findsWidgets);
        expect(find.textContaining(other), findsNothing);

        await pumpAt(
          tester,
          ReportsScreen(now: DateTime(2026, 12, 9, 20)),
          size: const Size(320, 3000),
        );
        expect(find.text('Busiest: $hour'), findsOneWidget);
        expect(find.text(hour), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('${f.code}: the sale time picker matches', (tester) async {
        use(f);
        await pumpAt(
          tester,
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showUnknownItemDialog(
                  context,
                  cart: const [],
                  now: () => at,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.text('09/12/2026 $time'), findsOneWidget);
        await tester.tap(find.byKey(const Key('unknown-date')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(
          find.text('PM'),
          f == TimeFormat.h12 ? findsOneWidget : findsNothing,
        );
      });
    }
  });
}
