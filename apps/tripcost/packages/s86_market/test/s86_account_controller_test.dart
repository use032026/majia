import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market/src/account/s86_account_controller.dart';
import 'package:s86_market/src/account/s86_account_data.dart';

const _login = S86Login(
  kind: S86LoginKind.email,
  identifier: 'fixture@example.test',
  password: 'fixture-only',
);
const _firstSession = S86Session(
  token: 'fixture-first-token',
  userId: 'fixture-user',
  accountId: 'account-a',
  accountType: 0,
  platform: 'GTS2',
);
const _secondSession = S86Session(
  token: 'fixture-second-token',
  userId: 'fixture-user',
  accountId: 'account-b',
  accountType: 1,
  platform: 'GTS2',
);
const _first = S86Account(id: 'account-a', type: 0, platform: 'GTS2');
const _firstCurrent = S86Account(
  id: 'account-a',
  type: 0,
  platform: 'GTS2',
  isCurrent: true,
);
const _second = S86Account(id: 'account-b', type: 1, platform: 'GTS2');
const _secondCurrent = S86Account(
  id: 'account-b',
  type: 1,
  platform: 'GTS2',
  isCurrent: true,
);
const _oldOrder = S86Order(id: 'old-account-order', symbol: 'XAUUSD');

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  late _FakeApi api;
  late _FakeCredentials credentials;
  late _FakePreferences preferences;
  late S86AccountController controller;

  setUp(() {
    api = _FakeApi();
    credentials = _FakeCredentials();
    preferences = _FakePreferences();
    controller = S86AccountController(
      api: api,
      credentials: credentials,
      preferences: preferences,
    );
  });

  tearDown(() => controller.dispose());

  test('opt-out clears any stored credential without reading it', () async {
    credentials.stored = _firstSession;
    await controller.initialize();
    expect(credentials.reads, 0);
    expect(credentials.clears, 1);
    expect(credentials.stored, isNull);
    expect(api.currentReads, isEmpty);
    expect(controller.session, isNull);
    expect(controller.busy, isFalse);
  });

  test(
    'remembered sessions restore only after server identity confirmation',
    () async {
      preferences.remember = true;
      credentials.stored = _firstSession;
      final accounts = Completer<List<S86Account>>();
      api.accountList = (_) => accounts.future;
      controller.setActive(false);

      final restoring = controller.initialize();
      await _settle();
      expect(api.currentReads, [_firstSession]);
      expect(controller.session, isNull);
      expect(controller.busy, isTrue);
      expect(api.positionReads, isEmpty);
      accounts.complete([_firstCurrent, _second]);
      await restoring;
      expect(controller.session, _firstSession);
      expect(controller.accounts, [_firstCurrent, _second]);
      expect(api.positionReads, isEmpty);

      controller.setActive(true);
      await _settle();
      await controller.initialize();
      expect(credentials.reads, 1);
      expect(api.positionReads, [(_firstSession, 0)]);
      expect(api.historyReads, [(_firstSession, 0)]);
    },
  );

  test(
    'ambiguous current account discards secure restore before reads',
    () async {
      preferences.remember = true;
      credentials.stored = _firstSession;
      api.accountList = (_) async => [_firstCurrent, _secondCurrent];
      await controller.initialize();
      expect(controller.session, isNull);
      expect(controller.error, contains('账户身份无法确认'));
      expect(credentials.stored, isNull);
      expect(api.positionReads, isEmpty);
      expect(api.historyReads, isEmpty);
    },
  );

  test(
    'switch invalidates old data and old account expiry responses',
    () async {
      await controller.signIn(_login, rememberSession: true);
      expect(controller.positions.single.id, 'account-a-position');
      expect(controller.history.single.id, 'account-a-history');
      final oldPositions = Completer<S86OrderPage>();
      final oldHistory = Completer<S86OrderPage>();
      api.openOrders = (session, _) => session == _firstSession
          ? oldPositions.future
          : Future.value(_page(session, 'position'));
      api.closedOrders = (session, _) => session == _firstSession
          ? oldHistory.future
          : Future.value(_page(session, 'history'));

      final previousRefresh = controller.refresh();
      final switched = controller.switchAccount(_second);
      expect(controller.positions, isEmpty);
      expect(controller.history, isEmpty);
      await switched;
      expect(api.switches, [(_firstSession, _second)]);
      expect(controller.session, _secondSession);
      expect(credentials.stored, _secondSession);
      oldPositions.complete(const S86OrderPage(orders: [_oldOrder], count: 1));
      oldHistory.completeError(const S86SessionExpired());
      await previousRefresh;
      expect(controller.session, _secondSession);
      expect(controller.positions.single.id, 'account-b-position');
      expect(controller.history.single.id, 'account-b-history');
      expect(controller.error, isNull);
    },
  );

  test('expiry resets current account and blocks late order data', () async {
    await controller.signIn(_login, rememberSession: true);
    final lateHistory = Completer<S86OrderPage>();
    api.openOrders = (_, _) async => throw const S86SessionExpired();
    api.closedOrders = (_, _) => lateHistory.future;

    final refresh = controller.refresh();
    await _settle();
    expect(controller.session, isNull);
    expect(controller.accounts, isEmpty);
    expect(controller.error, contains('会话已过期'));
    expect(credentials.stored, isNull);
    lateHistory.complete(const S86OrderPage(orders: [_oldOrder], count: 1));
    await refresh;
    expect(controller.positions, isEmpty);
    expect(controller.history, isEmpty);
    expect(controller.historyLoading, isFalse);
  });

  test(
    'logout hides data immediately even when remote revocation fails',
    () async {
      await controller.signIn(_login, rememberSession: true);
      final revoke = Completer<void>();
      api.revoke = (_) => revoke.future;

      final logout = controller.signOut();
      expect(controller.session, isNull);
      expect(controller.positions, isEmpty);
      expect(controller.history, isEmpty);
      await _settle();
      expect(credentials.stored, isNull);
      expect(api.logouts, [_firstSession]);
      revoke.completeError(StateError('fixture backend unavailable'));
      await logout;
      expect(controller.error, contains('服务端退出未确认'));
      expect(controller.busy, isFalse);
    },
  );

  test(
    'logout clears a credential whose in-flight write finishes late',
    () async {
      final write = Completer<void>();
      credentials.writer = (_) => write.future;

      final login = controller.signIn(_login, rememberSession: true);
      await _settle();
      expect(credentials.writes, [_firstSession]);
      expect(preferences.remember, isFalse);
      final logout = controller.signOut();
      expect(controller.session, isNull);
      write.complete();
      await Future.wait([login, logout]);
      expect(credentials.stored, isNull);
      expect(credentials.clears, 1);
      expect(preferences.remember, isFalse);
      expect(controller.session, isNull);
      expect(api.positionReads, isEmpty);
    },
  );

  test(
    'unremembered session survives route reopen and pages independently',
    () async {
      credentials.stored = _secondSession;
      preferences.remember = true;
      api.openOrders = (_, offset) async => S86OrderPage(
        orders: [S86Order(id: 'position-$offset', symbol: 'EURUSD')],
        count: 2,
      );
      api.closedOrders = (_, _) async =>
          throw const S86AccountException('历史读取超时');

      await controller.signIn(_login, rememberSession: false);
      expect(preferences.remember, isFalse);
      expect(credentials.stored, isNull);
      expect(controller.hasMorePositions, isTrue);
      expect(controller.historyError, '历史读取超时');
      await controller.loadMorePositions();
      expect(controller.positions.map((order) => order.id), [
        'position-0',
        'position-1',
      ]);
      expect(controller.hasMorePositions, isFalse);
      expect(api.positionReads, [(_firstSession, 0), (_firstSession, 1)]);

      controller.setActive(false);
      await controller.initialize();
      controller.setActive(true);
      await _settle();
      expect(controller.session, _firstSession);
      expect(api.currentReads, [_firstSession]);
      expect(api.positionReads.last, (_firstSession, 0));
    },
  );
}

