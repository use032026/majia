import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// MT5 market-data 连接。测试可替换传输层，行情订阅不涉及交易写入。
abstract interface class Mt5MarketTransport {
  Future<void> get ready;
  Stream<dynamic> get stream;
  void send(String data);
  Future<void> close();
}

typedef Mt5SocketConnect = Mt5MarketTransport Function(Uri uri);
typedef Mt5MarketIdentity = ({Uri uri, int generation, bool customer});

class _Mt5WebSocket implements Mt5MarketTransport {
  _Mt5WebSocket(Uri uri) : _channel = WebSocketChannel.connect(uri);
  final WebSocketChannel _channel;
  @override
  Future<void> get ready => _channel.ready;
  @override
  Stream<dynamic> get stream => _channel.stream;
  @override
  void send(String data) => _channel.sink.add(data);
  @override
  Future<void> close() async => _channel.sink.close(1000);
}

typedef _Quote = Map<String, dynamic>;
typedef _ListReceiver = void Function(List<_Quote> rows);
typedef _DetailReceiver = void Function(String type, _Quote quote);

enum _Surface { list, detail, transaction }

typedef _View = ({_Surface surface, String symbol, String chart});

/// 应用内行情列表和详情复用同一条 MT5 连接，列表浮层优先于详情。
class Mt5MarketSession with WidgetsBindingObserver {
  Mt5MarketSession(
    this._readIdentity, {
    Mt5SocketConnect? connect,
    Duration connectTimeout = const Duration(seconds: 15),
    bool Function()? keepPrivateConnection,
  }) : _connectTransport = connect ?? _Mt5WebSocket.new,
       _keepPrivateConnection = keepPrivateConnection ?? _always,
       _connectTimeout = connectTimeout;

  static bool _always() => true;
  final Mt5MarketIdentity? Function() _readIdentity;
  final bool Function() _keepPrivateConnection;
  final Mt5SocketConnect _connectTransport;
  final Duration _connectTimeout;
  final Stopwatch _clock = Stopwatch()..start();
  final Map<Object, _ListReceiver> _lists = {};
  final Map<Object, ({_View view, _DetailReceiver receive})> _details = {};
  final Map<Object, ({_View view, _ListReceiver receive})> _transactions = {};
  late final StreamController<_Quote> _manualFollow =
      StreamController<_Quote>.broadcast(
        sync: true,
        onListen: _apply,
        onCancel: _apply,
      );
  Stream<Map<String, dynamic>> get manualFollowFrames => _manualFollow.stream;
  late final StreamController<_Quote> _privateFrames =
      StreamController<_Quote>.broadcast(
        sync: true,
        onListen: _apply,
        onCancel: _apply,
      );
  Stream<Map<String, dynamic>> get privateFrames => _privateFrames.stream;

  Mt5MarketIdentity? _identity;
  Mt5MarketTransport? _transport;
  StreamSubscription<dynamic>? _stream;
  Completer<void>? _verification;
  Timer? _reconnect, _enterRetry, _watchdog, _connectDeadline;
  _View? _sent;
  String? _detailSymbol;
  bool _disposed = false, _observing = false, _open = false, _paused = false;
  int _reconnectAttempts = 0, _enterAttempts = 0;
  int _lastMessage = 0, _enteredAt = 0, _lastTick = 0, _lastResync = 0;
  int get _now => _clock.elapsedMilliseconds;

  _View? get _desired => _lists.isNotEmpty
      ? (surface: _Surface.list, symbol: '', chart: '')
      : _details.values.lastOrNull?.view ??
            _transactions.values
                .where((demand) => demand.view.symbol.isNotEmpty)
                .lastOrNull
                ?.view ??
            _transactions.values.lastOrNull?.view;
  bool get _demand =>
      _desired != null ||
      (_identity?.customer == true &&
          (_manualFollow.hasListener ||
              (_privateFrames.hasListener && _keepPrivateConnection()) ||
              _verification != null));

