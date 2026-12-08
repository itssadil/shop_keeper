import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:shopkeeper/services/desktop_sign_in/desktop_google_tokens.dart';
import 'package:url_launcher/url_launcher.dart';

/// Swaps the authorization code for tokens (replaceable in tests).
typedef TokenExchange = Future<DesktopGoogleTokens> Function(
  Map<String, String> form,
);

/// Google sign-in for Windows / macOS / Linux, where google_sign_in has no
/// implementation: the "installed app" loopback flow with PKCE.
///
/// 1. A local server listens on `http://127.0.0.1:PORT` (a free port).
/// 2. The browser opens Google's sign-in page with that redirect address.
/// 3. Google redirects back with a one-time code (checked against `state`).
/// 4. The code (with the PKCE verifier) is exchanged for an ID token and an
///    access token, which then sign in to Firebase.
class DesktopGoogleSignIn {
  DesktopGoogleSignIn({
    required this.clientId,
    required this.clientSecret,
    Future<void> Function(Uri url)? openBrowser,
    TokenExchange? exchange,
  }) : _openBrowser = openBrowser ?? _launch,
       _exchange = exchange ?? _exchangeWithGoogle;

  final String clientId;
  final String clientSecret;
  final Future<void> Function(Uri url) _openBrowser;
  final TokenExchange _exchange;

  HttpServer? _server;
  Completer<Uri>? _redirect;

  static Future<void> _launch(Uri url) async {
    if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
      throw const DesktopSignInException(
        'Could not open the browser for Google sign-in.',
      );
    }
  }

  static String _random(int bytes) {
    final Random rng = Random.secure();
    return base64UrlEncode(List<int>.generate(bytes, (_) => rng.nextInt(256)))
        .replaceAll('=', '');
  }

  /// Signs in. Throws [DesktopSignInException]; `cancelled` is true when
  /// the owner declined, or [cancel] was called.
  Future<DesktopGoogleTokens> signIn({
    bool forceAccountPicker = false,
    List<String> extraScopes = const [],
    String? loginHint,
    Duration timeout = const Duration(minutes: 5),
  }) async {
    if (clientId.isEmpty) {
      throw const DesktopSignInException(
        'Google sign-in on this computer needs the desktop OAuth client '
        '(GOOGLE_DESKTOP_CLIENT_ID in firebase_config.json, see SETUP).',
      );
    }
    cancel(); // only one sign-in at a time
    final HttpServer server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    _server = server;
    final Completer<Uri> redirect = Completer<Uri>();
    _redirect = redirect;
    final String redirectUri = 'http://127.0.0.1:${server.port}';
    final String state = _random(16);
    final String verifier = _random(48);
    final String challenge = base64UrlEncode(
      sha256.convert(ascii.encode(verifier)).bytes,
    ).replaceAll('=', '');

    server.listen((HttpRequest request) async {
      final Uri uri = request.uri;
      final bool answer =
          uri.queryParameters.containsKey('code') ||
          uri.queryParameters.containsKey('error');
      request.response
        ..statusCode = answer ? 200 : 404
        ..headers.contentType = ContentType.html
        ..write(
          answer
              ? '<html><body style="font-family:sans-serif;text-align:center;'
                    'margin-top:15%"><h2>Shopkeeper</h2><p>You can close this '
                    'window and go back to the app.</p></body></html>'
              : '',
        );
      await request.response.close();
      if (answer && !redirect.isCompleted) redirect.complete(uri);
    });

    // Waiting starts before the browser opens, so a quick answer or a
    // Cancel is never missed (or reported as an unhandled error).
    final Future<Uri> waiting = redirect.future.timeout(
      timeout,
      onTimeout: () => throw const DesktopSignInException(
        'Google sign-in timed out. Try again.',
        cancelled: true,
      ),
    );
    waiting.ignore();
    try {
      await _openBrowser(
        Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
          'client_id': clientId,
          'redirect_uri': redirectUri,
          'response_type': 'code',
          'scope': ['openid', 'email', 'profile', ...extraScopes].join(' '),
          if (extraScopes.isNotEmpty) 'include_granted_scopes': 'true',
          if ((loginHint ?? '').isNotEmpty) 'login_hint': loginHint!,
          'state': state,
          'code_challenge': challenge,
          'code_challenge_method': 'S256',
          if (forceAccountPicker) 'prompt': 'select_account',
        }),
      );
      final Uri back = await waiting;
      final String? error = back.queryParameters['error'];
      if (error != null) {
        throw DesktopSignInException(
          error == 'access_denied'
              ? 'Sign-in was cancelled.'
              : 'Google sign-in failed: $error',
          cancelled: error == 'access_denied',
        );
      }
      if (back.queryParameters['state'] != state) {
        throw const DesktopSignInException(
          'Google sign-in could not be verified. Try again.',
        );
      }
      final String code = back.queryParameters['code'] ?? '';
      final DesktopGoogleTokens tokens = await _exchange({
        'client_id': clientId,
        if (clientSecret.isNotEmpty) 'client_secret': clientSecret,
        'code': code,
        'code_verifier': verifier,
        'grant_type': 'authorization_code',
        'redirect_uri': redirectUri,
      });
      if ((tokens.idToken ?? '').isEmpty &&
          (tokens.accessToken ?? '').isEmpty) {
        throw const DesktopSignInException(
          'Google did not return a sign-in token. Try again.',
        );
      }
      return tokens;
    } finally {
      await _close(server);
    }
  }

  /// Stops a sign-in that is waiting for the browser.
  void cancel() {
    final Completer<Uri>? pending = _redirect;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(
        const DesktopSignInException('Sign-in was cancelled.', cancelled: true),
      );
    }
    final HttpServer? server = _server;
    if (server != null) unawaited(_close(server));
  }

  Future<void> _close(HttpServer server) async {
    if (identical(_server, server)) {
      _server = null;
      _redirect = null;
    }
    await server.close(force: true);
  }

  static Future<DesktopGoogleTokens> _exchangeWithGoogle(
    Map<String, String> form,
  ) async {
    final HttpClient client = HttpClient();
    try {
      final HttpClientRequest request = await client.postUrl(
        Uri.https('oauth2.googleapis.com', '/token'),
      );
      request.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
        charset: 'utf-8',
      );
      request.write(Uri(queryParameters: form).query);
      final HttpClientResponse response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      final String body = await response.transform(utf8.decoder).join();
      final dynamic json = jsonDecode(body);
      if (response.statusCode != 200 || json is! Map) {
        final String reason = json is Map
            ? '${json['error_description'] ?? json['error'] ?? response.statusCode}'
            : '${response.statusCode}';
        throw DesktopSignInException('Google sign-in failed: $reason');
      }
      return DesktopGoogleTokens(
        idToken: json['id_token']?.toString(),
        accessToken: json['access_token']?.toString(),
      );
    } on DesktopSignInException {
      rethrow;
    } catch (e) {
      throw DesktopSignInException(
        'Could not reach Google to finish sign-in: $e',
      );
    } finally {
      client.close();
    }
  }
}
