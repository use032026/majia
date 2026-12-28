import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'store.dart';

String tr(BuildContext c, String zh, String en) =>
    Localizations.localeOf(c).languageCode == 'zh' ? zh : en;
String kindLabel(BuildContext c, String type) => switch (type) {
  'fridge' => tr(c, '冷藏', 'Fridge'),
  'freezer' => tr(c, '冷冻', 'Freezer'),
  'hot' => tr(c, '保温', 'Hot holding'),
  'core' => tr(c, '中心温度', 'Core temperature'),
  'delivery' => tr(c, '收货', 'Receiving'),
  _ => tr(c, '自定义', 'Custom'),
};
IconData kindIcon(String type) => switch (type) {
  'fridge' => Icons.kitchen_outlined,
  'freezer' => CupertinoIcons.snow,
  'hot' => Icons.soup_kitchen_outlined,
  'core' => Icons.thermostat_rounded,
  'delivery' => Icons.local_shipping_outlined,
  _ => Icons.place_outlined,
};
String resultLabel(BuildContext c, String result) => switch (result) {
  'low' => tr(c, '低于下限', 'Below range'),
  'high' => tr(c, '高于上限', 'Above range'),
  'ok' => tr(c, '范围内', 'In range'),
  _ => tr(c, '已记录', 'Logged'),
};
String digits(num c, String unit) => fromC(
  c,
  unit,
).toStringAsFixed(1).replaceAll('.', db.settings['decimal'] ?? '.');
String temperature(num c, String unit) => '${digits(c, unit)} °$unit';
String rangeText(BuildContext c, J point) {
  final num? lo = point['low'], hi = point['high'];
  final String u = point['unit'];
  if (lo == null && hi == null) return tr(c, '未设范围', 'No range set');
  String threshold(num n) =>
      limitDigits(n, u).replaceAll('.', db.settings['decimal'] ?? '.');
  if (lo == null) return '≤ ${threshold(hi!)} °$u';
  if (hi == null) return '≥ ${threshold(lo)} °$u';
  return '${threshold(lo)} – ${threshold(hi)} °$u';
}

String stamp(int ms) => DateFormat('yyyy-MM-dd HH:mm').format(localTime(ms));
String clockText(int ms) => DateFormat('HH:mm').format(localTime(ms));
Future<T?> push<T>(BuildContext c, Widget page) =>
    Navigator.of(c).push<T>(CupertinoPageRoute<T>(builder: (_) => page));
Future<bool> confirm(
  BuildContext c,
  String title,
  String message, {
  String? action,
  bool danger = false,
}) async =>
    await showCupertinoDialog<bool>(
      context: c,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr(c, '取消', 'Cancel')),
          ),
          CupertinoDialogAction(
            isDestructiveAction: danger,
            isDefaultAction: !danger,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action ?? tr(c, '确认', 'Confirm')),
          ),
        ],
      ),
    ) ??
    false;
Future<T?> choose<T>(BuildContext c, String title, Map<T, String> choices) =>
    showCupertinoModalPopup<T>(
      context: c,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(title),
        actions: [
          for (final e in choices.entries)
            CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(ctx, e.key),
              child: Text(e.value),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: Text(tr(c, '取消', 'Cancel')),
        ),
      ),
    );
void toast(BuildContext c, String message) {
  final messenger = ScaffoldMessenger.of(c);
  messenger.clearSnackBars();
  messenger.showSnackBar(SnackBar(content: Text(message)));
}

EdgeInsets pageInsets(BuildContext c) => EdgeInsets.fromLTRB(
  20,
  12,
  20,
  math.max(24, MediaQuery.viewPaddingOf(c).bottom),
);

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding});
  final Widget child;
  final EdgeInsetsGeometry? padding;
  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    borderRadius: BorderRadius.circular(20),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: padding ?? const EdgeInsets.all(16), child: child),
  );
}

ThemeData ledgerTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final primary = dark ? const Color(0xff8fe1bf) : const Color(0xff006450);
  final surface = dark ? const Color(0xff1b2926) : Colors.white;
  final bg = dark ? const Color(0xff101a18) : const Color(0xfff5f7f4);
  final scheme = ColorScheme.fromSeed(seedColor: primary, brightness: b)
      .copyWith(
        primary: primary,
        onPrimary: dark ? const Color(0xff07352c) : Colors.white,
        surface: surface,
        onSurface: dark ? const Color(0xfff2f7f4) : const Color(0xff122d26),
        onSurfaceVariant: dark
            ? const Color(0xffbdd0c8)
            : const Color(0xff546961),
        primaryContainer: dark
            ? const Color(0xff23483d)
            : const Color(0xffd9f2e6),
        onPrimaryContainer: dark
            ? const Color(0xffdcfff1)
            : const Color(0xff064c3b),
      );
  final button = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
  );
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(color: scheme.outlineVariant),
  );
  return ThemeData(
    brightness: b,
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    cupertinoOverrideTheme: CupertinoThemeData(
      primaryColor: primary,
      brightness: b,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: scheme.onSurface,
      scrolledUnderElevation: 0,
      centerTitle: true,
      titleTextStyle: TextStyle(
        fontWeight: FontWeight.w700,
        fontSize: 18,
        color: scheme.onSurface,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 52),
        shape: button,
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: button,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: surface,
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(color: primary, width: 2),
      ),
      errorMaxLines: 4,
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant.withValues(alpha: .52),
      thickness: .7,
      space: 1,
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
      },
    ),
  );
}
