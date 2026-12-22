import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'store.dart';

bool exceptional(J row) => row['result'] == 'low' || row['result'] == 'high';

List<J> maps(dynamic value) => (value as List? ?? const []).cast<J>();

/// The schedule determines a task's reporting date, even for a measurement
/// taken after midnight. Unscheduled readings use their measurement date.
class ReportData {
  ReportData(this.records, this.tasks, this.now) {
    final filled = {
      for (final r in records)
        if (r['taskId'] != null) r['taskId'],
    };
    for (final t in tasks) {
      if (filled.contains(t['id'])) {
        done++;
      } else if (t['unavailable'] != null || t['end'] < now) {
        misses.add(t);
      } else if (nextExpiry == null || t['end'] < nextExpiry) {
        nextExpiry = t['end'];
      }
    }
  }

  factory ReportData.load(DateTime from, DateTime to) {
    final tasks = db.tasks(from, to);
    final readings = db.records(from, to);
    final measured = {
      for (final r in readings)
        if (r['taskId'] != null) r['taskId']: r,
    };
    final records = readings.where((r) => r['taskId'] == null).toList();
    for (final t in tasks) {
      final record = measured[t['id']] ?? db.forTask(t['id']);
      if (record != null) records.add(record);
    }
    records.sort((a, b) => (a['measured'] as int).compareTo(b['measured']));
    return ReportData(records, tasks, DateTime.now().millisecondsSinceEpoch);
  }

  final List<J> records, tasks;
  final int now;
  final List<J> misses = [];
  int done = 0;
  int? nextExpiry;
  int get unavailable => misses.where((t) => t['unavailable'] != null).length;
  int get missed => misses.length - unavailable;
  int get late =>
      records.where((r) => r['taskId'] != null && r['late'] == true).length;
  int get exceptions => records.where(exceptional).length;
  String get completion => percentage(done, tasks.length);
  String get exceptionRate => percentage(exceptions, records.length);
  static String percentage(int n, int d) => d == 0
      ? '—'
      : '${(100 * n / d).toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '')}%';
}

