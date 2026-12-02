import 'dart:async';
import 'dart:convert';

import 's86_sim_data.dart';

/// Synthetic order ledger. Wire requests are dispatched in memory and can
/// only identify one of the two local simulation accounts.
final class S86SimFixtureTransport implements S86SimTransport {
  S86SimFixtureTransport({required S86SimStateStore store}) : _store = store;

  static const _root = '/violet/api/transaction';
  static const _positions = 'orders/position/list';
  static const _pending = 'orders/pending/list';
  static const _pendingHistory = 'orders/pending/history/list';
  static const _history = 'orders/history/list';
  static const _status = 'orders/status';
  static const _deal = 'orders/deal';
  static final _queues = <S86SimAccount, Future<void>>{};

  final S86SimStateStore _store;
  final _writes = <S86SimAccount, int>{};
  final _delayNext = <S86SimAccount>{};

  int get writeCount => _writes.values.fold(0, (sum, count) => sum + count);

  int writeCountFor(S86SimAccount account) => _writes[account] ?? 0;

  /// Drops the first confirmation read after the next market fill or close.
  /// A later read, including from a newly opened host, observes the same fill.
  void delayNextConfirmation(S86SimAccount account) => _delayNext.add(account);

  @override
  Future<Map<String, Object?>> request(
    S86SimAccount account,
    String method,
    String path, {
    Map<String, Object?> parameters = const {},
  }) {
    final request = Map<String, Object?>.of(parameters);
    final previous = _queues[account] ?? Future<void>.value();
    final result = previous.then(
      (_) => _dispatch(account, method, path, request),
    );
    final tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _queues[account] = tail;
    unawaited(
      tail.then((_) {
        if (identical(_queues[account], tail)) _queues.remove(account);
      }),
    );
    return result;
  }

  Future<Map<String, Object?>> _dispatch(
    S86SimAccount account,
    String method,
    String path,
    Map<String, Object?> request,
  ) async {
    if (!path.startsWith('$_root/') || !_matchesAccount(account, request)) {
      return _error('请求不属于当前本地模拟账户');
    }
    final endpoint = path.substring(_root.length + 1);
    if (method == 'GET' && endpoint == 'accounts/current') {
      return _ok({
        'id': account.id,
        'type': account.type,
        'platform': account.platform,
        'is_current': true,
        'is_active': true,
        'status': 0,
      });
    }
    final key = 's86.sim.fixture.v1.${account.platform}.${account.id}';
    final saved = await _store.read(key);
    final ledger = saved == null
        ? _Ledger.empty(account)
        : _Ledger.fromJson(account, saved);
    final isRead = switch ((method, endpoint)) {
      ('GET', _positions || _pending || _status || _deal) => true,
      ('POST', _pendingHistory || _history) => true,
      _ => false,
    };
    if (isRead) {
      if (ledger.delayedRead == endpoint) {
        ledger.delayedRead = null;
        await _store.write(key, ledger.encode());
        throw TimeoutException('本地模拟回查超时');
      }
      return _read(ledger, endpoint, request);
    }
    if (method != 'POST') return _error('本地模拟不支持此请求');

    try {
      final (receipt, confirmationPath) = _apply(
        account,
        ledger,
        endpoint,
        request,
      );
      final delay = confirmationPath != null && _delayNext.contains(account);
      if (delay) ledger.delayedRead = confirmationPath;
      await _store.write(key, ledger.encode());
      if (delay) _delayNext.remove(account);
      _writes.update(account, (count) => count + 1, ifAbsent: () => 1);
      return _ok(receipt);
    } on _Rejected catch (error) {
      return _error(error.message);
    }
  }

  static bool _matchesAccount(
    S86SimAccount account,
    Map<String, Object?> request,
  ) =>
      (!request.containsKey('account_id') ||
          '${request['account_id']}' == account.id) &&
      (!request.containsKey('account_type') ||
          '${request['account_type']}' == '${account.type}') &&
      (!request.containsKey('platform') ||
          '${request['platform']}'.toUpperCase() == account.platform);

