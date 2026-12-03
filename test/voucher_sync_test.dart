import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/payments/refund_tenders.dart';
import 'package:shopkeeper/payments/split_payment.dart';
import 'package:shopkeeper/payments/vouchers.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/services/json_codec.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/storage/shop_store.dart';
import 'package:shopkeeper/storage/sqlite_shop_store.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const String uid = 'shop-owner';
const String stateKey = 'sync.$uid.state.v2';

/// What one till keeps locally.
class Till {
  List<Map<String, dynamic>> vouchers = [];
  dynamic syncState;
}

late FakeFirebaseFirestore db;
final CloudSync sync = CloudSync.instance;
final AppData data = AppData.instance;

/// Loads [t]'s vouchers, syncs, runs [actions], uploads, and keeps what the
/// till then holds.
Future<void> runOn(Till t, [Future<void> Function()? actions]) async {
  Products.products.clear();
  Discounts.discounts.clear();
  Members.members.clear();
  History.historyNotifier.value = [];
  CashBook.instance.load(const []);
  Vouchers.load(t.vouchers);
  await LocalStore.instance.writeJson(stateKey, t.syncState);
  await sync.syncAfterSignIn(sync.debugUser!, namespace: data.namespace);
  await pumpEventQueue();
  if (actions != null) {
    await actions();
    await sync.push();
    await pumpEventQueue();
  }
  await sync.stop();
  t.vouchers = Vouchers.toJsonList();
  t.syncState = LocalStore.instance.readJson(stateKey);
}

CollectionReference<Map<String, dynamic>> moves() =>
    db.collection('users').doc(uid).collection('voucherMoves');

