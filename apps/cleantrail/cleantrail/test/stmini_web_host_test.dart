import 'dart:convert';
import 'dart:io';

import 'package:cleantrail/stmini_web_host.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stmini_flutter/stmini_flutter.dart';

extension on MethodCall {
  Map<Object?, Object?> get webArguments => arguments as Map<Object?, Object?>;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('stmini_flutter/methods');
  const origin = 'https://h5.futureinvest.id';
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late AstfxH5WebHost host;

  setUp(() {
    calls.clear();
    host = AstfxH5WebHost();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'notifyWebSessionChanged' ? 2 : null;
    });
  });

  tearDown(() {
    host.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  Future<Map<String, dynamic>> openWeb(
    String link, {
    String source = origin,
    String? title,
    String? navigationBar,
  }) => host.handleBridge(
    WebBridgeRequest(
      method: 'open',
      origin: source,
      params: {
        'router': '/web',
        'link': link,
        if (title != null) 'title': title,
        if (navigationBar != null) 'isNeedNavigationBar': navigationBar,
      },
    ),
  );

  void expectCustomerPage(String expected) {
    expect(calls.single.method, 'openWeb');
    final child = Uri.parse(calls.single.webArguments['url'] as String);
    expect(child.origin, origin);
    expect(child.path, '/polymer/h5app/');
    expect(child.hasQuery, isFalse);
    final route = Uri.parse(child.fragment);
    expect(route.path, '/webview');
    expect(route.queryParametersAll, {
      'url': [expected],
      '__mini_route_child': ['1'],
    });
  }

  test(
    'opens the Future Invest H5 with exact session and storage origin',
    () async {
      await host.openHome();
      await host.openHome();

      expect(calls.map((call) => call.method), [
        'initialize',
        'openWeb',
        'openWeb',
      ]);
      final context =
          calls.first.webArguments['bridgeContext'] as Map<Object?, Object?>;
      expect(context['packageName'], 'com.futureinvest.mt51');
      expect(context['authStorageKey'], 'futrenapp:auth-storage:v1');
      expect(context['bridgeUserInfoStorage'], {
        'storageKey': 'futrenapp:cache-storage:v1',
        'valueKey': 'user',
        'nestedKey': 'userInfo',
      });
      expect(context['sameOriginFrameScript'], contains(origin));
      expect(context['webSecurity'], {
        'allowInsecureHTTP': false,
        'bridgeOrigins': [origin],
      });
      final loading = context['webLoading'] as Map<Object?, Object?>;
      expect(loading['readyEvent'], 'futrenapp:first-content-ready');
      expect(loading['failureEvent'], 'futrenapp:startup-failed');
      expect(loading['languageStorage'], {
        'valueKey': 'language',
        'manualKey': 'language_user_set',
      });
      expect(calls[1].arguments, {
        'url': '$origin/polymer/h5app/#/',
        'showNavigationBar': false,
      });
    },
  );

  test(
    'keeps the WebKit bridge hidden after frame handler collection',
    () async {
      await host.openHome();
      final context =
          calls.first.webArguments['bridgeContext'] as Map<Object?, Object?>;
      await openWeb('$origin/polymer/common/#/identity');
      try {
        final result = await Process.run('node', [
          '--expose-gc',
          'test/support/webkit_frame.cjs',
          context['sameOriginFrameScript'] as String,
          calls.last.webArguments['url'] as String,
        ]);
        expect(result.exitCode, 0, reason: result.stderr.toString());
      } on ProcessException catch (error) {
        if (error.errorCode != 2) rethrow;
        markTestSkipped(
          'Node.js is required to run the injected WebKit script',
        );
      }
    },
  );

  test('forwards close only while the host is active', () async {
    const close = WebBridgeRequest(method: 'close', params: {}, origin: origin);
    await host.openHome();
    calls.clear();
    expect((await host.handleBridge(close))['code'], '1');
    expect(calls.single.method, 'closeWeb');

    host.dispose();
    calls.clear();
    expect((await host.handleBridge(close))['code'], '0');
    await expectLater(host.openHome(), throwsStateError);
    expect(calls, isEmpty);
  });

  test('keeps login children on the H5 homepage origin', () async {
    const request = WebBridgeRequest(
      method: 'open',
      params: {'router': '/mine/login', 'methodId': 'callback'},
      origin: origin,
    );
    expect((await host.handleBridge(request))['code'], '1');
    expect((await host.handleBridge(request))['code'], '1');
    expect(calls, hasLength(2));

    final url = Uri.parse(calls.first.webArguments['url'] as String);
    expect(url.origin, origin);
    expect(url.path, '/polymer/h5app/');
    final query = Uri.splitQueryString(url.fragment.split('?').last);
    expect(query['__mini_child'], '1');
    expect(query['__mini_route_child'], '1');
    final payload = utf8.decode(
      base64Url.decode(base64Url.normalize(query['__mini_open_route']!)),
    );
    expect(jsonDecode(payload), {'router': '/mine/login', 'isBack': '1'});
  });

  test(
    'wraps direct and rotating IP customer pages on the home origin',
    () async {
      const common = '$origin/polymer/common/';
      const proxyPath = '/h5.futureinvest/polymer/common/';
      for (final entry in const {
        '$common#/alipay': '$common#/alipay',
        'https://192.0.2.8$proxyPath#/identity': '$common#/identity',
        'https://198.51.100.9:443$proxyPath#/alipay': '$common#/alipay',
        '$origin/polymer/common#/bank/': '$common#/bank/',
      }.entries) {
        calls.clear();
        expect((await openWeb(entry.key))['code'], '1', reason: entry.key);
        expectCustomerPage(entry.value);
        expect(calls.single.webArguments['showNavigationBar'], isFalse);
      }
    },
  );

  test(
    'preserves nested URLs, route parameters and native navigation',
    () async {
      const suffix =
          '?theme=dark&lang=zh-Hans#/identity?step=2'
          '&next=https%3A%2F%2Fexample.test%2F%3Fa%3D1%26b%3D2%23finish'
          '&tag=a+b&tag=c%2Bd&__mini_route_child=0';
      final result = await openWeb(
        'https://203.0.113.17/h5.futureinvest/polymer/common/$suffix',
        title: '实名认证',
        navigationBar: 'true',
      );
      expect(result['code'], '1');
      expectCustomerPage('$origin/polymer/common/$suffix');
      expect(calls.single.webArguments['title'], '实名认证');
      expect(calls.single.webArguments['showNavigationBar'], isTrue);
    },
  );

  test('leaves unrelated HTTPS links outside the customer wrapper', () async {
    for (final link in const [
      'https://h5.futureinvest.id.example.test/polymer/common/#/alipay',
      'https://other.example.test/h5.futureinvest/polymer/common/#/identity',
      'https://192.0.2.8:8443/h5.futureinvest/polymer/common/#/bank',
      'https://192.0.2.8/polymer/common/#/alipay',
      'https://192.0.2.999/h5.futureinvest/polymer/common/#/alipay',
      '$origin:8443/polymer/common/#/identity',
      'https://192.0.2.8/h5.futureinvest/polymer/common/other/#/bank',
      '$origin/polymer/common/#/identity/other',
      '$origin/polymer/common/#/other?next=/alipay',
      'https://help.example.test/?url=$origin/polymer/common/#/identity',
    ]) {
      calls.clear();
      expect((await openWeb(link))['code'], '1', reason: link);
      expect(calls.single.arguments, {'url': link, 'showNavigationBar': false});
    }
  });

  test('rejects untrusted callers and unsafe customer links', () async {
    const proxy = 'https://192.0.2.8';
    const page = '/h5.futureinvest/polymer/common/#/alipay';
    expect((await openWeb('$proxy$page', source: proxy))['code'], '0');
    expect((await openWeb('http://192.0.2.8$page'))['code'], '0');
    expect((await openWeb('https://user@192.0.2.8$page'))['code'], '0');
    expect(calls, isEmpty);
  });

  test(
    'only the homepage origin can open a child or signal session changes',
    () async {
      const foreignOrigin = 'https://h5.futureinvest.id.example.test';
      const child = {'router': '/web', 'link': 'https://help.example.test/'};
      for (final request in const [
        WebBridgeRequest(method: 'open', params: child, origin: foreignOrigin),
        WebBridgeRequest(
          method: 'web_notifySessionChanged',
          params: {'reason': 'logout'},
          origin: foreignOrigin,
        ),
        WebBridgeRequest(
          method: 'open',
          params: {'router': '/web', 'link': 'http://help.example.test/'},
          origin: origin,
        ),
        WebBridgeRequest(
          method: 'open',
          params: {'router': '/web', 'link': 'https://user:pass@example.test/'},
          origin: origin,
        ),
      ]) {
        expect((await host.handleBridge(request))['code'], '0');
      }
      expect(calls, isEmpty);

      final result = await host.handleBridge(
        const WebBridgeRequest(method: 'open', params: child, origin: origin),
      );
      expect(result['code'], '1');
      expect(calls.single.webArguments['url'], child['link']);
    },
  );

  test(
    'forwards login and logout without exposing arbitrary reason text',
    () async {
      for (final reason in ['login', 'logout', 'arbitrary page text']) {
        final result = await host.handleBridge(
          WebBridgeRequest(
            method: 'web_notifySessionChanged',
            params: {'reason': reason},
            origin: origin,
          ),
        );
        expect(result['data'], {'notified': 2});
      }

      expect(calls.map((call) => call.webArguments['reason']), [
        'login',
        'logout',
        'sessionChanged',
      ]);
    },
  );
}
