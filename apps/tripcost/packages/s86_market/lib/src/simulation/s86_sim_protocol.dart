import 's86_sim_data.dart';

/// Adapts the S86 wire contract for the internal simulation transport.
final class S86SimProtocol implements S86SimApi {
  const S86SimProtocol(this._transport);

  static const _base = '/violet/api/transaction';
  static const _orders = '$_base/orders';
  static const _pageSize = 100;
  static const _maxRows = 10000;

  final S86SimTransport _transport;

  @override
  Future<S86SimResult> submit(
    S86SimAccount account,
    S86SimCommand command,
  ) async {
    final validationError = command.validate();
    if (validationError != null) return _rejected(validationError);
    if ((command.action == S86SimAction.placePending ||
            command.action == S86SimAction.amendPending) &&
        command.expireTime <= 0) {
      return _rejected('请设置有效的模拟挂单到期时间。');
    }
    final write = _buildWrite(command);
    try {
      await _verifyAccount(account, writing: true);
    } catch (_) {
      return _rejected('未确认当前模拟账户，指令未发送。');
    }

    final Map<String, Object?> envelope;
    try {
      envelope = await _transport.request(
        account,
        'POST',
        '$_orders/${write.suffix}',
        parameters: write.parameters,
      );
    } catch (_) {
      return _unknown('模拟指令结果待确认。');
    }

    final code = _integer(envelope['code']);
    if (code == null ||
        const {401, 402, 408, 429, 110016, 150000}.contains(code) ||
        (code >= 500 && code < 600)) {
      return _unknown('模拟指令结果待确认。');
    }
    if (code != 0) return _rejected('模拟指令被拒绝。');
    final receipt = _object(envelope['data']);
    if (receipt == null) return _unknown('模拟回执不完整，结果待确认。');

    switch (command.action) {
      case S86SimAction.amendPending:
      case S86SimAction.amendProtection:
      case S86SimAction.cancelPending:
        return _pending(receipt);
      case S86SimAction.placeMarket:
      case S86SimAction.closePosition:
        if (account == S86SimAccount.mt5 && _integer(receipt['status']) == 2) {
          return _rejected('模拟指令被拒绝。', receipt: receipt);
        }
        if (_id(receipt['order_id']) != null ||
            (account == S86SimAccount.mt5 &&
                _integer(receipt['status']) == 0 &&
                _id(receipt['trader_id']) != null)) {
          return _pending(receipt);
        }
        return _unknown('模拟回执没有可查询的订单编号。', receipt: receipt);
      case S86SimAction.placePending:
        if (_id(receipt['order_id']) == null) {
          return _unknown('模拟回执没有可查询的订单编号。', receipt: receipt);
        }
        // MT5 acknowledges placement without a deal. Both local platforms
        // still need the matching active pending order to confirm placement.
        return _pending(receipt);
    }
  }

  @override
  Future<S86SimResult> reconcile(
    S86SimAccount account,
    S86SimOperation operation,
  ) async {
    final previous = operation.result;
    if (previous.outcome == S86SimOutcome.confirmed ||
        previous.outcome == S86SimOutcome.rejected) {
      return previous;
    }
    final command = operation.command;
    final receipt = previous.receipt;
    try {
      await _verifyAccount(account);
      switch (command.action) {
        case S86SimAction.placeMarket:
        case S86SimAction.closePosition:
          return await _reconcileFill(account, command, receipt);
        case S86SimAction.placePending:
          return await _reconcileNewPending(account, command, receipt);
        case S86SimAction.amendPending:
        case S86SimAction.amendProtection:
        case S86SimAction.cancelPending:
          return await _reconcileExisting(account, command, receipt);
      }
    } catch (_) {
      return _unknown('暂时无法查询模拟指令结果。', receipt: receipt);
    }
  }

