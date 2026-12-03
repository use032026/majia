import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/widgets.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'api_client.dart';
import 'app_state.dart';

/// 可替换的连接边界，受控测试无需连接真实交易服务。
abstract interface class Gts2Transport {
  Future<void> get ready;
  Stream<dynamic> get stream;
  int? get closeCode;
  void send(String data);
  Future<void> close();
}

class _WebSocketTransport implements Gts2Transport {
  _WebSocketTransport(Uri uri) : channel = WebSocketChannel.connect(uri);
  final WebSocketChannel channel;
  @override
  Future<void> get ready => channel.ready;
  @override
  Stream<dynamic> get stream => channel.stream;
  @override
  int? get closeCode => channel.closeCode;
  @override
  void send(String data) => channel.sink.add(data);
  @override
  Future<void> close() async {
    await channel.sink.close(1000);
  }
}

class _ContractException implements Exception {
  const _ContractException(this.message, {this.code});
  final String message;
  final String? code;
  @override
  String toString() => message;
}

enum _Gts2Demand { trade, quotes, accountMetrics, copyExecutions }

enum Gts2AccountMetricsStatus { missing, ok, incomplete, unavailable, stale }

/// 一个页面持有一个会话。报价、账户指标和私有事件只属于本次连接的身份。
/// 此类不发送任何下单、改撤单、出入金请求。
class Gts2TradeSession extends ChangeNotifier with WidgetsBindingObserver {
  Gts2TradeSession(
    this.state, {
    Gts2Transport Function(Uri uri)? connectTransport,
    this.handshakeTimeout = const Duration(seconds: 10),
    this.resumeQuotesOnIdentityChange = true,
    this.allowPartialQuoteSubscriptions = false,
  }) : _connectTransport = connectTransport ?? _WebSocketTransport.new {
    _sessionOwner = state.api.sessionGeneration;
    _apiBase = state.api.apiBaseUrl;
    _token = state.api.token;
    _realtimeWasSuspended = state.realtimeSuspended;
    state.addListener(_onIdentityChange);
    WidgetsBinding.instance.addObserver(this);
    _clock.start();
  }

  final AppState state;
  final Gts2Transport Function(Uri uri) _connectTransport;
  final Duration handshakeTimeout;
  final bool resumeQuotesOnIdentityChange;
  final bool allowPartialQuoteSubscriptions;
  final Stopwatch _clock = Stopwatch();
  final StreamController<Map<String, dynamic>> _events =
      StreamController.broadcast();
  final Map<String, Completer<Map<String, dynamic>>> _pending = {};
  final Set<String> _acknowledged = {};
  final List<Map<String, dynamic>> _buffered = [];
  final Set<String> _seenEvents = {};
  Gts2Transport? _transport;
  StreamSubscription<dynamic>? _subscription;
  Completer<Map<String, dynamic>>? _hello;
  Future<void>? _connecting;
  Timer? _heartbeat, _expiry, _retry;
  int _connectionGeneration = 0, _sessionOwner = 0, _requestId = 0;
  late String _apiBase, _token;
  bool _refreshingAuth = false;
  int _lastMessageMono = 0, _metricsReceiptMono = 0, _metricsReceiptWall = 0;
  int _reconnectAttempts = 0;
  double? _serverOffset;
  double? _quoteTimeoutSeconds;
  String _symbol = '', _accountId = '';
  List<String> _watchSymbols = [];
  _Gts2Demand _demand = _Gts2Demand.trade;
  final Map<String, Map<String, dynamic>> _quotes = {};
  Set<String> _subscribedReadQuotes = {}, _rejectedReadQuotes = {};
  String? _klinePeriod, _confirmedKlinePeriod, _unavailableKlinePeriod;
  bool _connectionHasKline = false;
  int _klineGeneration = 0;
  Future<void>? _klineSync;
  final Map<String, Map<int, Map<String, dynamic>>> _klineBars = {};
  final List<Map<String, dynamic>> _pendingKlineFrames = [];
  int? _accountType;
  bool _formal = false, _ready = false, _disposed = false, _paused = false;
  Map<String, dynamic>? _tick, _rawMetrics;
  String? error;
  String? _quoteSubscriptionErrorCode;
  String? get quoteSubscriptionErrorCode => _quoteSubscriptionErrorCode;
  bool quoteSubscriptionRejected(String symbol) =>
      _rejectedReadQuotes.contains(symbol);

  bool get _acceptsPartialReadQuoteAcks =>
      allowPartialQuoteSubscriptions &&
      _demand == _Gts2Demand.quotes &&
      _klinePeriod == null;

  static const _accountMetricsTopic = 'gts2.account_metrics';
  static const _periodRejections = {
    'PERIOD_REQUIRED',
    'RANGE_KLINE_SINGLE_PERIOD_REQUIRED',
    'BAD_PERIOD',
  };
  static const copyExecutionsTopic = 'gts2.copytrading';
  static const _metricsMaxAgeMs = 40000;
  static const _privateTopics = [
    'gts2.order',
    'gts2.deal',
    'gts2.position',
    'gts2.account',
    _accountMetricsTopic,
  ];
  String get symbol => _symbol;
  int get connectionRevision => _connectionGeneration;
  String? get klinePeriod => _klinePeriod;
  bool get klinePeriodUnavailable =>
      _klinePeriod != null && _unavailableKlinePeriod == _klinePeriod;
  bool get klineReady =>
      ready && _klinePeriod != null && _confirmedKlinePeriod == _klinePeriod;
  List<Map<String, dynamic>> get klines {
    if (!klineReady) return const [];
    final values =
        (_klineBars[_klinePeriod]?.values ?? const <Map<String, dynamic>>[])
            .toList()
          ..sort((a, b) => (a['t'] as int).compareTo(b['t'] as int));
    return List.unmodifiable(
      values.map((value) => Map<String, dynamic>.unmodifiable(value)),
    );
  }