class ReportText {
  const ReportText(this.zh, {this.comma = false});
  final bool zh, comma;
  String t(String cn, String en) => zh ? cn : en;
  String get title => t('温度巡检记录', 'Temperature log');
  String get generated => t('生成时间', 'Generated');
  String get disclaimer => t(
    '仅为巡检记录，不提供食品安全结论，也不构成认证或合规证明。',
    'For record keeping only. No food safety determination, certification or proof of compliance.',
  );
  String get onTime => t('按时完成', 'On time');
  String get late => t('已补录', 'Late entry');
  String get skipped => t('无法检查', 'Unavailable');
  String get missed => t('未处理漏检', 'Missed');
  String get temperature => t('温度', 'Temperature');
  String get operatorLabel => t('操作人员', 'Operator');
  String get measured => t('实际测量', 'Measured');
  String get note => t('备注', 'Notes');
  String get actions => t('处理措施', 'Actions');
  String get rechecks => t('复测', 'Rechecks');
  String get completed => t('已处理', 'Resolved');
  String get outstanding => t('待处理', 'Open');
  String get revisions => t('修正历史', 'Revisions');
  String get resultLabel => t('结果', 'Result');
  String get unit => t('单位', 'Unit');
  String get photos => t('照片', 'Photos');
  String result(String label) => switch (label) {
    'high' => t('高于上限', 'Above range'),
    'low' => t('低于下限', 'Below range'),
    'ok' => t('正常', 'In range'),
    _ => t('已记录', 'Recorded'),
  };
  String kind(String label) => switch (label) {
    'fridge' => t('冷藏', 'Chilled'),
    'freezer' => t('冷冻', 'Frozen'),
    'hot' => t('保温', 'Hot holding'),
    'delivery' => t('收货', 'Receiving'),
    'core' => t('食品中心', 'Food core'),
    _ => t('自定义', 'Custom'),
  };
  String field(String key) => switch (key) {
    'value' => temperature,
    'measured' => measured,
    'note' => note,
    'actions' => actions,
    'operator' => operatorLabel,
    'result' => resultLabel,
    'late' => t('补录', 'Late entry'),
    'closed' => completed,
    'followUp' => t('复测提醒', 'Follow-up'),
    _ => key,
  };
  String date(int? ms) {
    if (ms == null) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final offset = dt.timeZoneOffset.inMinutes;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.toIso8601String().substring(0, 19).replaceFirst('T', ' ')} ${offset >= 0 ? '+' : '-'}${two(offset.abs() ~/ 60)}:${two(offset.abs() % 60)}';
  }

  String threshold(num? n, String u) =>
      n == null ? '' : limitDigits(n, u).replaceAll('.', comma ? ',' : '.');
  String number(num? n, String u) {
    if (n == null) return '';
    final s = fromC(n, u).toStringAsFixed(1);
    return comma ? s.replaceAll('.', ',') : s;
  }

  String revisedValue(String key, dynamic v, String u) {
    if (v == null) return '—';
    if (key == 'value') return '${number(v, u)} °$u';
    if (key == 'measured' || key == 'closed' || key == 'followUp') {
      return date(v);
    }
    if (key == 'result') return result(v);
    if (key == 'late') return v ? late : onTime;
    if (key == 'actions' && v is List) return maps(v).map(action).join('\n');
    return v.toString().isEmpty ? '—' : v.toString();
  }

  String revision(J v, String u) {
    final k = v['field'];
    return '${date(v["at"])} · ${field(k)}  ${revisedValue(k, v["old"], u)} → ${revisedValue(k, v["new"], u)}\n${t("原因", "Reason")}  ${v["reason"]}';
  }

  String action(J a) => [
    date(a['at']),
    a['operator'],
    a['text'],
  ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');
  String recheck(J a, String u) => [
    date(a['at']),
    a['operator'],
    '${number(a["value"], u)} °$u',
    if (a['result'] != null) result(a['result']),
    a['note'],
  ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');

  List<String> get headers => [
    t('场所', 'Site'),
    t('日期范围', 'Period'),
    generated,
    t('检查点', 'Checkpoint'),
    t('类型', 'Type'),
    t('计划开始', 'Start'),
    t('计划结束', 'End'),
    measured,
    t('录入时间', 'Entered'),
    t('计划状态', 'Schedule'),
    temperature,
    unit,
    t('下限', 'Minimum'),
    t('上限', 'Maximum'),
    resultLabel,
    operatorLabel,
    note,
    t('异常状态', 'Incident'),
    actions,
    rechecks,
    t('复测提醒', 'Follow-up'),
    t('处理完成', 'Closed'),
    t('无法检查原因', 'Unavailable reason'),
    t('标记时间', 'Marked'),
    revisions,
    photos,
    t('记录标识', 'Row ID'),
    t('说明', 'Notice'),
  ];
  List<String> cells(J item, J options) {
    final p = item['point'];
    final String u = p['unit'];
    final measure = item['value'] != null;
    final details = options['details'] == true;
    final schedule = measure
        ? (item['taskId'] == null
              ? t('临时记录', 'Unscheduled')
              : item['late'] == true
              ? late
              : onTime)
        : item['unavailable'] == null
        ? missed
        : skipped;
    return [
      options['site'],
      options['period'],
      options['generated'],
      p['name'],
      kind(p['type']),
      date(item['start']),
      date(item['end']),
      date(item['measured']),
      date(item['entered']),
      schedule,
      number(item['value'], u),
      '°$u',
      threshold(p['low'], u),
      threshold(p['high'], u),
      measure ? result(item['result']) : '',
      item['operator'] ?? '',
      item['note'] ?? '',
      exceptional(item)
          ? (item['closed'] == null ? outstanding : completed)
          : '',
      if (details) ...[
        maps(item['actions']).map(action).join('\n'),
        maps(item['rechecks']).map((r) => recheck(r, u)).join('\n'),
        date(item['followUp']),
        date(item['closed']),
      ] else ...[
        '',
        '',
        '',
        '',
      ],
      item['unavailable'] ?? '',
      date(item['unavailableAt']),
      options['revisions'] == true
          ? maps(item['revisions'])
                .where(
                  (r) =>
                      details ||
                      !const {
                        'actions',
                        'followUp',
                        'closed',
                      }.contains(r['field']),
                )
                .map((r) => revision(r, u))
                .join('\n')
          : '',
      options['photos'] == true
          ? (item['photos'] as List? ?? const []).join('\n')
          : '',
      item['id'],
      disclaimer,
    ];
  }
}

/// Quotes are not a defence against spreadsheet formula evaluation. Keep
/// genuine signed numbers numeric and neutralize user-entered formula prefixes.
String csvLine(List<String> fields) {
  return fields
      .map((v) {
        final formula =
            RegExp(r'^[\s\uFEFF]*[=+@\-]').hasMatch(v) &&
            !RegExp(r'^-?\d+(?:[.,]\d+)?$').hasMatch(v);
        return '"${formula ? "'" : ""}${v.replaceAll('"', '""')}"';
      })
      .join(',');
}

/// Runs in a worker. Native PDF rendering consumes the temporary line stream
/// incrementally, so the platform channel never transfers full-size photos.
Future<void> writeReport((SendPort, J, List<J>) input) async {
  final (port, options, rows) = input;
  final loc = ReportText(options['zh'], comma: options['comma']);
  final pdf = options['pdf'] == true;
  final labels = loc.headers;
  final file = File(options['stream']);
  final sink = file.openWrite();
  try {
    if (!pdf) sink.write('\ufeff${csvLine(labels)}\r\n');
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final values = loc.cells(row, options);
      if (pdf) {
        final line = <String>[
          for (final j in [
            5,
            6,
            7,
            8,
            9,
            12,
            13,
            14,
            15,
            16,
            17,
            18,
            19,
            20,
            21,
            22,
            23,
            24,
          ])
            if (values[j].isNotEmpty)
              '${labels[j]}    ${values[j]}${j == 12 || j == 13 ? " ${values[11]}" : ""}',
        ];
        sink.writeln(
          jsonEncode({
            'title':
                '${i + 1}    ${values[3]} · ${values[4]}    ${values[10].isEmpty ? values[9] : "${values[10]} ${values[11]}"}',
            'lines': line,
            'photos': options['photos'] == true ? row['photos'] ?? [] : [],
          }),
        );
      } else {
        sink.write('${csvLine(values)}\r\n');
      }
      if (i % 100 == 0) {
        await sink.flush();
        port.send((i + 1) / rows.length);
      }
    }
    await sink.flush();
  } finally {
    await sink.close();
  }
  port.send(true);
}

