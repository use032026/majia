import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market/src/simulation/s86_sim_data.dart';
import 'package:s86_market/src/simulation/s86_sim_fixture.dart';
import 'package:s86_market/src/simulation/s86_sim_protocol.dart';

const _base = '/violet/api/transaction';
const _orders = '$_base/orders';
const _current = '$_base/accounts/current';
const _account = S86SimAccount.gts2;
const _market = S86SimCommand(
  action: S86SimAction.placeMarket,
  price: '1.08420',
);
const _pending = S86SimCommand(
  action: S86SimAction.placePending,
  price: '1.08200',
  expireTime: 1800000000,
);

typedef _Call = ({
  S86SimAccount account,
  String method,
  String path,
  Map<String, Object?> parameters,
});

class _Transport implements S86SimTransport {
  _Transport(this.respond);

  final Map<String, Object?> Function(_Call call) respond;
  final calls = <_Call>[];

  @override
  Future<Map<String, Object?>> request(
    S86SimAccount account,
    String method,
    String path, {
    Map<String, Object?> parameters = const {},
  }) async {
    final call = (
      account: account,
      method: method,
      path: path,
      parameters: Map<String, Object?>.of(parameters),
    );
    calls.add(call);
    return respond(call);
  }
}

class _MemoryState implements S86SimStateStore {
  final _values = <String, String>{};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;
}

Map<String, Object?> _ok(Map<String, Object?> data) => {
  'code': 0,
  'data': data,
};

Map<String, Object?> _verified(S86SimAccount account, {int? type}) => _ok({
  'id': account.id,
  'type': type ?? account.type,
  'platform': account.platform,
  'is_current': true,
  'is_active': true,
  'status': 0,
});

Map<String, Object?> _page(List<Map<String, Object?>> rows) =>
    _ok({'orders': rows, 'count': rows.length});

S86SimOperation _operation(S86SimCommand command, S86SimResult result) =>
    S86SimOperation(
      id: 'local-operation-only',
      command: command,
      result: result,
    );

