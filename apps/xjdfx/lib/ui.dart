import 'dart:math' as math;

import 'package:flutter/cupertino.dart'
    show
        CupertinoActionSheet,
        CupertinoActionSheetAction,
        CupertinoAlertDialog,
        CupertinoDialogAction,
        CupertinoDatePicker,
        CupertinoDatePickerMode,
        showCupertinoDialog,
        showCupertinoModalPopup;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'model.dart';
import 'store.dart';

/// Offstage routes stay mounted while the app is locked. Sensitive platform
/// views must be removed too, so the camera cannot resume behind the lock.
class AppPrivacy extends InheritedWidget {
  const AppPrivacy({required this.locked, required super.child, super.key});
  final bool locked;

  static bool lockedOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppPrivacy>()?.locked ?? false;

  @override
  bool updateShouldNotify(AppPrivacy oldWidget) => locked != oldWidget.locked;
}

const blue = Color(0xff2356df);
const channel = MethodChannel('xjdfx/device');
String tr(BuildContext c, String zh, String en) =>
    Localizations.localeOf(c).languageCode == 'zh' ? zh : en;
String statusName(BuildContext c, int index) => tr(
  c,
  ['已接机', '检测中', '待客户确认', '等待配件', '维修中', '待取机', '已交付', '已取消'][index],
  [
    'Received',
    'Inspecting',
    'Awaiting approval',
    'Waiting for parts',
    'Repairing',
    'Ready for pickup',
    'Delivered',
    'Cancelled',
  ][index],
);
String typeName(BuildContext c, String key) => switch (key) {
  'phone' => tr(c, '手机', 'Phone'),
  'tablet' => tr(c, '平板', 'Tablet'),
  'computer' => tr(c, '电脑', 'Computer'),
  'other' => tr(c, '其他', 'Other'),
  _ => key,
};
String deviceName(BuildContext c, RowData t) {
  final name = '${t.s("brand")} ${t.s("model")}'.trim();
  return name.isEmpty ? typeName(c, t.s('type')) : name;
}

String dateLabel(String iso, {bool time = false}) {
  final d = DateTime.tryParse(iso);
  return d == null
      ? ''
      : DateFormat(time ? 'yyyy-MM-dd HH:mm' : 'yyyy-MM-dd')
            .format(d.toLocal());
}

Color statusColor(BuildContext c, int status) {
  final dark = Theme.of(c).brightness == Brightness.dark;
  return Color(
    (dark
        ? [
            0xffa0baff,
            0xff92ccff,
            0xffffbd70,
            0xffd0aeff,
            0xff90b4ff,
            0xff53d7ba,
            0xff80d6a2,
            0xffc4cada,
          ]
        : [
            0xff3358b8,
            0xff0467a0,
            0xffa04a00,
            0xff7641b6,
            0xff2052cf,
            0xff007460,
            0xff24724a,
            0xff616879,
          ])[status],
  );
}

double tail(BuildContext c) =>
    math.max(20.0, MediaQuery.viewPaddingOf(c).bottom);
Widget panel(BuildContext c, List<Widget> children, {double padding = 16}) =>
    Material(
      color: Theme.of(c).colorScheme.surface,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.all(padding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
Widget heading(String title) => Padding(
  padding: const EdgeInsets.fromLTRB(2, 22, 2, 10),
  child: Text(
    title,
    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
  ),
);
Future<T?> push<T>(BuildContext c, Widget page) =>
    Navigator.of(c).push<T>(MaterialPageRoute(builder: (_) => page));
Future<bool> confirm(
  BuildContext c,
  String title,
  String message, {
  bool destructive = false,
}) async =>
    await showCupertinoDialog<bool>(
      context: c,
      builder: (d) => CupertinoAlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(d, false),
            child: Text(tr(d, '取消', 'Cancel')),
          ),
          CupertinoDialogAction(
            isDestructiveAction: destructive,
            isDefaultAction: !destructive,
            onPressed: () => Navigator.pop(d, true),
            child: Text(tr(d, '确认', 'Confirm')),
          ),
        ],
      ),
    ) ??
    false;
