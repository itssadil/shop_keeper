import 'package:flutter/material.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// The signed-in person's Google photo, or their initials.
///
/// Google photo URLs (lh3.googleusercontent.com) are rate limited and
/// sometimes answer HTTP 429. Any failed load quietly shows the initials,
/// and a URL that failed isn't requested again in this session, so the
/// avatar never flickers or fills the log with errors.
class AccountAvatar extends StatelessWidget {
  const AccountAvatar({
    super.key,
    this.photoUrl,
    this.name,
    this.email,
    this.radius = 20,
  });

  final String? photoUrl;
  final String? name;
  final String? email;
  final double radius;

  /// URLs that failed to load in this session.
  static final Set<String> _failed = {};

  @visibleForTesting
  static void debugClearFailures() => _failed.clear();

  /// One or two letters from the name (or the e-mail when there's no name).
  static String initialsFor(String? name, String? email) {
    final List<String> words = (name ?? '')
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isNotEmpty) {
      final String letters = words.length == 1
          ? words.single.substring(0, 1)
          : '${words.first[0]}${words.last[0]}';
      return letters.toUpperCase();
    }
    final String mail = (email ?? '').trim();
    return mail.isEmpty ? '' : mail.substring(0, 1).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String initials = initialsFor(name, email);
    final Widget fallback = Container(
      key: const ValueKey('avatar-initials'),
      width: radius * 2,
      height: radius * 2,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: p.primarySoft, shape: BoxShape.circle),
      child: initials.isEmpty
          ? Icon(Icons.person_rounded, color: p.primary, size: radius)
          : Text(
              initials,
              style: TextStyle(
                color: p.primary,
                fontWeight: FontWeight.w700,
                fontSize: radius * 0.8,
              ),
            ),
    );
    final String url = (photoUrl ?? '').trim();
    if (url.isEmpty || _failed.contains(url)) return fallback;
    return ClipOval(
      child: Image.network(
        url,
        key: const ValueKey('avatar-photo'),
        width: radius * 2,
        height: radius * 2,
        fit: BoxFit.cover,
        // Initials while loading, and for good if the photo fails.
        frameBuilder: (context, child, frame, sync) =>
            frame == null && !sync ? fallback : child,
        errorBuilder: (context, error, stack) {
          _failed.add(url);
          return fallback;
        },
      ),
    );
  }
}
