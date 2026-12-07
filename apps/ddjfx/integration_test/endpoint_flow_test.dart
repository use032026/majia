import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ddjfx/domain.dart';
import 'package:ddjfx/main.dart';
import 'package:ddjfx/notifications.dart';
import 'package:ddjfx/reports.dart';
import 'package:ddjfx/repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'captures, compares and exports two actual HTTP checks',
    (tester) async {
      tester.binding.platformDispatcher.localeTestValue = const Locale('en');
      addTearDown(tester.binding.platformDispatcher.clearLocaleTestValue);
      final tag = DateTime.now().microsecondsSinceEpoch;
      final repository = LocalRepository(
        databaseName: 'ddjfx-validation-$tag.db',
      );
      await repository.setPreference('language', 'en');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var revisions = 0;
      server.listen((request) {
        final response = request.response;
        if (request.uri.path == '/start') {
          response.statusCode = HttpStatus.movedPermanently;
          response.headers.set(
            HttpHeaders.locationHeader,
            '/service?demo=private-probe',
          );
        } else {
          revisions += 1;
          response.headers.set(
            HttpHeaders.cacheControlHeader,
            'public, max-age=${revisions * 300}',
          );
          response.headers.set('X-Content-Type-Options', 'nosniff');
          response.headers.set(
            HttpHeaders.setCookieHeader,
            'session=private-probe',
          );
          response.write('This body stays outside the report.');
        }
        unawaited(response.close());
      });

      final support = await getApplicationSupportDirectory();
      final artifact = await Directory(
        '${support.path}/ddjfx-validation',
      ).create(recursive: true);
      var androidImageReady = false;
      Future<void> screenshot(String name) async {
        if (Platform.isAndroid && !androidImageReady) {
          await binding.convertFlutterSurfaceToImage();
          await tester.pumpAndSettle();
          androidImageReady = true;
        }
        final bytes = await binding.takeScreenshot(name);
        await File('${artifact.path}/$name.png').writeAsBytes(bytes);
      }

      Future<void> waitFor(Finder finder) async {
        for (var step = 0; step < 100; step++) {
          await tester.pump(const Duration(milliseconds: 100));
          if (finder.evaluate().isNotEmpty) return;
        }
        expect(finder, findsWidgets);
      }

      await tester.pumpWidget(DdjfxApp(repository: repository));
      final skip = find.byKey(const Key('onboarding-skip'));
      await waitFor(skip);
      await tester.ensureVisible(skip);
      await screenshot('onboarding');
      await tester.tap(skip);
      final input = find.byKey(const Key('endpoint-input'));
      final run = find.byKey(const Key('run-check'));
      await waitFor(input);
      await tester.pumpAndSettle();
      await screenshot('check');
      final endpoint =
          'http://127.0.0.1:${server.port}/start?user=private-probe';
      Future<void> check(String address) async {
        await tester.enterText(input, address);
        await tester.tap(run);
        await waitFor(find.text('Check result'));
        await tester.pumpAndSettle();
      }

      await check(endpoint);
      final initial = (await repository.snapshots()).single;
      expect(initial.hops.map((hop) => hop.statusCode), [301, 200]);
      expect(initial.ipv4, contains('127.0.0.1'));
      expect(initial.finalUrl, endsWith('/service'));
      expect(initial.statusCode, 200);
      expect(jsonEncode(initial.toJson()), isNot(contains('private-probe')));
      await tester.pageBack();
      await tester.pumpAndSettle();
      await check(endpoint);
      final compare = find.text('Compare with previous');
      await tester.ensureVisible(compare);
      await tester.tap(compare);
      await waitFor(find.text('Compare'));
      final snapshots = await repository.snapshots();
      final changes = compareSnapshots(snapshots.last, snapshots.first);
      expect(
        changes.any(
          (item) =>
              item.field == 'cache-control' &&
              item.kind == 'changed' &&
              item.before == 'public, max-age=300' &&
              item.after == 'public, max-age=600',
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      await screenshot('compare');
      final export = find.text('Export report');
      await tester.ensureVisible(export);
      await tester.tap(export);
      await tester.pumpAndSettle();
      expect(find.text('Share JSON'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(export);
      await tester.pumpAndSettle();
      expect(find.text('Share PDF'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      final ordered = snapshots.reversed.toList();
      final reports = ReportService();
      final json = await reports.buildJson(ordered, changes);
      final pdf = await reports.buildPdf(
        ordered,
        changes: changes,
        chinese: true,
      );
      expect(utf8.decode(json), contains('max-age=600'));
      expect(utf8.decode(json), isNot(contains('private-probe')));
      expect(ascii.decode(pdf.take(4).toList()), '%PDF');
      await File('${artifact.path}/comparison.json').writeAsBytes(json);
      await File('${artifact.path}/comparison.pdf').writeAsBytes(pdf);
      binding.reportData ??= <String, Object?>{};
      binding.reportData!['comparisonJson'] = base64Encode(json);
      binding.reportData!['comparisonPdf'] = base64Encode(pdf);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        DdjfxApp(
          repository: LocalRepository(databaseName: 'ddjfx-validation-$tag.db'),
        ),
      );
      await waitFor(input);
      expect(skip, findsNothing);
      expect(await repository.snapshots(), hasLength(2));

      if (const bool.fromEnvironment('DDJFX_VERIFY_PUBLIC_HTTPS')) {
        await check('https://example.com/');
        final verified = (await repository.snapshots()).first;
        expect(verified.status, 'completed', reason: verified.error);
        expect(verified.certificates, isNotEmpty);
        expect(verified.certificates.first.issuer, isNotEmpty);
        expect(
          verified.certificates.first.expiresAt.isAfter(DateTime.now()),
          isTrue,
        );
        await screenshot('https-result');
      }

      if (const bool.fromEnvironment('DDJFX_VERIFY_REMINDER')) {
        final service = ReminderService();
        final reminderId = tag % 2000000000;
        final allowed = await service.schedule(
          id: reminderId,
          scheduledAt: DateTime.now().add(const Duration(days: 2)),
          title: 'DDJFX validation reminder',
          body: 'example.com',
        );
        expect(allowed, isTrue);
        await service.cancel(reminderId);
      }
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
