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

  group('Drive access on the web', () {
    test('without a client ID: no token in the background, a clear '
        'message when asked', () async {
      auth.debugIsWeb = true;
      auth.webClientId = '';
      expect(auth.isGoogleSignInSupported, isTrue);
      expect(auth.googleSignInReady, isFalse);
      expect(
        await auth.accessTokenFor(const ['drive.appdata'], interactive: false),
        isNull,
      );
      await expectLater(
        auth.accessTokenFor(const ['drive.appdata'], interactive: true),
        throwsA(
          isA<AuthFailure>().having(
            (e) => e.message,
            'message',
            AuthService.webClientIdMissingMessage,
          ),
        ),
      );
      // Forgetting a token never touches google_sign_in either.
      await auth.clearAccessToken('tok');
    });

    test('with a client ID it is ready', () {
      auth.debugIsWeb = true;
      auth.webClientId = '123-web.apps.googleusercontent.com';
      expect(auth.googleSignInReady, isTrue);
    });
  });
}
