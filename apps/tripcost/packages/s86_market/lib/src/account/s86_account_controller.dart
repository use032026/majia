import 'dart:async';

import 'package:flutter/foundation.dart';

import 's86_account_data.dart';

final class S86AccountController extends ChangeNotifier {
  S86AccountController({
    required S86AccountApi api,
    required S86CredentialStore credentials,
    required S86AccountPreferences preferences,
  }) : _api = api,
       _credentials = credentials,
       _preferences = preferences;

  final S86AccountApi _api;
  final S86CredentialStore _credentials;
  final S86AccountPreferences _preferences;
  final _positions = _OrderState();
  final _history = _OrderState();
  Future<void> _storageTail = Future<void>.value();

  S86Session? _session;
  List<S86Account> _accounts = const [];
  bool _rememberSession = false;
  bool _busy = false;
  bool _initialized = false;
  bool _active = true;
  bool _disposed = false;
  String? _error;
  int _generation = 0;

  S86Session? get session => _session;
  List<S86Account> get accounts => _accounts;
  bool get rememberSession => _rememberSession;
  bool get busy => _busy;
  String? get error => _error;

  /// A verified session lease is invalidated before any account transition.
  ({
    S86Session session,
    bool Function() isCurrent,
    Future<void> Function() expire,
  })?
  leaseVerifiedSession() {
    final session = _session;
    if (_disposed || _busy || session == null) return null;
    final generation = _generation;
    return (
      session: session,
      isCurrent: () => _owns(generation) && identical(_session, session),
      expire: () => _forget(generation, '会话已过期，请重新登录。'),
    );
  }

  List<S86Order> get positions => _positions.orders;
  List<S86Order> get history => _history.orders;
  bool get positionsLoading => _positions.loading;
  bool get historyLoading => _history.loading;
  String? get positionsError => _positions.error;
  String? get historyError => _history.error;
  bool get hasMorePositions => _positions.hasMore;
  bool get hasMoreHistory => _history.hasMore;

  Future<void> initialize() async {
    if (_disposed || _busy || _initialized || _session != null) return;
    _initialized = true;
    final generation = _beginSessionChange();
    try {
      final remembered = await _preferences.readRememberSession();
      if (!_owns(generation)) return;
      _rememberSession = remembered;
      if (!remembered) {
        await _serializeStorage(_clearCredentials);
        return;
      }
      final saved = await _credentials.read();
      if (!_owns(generation) || saved == null) return;
      final accounts = await _verify(saved, generation);
      if (accounts == null) return;
      _session = saved;
      _accounts = accounts;
    } on S86SessionExpired {
      await _forget(generation, '会话已过期，请重新登录。');
    } on _AccountIdentityMismatch {
      await _forget(generation, '已保存的账户身份无法确认，请重新登录。');
    } catch (failure) {
      if (_owns(generation)) {
        _error = _message(failure, '暂时无法恢复会话，请重试登录。');
      }
    } finally {
      _finishSessionChange(generation);
    }
    if (_owns(generation)) await refresh();
  }

  Future<void> signIn(S86Login login, {required bool rememberSession}) async {
    if (_disposed || _busy || _session != null) return;
    _initialized = true;
    final generation = _beginSessionChange();
    try {
      final next = await _api.login(login);
      if (!_owns(generation)) return;
      final accounts = await _verify(next, generation);
      if (accounts == null) return;
      try {
        await _save(
          next,
          generation,
          remember: rememberSession,
          changePreference: true,
        );
      } catch (_) {
        await _forget(generation, '无法保存登录设置，请重试。');
        return;
      }
      if (!_owns(generation)) return;
      _session = next;
      _accounts = accounts;
      _rememberSession = rememberSession;
    } on S86SessionExpired {
      await _forget(generation, '会话已过期，请重新登录。');
    } on _AccountIdentityMismatch {
      await _forget(generation, '登录返回的账户身份无法确认。');
    } catch (failure) {
      if (_owns(generation)) _error = _message(failure, '登录失败，请重试。');
    } finally {
      _finishSessionChange(generation);
    }
    if (_owns(generation)) await refresh();
  }

  Future<void> switchAccount(S86Account selected) async {
    final current = _session;
    if (_disposed || _busy || current == null || current.matches(selected)) {
      return;
    }
    final candidates = _accounts.where(
      (account) =>
          account.id == selected.id &&
          account.type == selected.type &&
          account.platform.toUpperCase() == selected.platform.toUpperCase(),
    );
    if (candidates.length != 1) return;
    final target = candidates.single;
    final generation = _beginSessionChange();
    try {
      final next = await _api.switchAccount(current, target);
      if (!_owns(generation)) return;
      if (next.userId != current.userId || !next.matches(target)) {
        throw const _AccountIdentityMismatch();
      }
      final accounts = await _verify(next, generation);
      if (accounts == null) return;
      await _save(next, generation, remember: _rememberSession);
      if (!_owns(generation)) return;
      _session = next;
      _accounts = accounts;
    } on S86SessionExpired {
      await _forget(generation, '会话已过期，请重新登录。');
    } catch (_) {
      // The server may have changed accounts before the request failed.
      await _forget(generation, '切换后的账户身份无法确认，请重新登录。');
    } finally {
      _finishSessionChange(generation);
    }
    if (_owns(generation)) await refresh();
  }

  Future<void> signOut() async {
    if (_disposed) return;
    _initialized = true;
    final previous = _session;
    final generation = _beginSessionChange(clearIdentity: true);
    try {
      await _serializeStorage(_clearCredentials);
    } catch (_) {
      if (_owns(generation)) {
        _rememberSession = false;
        _error = '已退出当前页面，但设备会话清理未确认。';
      }
    }
    try {
      if (previous != null && !_disposed) await _api.logout(previous);
    } on S86SessionExpired {
      // An expired session needs no further server cleanup.
    } catch (_) {
      if (_owns(generation)) _error ??= '已退出当前设备，服务端退出未确认。';
    } finally {
      _finishSessionChange(generation);
    }
  }