  static Map<String, Object?> _read(
    _Ledger ledger,
    String endpoint,
    Map<String, Object?> request,
  ) {
    switch (endpoint) {
      case _status:
        final orderId =
            ledger.traderOrders[_text(request['id'] ?? request['trader_id'])];
        return _ok(
          orderId == null ? {'status': 0} : {'status': 1, 'order_id': orderId},
        );
      case _deal:
        final order = ledger.deals[_text(request['id'] ?? request['order_id'])];
        return _ok(
          order == null
              ? {'success': false}
              : {'success': true, 'order_info': order},
        );
      default:
        final rows = switch (endpoint) {
          _positions => ledger.positions,
          _pending => ledger.pending,
          _history => ledger.history,
          _pendingHistory => ledger.pendingHistory,
          _ => throw StateError('Unknown local read endpoint'),
        };
        final offset = int.tryParse(_text(request['offset'] ?? 0));
        final limit = int.tryParse(_text(request['limit'] ?? 20));
        if (offset == null || offset < 0 || limit == null || limit < 1) {
          return _error('无效的模拟列表分页参数');
        }
        return _ok({
          'orders': rows.values
              .toList()
              .reversed
              .skip(offset)
              .take(limit)
              .toList(),
          'count': rows.length,
        });
    }
  }

  static (Map<String, Object?>, String?) _apply(
    S86SimAccount account,
    _Ledger ledger,
    String endpoint,
    Map<String, Object?> request,
  ) {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    switch (endpoint) {
      case 'orders/position':
        final orderId = ledger.allocate();
        final positionId = ledger.allocate();
        final trade = _newTrade(request, now);
        final price = _decimal(request['price'], positive: true);
        final position = {
          ...trade,
          'position_id': positionId,
          'open_price': price,
        };
        ledger.positions[positionId] = position;
        _finish(ledger, orderId, position, price: price, time: now);
        return _marketReceipt(account, ledger, orderId, now);
      case 'orders/pending':
        final orderId = ledger.allocate();
        final trade = _newTrade(request, now);
        final kind = _text(request['pending_type'] ?? 0);
        if (kind != '0' && kind != '1') {
          throw const _Rejected('模拟挂单类型无效');
        }
        ledger.pending[orderId] = {
          ...trade,
          'order_id': orderId,
          'initial_lots': trade['lots'],
          'pending_price': _decimal(
            request['price'] ?? request['pending_price'],
            positive: true,
          ),
          'expire_time': _expiry(request['expire_time']),
          'order_type': kind == '0' ? 'limit' : 'stop',
          'status': 0,
        };
        return ({'order_id': orderId, 'current_time': now}, null);
      case 'orders/pending/update':
        final (id, previous) = _target(ledger.pending, request, 'order_id');
        ledger.pending[id] = {
          ...previous,
          'pending_price': _decimal(
            request['price'] ?? request['pending_price'],
            positive: true,
          ),
          if (request.containsKey('expire_time'))
            'expire_time': _expiry(request['expire_time']),
          ..._protection(request),
        };
        return ({'current_time': now}, null);
      case 'orders/position/update':
        final (id, previous) = _target(
          ledger.positions,
          request,
          'position_id',
        );
        ledger.positions[id] = {...previous, ..._protection(request)};
        return ({'current_time': now}, null);
      case 'orders/delete':
        final (id, previous) = _target(ledger.pending, request, 'order_id');
        ledger.pending.remove(id);
        ledger.pendingHistory[id] = {
          ...previous,
          'close_time': now,
          'order_status': 'canceled',
          'status': 2,
        };
        return ({'current_time': now}, null);
      case 'orders/positions/close':
        final (positionId, position) = _target(
          ledger.positions,
          request,
          'position_id',
        );
        final lots = _decimal(request['lots'], positive: true);
        final price = _decimal(request['price'], positive: true);
        final remaining = _units(_text(position['lots'])) - _units(lots);
        if (remaining.isNegative) throw const _Rejected('平仓手数超过模拟持仓');
        if (remaining == BigInt.zero) {
          ledger.positions.remove(positionId);
        } else {
          ledger.positions[positionId] = {
            ...position,
            'lots': _unitsText(remaining),
          };
        }
        final orderId = ledger.allocate();
        _finish(
          ledger,
          orderId,
          {...position, 'lots': lots},
          price: price,
          time: now,
          closing: true,
        );
        return _marketReceipt(account, ledger, orderId, now);
      default:
        throw const _Rejected('本地模拟不支持此请求');
    }
  }

  static Map<String, Object?> _newTrade(Map<String, Object?> request, int now) {
    final symbol = _text(request['symbol']);
    final direction = int.tryParse(_text(request['direction']));
    if (symbol.isEmpty || (direction != 0 && direction != 1)) {
      throw const _Rejected('模拟品种或方向无效');
    }
    return {
      'symbol': symbol,
      'direction': direction,
      'lots': _decimal(request['lots'], positive: true),
      'open_time': now,
      ..._protection(request),
    };
  }

  static Map<String, Object?> _protection(Map<String, Object?> request) => {
    'take_profit': _decimal(request['take_profit'] ?? '0'),
    'stop_loss': _decimal(request['stop_loss'] ?? '0'),
  };

