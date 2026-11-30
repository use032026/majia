import 'dart:async';
import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' show parseFragment;
import 'package:http/http.dart' as http;
import 'package:s86_market/src/chart/market_chart.dart';
import 'package:s86_market/src/guest/guest_market_data.dart';
import 'package:s86_market/src/market_data.dart';

/// The S86 GTS2 reference market and news API for anonymous sessions.
final class S86GuestMarketApi implements GuestMarketApi {
  S86GuestMarketApi({
    required Uri baseUri,
    required String packageName,
    required String deviceId,
    String locale = 'zh-CN',
    String timezone = 'Asia/Shanghai',
    http.Client? client,
    Duration timeout = const Duration(seconds: 12),
  }) : _baseUri = _validateBaseUri(baseUri),
       _packageName = packageName.trim(),
       _deviceId = deviceId.trim(),
       _locale = locale,
       _timezone = timezone,
       _timeout = timeout,
       _client = client ?? http.Client(),
       _ownsClient = client == null {
    if (_packageName.isEmpty || _deviceId.isEmpty) {
      throw ArgumentError('S86 guest package name and install ID are required');
    }
    if (_timeout <= Duration.zero) {
      throw ArgumentError('S86 guest request timeout must be positive');
    }
  }

  static const _quoteRoot = '/violet/quotepush/quote';
  static const _newsRoot = '/violet/api/content/news';
  static const _loginPath = '/violet/api/account/login';
  static const _ticketPath = '/violet/quotepush/ws-ticket';
  static const _socketPath = '/violet/quotepush/ws';
  static const _snapshotBatch = 40;

  final Uri _baseUri;
  final String _packageName;
  final String _deviceId;
  final String _locale;
  final String _timezone;
  final Duration _timeout;
  final http.Client _client;
  final bool _ownsClient;
  final _activeRequests = <Completer<void>>{};
  _GuestSession? _session;
  Future<_GuestSession>? _loginInFlight;
  bool _closed = false;

  @override
  Future<GuestCatalogPage> fetchCatalog({String? cursor}) async {
    final data = await _read('$_quoteRoot/symbols', {
      'platform': 'gts2',
      'category': 'all',
      'limit': '20',
      if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
    });
    final instruments = <String, GuestInstrument>{};
    for (final row in _rows(data['symbols'])) {
      final symbol = _text(row['symbol']);
      if (symbol.isEmpty) continue;
      final name = _firstText([
        row['displayName'],
        row['display_name'],
        row['name'],
        row['alias'],
      ]);
      final digits = int.tryParse('${row['digits']}');
      instruments[symbol] = GuestInstrument(
        symbol: symbol,
        name: name.isEmpty ? symbol : name,
        priceDigits: digits != null && digits >= 0 && digits <= 20 ? digits : 3,
      );
    }
    final cursorValue = data['nextCursor'];
    return GuestCatalogPage(
      instruments: List.unmodifiable(instruments.values),
      nextCursor: cursorValue is String && cursorValue.isNotEmpty
          ? cursorValue
          : null,
    );
  }

  @override
  Future<Map<String, GuestQuote>> fetchQuotes(List<String> symbols) async {
    final requested = symbols.where((symbol) => symbol.isNotEmpty).toSet();
    final output = <String, GuestQuote>{};
    for (var start = 0; start < requested.length; start += _snapshotBatch) {
      final batch = requested.skip(start).take(_snapshotBatch).toSet();
      final data = await _read('$_quoteRoot/snapshot', {
        'symbols': batch.join(','),
        'accountMode': 'reference',
        'include': 'points',
        'pointsLimit': '24',
      });
      final rejected = {
        for (final row in _rows(data['rejected'] ?? const []))
          _text(row['symbol']),
      };
      for (final row in _rows(data['items'])) {
        final snapshot = row.containsKey('snapshot') ? row['snapshot'] : row;
        final meta = row['meta'];
        final fields = <String, Object?>{
          if (meta is Map<String, Object?>) ...meta,
          if (snapshot is Map<String, Object?>) ...snapshot,
        };
        final symbol = _text(fields['symbol']);
        if (batch.contains(symbol) && !rejected.contains(symbol)) {
          output[symbol] = GuestQuote.fromJson(fields, symbol: symbol);
        }
      }
    }
    return Map.unmodifiable(output);
  }

