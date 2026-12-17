part of '../store.dart';

void _require(bool ok, String field) {
  if (!ok) throw FormatException('Invalid XJDFX field: $field');
}

final _validName = RegExp(r'^[A-Za-z0-9_-]{1,180}(?:\.[A-Za-z0-9]{1,12})?$');

Iterable<String> _mediaNames(RowData t) sync* {
  for (final category in ['photos', 'attachments']) {
    for (final file in t.rows(category)) {
      for (final key in [
        'original',
        if (category == 'photos') ...['edited', 'thumb'],
      ]) {
        final name = file.s(key);
        if (key != 'original' && name.isEmpty) continue;
        _require(file[key] is String && _validName.hasMatch(name), key);
        yield name;
      }
    }
  }
}

void _mapMedia(RowData t, String Function(String) map) {
  for (final category in ['photos', 'attachments']) {
    for (final file in t.rows(category)) {
      for (final key in [
        'original',
        if (category == 'photos') ...['edited', 'thumb'],
      ]) {
        if (file.s(key).isNotEmpty) file[key] = map(file.s(key));
      }
    }
  }
}

Set<String> _snapshotMedia(RowData snapshot) => {
  for (final ticket in snapshot.rows('tickets')) ..._mediaNames(ticket),
  if (snapshot['draft'] case final RowData draft) ..._mediaNames(draft),
};

void _checkDates(RowData row, List<String> extra) {
  for (final k in ['createdAt', 'updatedAt', 'deletedAt', ...extra]) {
    if (row.s(k).isNotEmpty) _require(DateTime.tryParse(row.s(k)) != null, k);
  }
}

void _checkId(RowData row, Set<String> ids) {
  _require(
    row['id'] is String && row.s('id').isNotEmpty && ids.add(row.s('id')),
    'id',
  );
}

void _checkPhotos(RowData t) {
  for (final photo in t.rows('photos')) {
    _require(photo.s('thumb').isNotEmpty, 'thumb');
    _require(
      photo.rows('marks').isEmpty || photo.s('edited').isNotEmpty,
      'edited',
    );
    _require(
      photo['stage'] == null ||
          (photo['stage'] is int &&
              photo.i('stage') >= 0 &&
              photo.i('stage') <= 2),
      'stage',
    );
    for (final mark in photo.rows('marks')) {
      final tool = mark.s('tool');
      final points = mark['points'];
      _require(
        ['circle', 'ink', 'text', 'arrow', 'mosaic'].contains(tool) &&
            points is List &&
            points.length.isEven &&
            points.length >= (tool == 'text' ? 2 : 4) &&
            points.every((v) => v is num && v >= 0 && v <= 1),
        'marks',
      );
    }
  }
}

void _checkTicket(RowData t) {
  _require(t['type'] is String && t.s('type').trim().isNotEmpty, 'type');
  _require(
    t['problem'] is String && t.s('problem').trim().isNotEmpty,
    'problem',
  );
  _require(
    t['status'] is int && t.i('status') >= 0 && t.i('status') < 8,
    'status',
  );
  _require(t['number'] is String && t.s('number').isNotEmpty, 'number');
  _require(t.s('createdAt').isNotEmpty && t.s('updatedAt').isNotEmpty, 'dates');
  _checkDates(t, ['expectedAt', 'deliveredAt', 'reminderAt', 'warrantyUntil']);
  _require(t['archived'] == null || t['archived'] is bool, 'archived');
  if (t['accessories'] case final Object items) {
    _require(
      items is List && items.every((value) => value is String),
      'accessories',
    );
  }
  _checkPhotos(t);
  for (final key in [
    'charges',
    'payments',
    'events',
    'photos',
    'attachments',
  ]) {
    final seen = <String>{};
    for (final entry in t.rows(key)) {
      _checkId(entry, seen);
    }
  }
  _require(t.rows('events').isNotEmpty, 'events');
  for (final event in t.rows('events')) {
    for (final key in ['from', 'to']) {
      _require(event[key] is int && event.i(key) >= 0 && event.i(key) < 8, key);
    }
    _checkDates(event, []);
  }
  // Do not allow multiplication or cumulative totals to wrap the integer range.
  const max = 9007199254740991;
  var chargeRoom = max, costRoom = max, paidRoom = max;
  for (final item in t.rows('charges')) {
    final quantity = item.i('quantity');
    _require(quantity > 0, 'quantity');
    _require(
      item['price'] is int &&
          item.i('price') >= 0 &&
          item.i('price') <= chargeRoom ~/ quantity,
      'price',
    );
    _require(
      item['cost'] == null ||
          (item['cost'] is int &&
              item.i('cost') >= 0 &&
              item.i('cost') <= costRoom ~/ quantity),
      'cost',
    );
    chargeRoom -= quantity * item.i('price');
    costRoom -= quantity * item.i('cost');
  }
  for (final item in t.rows('payments')) {
    _require(
      item['amount'] is int &&
          item.i('amount') >= 0 &&
          item.i('amount') <= paidRoom,
      'payment',
    );
    paidRoom -= item.i('amount');
  }
  _require(
    t['finalPrice'] == null ||
        (t['finalPrice'] is int &&
            t.i('finalPrice') >= 0 &&
            t.i('finalPrice') <= max),
    'finalPrice',
  );
}

void _checkSnapshot(RowData snapshot) {
  final numbers = <String>{};
  for (final kind in ['tickets', 'customer', 'device']) {
    _require(snapshot[kind] is List, kind);
    final seen = <String>{};
    for (final row in snapshot.rows(kind)) {
      _checkId(row, seen);
      if (kind == 'tickets') {
        _checkTicket(row);
        _require(numbers.add(row.s('number')), 'duplicate number');
      } else {
        _checkDates(row, []);
      }
    }
  }
  final sequences = snapshot['sequence'] as RowData;
  for (final e in sequences.entries) {
    _require(
      RegExp(r'^\d{8}$').hasMatch(e.key) &&
          e.value is int &&
          e.value >= 0 &&
          e.value < 9007199254740991,
      'sequence',
    );
  }
  final settings = snapshot['settings'] as RowData;
  for (final key in [
    'shop',
    'address',
    'shopPhone',
    'prefix',
    'theme',
    'language',
    'font',
  ]) {
    _require(settings[key] == null || settings[key] is String, key);
  }
  for (final key in ['mask', 'lock', 'reminders', 'onboarded']) {
    _require(settings[key] == null || settings[key] is bool, key);
  }
  final templates = <String>{};
  for (final row in settings.rows('templates')) {
    _checkId(row, templates);
    _require(row['name'] is String && row['category'] is String, 'template');
  }
  if (snapshot['draft'] != null) {
    final draft = snapshot['draft'] as RowData;
    if (draft.s('id').isNotEmpty) {
      _require(
        snapshot
            .rows('tickets')
            .any(
              (t) =>
                  t.s('id') == draft.s('id') &&
                  t.s('number') == draft.s('number'),
            ),
        'draft parent',
      );
    }
    _checkPhotos(draft);
    for (final key in ['charges', 'payments', 'attachments', 'events']) {
      draft.rows(key).toList();
    }
    if (draft['accessories'] case final Object items) {
      _require(
        items is List && items.every((value) => value is String),
        'draft accessories',
      );
    }
  }
}
