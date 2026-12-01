import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market/s86_market.dart';
import 'package:s86_market_example/main.dart';

void main() {
  testWidgets(
    'private routes switch accounts and logout without affecting the host',
    (tester) async {
      final api = _FixtureApi();
      final store = _MemoryCredentialStore();
      await tester.pumpWidget(
        MarketExampleApp(
          createAccount: () async => S86AccountController(
            api: api,
            credentials: store,
            preferences: _MemoryAccountPreferences(),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), '宿主备注');

      await tester.tap(find.text('S86 账户'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'fixture@example.test');
      await tester.enterText(fields.at(1), 'fixture-only');
      await tester.ensureVisible(find.text('登录'));
      await tester.tap(find.text('登录'));
      await tester.pumpAndSettle();
      expect(find.text('EURUSD'), findsOneWidget);
      expect(store.session, isNull);

      await tester.tap(find.byTooltip('切换账户'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('测试账户 B · B'));
      await tester.pumpAndSettle();
      expect(find.text('EURUSD'), findsNothing);
      expect(find.text('XAUUSD'), findsOneWidget);

      await tester.tap(find.text('历史订单'));
      await tester.pumpAndSettle();
      expect(find.text('USDJPY'), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('S86 账户'));
      await tester.pumpAndSettle();
      expect(find.text('XAUUSD'), findsOneWidget);
      expect(api.loginCount, 1);

      await tester.tap(find.text('退出登录'));
      await tester.pumpAndSettle();
      expect(api.signedOutAccounts, ['B']);
      expect(find.text('XAUUSD'), findsNothing);
      expect(find.text('登录'), findsOneWidget);
      expect(store.session, isNull);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '宿主备注',
      );
    },
  );
}

const _accountA = 'A';
const _accountB = 'B';

class _FixtureApi implements S86AccountApi {
  int loginCount = 0;
  final signedOutAccounts = <String>[];

  S86Account _account(String id, S86Session session) => S86Account(
    id: id,
    type: 1,
    platform: 'GTS2',
    name: '测试账户 $id',
    isCurrent: session.accountId == id,
  );

  S86Session _session(String id) => S86Session(
    token: 'fixture-$id',
    userId: 'fixture-user',
    accountId: id,
    accountType: 1,
    platform: 'GTS2',
  );

  @override
  Future<S86Session> login(S86Login login) async {
    loginCount++;
    return _session(_accountA);
  }

  @override
  Future<List<S86Account>> listAccounts(S86Session session) async => [
    _account(_accountA, session),
    _account(_accountB, session),
  ];

  @override
  Future<S86Account> currentAccount(S86Session session) async =>
      _account(session.accountId, session);

  @override
  Future<S86Session> switchAccount(
    S86Session session,
    S86Account account,
  ) async => _session(account.id);

  @override
  Future<void> logout(S86Session session) async =>
      signedOutAccounts.add(session.accountId);

  @override
  Future<S86OrderPage> positions(
    S86Session session, {
    required int offset,
    int limit = 20,
  }) async => S86OrderPage(
    orders: [
      S86Order(
        id: session.accountId,
        symbol: session.accountId == _accountA ? 'EURUSD' : 'XAUUSD',
      ),
    ],
    count: 1,
  );

  @override
  Future<S86OrderPage> history(
    S86Session session, {
    required int offset,
    int limit = 20,
  }) async => const S86OrderPage(
    orders: [S86Order(id: 'history', symbol: 'USDJPY')],
    count: 1,
  );

  @override
  void close() {}
}

class _MemoryCredentialStore implements S86CredentialStore {
  S86Session? session;

  @override
  Future<S86Session?> read() async => session;

  @override
  Future<void> write(S86Session session) async => this.session = session;

  @override
  Future<void> clear() async => session = null;
}

class _MemoryAccountPreferences implements S86AccountPreferences {
  bool _remember = false;

  @override
  Future<bool> readRememberSession() async => _remember;

  @override
  Future<void> writeRememberSession(bool value) async => _remember = value;
}
