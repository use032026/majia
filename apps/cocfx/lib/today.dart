import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'entry.dart';
import 'history.dart';
import 'settings.dart';
import 'store.dart';
import 'ui.dart';

Future<bool> quickLog(BuildContext c) async {
  final points = db.points.where((p) => p['enabled'] != false).toList();
  if (points.isEmpty) {
    await push(c, PointPage(first: db.siteId.isEmpty));
    return false;
  }
  final recent = db.settings['lastPoint'];
  final p = points.where((e) => e['id'] == recent).firstOrNull ?? points.first;
  return await push<bool>(c, EntryPage(point: p)) ?? false;
}

class TodayPage extends StatefulWidget {
  const TodayPage({super.key});
  @override
  State<TodayPage> createState() => _TodayState();
}

class _TodayState extends State<TodayPage> {
  int offset = 0;
  String filter = 'all';
  final scroll = ScrollController();
  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  String t(String zh, String en) => tr(context, zh, en);
  ColorScheme get colors => Theme.of(context).colorScheme;
  void _day(int n) => setState(() {
    offset = n;
    filter = 'all';
  });
  Future<void> _site() async {
    final id = await choose<String>(context, t('当前场所', 'Current site'), {
      for (final s in db.sites)
        if (s['enabled'] != false) s['id']: s['name'],
    });
    if (id != null && mounted) {
      db.configure({'siteId': id});
      _day(0);
    }
  }

  Future<void> _open(J task, J? r, String status) async {
    if (r != null) {
      if (status == 'open') {
        await push(context, EntryPage(record: r));
      } else {
        await push(context, RecordPage(r['id']));
      }
      return;
    }
    if (status == 'upcoming') {
      toast(
        context,
        t(
          '巡检窗口尚未开始。可点下方 + 单独记录。',
          'This window hasn’t opened. Use + to log a separate reading.',
        ),
      );
      return;
    }
    if (status == 'unavailable') {
      if (await confirm(
        context,
        t('无法检查', 'Unavailable'),
        task['unavailable'],
        action: t('重新打开', 'Reopen'),
      )) {
        db.put(
          'task',
          {...task}
            ..remove('unavailable')
            ..remove('unavailableAt'),
        );
      }
      return;
    }
    if (status == 'missed') {
      final way = await choose(context, t('处理漏检', 'Missed check'), {
        'log': t('补录实测温度', 'Add a late reading'),
        'skip': t('标记无法检查', 'Mark unavailable'),
      });
      if (!mounted || way == null) return;
      if (way == 'skip') {
        final reason = await showCupertinoDialog<String>(
          context: context,
          builder: (_) => const _Reason(),
        );
        if (reason != null) {
          db.put('task', {
            ...task,
            'unavailable': reason,
            'unavailableAt': epoch,
          });
        }
        return;
      }
    }
    if (!mounted) return;
    final saved = await push<bool>(context, EntryPage(task: task));
    if (saved == true && mounted) {
      _day(0);
      if (scroll.hasClients) {
        scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
      }
    }
  }

