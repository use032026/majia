import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market/src/simulation/s86_sim_data.dart';
import 'package:s86_market/src/simulation/s86_sim_fixture.dart';

const _root = '/violet/api/transaction';
const _gts2 = S86SimAccount.gts2;
const _mt5 = S86SimAccount.mt5;
const _order = {
  'symbol': 'EURUSD',
  'direction': 0,
  'lots': '0.09',
  'price': '1.08430',
};

final class _MemoryStore implements S86SimStateStore {
  final _values = <String, String>{};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;
}

Future<Map<String, Object?>> _data(
  S86SimFixtureTransport fixture,
  S86SimAccount account,
  String method,
  String endpoint, [
  Map<String, Object?> parameters = const {},
]) async {
  final response = await fixture.request(
    account,
    method,
    '$_root/$endpoint',
    parameters: parameters,
  );
  expect(response['code'], 0);
  return response['data']! as Map<String, Object?>;
}

Map<String, Object?> _onlyRow(Map<String, Object?> data) {
  expect(data['count'], 1);
  return (data['orders']! as List).single as Map<String, Object?>;
}

void main() {
  test(
    'GTS2 keeps pending orders separate and reconciles amend and cancel',
    () async {
      final store = _MemoryStore();
      final fixture = S86SimFixtureTransport(store: store);
      expect(await _data(fixture, _gts2, 'GET', 'accounts/current'), {
        'id': '530001',
        'type': 1,
        'platform': 'GTS2',
        'is_current': true,
        'is_active': true,
        'status': 0,
      });

      final placed = await _data(fixture, _gts2, 'POST', 'orders/pending', {
        ..._order,
        'pending_type': 1,
        'expire_time': 1987654321,
      });
      final id = placed['order_id'];
      final pending = _onlyRow(
        await _data(fixture, _gts2, 'GET', 'orders/pending/list'),
      );
      expect(pending['order_id'], id);
      expect(pending['order_type'], 'stop');
      expect(pending['expire_time'], 1987654321);
      expect(
        (await _data(fixture, _gts2, 'GET', 'orders/position/list'))['count'],
        0,
      );

      await _data(fixture, _gts2, 'POST', 'orders/pending/update', {
        'order_id': id,
        'price': '1.08500',
        'take_profit': '1.09100',
        'stop_loss': '1.08100',
        'expire_time': 0,
      });
      final amended = _onlyRow(
        await _data(fixture, _gts2, 'GET', 'orders/pending/list'),
      );
      expect(amended['order_id'], id);
      expect(amended['pending_price'], '1.08500');
      expect(amended['take_profit'], '1.09100');
      expect(amended['stop_loss'], '1.08100');
      expect(amended['expire_time'], 0);
      await _data(fixture, _gts2, 'POST', 'orders/delete', {'order_id': id});

      final reopened = S86SimFixtureTransport(store: store);
      expect(
        (await _data(reopened, _gts2, 'GET', 'orders/pending/list'))['count'],
        0,
      );
      final canceled = _onlyRow(
        await _data(reopened, _gts2, 'POST', 'orders/pending/history/list'),
      );
      expect(canceled['order_id'], id);
      expect(canceled['order_status'], 'canceled');
      expect(
        (await _data(reopened, _gts2, 'POST', 'orders/history/list'))['count'],
        0,
      );
      expect(fixture.writeCount, 3);
    },
  );

  test(
    'MT5 read timeout preserves the committed order and reconciles after reopen',
    () async {
      final store = _MemoryStore();
      final fixture = S86SimFixtureTransport(store: store);
      fixture.delayNextConfirmation(_mt5);
      await _data(fixture, _mt5, 'POST', 'orders/pending', {
        ..._order,
        'expire_time': 1987654321,
      });
      expect(
        (await _data(fixture, _mt5, 'GET', 'orders/pending/list'))['count'],
        1,
      );
      final receipt = await _data(
        fixture,
        _mt5,
        'POST',
        'orders/position',
        _order,
      );
      expect(receipt['status'], 0);
      expect(receipt['trader_id'], isNotNull);
      expect(receipt['order_id'], isNull);

      final reopened = S86SimFixtureTransport(store: store);
      final tracker = {'id': receipt['trader_id']};
      await expectLater(
        _data(reopened, _mt5, 'GET', 'orders/status', tracker),
        throwsA(isA<TimeoutException>()),
      );
      final resolved = await _data(
        reopened,
        _mt5,
        'GET',
        'orders/status',
        tracker,
      );
      expect(resolved['status'], 1);
      final deal = await _data(reopened, _mt5, 'GET', 'orders/deal', {
        'id': resolved['order_id'],
      });
      final fill = deal['order_info']! as Map<String, Object?>;
      expect(deal['success'], isTrue);
      expect(fill['order_id'], resolved['order_id']);
      expect(fill['order_status'], 'filled');
      expect(int.parse(fill['deal_id']! as String), greaterThan(0));

      final opened = _onlyRow(
        await _data(reopened, _mt5, 'GET', 'orders/position/list'),
      );
      expect(opened['position_id'], fill['position_id']);
      expect(opened['lots'], '0.09');
      await _data(reopened, _mt5, 'POST', 'orders/position/update', {
        'position_id': opened['position_id'],
        'take_profit': '1.09100',
        'stop_loss': '1.08100',
      });
      final amended = _onlyRow(
        await _data(reopened, _mt5, 'GET', 'orders/position/list'),
      );
      expect(amended['take_profit'], '1.09100');
      expect(amended['stop_loss'], '1.08100');

      // Closing the exact decimal quantity must leave no floating-point residue.
      final partial = await _data(
        reopened,
        _mt5,
        'POST',
        'orders/positions/close',
        {
          'position_id': opened['position_id'],
          'lots': '0.03',
          'price': '1.08420',
        },
      );
      expect(partial['trader_id'], isNotNull);
      expect(
        _onlyRow(
          await _data(reopened, _mt5, 'GET', 'orders/position/list'),
        )['lots'],
        '0.06',
      );
      await _data(reopened, _mt5, 'POST', 'orders/positions/close', {
        'position_id': opened['position_id'],
        'lots': '0.06',
        'price': '1.08420',
      });
      expect(
        (await _data(reopened, _mt5, 'GET', 'orders/position/list'))['count'],
        0,
      );
      expect(
        (await _data(reopened, _mt5, 'POST', 'orders/history/list'))['count'],
        3,
      );
      expect(fixture.writeCount, 2);
      expect(reopened.writeCount, 3);
    },
  );

  test(
    'ledger is account-scoped and serialized across fixture instances',
    () async {
      final store = _MemoryStore();
      final first = S86SimFixtureTransport(store: store);
      final second = S86SimFixtureTransport(store: store);
      final writes = await Future.wait([
        _data(first, _gts2, 'POST', 'orders/position', _order),
        _data(second, _gts2, 'POST', 'orders/position', _order),
      ]);
      expect(writes[0]['order_id'], isNot(writes[1]['order_id']));
      expect(
        (await _data(first, _gts2, 'GET', 'orders/position/list'))['count'],
        2,
      );
      expect(
        (await _data(second, _mt5, 'GET', 'orders/position/list'))['count'],
        0,
      );

      final mismatch = await second.request(
        _mt5,
        'POST',
        '$_root/orders/position',
        parameters: {..._order, 'account_id': _gts2.id},
      );
      expect(mismatch['code'], isNot(0));
      expect(second.writeCountFor(_mt5), 0);
      await _data(second, _mt5, 'POST', 'orders/position', _order);
      final gts2Positions = await _data(
        first,
        _gts2,
        'GET',
        'orders/position/list',
      );
      final gts2Position = (gts2Positions['orders']! as List).last as Map;
      final staleTarget = await second.request(
        _mt5,
        'POST',
        '$_root/orders/position/update',
        parameters: {'position_id': gts2Position['position_id']},
      );
      expect(staleTarget['code'], isNot(0));
      final invalidRemotePath = await second.request(
        _mt5,
        'POST',
        'https://fixture.example.invalid$_root/orders/position',
      );
      expect(invalidRemotePath['code'], isNot(0));
      expect(second.writeCount, 2);
    },
  );
}