S86OrderPage _page(S86Session session, String kind) => S86OrderPage(
  orders: [S86Order(id: '${session.accountId}-$kind', symbol: 'EURUSD')],
  count: 1,
);

typedef _Orders = Future<S86OrderPage> Function(S86Session session, int offset);

final class _FakeApi implements S86AccountApi {
  final currentReads = <S86Session>[];
  final switches = <(S86Session, S86Account)>[];
  final logouts = <S86Session>[];
  final positionReads = <(S86Session, int)>[];
  final historyReads = <(S86Session, int)>[];

  Future<List<S86Account>> Function(S86Session) accountList = (session) async =>
      session == _firstSession
      ? [_firstCurrent, _second]
      : [_first, _secondCurrent];
  _Orders openOrders = (session, _) async => _page(session, 'position');
  _Orders closedOrders = (session, _) async => _page(session, 'history');
  Future<void> Function(S86Session) revoke = (_) async {};

  @override
  Future<S86Session> login(S86Login login) async => _firstSession;

  @override
  Future<List<S86Account>> listAccounts(S86Session session) =>
      accountList(session);

  @override
  Future<S86Account> currentAccount(S86Session session) async {
    currentReads.add(session);
    return session == _firstSession ? _firstCurrent : _secondCurrent;
  }

  @override
  Future<S86Session> switchAccount(
    S86Session session,
    S86Account account,
  ) async {
    switches.add((session, account));
    return _secondSession;
  }

  @override
  Future<void> logout(S86Session session) {
    logouts.add(session);
    return revoke(session);
  }

  @override
  Future<S86OrderPage> positions(
    S86Session session, {
    required int offset,
    int limit = 20,
  }) {
    positionReads.add((session, offset));
    return openOrders(session, offset);
  }

  @override
  Future<S86OrderPage> history(
    S86Session session, {
    required int offset,
    int limit = 20,
  }) {
    historyReads.add((session, offset));
    return closedOrders(session, offset);
  }

  @override
  void close() {}
}

final class _FakeCredentials implements S86CredentialStore {
  S86Session? stored;
  int reads = 0;
  int clears = 0;
  final writes = <S86Session>[];
  Future<void> Function(S86Session) writer = (_) async {};

  @override
  Future<S86Session?> read() async {
    reads++;
    return stored;
  }

  @override
  Future<void> write(S86Session session) async {
    writes.add(session);
    await writer(session);
    stored = session;
  }

  @override
  Future<void> clear() async {
    clears++;
    stored = null;
  }
}

final class _FakePreferences implements S86AccountPreferences {
  bool remember = false;

  @override
  Future<bool> readRememberSession() async => remember;

  @override
  Future<void> writeRememberSession(bool value) async => remember = value;
}