  static (String, Map<String, Object?>) _target(
    Map<String, Map<String, Object?>> rows,
    Map<String, Object?> request,
    String key,
  ) {
    final id = _text(request[key] ?? request['id']);
    final row = rows[id];
    if (row == null ||
        (request.containsKey('symbol') && row['symbol'] != request['symbol'])) {
      throw const _Rejected('当前模拟账户中没有该目标');
    }
    return (id, row);
  }

  static void _finish(
    _Ledger ledger,
    String orderId,
    Map<String, Object?> position, {
    required String price,
    required int time,
    bool closing = false,
  }) {
    final fill = {
      ...position,
      'order_id': orderId,
      'order_status': 'filled',
      'deal_id': ledger.allocate(),
      'price': price,
      'deal_time': time,
      if (closing) 'close_price': price,
      if (closing) 'close_time': time,
    };
    ledger.deals[orderId] = fill;
    ledger.history[orderId] = fill;
  }

  static (Map<String, Object?>, String) _marketReceipt(
    S86SimAccount account,
    _Ledger ledger,
    String orderId,
    int time,
  ) {
    if (account == S86SimAccount.gts2) {
      return ({'order_id': orderId, 'current_time': time}, _deal);
    }
    final traderId = ledger.allocate();
    ledger.traderOrders[traderId] = orderId;
    return (
      {'status': 0, 'trader_id': traderId, 'current_time': time},
      _status,
    );
  }

  static int _expiry(Object? value) {
    final expiry = int.tryParse(_text(value ?? 0));
    if (expiry == null || expiry < 0) throw const _Rejected('模拟到期时间无效');
    return expiry;
  }

  static final _decimalPattern = RegExp(r'^\d{1,12}(\.\d{1,12})?$');
  static final _scale = BigInt.from(10).pow(12);

  static String _decimal(Object? value, {bool positive = false}) {
    final text = _text(value);
    if (!_decimalPattern.hasMatch(text) ||
        positive && _units(text) <= BigInt.zero) {
      throw const _Rejected('模拟价格或手数无效');
    }
    return text;
  }

  static BigInt _units(String value) {
    final parts = value.split('.');
    final decimal = parts.length == 2 ? parts[1].padRight(12, '0') : '0';
    return BigInt.parse(parts[0]) * _scale + BigInt.parse(decimal);
  }

  static String _unitsText(BigInt value) {
    final whole = value ~/ _scale;
    final decimal = (value % _scale)
        .toString()
        .padLeft(12, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return decimal.isEmpty ? '$whole' : '$whole.$decimal';
  }

  static String _text(Object? input) => input?.toString().trim() ?? '';

  static Map<String, Object?> _ok(Map<String, Object?> data) => {
    'code': 0,
    'data': data,
  };

  static Map<String, Object?> _error(String message) => {
    'code': 1,
    'message': message,
  };
}

final class _Ledger {
  _Ledger.empty(this._account)
    : positions = {},
      pending = {},
      history = {},
      pendingHistory = {},
      deals = {},
      traderOrders = {};

  _Ledger.fromJson(S86SimAccount account, String raw)
    : this._decode(account, jsonDecode(raw) as Map<String, Object?>);

  _Ledger._decode(this._account, Map<String, Object?> value)
    : _sequence = value['sequence'] as int,
      delayedRead = value['delayedRead'] as String?,
      positions = _rows(value['positions']),
      pending = _rows(value['pending']),
      history = _rows(value['history']),
      pendingHistory = _rows(value['pendingHistory']),
      deals = _rows(value['deals']),
      traderOrders = Map<String, String>.from(value['traderOrders'] as Map);

  final S86SimAccount _account;
  int _sequence = 0;
  String? delayedRead;
  final Map<String, Map<String, Object?>> positions;
  final Map<String, Map<String, Object?>> pending;
  final Map<String, Map<String, Object?>> history;
  final Map<String, Map<String, Object?>> pendingHistory;
  final Map<String, Map<String, Object?>> deals;
  final Map<String, String> traderOrders;

  String allocate() => '${_account.id}${++_sequence}';

  String encode() => jsonEncode({
    'sequence': _sequence,
    'delayedRead': delayedRead,
    'positions': positions,
    'pending': pending,
    'history': history,
    'pendingHistory': pendingHistory,
    'deals': deals,
    'traderOrders': traderOrders,
  });

  static Map<String, Map<String, Object?>> _rows(Object? value) =>
      Map<String, Map<String, Object?>>.from(value as Map);
}

final class _Rejected implements Exception {
  const _Rejected(this.message);
  final String message;
}