  @override
  Future<List<MarketCandle>> fetchCandles(
    String symbol,
    MarketPeriod period,
  ) async {
    final periodCode = switch (period) {
      MarketPeriod.fiveMinutes => 'M5',
      MarketPeriod.oneHour => 'H1',
      MarketPeriod.oneDay => 'D1',
    };
    final data = await _read('$_quoteRoot/klines', {
      'symbol': symbol,
      'period': periodCode,
      'limit': '300',
    });
    if (data['symbol'] != symbol || data['period'] != periodCode) {
      throw const S86GuestApiException('K 线结果与请求的品种或周期不一致');
    }
    final candles = <int, MarketCandle>{};
    for (final row in _rows(data['klines'])) {
      final time = _number(row['t']);
      final open = _number(row['o']);
      final high = _number(row['h']);
      final low = _number(row['l']);
      final close = _number(row['c']);
      if (time == null ||
          time < 1 ||
          time > 8640000000000000 ||
          open == null ||
          high == null ||
          low == null ||
          close == null ||
          high < open ||
          high < close ||
          low > open ||
          low > close) {
        continue;
      }
      final milliseconds = time.toInt();
      candles[milliseconds] = MarketCandle(
        time: DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true),
        open: open,
        high: high,
        low: low,
        close: close,
      );
    }
    final ordered = candles.values.toList()
      ..sort((a, b) => a.time.compareTo(b.time));
    return List.unmodifiable(ordered);
  }

  @override
  Future<List<GuestNewsArticle>> fetchNews() async {
    final data = await _read('$_newsRoot/list', {
      'offset': '0',
      'limit': '20',
      'lang': _newsLocale,
    });
    final articles = <String, GuestNewsArticle>{};
    for (final row in _rows(data['list'])) {
      final id = _newsId(row['id']);
      if (id.isNotEmpty && _text(row['title']).isNotEmpty) {
        articles[id] = _article(id, row);
      }
    }
    return List.unmodifiable(articles.values);
  }

  @override
  Future<GuestNewsArticle> fetchNewsDetail(String id) async {
    final safeId = _newsId(id);
    if (safeId.isEmpty) {
      throw const S86GuestApiException('资讯编号无效');
    }
    final data = await _read('$_newsRoot/${Uri.encodeComponent(safeId)}', {
      'lang': _newsLocale,
    });
    if (_text(data['title']).isEmpty) {
      throw const S86GuestApiException('未收到资讯详情');
    }
    return _article(safeId, data);
  }

  /// Issues a fresh, short-lived WebSocket URL for the anonymous quote stream.
  Future<Uri> createQuoteTicket() async {
    final data = await _authorizedRequest('POST', _ticketPath, body: const {});
    final ticket = _text(data['ticket']);
    if (ticket.isEmpty) {
      throw const S86GuestApiException('未收到行情连接凭证');
    }
    final path = _text(data['wsPath']);
    final parsed = Uri.tryParse(path.isEmpty ? _socketPath : path);
    if (parsed == null || parsed.hasFragment || parsed.userInfo.isNotEmpty) {
      throw const S86GuestApiException('行情连接地址无效');
    }
    final target = !parsed.hasScheme && !parsed.hasAuthority
        ? _resolve(parsed.toString()).replace(scheme: 'wss')
        : parsed.scheme == 'https'
        ? parsed.replace(scheme: 'wss')
        : parsed;
    if (target.scheme != 'wss' ||
        target.host != _baseUri.host ||
        (target.hasPort ? target.port : 443) != _baseUri.port) {
      throw const S86GuestApiException('行情连接地址不属于当前服务环境');
    }
    return target.replace(
      queryParameters: {...target.queryParametersAll, 'ticket': ticket},
    );
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _session = null;
    for (final abort in _activeRequests) {
      if (!abort.isCompleted) abort.complete();
    }
    if (_ownsClient) _client.close();
  }

  String get _newsLocale => _locale == 'zh-TW' ? 'zh-Hant' : _locale;

  String get _languageHeader => _locale == 'zh-CN' ? 'zh-Hans' : _newsLocale;

  Future<Map<String, Object?>> _read(String path, Map<String, String> query) =>
      _authorizedRequest('GET', path, query: query);

  Future<Map<String, Object?>> _authorizedRequest(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? body,
  }) async {
    final session = await _ensureSession();
    try {
      return await _request(
        method,
        path,
        query: query,
        body: body,
        session: session,
      );
    } on _GuestUnauthorized {
      if (identical(_session, session)) _session = null;
    }
    final refreshed = await _ensureSession();
    try {
      return await _request(
        method,
        path,
        query: query,
        body: body,
        session: refreshed,
      );
    } on _GuestUnauthorized {
      if (identical(_session, refreshed)) _session = null;
      throw const S86GuestApiException('游客会话已失效，请重试');
    }
  }

  Future<_GuestSession> _ensureSession() async {
    if (_closed) throw const S86GuestApiException('游客行情连接已关闭');
    final existing = _session;
    if (existing != null) return existing;
    final active = _loginInFlight;
    if (active != null) return active;

    final login = _login();
    _loginInFlight = login;
    try {
      return await login;
    } finally {
      if (identical(_loginInFlight, login)) _loginInFlight = null;
    }
  }

  Future<_GuestSession> _login() async {
    final Map<String, Object?> data;
    try {
      data = await _request(
        'POST',
        _loginPath,
        body: {'device_id': _deviceId, 'app_id': 1, 'platform': 'h5'},
      );
    } on _GuestUnauthorized {
      throw const S86GuestApiException('游客身份验证失败');
    }
    final token = _text(data['token']);
    if (data['user_id'] != 'anonymous' || token.isEmpty) {
      throw const S86GuestApiException('未收到有效的游客身份');
    }
    final platform = _text(data['transaction_platform']);
    if (platform.isNotEmpty && platform.toUpperCase() != 'GTS2') {
      throw const S86GuestApiException('当前环境未提供 GTS2 游客行情');
    }
    if (_closed) throw const S86GuestApiException('游客行情连接已关闭');
    final session = _GuestSession(token);
    _session = session;
    return session;
  }

  Future<Map<String, Object?>> _request(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? body,
    _GuestSession? session,
  }) async {
    if (_closed) throw const S86GuestApiException('游客行情连接已关闭');
    final endpoint = _resolve(path);
    final abort = Completer<void>();
    final request =
        http.AbortableRequest(
            method,
            query == null ? endpoint : endpoint.replace(queryParameters: query),
            abortTrigger: abort.future,
          )
          ..followRedirects = false
          ..headers.addAll({
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'x-request-id': _deviceId,
            'x-language': _languageHeader,
            'x-platform': 'h5',
            'x-pkg-name': _packageName,
            'X-Client-Timezone': _timezone,
            if (session != null) 'Authorization': session.token,
          });
    if (body != null) request.body = jsonEncode(body);
    _activeRequests.add(abort);
    try {
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(
            _timeout,
            onTimeout: () {
              if (!abort.isCompleted) abort.complete();
              throw const S86GuestApiException('游客行情请求超时');
            },
          );
      if (_closed) throw const S86GuestApiException('游客行情连接已关闭');
      if (response.statusCode == 401) throw const _GuestUnauthorized();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw S86GuestApiException('游客服务请求失败（HTTP ${response.statusCode}）');
      }
      final envelope = _object(jsonDecode(utf8.decode(response.bodyBytes)));
      final code = int.tryParse('${envelope['code']}');
      if (code == 401) throw const _GuestUnauthorized();
      if (code != 0) throw const S86GuestApiException('游客服务返回请求失败');
      return _object(envelope['data']);
    } on http.ClientException {
      throw const S86GuestApiException('游客行情网络连接失败');
    } on FormatException {
      throw const S86GuestApiException('游客服务返回的数据无法读取');
    } finally {
      _activeRequests.remove(abort);
    }
  }

  Uri _resolve(String path) =>
      Uri.parse('$_baseUri${path.startsWith('/') ? '' : '/'}$path');

  static Uri _validateBaseUri(Uri uri) {
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw ArgumentError('S86 guest API requires a valid HTTPS base URL');
    }
    return uri.replace(path: uri.path.replaceFirst(RegExp(r'/+$'), ''));
  }
}

