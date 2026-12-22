import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'entry.dart';
import 'report_data.dart';
import 'report_ui.dart';
import 'reports.dart';
import 'store.dart';
import 'ui.dart';

part 'record_page.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});
  @override
  State<HistoryPage> createState() => _HistoryState();
}

class _HistoryState extends State<HistoryPage> {
  final search = TextEditingController();
  String point = '', kind = '', person = '', status = '', sort = 'new';
  String active = db.siteId;
  bool filters = false;
  DateTime from = midnight(DateTime.now(), -29), to = midnight(DateTime.now());
  List<J>? cache;
  @override
  void initState() {
    super.initState();
    db.addListener(_changed);
  }

  @override
  void dispose() {
    db.removeListener(_changed);
    search.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      cache = null;
      if (active != db.siteId) {
        active = db.siteId;
        point = kind = person = status = '';
        search.clear();
      }
    });
  }

  void clear() {
    setState(() {
      search.clear();
      point = kind = person = status = '';
      sort = 'new';
      from = midnight(DateTime.now(), -29);
      to = midnight(DateTime.now());
      cache = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context;
    final data = cache ??= db.records(from, to);
    final query = search.text.toLowerCase().trim();
    final results = data.where((row) {
      final p = row['point'];
      if (point.isNotEmpty && row['pointId'] != point ||
          kind.isNotEmpty && p['type'] != kind ||
          person.isNotEmpty && row['operator'] != person) {
        return false;
      }
      if (status.isNotEmpty) {
        final matches = switch (status) {
          'late' => row['late'] == true,
          'open' => exceptional(row) && row['closed'] == null,
          'closed' => exceptional(row) && row['closed'] != null,
          _ => row['result'] == status,
        };
        if (!matches) return false;
      }
      return query.isEmpty ||
          [
            p['name'],
            row['note'],
            row['operator'],
            ...maps(row['actions']).map((e) => e['text']),
          ].whereType<String>().any((v) => v.toLowerCase().contains(query));
    }).toList();
    final trend = results.isEmpty ? null : results.first['point'] as J;
    final trendRows = trend == null
        ? <J>[]
        : results
              .where(
                (r) =>
                    r['pointId'] == trend['id'] &&
                    r['point']['type'] == trend['type'],
              )
              .toList()
              .reversed
              .toList();
    if (sort == 'old') {
      results.sort((a, b) => (a['measured'] as int).compareTo(b['measured']));
    } else if (sort == 'hot' || sort == 'cold') {
      results.sort(
        (a, b) =>
            (a['value'] as num).compareTo(b['value']) *
            (sort == 'hot' ? -1 : 1),
      );
    }
    final orders = {
      'new': c.t('最新在前', 'Newest first'),
      'old': c.t('最早在前', 'Oldest first'),
      'hot': c.t('温度从高到低', 'Hottest first'),
      'cold': c.t('温度从低到高', 'Coldest first'),
    };
    final options = {
      for (final k in ['ok', 'high', 'low', 'log']) k: resultLabel(c, k),
      'open': c.words.outstanding,
      'closed': c.words.completed,
      'late': c.words.late,
    };
    final points = <String, String>{
      for (final r in data.reversed) r['pointId']: r['point']['name'],
      for (final p in db.points) p['id']: p['name'],
    };
    final people = <String, String>{
      for (final r in data)
        if ((r['operator'] ?? '').isNotEmpty) r['operator']: r['operator'],
      for (final p in db.people) p['name']: p['name'],
    };
    final kinds = {
      for (final k in [
        'fridge',
        'freezer',
        'hot',
        'core',
        'delivery',
        'custom',
      ])
        k: kindLabel(c, k),
    };
    final all = c.t('全部', 'All');
    Widget filter(
      String label,
      String v,
      Map<String, String> values,
      ValueChanged<String> change,
    ) {
      return InkWell(
        onTap: () async {
          final next = await choose(c, label, {'': all, ...values});
          if (next != null && mounted) setState(() => change(next));
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  v.isEmpty ? all : values[v] ?? v,
                  style: TextStyle(color: c.colors.primary),
                  textAlign: TextAlign.right,
                ),
              ),
              Icon(
                Icons.expand_more_rounded,
                color: c.colors.primary,
                size: 19,
              ),
            ],
          ),
        ),
      );
    }

    final count = [
      point,
      status,
      person,
      kind,
    ].where((s) => s.isNotEmpty).length;
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: heading(c.t('历史', 'History'))),
            TextButton.icon(
              onPressed: results.isEmpty ? null : () => exportCsv(c, results),
              icon: const Icon(Icons.ios_share_rounded, size: 19),
              label: const Text('CSV'),
            ),
          ],
        ),
        const SiteSelector(),
        const SizedBox(height: 6),
        TextField(
          controller: search,
          onChanged: (_) => setState(() {}),
          onTapOutside: (_) => FocusScope.of(c).unfocus(),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: c.t('检查点、备注或措施', 'Search logs'),
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: search.text.isEmpty
                ? null
                : IconButton(
                    tooltip: c.t('清空搜索', 'Clear search'),
                    onPressed: () => setState(search.clear),
                    icon: const Icon(Icons.cancel_outlined),
                  ),
          ),
        ),
        const SizedBox(height: 5),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(
              icon: Icon(
                filters ? Icons.keyboard_arrow_up_rounded : Icons.tune_rounded,
                size: 19,
              ),
              label: Text(
                '${c.t("筛选", "Filters")}${count == 0 ? "" : " ($count)"}',
              ),
              onPressed: () {
                FocusScope.of(c).unfocus();
                setState(() => filters = !filters);
              },
            ),
            TextButton.icon(
              icon: const Icon(Icons.swap_vert_rounded, size: 19),
              label: Text(orders[sort]!),
              onPressed: () async {
                final next = await choose(
                  c,
                  c.t('排序', 'Sort readings'),
                  orders,
                );
                if (next != null && mounted) setState(() => sort = next);
              },
            ),
          ],
        ),
        if (filters) ...[
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PeriodPicker(
                  from,
                  to,
                  (a, b) => setState(() {
                    from = a;
                    to = b;
                    cache = null;
                  }),
                ),
                const Divider(),
                filter(
                  c.t('检查点', 'Checkpoint'),
                  point,
                  points,
                  (v) => point = v,
                ),
                filter(c.t('类型', 'Type'), kind, kinds, (v) => kind = v),
                filter(
                  c.words.operatorLabel,
                  person,
                  people,
                  (v) => person = v,
                ),
                filter(c.words.resultLabel, status, options, (v) => status = v),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: clear,
                      child: Text(c.t('重置', 'Reset')),
                    ),
                    FilledButton(
                      onPressed: () => setState(() => filters = false),
                      child: Text(c.t('查看结果', 'Show results')),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        Text(
          '${dayKey(from)} — ${dayKey(to)}  ·  ${c.t("${results.length} 条", "${results.length} readings")}',
          style: c.caption,
        ),
        const SizedBox(height: 10),
        if (trend != null) ...[
          _Trend(
            trendRows,
            trend,
            onSelect: () async {
              final next = await choose(
                c,
                c.t('按检查点筛选', 'Filter by checkpoint'),
                {'': all, ...points},
              );
              if (mounted && next != null) setState(() => point = next);
            },
          ),
          const SizedBox(height: 16),
        ] else
          Panel(
            child: Column(
              children: [
                const SizedBox(height: 8),
                Icon(
                  Icons.manage_search_rounded,
                  color: c.colors.primary,
                  size: 40,
                ),
                const SizedBox(height: 12),
                subhead(c.t('没有匹配的记录', 'No matching readings')),
                const SizedBox(height: 8),
                Text(
                  c.t(
                    '可调整日期和筛选条件，或先记录一次巡检。',
                    'Adjust the dates or filters, or record a check.',
                  ),
                  style: c.caption,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: () {
                    clear();
                    setState(() => filters = true);
                  },
                  child: Text(c.t('重置筛选', 'Reset filters')),
                ),
              ],
            ),
          ),
      ],
    );
    return ListView.builder(
      padding: pageInsets(c),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: results.length + 1,
      itemBuilder: (context, i) =>
          i == 0 ? header : _ReadingRow(results[i - 1]),
    );
  }
}

