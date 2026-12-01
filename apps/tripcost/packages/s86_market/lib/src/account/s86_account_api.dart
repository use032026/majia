import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 's86_account_data.dart';

/// Customer authentication and account-scoped reads for the S86 internal host.
final class S86RestAccountApi implements S86AccountApi {
  S86RestAccountApi({
    required Uri baseUri,
    required String packageName,
    required String deviceId,
    required String passwordSecret,
    String locale = 'zh-CN',
    String timezone = 'Asia/Shanghai',
    http.Client? client,
    Duration timeout = const Duration(seconds: 12),
  }) : _baseUri = _validateBaseUri(baseUri),
       _packageName = _requiredConfig(packageName.trim()),
       _deviceId = _requiredConfig(deviceId.trim()),
       _passwordSecret = passwordSecret,
       _language = switch (locale) {
         'zh-CN' => 'zh-Hans',
         'zh-TW' => 'zh-Hant',
         _ => locale,
       },
       _timezone = timezone,
       _timeout = _validateTimeout(timeout),
       _client = client ?? http.Client(),
       _ownsClient = client == null;

  static const _loginPath = '/violet/api/account/login';
  static const _logoutPath = '/violet/api/user/logout';
  static const _accountsPath = '/violet/api/transaction/accounts';
  static const _ordersPath = '/violet/api/transaction/orders';
  static const _platforms = {'GTS2', 'MT5'};

  final Uri _baseUri;
  final String _packageName;
  final String _deviceId;
  final String _passwordSecret;
  final String _language;
  final String _timezone;
  final Duration _timeout;
  final http.Client _client;
  final bool _ownsClient;
  final _activeRequests = <Completer<void>>{};
  bool _closed = false;

  @override
  Future<S86Session> login(S86Login login) async {
    final identifier = login.identifier.trim();
    final dialingCode = login.dialingCode.trim();
    if (identifier.isEmpty ||
        login.password.isEmpty ||
        (login.kind == S86LoginKind.phone && dialingCode.isEmpty)) {
      throw const S86AccountException('请填写完整的登录信息');
    }
    if (_passwordSecret.isEmpty) {
      throw const S86AccountException('当前内测包缺少 S86 登录配置');
    }

    final identity = switch (login.kind) {
      S86LoginKind.email => {
        'login_type': 1,
        'email': identifier.toLowerCase(),
      },
      S86LoginKind.phone => {
        'login_type': 0,
        'tel': identifier,
        'tel_area_code': dialingCode,
      },
      S86LoginKind.customerNumber => {
        'login_type': 4,
        'customer_number': identifier,
      },
    };
    final passwordHash = Hmac(
      sha256,
      utf8.encode(_passwordSecret),
    ).convert(utf8.encode(login.password)).toString();
    final data = _object(
      await _request(
        'POST',
        _loginPath,
        body: {
          ...identity,
          'password': passwordHash,
          'device_id': _deviceId,
          'app_id': 1,
          'platform': 'h5',
        },
      ),
    );
    if (data['need_select_account'] == true) {
      throw const S86AccountException('请使用客户账号登录以选择交易账户');
    }
    final status = _integer(data['user_status']);
    if (status == 4) {
      throw const S86AccountException('客户账户正在审核');
    }
    if (const {1, 2, 3, 5}.contains(status)) {
      throw const S86AccountException('客户账户当前不可用');
    }
    return _sessionFrom(data);
  }

  @override
  Future<List<S86Account>> listAccounts(S86Session session) async {
    final data = _object(
      await _request('GET', _accountsPath, session: session),
    );
    final result = <S86Account>[];
    for (final row in _rows(data['accounts'])) {
      if (_platform(row['platform']) != session.platform) continue;
      _verifyAccountOwner(row, session);
      result.add(_accountFrom(row));
    }
    return List.unmodifiable(result);
  }

  @override
  Future<S86Account> currentAccount(S86Session session) async {
    final data = _object(
      await _request('GET', '$_accountsPath/current', session: session),
    );
    final account = _accountFrom(data);
    if (!_accountBelongsTo(data, session) ||
        !account.isCurrent ||
        !session.matches(account)) {
      throw const S86SessionExpired();
    }
    return account;
  }