  /// Confirm that the transport bound by the current token can connect.
  Future<void> verifyAccountConnection() async {
    identityChanged();
    final owner = _identity;
    if (_disposed || owner?.customer != true) {
      throw StateError('MT5 账户连接身份尚未确认');
    }
    if (_open) return;
    final verification = _verification ??= Completer<void>();
    _apply();
    try {
      await verification.future.timeout(_connectTimeout);
      if (_identity != owner || !_open) {
        throw StateError('MT5 账户连接已变化');
      }
    } finally {
      if (identical(_verification, verification)) {
        _verification = null;
        _apply();
      }
    }
  }

  void watchList(
    Object owner,
    void Function(List<Map<String, dynamic>>) receive,
  ) {
    identityChanged();
    if (_disposed || _identity == null) return;
    _lists[owner] = receive;
    _apply();
  }

  void watchDetail(
    Object owner,
    String symbol,
    String chart,
    void Function(String type, Map<String, dynamic> quote) receive,
  ) {
    identityChanged();
    if (_disposed || _identity == null || symbol.isEmpty) return;
    _details.remove(owner);
    _details[owner] = (
      view: (surface: _Surface.detail, symbol: symbol, chart: chart),
      receive: receive,
    );
    _apply();
  }

  void watchTransaction(
    Object owner,
    String symbol,
    void Function(List<Map<String, dynamic>>) receive,
  ) {
    identityChanged();
    if (_disposed || _identity == null) return;
    _transactions.remove(owner);
    _transactions[owner] = (
      view: (surface: _Surface.transaction, symbol: symbol, chart: ''),
      receive: receive,
    );
    _apply();
  }

  void unwatch(Object owner) {
    _lists.remove(owner);
    _details.remove(owner);
    _transactions.remove(owner);
    _apply();
  }