  bool get ready => _ready && _ownsIdentity;
  bool get canTrade =>
      ready &&
      !_refreshingAuth &&
      !state.api.accountCalibrationPending &&
      _formal &&
      state.loggedIn &&
      _demand == _Gts2Demand.trade;
  Map<String, Map<String, dynamic>> get quotes => Map.unmodifiable({
    for (final entry in _quotes.entries)
      entry.key: Map<String, dynamic>.unmodifiable(entry.value),
  });
  Map<String, dynamic>? get tick =>
      _tick == null ? null : Map.unmodifiable(_tick!);
  Stream<Map<String, dynamic>> get events => _events.stream;
  int get nowMs => _serverOffset == null
      ? 0
      : (_clock.elapsedMilliseconds + _serverOffset!).floor();
  double? get quoteTimeoutSeconds => _quoteTimeoutSeconds;
  set quoteTimeoutSeconds(double? value) {
    _quoteTimeoutSeconds = value;
    _scheduleExpiry();
    _emit();
  }

  bool get isQuoteFresh => isQuoteFreshFor(symbol);

  bool isQuoteFreshFor(String requestedSymbol) {
    if (_demand != _Gts2Demand.trade) return false;
    return _freshForDisplay(requestedSymbol);
  }

  /// 仅供订单/图表显示复用当前只读报价，不能作为交易提交依据。
  Map<String, dynamic>? get freshDisplayTick =>
      _freshForDisplay(symbol) ? tick : null;

  bool _freshForDisplay(String requestedSymbol) {
    final value = _quotes[requestedSymbol];
    if (!ready || value == null || nowMs <= 0) return false;
    if (value['quoteStatus'] == 'stale' ||
        value['quoteStatus'] == 'unavailable' ||
        value['priceMode'] == 'unavailable') {
      return false;
    }
    if (_formal && value['priceMode'] != 'group') return false;
    final time = epochMilliseconds(value['time']);
    if (time == null) return false;
    final staleAt = epochMilliseconds(value['staleAt']);
    if (staleAt != null) return nowMs <= staleAt;
    // 与 H5 一致：服务端明确 live 时由服务端的 stale 通知更新状态。
    if (value['quoteStatus'] == 'live') return true;
    return _quoteTimeoutSeconds != null &&
        _quoteTimeoutSeconds! >= 0 &&
        nowMs - time <= _quoteTimeoutSeconds! * 1000;
  }

  Gts2AccountMetricsStatus get accountMetricsStatus {
    if (!ready) {
      return _ownsIdentity && _hasDemand && error != null
          ? Gts2AccountMetricsStatus.unavailable
          : Gts2AccountMetricsStatus.missing;
    }
    final raw = _rawMetrics;
    final sampled = epochMilliseconds(raw?['t']);
    if (raw == null || sampled == null || nowMs <= 0) {
      return Gts2AccountMetricsStatus.missing;
    }
    if (_metricsAge(sampled) > _metricsMaxAgeMs) {
      return Gts2AccountMetricsStatus.stale;
    }
    final st = raw['st'];
    if (st == 'incomplete') return Gts2AccountMetricsStatus.incomplete;
    if (st is String && st.isNotEmpty && st != 'ok') {
      return Gts2AccountMetricsStatus.unavailable;
    }
    return const [
          'bal',
          'um',
          'eq',
          'am',
          'upl',
        ].any((field) => _metricNumber(raw[field]) == null)
        ? Gts2AccountMetricsStatus.incomplete
        : Gts2AccountMetricsStatus.ok;
  }

  /// 缺失、过期、不完整指标不借用 REST 或上一帧补值。
  Map<String, dynamic>? get metrics {
    final status = accountMetricsStatus;
    if (status != Gts2AccountMetricsStatus.ok &&
        status != Gts2AccountMetricsStatus.incomplete) {
      return null;
    }
    final raw = _rawMetrics!;
    final incomplete = raw['st'] == 'incomplete';
    return {
      'status': status.name,
      'time': epochMilliseconds(raw['t']),
      'balance': _metricNumber(raw['bal']),
      'margin_used': _metricNumber(raw['um']),
      'equity': incomplete ? null : _metricNumber(raw['eq']),
      'margin_free': incomplete ? null : _metricNumber(raw['am']),
      'float_profit': incomplete ? null : _metricNumber(raw['upl']),
      'margin_level': incomplete ? null : _metricNumber(raw['mr']),
    };
  }

  static String? _metricNumber(dynamic value) {
    if (value is! String || value.isEmpty) return null;
    final parsed = num.tryParse(value);
    return parsed != null && parsed.isFinite ? value : null;
  }

  int _metricsAge(int sampled) => math.max(
    nowMs - sampled,
    math.max(
      _clock.elapsedMilliseconds - _metricsReceiptMono,
      DateTime.now().millisecondsSinceEpoch - _metricsReceiptWall,
    ),
  );

  bool get _hasDemand => _privateRead || _watchSymbols.isNotEmpty;

  bool get _privateRead =>
      _demand == _Gts2Demand.accountMetrics ||
      _demand == _Gts2Demand.copyExecutions;

  bool get _canWatchAccountMetrics => state.loggedIn && state.api.isCustomer;

  bool get _ownsIdentity =>
      !_disposed &&
      !_paused &&
      !state.realtimeSuspended &&
      state.platform == 'GTS2' &&
      (!_privateRead || _canWatchAccountMetrics) &&
      state.api.apiBaseUrl == _apiBase &&
      state.api.sessionGeneration == _sessionOwner;

  Future<void> connect({required String symbol}) {
    final requested = symbol.trim();
    if (requested.isEmpty) return Future.error(const ApiException('缺少交易品种'));
    _clearKlineDemand();
    return _startDemand([requested], _Gts2Demand.trade);
  }

  /// 批量交易复用账户校准、私有订阅与同一条正式连接。
  Future<void> connectSymbols(List<String> symbols) {
    final normalized =
        symbols.map((s) => s.trim()).where((s) => s.isNotEmpty).toSet().toList()
          ..sort();
    if (normalized.isEmpty) return Future.error(const ApiException('缺少交易品种'));
    _clearKlineDemand();
    return _startDemand(normalized, _Gts2Demand.trade);
  }