  @override
  Future<S86Session> switchAccount(
    S86Session session,
    S86Account account,
  ) async {
    if (session.matches(account)) return session;
    final selection = account.selection;
    if (account.platform != session.platform ||
        _identifier(selection['id']) != account.id ||
        _integer(selection['type']) != account.type ||
        _platform(selection['platform']) != account.platform) {
      throw const S86AccountException('无法确认要切换的交易账户');
    }
    _verifyAccountOwner(selection, session);

    final data = _object(
      await _request(
        'POST',
        '$_accountsPath/switch',
        session: session,
        body: {
          'account': selection,
          'app_id': 1,
          'platform': 'h5',
          'login_type': 0,
        },
      ),
    );
    final replacement = _sessionFrom({
      ...data,
      'user_id': data['user_id'] ?? session.userId,
      'transaction_account': data['transaction_account'] ?? account.id,
      'transaction_account_type':
          data['transaction_account_type'] ?? account.type,
      'transaction_platform': data['transaction_platform'] ?? account.platform,
    });
    if (replacement.userId != session.userId || !replacement.matches(account)) {
      throw const S86AccountException('切换响应与所选账户不一致，请重新登录');
    }
    return replacement;
  }

  @override
  Future<void> logout(S86Session session) async {
    await _request('POST', _logoutPath, session: session, body: const {});
  }

  @override
  Future<S86OrderPage> positions(
    S86Session session, {
    required int offset,
    int limit = 20,
  }) => _orders(session, offset: offset, limit: limit, historical: false);

  @override
  Future<S86OrderPage> history(
    S86Session session, {
    required int offset,
    int limit = 20,
  }) => _orders(session, offset: offset, limit: limit, historical: true);

  Future<S86OrderPage> _orders(
    S86Session session, {
    required int offset,
    required int limit,
    required bool historical,
  }) async {
    if (offset < 0 || limit < 1 || limit > 100) {
      throw ArgumentError('Invalid account order page');
    }
    final parameters = {
      'account_id': session.accountId,
      'account_type': session.accountType,
      'offset': offset,
      'limit': limit,
    };
    final data = _object(
      historical
          ? await _request(
              'POST',
              '$_ordersPath/history/list',
              session: session,
              body: parameters,
            )
          : await _request(
              'GET',
              '$_ordersPath/position/list',
              session: session,
              query: parameters.map((key, value) => MapEntry(key, '$value')),
            ),
    );
    final rows = _rows(data['orders'] ?? data['deals'] ?? data['list']);
    final orders = [
      for (final row in rows) _orderFrom(row, historical: historical),
    ];
    final count = _integer(data['count']);
    if (count == null || count < 0 || count < orders.length) {
      throw const S86AccountException('订单分页数据格式不正确');
    }
    return S86OrderPage(orders: List.unmodifiable(orders), count: count);
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    for (final abort in _activeRequests) {
      if (!abort.isCompleted) abort.complete();
    }
    if (_ownsClient) _client.close();
  }

