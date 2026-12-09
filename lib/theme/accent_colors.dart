import 'package:flutter/material.dart';

/// One of the curated brand colours a store can pick in Profile
/// ("Primary color"), in a light-theme and a dark-theme version.
///
/// Every colour is checked (test/accent_colors_test.dart) to keep WCAG AA:
/// white text on [light] and [heroLightTop], [onDark] on [dark], and
/// [light] / [dark] as text on their theme's background and cards.
@immutable
class AccentColor {
  const AccentColor({
    required this.id,
    required this.label,
    required this.light,
    required this.dark,
    required this.onDark,
    required this.heroLightTop,
    required this.heroLightBottom,
    required this.heroDarkTop,
    required this.heroDarkBottom,
    this.containerLight,
    this.containerDark,
  });

  /// Saved on the device; never shown.
  final String id;

  /// Shown under the swatch and read by screen readers.
  final String label;

  /// The primary colour in the light theme (white text on it).
  final Color light;

  /// The primary colour in the dark theme.
  final Color dark;

  /// Text and icons on [dark].
  final Color onDark;

  /// Hero gradients (profile header, splash). White text on them.
  final Color heroLightTop;
  final Color heroLightBottom;
  final Color heroDarkTop;
  final Color heroDarkBottom;

  /// Tonal containers; worked out from the primary when not given.
  final Color? containerLight;
  final Color? containerDark;

  Color primaryFor(Brightness b) => b == Brightness.dark ? dark : light;

  /// A faint wash of the primary over a plain card, for tonal fills.
  Color containerFor(Brightness b, {required Color surface}) =>
      (b == Brightness.dark ? containerDark : containerLight) ??
      Color.alphaBlend(
        primaryFor(b).withValues(alpha: b == Brightness.dark ? 0.22 : 0.12),
        surface,
      );

  @override
  String toString() => 'AccentColor($id)';
}

class AccentColors {
  AccentColors._();

  /// The app's own navy: the default, and what "reset" goes back to.
  static const AccentColor navy = AccentColor(
    id: 'navy',
    label: 'Navy',
    light: Color(0xFF18389A),
    dark: Color(0xFFB3C2FF),
    onDark: Color(0xFF0A1E6B),
    heroLightTop: Color(0xFF3452C0),
    heroLightBottom: Color(0xFF102573),
    heroDarkTop: Color(0xFF3550B8),
    heroDarkBottom: Color(0xFF1A2A6B),
    containerLight: Color(0xFFE3E8FB),
    containerDark: Color(0xFF26305A),
  );

  static const AccentColor emerald = AccentColor(
    id: 'emerald',
    label: 'Emerald',
    light: Color(0xFF00695C),
    dark: Color(0xFF7FD8C8),
    onDark: Color(0xFF00382F),
    heroLightTop: Color(0xFF00796B),
    heroLightBottom: Color(0xFF004D40),
    heroDarkTop: Color(0xFF00695C),
    heroDarkBottom: Color(0xFF00382F),
  );

  static const AccentColor cobalt = AccentColor(
    id: 'cobalt',
    label: 'Cobalt',
    light: Color(0xFF0D47A1),
    dark: Color(0xFF9EC5FF),
    onDark: Color(0xFF06305F),
    heroLightTop: Color(0xFF1565C0),
    heroLightBottom: Color(0xFF0A3880),
    heroDarkTop: Color(0xFF1558B0),
    heroDarkBottom: Color(0xFF0A2F6B),
  );

  static const AccentColor indigo = AccentColor(
    id: 'indigo',
    label: 'Indigo',
    light: Color(0xFF4338CA),
    dark: Color(0xFFC4BFFF),
    onDark: Color(0xFF231A80),
    heroLightTop: Color(0xFF5046D8),
    heroLightBottom: Color(0xFF2E2590),
    heroDarkTop: Color(0xFF4A40C8),
    heroDarkBottom: Color(0xFF261E78),
  );

  static const AccentColor violet = AccentColor(
    id: 'violet',
    label: 'Violet',
    light: Color(0xFF6A1B9A),
    dark: Color(0xFFE0B0FF),
    onDark: Color(0xFF3E0A5E),
    heroLightTop: Color(0xFF7B1FA2),
    heroLightBottom: Color(0xFF4A148C),
    heroDarkTop: Color(0xFF6E1F94),
    heroDarkBottom: Color(0xFF3E0F70),
  );

  static const AccentColor crimson = AccentColor(
    id: 'crimson',
    label: 'Crimson',
    light: Color(0xFFAD1457),
    dark: Color(0xFFFFB0C8),
    onDark: Color(0xFF5C0A2A),
    heroLightTop: Color(0xFFC2185B),
    heroLightBottom: Color(0xFF880E4F),
    heroDarkTop: Color(0xFFA8164F),
    heroDarkBottom: Color(0xFF6A0B3A),
  );

  static const AccentColor amber = AccentColor(
    id: 'amber',
    label: 'Amber',
    light: Color(0xFFA34100),
    dark: Color(0xFFFFB77A),
    onDark: Color(0xFF4A1F00),
    heroLightTop: Color(0xFFB34700),
    heroLightBottom: Color(0xFF7A3000),
    heroDarkTop: Color(0xFFA04000),
    heroDarkBottom: Color(0xFF5E2600),
  );

  /// In the order shown in Profile; the default first.
  static const List<AccentColor> all = <AccentColor>[
    navy,
    emerald,
    cobalt,
    indigo,
    violet,
    crimson,
    amber,
  ];

  /// The saved colour, or the default when unset or unknown.
  static AccentColor byId(String? id) =>
      all.firstWhere((a) => a.id == id, orElse: () => navy);

  /// WCAG contrast ratio of two opaque colours (1 to 21).
  static double contrast(Color a, Color b) {
    final double la = a.computeLuminance();
    final double lb = b.computeLuminance();
    final double hi = la > lb ? la : lb;
    final double lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }
}
