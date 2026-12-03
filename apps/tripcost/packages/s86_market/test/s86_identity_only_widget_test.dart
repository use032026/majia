import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:s86_market/s86_market.dart';

const _origin = 'https://identity.example.test';
const _user = '/violet/api/user';
const _upload = '/cape/v1/upload/';
const _uploadId = '${_upload}fixture-picture';
const _submit = '$_user/submit/identity_document';
const _readRoutes = [
  ('GET', '$_user/info'),
  ('GET', '$_user/get/identity_document/list'),
  ('GET', '$_user/identity_document/types'),
];
const _session = S86Session(
  token: 'fixture-identity-session',
  userId: 'fixture-identity-user',
  accountId: '860006',
  accountType: 0,
  platform: 'GTS2',
);
const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jLn8AAAAASUVORK5CYII=';

void main() {
  testWidgets('passport selection and cancel stay local until consent', (
    tester,
  ) async {
    final server = _IdentityServer();
    final original = base64Decode(_png);
    final photo = Uint8List.fromList(original);
    var pickerCalls = 0;
    final state = await _open(
      tester,
      server,
      () async => ++pickerCalls == 1 ? null : _image(photo),
    );

    expect(find.text('实名认证'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text('入金'), findsNothing);
    expect(find.text('出金'), findsNothing);
    expect(server.routes, _readRoutes);

    await state.controller.loadMethods(S86FundingOperation.deposit);
    await state.controller.requestQuote(
      S86FundingOperation.withdrawal,
      'fixture-bank',
      '10',
    );
    await tester.pumpAndSettle();
    expect(server.routes, _readRoutes);
    expect(state.controller.quote, isNull);

    await _tap(tester, '选择护照照片');
    expect(find.text('选择护照照片'), findsOneWidget);
    expect(server.routes, _readRoutes);
    await _tap(tester, '选择护照照片');
    expect(find.text('已选择照片，点击更换'), findsOneWidget);
    expect(server.routes, _readRoutes);

    await _enter(tester, '护照姓名', 'Fixture Customer');
    await _enter(tester, '护照号码', 'fixture860006');
    await _tap(tester, '选择证件有效期');
    await _tap(tester, 'OK');
    await _tap(tester, '继续实名');
    expect(find.text('确认提交实名资料'), findsOneWidget);
    expect(find.textContaining('S86 服务'), findsOneWidget);
    await _tap(tester, '取消');
    expect(find.text('确认提交实名资料'), findsNothing);
    expect(find.text('已选择照片，点击更换'), findsOneWidget);
    expect(server.routes, _readRoutes);
    expect(state.journal.pending, isNull);

    await _tap(tester, '继续实名');
    expect(server.routes, _readRoutes);
    await _tap(tester, '提交审核');
    expect(server.writes.map((request) => request.url.path), [
      _upload,
      _uploadId,
      _submit,
    ]);
    expect(
      server.routes.map((route) => route.$2),
      everyElement(
        isIn([
          ..._readRoutes.map((route) => route.$2),
          _upload,
          _uploadId,
          _submit,
        ]),
      ),
    );
    final [create, chunk, submit] = server.writes;
    expect(create.headers['upload-length'], '${original.length}');
    expect(chunk.headers['x-http-method-override'], 'PATCH');
    expect(chunk.headers['upload-offset'], '0');
    expect(chunk.bodyBytes, original);
    expect(jsonDecode(submit.body), {
      'name': 'Fixture Customer',
      'type': 'PASSPORT',
      'id_number': 'FIXTURE860006',
      'front_picture': '$_origin$_uploadId',
      'back_picture': '',
      'valid_date': isA<int>(),
      'valid_long_term': false,
    });
    expect(photo, everyElement(0));
    expect(find.text('实名状态 · 审核中'), findsOneWidget);
    expect(state.controller.pending?.operation, S86FundingOperation.identity);
    expect(find.text('模拟审核通过'), findsNothing);
    expect(find.text('继续支付'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('revocation discards bytes from a picker that returns late', (
    tester,
  ) async {
    final server = _IdentityServer();
    final selected = Completer<S86FundingImage?>();
    final photo = base64Decode(_png);
    final state = await _open(tester, server, () => selected.future);

    await _tap(tester, '选择护照照片');
    expect(server.routes, _readRoutes);
    state.current.value = false;
    await tester.pumpAndSettle();
    expect(find.text('认证入口'), findsOneWidget);
    expect(find.text('实名认证'), findsNothing);

    selected.complete(_image(photo));
    await tester.pumpAndSettle();
    expect(photo, everyElement(0));
    expect(server.routes, _readRoutes);
    expect(state.journal.pending, isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}

S86FundingImage _image(Uint8List bytes) =>
    (bytes: bytes, name: 'fixture.png', mime: 'image/png');

Future<
  ({
    S86FundingController controller,
    ValueNotifier<bool> current,
    _MemoryJournal journal,
  })
>
_open(
  WidgetTester tester,
  _IdentityServer server,
  S86FundingImagePicker pickImage,
) async {
  final current = ValueNotifier(true);
  final journal = _MemoryJournal();
  final client = MockClient(server.respond);
  final request = S86RestFundingRequest(
    baseUri: Uri.parse(_origin),
    packageName: 'fixture.s86.identity',
    deviceId: 'fixture-install',
    client: client,
  );
  final controller = S86FundingController.identityOnly(
    api: S86FundingApi(request),
    session: _session,
    journal: journal,
    validity: current,
    isCurrent: () => current.value,
    onExpired: () => fail('The fixture session unexpectedly expired.'),
  );
  addTearDown(client.close);
  addTearDown(request.close);
  addTearDown(current.dispose);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => S86FundingScreen.identityOnly(
                  controller: controller,
                  pickImage: pickImage,
                ),
              ),
            ),
            child: const Text('认证入口'),
          ),
        ),
      ),
    ),
  );
  await _tap(tester, '认证入口');
  return (controller: controller, current: current, journal: journal);
}

Future<void> _tap(WidgetTester tester, String text) async {
  final finder = find.text(text);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String label, String value) async {
  final field = find.byWidgetPredicate(
    (widget) => widget is TextField && widget.decoration?.labelText == label,
  );
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pumpAndSettle();
}

final class _IdentityServer {
  final routes = <(String, String)>[];
  final writes = <http.Request>[];
  bool _submitted = false;

  Future<http.Response> respond(http.Request request) async {
    expect(request.url.origin, _origin);
    expect(request.headers['authorization'], _session.token);
    expect(request.followRedirects, isFalse);
    final route = (request.method, request.url.path);
    routes.add(route);
    if (request.method != 'GET') writes.add(request);
    switch (route) {
      case ('GET', '$_user/info'):
        return _ok({
          'user_id': _session.userId,
          'identity_status': _submitted ? 1 : 0,
        });
      case ('GET', '$_user/get/identity_document/list'):
        return _ok({
          'identity_documents': [
            if (_submitted) {'id': 'fixture-passport', 'status': 0},
          ],
        });
      case ('GET', '$_user/identity_document/types'):
        return _ok({
          'document_types': ['PASSPORT'],
        });
      case ('POST', _upload):
        return http.Response('', 201, headers: {'location': 'fixture-picture'});
      case ('POST', _uploadId):
        return http.Response(
          '',
          204,
          headers: {'upload-offset': '${request.bodyBytes.length}'},
        );
      case ('POST', _submit):
        _submitted = true;
        return _ok({'id': 'fixture-passport'});
      default:
        return http.Response('Unexpected identity route', 400);
    }
  }

  static http.Response _ok(Object data) =>
      http.Response(jsonEncode({'code': 0, 'data': data}), 200);
}

final class _MemoryJournal implements S86FundingJournal {
  S86FundingPending? pending;

  @override
  Future<S86FundingPending?> read() async => pending;

  @override
  Future<bool> reserve(S86FundingPending value) async {
    if (pending != null) return false;
    pending = value;
    return true;
  }

  @override
  Future<void> attachReference(String reference) async {
    pending = S86FundingPending(pending!.operation, reference: reference);
  }

  @override
  Future<void> clear() async {
    pending = null;
  }
}
