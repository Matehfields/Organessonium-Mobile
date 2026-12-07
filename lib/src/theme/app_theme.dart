import 'package:flutter/material.dart';

class AppColors {
  static const black = Color(0xFF0D0D0D);
  static const surface = Color(0xFF181818);
  static const panel = Color(0xFF262626);
  static const muted = Color(0xFF595959);
  static const soft = Color(0xFFA6A6A6);
  static const white = Color(0xFFF2F2F2);
  static const accent = Color(0xFF8AB4F8);
  static const success = Color(0xFF6EE7B7);
  static const warning = Color(0xFFF4C96B);
  static const danger = Color(0xFFFF7A7A);
}

class AppTheme {
  static const _seedColor = Color(0xFF8AB4F8);

  static ThemeData light([ColorScheme? dynamicScheme]) {
    return _theme(dynamicScheme, Brightness.light);
  }

  static ThemeData dark([ColorScheme? dynamicScheme]) {
    return _theme(dynamicScheme, Brightness.dark);
  }

  static ThemeData _theme(ColorScheme? dynamicScheme, Brightness brightness) {
    return _base(
      scheme: dynamicScheme == null
          ? _fallbackScheme(brightness)
          : _withNeutralLayers(dynamicScheme),
      useSystemPalette: dynamicScheme != null,
    );
  }

  static ColorScheme _fallbackScheme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: _seedColor,
      brightness: brightness,
      dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot,
      contrastLevel: 0.06,
    );
    final dark = brightness == Brightness.dark;
    final panel = vividSurface(
      scheme,
      scheme.surfaceContainerLowest,
      alpha: dark ? 0.035 : 0.018,
    );
    return scheme.copyWith(
      surfaceContainerLowest: dark
          ? Color.alphaBlend(Colors.black.withValues(alpha: 0.08), panel)
          : panel,
      surfaceContainerHigh: vividSurface(
        scheme,
        scheme.surfaceContainerHigh,
        alpha: dark ? 0.065 : 0.028,
      ),
    );
  }

  /// Some platform palettes expose only the base neutral surface. Separate
  /// those layers with neutral tones while keeping all supplied accent pairs.
  static ColorScheme _withNeutralLayers(ColorScheme scheme) {
    final dark = scheme.brightness == Brightness.dark;
    Color layer(Color value, Color toward, double amount) =>
        value == scheme.surface
        ? Color.lerp(scheme.surface, toward, amount)!
        : value;
    return scheme.copyWith(
      surfaceContainerLowest: layer(
        scheme.surfaceContainerLowest,
        dark ? Colors.black : Colors.white,
        dark ? 0.24 : 0.65,
      ),
      surfaceContainerLow: layer(
        scheme.surfaceContainerLow,
        scheme.onSurface,
        dark ? 0.05 : 0.026,
      ),
      surfaceContainer: layer(
        scheme.surfaceContainer,
        scheme.onSurface,
        dark ? 0.08 : 0.045,
      ),
      surfaceContainerHigh: layer(
        scheme.surfaceContainerHigh,
        scheme.onSurface,
        dark ? 0.12 : 0.065,
      ),
      surfaceContainerHighest: layer(
        scheme.surfaceContainerHighest,
        scheme.onSurface,
        dark ? 0.16 : 0.09,
      ),
    );
  }

  static Color vividSurface(
    ColorScheme scheme,
    Color base, {
    double alpha = 0.08,
  }) {
    return Color.alphaBlend(scheme.primary.withValues(alpha: alpha), base);
  }

  static ThemeData _base({
    required ColorScheme scheme,
    required bool useSystemPalette,
  }) {
    final dark = scheme.brightness == Brightness.dark;
    Color surfaceColor(Color base, double alpha) =>
        useSystemPalette ? base : vividSurface(scheme, base, alpha: alpha);
    final scaffold = surfaceColor(scheme.surface, dark ? 0.035 : 0.012);
    final surface = surfaceColor(
      dark ? scheme.surfaceContainer : scheme.surfaceContainerLow,
      dark ? 0.045 : 0.018,
    );
    final cardSurface = dark && !useSystemPalette
        ? Color.alphaBlend(Colors.black.withValues(alpha: 0.085), surface)
        : surface;
    final panel = surfaceColor(
      scheme.surfaceContainerHighest,
      dark ? 0.07 : 0.03,
    );
    final border = surfaceColor(scheme.outlineVariant, dark ? 0.12 : 0.08);
    final text = scheme.onSurface;
    final soft = scheme.onSurfaceVariant;
    return ThemeData(
      useMaterial3: true,
      brightness: scheme.brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffold,
      fontFamily: 'Roboto',
      appBarTheme: AppBarTheme(
        backgroundColor: scaffold,
        foregroundColor: text,
        elevation: 0,
        centerTitle: false,
      ),
      drawerTheme: DrawerThemeData(backgroundColor: scaffold),
      progressIndicatorTheme: useSystemPalette
          ? ProgressIndicatorThemeData(color: scheme.tertiary)
          : null,
      navigationBarTheme: NavigationBarThemeData(
        height: 64,
        labelPadding: const EdgeInsets.only(top: 4),
        backgroundColor: scaffold,
        indicatorColor: scheme.secondaryContainer,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? scheme.onSecondaryContainer : soft,
            size: 26,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            color: selected ? scheme.primary : soft,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          );
        }),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: scaffold,
        selectedItemColor: scheme.primary,
        unselectedItemColor: soft,
        type: BottomNavigationBarType.fixed,
      ),
      cardTheme: CardThemeData(
        color: cardSurface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: panel,
        hintStyle: TextStyle(color: soft),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: scheme.primary),
        ),
        labelStyle: TextStyle(color: soft),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: TextStyle(color: scheme.onInverseSurface),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      dividerTheme: DividerThemeData(color: border),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primaryContainer,
        foregroundColor: scheme.onPrimaryContainer,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surface,
        selectedColor: scheme.secondaryContainer,
        labelStyle: TextStyle(color: text),
        side: BorderSide(color: border),
      ),
    );
  }
}
