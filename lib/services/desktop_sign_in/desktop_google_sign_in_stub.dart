import 'package:shopkeeper/services/desktop_sign_in/desktop_google_tokens.dart';

/// The web never uses the desktop flow (Firebase's popup works there).
class DesktopGoogleSignIn {
  DesktopGoogleSignIn({
    required this.clientId,
    required this.clientSecret,
    Future<void> Function(Uri url)? openBrowser,
    Future<DesktopGoogleTokens> Function(Map<String, String> form)? exchange,
  });

  final String clientId;
  final String clientSecret;

  Future<DesktopGoogleTokens> signIn({
    bool forceAccountPicker = false,
    List<String> extraScopes = const [],
    String? loginHint,
    Duration timeout = const Duration(minutes: 5),
  }) async => throw const DesktopSignInException(
    'Desktop sign-in is not available here.',
  );

  void cancel() {}
}
