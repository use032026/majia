import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:stmini_flutter/stmini_flutter.dart';
import 'package:trip_cost/h5_dev/stmini_web_host.dart';
import 'package:trip_cost/main.dart' as tripcost;

Future<void> main() async {
  const openH5 = bool.fromEnvironment('TRIPCOST_H5_STARTUP');
  if (kDebugMode &&
      openH5 &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.iOS) {
    runApp(const _TripCostH5DevApp());
    return;
  }
  await tripcost.main();
}

enum _WebStatus { waiting, opening, presented, unavailable }

final class _TripCostH5DevApp extends StatefulWidget {
  const _TripCostH5DevApp();

  @override
  State<_TripCostH5DevApp> createState() => _TripCostH5DevAppState();
}

final class _TripCostH5DevAppState extends State<_TripCostH5DevApp> {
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
      await _events?.cancel();
      if (!mounted || attempt != _attempt) return;
      _events = StminiFlutter.events.listen(
        (event) {
          if (event.name == 'web_closed') _showRetry(attempt);
        },
        onError: (Object _, StackTrace _) => _showRetry(attempt),
        onDone: () => _showRetry(attempt),
      );
      await _host.openHome();
      if (mounted && attempt == _attempt) {
        setState(() => _status = _WebStatus.presented);
      }
    } on Object {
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
        View.of(context).platformDispatcher.locale.languageCode == 'zh';
    return MaterialApp(
      title: 'TripCost H5 Dev',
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
