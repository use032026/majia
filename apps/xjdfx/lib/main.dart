import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path_provider/path_provider.dart';

import 'media/files.dart';
import 'model.dart';
import 'store.dart';
import 'ui.dart';
import 'home.dart';
import 'welcome.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final root = Directory(
      '${(await getApplicationSupportDirectory()).path}/XJDFX',
    )..createSync(recursive: true);
    if (Platform.isIOS &&
        !await deviceRequest('excludeFromBackup', {'path': root.path})) {
      throw StateError('Local storage protection unavailable');
    }
    final store = Store.open(root);
    try {
      await purgeExports();
    } catch (_) {
      /* Retry cleanup next launch. */
    }
    runApp(Workshop(store: store));
  } catch (_) {
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(25),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.folder_off_outlined, size: 48),
                    const Text(
                      '无法读取本机工单，请检查可用空间或版本后重试。\nYour records could not be opened. Check space and version, then retry.',
                    ),
                    FilledButton(
                      onPressed: main,
                      child: const Text('重试 · Retry'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Locale resolveLanguage(Locale? locale, Iterable<Locale> supported) =>
    locale?.languageCode == 'zh'
    ? const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans')
    : const Locale('en');

ThemeData themeFor(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final base = ColorScheme.fromSeed(seedColor: blue, brightness: brightness);
  final colors = base.copyWith(
    primary: dark ? const Color(0xff9bb6ff) : blue,
    surface: dark ? const Color(0xff1c2230) : Colors.white,
    onSurface: dark ? Colors.white : const Color(0xff15203a),
    onSurfaceVariant: dark ? const Color(0xffafbdd5) : const Color(0xff56657c),
    outlineVariant: dark ? const Color(0xff3a4358) : const Color(0xffe5e9f2),
  );
  final canvas = dark ? const Color(0xff10141d) : const Color(0xfff4f6fb);
  return ThemeData(
    colorScheme: colors,
    scaffoldBackgroundColor: canvas,
    useMaterial3: true,
    visualDensity: VisualDensity.standard,
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      scrolledUnderElevation: 0,
      elevation: 0,
      backgroundColor: canvas,
      foregroundColor: colors.onSurface,
      centerTitle: true,
      titleTextStyle: TextStyle(
        fontWeight: FontWeight.w700,
        fontSize: 18,
        color: colors.onSurface,
      ),
    ),
    dividerTheme: DividerThemeData(space: 1, color: colors.outlineVariant),
    navigationBarTheme: NavigationBarThemeData(
      height: 67,
      elevation: 0,
      backgroundColor: colors.surface,
      indicatorColor: Colors.transparent,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: states.contains(WidgetState.selected)
              ? colors.primary
              : colors.onSurfaceVariant,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? colors.primary
              : colors.onSurfaceVariant,
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: blue,
        foregroundColor: Colors.white,
        minimumSize: const Size(44, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
      ),
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      minLeadingWidth: 24,
      minTileHeight: 55,
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      side: BorderSide.none,
      backgroundColor: canvas,
      selectedColor: colors.primary.withValues(alpha: .14),
      showCheckmark: true,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: canvas,
      border: OutlineInputBorder(
        borderSide: BorderSide.none,
        borderRadius: BorderRadius.circular(13),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      floatingLabelStyle: TextStyle(color: colors.primary),
    ),
  );
}

class Workshop extends StatefulWidget {
  const Workshop({super.key, required this.store});
  final Store store;
  @override
  State<Workshop> createState() => _WorkshopState();
}

class _WorkshopState extends State<Workshop> with WidgetsBindingObserver {
  late bool locked = widget.store.settings.flag('lock');
  int generation = 0;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.store.addListener(_lockSettingChanged);
  }

  // A device passcode sheet can pause Android while disabling the lock.
  void _lockSettingChanged() {
    if (locked && !widget.store.settings.flag('lock')) {
      generation++;
      setState(() => locked = false);
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_lockSettingChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused) &&
        widget.store.settings.flag('lock')) {
      FocusManager.instance.primaryFocus?.unfocus();
      // Android device credential UI can temporarily stop the activity.
      // MainActivity only returns a valid result to a resumed caller.
      if (!Platform.isAndroid) generation++;
      setState(() => locked = true);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (c, _) {
      final s = widget.store.settings;
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'XJDFX',
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [
          Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
          Locale('en'),
        ],
        localeResolutionCallback: resolveLanguage,
        locale: s.s('language').isEmpty ? null : Locale(s.s('language')),
        theme: themeFor(Brightness.light),
        darkTheme: themeFor(Brightness.dark),
        themeMode: switch (s.s('theme')) {
          'light' => ThemeMode.light,
          'dark' => ThemeMode.dark,
          _ => ThemeMode.system,
        },
        builder: (c, child) {
          final screen = MediaQuery.of(c);
          return MediaQuery(
            data: screen.copyWith(
              textScaler: s.s('font') == 'large'
                  ? TextScaler.linear(screen.textScaler.scale(1) * 1.2)
                  : screen.textScaler,
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ExcludeSemantics(
                  excluding: locked,
                  child: ExcludeFocus(
                    excluding: locked,
                    child: AppPrivacy(
                      locked: locked,
                      child: Offstage(offstage: locked, child: child),
                    ),
                  ),
                ),
                if (locked)
                  Material(
                    color: Theme.of(c).scaffoldBackgroundColor,
                    child: Center(
                      child: FilledButton.icon(
                        onPressed: busy
                            ? null
                            : () async {
                                final request = generation;
                                setState(() => busy = true);
                                final ok = await deviceRequest('unlock', {
                                  'reason': tr(c, '解锁工单', 'Unlock tickets'),
                                });
                                if (mounted)
                                  setState(() {
                                    busy = false;
                                    locked = !ok || generation != request;
                                  });
                              },
                        icon: const Icon(Icons.lock_open_rounded),
                        label: Text(tr(c, '解锁 XJDFX', 'Unlock XJDFX')),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
        home: s.flag('onboarded')
            ? Home(store: widget.store)
            : Welcome(store: widget.store),
      );
    },
  );
}
