import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 's86_sim_data.dart';

typedef _Scope = ({S86SimAccount account, int generation});

final class S86SimController extends ChangeNotifier {
  S86SimController({required S86SimApi api, required S86SimStateStore store})
    : _api = api,
      _store = store;

  final S86SimApi _api;
  final S86SimStateStore _store;
  static final _storageQueues = Expando<Map<S86SimAccount, Future<void>>>(
    'simulation account queues',
  );
  static final _random = Random.secure();
  static final _operationId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
  static final _decimalPattern = RegExp(r'^\d{1,12}(\.\d{1,12})?$');

  S86SimAccount _account = S86SimAccount.gts2;
  S86SimPortfolio _portfolio = const S86SimPortfolio();
  S86SimOperation? _operation;
  bool _busy = false;
  bool _ready = false;
  bool _disposed = false;
  int _generation = 0;
  String? _error;

  S86SimAccount get account => _account;
  S86SimPortfolio get portfolio => _portfolio;
  S86SimOperation? get operation => _operation;
  bool get busy => _busy;
  bool get ready => _ready;
  String? get error => _error;
  bool get canSubmit =>
      _ready && !_busy && _operation?.result.unresolved != true;
  bool get canReconcile => !_busy && _operation?.result.unresolved == true;

  Future<void> initialize() => refresh();

  Future<void> selectAccount(S86SimAccount selected) async {
    if (_disposed || _account == selected) return;
    _generation++;
    _account = selected;
    _busy = false;
    _ready = false;
    _portfolio = const S86SimPortfolio();
    _operation = null;
    await refresh();
  }

  Future<void> refresh() => _perform((scope) async {
    await _readOperation(scope);
    if (_owns(scope)) await _readPortfolio(scope);
  });

  Future<void> submit(S86SimCommand command) => _perform((scope) async {
    final invalid = command.validate();
    if (invalid != null) throw _SimulationFailure(invalid);
    final existing = await _readOperation(scope);
    if (!_owns(scope)) return;
    if (existing?.result.unresolved == true) {
      throw const _SimulationFailure('此模拟账户已有结果待确认，请先回查。');
    }
    final latest = await _readPortfolio(scope);
    if (!_owns(scope)) return;
    _validateTarget(command, latest);

    // The reservation survives an interrupted send, even if no receipt arrives.
    final reserved = S86SimOperation(
      id: base64UrlEncode(List.generate(18, (_) => _random.nextInt(256))),
      command: command,
      result: const S86SimResult(
        outcome: S86SimOutcome.unknown,
        message: '模拟操作已登记，结果待确认。',
      ),
    );
    await _writeOperation(scope, reserved);
    if (!_owns(scope)) {
      // No command crossed the boundary. Release this account's reservation.
      await _writeOperation(
        scope,
        S86SimOperation(
          id: reserved.id,
          command: command,
          result: const S86SimResult(
            outcome: S86SimOutcome.rejected,
            message: '模拟账户已改变，操作未发送。',
          ),
        ),
      );
      return;
    }

    S86SimResult result;
    try {
      result = await _api.submit(scope.account, command);
    } catch (_) {
      result = const S86SimResult(
        outcome: S86SimOutcome.unknown,
        message: '模拟操作结果暂未确认，请回查。',
      );
    }
    // Persist the original account's result even if another account is visible.
    await _writeOperation(
      scope,
      S86SimOperation(id: reserved.id, command: command, result: result),
    );
    if (_owns(scope)) await _readPortfolio(scope);
  });

  Future<void> reconcile() => _perform((scope) async {
    final existing = await _readOperation(scope);
    if (!_owns(scope)) return;
    if (existing != null && existing.result.unresolved) {
      S86SimResult result;
      try {
        result = await _api.reconcile(scope.account, existing);
      } catch (_) {
        result = const S86SimResult(
          outcome: S86SimOutcome.unknown,
          message: '暂时无法确认模拟结果，请稍后回查。',
        );
      }
      await _writeOperation(
        scope,
        S86SimOperation(
          id: existing.id,
          command: existing.command,
          result: S86SimResult(
            outcome: result.outcome,
            message: result.message,
            receipt: Map.unmodifiable({
              ...existing.result.receipt,
              ...result.receipt,
            }),
          ),
        ),
      );
    }
    if (_owns(scope)) await _readPortfolio(scope);
  });