  Future<S86SimResult> _reconcileFill(
    S86SimAccount account,
    S86SimCommand command,
    Map<String, Object?> receipt,
  ) async {
    final isClose = command.action == S86SimAction.closePosition;
    var evidence = receipt;
    var orderId = _id(evidence['order_id']);
    if (account == S86SimAccount.mt5 && _integer(evidence['status']) == 0) {
      final traderId = _id(evidence['trader_id']);
      if (traderId != null) {
        final status = await _read(
          account,
          'GET',
          '$_orders/status',
          parameters: {
            'id': traderId,
            if (isClose) 'position_id': command.targetId,
          },
        );
        final returnedId = _id(status['order_id']);
        if (orderId != null && returnedId != null && returnedId != orderId) {
          return _unknown('模拟状态与回执订单编号不一致。', receipt: evidence);
        }
        final knownOrderId = returnedId ?? orderId;
        evidence = Map.unmodifiable({
          ...evidence,
          for (final entry in status.entries)
            if (entry.value != null) entry.key: entry.value,
          if (knownOrderId != null) 'order_id': knownOrderId,
        });
        switch (_integer(status['status'])) {
          case 0:
            return _pending(evidence);
          case 2:
            return _rejected('模拟指令被拒绝。', receipt: evidence);
          case 1:
            orderId = knownOrderId;
          default:
            return _unknown('模拟状态回执无法确认。', receipt: evidence);
        }
      }
    }
    if (orderId == null) {
      return _unknown('模拟回执没有可查询的订单编号。', receipt: evidence);
    }

    final Map<String, Object?> deal;
    try {
      deal = await _read(
        account,
        'GET',
        '$_orders/deal',
        parameters: {
          'order_id': orderId,
          'from_time': _seconds(evidence['current_time']) ?? 0,
          'direct': 1,
        },
      );
    } catch (_) {
      return _unknown('暂时无法查询模拟成交。', receipt: evidence);
    }
    final info = _object(deal['order_info']);
    if (info == null || info.isEmpty) return _pending(evidence);
    final symbol = _text(info['symbol']);
    final positionId = _id(command.targetId);
    if (_id(info['order_id']) != orderId ||
        symbol.isEmpty ||
        symbol != command.symbol ||
        (isClose &&
            (positionId == null || _id(info['position_id']) != positionId))) {
      return _unknown('模拟成交与原指令不一致。', receipt: evidence);
    }
    final status = _text(info['order_status']).toLowerCase();
    if (_terminalRejection.contains(status)) {
      return _rejected('模拟成交被拒绝或已终止。', receipt: evidence);
    }
    if (deal['success'] != true ||
        (account == S86SimAccount.gts2 &&
            (status != 'filled' || _id(info['deal_id']) == null))) {
      return _pending(evidence);
    }
    return _confirmed({...evidence, 'order_id': orderId});
  }

  Future<S86SimResult> _reconcileNewPending(
    S86SimAccount account,
    S86SimCommand command,
    Map<String, Object?> receipt,
  ) async {
    final orderId = _id(receipt['order_id']);
    if (orderId == null) {
      return _unknown('模拟回执没有可查询的订单编号。', receipt: receipt);
    }
    final active = await _rows(account, _OrderList.pending);
    final row = _findRow(active, _OrderList.pending, command, orderId);
    if (row != null) {
      if (_terminalRejection.contains(_pendingState(row))) {
        return _rejected('模拟挂单已终止。', receipt: receipt);
      }
      if (_pendingActive(row) &&
          _sameDecimal(row['initial_lots'] ?? row['lots'], command.lots) &&
          _pendingKind(row) == command.pendingKind &&
          _matchesPendingEdit(row, command)) {
        return _confirmed(receipt);
      }
    }
    final history = await _rows(account, _OrderList.pendingHistory);
    final historical = _findRow(
      history,
      _OrderList.pendingHistory,
      command,
      orderId,
    );
    if (historical != null &&
        _terminalRejection.contains(_pendingState(historical))) {
      return _rejected('模拟挂单已终止。', receipt: receipt);
    }
    return _pending(receipt);
  }

