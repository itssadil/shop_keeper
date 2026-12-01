import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/models/firebase_user_config.dart';
import 'package:shopkeeper/services/json_codec.dart';
import 'package:shopkeeper/services/store_profile.dart';

const FirebaseUserConfig _validAndroid = FirebaseUserConfig(
  apiKey: 'AIzaSyA1234567890abcdefghijklmnopqrstuv',
  appId: '1:123456789012:android:abcdef0123456789',
  messagingSenderId: '123456789012',
  projectId: 'my-shop-1234',
  googleWebClientId: '123456789012-abc.apps.googleusercontent.com',
);

void main() {
  group('AppJson', () {
    test('round-trips DateTimes and nested maps', () {
      final DateTime at = DateTime(2026, 11, 30, 12, 34, 56);
      final sale = {
        'id': '1',
        'completedAt': at,
        'items': [
          {'name': 'Shoes', 'price': 80.0, 'quantity': 2},
        ],
        'refundHistory': <dynamic>[],
      };
      final dynamic back = AppJson.decode(AppJson.encode(sale));
      expect(back, isA<Map<String, dynamic>>());
      expect(back['completedAt'], at);
      expect((back['items'] as List).first, isA<Map<String, dynamic>>());
      expect((back['items'] as List).first['price'], 80.0);
    });

    test('NaN and infinity become 0 instead of failing to save', () {
      final dynamic back = AppJson.decode(
        AppJson.encode({'a': double.nan, 'b': double.infinity}),
      );
      expect(back, {'a': 0.0, 'b': 0.0});
    });
  });

  group('StoreProfile', () {
    test('json round-trip', () {
      final StoreProfile p = const StoreProfile().copyWith(
        name: 'Corner Shop',
        taxPercent: 20,
        setupComplete: true,
      );
      final StoreProfile back = StoreProfile.fromJson(
        AppJson.decode(AppJson.encode(p.toJson())) as Map<String, dynamic>,
      );
      expect(back.name, 'Corner Shop');
      expect(back.taxRate, 0.2);
      expect(back.setupComplete, isTrue);
    });

    test('prefix from name', () {
      expect(StoreProfile.prefixFromName("Nuraiza's tiny Toes"), 'NTT');
      expect(StoreProfile.prefixFromName(''), 'SK');
    });
  });

  group('FirebaseUserConfig.validate', () {
    test('accepts a complete Android config on Android', () {
      expect(
        _validAndroid.validate(
          platform: TargetPlatform.android,
          isWeb: false,
        ),
        isEmpty,
      );
    });

    test('reports missing required fields', () {
      const empty = FirebaseUserConfig(
        apiKey: '',
        appId: '',
        messagingSenderId: '',
        projectId: '',
      );
      // API key, app ID, sender ID, project ID and (Android) Web client ID.
      expect(
        empty.validate(platform: TargetPlatform.android, isWeb: false),
        hasLength(5),
      );
      // The Web client ID is only required on Android.
      expect(empty.validate(isWeb: true), hasLength(4));
    });

    test('Android needs the Web client ID for Google sign-in', () {
      const FirebaseUserConfig noClientId = FirebaseUserConfig(
        apiKey: 'AIzaSyA1234567890abcdefghijklmnopqrstuv',
        appId: '1:123456789012:android:abcdef0123456789',
        messagingSenderId: '123456789012',
        projectId: 'my-shop-1234',
      );
      expect(
        noClientId
            .validate(platform: TargetPlatform.android, isWeb: false)
            .single,
        contains('Web client ID is required'),
      );
    });

    test('rejects an Android app id on web', () {
      final errors = _validAndroid.validate(isWeb: true);
      expect(errors.single, contains('"android" app'));
    });

    test('rejects app id and sender id from different projects', () {
      const mixed = FirebaseUserConfig(
        apiKey: 'AIzaSyA1234567890abcdefghijklmnopqrstuv',
        appId: '1:999:android:abcdef',
        messagingSenderId: '123456789012',
        projectId: 'my-shop-1234',
      );
      expect(
        mixed.validate(platform: TargetPlatform.android, isWeb: false),
        anyElement(contains('different projects')),
      );
    });

    test('parses the console snippet', () {
      const snippet = '''
const firebaseConfig = {
  apiKey: "AIzaSyA1234567890abcdefghijklmnopqrstuv",
  authDomain: "my-shop-1234.firebaseapp.com",
  projectId: "my-shop-1234",
  storageBucket: "my-shop-1234.appspot.com",
  messagingSenderId: "123456789012",
  appId: "1:123456789012:web:abcdef0123456789"
};''';
      final FirebaseUserConfig? c = FirebaseUserConfig.tryParseSnippet(snippet);
      expect(c, isNotNull);
      expect(c!.projectId, 'my-shop-1234');
      expect(c.validate(isWeb: true), isEmpty);
    });

    test('fingerprint is stable and changes with the config', () {
      expect(_validAndroid.fingerprint, _validAndroid.fingerprint);
      const other = FirebaseUserConfig(
        apiKey: 'AIzaSyA1234567890abcdefghijklmnopqrstuv',
        appId: '1:123456789012:android:abcdef0123456789',
        messagingSenderId: '123456789012',
        projectId: 'other-shop-1',
      );
      expect(other.fingerprint, isNot(_validAndroid.fingerprint));
    });
  });
}
