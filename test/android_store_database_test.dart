import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/models/firebase_user_config.dart';
import 'package:shopkeeper/services/shopkeeper_accounts.dart';
import 'package:shopkeeper/services/store_profile.dart';

const FirebaseUserConfig web = FirebaseUserConfig(
  apiKey: 'AIzaSyA1234567890abcdefghijklmnopqrstuv',
  appId: '1:123456789012:web:abc123',
  messagingSenderId: '123456789012',
  projectId: 'my-shop-1234',
);

const FirebaseUserConfig android = FirebaseUserConfig(
  apiKey: 'AIzaSyA1234567890abcdefghijklmnopqrstuv',
  appId: '1:123456789012:android:def456',
  messagingSenderId: '123456789012',
  projectId: 'my-shop-1234',
);

void main() {
  group('Android store database settings', () {
    test('Android uses the saved web settings when it has none', () {
      const ShopkeeperAccount account = ShopkeeperAccount(
        uid: 'u',
        profile: StoreProfile(),
        storeDatabases: {'web': web},
      );
      expect(account.storeDatabaseFor('android'), web);
      expect(account.usesWebFallback('android'), isTrue);
      expect(account.usesWebFallback('web'), isFalse);
    });

    test('Android\'s own saved settings override the web ones', () {
      const ShopkeeperAccount account = ShopkeeperAccount(
        uid: 'u',
        profile: StoreProfile(),
        storeDatabases: {'web': web, 'android': android},
      );
      expect(account.storeDatabaseFor('android'), android);
      expect(account.usesWebFallback('android'), isFalse);
      expect(account.storeDatabaseFor('web'), web);
    });

    test('nothing saved: no settings, no fallback', () {
      const ShopkeeperAccount account = ShopkeeperAccount(
        uid: 'u',
        profile: StoreProfile(),
      );
      expect(account.storeDatabaseFor('android'), isNull);
      expect(account.usesWebFallback('android'), isFalse);
    });

    test('a web App ID is accepted on Android, not on iOS', () {
      expect(
        web.validate(platform: TargetPlatform.android, isWeb: false),
        isEmpty,
      );
      expect(
        android.validate(platform: TargetPlatform.android, isWeb: false),
        isEmpty,
      );
      expect(
        web.validate(platform: TargetPlatform.iOS, isWeb: false),
        anyElement(contains('"web" app')),
      );
      expect(
        android.validate(isWeb: true),
        anyElement(contains('"android" app')),
      );
    });
  });
}