Voucher onTill(Till t, String code) {
  Vouchers.load(t.vouchers);
  return Vouchers.find(code)!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  int counter = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    ShopStore.instance = SqliteShopStore(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    await data.closeAccount();
    await data.useAccount('vouchers${++counter}');
    db = FakeFirebaseFirestore();
    sync.debugFirestore = db;
    sync.debugUser = MockUser(uid: uid, email: 'owner@example.com');
    Vouchers.onChanged = null;
    Vouchers.debugRandom = Random(counter);
  });

  tearDown(() async {
    await sync.stop();
    sync.debugFirestore = null;
    sync.debugUser = null;
    Vouchers.load(const []);
    data.disposeForTest();
  });

  test('a voucher sold on one till can be spent on another', () async {
    final Till a = Till();
    final Till b = Till();
    late String code;
    await runOn(a, () async {
      code = Vouchers.issue(kind: VoucherKind.gift, amount: 30).code;
    });
    expect((await moves().get()).docs, hasLength(1));

    await runOn(b);
    expect(onTill(b, code).balance, 30);
    expect(onTill(b, code).expiresAt, isNotNull);

    await runOn(b, () async => Vouchers.redeem(code, 12));
    await runOn(a);
    expect(onTill(a, code).balance, 18);
    expect(onTill(a, code).moves.map((m) => m.type), ['issue', 'redeem']);
  });

  test('two tills redeeming at the same time both count', () async {
    final Till a = Till();
    final Till b = Till();
    late String code;
    await runOn(a, () async {
      code = Vouchers.issue(kind: VoucherKind.gift, amount: 30).code;
    });
    await runOn(b);

    // Both spend part of it before either syncs again.
    await runOn(a, () async => Vouchers.redeem(code, 10));
    await runOn(b, () async => Vouchers.redeem(code, 15));
    await runOn(a);
    expect(onTill(a, code).balance, 5, reason: '30 − 10 − 15');
    expect(onTill(b, code).balance, 5);
    expect((await moves().get()).docs, hasLength(3));

    // Syncing again changes nothing (moves are never applied twice).
    await runOn(a);
    await runOn(b);
    expect(onTill(a, code).balance, 5);
    expect(onTill(b, code).moves, hasLength(3));
    expect((await moves().get()).docs, hasLength(3));
  });

  test(
    'a refund to store credit on one till is usable on the others',
    () async {
      final Till a = Till();
      final Till b = Till();
      late String code;
      await runOn(a, () async {
        final Map<String, dynamic> sale = {
          'grandTotal': 40.0,
          'memberId': 'm1',
          'memberName': 'Sam',
          'paymentMethod': 'Cash',
        };
        final Map<String, dynamic> entry = {};
        code = RefundTenders.settle(sale, entry, 40, toStoreCredit: true)!.code;
        expect(entry[SalePayments.refundMethodKey], Vouchers.creditMethod);
      });
      await runOn(b);
      Vouchers.load(b.vouchers);
      expect(Vouchers.creditFor('m1').single.code, code);
      expect(Vouchers.find(code)!.balance, 40);
      expect(Vouchers.find(code)!.memberName, 'Sam');
    },
  );

  test('applyRemote merges by move id and keeps balances right', () {
    final Voucher v = Vouchers.issue(
      kind: VoucherKind.credit,
      amount: 20,
      now: DateTime(2026, 12, 1),
    );
    final Map header = v.headerJson();
    final Map redeem = {
      'id': 'r1',
      'at': DateTime(2026, 12, 2).toIso8601String(),
      'type': 'redeem',
      'amount': -8.0,
    };
    expect(Vouchers.applyRemote([(header, redeem)]), isTrue);
    expect(Vouchers.find(v.code)!.balance, 12);
    expect(Vouchers.applyRemote([(header, redeem)]), isFalse);
    expect(Vouchers.find(v.code)!.balance, 12);

    // A voucher only another till has heard of.
    final Map otherHeader = {
      'code': 'GV-ZZZZ-YYYY',
      'kind': 'gift',
      'initial': 15.0,
      'issuedAt': DateTime(2026, 12, 1).toIso8601String(),
    };
    expect(
      Vouchers.applyRemote([
        (
          otherHeader,
          {
            'id': 'i1',
            'at': DateTime(2026, 12, 1).toIso8601String(),
            'type': 'issue',
            'amount': 15.0,
          },
        ),
      ]),
      isTrue,
    );
    expect(Vouchers.find('gv zzzz yyyy')!.balance, 15);
    expect(Vouchers.all.value, hasLength(2));
  });

  test('moves saved before ids existed get stable ids', () {
    final Map<String, dynamic> old = {
      'at': DateTime(2026, 11, 1).toIso8601String(),
      'type': 'issue',
      'amount': 10,
    };
    expect(
      VoucherMove.fromJson(old)!.id,
      VoucherMove.fromJson(Map.of(old))!.id,
    );
    expect(VoucherMove.fromJson(old)!.id, startsWith('legacy-'));
  });

  test('demo mode never writes vouchers to the store database, and live '
      'changes never reach the demo', () async {
    final String account = data.namespace;
    await sync.syncAfterSignIn(sync.debugUser!, namespace: account);
    await pumpEventQueue();

    await data.useAccount(AppData.demoNamespace);
    expect(Vouchers.all.value, isEmpty);
    Vouchers.issue(kind: VoucherKind.gift, amount: 25);
    await sync.push();
    await pumpEventQueue();
    expect((await moves().get()).docs, isEmpty);

    // Another till sells a voucher meanwhile: not shown in the demo.
    await moves().doc('GV-AAAA-BBBB_x1').set({
      'code': 'GV-AAAA-BBBB',
      'voucher': AppJson.encode({
        'code': 'GV-AAAA-BBBB',
        'kind': 'gift',
        'initial': 10.0,
        'issuedAt': DateTime(2026, 12, 1).toIso8601String(),
      }),
      'json': AppJson.encode({
        'id': 'x1',
        'at': DateTime(2026, 12, 1).toIso8601String(),
        'type': 'issue',
        'amount': 10.0,
      }),
      'serverUpdatedAt': FieldValue.serverTimestamp(),
    });
    await pumpEventQueue();
    expect(Vouchers.find('GV-AAAA-BBBB'), isNull);
    expect(Vouchers.all.value, hasLength(1), reason: 'only the demo voucher');

    // Back in the store, the next sync brings the other till's voucher.
    await sync.stop();
    await data.useAccount(account);
    await sync.syncAfterSignIn(sync.debugUser!, namespace: account);
    await pumpEventQueue();
    expect(Vouchers.find('GV-AAAA-BBBB')?.balance, 10);
    expect(Vouchers.all.value, hasLength(1), reason: 'no demo voucher');
  });
}
