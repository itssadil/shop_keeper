import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/data_schema.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

/// Schema versions on saved data: reading, upgrading and refusing newer.
void main() {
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
}
