import 'package:flutter/foundation.dart';

/// The Google tokens a desktop sign-in returns.
@immutable
class DesktopGoogleTokens {
  const DesktopGoogleTokens({this.idToken, this.accessToken});
  final String? idToken;
  final String? accessToken;
}

/// Why a desktop sign-in stopped, with a message for the screen.
class DesktopSignInException implements Exception {
  const DesktopSignInException(this.message, {this.cancelled = false});
  final String message;

  /// The owner closed or declined the Google page, or pressed Cancel.
  final bool cancelled;

  @override
  String toString() => message;
}

/// Desktop OAuth client of the Shopkeeper project ("Desktop app" type in
/// Google Cloud → APIs & Services → Credentials), from firebase_config.json.
/// Google treats a desktop client's secret as not confidential; it is
/// still kept out of git with the rest of firebase_config.json.
class DesktopOAuthClient {
  DesktopOAuthClient._();

  static const String clientId = String.fromEnvironment(
    'GOOGLE_DESKTOP_CLIENT_ID',
  );
  static const String clientSecret = String.fromEnvironment(
    'GOOGLE_DESKTOP_CLIENT_SECRET',
  );

  static bool get isConfigured => clientId.isNotEmpty;
}