  Future<void> _perform(Future<void> Function(_Scope) action) async {
    if (_disposed || _busy) return;
    final scope = (account: _account, generation: _generation);
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      await _serializeAccount(scope.account, () async {
        if (_owns(scope)) await action(scope);
      });
    } catch (failure) {
      if (_owns(scope)) {
        _error = failure is _SimulationFailure
            ? failure.message
            : '暂时无法读取模拟状态，请重试。';
      }
    } finally {
      if (_owns(scope)) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> _serializeAccount(
    S86SimAccount account,
    Future<void> Function() action,
  ) {
    final queue = _storageQueues[_store] ??= {};
    final previous = queue[account] ?? Future<void>.value();
    final pending = previous.then((_) => action());
    late final Future<void> tail;
    tail = pending
        .then<void>((_) {}, onError: (Object _, StackTrace _) {})
        .whenComplete(() {
          if (identical(queue[account], tail)) queue.remove(account);
        });
    queue[account] = tail;
    return pending;
  }

  bool _owns(_Scope scope) => !_disposed && scope.generation == _generation;

  String _storageKey(S86SimAccount account) =>
      'tripcost.s86.simulation.v5.operation.${account.id}';

  Future<S86SimOperation?> _readOperation(_Scope scope) async {
    try {
      final raw = await _store.read(_storageKey(scope.account));
      final operation = raw == null ? null : _decodeOperation(raw);
      if (_owns(scope)) _operation = operation;
      return operation;
    } catch (_) {
      if (_owns(scope)) _ready = false;
      throw const _SimulationFailure('模拟操作记录无法读取，已暂停提交。');
    }
  }

  S86SimOperation _decodeOperation(String raw) {
    final record = S86SimOperation.fromJson(
      jsonDecode(raw) as Map<String, Object?>,
    );
    if (!_operationId.hasMatch(record.id) ||
        record.command.validate() != null) {
      throw const FormatException('Invalid simulation operation record');
    }
    return record;
  }

  Future<void> _writeOperation(_Scope scope, S86SimOperation operation) async {
    try {
      await _store.write(
        _storageKey(scope.account),
        jsonEncode(operation.toJson()),
      );
      if (_owns(scope)) _operation = operation;
    } catch (_) {
      if (_owns(scope)) _ready = false;
      throw const _SimulationFailure('模拟操作记录无法保存，已暂停提交。');
    }
  }

  Future<S86SimPortfolio> _readPortfolio(_Scope scope) async {
    if (_owns(scope)) _ready = false;
    final latest = await _api.portfolio(scope.account);
    if (_owns(scope)) {
      _portfolio = S86SimPortfolio(
        positions: List.unmodifiable(latest.positions),
        pending: List.unmodifiable(latest.pending),
        history: List.unmodifiable(latest.history),
      );
      _ready = true;
    }
    return latest;
  }

  void _validateTarget(S86SimCommand command, S86SimPortfolio latest) {
    final rows = switch (command.action) {
      S86SimAction.placeMarket || S86SimAction.placePending => null,
      S86SimAction.amendPending || S86SimAction.cancelPending => latest.pending,
      S86SimAction.amendProtection ||
      S86SimAction.closePosition => latest.positions,
    };
    if (rows == null) return;
    final matching = rows
        .where((row) => row.id == command.targetId)
        .take(2)
        .toList();
    if (matching.length != 1 ||
        matching.single.symbol != command.symbol ||
        matching.single.side != command.side) {
      throw const _SimulationFailure('模拟订单或持仓已变化，请重新选择。');
    }
    final target = matching.single;
    switch (command.action) {
      case S86SimAction.amendPending:
        if (command.pendingKind != target.pendingKind) {
          throw const _SimulationFailure('改单需要保留原挂单类型。');
        }
        if (_sameProtection(command, target) &&
            _sameDecimal(command.price, target.price) &&
            command.expireTime == target.expireTime) {
          throw const _SimulationFailure('请先修改挂单内容。');
        }
      case S86SimAction.amendProtection:
        if (_sameProtection(command, target)) {
          throw const _SimulationFailure('请先修改止盈或止损。');
        }
      case S86SimAction.closePosition:
        final requested = _decimalUnits(command.lots);
        final available = _decimalUnits(target.lots);
        if (requested == null || available == null || requested > available) {
          throw const _SimulationFailure('模拟平仓手数超过当前可平手数。');
        }
      case S86SimAction.placeMarket:
      case S86SimAction.placePending:
      case S86SimAction.cancelPending:
        break;
    }
  }

  bool _sameProtection(S86SimCommand command, S86SimTrade target) =>
      _sameDecimal(command.takeProfit, target.takeProfit) &&
      _sameDecimal(command.stopLoss, target.stopLoss);

  bool _sameDecimal(String value, String other) =>
      _decimalUnits(value) == _decimalUnits(other);

  BigInt? _decimalUnits(String value) {
    if (!_decimalPattern.hasMatch(value)) return null;
    final parts = value.split('.');
    final fraction = parts.length == 2 ? parts.last : '';
    return BigInt.parse('${parts.first}${fraction.padRight(12, '0')}');
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

final class _SimulationFailure implements Exception {
  const _SimulationFailure(this.message);

  final String message;
}
