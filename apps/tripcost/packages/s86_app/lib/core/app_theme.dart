import 'package:flutter/material.dart';

abstract final class S86Theme {
  static const blue = Color(0xff2d7aff);
  static const green = Color(0xff009e4a);
  static const red = Color(0xffea394c);

  static ThemeData theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final background = dark ? Colors.black : Colors.white;
    final text = dark ? const Color(0xfff5f7fa) : const Color(0xff111318);
    final border = dark ? const Color(0xff2f3440) : const Color(0xffe7eaf0);
    return ThemeData(
      brightness: brightness,
      useMaterial3: true,
      fontFamily: 'packages/s86_app/SourceHanSansCN',
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: blue,
            brightness: brightness,
            primary: blue,
            surface: background,
            onSurface: text,
            error: red,
          ).copyWith(
            surfaceContainerLowest: background,
            surfaceContainerLow: dark
                ? const Color(0xff111318)
                : const Color(0xfff7f9fc),
            surfaceContainer: dark
                ? const Color(0xff181b22)
                : const Color(0xfff4f6fa),
            surfaceContainerHigh: dark
                ? const Color(0xff222733)
                : const Color(0xffeef2f8),
            surfaceContainerHighest: dark
                ? const Color(0xff222733)
                : const Color(0xffeef2f8),
            onSurfaceVariant: dark
                ? const Color(0xffa8afb8)
                : const Color(0xff5e6672),
            outline: border,
            outlineVariant: border,
            surfaceTint: Colors.transparent,
          ),
      dialogTheme: DialogThemeData(
        backgroundColor: dark ? const Color(0xff111318) : Colors.white,
        surfaceTintColor: Colors.transparent,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: dark ? const Color(0xff111318) : Colors.white,
        surfaceTintColor: Colors.transparent,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: dark ? const Color(0xff111318) : Colors.white,
        surfaceTintColor: Colors.transparent,
      ),
      scaffoldBackgroundColor: background,
      dividerColor: border,
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: text,
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        elevation: 0,
        toolbarHeight: 44,
        titleTextStyle: TextStyle(
          fontFamily: 'packages/s86_app/SourceHanSansCN',
          color: text,
          fontSize: 17,
          fontWeight: FontWeight.w600,
        ),
      ),
      textTheme: TextTheme(
        bodyMedium: TextStyle(fontSize: 14, color: text),
        bodySmall: TextStyle(
          fontSize: 12,
          color: dark ? const Color(0xffa8afb8) : const Color(0xff5e6672),
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: text,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? const Color(0xff181b22) : const Color(0xfff7f9fc),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        hintStyle: const TextStyle(color: Color(0xff8b929d), fontSize: 14),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(double.infinity, 48),
          backgroundColor: blue,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(
            fontFamily: 'packages/s86_app/SourceHanSansCN',
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      listTileTheme: const ListTileThemeData(
        contentPadding: EdgeInsets.symmetric(horizontal: 16),
        minTileHeight: 56,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}