  Future<S86SimResult> _reconcileExisting(
    S86SimAccount account,
    S86SimCommand command,
    Map<String, Object?> receipt,
  ) async {
    final targetId = _id(command.targetId);
    if (targetId == null) {
      return _unknown('模拟指令没有可查询的目标编号。', receipt: receipt);
    }
    final kind = command.action == S86SimAction.amendProtection
        ? _OrderList.positions
        : _OrderList.pending;
    final active = _findRow(
      await _rows(account, kind),
      kind,
      command,
      targetId,
    );
    switch (command.action) {
      case S86SimAction.amendPending:
        if (active != null &&
            _pendingActive(active) &&
            _matchesPendingEdit(active, command)) {
          return _confirmed(receipt);
        }
      case S86SimAction.amendProtection:
        if (active != null && _matchesProtection(active, command)) {
          return _confirmed(receipt);
        }
      case S86SimAction.cancelPending:
        if (active == null) {
          final kind = _OrderList.pendingHistory;
          final history = _findRow(
            await _rows(account, kind),
            kind,
            command,
            targetId,
          );
          if (history != null) {
            final state = _pendingState(history);
            if (const {'cancelled', 'canceled', 'deleted'}.contains(state)) {
              return _confirmed(receipt);
            }
            if (const {'filled', 'expired', 'rejected'}.contains(state)) {
              return _rejected('挂单已结束，未确认撤单。', receipt: receipt);
            }
          }
        }
      case S86SimAction.placeMarket:
      case S86SimAction.placePending:
      case S86SimAction.closePosition:
        throw StateError('Unexpected simulation reconciliation');
    }
    return _pending(receipt);
  }

  @override
  Future<S86SimPortfolio> portfolio(S86SimAccount account) async {
    await _verifyAccount(account);
    final rows = await Future.wait([
      _rows(account, _OrderList.positions),
      _rows(account, _OrderList.pending),
      _rows(account, _OrderList.history),
      _rows(account, _OrderList.pendingHistory),
    ]);
    final executed = _parseTrades(rows[2], _OrderList.history);
    final historyIds = {for (final order in executed) order.id};
    final terminalPending = _parseTrades(
      rows[3].where((row) {
        final status = _pendingState(row);
        return status == 'filled' || _terminalRejection.contains(status);
      }),
      _OrderList.pendingHistory,
    );
    return S86SimPortfolio(
      positions: _parseTrades(rows[0], _OrderList.positions),
      pending: _parseTrades(rows[1], _OrderList.pending),
      history: List.unmodifiable([
        ...executed,
        ...terminalPending.where((order) => historyIds.add(order.id)),
      ]),
    );
  }

  Future<void> _verifyAccount(
    S86SimAccount expected, {
    bool writing = false,
  }) async {
    final data = await _read(expected, 'GET', '$_base/accounts/current');
    if (_text(data['id']) != expected.id ||
        _integer(data['type']) != expected.type ||
        expected.type != 1 ||
        _text(data['platform']).toUpperCase() != expected.platform ||
        data['is_current'] != true ||
        (writing &&
            (data['is_active'] != true || _integer(data['status']) != 0))) {
      throw StateError('模拟账户身份或状态无法确认。');
    }
  }

  Future<Map<String, Object?>> _read(
    S86SimAccount account,
    String method,
    String path, {
    Map<String, Object?> parameters = const {},
  }) async {
    final envelope = await _transport.request(
      account,
      method,
      path,
      parameters: parameters,
    );
    final data = _object(envelope['data']);
    if (_integer(envelope['code']) != 0 || data == null) {
      throw StateError('模拟交易数据暂不可用。');
    }
    return data;
  }

  Future<List<Map<String, Object?>>> _rows(
    S86SimAccount account,
    _OrderList kind,
  ) async {
    final rows = <Map<String, Object?>>[];
    final seen = <String>{};
    while (rows.length < _maxRows) {
      final data = await _read(
        account,
        kind.method,
        '$_orders/${kind.suffix}',
        parameters: {
          'account_id': account.id,
          'account_type': account.type,
          'offset': rows.length,
          'limit': _pageSize,
        },
      );
      final page = data['orders'] ?? data['pendings'] ?? data['list'];
      final count = _integer(data['count']);
      if (page is! List<Object?> ||
          count == null ||
          count < rows.length + page.length ||
          (page.isEmpty && count > rows.length)) {
        throw StateError('模拟订单分页不完整。');
      }
      for (final entry in page) {
        final row = _object(entry);
        final id = row == null ? null : _rowId(row, kind);
        if (id == null || !seen.add(id)) {
          throw StateError('模拟订单分页包含无效或重复编号。');
        }
        rows.add(row!);
      }
      if (rows.length == count) return rows;
    }
    throw StateError('模拟订单分页达到查询上限。');
  }
}

