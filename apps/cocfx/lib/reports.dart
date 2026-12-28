import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import 'report_data.dart';
import 'report_ui.dart';
import 'store.dart';
import 'ui.dart';

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});
  @override
  State<ReportsPage> createState() => _ReportsState();
}

class _ReportsState extends State<ReportsPage> {
  int selected = 0;
  late DateTime from = midnight(DateTime.now()), to = from;
  bool normal = true,
      details = true,
      misses = true,
      pictures = false,
      revisions = false;
  ReportData? cache;
  void invalidate() {
    if (mounted) setState(() => cache = null);
  }

  @override
  void initState() {
    super.initState();
    db.addListener(invalidate);
  }

  @override
  void dispose() {
    db.removeListener(invalidate);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context;
    final today = midnight(DateTime.now());
    if (selected != 3 && to != today) {
      _period(selected);
    }
    final expiry = cache?.nextExpiry;
    if (expiry != null && epoch > expiry) cache = null;
    final data = cache ??= ReportData.load(from, to);
    final words = c.words;
    final total = data.records.length;
    final rows = [
      ...data.records.where((r) => normal || exceptional(r)),
      if (misses) ...data.misses,
    ];
    final period = '${dayKey(from)} — ${dayKey(to)}';
    final measures = [
      (c.t('完成率', 'Completion'), data.completion),
      (c.t('记录总数', 'Readings'), '$total'),
      (c.t('异常记录', 'Exceptions'), '${data.exceptions} · ${data.exceptionRate}'),
      (words.missed, '${data.missed}'),
      (words.onTime, '${data.done - data.late}'),
      (words.late, '${data.late}'),
      (words.skipped, '${data.unavailable}'),
    ];
    void generate(bool pdf) {
      final summary = [
        '${measures.first.$1}  ${data.completion}  (${data.done}/${data.tasks.length})    ${measures[1].$1}  $total    ${measures[2].$1}  ${measures[2].$2}',
        measures.skip(3).map((e) => '${e.$1}  ${e.$2}').join('     '),
        c.t(
          '明细 ${rows.length} 项 · 统计包含所选日期的全部数据',
          '${rows.length} detail rows · Totals cover the entire period',
        ),
      ];
      _openExport(
        c,
        rows,
        from,
        to,
        pdf: pdf,
        details: details,
        photos: pictures,
        revisions: revisions,
        summary: summary,
      );
    }

    Widget option(String title, bool value, ValueChanged<bool> update) {
      return MergeSemantics(
        child: InkWell(
          onTap: () => setState(() => update(!value)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w500,
                      fontSize: 15,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                CupertinoSwitch(
                  value: value,
                  onChanged: (v) => setState(() => update(v)),
                  activeTrackColor: const Color(0xff08795f),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final tabs = [
      c.t('今日', 'Today'),
      c.t('本周', 'Week'),
      c.t('本月', 'Month'),
      c.t('自定义', 'Custom'),
    ];
    final filters = [
      for (var i = 0; i < tabs.length; i++)
        Semantics(
          selected: i == selected,
          button: true,
          child: InkWell(
            onTap: () => setState(() => _period(i)),
            borderRadius: BorderRadius.circular(13),
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: i == selected ? c.colors.primary : null,
                borderRadius: BorderRadius.circular(13),
              ),
              child: Text(
                tabs[i],
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                  color: i == selected
                      ? c.colors.onPrimary
                      : c.colors.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
    ];
    final empty = total + data.misses.length == 0;
    return ListView(
      padding: pageInsets(c),
      children: [
        heading(c.t('报告', 'Reports')),
        const SiteSelector(),
        const SizedBox(height: 7),
        Panel(
          padding: const EdgeInsets.all(4),
          child: LayoutBuilder(
            builder: (context, box) {
              final across =
                  box.maxWidth < MediaQuery.textScalerOf(c).scale(285) ? 2 : 4;
              return Wrap(
                children: [
                  for (final item in filters)
                    SizedBox(width: box.maxWidth / across, child: item),
                ],
              );
            },
          ),
        ),
        if (selected == 3)
          PeriodPicker(
            from,
            to,
            (a, b) => setState(() {
              from = a;
              to = b;
              cache = null;
            }),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 13),
            child: Text(period, style: c.caption),
          ),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(measures.first.$1, style: c.caption),
              Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    data.completion,
                    style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w800,
                      color: c.colors.primary,
                    ),
                  ),
                  Text(
                    c.t(
                      '已完成 ${data.done} / ${data.tasks.length} 项',
                      '${data.done} of ${data.tasks.length} checks',
                    ),
                    style: c.caption,
                  ),
                ],
              ),
              const SizedBox(height: 9),
              LinearProgressIndicator(
                value: data.tasks.isEmpty ? 0 : data.done / data.tasks.length,
                color: c.colors.primary,
                backgroundColor: c.colors.primaryContainer,
                minHeight: 7,
                borderRadius: BorderRadius.circular(4),
              ),
              const SizedBox(height: 16),
              LayoutBuilder(
                builder: (context, box) {
                  final width = box.maxWidth;
                  final across = width >= MediaQuery.textScalerOf(c).scale(330)
                      ? 3
                      : width >= MediaQuery.textScalerOf(c).scale(220)
                      ? 2
                      : 1;
                  return Wrap(
                    runSpacing: 14,
                    children: [
                      for (final item in measures.skip(1))
                        SizedBox(
                          width: width / across,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item.$1, style: c.caption),
                              Text(
                                item.$2,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 14),
              Text(
                c.t(
                  '计划按开始日统计，临时记录按实测日统计。',
                  'Scheduled checks use the start date. Extra readings use the measurement date.',
                ),
                style: c.caption,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        if (empty)
          Panel(
            child: Text(
              c.t(
                '此时段暂无记录或漏检。请选择其他日期，或先在今日页记录一次巡检。',
                'No readings or missed checks in this period. Change the dates or add a reading in Today.',
              ),
            ),
          )
        else ...[
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                subhead(
                  c.t(
                    '导出明细 · ${rows.length} 项',
                    'Details · ${rows.length} rows',
                  ),
                ),
                const SizedBox(height: 4),
                option(
                  c.t('正常和未设范围的记录', 'In-range and unrated readings'),
                  normal,
                  (v) => normal = v,
                ),
                option(
                  c.t('异常措施和复测', 'Actions and rechecks'),
                  details,
                  (v) => details = v,
                ),
                option(
                  c.t('漏检与无法检查', 'Missed and unavailable checks'),
                  misses,
                  (v) => misses = v,
                ),
                option(
                  c.t('照片（CSV 仅文件名）', 'Photos (names only in CSV)'),
                  pictures,
                  (v) => pictures = v,
                ),
                option(words.revisions, revisions, (v) => revisions = v),
              ],
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: rows.isEmpty ? null : () => generate(true),
            icon: const Icon(Icons.picture_as_pdf_outlined),
            label: Text(c.t('生成 PDF', 'Create PDF')),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: rows.isEmpty ? null : () => generate(false),
            icon: const Icon(Icons.table_chart_outlined),
            label: Text(c.t('导出 CSV', 'Export CSV')),
          ),
          const SizedBox(height: 10),
          Text(
            rows.isEmpty
                ? c.t('请至少选择一类有数据的明细。', 'Include at least one row to export.')
                : words.disclaimer,
            style: c.caption,
          ),
        ],
      ],
    );
  }

  void _period(int index) {
    selected = index;
    cache = null;
    if (index == 3) return;
    to = midnight(DateTime.now());
    from = switch (index) {
      1 => midnight(to, 1 - to.weekday),
      2 => DateTime(to.year, to.month),
      _ => to,
    };
  }
}

Future<void> exportCsv(BuildContext c, List<J> records) async {
  if (records.isEmpty) {
    toast(c, c.t('没有可导出的记录。', 'No records to export.'));
    return;
  }
  final times = records.map((r) => r['measured'] as int);
  final from = localTime(times.reduce((a, b) => a < b ? a : b));
  final to = localTime(times.reduce((a, b) => a > b ? a : b));
  await _openExport(
    c,
    records,
    from,
    to,
    pdf: false,
    details: true,
    photos: false,
    revisions: true,
  );
}

Future<void> _openExport(
  BuildContext c,
  List<J> rows,
  DateTime from,
  DateTime to, {
  required bool pdf,
  required bool details,
  required bool photos,
  required bool revisions,
  List<String> summary = const [],
}) async {
  final words = c.words;
  final now = epoch;
  final String site = db.site['name'] ?? '';
  final period = '${dayKey(from)} — ${dayKey(to)}';
  final generated = words.date(now);
  final shortName = site
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
      .characters
      .take(26)
      .toString();
  final filename =
      '${shortName}_${dayKey(from)}_${dayKey(to)}_${localTime(now).toIso8601String().replaceAll(RegExp('[^0-9]'), '')}.${pdf ? 'pdf' : 'csv'}';
  await push<void>(
    c,
    _ExportPage(rows, {
      'pdf': pdf,
      'details': details,
      'photos': photos,
      'revisions': revisions,
      'count': rows.length,
      'zh': words.zh,
      'comma': words.comma,
      'title': words.title,
      'site': site,
      'period': period,
      'generated': generated,
      'filename': filename,
      'notice': words.disclaimer,
      'summary': [site, period, '${words.generated}  $generated', ...summary],
      'photoDir': '${db.root.path}/photos',
    }),
  );
}

class _ExportPage extends StatefulWidget {
  const _ExportPage(this.rows, this.options);
  final List<J> rows;
  final J options;
  @override
  State<_ExportPage> createState() => _ExportState();
}

class _ExportState extends State<_ExportPage> {
  static const channel = MethodChannel('cocfx/reports');
  late final Directory dir = Directory(
    '${db.root.parent.path}/exports/${uid()}',
  );
  late final File file = File('${dir.path}/${widget.options["filename"]}');
  bool get pdf => widget.options['pdf'];
  bool failed = false,
      ready = false,
      busy = false,
      cancelled = false,
      rendering = false;
  double progress = 0;
  Isolate? worker;
  ReceivePort? messages;
  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void dispose() {
    _stop();
    _clean();
    super.dispose();
  }

  void _stop() {
    cancelled = true;
    worker?.kill(priority: Isolate.immediate);
    messages?.close();
    if (rendering) {
      unawaited(channel.invokeMethod<void>('cancel').catchError((_) {}));
    }
    channel.setMethodCallHandler(null);
  }

  void _clean() {
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (_) {
      /* retried on launch */
    }
  }

  Future<void> _run() async {
    setState(() {
      failed = false;
      progress = 0;
    });
    try {
      await dir.create(recursive: true);
      if (cancelled) return;
      final stream = pdf ? File('${dir.path}/rows.ndjson') : file;
      final options = {
        ...widget.options,
        'stream': stream.path,
        'path': file.path,
      };
      final port = messages = ReceivePort();
      final isolate = worker = await Isolate.spawn(
        writeReport,
        (port.sendPort, options, widget.rows),
        onError: port.sendPort,
        onExit: port.sendPort,
      );
      if (cancelled) {
        isolate.kill(priority: Isolate.immediate);
        return;
      }
      var written = false;
      await for (final message in port) {
        if (message == true) {
          written = true;
          break;
        }
        if (message is! double) break;
        if (mounted) setState(() => progress = message * (pdf ? 0.28 : 1.0));
      }
      if (cancelled) return;
      if (!written) throw const FormatException();
      if (pdf) {
        rendering = true;
        channel.setMethodCallHandler((call) async {
          if (call.method == 'progress' && mounted && !cancelled) {
            setState(() => progress = .28 + .72 * (call.arguments as double));
          }
        });
        final ok = await channel.invokeMethod<bool>('render', options);
        rendering = false;
        if (cancelled) return;
        if (ok != true) throw const FormatException();
        await stream.delete();
      }
      if (!file.existsSync() || file.lengthSync() == 0) {
        throw const FormatException();
      }
      if (mounted) setState(() => ready = true);
    } catch (_) {
      if (mounted && !cancelled) setState(() => failed = true);
    } finally {
      rendering = false;
      messages?.close();
      worker = null;
      if (!ready) _clean();
    }
  }

  Future<void> _perform(String action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (action == 'save') {
        final path = await const MethodChannel('cocfx/device')
            .invokeMethod<String>('export', file.path);
        if (path != null && mounted) {
          toast(context, context.t('文件已保存。', 'File saved.'));
        }
      } else if (action == 'share') {
        final box = context.findRenderObject() as RenderBox;
        final origin =
            box.localToGlobal(Offset(box.size.width / 2, box.size.height / 2)) &
            const Size(1, 1);
        await SharePlus.instance.share(
          ShareParams(files: [XFile(file.path)], sharePositionOrigin: origin),
        );
      } else {
        final ok = await channel.invokeMethod<bool>(action, {
          'path': file.path,
          'zh': widget.options['zh'],
        });
        if (ok != true) throw const FormatException();
      }
    } catch (_) {
      if (mounted) {
        toast(
          context,
          context.t(
            '未能打开系统服务，请重试。',
            'Could not open this service. Please try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context;
    final options = widget.options;
    Widget action(
      String id,
      String label,
      IconData icon, {
      bool primary = false,
    }) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: primary
          ? FilledButton.icon(
              onPressed: busy ? null : () => _perform(id),
              icon: Icon(icon),
              label: Text(label),
            )
          : OutlinedButton.icon(
              onPressed: busy ? null : () => _perform(id),
              icon: Icon(icon),
              label: Text(label),
            ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(pdf ? 'PDF' : 'CSV')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: pageInsets(c),
            children: [
              Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                      failed
                          ? Icons.error_outline
                          : ready
                          ? Icons.check_circle_outline
                          : Icons.description_outlined,
                      size: 46,
                      color: failed ? c.colors.error : c.colors.primary,
                    ),
                    const SizedBox(height: 18),
                    subhead(
                      failed
                          ? c.t('生成失败', 'Could not create report')
                          : ready
                          ? c.t('文件已生成', 'File ready')
                          : c.t('正在生成', 'Creating report'),
                    ),
                    const SizedBox(height: 10),
                    Text(options['filename']),
                    const SizedBox(height: 8),
                    Text(
                      c.t(
                        '明细 ${widget.rows.length} 项',
                        '${widget.rows.length} detail rows',
                      ),
                      style: c.caption,
                    ),
                    if (failed)
                      Text(
                        c.t(
                          '请检查可用空间和照片，或关闭照片选项后重试。',
                          'Check available storage and attachments, or retry without photos.',
                        ),
                      ),
                    if (!ready && !failed) ...[
                      const SizedBox(height: 18),
                      LinearProgressIndicator(
                        value: progress == 0 ? null : progress,
                      ),
                      Text('${(progress * 100).round()}%'),
                    ],
                    if (ready) ...[
                      const SizedBox(height: 12),
                      Text(options['notice'], style: c.caption),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (!ready)
                OutlinedButton(
                  onPressed: failed ? _run : () => Navigator.pop(context),
                  child: Text(
                    failed ? c.t('重试', 'Retry') : c.t('取消', 'Cancel'),
                  ),
                )
              else ...[
                action(
                  'preview',
                  c.t('预览', 'Preview'),
                  Icons.visibility_outlined,
                  primary: true,
                ),
                action(
                  'save',
                  c.t('存储到文件', 'Save to Files'),
                  Icons.folder_outlined,
                ),
                action('share', c.t('系统分享', 'Share'), Icons.ios_share),
                if (pdf)
                  action('print', c.t('打印', 'Print'), Icons.print_outlined),
                const SizedBox(height: 12),
                Text(
                  c.t(
                    '此文件为临时文件。退出前请保存需要留存的副本。',
                    'This file is temporary. Save a copy before leaving.',
                  ),
                  style: c.caption,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