void main() {
  test('a failed simulation identity check prevents any mutation', () async {
    final transport = _Transport((call) {
      expect(call.method, 'GET');
      expect(call.path, _current);
      return _verified(call.account, type: 0);
    });
    final api = S86SimProtocol(transport);

    const invalid = S86SimCommand(action: S86SimAction.placeMarket);
    expect(
      (await api.submit(_account, invalid)).outcome,
      S86SimOutcome.rejected,
    );
    expect(transport.calls, isEmpty);
    expect(
      (await api.submit(_account, _market)).outcome,
      S86SimOutcome.rejected,
    );
    expect(transport.calls, hasLength(1));
  });

  test(
    'uses the exact wire actions and keeps local IDs out of writes',
    () async {
      final transport = _Transport((call) {
        if (call.path == _current) return _verified(call.account);
        return _ok({'order_id': '31'});
      });
      final api = S86SimProtocol(transport);
      for (final command in [
        _market,
        _pending,
        const S86SimCommand(
          action: S86SimAction.amendPending,
          targetId: '31',
          price: '1.08120',
          expireTime: 1800000100,
          takeProfit: '1.08500',
        ),
        const S86SimCommand(
          action: S86SimAction.amendProtection,
          targetId: '19',
          stopLoss: '1.08000',
        ),
        const S86SimCommand(action: S86SimAction.cancelPending, targetId: '31'),
        const S86SimCommand(
          action: S86SimAction.closePosition,
          targetId: '19',
          side: S86SimSide.sell,
          lots: '0.02',
          price: '1.08425',
        ),
      ]) {
        expect(
          (await api.submit(_account, command)).outcome,
          S86SimOutcome.pending,
        );
      }

      expect(transport.calls.map((call) => call.method), [
        for (var i = 0; i < 6; i++) ...['GET', 'POST'],
      ]);
      final writes = transport.calls.where((call) => call.method == 'POST');
      expect(writes.map((call) => call.path), [
        '$_orders/position',
        '$_orders/pending',
        '$_orders/pending/update',
        '$_orders/position/update',
        '$_orders/delete',
        '$_orders/positions/close',
      ]);
      expect(writes.map((call) => call.parameters), [
        {
          'symbol': 'EURUSD',
          'direction': 0,
          'lots': '0.01',
          'is_signal_provider': 0,
          'price': '1.08420',
        },
        {
          'symbol': 'EURUSD',
          'direction': 0,
          'lots': '0.01',
          'is_signal_provider': 0,
          'price': '1.08200',
          'pending_type': 0,
          'expire_time': 1800000000,
          'take_profit': '0',
          'stop_loss': '0',
        },
        {
          'symbol': 'EURUSD',
          'order_id': '31',
          'price': '1.08120',
          'expire_time': 1800000100,
          'take_profit': '1.08500',
          'stop_loss': '0',
        },
        {'position_id': '19', 'take_profit': '0', 'stop_loss': '1.08000'},
        {'symbol': 'EURUSD', 'order_id': '31'},
        {
          'symbol': 'EURUSD',
          'position_id': '19',
          'direction': 1,
          'lots': '0.02',
          'price': '1.08425',
        },
      ]);
    },
  );

  test('a timeout or missing receipt cannot resend or guess a fill', () async {
    var requests = 0;
    final transport = _Transport((call) {
      if (call.path == _current) return _verified(call.account);
      expect(call.path, '$_orders/position');
      if (++requests == 1) {
        throw TimeoutException('synthetic transport timeout');
      }
      if (requests == 2) return _ok({});
      return {'code': 150000};
    });
    final api = S86SimProtocol(transport);
    for (var i = 0; i < 3; i++) {
      final result = await api.submit(_account, _market);
      expect(result.outcome, S86SimOutcome.unknown);
      expect(result.receipt, isEmpty);
      final checked = await api.reconcile(
        _account,
        _operation(_market, result),
      );
      expect(checked.outcome, S86SimOutcome.unknown);
    }
    expect(requests, 3);
    expect(
      transport.calls.where((call) => call.path == '$_orders/deal'),
      isEmpty,
    );
  });

  test('GTS2 acceptance waits for a matching filled deal', () async {
    var reads = 0;
    final transport = _Transport((call) {
      if (call.path == _current) return _verified(call.account);
      if (call.path == '$_orders/position') {
        return _ok({'order_id': '31', 'current_time': 1800000000000});
      }
      expect(call.path, '$_orders/deal');
      expect(call.method, 'GET');
      expect(call.parameters['order_id'], '31');
      expect(call.parameters['from_time'], 1800000000);
      reads++;
      return _ok({
        'success': true,
        'order_info': {
          if (reads > 1) ...{
            if (reads != 2) 'order_id': reads == 3 ? '32' : '31',
            if (reads != 4) 'symbol': reads == 5 ? 'XAUUSD' : 'EURUSD',
            'order_status': 'filled',
            if (reads != 6) 'deal_id': '15',
          },
        },
      });
    });
    final api = S86SimProtocol(transport);
    var result = await api.submit(_account, _market);
    expect(result.outcome, S86SimOutcome.pending);
    for (final state in [
      S86SimOutcome.pending,
      S86SimOutcome.unknown,
      S86SimOutcome.unknown,
      S86SimOutcome.unknown,
      S86SimOutcome.unknown,
      S86SimOutcome.pending,
      S86SimOutcome.confirmed,
    ]) {
      result = await api.reconcile(_account, _operation(_market, result));
      expect(result.outcome, state);
    }
    expect(
      transport.calls.where((call) => call.method == 'POST'),
      hasLength(1),
    );
  });

  test(
    'MT5 keeps IDs after a read failure and verifies the exact close target',
    () async {
      const close = S86SimCommand(
        action: S86SimAction.closePosition,
        targetId: '19',
        price: '1.08430',
      );
      var dealReads = 0;
      final transport = _Transport((call) {
        if (call.path == _current) return _verified(call.account);
        if (call.path == '$_orders/positions/close') {
          return _ok({'status': 0, 'trader_id': '27', 'current_time': 1800000});
        }
        if (call.path == '$_orders/status') {
          expect(call.parameters, {'id': '27', 'position_id': '19'});
          return _ok({'status': 1, 'order_id': '31'});
        }
        expect(call.path, '$_orders/deal');
        expect(call.parameters['order_id'], '31');
        if (++dealReads == 1) throw TimeoutException('synthetic timeout');
        return _ok({
          'success': true,
          'order_info': {
            'order_id': '31',
            'symbol': 'EURUSD',
            if (dealReads != 2) 'position_id': dealReads == 3 ? '20' : '19',
          },
        });
      });
      final api = S86SimProtocol(transport);
      const account = S86SimAccount.mt5;
      final accepted = await api.submit(account, close);
      expect(accepted.outcome, S86SimOutcome.pending);
      final statusKnown = await api.reconcile(
        account,
        _operation(close, accepted),
      );
      expect(statusKnown.outcome, S86SimOutcome.unknown);
      expect(statusKnown.receipt['order_id'], '31');
      var result = statusKnown;
      for (final expected in [
        S86SimOutcome.unknown,
        S86SimOutcome.unknown,
        S86SimOutcome.confirmed,
      ]) {
        result = await api.reconcile(account, _operation(close, result));
        expect(result.outcome, expected);
        expect(result.receipt['order_id'], '31');
      }
      expect(
        transport.calls.where((call) => call.path == '$_orders/status'),
        hasLength(1),
      );
      expect(
        transport.calls.where((call) => call.method == 'POST'),
        hasLength(1),
      );
    },
  );

  test(
    'amend requires matching fields and cancel requires history evidence',
    () async {
      const amend = S86SimCommand(
        action: S86SimAction.amendPending,
        targetId: '31',
        price: '1.08300',
        expireTime: 1800000000,
      );
      const cancel = S86SimCommand(
        action: S86SimAction.cancelPending,
        targetId: '31',
      );
      var pendingReads = 0;
      var historyReads = 0;
      final transport = _Transport((call) {
        if (call.path == _current) return _verified(call.account);
        if (call.path == '$_orders/pending/update' ||
            call.path == '$_orders/delete') {
          return _ok({});
        }
        if (call.path == '$_orders/pending/list') {
          if (++pendingReads <= 3) {
            return _page([
              {
                'order_id': '31',
                'symbol': 'EURUSD',
                'direction': pendingReads == 1 ? 1 : 0,
                'pending_price': '1.083',
                'expire_time': 1800000000000,
                'take_profit': '0.00',
                if (pendingReads != 2) 'stop_loss': '',
              },
            ]);
          }
          return _page([]);
        }
        expect(call.method, 'POST');
        expect(call.path, '$_orders/pending/history/list');
        expect(call.parameters['account_id'], _account.id);
        expect(call.parameters['account_type'], 1);
        return _page([
          if (++historyReads != 2)
            {
              'order_id': '31',
              'symbol': 'EURUSD',
              'direction': historyReads == 1 ? 1 : 0,
              'order_status': 'canceled',
            },
        ]);
      });
      final api = S86SimProtocol(transport);
      for (final command in [amend, cancel]) {
        var result = await api.submit(_account, command);
        for (final expected in [
          S86SimOutcome.unknown,
          S86SimOutcome.pending,
          S86SimOutcome.confirmed,
        ]) {
          result = await api.reconcile(_account, _operation(command, result));
          expect(result.outcome, expected);
        }
      }
      expect(
        transport.calls.where(
          (call) => call.method == 'POST' && !call.path.endsWith('/list'),
        ),
        hasLength(2),
      );
    },
  );

  test(
    'local fixture executes and reconciles both simulated platforms',
    () async {
      final store = _MemoryState();
      final transport = S86SimFixtureTransport(store: store);
      final api = S86SimProtocol(transport);
      for (final account in S86SimAccount.values) {
        transport.delayNextConfirmation(account);
        final accepted = await api.submit(account, _market);
        expect(accepted.outcome, S86SimOutcome.pending);
        final delayed = await api.reconcile(
          account,
          _operation(_market, accepted),
        );
        expect(delayed.outcome, S86SimOutcome.unknown);
        final filled = await api.reconcile(
          account,
          _operation(_market, delayed),
        );
        expect(filled.outcome, S86SimOutcome.confirmed);
        expect(transport.writeCountFor(account), 1);

        final opened = (await api.portfolio(account)).positions.single;
        final protect = S86SimCommand(
          action: S86SimAction.amendProtection,
          targetId: opened.id,
          takeProfit: '1.089',
        );
        final protection = await api.submit(account, protect);
        expect(
          (await api.reconcile(
            account,
            _operation(protect, protection),
          )).outcome,
          S86SimOutcome.confirmed,
        );
        final pending = await api.submit(account, _pending);
        expect(pending.outcome, S86SimOutcome.pending);
        expect(
          (await api.reconcile(account, _operation(_pending, pending))).outcome,
          S86SimOutcome.confirmed,
        );
        final portfolio = await api.portfolio(account);
        expect(portfolio.positions.single.takeProfit, '1.089');
        expect(portfolio.pending, hasLength(1));
        expect(portfolio.history, hasLength(1));

        final pendingId = portfolio.pending.single.id;
        final cancel = S86SimCommand(
          action: S86SimAction.cancelPending,
          targetId: pendingId,
        );
        final canceled = await api.submit(account, cancel);
        expect(
          (await api.reconcile(account, _operation(cancel, canceled))).outcome,
          S86SimOutcome.confirmed,
        );
        final afterCancel = await api.portfolio(account);
        expect(afterCancel.pending, isEmpty);
        expect(afterCancel.history, hasLength(2));
        expect(
          afterCancel.history
              .singleWhere((order) => order.id == pendingId)
              .status,
          'canceled',
        );

        final close = S86SimCommand(
          action: S86SimAction.closePosition,
          targetId: opened.id,
          price: '1.08430',
        );
        final closing = await api.submit(account, close);
        expect(
          (await api.reconcile(account, _operation(close, closing))).outcome,
          S86SimOutcome.confirmed,
        );
        final afterClose = await api.portfolio(account);
        expect(afterClose.positions, isEmpty);
        expect(afterClose.history, hasLength(3));
      }
      expect(transport.writeCount, 10);
    },
  );
}