enum _OrderList {
  positions('GET', 'position/list'),
  pending('GET', 'pending/list'),
  history('POST', 'history/list'),
  pendingHistory('POST', 'pending/history/list');

  const _OrderList(this.method, this.suffix);

  final String method;
  final String suffix;
}

const _terminalRejection = {
  'rejected',
  'stp_rejected',
  'stp_failed',
  'cancelled',
  'canceled',
  'deleted',
  'expired',
};

({String suffix, Map<String, Object?> parameters}) _buildWrite(
  S86SimCommand command,
) {
  final id = command.targetId;
  final protection = {
    'take_profit': command.takeProfit,
    'stop_loss': command.stopLoss,
  };
  switch (command.action) {
    case S86SimAction.placeMarket:
    case S86SimAction.placePending:
      final pending = command.action == S86SimAction.placePending;
      return (
        suffix: pending ? 'pending' : 'position',
        parameters: {
          'symbol': command.symbol,
          'direction': command.side.index,
          'lots': command.lots,
          'is_signal_provider': 0,
          'price': command.price,
          if (pending) ...{
            'pending_type': command.pendingKind.index,
            'expire_time': command.expireTime,
            ...protection,
          } else
            for (final field in protection.entries)
              if (_positiveDecimal(field.value)) field.key: field.value,
        },
      );
    case S86SimAction.amendPending:
      return (
        suffix: 'pending/update',
        parameters: {
          'symbol': command.symbol,
          'order_id': id,
          'price': command.price,
          'expire_time': command.expireTime,
          ...protection,
        },
      );
    case S86SimAction.amendProtection:
      return (
        suffix: 'position/update',
        parameters: {'position_id': id, ...protection},
      );
    case S86SimAction.cancelPending:
      return (
        suffix: 'delete',
        parameters: {'symbol': command.symbol, 'order_id': id},
      );
    case S86SimAction.closePosition:
      return (
        suffix: 'positions/close',
        parameters: {
          'symbol': command.symbol,
          'position_id': id,
          'direction': command.side.index,
          'lots': command.lots,
          'price': command.price,
        },
      );
  }
}

List<S86SimTrade> _parseTrades(
  Iterable<Map<String, Object?>> rows,
  _OrderList kind,
) => List.unmodifiable(
  rows.map((row) {
    final id = _rowId(row, kind)!;
    final symbol = _text(row['symbol']);
    final direction = _integer(row['direction']);
    final lots = row['initial_lots'] ?? row['lots'];
    final price = switch (kind) {
      _OrderList.pending || _OrderList.pendingHistory =>
        row['pending_price'] ?? row['price'] ?? row['open_price'],
      _OrderList.positions => row['open_price'] ?? row['price'],
      _OrderList.history =>
        row['close_price'] ?? row['price'] ?? row['open_price'],
    };
    if (symbol.isEmpty ||
        (direction != 0 && direction != 1) ||
        !_positiveDecimal(lots) ||
        !_positiveDecimal(price)) {
      throw StateError('模拟订单数据格式不正确。');
    }
    return S86SimTrade(
      id: id,
      symbol: symbol,
      side: S86SimSide.values[direction!],
      lots: _text(lots),
      price: _text(price),
      takeProfit: _decimal(row['take_profit']) ?? '0',
      stopLoss: _decimal(row['stop_loss']) ?? '0',
      expireTime: _seconds(row['expire_time'] ?? row['valid_time']) ?? 0,
      pendingKind: _pendingKind(row) ?? S86SimPendingKind.limit,
      status: kind == _OrderList.pending || kind == _OrderList.pendingHistory
          ? _pendingState(row)
          : _text(row['order_status'] ?? row['status']),
    );
  }),
);

Map<String, Object?>? _findRow(
  Iterable<Map<String, Object?>> rows,
  _OrderList kind,
  S86SimCommand command,
  String id,
) {
  for (final row in rows) {
    if (_rowId(row, kind) == id) {
      if (_text(row['symbol']) != command.symbol ||
          _integer(row['direction']) != command.side.index) {
        throw StateError('模拟订单品种或方向与原指令不一致。');
      }
      return row;
    }
  }
  return null;
}

