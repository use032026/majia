import 'dart:async';

typedef _Patch = ({
  String topic,
  String resource,
  String operation,
  String event,
  Object? entity,
  Map<String, dynamic> key,
  Map<String, dynamic> fields,
});

Map<String, dynamic> _map(Object? value) =>
    value is Map<String, dynamic> ? value : const {};

const _failureStates = {
  'rejected',
  'stp_rejected',
  'stp_failed',
  'cancelled',
  'canceled',
  'deleted',
  'expired',
};

String? _id(Object? value) {
  final raw = value is int || value is String ? '$value'.trim() : '';
  final normalized = raw.replaceFirst(RegExp(r'^0+'), '');
  return RegExp(r'^[1-9]\d*$').hasMatch(normalized) ? normalized : null;
}

String? _terminal(_Patch patch) {
  final raw = patch.fields['order_status'] ?? patch.fields['status'];
  final state = '${raw ?? ''}'.trim().toLowerCase();
  if (state == 'filled' || _failureStates.contains(state)) return state;
  final eventState = patch.event.toLowerCase().split(RegExp(r'[.:]')).last;
  return eventState == 'filled' || _failureStates.contains(eventState)
      ? eventState
      : null;
}

class Gts2WriteOutcome {
  const Gts2WriteOutcome(this.success, this.data, {this.status});
  final bool success;
  final Map<String, dynamic> data;
  final String? status;
  bool get needsRejectMessage =>
      !success && message == null && _id(data['reject_code']) != null;

  String? get message {
    for (final key in [
      'reject_message',
      'status_message',
      'reject_reason',
      'business_error_msg',
    ]) {
      final value = data[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }
}

/// Records authenticated private patches from before the HTTP write is sent.
/// An order number from the response is required to associate any result.
class Gts2WriteConfirmation {
  Gts2WriteConfirmation(Stream<Map<String, dynamic>> frames) {
    _subscription = frames.listen(_ingest);
  }

  late final StreamSubscription<Map<String, dynamic>> _subscription;
  final _changes = StreamController<void>.broadcast(sync: true);
  final _patches = <Object, _Patch>{};
  bool _closed = false;

  void _ingest(Map<String, dynamic> frame) {
    final topic = frame['topic'];
    if (_closed ||
        topic is! String ||
        !const {'gts2.order', 'gts2.deal', 'gts2.position'}.contains(topic)) {
      return;
    }
    final payload = _map(frame['payload']);
    final patches = _map(payload['data'])['patches'];
    if (payload['schemaVersion'] != 3 || patches is! List) return;
    for (final raw in patches) {
      final row = _map(raw);
      final key = _map(row['key']);
      final resource = row['resource'], operation = row['operation'];
      if (resource is! String || operation is! String) continue;
      final patch = (
        topic: topic,
        resource: resource,
        operation: operation,
        event: '${payload['event'] ?? ''}',
        entity: payload['entityId'],
        key: key,
        fields: _map(row['fields']),
      );
      final keyNames = key.keys.toList()..sort();
      final identity = key.isEmpty
          ? Object()
          : (
              topic,
              resource,
              operation,
              keyNames.map((name) => '$name=${key[name]}').join(','),
              topic == 'gts2.order'
                  ? _terminal(patch) ??
                        (resource == 'history_pending_orders'
                            ? '${patch.fields['status']}'
                            : '')
                  : '',
            );
      final previous = _patches[identity];
      _patches[identity] = (
        topic: topic,
        resource: resource,
        operation: operation,
        event: patch.event,
        entity: patch.entity,
        key: key,
        fields: {...?previous?.fields, ...patch.fields},
      );
    }
    _changes.add(null);
  }

  Gts2WriteOutcome? resolve({
    required Object? orderId,
    Object? closePositionId,
    bool pending = false,
    bool Function(Map<String, dynamic>)? pendingMatches,
  }) {
    final order = _id(orderId), closePosition = _id(closePositionId);
    if (order == null || closePositionId != null && closePosition == null) {
      return null;
    }
    final orders = _patches.values.where(
      (patch) =>
          patch.topic == 'gts2.order' &&
          _id(
                patch.fields['order_id'] ??
                    patch.key['order_id'] ??
                    (patch.resource == 'order_status' ? null : patch.entity),
              ) ==
              order,
    );
    for (final patch in orders) {
      final state = _terminal(patch);
      if (_failureStates.contains(state)) {
        return Gts2WriteOutcome(false, patch.fields, status: state);
      }
      if (pending &&
          patch.resource == 'history_pending_orders' &&
          patch.operation == 'upsert' &&
          const {'2', '3', '4'}.contains('${patch.fields['status']}')) {
        return Gts2WriteOutcome(false, patch.fields);
      }
    }
    if (pending) {
      final found = orders
          .where(
            (patch) =>
                patch.resource == 'pending_orders' &&
                patch.operation == 'upsert' &&
                pendingMatches?.call(patch.fields) == true,
          )
          .firstOrNull;
      return found == null ? null : Gts2WriteOutcome(true, found.fields);
    }
    if (closePosition == null &&
        !orders.any((patch) => _terminal(patch) == 'filled')) {
      return null;
    }
    for (final deal in _patches.values.where(
      (patch) =>
          patch.topic == 'gts2.deal' &&
          patch.resource == 'deals' &&
          patch.operation == 'upsert' &&
          _id(patch.fields['order_id'] ?? patch.key['order_id']) == order,
    )) {
      final position = _id(
        deal.fields['position_id'] ?? deal.key['position_id'],
      );
      if (position == null ||
          closePosition != null && position != closePosition) {
        continue;
      }
      final matched = _patches.values
          .where(
            (patch) =>
                patch.topic == 'gts2.position' &&
                patch.resource == 'positions' &&
                _id(patch.key['position_id'] ?? patch.entity) == position &&
                patch.operation ==
                    (closePosition == null ? 'upsert' : 'remove'),
          )
          .firstOrNull;
      if (matched != null) {
        return Gts2WriteOutcome(true, {...matched.fields, ...deal.fields});
      }
    }
    return null;
  }

  /// A correlated private result can finish while a read is still in flight.
  Future<T> race<T>(T? Function() push, Future<T> Function() read) async {
    final existing = push();
    if (existing != null) return existing;
    if (_closed) return read();
    final result = Completer<T>();
    final updates = _changes.stream.listen((_) {
      final confirmed = push();
      if (confirmed != null && !result.isCompleted) result.complete(confirmed);
    });
    try {
      return await Future.any([result.future, Future<T>.sync(read)]);
    } finally {
      unawaited(updates.cancel());
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    unawaited(_subscription.cancel());
    unawaited(_changes.close());
  }
}