  Future<Object?> _request(
    String method,
    String path, {
    S86Session? session,
    Map<String, String>? query,
    Map<String, Object?>? body,
  }) async {
    if (_closed) throw const S86AccountException('客户服务连接已关闭');
    if (session != null && !_validSession(session)) {
      throw const S86SessionExpired();
    }
    final endpoint = Uri.parse('$_baseUri$path');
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
            'x-language': _language,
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
              throw const S86AccountException('客户服务请求超时');
            },
          );
      if (_closed) throw const S86AccountException('客户服务连接已关闭');
      final status = response.statusCode;
      if ((status == 401 || status == 402) && session != null) {
        throw const S86SessionExpired();
      }
      if (status < 200 || status >= 300) {
        throw S86AccountException('客户服务请求失败（HTTP $status）');
      }
      final envelope = _object(jsonDecode(utf8.decode(response.bodyBytes)));
      final code = _integer(envelope['code']);
      if (session != null && const {401, 402, 110016}.contains(code)) {
        throw const S86SessionExpired();
      }
      if (code != 0) {
        throw S86AccountException(
          path == _loginPath ? '登录失败，请检查登录信息' : '客户服务返回请求失败',
        );
      }
      return envelope['data'];
    } on http.ClientException {
      throw const S86AccountException('客户服务网络连接失败');
    } on FormatException {
      throw const S86AccountException('客户服务返回的数据无法读取');
    } finally {
      _activeRequests.remove(abort);
    }
  }

  static bool _validSession(S86Session session) =>
      _validToken(session.token) &&
      session.userId.isNotEmpty &&
      session.userId != 'anonymous' &&
      session.accountId.isNotEmpty &&
      session.accountType >= 0 &&
      _platforms.contains(session.platform);

  static S86Session _sessionFrom(Map<String, Object?> data) {
    final session = S86Session(
      token: _text(data['token']),
      userId: _identifier(data['user_id']),
      accountId: _identifier(data['transaction_account']),
      accountType: _integer(data['transaction_account_type']) ?? -1,
      platform: _platform(data['transaction_platform']),
    );
    if (!_validSession(session)) {
      throw const S86AccountException('未收到有效的客户和交易账户身份');
    }
    return session;
  }

  static S86Account _accountFrom(Map<String, Object?> row) {
    final id = _identifier(row['id']);
    final type = _integer(row['type']);
    final platform = _platform(row['platform']);
    if (id.isEmpty ||
        type == null ||
        type < 0 ||
        !_platforms.contains(platform)) {
      throw const S86AccountException('交易账户数据格式不正确');
    }
    final label = _text(row['label']);
    return S86Account(
      id: id,
      type: type,
      platform: platform,
      name: label.isEmpty ? _text(row['name']) : label,
      isCurrent: row['is_current'] == true,
      selection: Map.unmodifiable(row),
    );
  }

  static void _verifyAccountOwner(
    Map<String, Object?> row,
    S86Session session,
  ) {
    if (!_accountBelongsTo(row, session)) {
      throw const S86AccountException('交易账户与当前客户身份不一致');
    }
  }

  static bool _accountBelongsTo(Map<String, Object?> row, S86Session session) =>
      row['user_id'] == null || _identifier(row['user_id']) == session.userId;

  static S86Order _orderFrom(
    Map<String, Object?> row, {
    required bool historical,
  }) {
    final id = _identifier(
      historical
          ? row['order_id'] ?? row['order_number'] ?? row['order_no']
          : row['position_id'],
    );
    final symbol = _text(row['symbol']);
    if (id.isEmpty || symbol.isEmpty) {
      throw const S86AccountException('订单缺少编号或品种');
    }
    final direction = _integer(row['direction']);
    return S86Order(
      id: id,
      symbol: symbol,
      direction: direction == 0 || direction == 1 ? direction : null,
      lots: _decimal(row['lots']),
      openPrice: _orderPrice(row, 'open_price', 'left'),
      currentPrice: historical
          ? _decimal(row['current_price'])
          : _orderPrice(row, 'current_price', 'right'),
      closePrice: historical
          ? _orderPrice(row, 'close_price', 'right')
          : _decimal(row['close_price']),
      profit: _decimal(row['profit'] ?? row['pnl']),
      openedAt: _date(row['open_time'] ?? row['created_time']),
      closedAt: _date(row['close_time']),
    );
  }

  static Uri _validateBaseUri(Uri uri) {
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw ArgumentError('S86 account API requires a valid HTTPS base URL');
    }
    return uri.replace(path: uri.path.replaceFirst(RegExp(r'/+$'), ''));
  }

  static String _requiredConfig(String value) {
    if (value.isEmpty) {
      throw ArgumentError(
        'S86 customer authentication configuration is missing',
      );
    }
    return value;
  }

  static Duration _validateTimeout(Duration duration) {
    if (duration <= Duration.zero) {
      throw ArgumentError('S86 account request timeout must be positive');
    }
    return duration;
  }
}

Map<String, Object?> _object(Object? value) {
  if (value is Map<String, Object?>) return value;
  throw const S86AccountException('客户服务返回的数据格式不正确');
}

Iterable<Map<String, Object?>> _rows(Object? value) {
  if (value is List<Object?>) return value.map(_object);
  throw const S86AccountException('客户服务返回的列表格式不正确');
}

String _text(Object? value) => value is String ? value.trim() : '';

String _identifier(Object? value) => switch (value) {
  final int number when number >= 0 => '$number',
  final String text => text.trim(),
  _ => '',
};

int? _integer(Object? value) => switch (value) {
  final int number => number,
  final double number
      when number.isFinite && number == number.truncateToDouble() =>
    number.toInt(),
  _ => int.tryParse(_text(value)),
};

String _platform(Object? value) => _text(value).toUpperCase();

bool _validToken(String token) =>
    token.isNotEmpty && !token.contains(RegExp(r'[\x00-\x1f\x7f]'));

String? _decimal(Object? value) {
  final text = value is num ? '$value' : _text(value);
  final number = double.tryParse(text);
  return number?.isFinite == true ? text : null;
}

String? _orderPrice(
  Map<String, Object?> row,
  String field,
  String fallbackSide,
) {
  final direct = _decimal(row[field]);
  if (direct != null) return direct;
  if (field == 'close_price') {
    final closing = _decimal(row['price']);
    if (closing != null) return closing;
  }
  final pair = row['price_pair'];
  if (pair is! Map<String, Object?>) return null;
  for (final side in ['left', 'right']) {
    if (pair['${side}_type'] != field) continue;
    final price = _decimal(pair[side]);
    if (price != null) return price;
  }
  return _decimal(pair[fallbackSide]);
}

DateTime? _date(Object? value) {
  final number = double.tryParse(_decimal(value) ?? '');
  if (number == null || number <= 0) return null;
  final milliseconds = number < 1e12 ? number * 1000 : number;
  if (milliseconds > 8640000000000000) return null;
  return DateTime.fromMillisecondsSinceEpoch(milliseconds.round(), isUtc: true);
}