String? _rowId(Map<String, Object?> row, _OrderList kind) => _id(
  kind == _OrderList.positions
      ? row['position_id']
      : row['order_id'] ?? row['order_number'] ?? row['order_no'],
);

bool _matchesPendingEdit(Map<String, Object?> row, S86SimCommand command) =>
    _sameDecimal(
      row['pending_price'] ?? row['price'] ?? row['open_price'],
      command.price,
    ) &&
    _seconds(row['expire_time'] ?? row['valid_time']) == command.expireTime &&
    _matchesProtection(row, command);

bool _matchesProtection(Map<String, Object?> row, S86SimCommand command) =>
    _sameDecimal(
      row['take_profit'],
      command.takeProfit,
      emptyMeansZero: true,
    ) &&
    _sameDecimal(row['stop_loss'], command.stopLoss, emptyMeansZero: true);

S86SimPendingKind? _pendingKind(Map<String, Object?> row) {
  switch (_text(row['order_type']).toLowerCase()) {
    case 'limit':
      return S86SimPendingKind.limit;
    case 'stop':
      return S86SimPendingKind.stop;
  }
  return switch (_integer(row['action'] ?? row['pending_type'])) {
    0 || 1 => S86SimPendingKind.limit,
    2 => S86SimPendingKind.stop,
    _ => null,
  };
}

bool _pendingActive(Map<String, Object?> row) =>
    const {'', '0', 'pending', 'active', 'placed'}.contains(_pendingState(row));

String _pendingState(Map<String, Object?> row) =>
    switch (_text(row['order_status'] ?? row['status']).toLowerCase()) {
      '2' => 'canceled',
      '3' => 'expired',
      '4' => 'rejected',
      '5' => 'filled',
      final state => state,
    };

S86SimResult _pending(Map<String, Object?> receipt) => S86SimResult(
  outcome: S86SimOutcome.pending,
  receipt: Map.unmodifiable(receipt),
  message: '模拟指令已经受理，结果待确认。',
);

S86SimResult _confirmed(Map<String, Object?> receipt) => S86SimResult(
  outcome: S86SimOutcome.confirmed,
  receipt: Map.unmodifiable(receipt),
  message: '模拟结果已确认。',
);

S86SimResult _unknown(
  String message, {
  Map<String, Object?> receipt = const {},
}) => S86SimResult(
  outcome: S86SimOutcome.unknown,
  receipt: Map.unmodifiable(receipt),
  message: message,
);

S86SimResult _rejected(
  String message, {
  Map<String, Object?> receipt = const {},
}) => S86SimResult(
  outcome: S86SimOutcome.rejected,
  receipt: Map.unmodifiable(receipt),
  message: message,
);

Map<String, Object?>? _object(Object? value) =>
    value is Map<String, Object?> ? value : null;

String _text(Object? value) =>
    value is String || value is num ? '$value'.trim() : '';

int? _integer(Object? value) => int.tryParse(_text(value));

int? _seconds(Object? value) {
  final number = _integer(value);
  if (number == null || number < 0) return null;
  return number >= 1000000000000 ? number ~/ 1000 : number;
}

String? _id(Object? value) {
  final text = _text(value);
  return RegExp(r'^[1-9]\d*$').hasMatch(text) ? text : null;
}

bool _positiveDecimal(Object? value) {
  final parsed = _decimal(value);
  return parsed != null && parsed != '0' && !parsed.startsWith('-');
}

bool _sameDecimal(
  Object? value,
  Object? expected, {
  bool emptyMeansZero = false,
}) {
  final target = _decimal(expected);
  if (target == null) return false;
  if (value is String && value.trim().isEmpty && emptyMeansZero) {
    return target == '0';
  }
  return _decimal(value) == target;
}

String? _decimal(Object? value) {
  final match = RegExp(r'^([+-]?)(\d+)(?:\.(\d+))?$').firstMatch(_text(value));
  if (match == null) return null;
  final whole = match[2]!.replaceFirst(RegExp(r'^0+(?=\d)'), '');
  final fraction = (match[3] ?? '').replaceFirst(RegExp(r'0+$'), '');
  if (whole == '0' && fraction.isEmpty) return '0';
  final sign = match[1] == '-' ? '-' : '';
  return fraction.isEmpty ? '$sign$whole' : '$sign$whole.$fraction';
}
