import 'dart:convert';

import 'package:uuid/uuid.dart';

typedef RowData = Map<String, dynamic>;

extension Fields on RowData {
  String s(String key) => this[key]?.toString() ?? '';
  int i(String key) => this[key] is int ? this[key] as int : 0;
  bool flag(String key) => this[key] == true;
  List<RowData> rows(String key) =>
      (this[key] as List? ?? const []).cast<RowData>();
  RowData copy() => jsonDecode(jsonEncode(this)) as RowData;
}

String uid() => const Uuid().v4();
String now() => DateTime.now().toIso8601String();

int? cents(String input) {
  final raw = input.trim().replaceAll('，', '.').replaceAll(',', '.');
  if (!RegExp(r'^\d{1,12}(\.\d{0,2})?$').hasMatch(raw)) return null;
  final parts = raw.split('.');
  return int.parse(parts.first) * 100 +
      (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
}

String decimal(int value) =>
    '${value ~/ 100}.${(value.abs() % 100).toString().padLeft(2, '0')}';
String money(int value) => '${value < 0 ? "−" : ""}¥${decimal(value.abs())}';
int quote(RowData t) => t
    .rows('charges')
    .fold<int>(0, (n, r) => n + r.i('quantity') * r.i('price'));
int total(RowData t) => t['finalPrice'] as int? ?? quote(t);
int paid(RowData t) =>
    t.rows('payments').fold<int>(0, (n, r) => n + r.i('amount'));
int due(RowData t) => total(t) - paid(t);
bool overdue(RowData t) =>
    t.i('status') < 6 &&
    !t.flag('archived') &&
    t.s('deletedAt').isEmpty &&
    (DateTime.tryParse(t.s('expectedAt'))?.isBefore(DateTime.now()) ?? false);
String masked(String phone) {
  if (phone.isEmpty) return '';
  if (phone.length < 6) return '••••';
  return '${phone.substring(0, phone.length >= 10 ? 3 : 1)}••••${phone.substring(phone.length - (phone.length >= 10 ? 4 : 2))}';
}