/// Corrections never overwrite the reading's original limits, operator trail,
/// entry timestamp, linked rechecks, or an existing late-entry flag.
J revise(J record, J changes, String reason, int at) {
  if (reason.trim().isEmpty) throw const FormatException('reason');
  final next = {...record};
  for (final key in ['operator', 'note', 'measured', 'value', 'actions']) {
    if (changes.containsKey(key)) next[key] = changes[key];
  }
  if (next['measured'] > at) throw const FormatException('future');
  if (next['actions'] is List &&
      maps(next['actions']).any((a) => (a['text'] as String).trim().isEmpty)) {
    throw const FormatException('actions');
  }
  next['result'] = result((next['value'] as num).toDouble(), next['point']);
  if (record['taskId'] != null &&
      (next['measured'] < record['start'] ||
          next['measured'] > record['end'])) {
    next['late'] = true;
  }
  if (next['result'] != record['result']) {
    next.remove('closed');
    next.remove('followUp');
  }
  final revisions = [...maps(record['revisions'])];
  for (final key in [
    'value',
    'result',
    'measured',
    'late',
    'operator',
    'note',
    'actions',
    'closed',
    'followUp',
  ]) {
    if (next[key] == record[key] ||
        jsonEncode(next[key]) == jsonEncode(record[key])) {
      continue;
    }
    revisions.add({
      'at': at,
      'field': key,
      'old': record[key],
      'new': next[key],
      'reason': reason.trim(),
    });
  }
  if (revisions.length == maps(record['revisions']).length) {
    throw const FormatException('unchanged');
  }
  return {...next, 'updated': at, 'revisions': revisions};
}
