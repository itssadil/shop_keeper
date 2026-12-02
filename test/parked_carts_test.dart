import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cart/parked_carts.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

/// Park / hold a sale and resume it later; stock only moves at checkout.
void main() {
  Map<String, dynamic> product(String name, String code, double price) => {
    'type': 'product',
    'name': name,
    'barcode': code,
    'ogPrice': price / 2,
    'price': price,
    'discountType': 'amount',
    'discountValue': 0,
    'stock': 10,
    'isSelected': false,
  };

  Map<String, dynamic> line(String name, String code, double price, int q) => {
    ...product(name, code, price),
    'quantity': q,
    'isSelected': true,
  };

  Map<String, dynamic> ann() => {
    'name': 'Ann',
    'barcode': 'm-000000000001',
    Membership.idKey: 'id-1',
    'tier': 'blue',
  };

  int stockOf(String code) =>
      (Products.products.firstWhere((p) => p['barcode'] == code)
              as Map)['stock']
          as int;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile(
      receiptPrefix: 'TS',
      taxPercent: 0,
      setupComplete: true,
    );
    Currencies.selectByCode('GBP');
    Products.products
      ..clear()
      ..addAll([product('Shoes', 'SH1', 50), product('Hat', 'HT1', 20)]);
    Discounts.discounts.clear();
    Members.members
      ..clear()
      ..add(ann());
    History.historyNotifier.value = [];
    Cart.cart.clear();
    Cart.member = null;
    Cart.defaultDiscountApplied = false;
    ParkedCarts.load(const []);
    ParkedCarts.onChanged = null;
  });

  tearDown(() {
    Cart.member = null;
    ParkedCarts.load(const []);
  });

  group('model', () {
    test('park keeps items, member, note and time; empties the cart', () {
      Cart.cart.addAll([line('Shoes', 'SH1', 50, 2)]);
      Cart.member = Membership.findById('id-1');
      Cart.defaultDiscountApplied = true;
      int changes = 0;
      ParkedCarts.onChanged = () => changes++;
      final DateTime at = DateTime(2026, 12, 1, 10, 30);
      final ParkedCart? c = ParkedCarts.park(note: ' red coat ', now: at);

      expect(c, isNotNull);
      expect(c!.parkedAt, at);
      expect(c.note, 'red coat');
      expect(c.itemCount, 2);
      expect(c.total, closeTo(100, 1e-9));
      expect(c.memberName, 'Ann');
      expect(c.defaultDiscountApplied, isTrue);
      expect(Cart.cart, isEmpty);
      expect(Cart.member, isNull);
      expect(Cart.defaultDiscountApplied, isFalse);
      expect(ParkedCarts.count, 1);
      expect(changes, 1);
      expect(stockOf('SH1'), 10, reason: 'parking never takes stock');
    });

    test('an empty cart cannot be parked', () {
      expect(ParkedCarts.park(), isNull);
      Cart.cart.add({...line('Hat', 'HT1', 20, 1), 'isSelected': false});
      expect(ParkedCarts.park(), isNull);
      expect(ParkedCarts.count, 0);
    });

    test('resume restores the cart with today\'s stock and member', () {
      Cart.cart.add(line('Shoes', 'SH1', 50, 2));
      Cart.member = Membership.findById('id-1');
      final ParkedCart c = ParkedCarts.park()!;
      // While parked: stock sold elsewhere and Ann upgraded.
      (Products.products.first as Map)['stock'] = 3;
      Membership.upgrade(
        Members.members.first as Map<String, dynamic>,
        MemberTier.bronze,
      );

      expect(ParkedCarts.resume(c.id), isNotNull);
      expect(ParkedCarts.count, 0);
      final Map restored = Cart.cart.single as Map;
      expect(restored['quantity'], 2);
      expect(restored['stock'], 3);
      expect(Membership.tierOf(Cart.member!), MemberTier.bronze);
    });

    test('a member deleted while parked is not brought back', () {
      Cart.cart.add(line('Hat', 'HT1', 20, 1));
      Cart.member = Membership.findById('id-1');
      final ParkedCart c = ParkedCarts.park()!;
      Members.members.clear();
      ParkedCarts.resume(c.id);
      expect(Cart.cart, hasLength(1));
      expect(Cart.member, isNull);
    });

    test('resuming with a sale on the till swaps them', () {
      Cart.cart.add(line('Shoes', 'SH1', 50, 1));
      final ParkedCart first = ParkedCarts.park()!;
      Cart.cart.add(line('Hat', 'HT1', 20, 3));
      ParkedCarts.resume(first.id);
      expect((Cart.cart.single as Map)['name'], 'Shoes');
      expect(ParkedCarts.count, 1);
      expect(ParkedCarts.parked.value.single.items.single['name'], 'Hat');
    });

    test('delete, unknown ids and the limit', () {
      for (int i = 0; i < ParkedCarts.maxParked; i++) {
        Cart.cart.add(line('Hat', 'HT1', 20, 1));
        expect(ParkedCarts.park(), isNotNull);
      }
      Cart.cart.add(line('Hat', 'HT1', 20, 1));
      expect(ParkedCarts.isFull, isTrue);
      expect(ParkedCarts.park(), isNull);
      expect(Cart.cart, hasLength(1), reason: 'a refused park keeps the cart');
      expect(ParkedCarts.resume('nope'), isNull);
      expect(ParkedCarts.remove('nope'), isFalse);
      expect(ParkedCarts.remove(ParkedCarts.parked.value.first.id), isTrue);
      expect(ParkedCarts.count, ParkedCarts.maxParked - 1);
    });

    test('saved and loaded (JSON round trip)', () {
      Cart.cart.add(line('Shoes', 'SH1', 50, 2));
      Cart.member = Membership.findById('id-1');
      ParkedCarts.park(note: 'back soon');
      final List<Map<String, dynamic>> json = ParkedCarts.toJsonList();
      ParkedCarts.load(const []);
      ParkedCarts.load([
        ...json,
        'junk',
        {'id': ''},
      ]);
      final ParkedCart c = ParkedCarts.parked.value.single;
      expect(c.note, 'back soon');
      expect(c.items.single['quantity'], 2);
      expect(c.memberName, 'Ann');
    });
  });

  group('Home screen', () {
    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> pumpHome(WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: HomeScreen()),
        ),
      );
      await settle(tester);
    }

    testWidgets('park, see the badge, resume, then sell', (tester) async {
      Cart.cart.add(line('Shoes', 'SH1', 50, 2));
      await pumpHome(tester);
      expect(find.byKey(const Key('parked-carts')), findsNothing);

      await tester.tap(find.byKey(const Key('park-sale')));
      await settle(tester);
      await tester.enterText(find.byKey(const Key('park-note')), 'red coat');
      await tester.tap(find.byKey(const Key('confirm-park')));
      await settle(tester);

      expect(Cart.cart, isEmpty);
      expect(find.text('Parked (1)'), findsOneWidget);
      expect(find.byKey(const Key('park-sale')), findsNothing);
      expect(stockOf('SH1'), 10);

      await tester.tap(find.byKey(const Key('parked-carts')));
      await settle(tester);
      expect(find.textContaining('red coat'), findsOneWidget);
      expect(find.text('2 items · £100.00'), findsOneWidget);
      final String id = ParkedCarts.parked.value.single.id;
      await tester.tap(find.byKey(Key('resume-parked-$id')));
      await settle(tester);

      expect(ParkedCarts.count, 0);
      expect(find.byKey(const Key('parked-carts')), findsNothing);
      expect((Cart.cart.single as Map)['quantity'], 2);
      expect(stockOf('SH1'), 10, reason: 'still nothing taken');

      final Finder pay = find.text('Print Receipt & Complete Sale');
      await tester.ensureVisible(pay);
      await tester.tap(pay);
      await settle(tester);
      await tester.tap(find.text('Done'));
      await settle(tester);
      expect(stockOf('SH1'), 8, reason: 'stock goes at checkout');
    });

    testWidgets('cancel keeps the cart; delete removes a parked sale', (
      tester,
    ) async {
      Cart.cart.add(line('Hat', 'HT1', 20, 1));
      await pumpHome(tester);
      await tester.tap(find.byKey(const Key('park-sale')));
      await settle(tester);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(Cart.cart, hasLength(1));
      expect(ParkedCarts.count, 0);

      await tester.tap(find.byKey(const Key('park-sale')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('confirm-park')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('parked-carts')));
      await settle(tester);
      final String id = ParkedCarts.parked.value.single.id;
      await tester.tap(find.byKey(Key('delete-parked-$id')));
      await settle(tester);
      expect(ParkedCarts.count, 0);
      // The last one gone: the sheet closes and the badge goes.
      expect(find.byKey(const Key('parked-list')), findsNothing);
      expect(find.byKey(const Key('parked-carts')), findsNothing);
      expect(stockOf('HT1'), 10);
    });
  });
}
