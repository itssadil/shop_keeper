import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/utils/lists.dart';

/// The cloud is the shop's only backup now: a device that signs in with
/// nothing on it must get the whole store back, and tills that were offline
/// must not lose each other's sales.
const String uid = 'shop-owner';
const String stateKey = 'sync.$uid.state.v2';

final CloudSync sync = CloudSync.instance;

/// Wipes everything this device holds, like a reinstall.
Future<void> wipeDevice() async {
  await sync.stop();
  Products.products.clear();
  Discounts.discounts.clear();
  Members.members.clear();
  History.historyNotifier.value = [];
  CashBook.instance.load(const []);
  PaymentMethods.reset();
  Membership.policy.value = const MembershipPolicy();
  await LocalStore.instance.writeJson(stateKey, null);
}

Future<void> signIn() async {
  await sync.syncAfterSignIn(
    sync.debugUser!,
    namespace: AppData.instance.namespace,
  );
  await pumpEventQueue();
}

Map<String, dynamic> sale(String receipt, double total, DateTime at) => {
  'id': receipt,
  'receiptNumber': receipt,
  'completedAt': at,
  'revision': 0,
  'paymentMethod': 'Cash',
  'grandTotal': total,
  'items': [
    {'name': 'Tea', 'barcode': 'T1', 'price': total, 'quantity': 1},
  ],
};

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    sync.debugFirestore = FakeFirebaseFirestore();
    sync.debugUser = MockUser(uid: uid, email: 'owner@example.com');
    await wipeDevice();
  });

  tearDown(wipeDevice);

  test('a new or reinstalled device gets the whole store back', () async {
    // The shop as one till has it.
    await signIn();
    Products.products.addAll([
      {'name': 'Tea', 'barcode': 'T1', 'price': 2.5, 'stock': 40},
      {'name': 'Jam', 'barcode': 'J1', 'price': 4.0, 'stock': 3},
    ]);
    Discounts.discounts.add({
      'type': 'discount',
      'name': 'Spring 10%',
      'barcode': 'D1',
      'discountType': 'percentage',
      'discountValue': 10,
    });
    Members.members.add(Membership.newMember(name: 'Ann', phone: '0700'));
    History.historyNotifier.value = [
      sale('SS-0001', 2.5, DateTime(2026, 12, 1, 9)),
      sale('SS-0002', 4.0, DateTime(2026, 12, 1, 10)),
    ];
    CashBook.instance.openShift(50);
    PaymentMethods.add('bKash');
    expect(
      Membership.setPolicy(membershipOn: true, minSpend: 600, months: 6),
      isNull,
    );
    await sync.push();
    await pumpEventQueue();
    // A refund later on: kept as a revision of the first sale.
    History.historyNotifier.value = [
      {
        ...(History.historyNotifier.value.first as Map),
        'revision': 1,
        'isRefunded': true,
        'updatedAt': DateTime(2026, 12, 1, 11).toIso8601String(),
      },
      History.historyNotifier.value.last,
    ];
    await sync.push();
    await pumpEventQueue();

    // Reinstall: nothing left on the device.
    await wipeDevice();
    expect(Products.products, isEmpty);
    expect(PaymentMethods.methods, isNot(contains('bKash')));

    await signIn();
    expect(
      Products.products.map((p) => '${p['name']} ${p['stock']}'),
      unorderedEquals(['Tea 40', 'Jam 3']),
    );
    expect(Discounts.discounts.map((d) => d['name']), contains('Spring 10%'));
    expect(Members.members.map((m) => m['name']), ['Ann']);
    expect(
      History.historyNotifier.value.map((s) => s['receiptNumber']),
      unorderedEquals(['SS-0001', 'SS-0002']),
    );
    final Map refunded = History.historyNotifier.value.firstWhere(
      (s) => s['receiptNumber'] == 'SS-0001',
    );
    expect(refunded['isRefunded'], isTrue);
    expect(CashBook.instance.entries.value, hasLength(1));
    expect(PaymentMethods.methods, contains('bKash'));
    expect(Membership.policy.value.membershipOn, isTrue);
    expect(Membership.policy.value.minSpend, 600);
    expect(Membership.policy.value.months, 6);
  });

  test('sales made on two offline tills both reach both tills', () async {
    // Both tills start in sync, then sell while offline.
    await signIn();
    await sync.stop();
    final dynamic startState = LocalStore.instance.readJson(stateKey);

    History.historyNotifier.value = [
      sale('A-0001', 5, DateTime(2026, 12, 2, 9)),
    ];
    await signIn(); // till A comes back online
    await sync.push();
    await pumpEventQueue();
    await sync.stop();

    // Till B: its own offline sale, still holding only what it had.
    History.historyNotifier.value = [
      sale('B-0001', 7, DateTime(2026, 12, 2, 9, 5)),
    ];
    await LocalStore.instance.writeJson(stateKey, startState);
    await signIn();
    await sync.push();
    await pumpEventQueue();
    expect(
      History.historyNotifier.value.map((s) => s['receiptNumber']),
      unorderedEquals(['A-0001', 'B-0001']),
    );

    // And till A, after a reinstall, sees both.
    await wipeDevice();
    await signIn();
    expect(
      History.historyNotifier.value.map((s) => s['receiptNumber']),
      unorderedEquals(['A-0001', 'B-0001']),
    );
  });
}