Future<String?> choose(
  BuildContext c,
  String title,
  Map<String, String> options, {
  String? destructive,
}) => showCupertinoModalPopup<String>(
  context: c,
  builder: (d) => CupertinoActionSheet(
    title: Text(title),
    actions: options.entries
        .map(
          (o) => CupertinoActionSheetAction(
            isDestructiveAction: o.key == destructive,
            onPressed: () => Navigator.pop(d, o.key),
            child: Text(o.value),
          ),
        )
        .toList(),
    cancelButton: CupertinoActionSheetAction(
      onPressed: () => Navigator.pop(d),
      child: Text(tr(d, '取消', 'Cancel')),
    ),
  ),
);
void toast(BuildContext c, String text) {
  ScaffoldMessenger.of(c)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
}

Future<DateTime?> pickDate(
  BuildContext c, {
  DateTime? initial,
  bool time = false,
}) {
  var value = initial ?? DateTime.now().add(const Duration(days: 1));
  return showCupertinoModalPopup<DateTime>(
    context: c,
    builder: (d) => Material(
      color: Theme.of(d).colorScheme.surface,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 300,
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(d),
                    child: Text(tr(d, '取消', 'Cancel')),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(
                      d,
                      DateTime(
                        value.year,
                        value.month,
                        value.day,
                        time ? value.hour : 23,
                        time ? value.minute : 59,
                      ),
                    ),
                    child: Text(tr(d, '完成', 'Done')),
                  ),
                ],
              ),
              Expanded(
                child: CupertinoDatePicker(
                  initialDateTime: value,
                  mode: time
                      ? CupertinoDatePickerMode.dateAndTime
                      : CupertinoDatePickerMode.date,
                  use24hFormat: true,
                  onDateTimeChanged: (x) => value = x,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<String?> prompt(
  BuildContext c,
  String title, {
  String value = '',
  bool multiline = false,
}) {
  var result = value;
  return showCupertinoDialog<String>(
    context: c,
    builder: (d) => CupertinoAlertDialog(
      title: Text(title),
      content: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Material(
          color: Colors.transparent,
          child: TextFormField(
            initialValue: value,
            autofocus: true,
            minLines: multiline ? 3 : 1,
            maxLines: multiline ? 6 : 1,
            onChanged: (s) => result = s,
          ),
        ),
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(d),
          child: Text(tr(d, '取消', 'Cancel')),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(d, result.trim()),
          child: Text(tr(d, '保存', 'Save')),
        ),
      ],
    ),
  );
}

Future<bool> deviceRequest(String method, [RowData? values]) async {
  try {
    return await channel.invokeMethod<bool>(method, values) ?? false;
  } catch (_) {
    return false;
  }
}

Future<void> syncReminder(BuildContext c, Store store, RowData t) async {
  final active =
      store.settings.flag('reminders') &&
      t.i('status') < 6 &&
      !t.flag('archived') &&
      t.s('deletedAt').isEmpty;
  final at = active ? DateTime.tryParse(t.s('reminderAt')) : null;
  final ok = await deviceRequest('remind', {
    'id': t.s('id'),
    'time': (at?.millisecondsSinceEpoch ?? 0) / 1000,
    'body': tr(c, '有一张维修工单需要跟进。', 'A repair ticket is due for follow-up.'),
  });
  if (!ok && at != null && c.mounted)
    toast(
      c,
      tr(
        c,
        '未能设置提醒，请在系统设置中允许通知。',
        'Could not set reminders. Check notification access in Settings.',
      ),
    );
}

Widget actionBar(BuildContext c, Widget action) => Material(
  color: Theme.of(c).colorScheme.surface,
  child: SafeArea(
    top: false,
    minimum: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
    child: action,
  ),
);
Widget primary(String label, VoidCallback? onTap, {IconData? icon, Key? key}) =>
    FilledButton(
      key: key,
      onPressed: onTap,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null) ...[Icon(icon), const SizedBox(width: 8)],
          Flexible(child: Text(label, textAlign: TextAlign.center)),
        ],
      ),
    );
Widget centered(Widget child) => Align(
  alignment: Alignment.topCenter,
  child: ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 750),
    child: child,
  ),
);
String displayPhone(Store store, RowData row) =>
    store.settings['mask'] == false ? row.s('phone') : masked(row.s('phone'));
Widget badge(BuildContext c, RowData row) {
  final color = statusColor(c, row.i('status'));
  return Container(
    decoration: BoxDecoration(
      color: color.withValues(alpha: .10),
      borderRadius: BorderRadius.circular(8),
    ),
    padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 9),
    child: Text(
      statusName(c, row.i('status')),
      style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.w600),
    ),
  );
}
