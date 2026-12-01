import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/storage/shop_store.dart';
import 'package:shopkeeper/storage/sqlite_shop_store.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/tills/till_dialogs.dart';
import 'package:shopkeeper/tills/till_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final TillService tills = TillService.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    ShopStore.instance = SqliteShopStore(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    await AppData.instance.closeAccount();
    await AppData.instance.useAccount('till-test');
    await AppData.instance.saveStoreProfile(
      const StoreProfile(name: 'Till Shop', setupComplete: true),
    );
  });

  tearDown(() => AppData.instance.disposeForTest());

  group('Till', () {
    test('only a salted hash of the PIN is kept', () {
      final Till t = Till.create('Front', pin: '4821');
      expect(t.requiresPin, isTrue);
      expect(t.toJson().toString(), isNot(contains('4821')));
      expect(t.checkPin('4821'), isTrue);
      expect(t.checkPin('1111'), isFalse);
      // Same PIN, different till: different hash.
      expect(Till.create('Back', pin: '4821').pinHash, isNot(t.pinHash));
    });

    test('a till without a PIN opens without one', () {
      final Till t = Till.create('Front');
      expect(t.requiresPin, isFalse);
      expect(t.checkPin(''), isTrue);
      expect(t.toJson().containsKey('pinHash'), isFalse);
    });

    test('PINs are 4 to 8 digits', () {
      expect(Till.validatePin('1234'), isNull);
      expect(Till.validatePin('12345678'), isNull);
      expect(Till.validatePin('123'), isNotNull);
      expect(Till.validatePin('12a4'), isNotNull);
    });

    test('tills travel with the store profile', () {
      final StoreProfile p = StoreProfile(
        name: 'X',
        tills: [
          Till.create('One'),
          Till.create('Two', pin: '9999'),
        ],
      );
      final StoreProfile back = StoreProfile.fromJson(p.toJson());
      expect(back.tills.map((t) => t.name), ['One', 'Two']);
      expect(back.tills.last.checkPin('9999'), isTrue);
    });
  });

  group('TillService', () {
    test('a store always gets a first till, used by this device', () async {
      expect(tills.tills, isEmpty);
      await tills.ensureReady();
      expect(tills.tills, hasLength(1));
      expect(tills.activeTill?.name, 'Till 1');
      expect(LocalStore.instance.deviceName, 'Till 1');
    });

    test('the last till cannot be removed', () async {
      await tills.ensureReady();
      await expectLater(
        tills.remove(tills.tills.single),
        throwsA(isA<TillException>()),
      );
    });

    test('a PIN till needs its PIN to be used on a device', () async {
      await tills.ensureReady();
      final Till locked = await tills.add('Back counter', pin: '2468');
      await expectLater(
        tills.activate(locked, pin: '0000'),
        throwsA(isA<TillException>()),
      );
      expect(tills.activeTill?.name, 'Till 1');
      await tills.activate(locked, pin: '2468');
      expect(tills.activeTill?.name, 'Back counter');
      expect(LocalStore.instance.deviceName, 'Back counter');
    });

    test('names must be unique and PINs valid', () async {
      await tills.ensureReady();
      await expectLater(tills.add('till 1'), throwsA(isA<TillException>()));
      await expectLater(
        tills.add('Two', pin: '12'),
        throwsA(isA<TillException>()),
      );
      await tills.add('Two');
      expect(tills.tills, hasLength(2));
    });

    test('removing this device\'s till asks it to choose again', () async {
      await tills.ensureReady();
      final Till second = await tills.add('Two', pin: '1357');
      await tills.activate(second, pin: '1357');
      await tills.remove(second);
      expect(tills.activeTill, isNull);
      expect(tills.needsChoice, isTrue);
    });

    test('each device chooses its own till', () async {
      await tills.ensureReady();
      final Till two = await tills.add('Two');
      // Another device: same store (same profile), its own choice.
      await LocalStore.instance.setActiveTillId('till-test', two.id);
      expect(tills.activeTill?.name, 'Two');
    });

    test('the demo keeps its till choice in memory only', () async {
      await AppFlow.instance.startDemo();
      await tills.ensureReady();
      expect(tills.activeTill?.name, 'Demo till');
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys().where((k) => k.contains('.demo.')), isEmpty);
    });
  });

  testWidgets('adding a till asks for a PIN unless "No PIN required"', (
    tester,
  ) async {
    TillForm? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async => result = await showTillFormDialog(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Till name'),
      'Two',
    );

    // PIN required by default: saving without one is refused.
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Use 4 to 8 digits.'), findsOneWidget);
    expect(result, isNull);

    // Mismatched confirmation is refused too.
    await tester.enterText(
      find.widgetWithText(TextFormField, 'PIN (4–8 digits)'),
      '1234',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Confirm PIN'),
      '4321',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('The PINs don\'t match.'), findsOneWidget);

    // "No PIN required" hides the PIN fields and saves without one.
    await tester.tap(find.text('No PIN required'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm PIN'), findsNothing);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result?.name, 'Two');
    expect(result?.pin, isNull);
  });
}
