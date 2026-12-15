// Expenses: recorded from the cart's Unknown item popup or the Expenses
// report, kept in the cash book, totalled on the Products screen.
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/cashbook/eod_report.dart';
import 'package:shopkeeper/cashbook/expenses.dart';
import 'package:shopkeeper/cashbook/expenses_screen.dart';
import 'package:shopkeeper/data_manager/data_cleanup.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/screens/products_screen.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/stock/stock_value.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/time_format.dart';

final CashBook book = CashBook.instance;
final DateTime at = DateTime(2026, 12, 9, 16, 17);

Finder k(String key) => find.byKey(Key(key));

bool inPeriod(ExpensePeriod period, DateTime at, DateTime now) {
  final w = period.window(now);
  return !at.isBefore(w.from) && !at.isAfter(w.to);
}

CashEntry raw(
  double amount, {
  String id = 'x',
  String category = 'Rent',
  DateTime? when,
}) => CashEntry(
  id: id,
  type: CashEntryType.expense,
  at: when ?? at,
  deviceId: 'd',
  shiftId: '',
  amount: amount,
  category: category,
);

Future<void> pumpAt(
  WidgetTester tester,
  Widget home, {
  Size size = const Size(800, 1600),
  bool dark = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(theme: dark ? AppTheme.dark() : AppTheme.light(), home: home),
  );
  await settle(tester);
}

Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await settle(tester);
}

/// Opens the cart's Unknown item popup on Expenses.
Future<void> openCartExpense(WidgetTester tester) async {
  await tap(tester, k('unknown-items'));
  await tap(
    tester,
    find.descendant(of: k('unknown-kind'), matching: find.text('Expenses')),
  );
}

