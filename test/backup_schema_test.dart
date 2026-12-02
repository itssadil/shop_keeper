import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/backup/backup_export_card.dart';
import 'package:shopkeeper/backup/backup_service.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/data_schema.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

/// Schema versions on saved data, and Profile → Data backup & export.
void main() {
  final Map<String, String> written = {};

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = StoreProfile(
      name: 'Corner Shop',
      setupComplete: true,
      tills: [Till.create('Front', pin: '1234')],
    );
    Currencies.selectByCode('GBP');
    Products.products
      ..clear()
      ..add({
        'type': 'product',
        'name': '=HYPERLINK("x")',
        'barcode': 'SH1',
        'price': 50.0,
        'ogPrice': 25.0,
        'stock': 7,
        'discountType': 'amount',
        'discountValue': 0,
      });
    Members.members
      ..clear()
      ..add({
        'name': 'Ann, "Annie"',
        'barcode': 'm-000000000001',
        'phone': '07700900123',
        'tier': 'gold',
      });
    History.historyNotifier.value = [
      {
        'receiptNumber': 'TS1',
        'completedAt': DateTime(2026, 12, 1, 9).toIso8601String(),
        'paymentMethod': 'Cash',
        'subtotal': 50.0,
        'tax': 0.0,
        'grandTotal': 50.0,
        'status': 'Voided',
        'lastAdjustReason': 'Damaged',
      },
    ];
    CashBook.instance.load(const []);
    written.clear();
    BackupService.writer = (name, content) async {
      written[name] = content;
      return '/backups/$name';
    };
    BackupService.lastBackup.value = null;
    AppData.instance.newerSchema.value = null;
  });

  group('DataSchema', () {
    test('reads versions; missing or junk is version 1', () {
      expect(DataSchema.versionOf(null), 1);
      expect(DataSchema.versionOf('x'), 1);
      expect(DataSchema.versionOf(0), 1);
      expect(DataSchema.versionOf('2'), 2);
      expect(DataSchema.versionOf(3), 3);
      expect(DataSchema.isNewer(DataSchema.current), isFalse);
      expect(DataSchema.isNewer(DataSchema.current + 1), isTrue);
    });

    test('v1 → current: cleans lists, keeps unknown fields', () {
      final Map<String, dynamic> old = {
        'products': [
          {'name': 'A'},
          'junk',
          null,
        ],
        'history': [
          {'receiptNumber': 'R1'},
        ],
        'somethingNew': {'keep': true},
      };
      final Map<String, dynamic> out = DataSchema.migrate(old);
      expect(out[DataSchema.key], DataSchema.current);
      expect(out['products'], [
        {'name': 'A'},
      ]);
      expect(out['somethingNew'], {'keep': true});
      expect(old['products'], hasLength(3), reason: 'input is not changed');
    });

    test('v2 cart → v3: gets an empty parked list', () {
      final Map<String, dynamic> out = DataSchema.migrate({
        DataSchema.key: 2,
        'items': [
          {'name': 'A'},
        ],
      });
      expect(out['parked'], isEmpty);
      expect(out['items'], hasLength(1));
    });

    test('data from a newer app is refused, not rewritten', () {
      expect(
        () => DataSchema.migrate({DataSchema.key: DataSchema.current + 1}),
        throwsA(isA<SchemaTooNewException>()),
      );
      final List before = List.of(Products.products);
      AppData.instance.applySnapshot({
        DataSchema.key: DataSchema.current + 1,
        'products': [
          {'name': 'From the future'},
        ],
      });
      expect(AppData.instance.newerSchema.value, DataSchema.current + 1);
      expect(Products.products, before);
      AppData.instance.newerSchema.value = null;
    });

    test('an old snapshot (no version) still loads', () {
      AppData.instance.applySnapshot({
        'products': [
          {'name': 'Old', 'barcode': 'O1', 'price': 1.0},
          'junk',
        ],
      });
      expect(AppData.instance.newerSchema.value, isNull);
      expect(Products.products.single['name'], 'Old');
    });

    test('snapshots are stamped with the current version', () {
      expect(AppData.instance.snapshot()[DataSchema.key], DataSchema.current);
    });
  });

  group('backup', () {
    test('JSON: versioned, everything in it, no till PINs', () async {
      final BackupResult r = await BackupService.exportJson(
        now: DateTime(2026, 12, 2, 8, 5),
      );
      expect(r.paths, ['/backups/shopkeeper-backup-20261202-0805.json']);
      final Map decoded = jsonDecode(written.values.single) as Map;
      expect(decoded['kind'], BackupService.kind);
      expect(decoded[DataSchema.key], DataSchema.current);
      expect((decoded['data'] as Map)['products'], hasLength(1));
      expect((decoded['data'] as Map)['members'], hasLength(1));
      final Map till = ((decoded['store'] as Map)['tills'] as List).single;
      expect(till.keys, unorderedEquals(['id', 'name']));
      expect(written.values.single, isNot(contains('pinHash')));

      // Reads back, and an older backup is upgraded.
      final Map<String, dynamic> back = BackupService.readJson(
        written.values.single,
      );
      expect((back['data'] as Map)[DataSchema.key], DataSchema.current);
      final Map<String, dynamic> older = BackupService.readJson(
        jsonEncode({
          'kind': BackupService.kind,
          DataSchema.key: 1,
          'data': {
            'products': [
              {'name': 'A'},
              7,
            ],
          },
        }),
      );
      expect((older['data'] as Map)['products'], hasLength(1));
      expect(
        () => BackupService.readJson('{"hello": 1}'),
        throwsFormatException,
      );
    });

    test('CSV: four files, quoted, formulas kept as text', () async {
      final BackupResult r = await BackupService.exportCsv(
        now: DateTime(2026, 12, 2, 8, 5),
      );
      expect(r.paths, hasLength(4));
      expect(r.folder, '/backups');
      final String products = written['products-20261202-0805.csv']!;
      expect(products.split('\r\n').first, startsWith('Name,Barcode'));
      expect(products, contains('"\'=HYPERLINK(""x"")",SH1,50.00,25.00,7'));
      final String members = written['members-20261202-0805.csv']!;
      expect(members, contains('"Ann, ""Annie""",m-000000000001'));
      final String sales = written['sales-20261202-0805.csv']!;
      expect(sales, contains('TS1,'));
      expect(sales, contains('Damaged'));
      expect(written['cashbook-20261202-0805.csv'], startsWith('Date,Type'));
    });

    test('last backup time is saved; reminder after a week', () async {
      expect(BackupService.lastBackupAt, isNull);
      expect(BackupService.needsReminder(null), isTrue);
      final DateTime at = DateTime(2026, 12, 2, 8);
      await BackupService.exportJson(now: at);
      expect(BackupService.lastBackupAt, at);
      expect(BackupService.lastBackup.value, at);
      expect(
        BackupService.needsReminder(at, now: at.add(const Duration(days: 3))),
        isFalse,
      );
      expect(
        BackupService.needsReminder(at, now: at.add(const Duration(days: 8))),
        isTrue,
      );
    });
  });

  testWidgets('Profile card: reminder, then one-tap export', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(
          body: SingleChildScrollView(child: BackupExportCard()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('backup-reminder')), findsOneWidget);
    expect(find.textContaining('No backup exported'), findsOneWidget);

    await tester.tap(find.byKey(const Key('export-json')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('backup-last')), findsOneWidget);
    expect(find.textContaining('Last backup'), findsOneWidget);
    expect(find.textContaining('saved to /backups'), findsOneWidget);
    expect(written.keys.single, endsWith('.json'));

    await tester.tap(find.byKey(const Key('export-csv')));
    await tester.pumpAndSettle();
    expect(written, hasLength(5));

    AppData.instance.newerSchema.value = 9;
    await tester.pump();
    expect(find.byKey(const Key('schema-newer-warning')), findsOneWidget);
    AppData.instance.newerSchema.value = null;
  });
}
