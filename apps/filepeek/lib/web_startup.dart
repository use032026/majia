import 'dart:async';

import 'package:flutter/material.dart';
import 'package:stmini_flutter/stmini_flutter.dart';

import 'site_update.dart';
import 'src/presentation/intro.dart';
import 'stmini_web_host.dart';

abstract interface class PtdfxWebSession {
  Stream<StminiEvent> get events;
  Future<void> open();
  void dispose();
}

class _StminiWebSession implements PtdfxWebSession {
  final _host = FyltoH5WebHost();

  @override
  Stream<StminiEvent> get events => StminiFlutter.events;

  @override
  Future<void> open() => _host.openHome();

  @override
  void dispose() => _host.dispose();
}

class PtdfxStartup extends StatefulWidget {
  const PtdfxStartup({
    super.key,
    required this.nativeBuilder,
    this.chooseSide = checkInstalledStartupSide,
    this.session,
  });

  final WidgetBuilder nativeBuilder;
  final Future<StartupSide> Function() chooseSide;
  final PtdfxWebSession? session;

  @override
  State<PtdfxStartup> createState() => _PtdfxStartupState();
}

enum _StartupPhase {
  choosing,
  native,
  webPending,
  webOpening,
  web,
  webUnavailable,
}

class _PtdfxStartupState extends State<PtdfxStartup> {
  _StartupPhase _phase = _StartupPhase.choosing;
  PtdfxWebSession? _session;
  StreamSubscription<StminiEvent>? _events;
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_chooseStartupHome());
  }

  Future<void> _chooseStartupHome() async {
    var side = StartupSide.b;
    try {
      side = await widget.chooseSide().timeout(siteUpdateTimeout);
    } catch (_) {
      // Keep the native file tools available when the site cannot choose a side.
    }
    if (!mounted) return;
    if (side == StartupSide.b) {
      setState(() => _phase = _StartupPhase.native);
      return;
    }

    setState(() => _phase = _StartupPhase.webPending);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_openWeb());
    });
  }

  Future<void> _openWeb() async {
    if (!mounted ||
        (_phase != _StartupPhase.webPending &&
            _phase != _StartupPhase.webUnavailable)) {
      return;
    }
    final attempt = ++_attempt;
    setState(() => _phase = _StartupPhase.webOpening);

    try {
      final previousEvents = _events;
      _events = null;
      await previousEvents?.cancel();
      if (!mounted || attempt != _attempt) return;
      final session = _session ??= widget.session ?? _StminiWebSession();
      _events = session.events.listen(
        (event) {
          // The plugin emits web_closed after the entire Web stack is dismissed.
          if (event.name == 'web_closed') _showRetry(attempt);
        },
        onError: (Object _, StackTrace __) => _showRetry(attempt),
        onDone: () => _showRetry(attempt),
      );
      if (!mounted || attempt != _attempt) return;

      await session.open();
      if (!mounted || attempt != _attempt) return;
      // Native presentation finished. STMini tracks page readiness and recovery.
      setState(() => _phase = _StartupPhase.web);
    } catch (_) {
      _showRetry(attempt);
    }
  }

  void _showRetry(int attempt) {
    if (!mounted || attempt != _attempt) return;
    _attempt++;
    setState(() => _phase = _StartupPhase.webUnavailable);
  }

  @override
  void dispose() {
    _attempt++;
    unawaited(_events?.cancel());
    _session?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_phase == _StartupPhase.native) return widget.nativeBuilder(context);

    final isChinese =
        WidgetsBinding.instance.platformDispatcher.locale.languageCode == 'zh';
    const brandRed = Color(0xFFD92432);
    return MaterialApp(
      title: 'PTDFX',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: brandRed),
      darkTheme: ThemeData(
        colorSchemeSeed: brandRed,
        brightness: Brightness.dark,
      ),
      home: switch (_phase) {
        _StartupPhase.choosing ||
        _StartupPhase.webPending ||
        _StartupPhase.webOpening => LaunchView(zh: isChinese),
        _StartupPhase.web || _StartupPhase.native => const Scaffold(),
        _StartupPhase.webUnavailable => Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    isChinese ? '网页暂时无法打开。' : 'The page is unavailable.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    key: const Key('web_home_retry'),
                    onPressed: () => unawaited(_openWeb()),
                    child: Text(isChinese ? '重试' : 'Retry'),
                  ),
                ],
              ),
            ),
          ),
        ),
      },
    );
  }
}
