import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/data_manager/data_cleanup.dart';
import 'package:shopkeeper/data_manager/storage_usage.dart';
import 'package:shopkeeper/data_manager/storage_usage_card.dart';
import 'package:shopkeeper/data_manager/store_data_screen.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/services/json_codec.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/storage/shop_store.dart';
import 'package:shopkeeper/storage/sqlite_shop_store.dart';
import 'package:shopkeeper/sync/cleanup_marks.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Storage estimate, the store data manager and deleting old data (on this
/// device, in the store database and on other tills).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  final AppData data = AppData.instance;
  final CloudSync sync = CloudSync.instance;
  const String uid = 'owner';
  int counter = 0;
  late String ns;
  late FakeFirebaseFirestore db;

  final DateTime now = DateTime.now();
  final DateTime old = now.subtract(const Duration(days: 400));
  final DateTime recent = now.subtract(const Duration(days: 2));

  Map<String, dynamic> sale(String id, DateTime at, {double total = 5}) => {
    'id': id,
    'receiptNumber': id,
    'completedAt': at.toIso8601String(),
    'revision': 0,
    'paymentMethod': 'Cash',
    'grandTotal': total,
    'items': [
      {'name': 'Tea', 'barcode': 'T1', 'price': total, 'quantity': 1},
    ],
  };

  CashEntry cash(
    String id,
    CashEntryType type,
    DateTime at,
    String shift, {
    double amount = 10,
  }) => CashEntry(
    id: id,
    type: type,
    at: at,
    deviceId: 'dev',
    shiftId: shift,
    amount: amount,
  );

  Map<String, dynamic> product(String name, String code, int stock) => {
    'type': 'product',
    'name': name,
    'barcode': code,
    'price': 2.0,
    'ogPrice': 1.0,
    'stock': stock,
    'discountType': 'amount',
    'discountValue': 0,
  };

  CollectionReference<Map<String, dynamic>> col(String name) =>
      db.collection('users').doc(uid).collection(name);

  Future<void> startSync() async {
    await sync.syncAfterSignIn(sync.debugUser!, namespace: ns);
    await pumpEventQueue();
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    ShopStore.instance = SqliteShopStore(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    await data.closeAccount();
    StoreProfileState.notifier.value = const StoreProfile(
      name: 'Corner Shop',
      setupComplete: true,
    );
    Currencies.selectByCode('GBP');
    ns = 'store${++counter}';
    db = FakeFirebaseFirestore();
    sync.debugFirestore = db;
    sync.debugUser = MockUser(uid: uid, email: 'owner@example.com');
  });

  tearDown(() async {
    await sync.stop();
    sync.debugFirestore = null;
    sync.debugUser = null;
    data.disposeForTest();
  });

  group('storage estimate', () {
    test('follows Firestore\'s size rules', () {
      expect(FirestoreSize.string('abc'), 4);
      expect(FirestoreSize.string('é'), 3, reason: 'UTF-8 bytes + 1');
      // users/a: (6 + 2) + 16
      expect(FirestoreSize.name(['users', 'a']), 24);
      // name 20, doc = 20 + 32 + "a"(2) + true(1) = 55,
      // index = 2 × (20 + 1 + 32) = 106.
      expect(FirestoreSize.document(['t', 'd'], {'a': true}), 161);
      // Long strings are indexed only up to 1,500 bytes.
      final String long = 'x' * 5000;
      expect(
        FirestoreSize.value(long, forIndex: true),
        FirestoreSize.indexedStringLimit + 1,
      );
    });

    test('percent and size labels', () {
      StorageUsage usage(int bytes) => StorageUsage([
        CategoryUsage(category: DataCategory.sales, count: 1, bytes: bytes),
      ]);
      const int mb = 1024 * 1024;
      final StorageUsage u = usage((0.14 * StorageUsage.quotaBytes).round());
      expect(u.percentLabel, '14% full');
      expect(u.sizeLabel, '143 MB of 1.00 GB');
      expect(usage(0).percentLabel, '0% full');
      expect(usage(5 * mb).percentLabel, '<1% full');
      expect(usage((1.5 * mb).round()).sizeLabel, '1.5 MB of 1.00 GB');
      expect(usage(StorageUsage.quotaBytes).percentLabel, '100% full');
      expect(StorageUsage.formatBytes(2048), '2.0 KB');
      expect(StorageUsage.formatBytes(StorageUsage.quotaBytes), '1.00 GB');
    });

    test('counts every category; refunds count as extra copies', () {
      final StorageUsage a = StorageUsage.compute(
        products: [product('Tea', 'T1', 3)],
        discounts: const [],
        members: [
          {'name': 'Ann', 'memberId': 'm1'},
        ],
        sales: [sale('S1', old)],
        cash: [cash('c1', CashEntryType.cashIn, old, 's')],
      );
      expect(a.of(DataCategory.sales).count, 1);
      expect(a.of(DataCategory.cash).count, 1);
      expect(a.of(DataCategory.products).count, 1);
      expect(a.of(DataCategory.members).count, 1);
      expect(a.of(DataCategory.discounts).bytes, 0);
      final int oneSale = a.of(DataCategory.sales).bytes;
      expect(oneSale, greaterThan(500));
      // The same sale refunded once: the sale and one revision document.
      final StorageUsage b = StorageUsage.compute(
        products: const [],
        discounts: const [],
        members: const [],
        sales: [
          {...sale('S1', old), 'revision': 1},
        ],
        cash: const [],
      );
      expect(b.of(DataCategory.sales).bytes, closeTo(2 * oneSale, 8));
      expect(
        a.shareOf(DataCategory.sales) +
            a.shareOf(DataCategory.cash) +
            a.shareOf(DataCategory.products) +
            a.shareOf(DataCategory.members),
        closeTo(1, 1e-9),
      );
    });
  });

  group('cleanup', () {
    test('old sales: deleted here, in the cloud and on other tills', () async {
      await data.useAccount(ns);
      History.historyNotifier.value = [
        sale('OLD-1', old),
        {...sale('OLD-2', old.add(const Duration(days: 1))), 'revision': 1},
        sale('NEW-1', recent),
      ];
      await startSync();
      await sync.push();
      await pumpEventQueue();
      expect((await col('sales').get()).docs, hasLength(3));
      // OLD-2 was refunded on another till: a revision document exists.
      await col('saleRevisions').doc('OLD-2_r1_x').set({
        'saleId': 'OLD-2',
        'revision': 1,
        'json': AppJson.encode(sale('OLD-2', old)),
        'completedAt': Timestamp.fromDate(old),
      });

      final List<Map> candidates = DataCleanup.salesBefore(now);
      expect(candidates.map((s) => s['id']), ['OLD-1', 'OLD-2']);

      final CleanupResult r = await DataCleanup.deleteSalesBefore(now);
      expect(r.removed, 2);
      expect(r.bytesFreed, greaterThan(0));
      expect(r.cloudError, isNull);
      expect(History.historyNotifier.value.map((s) => s['id']), ['NEW-1']);
      expect((await col('sales').get()).docs.map((d) => d.id), [
        'NEW-1',
      ], reason: 'recent sales are never deleted');
      expect((await col('saleRevisions').get()).docs, isEmpty);
      final marks = CleanupMarks.fromJson(
        AppJson.decode(
          (await col(
            'settings',
          ).doc(CloudSync.dataCleanupDoc).get()).data()!['json'],
        ),
      );
      expect(marks.salesBefore, isNotNull);

      // Saved on this device too.
      await data.closeAccount();
      await data.useAccount(ns);
      expect(History.historyNotifier.value.map((s) => s['id']), ['NEW-1']);

      // Another till that still has the old sales removes them when it
      // syncs, and doesn't upload them again.
      await sync.stop();
      await LocalStore.instance.writeJson('sync.$uid.state.v2', null);
      History.historyNotifier.value = [
        sale('OLD-1', old),
        sale('NEW-1', recent),
      ];
      await startSync();
      await sync.push();
      await pumpEventQueue();
      expect(History.historyNotifier.value.map((s) => s['id']), ['NEW-1']);
      expect((await col('sales').get()).docs.map((d) => d.id), ['NEW-1']);
    });

    test('single sales: only old ones', () async {
      await data.useAccount(ns);
      History.historyNotifier.value = [
        sale('OLD-1', old),
        sale('NEW-1', recent),
      ];
      await startSync();
      await sync.push();
      await pumpEventQueue();

      expect(() => DataCleanup.deleteSales(['NEW-1']), throwsStateError);
      expect(History.historyNotifier.value, hasLength(2));

      final CleanupResult r = await DataCleanup.deleteSales(['OLD-1']);
      expect(r.removed, 1);
      expect(History.historyNotifier.value.map((s) => s['id']), ['NEW-1']);
      expect((await col('sales').get()).docs.map((d) => d.id), ['NEW-1']);
    });

    test('cash book: whole shifts only, never an open shift', () async {
      await data.useAccount(ns);
      final DateTime a = old;
      CashBook.instance.load([
        // A closed old shift.
        cash('s1', CashEntryType.shiftOpen, a, 's1').toJson(),
        cash(
          'e1',
          CashEntryType.expense,
          a.add(const Duration(hours: 1)),
          's1',
        ).toJson(),
        cash(
          'x1',
          CashEntryType.shiftClose,
          a.add(const Duration(hours: 8)),
          's1',
        ).toJson(),
        // A shift opened long ago and still open.
        cash(
          's2',
          CashEntryType.shiftOpen,
          a.add(const Duration(days: 10)),
          's2',
        ).toJson(),
        cash(
          'e2',
          CashEntryType.cashIn,
          a.add(const Duration(days: 11)),
          's2',
        ).toJson(),
      ]);
      await startSync();
      await sync.push();
      await pumpEventQueue();

      final CashEntry e2 = CashBook.instance.entries.value.firstWhere(
        (e) => e.id == 'e2',
      );
      final CashEntry e1 = CashBook.instance.entries.value.firstWhere(
        (e) => e.id == 'e1',
      );
      final CashEntry s1 = CashBook.instance.entries.value.firstWhere(
        (e) => e.id == 's1',
      );
      expect(DataCleanup.canDeleteCash(e2), isFalse, reason: 'open shift');
      expect(DataCleanup.canDeleteCash(s1), isFalse, reason: 'shift start');
      expect(DataCleanup.canDeleteCash(e1), isTrue);

      // "Older than now" stops at the open shift's start.
      expect(DataCleanup.cashCutoff(now), a.add(const Duration(days: 10)));
      final CleanupResult r = await DataCleanup.deleteCashBefore(now);
      expect(r.removed, 3);
      expect(CashBook.instance.entries.value.map((e) => e.id), ['s2', 'e2']);
      expect(
        (await col('cashEntries').get()).docs.map((d) => d.id),
        unorderedEquals(['s2', 'e2']),
      );
    });

    test('unused products, ended discounts, frozen members', () async {
      await data.useAccount(ns);
      Products.products.addAll([
        product('Tea', 'T1', 0), // sold before: kept
        product('Old jam', 'J1', 0), // never sold, none left: unused
        product('Rice', 'R1', 5), // in stock: kept
      ]);
      Discounts.discounts.addAll([
        {'type': 'discount', 'name': 'Off', 'barcode': 'D1', 'isActive': false},
        {'type': 'discount', 'name': 'On', 'barcode': 'D2', 'isActive': true},
      ]);
      Membership.policy.value = const MembershipPolicy(minSpend: 0);
      Members.members.addAll([
        {'name': 'Ann', 'barcode': 'm-1', 'frozen': true},
        {'name': 'Bob', 'barcode': 'm-2', 'frozen': false},
      ]);
      History.historyNotifier.value = [sale('S1', recent)];
      await startSync();
      await sync.push();
      await pumpEventQueue();

      expect(DataCleanup.unusedProducts().map((p) => p['name']), ['Old jam']);
      expect(DataCleanup.endedDiscounts().map((d) => d['name']), ['Off']);
      expect(DataCleanup.frozenMembers().map((m) => m['name']), ['Ann']);

      final String jamId = DataCleanup.unusedProducts().single['productId'];
      final CleanupResult r = await DataCleanup.deleteCatalogue(
        DataCategory.products,
        DataCleanup.unusedProducts(),
      );
      expect(r.removed, 1);
      expect(Products.products.map((p) => p['name']), ['Tea', 'Rice']);
      // (The app uploads after every save; here the upload runs directly.)
      await sync.push();
      await pumpEventQueue();
      // Other tills learn about it through the "deleted" marker.
      expect((await col('products').doc(jamId).get()).data()!['deleted'], true);

      await DataCleanup.deleteCatalogue(
        DataCategory.members,
        DataCleanup.frozenMembers(),
      );
      expect(Members.members.map((m) => m['name']), ['Bob']);
    });

    test('the demo refuses every deletion', () async {
      await data.useAccount(AppData.demoNamespace);
      expect(DataCleanup.allowed, isFalse);
      final int before = History.historyNotifier.value.length;
      expect(() => DataCleanup.deleteSalesBefore(now), throwsStateError);
      expect(() => DataCleanup.deleteCashBefore(now), throwsStateError);
      expect(
        () => DataCleanup.deleteCatalogue(DataCategory.products, [
          Products.products.first as Map,
        ]),
        throwsStateError,
      );
      expect(History.historyNotifier.value.length, before);
    });

    test('rules allow deleting only records over 30 days old', () {
      final String rules = File('firestore.rules').readAsStringSync();
      expect(rules, contains("duration.value(30, 'd')"));
      expect(
        RegExp(
          r'allow delete: if isOwner\(uid\) && isOld\(resource\.data\.completedAt\)',
        ).allMatches(rules).length,
        2,
        reason: 'sales and saleRevisions',
      );
      expect(
        rules,
        contains('allow delete: if isOwner(uid) && isOld(resource.data.at)'),
      );
      expect(RegExp(r'allow update: if false;').allMatches(rules).length, 3);
      expect(DataCleanup.minAge.inDays, greaterThan(30));
    });
  });

  group('screens', () {
    Future<void> pump(WidgetTester tester, Widget home) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: home),
        ),
      );
      await tester.pump();
    }

    testWidgets('the bar updates with the data and opens the breakdown', (
      tester,
    ) async {
      await tester.runAsync(() => data.useAccount(ns));
      History.historyNotifier.value = [sale('S1', old)];
      await pump(tester, const StorageUsageCard());
      expect(find.text('<1% full'), findsOneWidget);
      final String before = tester
          .widget<Text>(find.byKey(const Key('storage-usage-size')))
          .data!;

      History.historyNotifier.value = [
        for (int i = 0; i < 50; i++) sale('S$i', old),
      ];
      await tester.pump();
      final String after = tester
          .widget<Text>(find.byKey(const Key('storage-usage-size')))
          .data!;
      expect(after, isNot(before));

      await tester.tap(find.byKey(const Key('storage-usage-card')));
      await tester.pumpAndSettle();
      expect(find.byType(StoreDataScreen), findsOneWidget);
      expect(
        find.byKey(const Key('store-data-backup-reminder')),
        findsOneWidget,
      );
      for (final c in DataCategory.values) {
        expect(
          find.byKey(Key('store-data-category-${c.name}')),
          findsOneWidget,
        );
      }
      expect(
        tester
            .widget<Text>(find.byKey(const Key('store-data-summary-sales')))
            .data,
        startsWith('50 · '),
      );
    });

    testWidgets('delete one old sale; recent ones can\'t be deleted', (
      tester,
    ) async {
      await tester.runAsync(() => data.useAccount(ns));
      History.historyNotifier.value = [
        // A discount line isn't counted as an item.
        sale('NEW-1', recent)
          ..['items'] = [
            {'name': 'Tea', 'barcode': 'T1', 'price': 5, 'quantity': 1},
            {'type': 'discount', 'name': 'Fiver', 'barcode': 'D1'},
          ],
        sale('OLD-1', old)
          ..['items'] = [
            {'name': 'Tea', 'barcode': 'T1', 'price': 5, 'quantity': 3},
          ],
      ];
      await pump(
        tester,
        const StoreDataCategoryScreen(category: DataCategory.sales),
      );
      expect(find.textContaining('· 1 item'), findsOneWidget);
      expect(find.textContaining('· 3 items'), findsOneWidget);
      expect(find.textContaining('2 items'), findsNothing);
      // Newest first: NEW-1 is row 0.
      IconButton del(int i) =>
          tester.widget(find.byKey(Key('store-data-delete-$i')));
      expect(del(0).onPressed, isNull);
      expect(del(1).onPressed, isNotNull);

      // Search narrows the list.
      await tester.enterText(find.byKey(const Key('store-data-search')), 'OLD');
      await tester.pump();
      expect(find.byKey(const Key('store-data-item-1')), findsNothing);
      await tester.enterText(find.byKey(const Key('store-data-search')), '');
      await tester.pump();

      // Cancel keeps it.
      await tester.tap(find.byKey(const Key('store-data-delete-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('store-data-backup-hint')), findsOneWidget);
      await tester.tap(find.byKey(const Key('store-data-cancel')));
      await tester.pumpAndSettle();
      expect(History.historyNotifier.value, hasLength(2));

      await tester.tap(find.byKey(const Key('store-data-delete-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('store-data-confirm-delete')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();
      expect(History.historyNotifier.value.map((s) => s['id']), ['NEW-1']);
      expect(find.textContaining('Deleted 1'), findsOneWidget);
    });

    testWidgets('bulk cleanup asks for the period and a confirmation', (
      tester,
    ) async {
      await tester.runAsync(() => data.useAccount(ns));
      History.historyNotifier.value = [
        sale('NEW-1', recent),
        sale('MID-1', now.subtract(const Duration(days: 120))),
        sale('OLD-1', old),
      ];
      await pump(
        tester,
        const StoreDataCategoryScreen(category: DataCategory.sales),
      );
      await tester.tap(find.byKey(const Key('store-data-cleanup')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('store-data-cleanup-dialog')),
        findsOneWidget,
      );
      // Default: older than 1 year → just OLD-1.
      expect(find.textContaining('1 to delete'), findsOneWidget);
      await tester.tap(find.byKey(const Key('store-data-period-3')));
      await tester.pump();
      expect(find.textContaining('2 to delete'), findsOneWidget);

      FilledButton confirm() =>
          tester.widget(find.byKey(const Key('store-data-confirm-delete')));
      expect(confirm().onPressed, isNull, reason: 'not confirmed yet');
      await tester.tap(find.byKey(const Key('store-data-understand')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('store-data-confirm-delete')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();
      expect(History.historyNotifier.value.map((s) => s['id']), ['NEW-1']);
    });

    testWidgets('demo: read-only', (tester) async {
      await tester.runAsync(() => data.useAccount(AppData.demoNamespace));
      await pump(tester, const StorageUsageCard());
      expect(find.text('Demo store'), findsOneWidget);
      await tester.tap(find.byKey(const Key('storage-usage-card')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('store-data-demo')), findsOneWidget);
      await tester.tap(find.byKey(const Key('store-data-category-products')));
      await tester.pumpAndSettle();
      final TextButton clean = tester.widget(
        find.byKey(const Key('store-data-cleanup')),
      );
      expect(clean.onPressed, isNull);
      final IconButton del = tester.widget(
        find.byKey(const Key('store-data-delete-0')),
      );
      expect(del.onPressed, isNull);
    });
  });
}
