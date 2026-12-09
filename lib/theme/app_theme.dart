import 'package:flutter/material.dart';
import 'package:shopkeeper/theme/accent_colors.dart';

export 'package:shopkeeper/theme/accent_colors.dart';

/// Colour tokens for the whole app, in a light and a dark version.
///
/// Read them in any widget with `final p = context.pal;`. Because they live in
/// the Theme, every widget that reads them rebuilds automatically when the
/// app switches between light and dark.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.primary,
    required this.onPrimary,
    required this.primarySoft,
    required this.background,
    required this.surface,
    required this.surfaceAlt,
    required this.border,
    required this.textPrimary,
    required this.textMuted,
    required this.success,
    required this.warning,
    required this.danger,
    required this.shadow,
    required this.heroTop,
    required this.heroBottom,
  });

  /// Brand colour: filled buttons, selected states, accent text and icons.
  final Color primary;

  /// Text or icons placed on top of a [primary] fill.
  final Color onPrimary;

  /// Faint tint of the brand colour (icon badges, selected rows).
  final Color primarySoft;

  /// Screen background.
  final Color background;

  /// Cards, sheets, dialogs and other raised containers.
  final Color surface;

  /// Slightly different from [surface]: inset tiles, disabled fills.
  final Color surfaceAlt;

  /// Hairline borders and dividers.
  final Color border;

  /// Main text.
  final Color textPrimary;

  /// Secondary text, hints and inactive icons.
  final Color textMuted;

  /// Positive amounts, "paid", in stock.
  final Color success;

  /// Warnings: low stock, minimum spend not met.
  final Color warning;

  /// Errors, refunds, destructive actions.
  final Color danger;

  /// Soft card shadow.
  final Color shadow;

  /// Gradient used by hero cards (the profile header). Text on it is white.
  final Color heroTop;
  final Color heroBottom;

  static const AppPalette light = AppPalette(
    primary: Color(0xFF18389A),
    onPrimary: Color(0xFFFFFFFF),
    primarySoft: Color(0x1418389A),
    background: Color(0xFFF5F6FA),
    surface: Color(0xFFFFFFFF),
    surfaceAlt: Color(0xFFEFF1F7),
    border: Color(0xFFE2E5EE),
    textPrimary: Color(0xFF151A2D),
    textMuted: Color(0xFF5F6780),
    success: Color(0xFF1B7F4B),
    warning: Color(0xFF9A5B00),
    danger: Color(0xFFC0392B),
    shadow: Color(0x0F101828),
    heroTop: Color(0xFF3452C0),
    heroBottom: Color(0xFF102573),
  );

  static const AppPalette dark = AppPalette(
    primary: Color(0xFFB3C2FF),
    onPrimary: Color(0xFF0A1E6B),
    primarySoft: Color(0x24B3C2FF),
    background: Color(0xFF0D1220),
    surface: Color(0xFF161C2E),
    surfaceAlt: Color(0xFF1E2640),
    border: Color(0xFF2B3552),
    textPrimary: Color(0xFFE7EBF7),
    textMuted: Color(0xFF9BA5C0),
    success: Color(0xFF6FD6A3),
    warning: Color(0xFFFFBE5C),
    danger: Color(0xFFFF8F85),
    shadow: Color(0x66000000),
    heroTop: Color(0xFF3550B8),
    heroBottom: Color(0xFF1A2A6B),
  );

  /// This palette with [accent] as the brand colour (primary, its tint,
  /// the text on it and the hero gradient); everything else unchanged.
  AppPalette withAccent(AccentColor accent, Brightness brightness) {
    final bool dark = brightness == Brightness.dark;
    final Color primary = accent.primaryFor(brightness);
    return AppPalette(
      primary: primary,
      onPrimary: dark ? accent.onDark : const Color(0xFFFFFFFF),
      primarySoft: primary.withValues(alpha: dark ? 0x24 / 255 : 0x14 / 255),
      background: background,
      surface: surface,
      surfaceAlt: surfaceAlt,
      border: border,
      textPrimary: textPrimary,
      textMuted: textMuted,
      success: success,
      warning: warning,
      danger: danger,
      shadow: shadow,
      heroTop: dark ? accent.heroDarkTop : accent.heroLightTop,
      heroBottom: dark ? accent.heroDarkBottom : accent.heroLightBottom,
    );
  }

  @override
  AppPalette copyWith() => this;

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppPalette(
      primary: mix(primary, other.primary),
      onPrimary: mix(onPrimary, other.onPrimary),
      primarySoft: mix(primarySoft, other.primarySoft),
      background: mix(background, other.background),
      surface: mix(surface, other.surface),
      surfaceAlt: mix(surfaceAlt, other.surfaceAlt),
      border: mix(border, other.border),
      textPrimary: mix(textPrimary, other.textPrimary),
      textMuted: mix(textMuted, other.textMuted),
      success: mix(success, other.success),
      warning: mix(warning, other.warning),
      danger: mix(danger, other.danger),
      shadow: mix(shadow, other.shadow),
      heroTop: mix(heroTop, other.heroTop),
      heroBottom: mix(heroBottom, other.heroBottom),
    );
  }
}