  Future<List<S86Account>?> _verify(S86Session session, int generation) async {
    if (session.token.trim().isEmpty ||
        session.userId.trim().isEmpty ||
        session.userId.trim().toLowerCase() == 'anonymous' ||
        session.accountId.trim().isEmpty) {
      throw const _AccountIdentityMismatch();
    }
    final current = await _api.currentAccount(session);
    if (!_owns(generation)) return null;
    if (!current.isCurrent || !session.matches(current)) {
      throw const _AccountIdentityMismatch();
    }
    final accounts = await _api.listAccounts(session);
    if (!_owns(generation)) return null;
    final selected = accounts.where((account) => account.isCurrent);
    if (selected.length != 1 || !session.matches(selected.single)) {
      throw const _AccountIdentityMismatch();
    }
    return List.unmodifiable(accounts);
  }

  Future<void> _save(
    S86Session session,
    int generation, {
    required bool remember,
    bool changePreference = false,
  }) => _serializeStorage(() async {
    if (!_owns(generation)) return;
    if (remember) {
      await _credentials.write(session);
      if (changePreference && _owns(generation)) {
        await _preferences.writeRememberSession(true);
      }
    } else {
      if (changePreference) await _preferences.writeRememberSession(false);
      if (!_owns(generation)) return;
      await _credentials.clear();
    }
  });

  Future<void> _clearCredentials() async {
    try {
      await _credentials.clear();
    } catch (_) {
      // Disable automatic restore if secure deletion is temporarily unavailable.
      try {
        await _preferences.writeRememberSession(false);
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> _serializeStorage(Future<void> Function() action) {
    final next = _storageTail.then((_) => action());
    _storageTail = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return next;
  }

  Future<void> _forget(int owner, String message) async {
    if (!_owns(owner)) return;
    final generation = _beginSessionChange(clearIdentity: true, error: message);
    try {
      await _serializeStorage(_clearCredentials);
    } catch (_) {
      if (_owns(generation)) {
        _rememberSession = false;
        _error = '$message 设备会话清理未确认。';
      }
    } finally {
      _finishSessionChange(generation);
    }
  }

  void setActive(bool active) {
    if (_disposed || _active == active) return;
    _active = active;
    if (active) {
      unawaited(refresh());
    } else {
      _positions.invalidate();
      _history.invalidate();
      notifyListeners();
    }
  }

  Future<void> refresh() async {
    await Future.wait([
      _loadOrders(_positions, _api.positions, more: false),
      _loadOrders(_history, _api.history, more: false),
    ]);
  }

  Future<void> loadMorePositions() =>
      _loadOrders(_positions, _api.positions, more: true);

  Future<void> loadMoreHistory() =>
      _loadOrders(_history, _api.history, more: true);

  Future<void> _loadOrders(
    _OrderState state,
    Future<S86OrderPage> Function(
      S86Session, {
      required int offset,
      required int limit,
    })
    read, {
    required bool more,
  }) async {
    final session = _session;
    if (_disposed ||
        !_active ||
        _busy ||
        session == null ||
        state.loading ||
        (more && !state.hasMore)) {
      return;
    }
    final generation = _generation;
    final request = ++state.request;
    final offset = more ? state.offset : 0;
    state.loading = true;
    state.error = null;
    notifyListeners();
    bool current() => _owns(generation) && request == state.request;

    try {
      if (!current()) return;
      final page = await read(session, offset: offset, limit: 20);
      if (!current()) return;
      final end = offset + page.orders.length;
      if (page.count < end || (page.orders.isEmpty && end < page.count)) {
        throw const S86AccountException('记录分页不完整，请刷新后重试。');
      }
      final ids = <String>{};
      state.orders = List.unmodifiable([
        if (more) ...state.orders.where((order) => ids.add(order.id)),
        ...page.orders.where((order) => ids.add(order.id)),
      ]);
      state.offset = end;
      state.count = page.count;
    } on S86SessionExpired {
      if (current()) await _forget(generation, '会话已过期，请重新登录。');
    } catch (failure) {
      if (current()) state.error = _message(failure, '暂时无法读取记录，请重试。');
    } finally {
      if (current()) {
        state.loading = false;
        notifyListeners();
      }
    }
  }

  int _beginSessionChange({bool clearIdentity = false, String? error}) {
    final generation = ++_generation;
    _busy = true;
    _error = error;
    _positions.invalidate(clear: true);
    _history.invalidate(clear: true);
    if (clearIdentity) {
      _session = null;
      _accounts = const [];
    }
    notifyListeners();
    return generation;
  }

  bool _owns(int generation) => !_disposed && generation == _generation;

  void _finishSessionChange(int generation) {
    if (!_owns(generation)) return;
    _busy = false;
    notifyListeners();
  }

  String _message(Object failure, String fallback) =>
      failure is S86AccountException ? failure.message : fallback;

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _api.close();
    super.dispose();
  }
}

final class _AccountIdentityMismatch implements Exception {
  const _AccountIdentityMismatch();
}

final class _OrderState {
  List<S86Order> orders = const [];
  int offset = 0;
  int count = 0;
  int request = 0;
  bool loading = false;
  String? error;

  bool get hasMore => offset < count;

  void invalidate({bool clear = false}) {
    request++;
    loading = false;
    if (!clear) return;
    orders = const [];
    offset = 0;
    count = 0;
    error = null;
  }
}