  /// 行情列表以一个连接订阅整组品种；只读需求永远不能作为交易报价会话。
  Future<void> watchSymbols(List<String> symbols) {
    _clearKlineDemand();
    final normalized =
        symbols.map((s) => s.trim()).where((s) => s.isNotEmpty).toSet().toList()
          ..sort();
    if (normalized.isEmpty) {
      close();
      return Future.value();
    }
    return _startDemand(normalized, _Gts2Demand.quotes);
  }

  /// 资产详情只订阅已校准的当前正式账户指标，不加载品种或交易事件。
  Future<void> watchAccountMetrics() {
    if (!_canWatchAccountMetrics || state.platform != 'GTS2') {
      return Future.error(const ApiException('当前账户不支持 GTS2 实时指标'));
    }
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      _paused = true;
    }
    _clearKlineDemand();
    return _startDemand(const [], _Gts2Demand.accountMetrics);
  }

  /// 全局手动跟单提示使用当前正式账户的专用只读订阅。
  Future<void> watchCopyExecutions() {
    if (!_canWatchAccountMetrics || state.platform != 'GTS2') {
      return Future.error(const ApiException('当前账户不支持 GTS2 跟单推送'));
    }
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      _paused = true;
    }
    _clearKlineDemand();
    return _startDemand(const [], _Gts2Demand.copyExecutions);
  }

  /// 周期与报价共用一个连接；同连接切周期按 ACK 串行收口，不创建第二套连接。
  Future<void> watchKline({
    required String symbol,
    required String period,
  }) async {
    final requested = period.trim().toUpperCase();
    const periods = {
      'M1',
      'M2',
      'M3',
      'M4',
      'M5',
      'M6',
      'M10',
      'M12',
      'M15',
      'M20',
      'M30',
      'H1',
      'H2',
      'H3',
      'H4',
      'H6',
      'H8',
      'H12',
      'D1',
      'W1',
      'MN1',
    };
    if (!periods.contains(requested) || symbol.trim().isEmpty) {
      throw const ApiException('K线品种或周期无效');
    }
    if (_klinePeriod != requested || _symbol != symbol.trim()) {
      _klinePeriod = requested;
      _confirmedKlinePeriod = null;
      _unavailableKlinePeriod = null;
      _klineGeneration++;
      _acknowledged.remove('gts2.kline');
      _pendingKlineFrames.clear();
      _emit();
    }
    final connecting = _startDemand([symbol.trim()], _Gts2Demand.quotes);
    final demandConnection = _connectionGeneration;
    try {
      await connecting;
      _assertOwner(demandConnection);
      if (_transport != null) await _syncKline();
    } catch (failure) {
      if (demandConnection == _connectionGeneration &&
          _ownsIdentity &&
          _transport != null) {
        error = failure is TimeoutException ? 'K线订阅确认超时，请重试' : '$failure';
        _shutdownTransport();
        _emit();
        if (failure is! _ContractException) _scheduleRetry();
      }
      rethrow;
    }
  }

  void _clearKlineDemand() {
    if (_klinePeriod == null) return;
    _klinePeriod = null;
    _confirmedKlinePeriod = null;
    _unavailableKlinePeriod = null;
    _klineGeneration++;
    _acknowledged.remove('gts2.kline');
    _pendingKlineFrames.clear();
  }

  Future<void> _startDemand(List<String> symbols, _Gts2Demand demand) {
    if (_disposed) return Future.error(const ApiException('行情会话已结束'));
    final sameDemand =
        _demand == demand &&
        _connectionHasKline == (_klinePeriod != null) &&
        _watchSymbols.join('\u0000') == symbols.join('\u0000');
    if (_connecting != null && sameDemand && _ownsIdentity) {
      return _connecting!;
    }
    if (ready && sameDemand) return Future.value();
    _watchSymbols = List.from(symbols);
    _symbol = symbols.firstOrNull ?? '';
    _demand = demand;
    if (!sameDemand) _reconnectAttempts = 0;
    _connectionHasKline = _klinePeriod != null;
    _retry?.cancel();
    _retry = null;
    final generation = ++_connectionGeneration;
    _sessionOwner = state.api.sessionGeneration;
    _apiBase = state.api.apiBaseUrl;
    _formal = state.loggedIn;
    _accountId = '${state.session['transaction_account'] ?? ''}';
    _accountType = int.tryParse(
      '${state.session['transaction_account_type'] ?? ''}',
    );
    _shutdownTransport();
    if (state.realtimeSuspended) return Future.value();
    if (_paused && _privateRead) {
      _emit();
      return Future.error(const ApiException('页面不可见，等待恢复指标订阅', -2));
    }
    final future = _connect(generation);
    _connecting = future;
    return future.whenComplete(() {
      if (_connecting == future) _connecting = null;
    });
  }

  Future<void> _connect(int generation) async {
    error = null;
    _quoteSubscriptionErrorCode = null;
    _emit();
    String? subscribingTopic;
    try {
      _assertOwner(generation);
      if (_formal) {
        if (_accountId.isEmpty || ![0, 1, 3, 4].contains(_accountType)) {
          throw const _ContractException('交易账户身份不完整');
        }
        final current = _map(
          await state.api.get('/violet/api/transaction/accounts/current'),
        );
        _assertOwner(generation);
        if ('${current['id']}' != _accountId ||
            int.tryParse('${current['type']}') != _accountType ||
            '${current['platform']}'.toUpperCase() != 'GTS2' ||
            current['is_current'] != true ||
            (current['user_id'] != null &&
                '${current['user_id']}' != state.api.userId)) {
          throw const _ContractException('HTTP 当前账户与登录身份不一致，请重新登录');
        }
      }
      final ticket = _map(
        await state.api.post('/violet/quotepush/ws-ticket', {}),
      );
      _assertOwner(generation);
      if ('${ticket['ticket'] ?? ''}'.isEmpty) {
        throw const _ContractException('服务未返回有效的行情连接凭证');
      }
      final api = Uri.parse(_apiBase);
      final path = '${ticket['wsPath'] ?? '/violet/quotepush/ws'}'.trim();
      var url = Uri.parse(path);
      if (!url.hasAuthority && !url.hasScheme) {
        final base = _apiBase.replaceFirst(RegExp(r'/+$'), '');
        final suffix = path.startsWith('/') ? path : '/$path';
        url = Uri.parse('$base$suffix').replace(scheme: 'wss');
      }
      if (url.scheme == 'https') url = url.replace(scheme: 'wss');
      if (url.scheme != 'wss' ||
          url.host != api.host ||
          (url.hasPort ? url.port : 443) != api.port ||
          url.userInfo.isNotEmpty) {
        throw const _ContractException('行情连接地址不属于当前服务环境');
      }
      url = url.replace(
        queryParameters: {
          ...url.queryParameters,
          'ticket': '${ticket['ticket']}',
        },
      );
      final transport = _connectTransport(url);
      _transport = transport;
      _subscription = transport.stream.listen(
        (data) => _onMessage(data, generation),
        onError: (Object _) => _onDisconnected(generation, '行情连接中断'),
        onDone: () => _onDisconnected(generation, '行情连接已关闭'),
      );
      await transport.ready.timeout(handshakeTimeout);
      _assertOwner(generation);
      final hello = Completer<Map<String, dynamic>>();
      _hello = hello;
      final readyFrame = await _sendForReply(hello, {
        'op': 'hello',
        'reqId': _nextId('hello'),
        'protocolVersion': 1,
        'schemaVersion': 1,
        'encodings': ['json_debug'],
        'compressions': ['none'],
      });
      _assertOwner(generation);
      if (_formal) {
        // ready 的当前契约只承诺 bound，账号三元组由第二轮 REST 与 auth ACK 校准。
        if (_map(readyFrame['currentAccount'])['bound'] != true) {
          throw const _ContractException('行情连接未绑定正式账户');
        }
        final current = _map(
          await state.api.get('/violet/api/transaction/accounts/current'),
        );
        _assertOwner(generation);
        if ('${current['id']}' != _accountId ||
            int.tryParse('${current['type']}') != _accountType ||
            '${current['platform']}'.toUpperCase() != 'GTS2' ||
            current['is_current'] != true ||
            (current['user_id'] != null &&
                '${current['user_id']}' != state.api.userId)) {
          throw const _ContractException('重连后的 HTTP 当前账户与登录身份不一致');
        }
        final authTicket = _map(
          await state.api.post('/violet/quotepush/ws-ticket', {}),
        );
        _assertOwner(generation);
        if ('${authTicket['ticket'] ?? ''}'.isEmpty) {
          throw const _ContractException('账户重新校准缺少有效的行情凭证');
        }
        final authenticated = await _request({
          'op': 'auth.refresh',
          'ticket': '${authTicket['ticket']}',
        });
        _assertOwner(generation);
        if (!_matchesReady(_map(authenticated['currentAccount']))) {
          throw const _ContractException('行情认证确认的账户号或账户类型不匹配');
        }
        if (!_privateRead) {
          await state.refreshUser();
          _assertOwner(generation);
        }
      }
      final topics = switch (_demand) {
        _Gts2Demand.accountMetrics => const [_accountMetricsTopic],
        _Gts2Demand.copyExecutions => const [copyExecutionsTopic],
        _ => [
          'gts2.quote',
          if (_formal && _demand == _Gts2Demand.trade) ..._privateTopics,
        ],
      };
      for (final topic in topics) {
        subscribingTopic = topic;
        final ack = await _request({
          'op': 'subscribe',
          'topic': topic,
          if (topic == 'gts2.quote') ...{
            'scope': 'symbols',
            'symbols': _watchSymbols,
            'mode': 'json_debug',
          },
        });
        _assertOwner(generation);
        if (!_validAck(ack, topic)) {
          throw _ContractException('行情订阅未得到完整确认：$topic');
        }
        _acknowledged.add(topic);
        subscribingTopic = null;
      }
      if (_klinePeriod != null) await _syncKline();
      _assertOwner(generation);
      _ready = true;
      _reconnectAttempts = 0;
      final buffered = List<Map<String, dynamic>>.from(_buffered);
      _buffered.clear();
      for (final frame in buffered) {
        _consumePush(frame);
      }
      _lastMessageMono = _clock.elapsedMilliseconds;
      _heartbeat = Timer.periodic(const Duration(seconds: 25), (_) {
        if (!ready) return;
        if (_clock.elapsedMilliseconds - _lastMessageMono > 60000) {
          _onDisconnected(generation, '行情心跳超时');
          return;
        }
        try {
          _send({'op': 'ping', 'reqId': _nextId('ping')});
        } catch (_) {
          _onDisconnected(generation, '行情连接中断');
        }
      });
      _scheduleExpiry();
      _emit();
    } catch (failure) {
      if (generation != _connectionGeneration || _disposed) rethrow;
      error = failure is TimeoutException ? '行情连接确认超时，请重试' : '$failure';
      _quoteSubscriptionErrorCode =
          _acceptsPartialReadQuoteAcks &&
              subscribingTopic == 'gts2.quote' &&
              failure is _ContractException
          ? failure.code
          : null;
      _shutdownTransport();
      _emit();
      if (failure is! _ContractException &&
          !(failure is ApiException && failure.sessionExpired)) {
        _scheduleRetry();
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> waitForFreshQuote({String? symbol}) async {
    final requested = symbol ?? this.symbol;
    if (!_watchSymbols.contains(requested)) throw const ApiException('交易品种未订阅');
    if (_demand != _Gts2Demand.trade) {
      throw const ApiException('只读行情订阅不能用于交易提交');
    }
    if (isQuoteFreshFor(requested)) {
      return Map<String, dynamic>.from(_quotes[requested]!);
    }
    if (!ready) throw ApiException(error ?? '行情连接尚未就绪');
    final result = Completer<Map<String, dynamic>>();
    void listener() {
      if (result.isCompleted) return;
      if (!ready) {
        result.completeError(ApiException(error ?? '行情连接已失效'));
      } else if (isQuoteFreshFor(requested)) {
        result.complete(Map<String, dynamic>.from(_quotes[requested]!));
      }
    }

    addListener(listener);
    try {
      return await result.future.timeout(
        handshakeTimeout,
        onTimeout: () => throw const ApiException('尚未收到可交易的实时报价'),
      );
    } finally {
      removeListener(listener);
    }
  }

  void _onMessage(dynamic data, int generation) {
    if (generation != _connectionGeneration || !_ownsIdentity) return;
    _lastMessageMono = _clock.elapsedMilliseconds;
    Map<String, dynamic> frame;
    try {
      frame = _map(
        jsonDecode(data is String ? data : utf8.decode(data as List<int>)),
      );
    } catch (_) {
      return;
    }
    final previousServerOffset = _serverOffset;
    _noteServerTime(frame['serverTime']);
    if (frame['op'] == 'ready') {
      if (_hello != null && !_hello!.isCompleted) {
        _hello!.complete(frame);
        return;
      }
      if (_formal && _map(frame['currentAccount'])['bound'] != true) {
        _onDisconnected(generation, '行情账户上下文已改变');
      }
      return;
    }
    final pending = _pending.remove('${frame['reqId'] ?? ''}');
    if (pending != null) {
      if (frame['op'] == 'error') {
        pending.completeError(
          _ContractException(
            '${frame['message'] ?? frame['code'] ?? '行情请求被拒绝'}',
            code: frame['code']?.toString().trim().toUpperCase(),
          ),
        );
      } else if (frame['op'] == 'ack') {
        pending.complete(frame);
      } else {
        pending.completeError(const _ContractException('行情确认帧格式不正确'));
      }
      return;
    }
    if (frame['op'] == 'error') {
      _onDisconnected(
        generation,
        '${frame['message'] ?? frame['code'] ?? '行情连接错误'}',
        quoteCode: frame['topic'] == 'gts2.quote'
            ? frame['code']?.toString().trim().toUpperCase()
            : null,
      );
      return;
    }
    if (!_ready) {
      final topic = '${frame['topic'] ?? ''}';
      if (switch (_demand) {
        _Gts2Demand.accountMetrics => topic == _accountMetricsTopic,
        _Gts2Demand.copyExecutions => topic == copyExecutionsTopic,
        _ => topic.startsWith('gts2.'),
      }) {
        if (_buffered.length >= 100) {
          _onDisconnected(generation, '行情基线建立期间消息过多，请重新同步');
        } else {
          _buffered.add(frame);
        }
      }
      return;
    }
    if (frame['op'] == 'pong' &&
        _rawMetrics != null &&
        _serverOffset != previousServerOffset) {
      _scheduleExpiry();
      _emit();
    }
    _consumePush(frame);
  }

  void _consumePush(Map<String, dynamic> frame) {
    final topic = '${frame['topic'] ?? ''}';
    if (topic == 'gts2.kline') {
      if (_klinePeriod == null || klinePeriodUnavailable) return;
      final normalized = normalizeKlineFrame(frame)
          .where(
            (bar) => bar['symbol'] == _symbol && bar['period'] == _klinePeriod,
          )
          .toList();
      if (normalized.isEmpty) return;
      if (!_acknowledged.contains(topic) ||
          _confirmedKlinePeriod != _klinePeriod) {
        if (_pendingKlineFrames.length < 100) {
          _pendingKlineFrames.add(frame);
        } else {
          _onDisconnected(_connectionGeneration, 'K线同步期间消息过多，请重新同步');
        }
        return;
      }
      final target = _klineBars.putIfAbsent(_klinePeriod!, () => {});
      for (final bar in normalized) {
        if (bar['symbol'] != _symbol ||
            bar['period'] != _confirmedKlinePeriod) {
          continue;
        }
        final time = bar['t'] as int;
        final previous = target[time];
        final oldVersion = BigInt.tryParse('${previous?['version']}');
        final newVersion = BigInt.tryParse('${bar['version']}');
        if (oldVersion != null &&
            oldVersion > BigInt.zero &&
            (newVersion == null || newVersion < oldVersion)) {
          continue;
        }
        target[time] = bar;
      }
      if (target.length > 600) {
        final times = target.keys.toList()..sort();
        for (final time in times.take(target.length - 600)) {
          target.remove(time);
        }
      }
      _emit();
      return;
    }
    if (!_acknowledged.contains(topic)) return;
    if (topic == 'gts2.quote') {
      dynamic raw = frame['payload'] ?? frame['data'] ?? frame;
      if (raw is Map && raw['items'] is List) raw = raw['items'];
      final items = raw is List ? raw : [raw];
      for (final item in items) {
        final quote = normalizeQuote(_map(item));
        final incomingSymbol = '${quote['symbol'] ?? ''}';
        final subscribed = _acceptsPartialReadQuoteAcks
            ? _subscribedReadQuotes.contains(incomingSymbol)
            : _watchSymbols.contains(incomingSymbol);
        if (!subscribed) continue;
        final previousQuote = _quotes[incomingSymbol];
        final incoming = BigInt.tryParse('${quote['version']}');
        final previous = BigInt.tryParse('${previousQuote?['version']}');
        if (incoming != null && previous != null && incoming < previous) {
          continue;
        }
        final time = epochMilliseconds(quote['time']);
        final oldTime = epochMilliseconds(previousQuote?['time']);
        if (incoming == null &&
            time != null &&
            oldTime != null &&
            time < oldTime) {
          continue;
        }
        final merged = <String, dynamic>{
          ...?previousQuote,
          for (final entry in quote.entries)
            if (entry.value != null ||
                entry.key == 'quoteStatus' ||
                entry.key == 'staleAt')
              entry.key: entry.value,
        };
        _quotes[incomingSymbol] = merged;
        if (incomingSymbol == _symbol) _tick = merged;
      }
    } else {
      final payload = _map(frame['payload']);
      final id = topic == _accountMetricsTopic
          ? payload['aid']
          : payload['accountId'];
      final legacyCopy =
          topic == copyExecutionsTopic && payload['accountType'] == null;
      if ('${id ?? ''}' != _accountId ||
          (!legacyCopy &&
              int.tryParse('${payload['accountType']}') != _accountType) ||
          (topic == copyExecutionsTopic && payload['schemaVersion'] != 3)) {
        return;
      }
      if (topic == _accountMetricsTopic) {
        final version = BigInt.tryParse('${payload['v']}');
        final previous = BigInt.tryParse('${_rawMetrics?['v']}');
        if (version == null ||
            version.isNegative ||
            (previous != null && version <= previous) ||
            epochMilliseconds(payload['t']) == null) {
          return;
        }
        _rawMetrics = payload;
        _metricsReceiptMono = _clock.elapsedMilliseconds;
        _metricsReceiptWall = DateTime.now().millisecondsSinceEpoch;
      } else {
        final eventId = '${payload['eventId'] ?? ''}';
        if (eventId.isEmpty || _seenEvents.contains(eventId)) return;
        _seenEvents.add(eventId);
        if (_seenEvents.length > 2000) _seenEvents.remove(_seenEvents.first);
        _events.add(Map<String, dynamic>.unmodifiable(frame));
      }
    }
    _scheduleExpiry();
    _emit();
  }

  bool _matchesReady(Map<String, dynamic> current) =>
      '${current['accountId'] ?? ''}' == _accountId &&
      int.tryParse('${current['accountType']}') == _accountType;
  bool _validAck(Map<String, dynamic> ack, String topic) {
    if (ack['op'] != 'ack' ||
        (ack['ackOp'] != null && ack['ackOp'] != 'subscribe') ||
        ack['topic'] != topic ||
        ack['rejected'] is! List ||
        ack['subscribed'] is! List) {
      return false;
    }
    final subscribed = (ack['subscribed'] as List)
        .map((value) => value is Map ? '${value['symbol'] ?? ''}' : '$value')
        .toList();
    if (topic == 'gts2.quote' && _acceptsPartialReadQuoteAcks) {
      return _acceptReadQuoteAck(
        ack,
        subscribed.map((symbol) => symbol.trim()).toList(),
      );
    }
    if ((ack['rejected'] as List).isNotEmpty) return false;
    if (topic == 'gts2.quote') {
      return ack['scope'] == 'symbols' &&
          subscribed.length == _watchSymbols.length &&
          subscribed.toSet().length == _watchSymbols.length &&
          subscribed.toSet().containsAll(_watchSymbols) &&
          ack['symbolCount'] == _watchSymbols.length;
    }
    if (topic == 'gts2.kline') {
      return ack['scope'] == 'symbols' &&
          subscribed.length == 1 &&
          subscribed.single == _symbol &&
          ack['symbolCount'] == 1;
    }
    return ack['scope'] == '' && subscribed.isEmpty && ack['symbolCount'] == 0;
  }

  bool _acceptReadQuoteAck(Map<String, dynamic> ack, List<String> subscribed) {
    final rejected = <String, String>{};
    for (final entry in ack['rejected'] as List) {
      final symbol = switch (entry) {
        final String value => value.trim(),
        final Map value => '${value['symbol'] ?? ''}'.trim(),
        _ => '',
      };
      if (symbol.isEmpty || rejected.containsKey(symbol)) {
        return false;
      }
      rejected[symbol] = entry is Map
          ? '${entry['code'] ?? ''}'.trim().toUpperCase()
          : '';
    }
    final accepted = subscribed.toSet();
    final accounted = {...accepted, ...rejected.keys};
    if (ack['scope'] != 'symbols' ||
        ack['symbolCount'] != subscribed.length ||
        accepted.length != subscribed.length ||
        accounted.length != accepted.length + rejected.length ||
        accounted.length != _watchSymbols.length ||
        !accounted.containsAll(_watchSymbols)) {
      return false;
    }
    if (accepted.isEmpty &&
        rejected.values.any(
          (code) =>
              code != 'QUOTE_NOT_AVAILABLE' && !_rejectedQuoteIsInvisible(code),
        )) {
      return false;
    }
    _subscribedReadQuotes = accepted;
    _rejectedReadQuotes = rejected.keys.toSet();
    if (accepted.isEmpty && rejected.values.every(_rejectedQuoteIsInvisible)) {
      _quoteSubscriptionErrorCode = 'NO_VISIBLE_SYMBOLS';
    }
    return true;
  }

  bool _rejectedQuoteIsInvisible(String code) => const {
    'SYMBOL_NOT_VISIBLE',
    'SYMBOL_NOT_FOUND',
    'NOT_FOUND',
    'NO_VISIBLE_SYMBOLS',
  }.contains(code);

  Future<Map<String, dynamic>> _request(Map<String, dynamic> frame) {
    final reqId = _nextId('${frame['op']}');
    final pending = Completer<Map<String, dynamic>>();
    _pending[reqId] = pending;
    return _sendForReply(pending, {
      ...frame,
      'reqId': reqId,
    }).whenComplete(() => _pending.remove(reqId));
  }

  Future<Map<String, dynamic>> _sendForReply(
    Completer<Map<String, dynamic>> reply,
    Map<String, dynamic> frame,
  ) {
    final waiting = reply.future.timeout(handshakeTimeout);
    try {
      _send(frame);
    } catch (error, stack) {
      if (!reply.isCompleted) reply.completeError(error, stack);
    }
    return waiting;
  }

  Future<void> _syncKline() {
    if (_klineSync != null) return _klineSync!;
    final connection = _connectionGeneration;
    final task = _applyKlineDemand(connection);
    _klineSync = task;
    return task.whenComplete(() {
      if (_klineSync == task) _klineSync = null;
    });
  }

  Future<void> _applyKlineDemand(int connection) async {
    while (_klinePeriod != null &&
        _confirmedKlinePeriod != _klinePeriod &&
        !klinePeriodUnavailable) {
      _assertOwner(connection);
      final period = _klinePeriod!, generation = _klineGeneration;
      final Map<String, dynamic> ack;
      try {
        ack = await _request({
          'op': 'subscribe',
          'topic': 'gts2.kline',
          'scope': 'symbols',
          'symbols': [_symbol],
          'periods': [period],
          'mode': 'json_debug',
        });
      } on _ContractException catch (failure) {
        if (!_periodRejections.contains(failure.code)) rethrow;
        _assertOwner(connection);
        if (generation != _klineGeneration || period != _klinePeriod) continue;
        // The correlated period rejection does not revoke the quote ACK.
        _unavailableKlinePeriod = period;
        _pendingKlineFrames.clear();
        _emit();
        return;
      }
      _assertOwner(connection);
      if (generation != _klineGeneration || period != _klinePeriod) continue;
      if (!_validAck(ack, 'gts2.kline')) {
        throw const _ContractException('K线订阅未得到完整确认');
      }
      if (ack['periods'] is List &&
          ((ack['periods'] as List).length != 1 ||
              (ack['periods'] as List).single != period)) {
        throw const _ContractException('K线确认周期不匹配');
      }
      _confirmedKlinePeriod = period;
      _acknowledged.add('gts2.kline');
      final buffered = List<Map<String, dynamic>>.from(_pendingKlineFrames);
      _pendingKlineFrames.clear();
      for (final frame in buffered) {
        _consumePush(frame);
      }
      _emit();
    }
  }

  void _send(Map<String, dynamic> frame) {
    if (!_ownsIdentity || _transport == null) {
      throw const ApiException('行情会话已失效');
    }
    _transport!.send(jsonEncode(frame));
  }

  String _nextId(String kind) =>
      'flutter-$kind-${++_requestId}-${_clock.elapsedMicroseconds}';
  void _assertOwner(int generation) {
    if (generation != _connectionGeneration || !_ownsIdentity) {
      throw const ApiException('账户或页面已改变，行情会话已失效', -2);
    }
  }

  void _noteServerTime(dynamic value) {
    final time = epochMilliseconds(value);
    if (time == null) return;
    final offset = (time - _clock.elapsedMilliseconds).toDouble();
    _serverOffset = _serverOffset == null
        ? offset
        : math.max(offset, _serverOffset!);
  }

  void _scheduleExpiry() {
    _expiry?.cancel();
    _expiry = null;
    if (!ready || nowMs <= 0) return;
    final times = <int>[];
    final staleAt = epochMilliseconds(_tick?['staleAt']);
    final quoteTime = epochMilliseconds(_tick?['time']);
    if (staleAt != null) {
      times.add(staleAt);
    } else if (_tick?['quoteStatus'] != 'live' &&
        quoteTime != null &&
        _quoteTimeoutSeconds != null &&
        _quoteTimeoutSeconds! >= 0) {
      times.add(quoteTime + (_quoteTimeoutSeconds! * 1000).floor());
    }
    final metricTime = epochMilliseconds(_rawMetrics?['t']);
    if (metricTime != null) {
      times.add(nowMs + _metricsMaxAgeMs - _metricsAge(metricTime));
    }
    final future = times.where((value) => value >= nowMs).toList()..sort();
    if (future.isEmpty) return;
    _expiry = Timer(
      Duration(milliseconds: math.max(1, future.first - nowMs + 20)),
      () {
        _emit();
        _scheduleExpiry();
      },
    );
  }

  void _onDisconnected(int generation, String reason, {String? quoteCode}) {
    if (generation != _connectionGeneration || _disposed || _paused) return;
    error = reason;
    _quoteSubscriptionErrorCode = _acceptsPartialReadQuoteAcks
        ? quoteCode
        : null;
    _shutdownTransport();
    _emit();
    _scheduleRetry();
  }

  void _scheduleRetry() {
    if (_disposed ||
        _paused ||
        !_ownsIdentity ||
        !_hasDemand ||
        _retry != null ||
        _reconnectAttempts >= 10) {
      return;
    }
    final delay = math.min(30, math.pow(2, _reconnectAttempts).toInt());
    _reconnectAttempts++;
    _retry = Timer(Duration(seconds: delay), () {
      _retry = null;
      if (_disposed || _paused) return;
      unawaited(_resumeDemand().catchError((Object _) {}));
    });
  }

  bool _realtimeWasSuspended = false;

  void _onIdentityChange() {
    if (state.realtimeSuspended) {
      if (_realtimeWasSuspended) return;
      _realtimeWasSuspended = true;
      _reconnectAfterIdentityChange();
      return;
    }
    if (_realtimeWasSuspended) {
      _realtimeWasSuspended = false;
      if (_privateRead || _demand == _Gts2Demand.trade) {
        close();
      } else {
        _reconnectAfterIdentityChange();
      }
      return;
    }
    if (_sessionOwner == state.api.sessionGeneration &&
        _apiBase == state.api.apiBaseUrl) {
      if (_token == state.api.token) return;
      _token = state.api.token;
      if (_disposed || _paused || !_hasDemand) return;
      if (_ready && _formal) {
        if (!_refreshingAuth) {
          unawaited(_refreshAuth(_connectionGeneration));
        }
      } else {
        _reconnectAfterIdentityChange();
      }
      return;
    }
    _sessionOwner = state.api.sessionGeneration;
    _apiBase = state.api.apiBaseUrl;
    _token = state.api.token;
    if (_privateRead ||
        (_demand == _Gts2Demand.quotes && !resumeQuotesOnIdentityChange)) {
      // 当前页面会在重新读取新账户的数据后声明只读需求。
      close();
      return;
    }
    _reconnectAfterIdentityChange();
  }

  void _reconnectAfterIdentityChange() {
    _connectionGeneration++;
    _connecting = null;
    _retry?.cancel();
    _retry = null;
    if (_quoteSubscriptionErrorCode != null) error = null;
    _quoteSubscriptionErrorCode = null;
    _shutdownTransport();
    _emit();
    if (!_paused &&
        !_disposed &&
        !state.realtimeSuspended &&
        state.platform == 'GTS2' &&
        _hasDemand) {
      unawaited(_resumeDemand().catchError((Object _) {}));
    }
  }

  Future<void> _refreshAuth(int generation) async {
    _refreshingAuth = true;
    _emit();
    try {
      while (generation == _connectionGeneration && ready) {
        final token = _token;
        final ticket = _map(
          await state.api.post('/violet/quotepush/ws-ticket', {}),
        );
        _assertOwner(generation);
        if (token != _token) continue;
        final value = '${ticket['ticket'] ?? ''}';
        if (value.isEmpty) {
          throw const _ContractException('账户重新校准缺少有效的行情凭证');
        }
        final ack = await _request({'op': 'auth.refresh', 'ticket': value});
        _assertOwner(generation);
        if (!_matchesReady(_map(ack['currentAccount']))) {
          throw const _ContractException('行情认证确认的账户号或账户类型不匹配');
        }
        if (token == _token) return;
      }
    } catch (_) {
      _onDisconnected(generation, '行情账户认证刷新失败');
    } finally {
      if (generation == _connectionGeneration) {
        _refreshingAuth = false;
        _emit();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _paused = true;
      _connectionGeneration++;
      _connecting = null;
      _retry?.cancel();
      _retry = null;
      _shutdownTransport();
      _emit();
    } else {
      final wasPaused = _paused;
      _paused = false;
      if (wasPaused &&
          !_disposed &&
          _hasDemand &&
          this.state.platform == 'GTS2') {
        unawaited(_resumeDemand().catchError((Object _) {}));
      }
    }
  }

  void close() {
    _symbol = '';
    _watchSymbols = [];
    _demand = _Gts2Demand.trade;
    _reconnectAttempts = 0;
    _clearKlineDemand();
    _connectionGeneration++;
    _connecting = null;
    _retry?.cancel();
    _retry = null;
    if (_quoteSubscriptionErrorCode != null) error = null;
    _quoteSubscriptionErrorCode = null;
    _shutdownTransport();
    _emit();
  }

  void _shutdownTransport() {
    _ready = false;
    _refreshingAuth = false;
    _tick = null;
    _quotes.clear();
    _subscribedReadQuotes.clear();
    _rejectedReadQuotes.clear();
    _klineBars.clear();
    _confirmedKlinePeriod = null;
    _unavailableKlinePeriod = null;
    _pendingKlineFrames.clear();
    _klineSync = null;
    _rawMetrics = null;
    _serverOffset = null;
    _acknowledged.clear();
    _buffered.clear();
    _seenEvents.clear();
    _heartbeat?.cancel();
    _heartbeat = null;
    _expiry?.cancel();
    _expiry = null;
    final subscription = _subscription;
    _subscription = null;
    if (subscription != null) unawaited(subscription.cancel());
    final transport = _transport;
    _transport = null;
    if (transport != null) {
      unawaited(transport.close().catchError((Object _) {}));
    }
    if (_hello != null && !_hello!.isCompleted) {
      _hello!.completeError(const ApiException('行情连接已结束'));
    }
    _hello = null;
    for (final pending in _pending.values) {
      if (!pending.isCompleted) {
        pending.completeError(const ApiException('行情连接已结束'));
      }
    }
    _pending.clear();
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _resumeDemand() => _hasDemand
      ? _startDemand(List.from(_watchSymbols), _demand)
      : Future.value();

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _connectionGeneration++;
    state.removeListener(_onIdentityChange);
    WidgetsBinding.instance.removeObserver(this);
    _retry?.cancel();
    _shutdownTransport();
    _clock.stop();
    unawaited(_events.close());
    super.dispose();
  }

  static Map<String, dynamic> _map(dynamic value) =>
      value is Map ? Map<String, dynamic>.from(value) : {};
  static int? epochMilliseconds(dynamic value) {
    final parsed = num.tryParse('$value');
    if (parsed == null || !parsed.isFinite || parsed <= 0) return null;
    return (parsed < 1000000000000 ? parsed * 1000 : parsed).floor();
  }

  static Map<String, dynamic> normalizeQuote(Map<String, dynamic> payload) => {
    'symbol': payload['s'] ?? payload['symbol'],
    'bid': payload['b'] ?? payload['bid'],
    'ask': payload['a'] ?? payload['ask'],
    'price': payload['p'] ?? payload['price'],
    'spread': payload['sp'] ?? payload['spread'],
    'priceMode': payload['pm'] ?? payload['priceMode'],
    'time': payload['t'] ?? payload['time'],
    'timestamp': payload['t'] ?? payload['time'],
    'version': payload['v'] ?? payload['version'],
    'quoteStatus':
        [
          'live',
          'stale',
          'unavailable',
        ].contains(payload['qs'] ?? payload['quoteStatus'])
        ? payload['qs'] ?? payload['quoteStatus']
        : null,
    'staleAt': payload['sa'] ?? payload['staleAt'],
    'realtime_quote': true,
  };

  static List<Map<String, dynamic>> normalizeKlineFrame(
    Map<String, dynamic> frame,
  ) {
    if (frame['topic'] != 'gts2.kline') return [];
    final payload = _map(frame['payload'] ?? frame['data']);
    final root = payload.isEmpty ? frame : payload;
    final period =
        '${root['period'] ?? root['pd'] ?? root['p'] ?? frame['period'] ?? frame['pd'] ?? frame['p'] ?? ''}';
    final raw =
        root['bars'] ?? root['klines'] ?? root['bar'] ?? root['kline'] ?? root;
    final bars = raw is List ? raw : [raw];
    return bars
        .whereType<Map>()
        .map((rawBar) {
          final bar = _map(rawBar),
              values = [
                't',
                'o',
                'h',
                'l',
                'c',
              ].map((key) => num.tryParse('${rawBar[key]}')).toList();
          if (values.any((value) => value == null || !value.isFinite) ||
              values.first! <= 0) {
            return null;
          }
          final volume = num.tryParse('${bar['v']}');
          final symbol =
              '${bar['symbol'] ?? bar['s'] ?? root['symbol'] ?? root['s'] ?? frame['symbol'] ?? frame['s'] ?? ''}';
          if (period.isEmpty || symbol.isEmpty) return null;
          return <String, dynamic>{
            ...bar,
            't': values.first!.toInt(),
            'symbol': symbol,
            'period': period,
            'v': volume != null && volume.isFinite ? bar['v'] : '0',
            'version':
                root['version'] ?? root['v'] ?? frame['version'] ?? frame['v'],
          };
        })
        .whereType<Map<String, dynamic>>()
        .toList();
  }
}
