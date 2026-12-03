import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/services/auth_service.dart';

/// Web Google Sign-In: google_sign_in_web needs a clientId (it asserts
/// "ClientID not set" otherwise) and doesn't support serverClientId.
void main() {
  final AuthService auth = AuthService.instance;

  tearDown(() {
    auth.debugIsWeb = null;
    auth.webClientId = '';
  });

  group('client IDs per platform', () {
    test('web: the Web client ID is the clientId, no serverClientId', () {
      final ids = AuthService.googleClientIds(
        isWeb: true,
        webClientId: ' 123-web.apps.googleusercontent.com ',
      );
      expect(ids?.clientId, '123-web.apps.googleusercontent.com');
      expect(ids?.serverClientId, isNull);
    });

    test('web without a Web client ID: google_sign_in is not started', () {
      expect(AuthService.googleClientIds(isWeb: true, webClientId: ''), isNull);
      expect(
        AuthService.googleClientIds(isWeb: true, webClientId: '   '),
        isNull,
      );
    });

    test('Android / iOS: the Web client ID is the serverClientId', () {
      final ids = AuthService.googleClientIds(
        isWeb: false,
        webClientId: '123-web.apps.googleusercontent.com',
      );
      expect(ids?.clientId, isNull);
      expect(ids?.serverClientId, '123-web.apps.googleusercontent.com');
      final none = AuthService.googleClientIds(isWeb: false, webClientId: '');
      expect(none, isNotNull, reason: 'mobile still starts without one');
      expect(none?.serverClientId, isNull);
    });
  });

  group('readiness', () {
    test('web without a client ID: never started', () {
      auth.debugIsWeb = true;
      auth.webClientId = '';
      expect(auth.isGoogleSignInSupported, isTrue);
      expect(auth.googleSignInReady, isFalse);
    });

    test('web with a client ID: ready', () {
      auth.debugIsWeb = true;
      auth.webClientId = '123-web.apps.googleusercontent.com';
      expect(auth.googleSignInReady, isTrue);
    });

    test('mobile is ready with or without one', () {
      auth.debugIsWeb = false;
      auth.webClientId = '';
      expect(auth.googleSignInReady, isTrue);
    });
  });
}
