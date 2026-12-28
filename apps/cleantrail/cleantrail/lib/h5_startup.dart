import 'dart:async';

import 'package:flutter/material.dart';
import 'package:stmini_flutter/stmini_flutter.dart';

import 'app/app_theme.dart';
import 'stmini_web_host.dart';

class AstfxH5App extends StatefulWidget {
  // Keep the host in the iOS AOT snapshot when main's Debug branch is removed.
  @pragma('vm:entry-point')
  const AstfxH5App({super.key});

  @override
  State<AstfxH5App> createState() => _AstfxH5AppState();
}

class _AstfxH5AppState extends State<AstfxH5App> {
  final _host = AstfxH5WebHost();
  StreamSubscription<StminiEvent>? _events;
  int _attempt = 0;
  bool _failed = false;
  String? _language;

  @override
  void initState() {
    super.initState();
    // Keep ASTFX's light/dark launch storyboard until STMini presents its
    // matching native cover. WebKit handles document readiness and retries.
    final binding = WidgetsBinding.instance..deferFirstFrame();
    binding.addPostFrameCallback((_) async {
      try {
        if (mounted) await _open();
      } finally {
        binding.allowFirstFrame();
      }
    });
  }

  Future<void> _open() async {
    final attempt = ++_attempt;
    if (_failed) setState(() => _failed = false);
    try {
      // The native event channel belongs to the host, not to one presentation.
      // Keep it subscribed across root closes and manual retries.
      _events ??= StminiFlutter.events.listen(
        (event) {
          if (event.name == 'web_closed') _showRetry();
        },
        onError: (Object _, StackTrace _) => _showRetry(),
        onDone: () {
          _events = null;
          _showRetry();
        },
      );
      await _host.openHome();
    } on Object {
      if (attempt == _attempt) _showRetry();
    }
  }

  void _showRetry() {
    if (!mounted || _failed) return;
    _attempt++;
    setState(() => _failed = true);
    unawaited(_readLanguage(_attempt));
  }

  Future<void> _readLanguage(int attempt) async {
    try {
      final language = await StminiFlutter.getWebLaunchLanguage(
        AstfxH5WebHost.homeUrl,
      );
      if (mounted && attempt == _attempt) setState(() => _language = language);
    } on Object {
      // The system language remains available if the plugin is unavailable.
    }
  }

  @override
  void dispose() {
    _attempt++;
    unawaited(_events?.cancel());
    _host.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final language =
        _language ?? View.of(context).platformDispatcher.locale.languageCode;
    final chinese = language.toLowerCase().startsWith('zh');
    return MaterialApp(
      title: 'ASTFX',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      home: Scaffold(
        body: Center(
          child: _failed
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(chinese ? '网页暂时无法打开。' : 'The page is unavailable.'),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () {
                        if (_failed) unawaited(_open());
                      },
                      child: Text(chinese ? '重试' : 'Retry'),
                    ),
                  ],
                )
              : const SizedBox.shrink(),
        ),
      ),
    );
  }
}
