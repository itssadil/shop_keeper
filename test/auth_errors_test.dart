import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shopkeeper/services/auth_service.dart';

void main() {
  test('Credential Manager "no credential" errors are recognised', () {
    // What google_sign_in_android 7.x throws from authenticate().
    const e = GoogleSignInException(
      code: GoogleSignInExceptionCode.unknownError,
      description: 'No credential available: No credentials available',
    );
    expect(AuthService.isNoCredentialError(e), isTrue);

    const other = GoogleSignInException(
      code: GoogleSignInExceptionCode.interrupted,
      description: 'Interrupted',
    );
    expect(AuthService.isNoCredentialError(other), isFalse);
  });

  test('the no-account message tells the user what to do', () {
    expect(AuthService.noGoogleAccountMessage, contains('Add account'));
    expect(
      AuthService.noGoogleAccountMessage,
      contains('Google Play services'),
    );
  });
}
