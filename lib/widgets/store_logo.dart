import 'package:flutter/material.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/widgets/account_avatar.dart';

/// The store's logo: the owner's own logo or Google photo, in a circle (or
/// rounded square), falling back to the store's initials or a shop icon.
///
/// The fallback shows when there is no logo (signed out, the demo), while
/// the image loads, and for good when it can't be loaded (offline, a bad
/// address, Google's photo server rate limiting). A failed address isn't
/// asked for again in this session.
///
/// On the web, images from other sites (Google photos, a logo on the shop's
/// website) often can't be read by the app because of cross-origin rules;
/// they are then shown with a plain HTML image instead, which needs no
/// permission.
class StoreLogo extends StatelessWidget {
  const StoreLogo({
    super.key,
    required this.url,
    this.storeName = '',
    this.size = 40,
    this.square = false,
    this.background,
    this.foreground,
    this.fallbackText,
  });

  /// The store logo of the store loaded now (none in the demo).
  factory StoreLogo.current({
    Key? key,
    double size = 40,
    bool square = false,
    Color? background,
    Color? foreground,
    String? fallbackText,
  }) {
    final StoreProfile profile = StoreProfileState.current;
    final bool demo = AppData.instance.namespace == AppData.demoNamespace;
    return StoreLogo(
      key: key,
      url: demo ? '' : profile.logoUrl,
      storeName: profile.name,
      size: size,
      square: square,
      background: background,
      foreground: foreground,
      fallbackText: fallbackText,
    );
  }

  final String url;
  final String storeName;
  final double size;

  /// A rounded square instead of a circle.
  final bool square;
  final Color? background;
  final Color? foreground;

  /// Shown instead of the store's initials when there is no logo.
  final String? fallbackText;

  static final Set<String> _failed = {};

  @visibleForTesting
  static void debugClearFailures() => _failed.clear();

  @visibleForTesting
  static bool debugHasFailed(String url) => _failed.contains(url.trim());

  /// Only web addresses are loaded (no local files or data from elsewhere).
  static bool isLoadable(String url) {
    final Uri? uri = Uri.tryParse(url.trim());
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty;
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final BorderRadius radius = BorderRadius.circular(
      square ? size * 0.26 : size / 2,
    );
    final String initials =
        fallbackText ?? AccountAvatar.initialsFor(storeName, null);
    final Color fg = foreground ?? p.primary;
    final Widget fallback = Container(
      key: const ValueKey('store-logo-fallback'),
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background ?? p.primarySoft,
        borderRadius: radius,
      ),
      child: initials.isEmpty
          ? Icon(Icons.storefront_rounded, size: size * 0.55, color: fg)
          : Text(
              initials,
              style: TextStyle(
                color: fg,
                fontWeight: FontWeight.w800,
                fontSize: size * 0.36,
              ),
            ),
    );
    final String clean = url.trim();
    if (!isLoadable(clean) || _failed.contains(clean)) return fallback;
    return Semantics(
      label: storeName.isEmpty ? 'Store logo' : '$storeName logo',
      image: true,
      child: ClipRRect(
        borderRadius: radius,
        child: Image.network(
          clean,
          key: const ValueKey('store-logo-image'),
          width: size,
          height: size,
          fit: BoxFit.cover,
          // Cross-origin images on the web: fall back to an <img> element.
          webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
          frameBuilder: (context, child, frame, sync) =>
              frame == null && !sync ? fallback : child,
          errorBuilder: (context, error, stack) {
            _failed.add(clean);
            return fallback;
          },
        ),
      ),
    );
  }
}

/// Where the store logo comes from, for the profile page.
String storeLogoSource(StoreProfile profile) {
  if (AppData.instance.namespace == AppData.demoNamespace) {
    return 'None in the demo (initials shown)';
  }
  if (profile.customLogoUrl.trim().isNotEmpty) return 'Your own logo';
  if (profile.googlePhotoUrl.trim().isNotEmpty) {
    return 'Your Google profile picture';
  }
  return 'None yet (initials shown)';
}

/// Lets the owner use their own logo (an image address) instead of their
/// Google profile picture, or go back to the Google picture.
Future<void> editStoreLogo(BuildContext context) async {
  final StoreProfile profile = StoreProfileState.current;
  if (AppData.instance.namespace == AppData.demoNamespace) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text(
          'The demo has no logo. Sign in with Google to use your profile '
          'picture.',
        ),
      ),
    );
    return;
  }
  final TextEditingController ctrl = TextEditingController(
    text: profile.customLogoUrl,
  );
  String? error;
  final String? result = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: const Text('Store logo'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: StoreLogo(
                url: StoreLogo.isLoadable(ctrl.text)
                    ? ctrl.text
                    : profile.googlePhotoUrl,
                storeName: profile.name,
                size: 72,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              profile.googlePhotoUrl.isEmpty
                  ? 'Enter the address of your logo image (https://…).'
                  : 'Your Google profile picture is used unless you enter '
                        'the address of your own logo (https://…).',
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: 'Logo image address',
                hintText: 'https://example.com/logo.png',
                errorText: error,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => setLocal(() => error = null),
            ),
          ],
        ),
        actions: [
          if (profile.customLogoUrl.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.pop(ctx, ''),
              child: Text(
                profile.googlePhotoUrl.isEmpty
                    ? 'Remove logo'
                    : 'Use Google picture',
              ),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final String url = ctrl.text.trim();
              if (url.isNotEmpty && !StoreLogo.isLoadable(url)) {
                setLocal(() => error = 'Use a web address (https://…).');
                return;
              }
              Navigator.pop(ctx, url);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
  ctrl.dispose();
  if (result == null || result == profile.customLogoUrl) return;
  await AppData.instance.saveStoreProfile(
    StoreProfileState.current.copyWith(customLogoUrl: result),
  );
}