  /// 用当前配置和凭据重连，旧页面需求由对应页面在重载后重新注册。
  void identityChanged() {
    if (_disposed) return;
    final next = _readIdentity();
    if (next == _identity) {
      if (next != null) _apply();
      return;
    }
    final verification = _verification;
    if (verification != null && !verification.isCompleted) {
      verification.completeError(StateError('MT5 账户连接已变化'));
    }
    _verification = null;
    final sameSession =
        next != null &&
        next.generation == _identity?.generation &&
        next.customer == _identity?.customer;
    _identity = next;
    if (!sameSession) {
      _lists.clear();
      _details.clear();
      _transactions.clear();
    }
    _reconnectAttempts = 0;
    _closeConnection();
    _apply();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed || state == AppLifecycleState.inactive) return;
    final paused = state != AppLifecycleState.resumed;
    if (_paused == paused) return;
    _paused = paused;
    _closeConnection();
    if (!paused) {
      _reconnectAttempts = 0;
      identityChanged();
      _apply();
    }
  }

  void _apply() {
    if (_disposed) return;
    if (_identity == null) {
      // 登录前挂载的跟单监听将在 AppState 发布新身份时启动。
      if ((_manualFollow.hasListener || _privateFrames.hasListener) &&
          _readIdentity() != null) {
        identityChanged();
      }
      return;
    }
    if (_paused) return;
    final desired = _desired;
    if (!_demand) {
      _leave();
      _closeConnection();
      _reconnectAttempts = 0;
      return;
    }
    if (!_observing) {
      _observing = true;
      WidgetsBinding.instance.addObserver(this);
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle == AppLifecycleState.paused ||
          lifecycle == AppLifecycleState.hidden) {
        _paused = true;
        return;
      }
    }
    if (!_open) {
      if (_transport == null &&
          _reconnect == null &&
          _reconnectAttempts <= 10) {
        unawaited(_connect());
      }
      return;
    }
    if (_sent == desired) return;
    if (desired != null &&
        desired.surface == _Surface.detail &&
        _detailSymbol != null &&
        _detailSymbol != desired.symbol) {
      // Detail updates can omit the symbol. Scope them to one instrument on a
      // transport, including when a list has temporarily taken priority.
      _closeConnection();
      unawaited(_connect());
      return;
    }
    _resetEnterRetry();
    if (desired == null) {
      _leave();
    } else {
      _enter(desired);
    }
  }

  Future<void> _connect() async {
    final identity = _identity;
    if (identity == null) return;
    Mt5MarketTransport? transport;
    try {
      transport = _connectTransport(identity.uri);
      _transport = transport;
      final owner = transport;
      _stream = owner.stream.listen(
        (data) => _receive(owner, data),
        onError: (Object _) => _lost(owner),
        onDone: () => _lost(owner),
      );
      _connectDeadline = Timer(_connectTimeout, () => _lost(owner));
      await owner.ready;
      if (!_owns(owner)) return;
      _connectDeadline?.cancel();
      _connectDeadline = null;
      _open = true;
      _reconnectAttempts = 0;
      _lastMessage = _now;
      _send('CLIENT_HELLO', {
        'capabilities': _privateFrames.hasListener ? ['resync_v1'] : <String>[],
      });
      final verification = _verification;
      if (_owns(owner) &&
          _open &&
          verification != null &&
          !verification.isCompleted) {
        verification.complete();
      }
      if (_identity?.customer == true) {
        _privateFrames.add({'type': 'RESYNC_REQUIRED'});
      }
      _apply();
      if (_owns(owner)) {
        _watchdog = Timer.periodic(
          const Duration(seconds: 3),
          (_) => _checkActivity(owner),
        );
      }
    } catch (_) {
      if (transport == null && _identity == identity) {
        _scheduleReconnect();
      } else if (transport != null) {
        _lost(transport);
      }
    }
  }

  bool _owns(Mt5MarketTransport transport) =>
      !_disposed &&
      !_paused &&
      identical(_transport, transport) &&
      _identity == _readIdentity();

  void _receive(Mt5MarketTransport transport, dynamic data) {
    if (!_open || !_owns(transport) || data is! String) return;
    _lastMessage = _now;
    final dynamic raw;
    try {
      raw = jsonDecode(data);
    } on FormatException {
      return;
    }
    if (raw is! Map<String, dynamic>) return;
    final type = raw['type'];
    final payload = raw['data'] ?? raw['message'];
    if (type == 'COPY_TRADING_AUTO_FOLLOW' &&
        _identity?.customer == true &&
        _manualFollow.hasListener) {
      _manualFollow.add(raw);
      return;
    }
    if (_identity?.customer == true &&
        const {
          'ORDER_DEAL',
          'ACCOUNT_CHANGE',
          'RESYNC_REQUIRED',
        }.contains(type)) {
      _privateFrames.add({
        'type': type,
        'data': payload is _Quote ? payload : raw,
      });
      return;
    }
    final view = _sent;
    if (view == null || view != _desired) return;
    if (type == _enterType(view) && payload is Map) {
      if (payload['success'] == true) _resetEnterRetry();
      if (payload['success'] == false) _retryEnter(view);
      return;
    }
    if (view.surface == _Surface.list && type == 'UPDATE_SYMBOL_LIST_PRICE') {
      final list = raw['data'] is List ? raw['data'] : raw['message'];
      if (list is! List) return;
      final rows = list
          .whereType<_Quote>()
          .where((row) => row['symbol'] is String && row['symbol'] != '')
          .toList();
      if (rows.isEmpty) return;
      _lastTick = _now;
      for (final receive in _lists.values.toList()) {
        if (!_owns(transport) || _sent != view) return;
        receive(rows);
      }
    } else if (view.surface == _Surface.transaction &&
        type == 'TRANSACTION_UPDATE_SYMBOL_PRICE' &&
        payload is _Quote &&
        payload['symbol'] is String &&
        payload['symbol'] != '') {
      _lastTick = _now;
      for (final demand in _transactions.values.toList()) {
        if (!_owns(transport) || _sent != view) return;
        demand.receive([payload]);
      }
    } else if (view.surface == _Surface.detail &&
        payload is _Quote &&
        (payload['symbol'] == null || payload['symbol'] == view.symbol) &&
        (type == 'UPDATE_SYMBOL_REAL_TIME_PRICE' ||
            type == 'UPDATE_SELL_AND_BUY' ||
            type == 'SEND_SYMBOL_TICK_STAT')) {
      _lastTick = _now;
      _details.values.lastOrNull?.receive(type as String, payload);
    }
  }

  void _checkActivity(Mt5MarketTransport transport) {
    if (!_owns(transport)) return;
    final view = _sent;
    if (view == null) return;
    final now = _now;
    final silent = now - _lastMessage > 25000;
    final noTick =
        now - (_lastTick == 0 ? _enteredAt : _lastTick) >
        (_lastTick == 0 ? 20000 : 10000);
    if (silent) {
      _lost(transport);
    } else if (noTick && now - _lastResync > 10000) {
      _lastResync = now;
      _leave();
      _enter(view);
    } else if (now - _enteredAt >= 45000) {
      _enter(view);
    }
  }

  static String _enterType(_View view) => switch (view.surface) {
    _Surface.list => 'ENTER_MARKET_LIST',
    _Surface.detail => 'ENTER_SYMBOL_DETAIL',
    _Surface.transaction => 'ENTER_TRANSACTION_PAGE',
  };

  void _enter(_View view) {
    final changed = _sent != view;
    _sent = view;
    if (view.surface == _Surface.detail) _detailSymbol = view.symbol;
    _enteredAt = _now;
    if (changed) _lastTick = 0;
    _send(_enterType(view), {
      if (view.symbol.isNotEmpty) 'symbol': view.symbol,
      if (view.surface == _Surface.detail) 'chart': view.chart,
    });
  }

  void _leave() {
    final sent = _sent;
    _sent = null;
    _resetEnterRetry();
    if (sent == null) return;
    _send(_enterType(sent).replaceFirst('ENTER_', 'LEAVE_'), {
      if (sent.symbol.isNotEmpty) 'symbol': sent.symbol,
    });
  }

  void _send(String type, _Quote message) {
    final transport = _transport;
    if (transport == null || !_open || !_owns(transport)) return;
    try {
      transport.send(jsonEncode({'type': type, 'message': message}));
    } catch (_) {
      _lost(transport);
    }
  }

  void _retryEnter(_View view) {
    if (_enterRetry != null || _enterAttempts >= 5) return;
    _enterRetry = Timer(Duration(seconds: 1 << _enterAttempts++), () {
      _enterRetry = null;
      if (_open && _desired == view && _sent == view) _enter(view);
    });
  }

  void _resetEnterRetry() {
    _enterRetry?.cancel();
    _enterRetry = null;
    _enterAttempts = 0;
  }

  void _lost(Mt5MarketTransport owner) {
    if (!identical(_transport, owner)) return;
    _closeConnection();
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (!_demand || _paused || _disposed || _reconnectAttempts >= 11) return;
    final attempts = ++_reconnectAttempts;
    final delay = (attempts * 500).clamp(500, 3000);
    _reconnect = Timer(Duration(milliseconds: delay), () {
      _reconnect = null;
      _apply();
    });
  }

  void _closeConnection() {
    _reconnect?.cancel();
    _reconnect = null;
    _watchdog?.cancel();
    _watchdog = null;
    _connectDeadline?.cancel();
    _connectDeadline = null;
    _resetEnterRetry();
    _sent = null;
    _detailSymbol = null;
    _open = false;
    _lastResync = 0;
    final subscription = _stream;
    final transport = _transport;
    _stream = null;
    _transport = null;
    if (subscription != null) {
      unawaited(subscription.cancel().catchError((_) {}));
    }
    if (transport != null) unawaited(transport.close().catchError((_) {}));
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final verification = _verification;
    _verification = null;
    if (verification != null && !verification.isCompleted) {
      verification.completeError(StateError('MT5 账户连接已关闭'));
    }
    _lists.clear();
    _details.clear();
    _transactions.clear();
    _closeConnection();
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    unawaited(_manualFollow.close());
    unawaited(_privateFrames.close());
  }
}
