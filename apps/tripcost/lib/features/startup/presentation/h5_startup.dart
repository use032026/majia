import 'dart:async';

import 'package:flutter/material.dart';
import 'package:stmini_flutter/stmini_flutter.dart';
import 'package:trip_cost/features/startup/application/stmini_web_host.dart';

enum _WebStatus { waiting, opening, presented, unavailable }

final class TripCostH5App extends StatefulWidget {
  // Keep the H5 implementation in AOT builds even when the Debug flag
  // is folded away. Only the startup decision in main() can select it.
  @pragma('vm:entry-point')
  const TripCostH5App({super.key});

  @override
  State<TripCostH5App> createState() => _TripCostH5AppState();
}

final class _TripCostH5AppState extends State<TripCostH5App> {
  final _host = TripCostH5WebHost();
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
      title: 'TripCost',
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