Future<void> choose(WidgetTester tester, String category) async {
  await tap(tester, k('expense-category'));
  await tester.tap(find.text(category).last);
  await settle(tester);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile(
      name: 'Corner Shop',
      currencyCode: 'BDT',
      setupComplete: true,
    );
    Currencies.selectByCode('BDT');
    book.load(const []);
    History.historyNotifier.value = [];
    Cart.cart.clear();
    Products.products
      ..clear()
      ..add({
        'name': 'Mug',
        'barcode': 'M1',
        'price': 300.0,
        'ogPrice': 200.0,
        'stock': 12,
      });
  });

  tearDown(() {
    book.load(const []);
    Products.products.clear();
    Cart.cart.clear();
    StoreProfileState.notifier.value = const StoreProfile();
    Currencies.selectByCode('GBP');
  });

  group('records', () {
    test('categories include Rent, Bill, Staff salary and Other', () {
      expect(
        CashBook.expenseCategories,
        containsAll(['Rent', 'Bill', 'Staff salary', 'Other']),
      );
      expect(CashBook.expenseCategory('Wages'), 'Staff salary');
      expect(CashBook.expenseCategory('Utilities'), 'Bill');
      expect(CashBook.expenseCategory(' '), 'Other');
    });

    test('no shift needed; totals by category, newest first', () {
      book
        ..recordExpense(amount: 500, category: 'Rent', at: at)
        ..recordExpense(
          amount: 120.5,
          category: 'Bill',
          note: ' Gas ',
          at: at.add(const Duration(hours: 1)),
        )
        ..recordExpense(
          amount: 30,
          category: 'Utilities',
          at: at.subtract(const Duration(days: 1)),
        );
      final List<CashEntry> all = Expenses.of();
      expect(all.map((e) => e.amount), [120.5, 500, 30]);
      expect(all.first.note, 'Gas');
      expect(all.every((e) => !e.inDrawer), isTrue);
      expect(Expenses.total(all), 650.5);
      expect(Expenses.byCategory(all), [('Rent', 500.0), ('Bill', 150.5)]);
    });

    test('bad amounts: refused when recorded, 0 in the total', () {
      for (final double bad in [0, -5, double.nan, double.infinity]) {
        expect(
          () => book.recordExpense(amount: bad, category: 'Rent'),
          throwsArgumentError,
        );
      }
      expect(Expenses.total(const []), 0);
      expect(
        Expenses.total([raw(double.nan), raw(double.infinity), raw(5)]),
        5,
      );
      expect(StockValue.money(Expenses.total([raw(double.nan)])), '৳0.00');
    });

    test('saved and loaded, removed ones stay removed', () {
      final CashEntry rent = book.recordExpense(amount: 500, category: 'Rent');
      book.recordExpense(amount: 20, category: 'Other');
      expect(book.removeExpense(rent.id), isTrue);
      expect(book.removeExpense(rent.id), isFalse, reason: 'only once');
      expect(book.removeExpense('nope'), isFalse);
      final List saved = book.toJsonList();
      book.load(const []);
      expect(Expenses.of(), isEmpty);
      book.load(saved);
      expect(Expenses.of().single.category, 'Other');
      expect(Expenses.total(Expenses.of()), 20);
    });

    test('periods', () {
      final DateTime now = DateTime(2026, 1, 15, 12);
      expect(inPeriod(ExpensePeriod.today, DateTime(2026, 1, 15), now), isTrue);
      expect(
        inPeriod(ExpensePeriod.today, DateTime(2026, 1, 14), now),
        isFalse,
      );
      expect(inPeriod(ExpensePeriod.month, DateTime(2026, 1, 1), now), isTrue);
      expect(inPeriod(ExpensePeriod.month, DateTime(2025, 1, 1), now), isFalse);
      final DateTime december = DateTime(2025, 12, 31, 23, 59);
      expect(inPeriod(ExpensePeriod.lastMonth, december, now), isTrue);
      expect(
        inPeriod(ExpensePeriod.lastMonth, DateTime(2026, 1, 1), now),
        isFalse,
      );
      expect(inPeriod(ExpensePeriod.all, DateTime(2020), now), isTrue);
    });
  });

  group('the cash drawer', () {
    EodSummary day() => summarizeDay(
      sales: const [],
      entries: book.entries.value,
      from: DateTime.now().subtract(const Duration(hours: 1)),
      to: DateTime.now().add(const Duration(hours: 1)),
    );
    double expected() => book.summaryFor(book.currentShift!).expectedCash;

    test('only drawer expenses lower the expected cash', () {
      book.openShift(100);
      book.recordExpense(amount: 60, category: 'Rent');
      expect(expected(), 100);
      expect(day().expenses, 0);
      expect(day().cashEntries, hasLength(1));

      final CashEntry bill = book.recordExpense(
        amount: 10,
        category: 'Bill',
        fromDrawer: true,
      );
      expect(expected(), 90);
      expect(day().expenses, 10);
      expect(Expenses.total(Expenses.of()), 70);

      // Taken back: the drawer is whole again.
      book.removeExpense(bill.id);
      expect(expected(), 100);
      expect(day().expenses, 0);
      expect(day().cashIn, 0);
      expect(book.summaryFor(book.currentShift!).expensesByCategory, isEmpty);
      expect(Expenses.total(Expenses.of()), 60);
    });

    test('a closed shift keeps its count when an expense is removed', () {
      book.openShift(100);
      final CashEntry e = book.recordExpense(
        amount: 10,
        category: 'Bill',
        fromDrawer: true,
      );
      final String id = book.currentShift!.id;
      book.closeShift(90);
      book.removeExpense(e.id);
      final summary = book.summaryFor(
        book.shiftsOnThisTill.firstWhere((s) => s.id == id),
      );
      expect(summary.expectedCash, 90);
      expect(summary.overShort, 0);
      expect(Expenses.of(), isEmpty);
    });

    test('from the drawer needs a shift open at that time', () {
      expect(
        () => book.recordExpense(amount: 1, category: 'Bill', fromDrawer: true),
        throwsStateError,
      );
      book.openShift(0);
      expect(
        () => book.recordExpense(
          amount: 1,
          category: 'Bill',
          fromDrawer: true,
          at: DateTime.now().subtract(const Duration(days: 1)),
        ),
        throwsStateError,
      );
    });

    test('cleanup never deletes a removal before its expense', () {
      final DateTime old = DateTime.now().subtract(const Duration(days: 90));
      final CashEntry e = raw(5, id: 'e1', when: old);
      final CashEntry back = CashEntry(
        id: 'r1',
        type: CashEntryType.cashIn,
        at: old,
        deviceId: 'd',
        shiftId: '',
        amount: 5,
        removes: 'e1',
      );
      book.mergeRemote([e, back]);
      expect(DataCleanup.canDeleteCash(back), isFalse);
      expect(DataCleanup.canDeleteCash(e), isTrue);
      book.removeWhere((x) => x.id == 'e1');
      expect(DataCleanup.canDeleteCash(back), isTrue);
    });
  });

  test('expenses and removals reach the cloud and another till', () async {
    final FakeFirebaseFirestore db = FakeFirebaseFirestore();
    final CloudSync sync = CloudSync.instance;
    final MockUser user = MockUser(uid: 'owner', email: 'owner@example.com');
    sync
      ..debugFirestore = db
      ..debugUser = user;
    addTearDown(() async {
      await sync.stop();
      sync
        ..debugFirestore = null
        ..debugUser = null;
      AppData.instance.disposeForTest();
    });
    Products.products.clear();
    final String ns = AppData.instance.namespace;
    await sync.syncAfterSignIn(user, namespace: ns);
    final CashEntry rent = book.recordExpense(amount: 500, category: 'Rent');
    final CashEntry bill = book.recordExpense(amount: 40, category: 'Bill');
    await sync.push();
    await pumpEventQueue();
    book.removeExpense(bill.id);
    await sync.push();
    await pumpEventQueue();
    await sync.stop();
    final docs = await db
        .collection('users')
        .doc('owner')
        .collection('cashEntries')
        .get();
    expect(docs.docs, hasLength(3));

    // A new till, with nothing on it.
    book.load(const []);
    SharedPreferences.setMockInitialValues({});
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    await sync.syncAfterSignIn(user, namespace: ns);
    await pumpEventQueue();
    expect(Expenses.of().single.id, rent.id);
    expect(Expenses.of().single.inDrawer, isFalse);
  });

  group('cart: Unknown item → Expenses', () {
    for (final String category in ['Rent', 'Bill', 'Staff salary', 'Other']) {
      testWidgets('records $category; cart and stock stay the same', (
        tester,
      ) async {
        final StockValue before = StockValue.of(Products.products);
        await pumpAt(tester, const Scaffold(body: HomeScreen()));
        await openCartExpense(tester);
        expect(k('unknown-price'), findsNothing);
        expect(k('expense-from-drawer'), findsNothing, reason: 'no shift');
        await choose(tester, category);
        await tester.enterText(k('expense-amount'), '1,250.5');
        await tester.enterText(k('expense-note'), 'December');
        await tap(tester, k('unknown-add'));

        expect(k('unknown-item-dialog'), findsNothing);
        expect(
          find.text('$category expense of ৳1250.50 saved.'),
          findsOneWidget,
        );
        final CashEntry e = Expenses.of().single;
        expect(e.category, category);
        expect(e.amount, 1250.5);
        expect(e.note, 'December');
        expect(Cart.cart, isEmpty);
        expect(History.historyNotifier.value, isEmpty);
        expect(Products.products, hasLength(1));
        final StockValue after = StockValue.of(Products.products);
        expect((after.units, after.cost), (before.units, before.cost));
      });
    }

    testWidgets('the amount is required; the item form is untouched', (
      tester,
    ) async {
      await pumpAt(tester, const Scaffold(body: HomeScreen()));
      await openCartExpense(tester);
      await tap(tester, k('unknown-add'));
      expect(find.text('Enter the amount.'), findsOneWidget);
      await tester.enterText(k('expense-amount'), '0');
      await tap(tester, k('unknown-add'));
      expect(find.text('The amount must be more than 0.'), findsOneWidget);
      expect(Expenses.of(), isEmpty);

      await tap(
        tester,
        find.descendant(of: k('unknown-kind'), matching: find.text('Item')),
      );
      await tester.enterText(k('unknown-price'), '5');
      await tap(tester, k('unknown-add'));
      expect(Cart.cart, hasLength(1));
      expect(Expenses.of(), isEmpty);
    });

    testWidgets('with a shift open: from the drawer, or not', (tester) async {
      book.openShift(100);
      await pumpAt(tester, const Scaffold(body: HomeScreen()));
      await openCartExpense(tester);
      await tester.enterText(k('expense-amount'), '30');
      await tap(tester, k('unknown-add'));
      expect(Expenses.of().single.inDrawer, isTrue);
      expect(book.summaryFor(book.currentShift!).expectedCash, 70);

      await openCartExpense(tester);
      await tester.enterText(k('expense-amount'), '50');
      await tap(tester, k('expense-from-drawer'));
      await tap(tester, k('unknown-add'));
      expect(book.summaryFor(book.currentShift!).expectedCash, 70);
      expect(Expenses.total(Expenses.of()), 80);
    });
  });

  group('Products screen button', () {
    String total(WidgetTester tester) =>
        tester.widget<Text>(k('products-expenses-total')).data!;

    testWidgets('shows the total, updates, opens the report', (tester) async {
      await pumpAt(tester, const Scaffold(body: ProductsScreen()));
      expect(total(tester), '৳0.00');
      final String cost = tester.widget<Text>(k('stock-value-cost')).data!;
      expect(cost, '৳2400.00');

      book
        ..recordExpense(amount: 500, category: 'Rent', at: at)
        ..recordExpense(amount: 99.5, category: 'Bill', at: at);
      await tester.pump();
      expect(total(tester), '৳599.50');
      // The other cards are about stock and sales, not expenses.
      expect(tester.widget<Text>(k('stock-value-cost')).data, cost);
      expect(
        find.descendant(of: k('summary-sales'), matching: find.text('৳0.00')),
        findsOneWidget,
      );

      await tap(tester, k('products-expenses'));
      expect(find.byType(ExpensesScreen), findsOneWidget);
      expect(tester.widget<Text>(k('expenses-total')).data, '৳599.50');
    });

    testWidgets('NaN counts as 0; a huge total shrinks to fit', (tester) async {
      book.mergeRemote([raw(double.nan)]);
      await pumpAt(
        tester,
        const Scaffold(body: ProductsScreen()),
        size: const Size(320, 900),
      );
      expect(total(tester), '৳0.00');
      book.mergeRemote([raw(123456789012.34, id: 'big')]);
      await tester.pump();
      expect(total(tester), '৳123456789012.34');
      expect(tester.takeException(), isNull);
      final Rect text = tester.getRect(k('products-expenses-total'));
      final Rect card = tester.getRect(k('products-expenses'));
      expect(text.left, greaterThanOrEqualTo(card.left));
      expect(text.right, lessThanOrEqualTo(card.right));
    });
  });

  group('Expenses report', () {
    for (final (TimeFormat f, String shown) in const [
      (TimeFormat.h12, '09/12/2026 4:17 PM'),
      (TimeFormat.h24, '09/12/2026 16:17'),
    ]) {
      testWidgets('dates follow ${f.code}', (tester) async {
        StoreProfileState.notifier.value = StoreProfileState.current.copyWith(
          timeFormat: f,
        );
        book.recordExpense(amount: 500, category: 'Rent', at: at);
        await pumpAt(tester, const ExpensesScreen());
        expect(find.text(shown), findsOneWidget);
      });
    }

    testWidgets('breakdown, periods, add, edit and remove', (tester) async {
      book
        ..recordExpense(amount: 500, category: 'Rent', at: at)
        ..recordExpense(
          amount: 80,
          category: 'Staff salary',
          at: DateTime(2026, 11, 2),
        );
      await pumpAt(tester, ExpensesScreen(now: () => at));
      String total() => tester.widget<Text>(k('expenses-total')).data!;
      expect(total(), '৳580.00');
      expect(k('expenses-category-Rent'), findsOneWidget);
      expect(k('expenses-category-Staff salary'), findsOneWidget);

      await tap(tester, k('expenses-period-month'));
      expect(total(), '৳500.00');
      await tap(tester, k('expenses-period-lastMonth'));
      expect(total(), '৳80.00');
      await tap(tester, k('expenses-period-all'));

      await tap(tester, k('expenses-add'));
      await choose(tester, 'Bill');
      await tester.enterText(k('expense-amount'), '20');
      await tap(tester, k('expense-save'));
      expect(total(), '৳600.00');

      final CashEntry rent = Expenses.of().firstWhere(
        (e) => e.category == 'Rent',
      );
      await tap(tester, k('expense-menu-${rent.id}'));
      await tap(tester, find.text('Edit'));
      expect(find.text('500.00'), findsOneWidget);
      await tester.enterText(k('expense-amount'), '450');
      await tap(tester, k('expense-save'));
      expect(total(), '৳550.00');
      final CashEntry edited = Expenses.of().firstWhere(
        (e) => e.category == 'Rent',
      );
      expect((edited.amount, edited.at), (450, at));

      await tap(tester, k('expense-menu-${edited.id}'));
      await tap(tester, find.text('Remove'));
      await tap(tester, k('expense-remove-confirm'));
      expect(total(), '৳100.00');
      expect(k('expenses-category-Rent'), findsNothing);
    });

    testWidgets('empty', (tester) async {
      await pumpAt(tester, const ExpensesScreen());
      expect(k('expenses-empty'), findsOneWidget);
      expect(tester.widget<Text>(k('expenses-total')).data, '৳0.00');
    });
  });

  group('layout', () {
    for (final double width in const [320, 360, 768, 1280]) {
      for (final bool dark in const [false, true]) {
        testWidgets('${width.toInt()} px (${dark ? 'dark' : 'light'})', (
          tester,
        ) async {
          final Size size = Size(width, 700);
          book
            ..openShift(10)
            ..recordExpense(
              amount: 98765432.1,
              category: 'Staff salary',
              note: 'A long note about who was paid and for which month it was',
              fromDrawer: true,
            );
          await pumpAt(
            tester,
            const Scaffold(body: ProductsScreen()),
            size: size,
            dark: dark,
          );
          await tester.ensureVisible(k('products-expenses'));
          await tester.pump();
          expect(tester.takeException(), isNull, reason: 'Products');

          await pumpAt(tester, const ExpensesScreen(), size: size, dark: dark);
          expect(tester.takeException(), isNull, reason: 'report');
          await tap(tester, k('expenses-add'));
          expect(tester.takeException(), isNull, reason: 'add popup');
          await tester.pumpWidget(const SizedBox());

          await pumpAt(
            tester,
            const Scaffold(body: HomeScreen()),
            size: size,
            dark: dark,
          );
          await openCartExpense(tester);
          await tester.ensureVisible(k('expense-from-drawer'));
          await tester.pump();
          expect(tester.takeException(), isNull, reason: 'cart popup');
        });
      }
    }
  });
}
