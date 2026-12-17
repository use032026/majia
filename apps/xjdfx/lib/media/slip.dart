import 'package:flutter/material.dart';

import '../media.dart';
import '../model.dart';
import '../ui.dart';

enum LineKind { title, meta, section, field, item, total, photo }

/// Customer-facing content only. Preview and all export formats consume
/// the same allowlist. Internal notes, costs and attachments never enter it.
class SlipLine {
  const SlipLine(this.kind, this.text, {this.label = '', this.photo = ''});
  final LineKind kind;
  final String text;
  final String label;
  final String photo;

  TextSpan span() {
    const ink = Color(0xff15213b);
    const subtle = Color(0xff53617c);
    final (color, fontSize, weight) = switch (kind) {
      LineKind.title => (ink, 23.0, FontWeight.w800),
      LineKind.meta || LineKind.photo => (subtle, 12.0, FontWeight.w500),
      LineKind.section => (blue, 13.0, FontWeight.w700),
      LineKind.total => (blue, 18.0, FontWeight.w700),
      _ => (ink, 14.0, FontWeight.w500),
    };
    return TextSpan(
      style: TextStyle(
        color: color,
        fontSize: fontSize,
        fontWeight: weight,
        height: 1.45,
        decoration: TextDecoration.none,
      ),
      children: [
        if (label.isNotEmpty)
          TextSpan(
            text: '$label   ',
            style: TextStyle(
              color: kind == LineKind.total ? blue : subtle,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        TextSpan(text: text),
      ],
    );
  }
}

String receiptKind(BuildContext context, int kind) => switch (kind) {
  1 => tr(context, '报价单', 'Estimate'),
  2 => tr(context, '交付单', 'Handover'),
  _ => tr(context, '接机单', 'Intake'),
};

List<SlipLine> receiptLines(
  BuildContext context,
  RowData ticket,
  RowData settings, {
  required int kind,
  required String issuedAt,
  bool customer = true,
  bool phone = false,
  bool serial = false,
  Set<String> selected = const {},
}) {
  String t(String zh, String en) => tr(context, zh, en);
  final result = <SlipLine>[];
  void add(
    LineKind kind,
    String value, {
    String label = '',
    String photo = '',
  }) {
    if (value.trim().isNotEmpty || photo.isNotEmpty) {
      result.add(SlipLine(kind, value.trim(), label: label, photo: photo));
    }
  }

  void field(String label, String value) =>
      add(LineKind.field, value, label: label);
  void section(String zh, String en) => add(LineKind.section, t(zh, en));
  String join(List<String> values) =>
      values.where((v) => v.trim().isNotEmpty).join('  ·  ');

  add(LineKind.title, receiptKind(context, kind));
  add(
    LineKind.meta,
    join([ticket.s('number'), dateLabel(issuedAt, time: true)]),
  );
  add(LineKind.field, settings.s('shop'));
  add(LineKind.meta, join([settings.s('shopPhone'), settings.s('address')]));
  section('设备信息', 'Device');
  final model = deviceName(context, ticket);
  final category = typeName(context, ticket.s('type'));
  add(
    LineKind.field,
    join([model, if (model != category) category, ticket.s('color')]),
  );
  if (serial) {
    field(t('设备编号', 'Serial'), ticket.s('serial'));
    field('IMEI', ticket.s('imei'));
  }
  if (customer) field(t('客户', 'Customer'), ticket.s('customer'));
  if (phone) field(t('电话', 'Phone'), ticket.s('phone'));
  field(
    t('随附配件', 'Accessories'),
    (ticket['accessories'] as List? ?? const []).join(' / '),
  );
  field(t('接机时间', 'Received'), dateLabel(ticket.s('createdAt'), time: true));
  if (kind != 2) {
    field(t('预计完成', 'Due'), dateLabel(ticket.s('expectedAt'), time: true));
  } else {
    field(
      t('交付时间', 'Delivered'),
      dateLabel(ticket.s('deliveredAt'), time: true),
    );
  }
  field(t('故障描述', 'Issue'), ticket.s('problem'));
  if (kind != 0) {
    field(t('检测结论', 'Diagnosis'), ticket.s('diagnosis'));
    field(t('维修方案', 'Repair plan'), ticket.s('solution'));
  }
  section('费用明细', 'Charges');
  for (final item in ticket.rows('charges')) {
    final count = item.i('quantity');
    final price = item.i('price');
    final category = switch (item.s('type')) {
      'part' => t('配件', 'Part'),
      'labor' => t('人工', 'Labor'),
      'supply' => t('耗材', 'Supply'),
      _ => t('其他', 'Other'),
    };
    add(LineKind.item, item.s('name').isEmpty ? category : item.s('name'));
    add(
      LineKind.meta,
      '$count × ${money(price)}   =   ${money(price * count)}',
    );
  }
  field(t('报价合计', 'Quoted total'), money(quote(ticket)));
  if (kind == 2 || ticket['finalPrice'] != null) {
    field(t('最终金额', 'Final amount'), money(total(ticket)));
  }
  for (final item in ticket.rows('payments')) {
    final label = item.s('type') == 'deposit'
        ? t('订金', 'Deposit')
        : t('收款', 'Payment');
    add(
      LineKind.meta,
      join([label, dateLabel(item.s('paidAt')), money(item.i('amount'))]),
    );
  }
  field(t('已收金额', 'Paid'), money(paid(ticket)));
  final balance = due(ticket);
  add(
    LineKind.total,
    money(balance.abs()),
    label: balance < 0 ? t('应退', 'Refund due') : t('待收', 'Balance due'),
  );
  if (kind == 2 &&
      [
        'warranty',
        'warrantyUntil',
        'deliveryNote',
      ].any((key) => ticket.s(key).isNotEmpty)) {
    section('交付说明', 'Handover details');
    field(t('保修说明', 'Warranty'), ticket.s('warranty'));
    field(t('保修至', 'Valid through'), dateLabel(ticket.s('warrantyUntil')));
    field(t('交付备注', 'Notes'), ticket.s('deliveryNote'));
  }
  if (selected.isNotEmpty) {
    section('验机照片', 'Device photos');
    for (final photo in ticket.rows('photos')) {
      if (!selected.contains(photo.s('id'))) continue;
      // Fail closed if edits are expected. Never silently substitute an
      // unredacted original when the annotated image cannot be read.
      final useEdits =
          photo.s('edited').isNotEmpty || photo.rows('marks').isNotEmpty;
      add(
        LineKind.photo,
        join([photoStage(context, photo.i('stage')), photo.s('caption')]),
        photo: useEdits ? photo.s('edited') : photo.s('original'),
      );
    }
  }
  return result;
}
