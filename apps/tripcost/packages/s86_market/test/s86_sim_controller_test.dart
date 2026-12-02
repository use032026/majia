import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market/src/simulation/s86_sim_controller.dart';
import 'package:s86_market/src/simulation/s86_sim_data.dart';

const _gts2 = S86SimAccount.gts2;
const _mt5 = S86SimAccount.mt5;
const _place = S86SimCommand(action: S86SimAction.placeMarket, price: '1.15');
const _pending = S86SimTrade(
  id: '1701',
  symbol: 'EURUSD',
  side: S86SimSide.buy,
  lots: '0.02',
  price: '1.15',
);
const _position = S86SimTrade(
  id: '1702',
  symbol: 'EURUSD',
  side: S86SimSide.buy,
  lots: '0.02',
  price: '1.15',
);
const _receipt = {'order_id': '1703', 'position_id': '1702'};
const _ack = S86SimResult(outcome: S86SimOutcome.pending, receipt: _receipt);
const _confirmed = S86SimResult(
  outcome: S86SimOutcome.confirmed,
  receipt: _receipt,
);

String _key(S86SimAccount account) =>
    'tripcost.s86.simulation.v5.operation.${account.id}';

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  late _FakeApi api;
  late _FakeStore store;
  late S86SimController controller;

  setUp(() {
    api = _FakeApi();
    store = _FakeStore();
    controller = S86SimController(api: api, store: store);
  });

  tearDown(() => controller.dispose());

  test(
    'reservation is durable before submit and rapid taps send once',
    () async {
      final submission = Completer<S86SimResult>();
      api.onSubmit = (account, command) {
        final saved = store.operation(account);
        expect(saved?.command.toJson(), command.toJson());
        expect(saved?.result.outcome, S86SimOutcome.unknown);
        return submission.future;
      };
      expect(controller.canSubmit, isFalse);
      await controller.initialize();
      expect(controller.canSubmit, isTrue);
      final started = controller.submit(_place);
      expect(controller.busy, isTrue);
      await controller.submit(_place);
      await _settle();
      expect(api.submissions, [(_gts2, _place)]);

      submission.complete(_ack);
      await started;
      expect(controller.canSubmit, isFalse);
      expect(controller.canReconcile, isTrue);
      expect(store.operation(_gts2)?.result.receipt, _receipt);
    },
  );

  test(
    'timeout before receipt remains protected across controller recreation',
    () async {
      api.onSubmit = (_, _) async => throw TimeoutException('before receipt');
      await controller.submit(_place);
      final id = controller.operation?.id;
      expect(controller.operation?.result.outcome, S86SimOutcome.unknown);
      expect(id, isNotNull);

      final restored = S86SimController(api: api, store: store);
      addTearDown(restored.dispose);
      await restored.initialize();
      expect(restored.operation?.id, id);
      expect(restored.canSubmit, isFalse);
      await restored.submit(_place);
      expect(restored.error, contains('已有结果待确认'));
      expect(api.submissions, [(_gts2, _place)]);

      await restored.reconcile();
      expect(api.lookups.single.$2.id, id);
      expect(api.lookups.single.$2.result.receipt, isEmpty);
      expect(restored.operation?.result.outcome, S86SimOutcome.unknown);
      expect(restored.canSubmit, isFalse);
      expect(api.submissions, hasLength(1));
    },
  );

  test(
    'accepted receipt survives lookup outage and later portfolio reconciliation',
    () async {
      await controller.submit(_place);
      final id = controller.operation?.id;
      api.onReconcile = (_, _) async => throw TimeoutException('lookup');
      await controller.reconcile();
      expect(controller.operation?.id, id);
      expect(controller.operation?.result.outcome, S86SimOutcome.unknown);
      expect(store.operation(_gts2)?.result.receipt, _receipt);

      final restored = S86SimController(api: api, store: store);
      addTearDown(restored.dispose);
      await restored.initialize();
      api.onReconcile = (account, operation) async {
        expect(operation.result.receipt, _receipt);
        api.portfolios[account] = const S86SimPortfolio(positions: [_position]);
        return _confirmed;
      };
      await restored.reconcile();
      expect(restored.operation?.id, id);
      expect(restored.operation?.result.outcome, S86SimOutcome.confirmed);
      expect(restored.portfolio.positions.single.id, _position.id);
      expect(restored.canSubmit, isTrue);
      expect(api.submissions, [(_gts2, _place)]);
    },
  );

  test(
    'a corrupt reservation blocks one account without affecting the other',
    () async {
      store.values[_key(_gts2)] = '{broken ';
      await controller.initialize();
      expect(controller.ready, isFalse);
      expect(controller.error, contains('记录无法读取'));
      await controller.submit(_place);
      expect(api.submissions, isEmpty);
      expect(store.values[_key(_gts2)], '{broken ');

      await controller.selectAccount(_mt5);
      expect(controller.ready, isTrue);
      await controller.submit(_place);
      expect(api.submissions, [(_mt5, _place)]);
      expect(store.operation(_mt5)?.result.outcome, S86SimOutcome.pending);
    },
  );

  test('failed reservation write never dispatches a command', () async {
    store.beforeWrite = (_, _) async =>
        throw StateError('fixture store unavailable');
    await controller.submit(_place);
    expect(controller.error, contains('记录无法保存'));
    expect(controller.ready, isFalse);
    expect(api.submissions, isEmpty);
    expect(store.values, isEmpty);
  });

  test(
    'late receipt is saved for its account without changing the current view',
    () async {
      final oldReceipt = Completer<S86SimResult>();
      api.onSubmit = (_, _) => oldReceipt.future;
      api.portfolios[_mt5] = const S86SimPortfolio(pending: [_pending]);
      final started = controller.submit(_place);
      await _settle();
      expect(api.submissions, [(_gts2, _place)]);

      await controller.selectAccount(_mt5);
      expect(controller.operation, isNull);
      expect(controller.portfolio.pending.single.id, _pending.id);
      oldReceipt.complete(_ack);
      await started;
      expect(controller.account, _mt5);
      expect(controller.operation, isNull);
      expect(controller.portfolio.pending.single.id, _pending.id);
      expect(store.operation(_gts2)?.result.receipt, _receipt);

      await controller.selectAccount(_gts2);
      expect(controller.operation?.result.receipt, _receipt);
      expect(controller.canSubmit, isFalse);
    },
  );

  test(
    'switching while reservation writes prevents stale account dispatch',
    () async {
      final write = Completer<void>();
      store.beforeWrite = (_, operation) =>
          operation.result.outcome == S86SimOutcome.unknown
          ? write.future
          : Future<void>.value();
      final started = controller.submit(_place);
      await _settle();
      await controller.selectAccount(_mt5);
      write.complete();
      await started;
      expect(api.submissions, isEmpty);
      expect(controller.account, _mt5);
      expect(store.operation(_gts2)?.result.outcome, S86SimOutcome.rejected);
    },
  );

  test(
    'authoritative target rejects no-op, changed side or excess close volume',
    () async {
      api.portfolios[_gts2] = const S86SimPortfolio(
        positions: [_position],
        pending: [_pending],
      );
      await controller.initialize();
      await controller.submit(
        const S86SimCommand(
          action: S86SimAction.amendPending,
          targetId: '1701',
          price: '1.150000',
        ),
      );
      expect(controller.error, contains('先修改挂单'));
      await controller.submit(
        const S86SimCommand(
          action: S86SimAction.cancelPending,
          targetId: '1701',
          side: S86SimSide.sell,
        ),
      );
      expect(controller.error, contains('已变化'));
      await controller.submit(
        const S86SimCommand(
          action: S86SimAction.closePosition,
          targetId: '1702',
          price: '1.15',
          lots: '0.020000000001',
        ),
      );
      expect(controller.error, contains('超过当前可平手数'));
      expect(api.submissions, isEmpty);

      api.portfolios[_gts2] = const S86SimPortfolio();
      await controller.submit(
        const S86SimCommand(
          action: S86SimAction.cancelPending,
          targetId: '1701',
        ),
      );
      expect(controller.error, contains('已变化'));
      expect(api.submissions, isEmpty);
    },
  );

  test(
    'two controllers using one store cannot reserve the same account concurrently',
    () async {
      final second = S86SimController(api: api, store: store);
      addTearDown(second.dispose);
      final firstCommand = controller.submit(_place);
      final secondCommand = second.submit(_place);
      await Future.wait([firstCommand, secondCommand]);
      expect(api.submissions, [(_gts2, _place)]);
      expect(second.error, contains('已有结果待确认'));
      expect(second.operation?.id, controller.operation?.id);
    },
  );
}

