import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:stmini_flutter/stmini_flutter.dart';

import '../main.dart' show FileRecheckApp;
import 'web_host.dart';

void main() {
  const openH5 = bool.fromEnvironment('FYLTO_H5_STARTUP');
  final useH5 =
      kDebugMode &&
      openH5 &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.iOS;
  runApp(useH5 ? const _FyltoH5DevApp() : const FileRecheckApp());
}

enum _WebStatus { waiting, opening, presented, unavailable }

class _FyltoH5DevApp extends StatefulWidget {
  const _FyltoH5DevApp();

  @override
  State<_FyltoH5DevApp> createState() => _FyltoH5DevAppState();
}

class _FyltoH5DevAppState extends State<_FyltoH5DevApp> {
  final _host = FyltoH5WebHost();
  _WebStatus _status = _WebStatus.waiting;
  StreamSubscription<StminiEvent>? _events;
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_open());
    });
  }

  Future<void> _open() async {
    if (!mounted || _status == _WebStatus.opening) return;
    final attempt = ++_attempt;
    setState(() => _status = _WebStatus.opening);

    try {
      final previousEvents = _events;
      _events = null;
      await previousEvents?.cancel();
      if (!mounted || attempt != _attempt) return;
      _events = StminiFlutter.events.listen(
        (event) {
          if (event.name == 'web_closed') _showRetry(attempt);
        },
        onError: (Object _, StackTrace __) => _showRetry(attempt),
        onDone: () => _showRetry(attempt),
      );
      if (!mounted || attempt != _attempt) return;

      await _host.openHome();
      if (!mounted || attempt != _attempt) return;
      // This acknowledges the native presentation. STMini monitors H5 readiness.
      setState(() => _status = _WebStatus.presented);
    } catch (_) {
      _showRetry(attempt);
    }
  }

  void _showRetry(int attempt) {
    if (!mounted || attempt != _attempt) return;
    _attempt++;
    setState(() => _status = _WebStatus.unavailable);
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
    final isChinese =
        WidgetsBinding.instance.platformDispatcher.locale.languageCode == 'zh';
    return MaterialApp(
      title: 'Fylto',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.light(),
      darkTheme: ThemeData.dark(),
      home: Scaffold(
        body: Center(
          child: switch (_status) {
            _WebStatus.waiting ||
            _WebStatus.opening => const CircularProgressIndicator(),
            _WebStatus.presented => const SizedBox.shrink(),
            _WebStatus.unavailable => Padding(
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
                    onPressed: () => unawaited(_open()),
                    child: Text(isChinese ? '重试' : 'Retry'),
                  ),
                ],
              ),
            ),
          },
        ),
      ),
    );
  }
}
