import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/backup/backup_card.dart';
import 'package:shopkeeper/backup/backup_format.dart';
import 'package:shopkeeper/backup/local_backup.dart';
import 'package:shopkeeper/backup/restore_flow.dart';
import 'package:shopkeeper/backup/restore_service.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/services/data_schema.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/storage/shop_store.dart';
import 'package:shopkeeper/storage/sqlite_shop_store.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The save and open dialogs, in memory.
class FakeBackupFiles implements BackupFiles {
  final Map<String, Uint8List> saved = {};
  bool cancel = false;
  Object? failWith;
  PickedBackup? toPick;

  @override
  Future<String?> save(String fileName, Uint8List bytes) async {
    if (failWith != null) throw failWith!;
    if (cancel) return null;
    saved[fileName] = bytes;
    return 'C:\\Users\\me\\Documents\\$fileName';
  }

  @override
  Future<PickedBackup?> pick() async {
    if (failWith != null) throw failWith!;
    return cancel ? null : toPick;
  }
}

/// Local backup and restore on Android and Windows.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  final AppData data = AppData.instance;
  late FakeBackupFiles files;
  int counter = 0;
  late String ns;

  Map<String, dynamic> product(String name, String code) => {
    'type': 'product',
    'name': name,
    'barcode': code,
    'price': 10.0,
    'ogPrice': 5.0,
    'stock': 3,
    'discountType': 'amount',
    'discountValue': 0,
  };

  String backupOf(List<Map<String, dynamic>> products) =>
      BackupFormat.encodeJson({
        'kind': BackupFormat.kind,
        DataSchema.key: DataSchema.current,
        'exportedAt': DateTime(2026, 11, 30, 18).toIso8601String(),
        'store': {'name': 'Old Shop'},
        'data': {
          'products': products,
          'members': [
            {'name': 'Ann', 'barcode': 'm1'},
          ],
          'history': [
            {
              'id': 'R1',
              'receiptNumber': 'R1',
              'completedAt': DateTime(2026, 11, 30).toIso8601String(),
              'revision': 0,
              'grandTotal': 5.0,
            },
          ],
          'cashEntries': const [],
        },
      });

  void setProfile() {
    StoreProfileState.notifier.value = StoreProfile(
      name: 'Corner Shop',
      setupComplete: true,
      tills: [Till.create('Front', pin: '1234')],
    );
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
    StoreProfileState.notifier.value = StoreProfile(
      name: 'Corner Shop',
      setupComplete: true,
      tills: [Till.create('Front', pin: '1234')],
    );
    Currencies.selectByCode('GBP');
    ns = 'shop${++counter}';
    files = FakeBackupFiles();
    LocalBackup.files = files;
    LocalBackup.debugSupported = true;
    LocalBackup.lastBackupAt.value = null;
  });

  tearDown(() async {
    LocalBackup.files = const SystemBackupFiles();
    LocalBackup.debugSupported = null;
    await CloudSync.instance.stop();
    CloudSync.instance.debugFirestore = null;
    CloudSync.instance.debugUser = null;
    data.disposeForTest();
  });

  group('file format', () {
    test('round trip keeps the data; till PINs never leave the device', () {
      Products.products
        ..clear()
        ..add(product('Tea', 'T1'));
      final Map<String, dynamic> json = BackupFormat.buildJson(
        now: DateTime(2026, 12, 3, 9),
      );
      final String text = BackupFormat.encodeJson(json);
      final till = StoreProfileState.current.tills.single;
      expect(text, isNot(contains(till.pinHash)));
      expect(text, isNot(contains(till.pinSalt)));
      final List tills = (json['store'] as Map)['tills'] as List;
      expect(tills.single.keys, unorderedEquals(['id', 'name']));

      final BackupPreview p = BackupPreview.parse(text);
      expect(p.storeName, 'Corner Shop');
      expect(p.exportedAt, DateTime(2026, 12, 3, 9));
      expect(p.counts['products'], 1);
      expect(p.data['products'].single['name'], 'Tea');
    });

    test('preview: metadata and counts; bad files are refused', () {
      final BackupPreview p = BackupPreview.parse(
        backupOf([product('Tea', 'T1'), product('Jam', 'J1')]),
      );
      expect(p.storeName, 'Old Shop');
      expect(p.exportedAt, DateTime(2026, 11, 30, 18));
      expect(p.schemaVersion, DataSchema.current);
      expect(p.counts['products'], 2);
      expect(p.counts['members'], 1);
      expect(p.counts['sales'], 1);

      expect(() => BackupPreview.parse('not json'), throwsFormatException);
      expect(() => BackupPreview.parse('{"a":1}'), throwsFormatException);
      expect(
        () => BackupPreview.parse(
          jsonEncode({'kind': BackupFormat.kind, 'data': 'x'}),
        ),
        throwsFormatException,
      );
      expect(
        () => BackupPreview.parse(
          jsonEncode({
            'kind': BackupFormat.kind,
            'data': {'products': 'oops'},
          }),
        ),
        throwsFormatException,
      );
      expect(
        () => BackupPreview.parse(
          jsonEncode({
            'kind': BackupFormat.kind,
            'data': {'members': []},
          }),
        ),
        throwsFormatException,
        reason: 'no products or sales',
      );
      expect(
        () => BackupPreview.parse(
          jsonEncode({
            'kind': BackupFormat.kind,
            DataSchema.key: DataSchema.current + 1,
            'data': {'products': []},
          }),
        ),
        throwsA(isA<SchemaTooNewException>()),
      );
    });

    test('file names are safe and dated', () {
      expect(
        LocalBackup.fileName(
          now: DateTime(2026, 12, 3, 9, 5),
          storeName: 'Sonia\'s Store / Main',
        ),
        'shopkeeper-backup-sonia-s-store-main-2026-12-03-0905',
      );
      expect(
        LocalBackup.fileName(now: DateTime(2026, 1, 2, 3, 4), storeName: ''),
        'shopkeeper-backup-2026-01-02-0304',
      );
    });
  });

  group('export', () {
    test('saves the whole store and remembers when', () async {
      await data.useAccount(ns);
      setProfile();
      Products.products.add(product('Tea', 'T1'));
      final DateTime at = DateTime(2026, 12, 3, 18, 30);

      final String? where = await LocalBackup.export(now: at);
      expect(where, contains('shopkeeper-backup-corner-shop-2026-12-03-1830'));
      final Uint8List bytes = files.saved.values.single;
      final BackupPreview p = BackupPreview.parse(utf8.decode(bytes));
      expect(p.data['products'].single['name'], 'Tea');
      expect(LocalBackup.lastBackupAt.value, at);

      LocalBackup.lastBackupAt.value = null;
      LocalBackup.refreshLastBackup();
      expect(LocalBackup.lastBackupAt.value, at);
    });

    test('cancel saves nothing and records nothing', () async {
      await data.useAccount(ns);
      files.cancel = true;
      expect(await LocalBackup.export(), isNull);
      expect(files.saved, isEmpty);
      expect(LocalBackup.lastBackupAt.value, isNull);
    });

    test('not in the demo, and not on unsupported platforms', () async {
      await data.useAccount(AppData.demoNamespace);
      expect(LocalBackup.allowed, isFalse);
      expect(LocalBackup.export, throwsStateError);

      await data.useAccount(ns);
      LocalBackup.debugSupported = false;
      expect(LocalBackup.export, throwsStateError);
      expect(files.saved, isEmpty);
    });
  });

  group('restore', () {
    test('replaces the data and saves it; the demo refuses', () async {
      await data.useAccount(ns);
      setProfile();
      Products.products.add(product('Current', 'C1'));
      CashBook.instance.load(const []);
      await data.saveNow();

      await RestoreService.restore(
        BackupPreview.parse(backupOf([product('Tea', 'T1')])),
      );
      expect(Products.products.single['name'], 'Tea');
      expect(Members.members.single['name'], 'Ann');
      // Store details and till PINs are kept.
      expect(StoreProfileState.current.name, 'Corner Shop');
      expect(StoreProfileState.current.tills.single.checkPin('1234'), isTrue);
      expect(StoreProfileState.current.tills.single.requiresPin, isTrue);

      // It was saved: reloading the store shows the restored data.
      await data.closeAccount();
      Products.products.clear();
      await data.useAccount(ns);
      expect(Products.products.single['name'], 'Tea');

      await data.useAccount(AppData.demoNamespace);
      expect(
        () => RestoreService.restore(
          BackupPreview.parse(backupOf([product('X', 'X1')])),
        ),
        throwsStateError,
      );
    });

    test('a syncing store merges the restore with the cloud', () async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      final CloudSync sync = CloudSync.instance;
      sync.debugFirestore = db;
      sync.debugUser = MockUser(uid: 'owner', email: 'owner@example.com');
      await data.useAccount(ns);

      // This till sold something that reached the cloud.
      History.historyNotifier.value = [
        {
          'id': 'NEW-1',
          'receiptNumber': 'NEW-1',
          'completedAt': DateTime(2026, 12, 2, 9).toIso8601String(),
          'revision': 0,
          'grandTotal': 3.0,
        },
      ];
      await sync.syncAfterSignIn(sync.debugUser!, namespace: ns);
      await pumpEventQueue();
      expect(sync.active, isTrue);

      // Restoring an older backup: its products and sale are uploaded,
      // and the newer sale in the cloud comes back.
      await RestoreService.restore(
        BackupPreview.parse(backupOf([product('Tea', 'T1')])),
      );
      await pumpEventQueue();
      expect(
        History.historyNotifier.value.map((s) => s['receiptNumber']),
        unorderedEquals(['R1', 'NEW-1']),
      );
      expect(Products.products.map((p) => p['name']), contains('Tea'));
      final cloudSales = await db
          .collection('users')
          .doc('owner')
          .collection('sales')
          .get();
      expect(cloudSales.docs.length, 2);
    });

    Future<BuildContext> pumpHost(WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late BuildContext ctx;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (c) {
                ctx = c;
                return const SizedBox(height: 10);
              },
            ),
          ),
        ),
      );
      await tester.pump();
      return ctx;
    }

    testWidgets('pick a file: cancel keeps everything; restore needs the '
        'tick', (tester) async {
      await tester.runAsync(() => data.useAccount(ns));
      Products.products.add(product('Current', 'C1'));
      files.toPick = PickedBackup(
        name: 'b.json',
        text: backupOf([product('Tea', 'T1')]),
      );
      final BuildContext ctx = await pumpHost(tester);

      // Cancelling the file dialog: nothing happens.
      files.cancel = true;
      expect(await RestoreFlow.fromFile(ctx), isFalse);
      files.cancel = false;

      // Cancel in the preview: nothing changes.
      final Future<bool> first = RestoreFlow.fromFile(ctx);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('restore-preview')), findsOneWidget);
      expect(find.text('Store: Old Shop'), findsOneWidget);
      expect(find.text('1 products'), findsOneWidget);
      expect(find.byKey(const Key('restore-sync-note')), findsNothing);
      await tester.tap(find.byKey(const Key('restore-cancel')));
      await tester.pumpAndSettle();
      expect(await first, isFalse);
      expect(Products.products.single['name'], 'Current');

      // Restore is disabled until the overwrite is ticked.
      final Future<bool> second = RestoreFlow.fromFile(ctx);
      await tester.pumpAndSettle();
      FilledButton confirm() =>
          tester.widget(find.byKey(const Key('restore-confirm')));
      expect(confirm().onPressed, isNull);
      await tester.tap(find.byKey(const Key('restore-understand')));
      await tester.pump();
      expect(confirm().onPressed, isNotNull);
      await tester.tap(find.byKey(const Key('restore-confirm')));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
      expect(await second, isTrue);
      expect(Products.products.single['name'], 'Tea');
    });

    testWidgets('an invalid or unreadable file says why and changes nothing', (
      tester,
    ) async {
      Products.products
        ..clear()
        ..add(product('Current', 'C1'));
      final BuildContext ctx = await pumpHost(tester);

      files.toPick = const PickedBackup(name: 'x.json', text: '{"kind":1}');
      Future<bool> r = RestoreFlow.fromFile(ctx);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('restore-invalid')), findsOneWidget);
      expect(find.textContaining('Nothing was changed'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(await r, isFalse);

      files.failWith = const FileSystemException('locked');
      r = RestoreFlow.fromFile(ctx);
      await tester.pumpAndSettle();
      expect(find.textContaining('could not be read'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(await r, isFalse);
      expect(Products.products.single['name'], 'Current');
    });

    testWidgets('the warning mentions the cloud merge when syncing', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: RestoreConfirmDialog(
              preview: BackupPreview.parse(backupOf([product('Tea', 'T1')])),
              syncing: true,
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('restore-sync-note')), findsOneWidget);
    });
  });

  group('Profile card', () {
    Future<void> pumpCard(WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: BackupCard()),
        ),
      );
      await tester.pump();
    }

    testWidgets('save backup shows where it went and the last time', (
      tester,
    ) async {
      await tester.runAsync(() => data.useAccount(ns));
      await pumpCard(tester);
      expect(
        find.text('Save the whole store to a file you keep.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('backup-export')));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('backup-saved')), findsOneWidget);
      expect(find.textContaining('Documents'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(files.saved, hasLength(1));
      expect(find.textContaining('Last saved'), findsOneWidget);
    });

    testWidgets('in the demo the buttons are off', (tester) async {
      await tester.runAsync(() => data.useAccount(AppData.demoNamespace));
      await pumpCard(tester);
      expect(find.text('The demo store isn\'t backed up.'), findsOneWidget);
      for (final String key in ['backup-export', 'backup-restore']) {
        final ButtonStyleButton b = tester.widget(find.byKey(Key(key)));
        expect(b.onPressed, isNull, reason: key);
      }
    });
  });

  group('docs', () {
    test('the privacy policy has the contact email, no placeholders', () {
      final String html = File('web/privacy.html').readAsStringSync();
      expect(html, isNot(contains('[CONTACT')));
      expect(html, contains('mailto:adilbhaia13@gmail.com'));
      expect(html, contains('id="delete"'));
      expect(html.toLowerCase(), contains('backup'));
    });

    test('.firebaserc names both projects and has no default', () {
      final Map rc = jsonDecode(File('.firebaserc').readAsStringSync()) as Map;
      final Map projects = rc['projects'] as Map;
      expect(projects['shopkeeper'], 'shopkeeper-pos-8cf87');
      expect(projects['store-myshop'], 'myshop-fc424');
      expect(projects.containsKey('default'), isFalse);
      final Map fb =
          jsonDecode(File('firebase.json').readAsStringSync()) as Map;
      expect((fb['hosting'] as Map)['public'], 'build/web');
    });

    test('the release notes describe local backups, not scheduled ones', () {
      final String md = File('docs/PLAY_RELEASE.md').readAsStringSync();
      expect(md, isNot(contains('[CONTACT EMAIL]')));
      expect(md, contains('adilbhaia13@gmail.com'));
      expect(md, contains('Backup & restore'));
      expect(md, contains('Blaze'));
      // The app and policy are hosted on the Shopkeeper project, where
      // web sign-in runs, not on a shop's store project.
      expect(md, contains('https://shopkeeper-pos-8cf87.web.app/privacy.html'));
      expect(md, isNot(contains('myshop-fc424.web.app')));
    });
  });
}
