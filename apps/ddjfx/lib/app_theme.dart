import 'package:flutter/cupertino.dart' show CupertinoThemeData;
import 'package:flutter/material.dart';

ThemeData ddjfxTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  const brandRed = Color(0xffd92432);
  const charcoal = Color(0xff17191d);
  final background = dark ? charcoal : const Color(0xfff7f7f8);
  final surface = dark ? const Color(0xff22252b) : Colors.white;
  final foreground = dark ? const Color(0xfff3f3f5) : charcoal;
  final action = dark ? const Color(0xffff8991) : brandRed;
  final colors =
      ColorScheme.fromSeed(
        seedColor: brandRed,
        brightness: brightness,
      ).copyWith(
        primary: brandRed,
        onPrimary: Colors.white,
        primaryContainer: dark
            ? const Color(0xff48262e)
            : const Color(0xfffbe7ea),
        onPrimaryContainer: dark
            ? const Color(0xffffa5ad)
            : const Color(0xff841b27),
        surface: surface,
        onSurface: foreground,
        onSurfaceVariant: dark
            ? const Color(0xffbfc1c9)
            : const Color(0xff52555c),
        surfaceContainerLow: background,
        surfaceContainer: surface,
        surfaceContainerHigh: dark
            ? const Color(0xff282b32)
            : const Color(0xffefeff2),
        surfaceContainerHighest: dark
            ? const Color(0xff30333a)
            : const Color(0xffe8e8eb),
        outline: dark ? const Color(0xff858892) : const Color(0xff777a82),
        outlineVariant: dark
            ? const Color(0xff3a3d45)
            : const Color(0xffdedfe3),
        tertiaryContainer: dark
            ? const Color(0xff4a3820)
            : const Color(0xfffff1d8),
        onTertiaryContainer: dark
            ? const Color(0xffffcc86)
            : const Color(0xff805317),
      );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    scaffoldBackgroundColor: background,
    visualDensity: VisualDensity.standard,
    cupertinoOverrideTheme: CupertinoThemeData(primaryColor: action),
  );
  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(10),
  );
  return base.copyWith(
    appBarTheme: AppBarTheme(
      centerTitle: false,
      backgroundColor: surface,
      foregroundColor: colors.onSurface,
      scrolledUnderElevation: 0,
    ),
    textTheme: base.textTheme.copyWith(
      headlineMedium: base.textTheme.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
        height: 1.12,
      ),
      titleMedium: base.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w700,
      ),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      indicatorColor: colors.primaryContainer,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: background,
      floatingLabelStyle: dark
          ? WidgetStateTextStyle.resolveWith((states) {
              final color = switch (states) {
                _ when states.contains(WidgetState.disabled) =>
                  colors.onSurface.withValues(alpha: .38),
                _ when states.contains(WidgetState.error) => colors.error,
                _ when states.contains(WidgetState.focused) => action,
                _ => colors.onSurfaceVariant,
              };
              return TextStyle(color: color);
            })
          : null,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: colors.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: action, width: 2),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: buttonShape,
        minimumSize: const Size(44, 46),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: action,
        shape: buttonShape,
        minimumSize: const Size(44, 44),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: action),
    ),
  );
}
