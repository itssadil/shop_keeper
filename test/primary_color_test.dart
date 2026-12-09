import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/products/catalog_widgets.dart';
import 'package:shopkeeper/screens/profile_screen.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/lists.dart';

/// The app's root, as in app.dart: themes rebuilt on mode or colour.
Widget app(Widget home) => ListenableBuilder(
  listenable: AppTheme.changes,
  builder: (context, _) => MaterialApp(
    themeMode: AppTheme.mode.value,
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    home: Scaffold(body: home),
  ),
);

Future<void> toPicker(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.byKey(const Key('primary-color-picker')),
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> pumpProfile(WidgetTester tester, {double width = 600}) async {
  tester.view.physicalSize = Size(width, 1800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(app(const ProfileScreen()));
  await tester.pump(const Duration(milliseconds: 400));
  await toPicker(tester);
}

Finder swatch(String id) => find.byKey(Key('primary-color-$id'));

Future<void> pick(WidgetTester tester, String id) async {
  await tester.ensureVisible(swatch(id));
  await tester.pump();
  await tester.tap(swatch(id));
  // The theme animates over a few frames.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

ThemeData themeAt(WidgetTester tester, Finder f) => Theme.of(tester.element(f));

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    AppTheme.mode.value = ThemeMode.light;
    AppData.bindPrimaryColor();
    Products.products.clear();
  });

  tearDown(() {
    AppTheme.accent.value = AccentColors.navy;
    AppTheme.mode.value = ThemeMode.system;
  });

  testWidgets('Profile shows every curated colour, the default selected', (
    tester,
  ) async {
    await pumpProfile(tester);
    expect(find.text('Primary color'), findsOneWidget);
    for (final AccentColor a in AccentColors.all) {
      expect(swatch(a.id), findsOneWidget);
      expect(find.text(a.label), findsOneWidget);
    }
    expect(find.byKey(const Key('primary-color-check-navy')), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(find.byTooltip('Navy (default)'), findsOneWidget);
    expect(
      tester.getSemantics(swatch('navy').first),
      isSemantics(
        isSelected: true,
        isButton: true,
        label: 'Navy (default) primary color',
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('picking a colour: the tick moves and the whole theme '
      'changes at once', (tester) async {
    await pumpProfile(tester);
    await pick(tester, 'violet');

    expect(AppTheme.accent.value, AccentColors.violet);
    expect(find.byKey(const Key('primary-color-check-violet')), findsOneWidget);
    expect(find.byKey(const Key('primary-color-check-navy')), findsNothing);
    expect(
      tester.getSemantics(swatch('violet')),
      isSemantics(
        isSelected: true,
        isButton: true,
        label: 'Violet primary color',
      ),
    );

    final ThemeData t = themeAt(tester, swatch('violet'));
    const Color v = Color(0xFF6A1B9A);
    expect(t.colorScheme.primary, v);
    expect(t.extension<AppPalette>()!.primary, v);
    expect(
      t.extension<AppPalette>()!.heroTop,
      AccentColors.violet.heroLightTop,
    );
    expect(t.elevatedButtonTheme.style!.backgroundColor!.resolve({}), v);
    expect(t.filledButtonTheme.style!.backgroundColor!.resolve({}), v);
    expect(
      (t.inputDecorationTheme.focusedBorder as OutlineInputBorder?)
          ?.borderSide
          .color,
      anyOf(isNull, v),
    );
    // Everything else stays: background, text, warnings.
    expect(t.scaffoldBackgroundColor, AppPalette.light.background);
    expect(t.extension<AppPalette>()!.danger, AppPalette.light.danger);
  });

  testWidgets('the selected category pill takes the new colour', (
    tester,
  ) async {
    AppTheme.accent.value = AccentColors.crimson;
    await tester.pumpWidget(
      app(CategoryStrip(selected: null, onSelected: (_) {})),
    );
    await tester.pump();
    final Iterable<Material> filled = tester
        .widgetList<Material>(
          find.descendant(
            of: find.byKey(const Key('sell-category-strip')),
            matching: find.byType(Material),
          ),
        )
        .where((m) => m.color == AccentColors.crimson.light);
    expect(filled, isNotEmpty);
  });

  testWidgets('dark mode uses the colour\'s dark version', (tester) async {
    AppTheme.mode.value = ThemeMode.dark;
    await pumpProfile(tester);
    await pick(tester, 'emerald');
    final ThemeData t = themeAt(tester, swatch('emerald'));
    expect(t.brightness, Brightness.dark);
    expect(t.colorScheme.primary, AccentColors.emerald.dark);
    expect(t.colorScheme.onPrimary, AccentColors.emerald.onDark);
    final Icon tick = tester.widget(
      find.byKey(const Key('primary-color-check-emerald')),
    );
    expect(tick.color, AccentColors.emerald.onDark);
  });

  testWidgets('saved on the device and restored after a reload', (
    tester,
  ) async {
    await pumpProfile(tester);
    await pick(tester, 'amber');
    await tester.pump();
    expect(LocalStore.instance.primaryColor, 'amber');

    // A reload: fresh storage instance over the same saved prefs.
    final Map<String, Object> saved = {
      'settings.primaryColor': LocalStore.instance.primaryColor!,
    };
    AppTheme.accent.value = AccentColors.navy;
    SharedPreferences.setMockInitialValues(saved);
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    AppData.bindPrimaryColor();
    expect(AppTheme.accent.value, AccentColors.amber);

    await pumpProfile(tester);
    expect(find.byKey(const Key('primary-color-check-amber')), findsOneWidget);
    expect(
      themeAt(tester, swatch('amber')).colorScheme.primary,
      AccentColors.amber.light,
    );
  });

  testWidgets('back to the default: Navy, saved too', (tester) async {
    await pumpProfile(tester);
    await pick(tester, 'cobalt');
    await pick(tester, 'navy');
    expect(AppTheme.accent.value, AccentColors.navy);
    expect(LocalStore.instance.primaryColor, 'navy');
    expect(
      themeAt(tester, swatch('navy')).colorScheme.primary,
      AppPalette.light.primary,
    );
  });

  test('an unknown saved id falls back to the default', () async {
    SharedPreferences.setMockInitialValues({'settings.primaryColor': 'teal?'});
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    AppData.bindPrimaryColor();
    expect(AppTheme.accent.value, AccentColors.navy);
  });

  for (final double w in const [360, 600]) {
    testWidgets('${w.toInt()} px: the swatches fit, no overflow', (
      tester,
    ) async {
      await pumpProfile(tester, width: w);
      final Rect box = tester.getRect(
        find.byKey(const Key('primary-color-picker')),
      );
      for (final AccentColor a in AccentColors.all) {
        final Rect r = tester.getRect(swatch(a.id));
        expect(r.left, greaterThanOrEqualTo(box.left - 0.5));
        expect(r.right, lessThanOrEqualTo(box.right + 0.5));
      }
      expect(tester.takeException(), isNull);
    });
  }
}
