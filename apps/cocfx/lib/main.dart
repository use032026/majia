import 'dart:async';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/open.dart';

import 'history.dart';
import 'privacy_policy.dart';
import 'reports.dart';
import 'services.dart';
import 'settings.dart';
import 'store.dart';
import 'today.dart';
import 'ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    if (Platform.isIOS) {
      open.overrideFor(
        OperatingSystem.iOS,
        () => DynamicLibrary.open('/usr/lib/libsqlite3.dylib'),
      );
    }
    final folder = Directory(
      '${(await getApplicationSupportDirectory()).path}/CoCFX',
    );
    folder.createSync(recursive: true);
    await excludeFromBackup(folder.path);
    db = Store(Directory('${folder.path}/current'));
    final temp = Directory('${folder.path}/exports');
    if (temp.existsSync()) temp.deleteSync(recursive: true);
    cleanBackupTemps();
    db.cleanPhotos();
    runApp(const CoCFX());
  } catch (error) {
    debugPrint('Could not open local log: ${error.runtimeType}');
    final zh =
        WidgetsBinding.instance.platformDispatcher.locale.languageCode == 'zh';
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.folder_off_outlined, size: 48),
                    const SizedBox(height: 20),
                    Text(
                      zh ? '暂时无法打开巡检簿。请检查可用空间和应用版本，再重试。' : 'Cannot open the log. Check device storage and the app version, then retry.',
                    ),
                    FilledButton(
                      onPressed: main,
                      child: Text(zh ? '重试' : 'Retry'),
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

Locale resolveLanguage(Locale? locale) => locale?.languageCode == 'zh'
    ? const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans')
    : const Locale('en');

class CoCFX extends StatefulWidget {
  const CoCFX({super.key});
  @override
  State<CoCFX> createState() => _AppState();
}

class _AppState extends State<CoCFX> with WidgetsBindingObserver {
  Timer? _refresh, _schedule;
  late bool locked;
  bool verifying = false;
  final nav = GlobalKey<NavigatorState>();
  @override
  void initState() {
    super.initState();
    locked = db.settings['locked'] == true;
    WidgetsBinding.instance.addObserver(this);
    db.addListener(_update);
    _services();
    _refresh = Timer.periodic(const Duration(seconds: 15), (_) => _tick());
  }

  void _services() {
    setPrivacyMask(
      db.settings['mask'] != false || db.settings['locked'] == true,
    );
    _schedule?.cancel();
    _schedule = Timer(
      const Duration(milliseconds: 400),
      () => scheduleReminders(),
    );
  }

  void _update() {
    if (db.settings['locked'] != true) locked = false;
    _services();
    setState(() {});
  }

  void _tick({bool resume = false}) {
    if (db.settings['through'] != dayKey(DateTime.now()) || resume) {
      try {
        db.maintain();
        _services();
      } catch (_) {
        return;
      }
    }
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // On iOS the scene locks above native previews and share sheets.
    if (!Platform.isIOS &&
        state == AppLifecycleState.paused &&
        db.settings['locked'] == true) {
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() => locked = true);
    }
    if (state == AppLifecycleState.resumed) _tick(resume: true);
  }

  Future<void> _unlock(BuildContext c) async {
    if (verifying) return;
    verifying = true;
    final ok = await authenticate(
      tr(c, '解锁巡检簿', 'Unlock your temperature log'),
    );
    verifying = false;
    if (mounted && ok) setState(() => locked = false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    db.removeListener(_update);
    _refresh?.cancel();
    _schedule?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String? lang = db.settings['language'];
    return MaterialApp(
      title: 'CoCFX',
      navigatorKey: nav,
      debugShowCheckedModeBanner: false,
      theme: ledgerTheme(Brightness.light),
      darkTheme: ledgerTheme(Brightness.dark),
      themeMode: switch (db.settings['theme']) {
        'dark' => ThemeMode.dark,
        'light' => ThemeMode.light,
        _ => ThemeMode.system,
      },
      locale: lang == null ? null : resolveLanguage(Locale(lang)),
      localeResolutionCallback: (l, _) => resolveLanguage(l),
      supportedLocales: const [
        Locale('en'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
      ],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (c, child) => Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(
            excluding: locked,
            child: Offstage(offstage: locked, child: child),
          ),
          if (locked)
            Scaffold(
              body: Center(
                child: FilledButton.icon(
                  onPressed: () => _unlock(c),
                  icon: const Icon(CupertinoIcons.lock_fill),
                  label: Text(tr(c, '解锁 CoCFX', 'Unlock CoCFX')),
                ),
              ),
            ),
        ],
      ),
      home: db.settings['onboarded'] == true
          ? Home(key: ValueKey(db.root.path))
          : const Onboarding(),
    );
  }
}