extension AppThemeContext on BuildContext {
  /// The app's colour tokens for the current (light or dark) theme.
  AppPalette get pal =>
      Theme.of(this).extension<AppPalette>() ?? AppPalette.light;
}

class AppTheme {
  AppTheme._();

  /// The user's choice (System / Light / Dark). Changed from the Profile
  /// screen; the app rebuilds when it changes.
  static final ValueNotifier<ThemeMode> mode = ValueNotifier<ThemeMode>(
    ThemeMode.system,
  );

  /// The store's brand colour (Profile > Primary color). The app rebuilds
  /// its themes when it changes; saved on this device.
  static final ValueNotifier<AccentColor> accent = ValueNotifier<AccentColor>(
    AccentColors.navy,
  );

  /// Both themes listen here: a change of mode or of colour.
  static final Listenable changes = Listenable.merge([mode, accent]);

  static ThemeData light([AccentColor? color]) => _build(
    AppPalette.light.withAccent(color ?? accent.value, Brightness.light),
    Brightness.light,
    color ?? accent.value,
  );

  static ThemeData dark([AccentColor? color]) => _build(
    AppPalette.dark.withAccent(color ?? accent.value, Brightness.dark),
    Brightness.dark,
    color ?? accent.value,
  );

  static ThemeData _build(
    AppPalette p,
    Brightness brightness,
    AccentColor accentColor,
  ) {
    final Color container = accentColor.containerFor(
      brightness,
      surface: p.surface,
    );
    final bool isDark = brightness == Brightness.dark;

    final ColorScheme scheme = ColorScheme(
      brightness: brightness,
      primary: p.primary,
      onPrimary: p.onPrimary,
      primaryContainer: container,
      onPrimaryContainer: p.textPrimary,
      secondary: p.primary,
      onSecondary: p.onPrimary,
      secondaryContainer: container,
      onSecondaryContainer: p.textPrimary,
      error: p.danger,
      onError: isDark ? const Color(0xFF3A0B0B) : Colors.white,
      surface: p.surface,
      onSurface: p.textPrimary,
      onSurfaceVariant: p.textMuted,
      outline: isDark ? const Color(0xFF3B4668) : const Color(0xFFC9CEDD),
      outlineVariant: p.border,
      surfaceTint: Colors.transparent,
      shadow: Colors.black,
      scrim: Colors.black,
      surfaceContainerLowest: p.background,
      surfaceContainerLow: p.surface,
      surfaceContainer: p.surface,
      surfaceContainerHigh: p.surface,
      surfaceContainerHighest: p.surfaceAlt,
    );

    final TextTheme baseText = ThemeData(brightness: brightness).textTheme
        .apply(bodyColor: p.textPrimary, displayColor: p.textPrimary);

    final RoundedRectangleBorder buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );

    OutlineInputBorder inputBorder(Color color, [double width = 1]) {
      return OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color, width: width),
      );
    }

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: p.background,
      canvasColor: p.surface,
      dividerColor: p.border,
      textTheme: baseText,
      extensions: <ThemeExtension<dynamic>>[p],
      appBarTheme: AppBarTheme(
        backgroundColor: p.background,
        foregroundColor: p.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: p.border),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      dividerTheme: DividerThemeData(color: p.border, thickness: 1),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: p.primary,
          foregroundColor: p.onPrimary,
          disabledBackgroundColor: p.surfaceAlt,
          disabledForegroundColor: p.textMuted,
          elevation: 0,
          minimumSize: const Size(64, 46),
          shape: buttonShape,
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.primary,
          foregroundColor: p.onPrimary,
          minimumSize: const Size(64, 46),
          shape: buttonShape,
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.primary,
          side: BorderSide(color: p.border),
          minimumSize: const Size(64, 46),
          shape: buttonShape,
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.primary,
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        labelStyle: TextStyle(color: p.textMuted),
        floatingLabelStyle: TextStyle(color: p.primary),
        hintStyle: TextStyle(color: p.textMuted),
        prefixIconColor: p.textMuted,
        suffixIconColor: p.textMuted,
        border: inputBorder(p.border),
        enabledBorder: inputBorder(p.border),
        focusedBorder: inputBorder(p.primary, 1.6),
        errorBorder: inputBorder(p.danger),
        focusedErrorBorder: inputBorder(p.danger, 1.6),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: p.surfaceAlt,
        side: BorderSide(color: p.border),
        labelStyle: TextStyle(
          color: p.textPrimary,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
        checkmarkColor: p.onPrimary,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? p.surfaceAlt : const Color(0xFF1F2437),
        contentTextStyle: TextStyle(
          color: isDark ? p.textPrimary : Colors.white,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: p.primarySoft,
        elevation: 0,
        height: 68,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final bool selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? p.primary : p.textMuted,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final bool selected = states.contains(WidgetState.selected);
          return IconThemeData(color: selected ? p.primary : p.textMuted);
        }),
      ),
      textSelectionTheme: TextSelectionThemeData(cursorColor: p.primary),
    );
  }
}
