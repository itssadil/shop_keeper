import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/theme/app_theme.dart';

void main() {
  const double aa = 4.5;
  double c(Color a, Color b) => AccentColors.contrast(a, b);

  test('a curated set: the default first, then six distinct colours', () {
    expect(AccentColors.all.first, AccentColors.navy);
    expect(AccentColors.all.map((a) => a.id).toSet(), hasLength(7));
    expect(AccentColors.all.map((a) => a.light).toSet(), hasLength(7));
    expect(
      AccentColors.all.map((a) => a.id),
      containsAll(<String>[
        'emerald',
        'cobalt',
        'indigo',
        'violet',
        'crimson',
        'amber',
      ]),
    );
  });

  test('unknown or missing ids fall back to the default', () {
    expect(AccentColors.byId(null), AccentColors.navy);
    expect(AccentColors.byId('nope'), AccentColors.navy);
    expect(AccentColors.byId('violet'), AccentColors.violet);
  });

  test('the default keeps the app\'s original colours exactly', () {
    const AccentColor n = AccentColors.navy;
    expect(n.light, AppPalette.light.primary);
    expect(n.dark, AppPalette.dark.primary);
    expect(n.onDark, AppPalette.dark.onPrimary);
    expect(n.heroLightTop, AppPalette.light.heroTop);
    expect(n.heroDarkBottom, AppPalette.dark.heroBottom);
  });

  for (final AccentColor a in AccentColors.all) {
    test('${a.label}: WCAG AA in light and dark', () {
      final AppPalette l = AppPalette.light;
      final AppPalette d = AppPalette.dark;
      // Buttons: white text on the light primary, onDark on the dark one.
      expect(c(Colors.white, a.light), greaterThanOrEqualTo(aa));
      expect(c(a.onDark, a.dark), greaterThanOrEqualTo(aa));
      // The primary as text/icons on the background and on cards.
      for (final Color bg in [l.background, l.surface, l.surfaceAlt]) {
        expect(c(a.light, bg), greaterThanOrEqualTo(aa), reason: '$bg');
      }
      for (final Color bg in [d.background, d.surface, d.surfaceAlt]) {
        expect(c(a.dark, bg), greaterThanOrEqualTo(aa), reason: '$bg');
      }
      // White text on the hero gradients.
      for (final Color h in [
        a.heroLightTop,
        a.heroLightBottom,
        a.heroDarkTop,
        a.heroDarkBottom,
      ]) {
        expect(c(Colors.white, h), greaterThanOrEqualTo(aa), reason: '$h');
      }
      // Text on the tonal containers.
      expect(
        c(l.textPrimary, a.containerFor(Brightness.light, surface: l.surface)),
        greaterThanOrEqualTo(aa),
      );
      expect(
        c(d.textPrimary, a.containerFor(Brightness.dark, surface: d.surface)),
        greaterThanOrEqualTo(aa),
      );
    });
  }
}