class _ReadingRow extends StatelessWidget {
  const _ReadingRow(this.r);
  final J r;
  @override
  Widget build(BuildContext context) {
    final c = context;
    final p = r['point'];
    final color = exceptional(r) ? c.colors.error : c.colors.primary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Panel(
        padding: EdgeInsets.zero,
        child: MergeSemantics(
          child: InkWell(
            onTap: () => push(c, RecordPage(r['id'])),
            child: Padding(
              padding: const EdgeInsets.all(15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          p['name'],
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          temperature(r['value'], p['unit']),
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            color: color,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        color: c.colors.onSurfaceVariant,
                        size: 20,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(stamp(r['measured']), style: c.caption),
                      Text(
                        resultLabel(c, r['result']),
                        style: c.caption.copyWith(
                          color: color,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (exceptional(r))
                        Text(
                          r['closed'] == null
                              ? c.words.outstanding
                              : c.words.completed,
                          style: c.caption,
                        ),
                      if (r['late'] == true)
                        Text(c.words.late, style: c.caption),
                      if (maps(r['revisions']).isNotEmpty)
                        Icon(
                          Icons.edit_note_rounded,
                          size: 17,
                          semanticLabel: c.t('已修正', 'Revised'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Trend extends StatelessWidget {
  const _Trend(this.rows, this.point, {required this.onSelect});
  final List<J> rows;
  final J point;
  final VoidCallback onSelect;
  @override
  Widget build(BuildContext context) {
    final c = context;
    final readings = rows.map((r) => (r['value'] as num).toDouble()).toList();
    final min = readings.reduce(math.min), max = readings.reduce(math.max);
    final unit = point['unit'];
    final above = rows.where((r) => r['result'] == 'high').length;
    final below = rows.where((r) => r['result'] == 'low').length;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onSelect,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                children: [
                  Icon(
                    Icons.show_chart_rounded,
                    size: 20,
                    color: c.colors.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${point["name"]} · ${kindLabel(c, point["type"])}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.expand_more_rounded,
                    size: 19,
                    color: c.colors.primary,
                  ),
                ],
              ),
            ),
          ),
          Text(
            c.t(
              '最低 ${temperature(min, unit)}  ·  最高 ${temperature(max, unit)}',
              'Low ${temperature(min, unit)}  ·  High ${temperature(max, unit)}',
            ),
            style: c.caption,
          ),
          if (readings.length > 1) ...[
            const SizedBox(height: 12),
            Semantics(
              label: c.t('按实测时间从早到晚排列', 'Readings in chronological order'),
              child: SizedBox(
                height: 65,
                child: CustomPaint(
                  painter: _Line(readings, min, max, c.colors.primary),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                Text(stamp(rows.first['measured']), style: c.caption),
                Text(stamp(rows.last['measured']), style: c.caption),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Text(
            c.t(
              '${rows.length} 次测量  ·  偏高 $above  ·  偏低 $below',
              '${rows.length} readings  ·  $above high  ·  $below low',
            ),
            style: c.caption.copyWith(
              color: c.colors.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _Line extends CustomPainter {
  _Line(this.values, this.lo, this.hi, this.color);
  final List<double> values;
  final double lo, hi;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final line = Path();
    final step = math.max(1, (values.length / size.width).ceil());
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void add(int i) {
      final x = 3 + (size.width - 6) * i / (values.length - 1);
      final y = hi == lo
          ? size.height / 2
          : 3 + (hi - values[i]) / (hi - lo) * (size.height - 6);
      if (i == 0) {
        line.moveTo(x, y);
      } else {
        line.lineTo(x, y);
      }
    }

    // Preserve local extremes even for thousands of readings per pixel.
    for (int i = 0; i < values.length; i += step) {
      int min = i, max = i;
      for (int k = i + 1; k < math.min(i + step, values.length); k++) {
        if (values[k] > values[max]) max = k;
        if (values[k] < values[min]) min = k;
      }
      if (i == 0) add(0);
      if (min != max) add(math.min(min, max));
      add(math.max(min, max));
    }
    add(values.length - 1);
    canvas.drawPath(line, paint);
    final fill = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [color.withValues(alpha: .22), color.withValues(alpha: .02)],
      ).createShader(Offset.zero & size);
    line
      ..lineTo(size.width - 3, size.height)
      ..lineTo(3, size.height)
      ..close();
    canvas.drawPath(line, fill);
  }

  @override
  bool shouldRepaint(_Line old) => old.values != values || old.color != color;
}
