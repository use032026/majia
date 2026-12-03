import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market_example/funding_webview.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

void main() {
  late _TestPlatform platform;

  setUp(() {
    platform = _TestPlatform();
    WebViewPlatform.instance = platform;
  });

  testWidgets(
    'fixture loads inline and consumes only an exact main-frame return',
    (tester) async {
      final current = ValueNotifier(true);
      addTearDown(current.dispose);
      final checkout = Uri.parse(
        'https://funding-fixture.invalid/checkout?state=local-test',
      );
      const expected =
          'https://funding-fixture.invalid/complete?state=local-test';
      final callbacks = <Uri>[];

      await _open(tester, checkout, current, localFixture: true, (uri) {
        callbacks.add(uri);
        return uri.toString() == expected;
      });

      final controller = platform.controller!;
      expect(controller.javascriptMode, JavaScriptMode.disabled);
      expect(controller.html, contains('Content-Security-Policy'));
      expect(controller.html, contains(expected));
      expect(controller.request, isNull);
      expect(
        await platform.navigate(expected, mainFrame: false),
        NavigationDecision.prevent,
      );
      expect(callbacks, isEmpty);
      expect(
        await platform.navigate('https://outside-funding-fixture.invalid/'),
        NavigationDecision.prevent,
      );
      expect(
        await platform.navigate('$expected-invalid'),
        NavigationDecision.prevent,
      );
      expect(find.text('入金确认'), findsOneWidget);
      expect(await platform.navigate(expected), NavigationDecision.prevent);
      expect(await platform.navigate(expected), NavigationDecision.prevent);
      await tester.pumpAndSettle();
      expect(
        callbacks.where((uri) => uri.toString() == expected),
        hasLength(1),
      );
      expect(find.text('打开确认页'), findsOneWidget);
      expect(find.text('入金确认'), findsNothing);
    },
  );

  testWidgets('owner invalidation removes the viewer and blocks callbacks', (
    tester,
  ) async {
    final current = ValueNotifier(true);
    addTearDown(current.dispose);
    final checkout = Uri.parse(
      'https://funding-fixture.invalid/checkout?state=local-test',
    );
    var count = 0;

    await _open(tester, checkout, current, localFixture: true, (_) {
      count++;
      return true;
    });

    current.value = false;
    expect(
      await platform.navigate(
        'https://funding-fixture.invalid/complete?state=local-test',
      ),
      NavigationDecision.prevent,
    );
    await tester.pumpAndSettle();
    expect(count, 0);
    expect(find.text('打开确认页'), findsOneWidget);
    expect(find.text('入金确认'), findsNothing);
  });

  testWidgets(
    'remote viewer is unavailable on Android',
    (tester) async {
      final current = ValueNotifier(true);
      addTearDown(current.dispose);
      await _open(
        tester,
        Uri.https('sandbox.invalid', '/checkout'),
        current,
        (_) => false,
      );

      expect(supportsS86RemoteFundingWebView, isFalse);
      expect(platform.controller, isNull);
      expect(find.text('打开确认页'), findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'iOS remote delegate confines HTTPS navigation to checkout origin',
    (tester) async {
      final current = ValueNotifier(true);
      addTearDown(current.dispose);
      final checkout = Uri.https('sandbox.invalid', '/checkout');
      await _open(
        tester,
        checkout,
        current,
        (_) => false,
        returnAddress: Uri.https('sandbox.invalid', '/complete'),
      );

      final request = platform.controller!.request!;
      expect(request.uri, checkout);
      expect(request.headers, isEmpty);
      expect(
        await platform.navigate('https://sandbox.invalid/next'),
        NavigationDecision.navigate,
      );
      expect(
        await platform.navigate('https://sandbox.invalid/complete?state=wrong'),
        NavigationDecision.prevent,
      );
      expect(
        await platform.navigate('https://sandbox.invalid:444/next'),
        NavigationDecision.prevent,
      );
      expect(
        await platform.navigate('http://sandbox.invalid/next'),
        NavigationDecision.prevent,
      );
      expect(
        await platform.navigate(
          'https://sandbox.invalid@attacker.invalid/next',
        ),
        NavigationDecision.prevent,
      );
      expect(
        await platform.navigate('https://sandbox.invalid.example/next'),
        NavigationDecision.prevent,
      );
      expect(
        await platform.navigate(
          'https://sandbox.invalid/next',
          mainFrame: false,
        ),
        NavigationDecision.prevent,
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
}

Future<void> _open(
  WidgetTester tester,
  Uri checkout,
  ValueNotifier<bool> current,
  bool Function(Uri uri) onNavigation, {
  Uri? returnAddress,
  bool localFixture = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => openS86FundingWebView(
              context,
              checkout: checkout,
              onNavigation: onNavigation,
              validity: current,
              isCurrent: () => current.value,
              returnAddress: returnAddress,
              localFixture: localFixture,
            ),
            child: const Text('打开确认页'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开确认页'));
  await tester.pumpAndSettle();
}

class _TestPlatform extends WebViewPlatform {
  _TestController? controller;
  late _TestDelegate delegate;

  Future<NavigationDecision> navigate(
    String url, {
    bool mainFrame = true,
  }) async => delegate.onNavigation(
    NavigationRequest(url: url, isMainFrame: mainFrame),
  );

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => controller = _TestController(params);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => delegate = _TestDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _TestWidget(params);
}

class _TestController extends PlatformWebViewController {
  _TestController(super.params) : super.implementation();

  JavaScriptMode? javascriptMode;
  String? html;
  LoadRequestParams? request;

  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async =>
      javascriptMode = mode;

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {}

  @override
  Future<void> loadRequest(LoadRequestParams params) async => request = params;

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async =>
      this.html = html;
}

class _TestDelegate extends PlatformNavigationDelegate {
  _TestDelegate(super.params) : super.implementation();

  late NavigationRequestCallback onNavigation;

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback callback,
  ) async => onNavigation = callback;

  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback callback) async {}
}

class _TestWidget extends PlatformWebViewWidget {
  _TestWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