  @override
  Widget build(BuildContext c) {
    final day = midnight(DateTime.now(), offset);
    final now = epoch;
    final site = db.site;
    final today = offset == 0;
    final tasks = db.tasks(day, day);
    final open = today ? db.pending() : <J>[];
    final items = <({J task, J? record, String state})>[];
    final scheduled = {for (final task in tasks) task['id']};
    for (final r in open) {
      if (!scheduled.contains(r['taskId'])) {
        items.add((
          task: <String, dynamic>{'point': r['point']},
          record: r,
          state: 'open',
        ));
      }
    }
    if (today) {
      final prev = midnight(day, -1);
      for (final task in db.tasks(prev, prev)) {
        if (task['end'] >= now &&
            task['unavailable'] == null &&
            db.forTask(task['id']) == null) {
          items.add((task: task, record: null, state: 'due'));
        }
      }
    }
    int done = 0;
    for (final task in tasks) {
      final r = db.forTask(task['id']);
      if (r != null) done++;
      items.add((task: task, record: r, state: taskState(task, r, now)));
    }
    for (final r in db.records(day, day)) {
      if (r['taskId'] == null &&
          (!today || !abnormal(r) || r['closed'] != null)) {
        items.add((
          task: <String, dynamic>{'point': r['point']},
          record: r,
          state: taskState({}, r, now),
        ));
      }
    }
    int rank(String state) => switch (state) {
      'open' => 0,
      'due' => 1,
      'missed' => 2,
      'upcoming' => 3,
      _ => 4,
    };
    items.sort((a, b) {
      final delta = rank(a.state) - rank(b.state);
      if (delta != 0) return delta;
      return (a.task['start'] ?? a.record!['measured'] as int).compareTo(
        b.task['start'] ?? b.record!['measured'],
      );
    });
    bool matches(String state, String group) => switch (group) {
      'all' => true,
      'done' => ['done', 'late', 'closed'].contains(state),
      _ => state == group,
    };
    final shown = items.where((e) => matches(e.state, filter)).toList();
    final rate = tasks.isEmpty ? 0.0 : done / tasks.length;
    final metrics = {
      'due': t('待检查', 'Due'),
      'done': t('已完成', 'Done'),
      'open': t('待处理', 'Open'),
      'missed': t('已漏检', 'Missed'),
    };
    final points = db.points.where((p) => p['enabled'] == true).toList();
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                today ? t('今日巡检', 'Today') : t('巡检日程', 'Rounds'),
                style: const TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.8,
                ),
              ),
            ),
            if (site.isNotEmpty)
              Flexible(
                child: TextButton(
                  onPressed: _site,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.storefront_outlined, size: 18),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          site['name'],
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const Icon(Icons.keyboard_arrow_down, size: 18),
                    ],
                  ),
                ),
              ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: () => _day(0),
                child: Text(
                  DateFormat(
                    t('M月d日  EEEE', 'EEE, MMM d, y'),
                    t('zh', 'en'),
                  ).format(day),
                  style: TextStyle(
                    fontSize: 16,
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
            if (!today)
              TextButton(
                onPressed: () => _day(0),
                child: Text(t('今天', 'Today')),
              ),
            IconButton(
              tooltip: t('前一天', 'Previous day'),
              onPressed: () => _day(offset - 1),
              icon: const Icon(CupertinoIcons.chevron_left, size: 19),
            ),
            IconButton(
              tooltip: t('后一天', 'Next day'),
              onPressed: () => _day(offset + 1),
              icon: const Icon(CupertinoIcons.chevron_right, size: 19),
            ),
          ],
        ),
        if (items.isNotEmpty) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              gradient: const LinearGradient(
                colors: [Color(0xff08664f), Color(0xff06483e)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: DefaultTextStyle(
              style: const TextStyle(color: Colors.white, fontSize: 15),
              child: Column(
                children: [
                  Row(
                    children: [
                      SizedBox.square(
                        dimension: 72,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Positioned.fill(
                              child: CircularProgressIndicator(
                                value: rate,
                                backgroundColor: Colors.white24,
                                color: const Color(0xffceff89),
                                strokeWidth: 7,
                                strokeCap: StrokeCap.round,
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(7),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  tasks.isEmpty
                                      ? '—'
                                      : '${(rate * 100).round()}%',
                                  style: const TextStyle(
                                    fontSize: 19,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 22),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t('计划完成率', 'Schedule progress'),
                              style: const TextStyle(
                                color: Color(0xffc9e7dc),
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              t(
                                '$done / ${tasks.length} 项已记录',
                                '$done of ${tasks.length} logged',
                              ),
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  const Divider(color: Colors.white24),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final e in metrics.entries)
                        Expanded(
                          child: Semantics(
                            button: true,
                            selected: filter == e.key,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => setState(
                                () => filter = filter == e.key ? 'all' : e.key,
                              ),
                              child: Container(
                                margin: const EdgeInsets.only(top: 6),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: filter == e.key
                                      ? Colors.white12
                                      : null,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Column(
                                  children: [
                                    Text(
                                      '${items.where((v) => matches(v.state, e.key)).length}',
                                      style: const TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      e.value,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: Color(0xffe2efe9),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    metrics[filter] ?? t('巡检列表', 'Check log'),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (filter != 'all')
                  TextButton(
                    onPressed: () => setState(() => filter = 'all'),
                    child: Text(t('全部', 'Show all')),
                  )
                else
                  TextButton.icon(
                    onPressed: () => push(c, const PointPage()),
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(t('检查点', 'Checkpoint')),
                  ),
              ],
            ),
          ),
        ] else ...[
          const SizedBox(height: 54),
          Center(
            child: CircleAvatar(
              radius: 42,
              backgroundColor: colors.primaryContainer,
              child: Icon(
                points.isEmpty
                    ? CupertinoIcons.thermometer
                    : CupertinoIcons.calendar_today,
                size: 40,
                color: colors.primary,
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            points.isEmpty
                ? t('建立第一个检查点', 'Set up a checkpoint')
                : t('这一天没有巡检计划', 'No rounds scheduled'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 22),
          ),
          const SizedBox(height: 10),
          Text(
            points.isEmpty
                ? t(
                    '从一台冷柜开始，设置自己的温度范围。',
                    'Start with one fridge and set your own range.',
                  )
                : t(
                    '为检查点安排巡检，或点下方 + 直接记录。',
                    'Schedule a checkpoint or use + to log a reading.',
                  ),
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 16),
          ),
          const SizedBox(height: 26),
          Center(
            child: FilledButton.icon(
              onPressed: () async {
                J? point;
                if (points.isNotEmpty) {
                  final id = await choose<String>(
                    c,
                    t('选择检查点', 'Choose checkpoint'),
                    {for (final p in points) p['id']: p['name']},
                  );
                  if (id == null || !c.mounted) return;
                  point = db.get('point', id);
                }
                if (c.mounted) {
                  await push(
                    c,
                    PointPage(point: point, first: db.siteId.isEmpty),
                  );
                }
              },
              icon: const Icon(Icons.add),
              label: Text(
                points.isEmpty
                    ? t('建立检查点', 'Add checkpoint')
                    : t('设置计划', 'Edit schedule'),
              ),
            ),
          ),
        ],
        if (shown.isEmpty && items.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              t('没有符合条件的项目', 'No matching checks'),
              textAlign: TextAlign.center,
            ),
          ),
      ],
    );
    return ListView.builder(
      key: ValueKey('${db.siteId}:$offset:$filter'),
      controller: scroll,
      padding: pageInsets(c),
      itemCount: shown.length + 1,
      itemBuilder: (_, i) {
        if (i == 0) return header;
        final e = shown[i - 1];
        return _row(e.task, e.record, e.state);
      },
    );
  }

  Widget _row(J task, J? r, String status) {
    final J p = r?['point'] ?? task['point'];
    final (label, icon) = switch (status) {
      'open' => (
        t('异常待处理', 'Needs action'),
        CupertinoIcons.exclamationmark_triangle_fill,
      ),
      'closed' => (
        t('异常已处理', 'Resolved'),
        CupertinoIcons.checkmark_shield_fill,
      ),
      'due' => (t('待检查', 'Due'), CupertinoIcons.clock),
      'missed' => (
        t('已漏检', 'Missed'),
        CupertinoIcons.exclamationmark_circle_fill,
      ),
      'late' => (t('已补录', 'Late entry'), CupertinoIcons.clock_fill),
      'upcoming' => (t('即将开始', 'Upcoming'), CupertinoIcons.calendar),
      'unavailable' => (t('无法检查', 'Unavailable'), CupertinoIcons.minus_circle),
      _ => (t('已完成', 'Done'), CupertinoIcons.checkmark_circle_fill),
    };
    final color = switch (status) {
      'open' || 'missed' => colors.error,
      'upcoming' || 'unavailable' => colors.onSurfaceVariant,
      _ => colors.primary,
    };
    final start = r?['start'] ?? task['start'];
    final end = r?['end'] ?? task['end'];
    final time = start == null
        ? stamp(r!['measured'])
        : '${clockText(start)} – ${clockText(end)}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Panel(
        padding: EdgeInsets.zero,
        child: InkWell(
          onTap: () => _open(task, r, status),
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .09),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(kindIcon(p['type']), color: color, size: 24),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p['name'],
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '$time  ·  ${rangeText(context, p)}',
                        style: TextStyle(
                          fontSize: 13,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Icon(icon, size: 15, color: color),
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 14,
                              color: color,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (r != null)
                            Text(
                              temperature(r['value'], p['unit']),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  CupertinoIcons.chevron_right,
                  size: 17,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Reason extends StatefulWidget {
  const _Reason();
  @override
  State<_Reason> createState() => _ReasonState();
}

class _ReasonState extends State<_Reason> {
  String text = '';
  @override
  Widget build(BuildContext c) => CupertinoAlertDialog(
    title: Text(tr(c, '无法检查的原因', 'Reason for skipping')),
    content: Padding(
      padding: const EdgeInsets.only(top: 12),
      child: CupertinoTextField(
        autofocus: true,
        maxLines: 3,
        onChanged: (s) => setState(() => text = s.trim()),
      ),
    ),
    actions: [
      CupertinoDialogAction(
        onPressed: () => Navigator.pop(c),
        child: Text(tr(c, '取消', 'Cancel')),
      ),
      CupertinoDialogAction(
        onPressed: text.isEmpty ? null : () => Navigator.pop(c, text),
        child: Text(tr(c, '保存', 'Save')),
      ),
    ],
  );
}