class Onboarding extends StatelessWidget {
  const Onboarding({super.key, this.replay = false});
  final bool replay;
  @override
  Widget build(BuildContext c) {
    final colors = Theme.of(c).colorScheme;
    void finish() {
      if (replay) {
        Navigator.pop(c);
        return;
      }
      try {
        db.configure({'onboarded': true});
      } catch (_) {
        toast(c, tr(c, '未能保存，请检查存储空间后重试。', 'Check free space and try again.'));
      }
    }

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: LayoutBuilder(
              builder: (ctx, box) {
                final bottom = math.max(
                  24.0,
                  MediaQuery.viewPaddingOf(c).bottom,
                );
                return SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(24, 10, 24, bottom),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: math.max(0, box.maxHeight - bottom - 10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Image.asset('assets/mark.png', width: 36),
                            const SizedBox(width: 10),
                            const Expanded(
                              child: Text(
                                'CoCFX',
                                style: TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -.7,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: finish,
                              child: Text(
                                replay
                                    ? tr(c, '完成', 'Done')
                                    : tr(c, '跳过', 'Skip'),
                              ),
                            ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: AspectRatio(
                            aspectRatio: 1.45,
                            child: CustomPaint(painter: _LogIllustration()),
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              tr(c, '每次巡检，都有记录', 'Every check, on record'),
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 32,
                                letterSpacing: -.8,
                                height: 1.18,
                                color: colors.onSurface,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              tr(
                                c,
                                '按计划记录温度，跟进超出自定范围的读数，随时导出巡检报告。',
                                'Schedule rounds, log readings and follow up on exceptions. Export your log whenever you need it.',
                              ),
                              style: TextStyle(
                                fontSize: 17,
                                height: 1.5,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 24),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  CupertinoIcons.lock_shield,
                                  color: colors.primary,
                                  size: 22,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    tr(
                                      c,
                                      '免费，无需账号。记录仅保存在本机，请定期备份。本应用不作食品安全判断，也不提供合规证明。',
                                      'Free, with no account. Records stay on this device. Back up regularly. This log does not determine food safety or certify compliance.',
                                    ),
                                    style: TextStyle(
                                      height: 1.5,
                                      fontSize: 14,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: TextButton.icon(
                                onPressed: () => openPrivacyPolicy(c),
                                icon: const Icon(Icons.open_in_new, size: 16),
                                label: Text(tr(c, '隐私政策', 'Privacy policy')),
                              ),
                            ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: FilledButton(
                            onPressed: replay
                                ? finish
                                : () => push(c, const PointPage(first: true)),
                            child: Text(
                              replay
                                  ? tr(c, '返回设置', 'Back to settings')
                                  : tr(
                                      c,
                                      '建立第一个检查点',
                                      'Set up your first checkpoint',
                                    ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _LogIllustration extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 360, size.height / 248);
    const pine = Color(0xff075948),
        mint = Color(0xffa9e3c6),
        lime = Color(0xffcdff85),
        paper = Color(0xfffafff8);
    final p = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void block(
      double x,
      double y,
      double w,
      double h,
      double radius,
      Color color,
    ) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, w, h),
          Radius.circular(radius),
        ),
        p
          ..color = color
          ..style = PaintingStyle.fill,
      );
    }

    void line(
      double x,
      double y,
      double a,
      double b,
      double weight,
      Color color,
    ) {
      canvas.drawLine(
        Offset(x, y),
        Offset(a, b),
        p
          ..strokeWidth = weight
          ..color = color,
      );
    }

    block(0, 0, 360, 248, 32, const Color(0xffd5efde));
    for (double a = 20; a < 350; a += 16) {
      for (double b = 20; b < 238; b += 16) {
        canvas.drawCircle(Offset(a, b), 1, p..color = const Color(0x30107455));
      }
    }
    canvas.save();
    canvas.translate(156, 128);
    canvas.rotate(-.115);
    block(-78, -92, 157, 190, 20, pine);
    block(-70, -85, 141, 174, 15, paper);
    block(-36, -99, 72, 24, 10, const Color(0xff17846b));
    block(-19, -90, 38, 6, 3, lime);
    for (double y = -47; y < 80; y += 46) {
      block(-52, y, 24, 24, 7, mint);
      line(-46, y + 12, -41, y + 17, 3, pine);
      line(-41, y + 17, -33, y + 7, 3, pine);
      block(-14, y + 2, 64, 7, 3.5, pine);
      block(-14, y + 15, 40, 6, 3, mint);
    }
    canvas.restore();
    canvas.save();
    canvas.translate(253, 122);
    canvas.rotate(.29);
    block(-30, -87, 60, 160, 30, pine);
    canvas.drawCircle(const Offset(0, 52), 42, p..color = pine);
    block(-19, -76, 38, 144, 20, paper);
    canvas.drawCircle(const Offset(0, 52), 31, p);
    block(-8, -20, 16, 80, 10, const Color(0xff11856a));
    canvas.drawCircle(const Offset(0, 52), 21, p);
    canvas.drawCircle(const Offset(-6, 46), 5, p..color = lime);
    for (double y = -54; y < 25; y += 18) {
      line(37, y, 48, y, 4, pine);
    }
    canvas.restore();
    for (final a in [const Offset(44, 74), const Offset(305, 202)]) {
      line(a.dx - 8, a.dy, a.dx + 8, a.dy, 4, pine);
      line(a.dx, a.dy - 8, a.dx, a.dy + 8, 4, pine);
    }
  }

  @override
  bool shouldRepaint(_LogIllustration oldDelegate) => false;
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int tab = 0;
  int reload = 0;
  @override
  Widget build(BuildContext c) {
    final colors = Theme.of(c).colorScheme;
    final labels = [
      tr(c, '今日', 'Today'),
      tr(c, '历史', 'History'),
      tr(c, '报告', 'Reports'),
      tr(c, '设置', 'Settings'),
    ];
    final icons = [
      CupertinoIcons.calendar_today,
      CupertinoIcons.clock,
      CupertinoIcons.chart_bar_square,
      CupertinoIcons.gear,
    ];
    Widget item(int i) => Expanded(
      child: Semantics(
        selected: tab == i,
        button: true,
        child: InkWell(
          onTap: () => setState(() {
            if (i == 0) reload++;
            tab = i;
          }),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icons[i],
                  color: tab == i ? colors.primary : colors.onSurfaceVariant,
                  size: 25,
                ),
                const SizedBox(height: 3),
                Text(
                  labels[i],
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: tab == i ? colors.primary : colors.onSurfaceVariant,
                    fontSize: 11,
                    fontWeight: tab == i ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: switch (tab) {
              0 => TodayPage(key: ValueKey(reload)),
              1 => HistoryPage(),
              2 => ReportsPage(),
              _ => SettingsPage(),
            },
          ),
        ),
      ),
      bottomNavigationBar: Material(
        color: colors.surface,
        child: SafeArea(
          top: false,
          child: Align(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Row(
                children: [
                  item(0),
                  item(1),
                  IconButton.filled(
                    tooltip: tr(c, '快速记录', 'Quick log'),
                    onPressed: () async {
                      if (await quickLog(c) && mounted) {
                        setState(() {
                          tab = 0;
                          reload++;
                        });
                      }
                    },
                    icon: const Icon(CupertinoIcons.plus, size: 26),
                    style: IconButton.styleFrom(
                      minimumSize: const Size.square(50),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(17),
                      ),
                    ),
                  ),
                  item(2),
                  item(3),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
