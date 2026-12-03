import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market/s86_market.dart';
import 'package:s86_market_example/funding_fixture.dart';

void main() {
  testWidgets('synthetic passport, deposit return and withdrawal read-back', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1100);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fixture = ExampleFundingFixture();
    final validity = ValueNotifier(true);
    final controller = _createController(fixture, validity);
    addTearDown(validity.dispose);
    addTearDown(controller.dispose);
    final checkout = _FixtureCheckout();

    await tester.pumpWidget(
      MaterialApp(
        home: S86FundingScreen(
          controller: controller,
          fixture: true,
          pickImage: () async => (
            bytes: Uint8List.fromList([1, 2, 3]),
            name: 'synthetic.png',
            mime: 'image/png',
          ),
          afterReturn: fixture.confirmCheckout,
          approveFixture: fixture.approveIdentity,
          settleFixture: fixture.settleWithdrawal,
          openCheckout: checkout.open,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('实名状态 · 待提交'), findsOneWidget);
    await _tap(tester, find.text('入金'));
    expect(find.textContaining('当前账户未获入金权限'), findsOneWidget);
    await _tap(tester, find.text('实名'));
    await _enter(tester, '护照姓名', 'Synthetic Customer');
    await _enter(tester, '护照号码', 'SAMPLE860006');
    await _tap(tester, find.text('选择护照照片'));
    await _tap(tester, find.text('选择证件有效期'));
    await _tap(tester, find.text('OK'));
    await _tap(tester, find.text('继续实名'));
    await _tap(tester, find.text('提交审核'));
    expect(find.text('实名 · 审核中'), findsOneWidget);
    expect(find.text('实名状态 · 审核中'), findsOneWidget);
    await _tap(tester, find.text('模拟审核通过'));
    expect(find.text('实名 · 已确认完成'), findsOneWidget);
    expect(find.text('实名状态 · 已通过'), findsOneWidget);
    expect(controller.pending, isNull);

    await _tap(tester, find.text('入金'));
    await _choose(tester, '模拟美元收银台 · USD');
    await _enter(tester, '支付金额', '25');
    await _tap(tester, find.text('查看报价'));
    expect(find.text('支付 25 USD，预计到账 25.00 USD'), findsOneWidget);
    await _tap(tester, find.text('确认入金'));
    await _tap(tester, find.text('提交'));

    final deposit = controller.pending!;
    expect(deposit.operation, S86FundingOperation.deposit);
    expect(find.text('本地确认页'), findsOneWidget);
    await _tap(tester, find.text('返回错误地址'));
    await _tap(tester, find.text('返回错误状态'));
    expect(checkout.accepted, 0);
    expect(find.text('本地确认页'), findsOneWidget);
    await _tap(tester, find.text('完成本地支付'));
    expect(checkout.accepted, 1);
    expect(checkout.returnAgain(), isFalse);
    expect(find.text('入金 · 已确认完成'), findsOneWidget);
    expect(controller.pending, isNull);

    await _tap(tester, find.text('出金'));
    await _choose(tester, '已绑定银行卡 · 0007 · USD');
    await _enter(tester, '收款金额', '70');
    await _tap(tester, find.text('查看报价'));
    expect(find.text('预计扣减 70.00 USD，收款 70 USD'), findsOneWidget);
    await _choose(tester, '已绑定银行卡 · 0006 · CNY');
    expect(find.text('确认出金'), findsNothing);
    await _enter(tester, '收款金额', '70');
    await _tap(tester, find.text('查看报价'));
    expect(find.text('预计扣减 10.00 USD，收款 70 CNY'), findsOneWidget);
    await _tap(tester, find.text('确认出金'));
    await _tap(tester, find.text('提交'));

    final withdrawal = controller.pending!;
    expect(withdrawal.operation, S86FundingOperation.withdrawal);
    expect(withdrawal.reference, isNot(deposit.reference));
    await _tap(tester, find.text('查询结果'));
    expect(find.text('出金 · 已受理，等待确认'), findsOneWidget);
    await _tap(tester, find.text('模拟出金到账'));
    expect(find.text('出金 · 已确认完成'), findsOneWidget);
    expect(controller.pending, isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('revocation removes the owned calendar and funding route', (
    tester,
  ) async {
    final fixture = ExampleFundingFixture();
    final validity = ValueNotifier(true);
    final controller = _createController(fixture, validity);
    final navigator = GlobalKey<NavigatorState>();
    addTearDown(validity.dispose);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: Scaffold(
          body: TextButton(
            onPressed: () => navigator.currentState!.push<void>(
              MaterialPageRoute(
                builder: (_) => S86FundingScreen(
                  controller: controller,
                  fixture: true,
                  pickImage: () async => null,
                  openCheckout: (_, _, _) async {},
                ),
              ),
            ),
            child: const Text('打开演练'),
          ),
        ),
      ),
    );
    await _tap(tester, find.text('打开演练'));
    await _tap(tester, find.text('选择证件有效期'));
    expect(find.byType(DatePickerDialog), findsOneWidget);

    final unrelated = MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('其他页面')),
    );
    navigator.currentState!.push(unrelated);
    await tester.pumpAndSettle();
    validity.value = false;
    await tester.pumpAndSettle();

    expect(find.text('其他页面'), findsOneWidget);
    expect(find.byType(DatePickerDialog, skipOffstage: false), findsNothing);
    expect(find.byType(S86FundingScreen, skipOffstage: false), findsNothing);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('打开演练'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}

S86FundingController _createController(
  ExampleFundingFixture fixture,
  ValueNotifier<bool> validity,
) => S86FundingController(
  api: S86FundingApi(fixture),
  session: ExampleFundingFixture.session,
  accountCurrency: 'USD',
  journal: _MemoryJournal(),
  checkoutPolicy: S86FundingCheckoutPolicy(
    checkoutOrigin: Uri.https(ExampleFundingFixture.checkoutHost),
    returnAddress: Uri.https(ExampleFundingFixture.checkoutHost, '/complete'),
  ),
  validity: validity,
  isCurrent: () => validity.value,
  onExpired: () => fail('The fixture session unexpectedly expired.'),
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, String label) async {
  await _tap(tester, find.byType(DropdownButtonFormField<String>));
  await _tap(tester, find.text(label).last);
}

Future<void> _enter(WidgetTester tester, String label, String text) async {
  final field = find.byWidgetPredicate(
    (widget) => widget is TextField && widget.decoration?.labelText == label,
  );
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  await tester.pumpAndSettle();
}

final class _FixtureCheckout {
  int accepted = 0;
  late Uri _callback;
  late bool Function(Uri) _acceptReturn;

  bool returnAgain() => _acceptReturn(_callback);

  Future<void> open(
    BuildContext context,
    Uri checkout,
    bool Function(Uri) acceptReturn,
  ) async {
    _callback = ExampleFundingFixture.checkoutReturn(checkout)!;
    _acceptReturn = acceptReturn;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('本地确认页')),
          body: Column(
            children: [
              TextButton(
                onPressed: () => acceptReturn(
                  _callback.replace(host: 'wrong-checkout.invalid'),
                ),
                child: const Text('返回错误地址'),
              ),
              TextButton(
                onPressed: () => acceptReturn(
                  _callback.replace(queryParameters: {'state': 'wrong'}),
                ),
                child: const Text('返回错误状态'),
              ),
              TextButton(
                onPressed: () {
                  if (acceptReturn(_callback)) {
                    accepted++;
                    Navigator.of(context).pop();
                  }
                },
                child: const Text('完成本地支付'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _MemoryJournal implements S86FundingJournal {
  S86FundingPending? _pending;

  @override
  Future<S86FundingPending?> read() async => _pending;

  @override
  Future<bool> reserve(S86FundingPending pending) async {
    if (_pending != null) return false;
    _pending = pending;
    return true;
  }

  @override
  Future<void> attachReference(String reference) async {
    _pending = S86FundingPending(_pending!.operation, reference: reference);
  }

  @override
  Future<void> clear() async => _pending = null;
}
