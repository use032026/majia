import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'hls.dart';
import 'jobs.dart';
import 'media.dart';
import 'preferences.dart';
part 'studio.dart';
part 'screens.dart';
part 'batch.dart';
part 'options.dart';

const _appName = 'VTRFX';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const api = Native();
  try {
    final root = Directory((await api.call<String>('root'))!);
    final prefs = Preferences(File('${root.path}/settings.json'));
    await prefs.load();
    await TempStore(root).pruneInterrupted();
    runApp(FerryApp(prefs: prefs, store: TempStore(root), native: api));
  } catch (_) {
    final zh =
        WidgetsBinding.instance.platformDispatcher.locale.languageCode == 'zh';
    runApp(
      MaterialApp(
        title: _appName,
        home: Scaffold(
          body: Center(
            child: Text(
              zh ? '无法初始化存储，请清理空间并重启。' : 'Free up space and reopen the app.',
            ),
          ),
        ),
      ),
    );
  }
}

class FerryApp extends StatelessWidget {
  const FerryApp({
    super.key,
    required this.prefs,
    required this.store,
    required this.native,
  });
  final Preferences prefs;
  final TempStore store;
  final Native native;
  ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final brand = dark ? const Color(0xff76ddc8) : const Color(0xff006961);
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: brand,
            brightness: brightness,
          ).copyWith(
            primary: brand,
            surface: dark ? const Color(0xff1b282b) : Colors.white,
            onPrimary: dark ? const Color(0xff062921) : Colors.white,
            onSurface: dark ? const Color(0xffedf8f6) : const Color(0xff132e32),
            onSurfaceVariant: dark
                ? const Color(0xffadc1bf)
                : const Color(0xff506667),
            primaryContainer: dark
                ? const Color(0xff173f40)
                : const Color(0xffe0f1eb),
          ),
      scaffoldBackgroundColor: dark
          ? const Color(0xff101a1d)
          : const Color(0xfff4f7f6),
      cupertinoOverrideTheme: CupertinoThemeData(primaryColor: brand),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: prefs,
    builder: (_, _) => MaterialApp(
      debugShowCheckedModeBanner: false,
      title: _appName,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [
        Locale('en'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
      ],
      locale: prefs.language == null
          ? null
          : Preferences.match(Locale(prefs.language!)),
      localeListResolutionCallback: (locales, _) =>
          Preferences.match(locales?.firstOrNull),
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: prefs.appearance,
      home: Studio(prefs: prefs, store: store, native: native),
    ),
  );
}

enum Stage {
  intro,
  home,
  inspect,
  config,
  working,
  done,
  error,
  settings,
  batch,
}

class Studio extends StatefulWidget {
  const Studio({
    super.key,
    required this.prefs,
    required this.store,
    required this.native,
  });
  final Preferences prefs;
  final TempStore store;
  final Native native;
  @override
  State<Studio> createState() => _Studio();
}

class _LinkInput extends StatefulWidget {
  const _LinkInput(this.zh);
  final bool zh;
  @override
  State<_LinkInput> createState() => _LinkInputState();
}

class _LinkInputState extends State<_LinkInput> {
  final text = TextEditingController();
  bool invalid = false;
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final zh = widget.zh;
    return CupertinoAlertDialog(
      title: Text(zh ? '粘贴 M3U8 链接' : 'Paste an M3U8 link'),
      content: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: CupertinoTextField(
              key: const Key('input'),
              autofocus: true,
              controller: text,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
              placeholder: 'https://…/index.m3u8',
              maxLines: 3,
              minLines: 1,
            ),
          ),
          Text(
            invalid
                ? (zh
                      ? '请输入有效的 HTTPS 清单直链。'
                      : 'Enter a valid HTTPS playlist URL.')
                : (zh
                      ? '仅处理有权保存的未加密点播。'
                      : 'Only use authorized, unencrypted video on demand.'),
            style: TextStyle(color: invalid ? CupertinoColors.systemRed : null),
          ),
        ],
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(context),
          child: Text(zh ? '取消' : 'Cancel'),
        ),
        CupertinoDialogAction(
          onPressed: () {
            try {
              Navigator.pop(context, Source.link(text.text));
            } on FormatException {
              setState(() => invalid = true);
            }
          },
          child: Text(zh ? '下一步' : 'Next'),
        ),
      ],
    );
  }
}