final class S86GuestApiException implements Exception {
  const S86GuestApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

final class _GuestUnauthorized implements Exception {
  const _GuestUnauthorized();
}

final class _GuestSession {
  const _GuestSession(this.token);

  final String token;
}

Map<String, Object?> _object(Object? input) {
  if (input is Map<String, Object?>) return input;
  throw const S86GuestApiException('游客服务返回的数据格式不正确');
}

Iterable<Map<String, Object?>> _rows(Object? input) {
  if (input is List<Object?>) return input.whereType<Map<String, Object?>>();
  throw const S86GuestApiException('游客服务返回的列表格式不正确');
}

String _text(Object? input) => input is String ? input.trim() : '';

String _firstText(Iterable<Object?> values) =>
    values.map(_text).where((value) => value.isNotEmpty).firstOrNull ?? '';

double? _number(Object? input) {
  final value = input is num ? input.toDouble() : double.tryParse(_text(input));
  return value?.isFinite == true ? value : null;
}

String _newsId(Object? input) {
  final value = input is num ? '$input' : _text(input);
  if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]*$').hasMatch(value)) return '';
  if (input is double && input.isFinite && input == input.truncateToDouble()) {
    return '${input.toInt()}';
  }
  return value;
}

GuestNewsArticle _article(String id, Map<String, Object?> data) {
  final timestamp = _number(data['publish_time']);
  final milliseconds = timestamp == null
      ? null
      : timestamp > 1000000000000
      ? timestamp
      : timestamp * 1000;
  return GuestNewsArticle(
    id: id,
    title: _text(data['title']),
    summary: _plainText(_firstText([data['summary'], data['description']])),
    content: _plainText(_text(data['content'])),
    publishedAt:
        milliseconds != null &&
            milliseconds >= 1 &&
            milliseconds <= 8640000000000000
        ? DateTime.fromMillisecondsSinceEpoch(milliseconds.toInt(), isUtc: true)
        : null,
  );
}

String _plainText(String source) {
  if (source.isEmpty) return '';
  final fragment = parseFragment(source);
  for (final element in fragment.querySelectorAll(
    'script, style, noscript, template, iframe, object, svg, math',
  )) {
    element.remove();
  }
  for (final element in fragment.querySelectorAll(
    'br, p, div, li, blockquote, h1, h2, h3, h4, h5, h6',
  )) {
    element.append(dom.Text('\n'));
  }
  return (fragment.text ?? '')
      .split('\n')
      .map((line) => line.replaceAll(RegExp(r'\s+'), ' ').trim())
      .where((line) => line.isNotEmpty)
      .join('\n');
}
