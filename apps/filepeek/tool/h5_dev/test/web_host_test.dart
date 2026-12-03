import 'dart:convert';

import 'package:filerecheck/h5_dev/web_host.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stmini_flutter/stmini_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('stmini_flutter/methods');
  const origin = 'https://h5.futureinvest.id';
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late FyltoH5WebHost host;

  setUp(() {
    calls.clear();
    host = FyltoH5WebHost();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'notifyWebSessionChanged' ? 2 : null;
    });
  });

  tearDown(() {
    host.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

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
      final context = calls.first.arguments['bridgeContext'] as Map;
      expect(context['packageName'], 'com.futureinvest.mt51');
      expect(context['webSecurity'], {
        'allowInsecureHTTP': false,
        'bridgeOrigins': [origin],
      });
      expect(context['webLoading'], {
        'readyEvent': 'futrenapp:startup-complete',
        'failureEvent': 'futrenapp:startup-failed',
      });
      expect(calls[1].arguments, {
        'url': '$origin/polymer/h5app/#/',
        'showNavigationBar': false,
      });
    },
  );

  test('keeps login children on the H5 homepage origin', () async {
    const request = WebBridgeRequest(
      method: 'open',
      params: {'router': '/mine/login', 'methodId': 'callback'},
      origin: origin,
    );
    expect((await host.handleBridge(request))['code'], '1');
    expect((await host.handleBridge(request))['code'], '1');
    expect(calls, hasLength(2));

    final url = Uri.parse(calls.first.arguments['url'] as String);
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
      expect(calls.single.arguments['url'], child['link']);
    },
  );

  test(
    'preserves logout semantics without forwarding arbitrary reason text',
    () async {
      for (final reason in ['logout', 'arbitrary page text']) {
        final result = await host.handleBridge(
          WebBridgeRequest(
            method: 'web_notifySessionChanged',
            params: {'reason': reason},
            origin: origin,
          ),
        );
        expect(result['data'], {'notified': 2});
      }

      expect(calls.map((call) => call.arguments['reason']), [
        'logout',
        'sessionChanged',
      ]);
    },
  );
}
