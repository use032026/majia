import 'package:flutter/cupertino.dart'
    show CupertinoDatePicker, CupertinoDatePickerMode, showCupertinoModalPopup;
import 'package:flutter/material.dart';

import 'report_data.dart';
import 'store.dart';
import 'ui.dart';

extension ReportStyle on BuildContext {
  String t(String cn, String en) => tr(this, cn, en);
  ColorScheme get colors => Theme.of(this).colorScheme;
  ReportText get words => ReportText(
    Localizations.localeOf(this).languageCode == 'zh',
    comma: db.settings['decimal'] == ',',
  );
  TextStyle get caption =>
      TextStyle(fontSize: 13, color: colors.onSurfaceVariant, height: 1.45);
}

Widget heading(String title) => Semantics(
  header: true,
  child: Text(
    title,
    style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800),
  ),
);
Widget subhead(String title) => Semantics(
  header: true,
  child: Text(
    title,
    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
  ),
);

class SiteSelector extends StatelessWidget {
  const SiteSelector({super.key});
  @override
  Widget build(BuildContext context) {
    final items = <String, String>{
      for (final s in db.sites)
        if (s['enabled'] != false) s['id']: s['name'],
    };
    final name =
        db.site['name'] ?? context.t('请先在设置中添加场所', 'Add a site in Settings');
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: items.length <= 1
          ? null
          : () async {
              final id = await choose(
                context,
                context.t('选择场所', 'Select site'),
                items,
              );
              if (id == null || !context.mounted) return;
              try {
                db.configure({'siteId': id});
              } catch (_) {
                toast(
                  context,
                  context.t(
                    '无法切换场所，请重试。',
                    'Could not change sites. Please retry.',
                  ),
                );
              }
            },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            Icon(
              Icons.storefront_outlined,
              size: 18,
              color: context.colors.primary,
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                name,
                style: TextStyle(
                  color: context.colors.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (items.length > 1) const Icon(Icons.expand_more_rounded),
          ],
        ),
      ),
    );
  }
}

Future<DateTime?> pickDay(
  BuildContext c,
  DateTime initial, {
  DateTime? minimum,
  DateTime? maximum,
  bool time = false,
}) {
  DateTime selected = initial;
  return showCupertinoModalPopup<DateTime>(
    context: c,
    builder: (context) => Material(
      color: context.colors.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(context.t('取消', 'Cancel')),
                    ),
                  ),
                  Flexible(
                    child: TextButton(
                      onPressed: () => Navigator.pop(context, selected),
                      child: Text(context.t('完成', 'Done')),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 215,
              child: CupertinoDatePicker(
                mode: time
                    ? CupertinoDatePickerMode.dateAndTime
                    : CupertinoDatePickerMode.date,
                use24hFormat: true,
                initialDateTime: initial,
                minimumDate: minimum,
                maximumDate: maximum ?? DateTime.now(),
                onDateTimeChanged: (value) => selected = value,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class PeriodPicker extends StatelessWidget {
  const PeriodPicker(this.from, this.to, this.onChange, {super.key});
  final DateTime from, to;
  final void Function(DateTime, DateTime) onChange;
  @override
  Widget build(BuildContext context) {
    Widget field(String title, DateTime value, bool first) {
      return InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () async {
          final date = await pickDay(context, value);
          if (date == null || !context.mounted) return;
          onChange(
            first || date.isBefore(from) ? date : from,
            !first || date.isAfter(to) ? date : to,
          );
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: context.caption),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    dayKey(value),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: context.colors.primary,
                    ),
                  ),
                  Icon(
                    Icons.expand_more_rounded,
                    size: 18,
                    color: context.colors.primary,
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final children = [
      field(context.t('开始日期', 'Start'), from, true),
      field(context.t('结束日期', 'End'), to, false),
    ];
    return LayoutBuilder(
      builder: (c, size) =>
          size.maxWidth < MediaQuery.textScalerOf(c).scale(250)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            )
          : Row(
              children: [
                Expanded(child: children.first),
                Expanded(child: children.last),
              ],
            ),
    );
  }
}
