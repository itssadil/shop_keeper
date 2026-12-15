import 'package:flutter/material.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens the hosted privacy policy (`web/privacy.html`). Google Play
/// requires the link inside the app as well as on the store listing.
class PrivacyPolicyLink extends StatelessWidget {
  const PrivacyPolicyLink({super.key, this.launch = _open});

  static final Uri url = Uri.parse(
    'https://shopkeeper-pos-8cf87.web.app/privacy.html',
  );

  /// Opens the page (replaceable in tests).
  final Future<bool> Function(Uri url) launch;

  static Future<bool> _open(Uri url) =>
      launchUrl(url, mode: LaunchMode.externalApplication);

  Future<void> _tap(BuildContext context) async {
    bool opened = false;
    try {
      opened = await launch(url);
    } catch (_) {}
    if (opened || !context.mounted) return;
    // No browser to open it: show the address instead.
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Privacy policy: $url')));
  }

  @override
  Widget build(BuildContext context) => Center(
    child: TextButton(
      key: const Key('privacy-policy'),
      onPressed: () => _tap(context),
      child: Text(
        'Privacy policy',
        style: TextStyle(fontSize: 12, color: context.pal.textMuted),
      ),
    ),
  );
}