final class _FakeStore implements S86SimStateStore {
  final values = <String, String>{};
  Future<void> Function(String, S86SimOperation)? beforeWrite;

  S86SimOperation? operation(S86SimAccount account) {
    final raw = values[_key(account)];
    return raw == null ? null : _decode(raw);
  }

  S86SimOperation _decode(String raw) =>
      S86SimOperation.fromJson(jsonDecode(raw) as Map<String, Object?>);

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    await beforeWrite?.call(key, _decode(value));
    values[key] = value;
  }
}

final class _FakeApi implements S86SimApi {
  final portfolios = <S86SimAccount, S86SimPortfolio>{};
  final submissions = <(S86SimAccount, S86SimCommand)>[];
  final lookups = <(S86SimAccount, S86SimOperation)>[];
  Future<S86SimResult> Function(S86SimAccount, S86SimCommand)? onSubmit;
  Future<S86SimResult> Function(S86SimAccount, S86SimOperation)? onReconcile;

  @override
  Future<S86SimResult> submit(S86SimAccount account, S86SimCommand command) {
    submissions.add((account, command));
    return onSubmit?.call(account, command) ?? Future.value(_ack);
  }

  @override
  Future<S86SimResult> reconcile(
    S86SimAccount account,
    S86SimOperation operation,
  ) {
    lookups.add((account, operation));
    return onReconcile?.call(account, operation) ??
        Future.value(const S86SimResult(outcome: S86SimOutcome.unknown));
  }

  @override
  Future<S86SimPortfolio> portfolio(S86SimAccount account) async =>
      portfolios[account] ?? const S86SimPortfolio();
}
