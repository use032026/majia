import 'dart:async';

import 'package:filerecheck/main.dart' as app;
import 'package:filerecheck/site_update.dart';
import 'package:filerecheck/web_startup.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stmini_flutter/stmini_flutter.dart';

class _WebSession implements PtdfxWebSession {
  final controller = StreamController<StminiEvent>.broadcast();
  int opens = 0;
  bool failToPresent = false;

  @override
  Stream<StminiEvent> get events => controller.stream;

  @override
  Future<void> open() async {
    opens++;
    if (failToPresent) throw StateError('Cannot present WebView');
  }

  @override
  void dispose() => unawaited(controller.close());
}

Widget _nativeHome(BuildContext _) => const Directionality(
  textDirection: TextDirection.ltr,
  child: Text('Native file tools'),
);

void main() {
  const retry = Key('web_home_retry');

  testWidgets(
    'only Android uses site startup',
    (tester) async {
      app.main();
      await tester.pumpAndSettle();
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        expect(find.byType(app.FileRecheckApp), findsOneWidget);
        expect(find.byType(PtdfxStartup), findsNothing);
        return;
      }
      expect(find.byType(PtdfxStartup), findsOneWidget);
      await tester.pump(siteUpdateTimeout);
      await tester.pumpAndSettle();
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets('requests the side once and opens only the native B home', (
    tester,
  ) async {
    final answer = Completer<StartupSide>();
    final web = _WebSession();
    addTearDown(web.controller.close);
    var requests = 0;
    await tester.pumpWidget(
      PtdfxStartup(
        session: web,
        nativeBuilder: _nativeHome,
        chooseSide: () {
          requests++;
          return answer.future;
        },
      ),
    );

    expect(find.text('Native file tools'), findsNothing);
    answer.complete(StartupSide.b);
    await tester.pumpAndSettle();
    expect(find.text('Native file tools'), findsOneWidget);
    expect(web.opens, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(requests, 1);
  });

  testWidgets('a startup error opens B', (tester) async {
    await tester.pumpWidget(
      PtdfxStartup(
        nativeBuilder: _nativeHome,
        chooseSide: () async => throw const FormatException('Invalid side'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Native file tools'), findsOneWidget);
  });

  testWidgets('the 8-second fallback ignores a late A response', (
    tester,
  ) async {
    final answer = Completer<StartupSide>();
    final web = _WebSession();
    addTearDown(web.controller.close);
    await tester.pumpWidget(
      PtdfxStartup(
        session: web,
        nativeBuilder: _nativeHome,
        chooseSide: () => answer.future,
      ),
    );

    await tester.pump(siteUpdateTimeout - const Duration(milliseconds: 1));
    expect(find.text('Native file tools'), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Native file tools'), findsOneWidget);

    answer.complete(StartupSide.a);
    await tester.pumpAndSettle();
    expect(find.text('Native file tools'), findsOneWidget);
    expect(web.opens, 0);
  });

  testWidgets('retries A without consulting the startup endpoint again', (
    tester,
  ) async {
    final web = _WebSession()..failToPresent = true;
    var requests = 0;
    await tester.pumpWidget(
      PtdfxStartup(
        session: web,
        nativeBuilder: _nativeHome,
        chooseSide: () async {
          requests++;
          return StartupSide.a;
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(retry), findsOneWidget);
    expect(web.opens, 1);

    web.failToPresent = false;
    await tester.tap(find.byKey(retry));
    // Let the previous event subscription finish cancelling before the reopen.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(web.opens, 2);
    expect(find.byKey(retry), findsNothing);
    expect(find.text('Native file tools'), findsNothing);

    web.controller.add(const StminiEvent(name: 'web_closed', payload: {}));
    await tester.pumpAndSettle();
    expect(find.byKey(retry), findsOneWidget);
    expect(requests, 1);
  });
}
