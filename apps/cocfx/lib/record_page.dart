part of 'history.dart';

class RecordPage extends StatelessWidget {
  const RecordPage(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: db,
      builder: (c, _) {
        final r = db.get('record', id);
        if (r == null || r['deleted'] != null) {
          return Scaffold(
            appBar: AppBar(),
            body: Center(child: Text(c.t('此记录已移除', 'Reading removed'))),
          );
        }
        final p = r['point'];
        final String unit = p['unit'];
        final w = c.words;
        final anomalies = exceptional(r);
        final color = anomalies ? c.colors.error : c.colors.primary;
        final photos = (r['photos'] as List? ?? []).cast<String>();
        final trail = <({int at, String text})>[
          for (final a in maps(r['actions']))
            (at: a['at'] as int, text: '${w.actions}\n${w.action(a)}'),
          for (final a in maps(r['rechecks']))
            (at: a['at'] as int, text: '${w.rechecks}\n${w.recheck(a, unit)}'),
          if (r['closed'] != null)
            (
              at: r['closed'] as int,
              text: '${w.completed}\n${w.date(r["closed"])}',
            ),
        ]..sort((a, b) => a.at.compareTo(b.at));
        Widget fact(String title, String? value) {
          if (value == null || value.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: c.caption),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          );
        }

        Widget section(String title, List<String> lines) => Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                subhead(title),
                for (final line in lines) ...[
                  const SizedBox(height: 12),
                  SelectableText(line, style: const TextStyle(height: 1.45)),
                ],
              ],
            ),
          ),
        );
        return Scaffold(
          appBar: AppBar(title: Text(c.t('记录详情', 'Reading details'))),
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: pageInsets(c),
                children: [
                  Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '${db.get("site", r["siteId"])?["name"] ?? ""}  ·  ${kindLabel(c, p["type"])}',
                          style: c.caption,
                        ),
                        const SizedBox(height: 6),
                        subhead(p['name']),
                        const SizedBox(height: 12),
                        Text(
                          temperature(r['value'], unit),
                          style: TextStyle(
                            fontSize: 36,
                            fontWeight: FontWeight.w700,
                            color: color,
                          ),
                        ),
                        Row(
                          children: [
                            Icon(
                              anomalies
                                  ? Icons.error_outline
                                  : r['result'] == 'log'
                                  ? Icons.assignment_outlined
                                  : Icons.check_circle_outline,
                              color: color,
                              size: 19,
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                [
                                  resultLabel(c, r['result']),
                                  if (anomalies)
                                    r['closed'] == null
                                        ? w.outstanding
                                        : w.completed,
                                  if (r['late'] == true) w.late,
                                ].join(' · '),
                                style: TextStyle(
                                  color: color,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        fact(
                          c.t('记录时的范围', 'Range at inspection'),
                          rangeText(c, p),
                        ),
                        fact(
                          c.t('计划窗口', 'Scheduled window'),
                          r['start'] == null
                              ? c.t('临时记录', 'Unscheduled')
                              : '${stamp(r["start"])} — ${stamp(r["end"])}',
                        ),
                        fact(w.measured, w.date(r['measured'])),
                        fact(c.t('录入时间', 'Entered'), w.date(r['entered'])),
                        fact(w.operatorLabel, r['operator']),
                        fact(w.note, r['note']),
                        if (r['closed'] == null && r['followUp'] != null)
                          fact(
                            c.t('复测提醒', 'Recheck reminder'),
                            stamp(r['followUp']),
                          ),
                      ],
                    ),
                  ),
                  if (anomalies && r['closed'] == null) ...[
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () => push(c, EntryPage(record: r)),
                      icon: const Icon(Icons.assignment_turned_in_outlined),
                      label: Text(c.t('处理异常', 'Resolve exception')),
                    ),
                  ],
                  if (trail.isNotEmpty)
                    section(
                      c.t('处理时间线', 'Action timeline'),
                      trail.map((e) => e.text).toList(),
                    ),
                  if (photos.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Panel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            subhead(w.photos),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final photo in photos)
                                  Semantics(
                                    button: true,
                                    label:
                                        '${w.photos} ${photos.indexOf(photo) + 1}',
                                    child: InkWell(
                                      onTap: () => push(c, _Photo(photo)),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(12),
                                        child: Image.file(
                                          db.photo(photo, thumb: true),
                                          width: 88,
                                          height: 88,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, _, _) =>
                                              const SizedBox.square(
                                                dimension: 88,
                                                child: Icon(
                                                  Icons.broken_image_outlined,
                                                ),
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
                  if (maps(r['revisions']).isNotEmpty)
                    section(
                      w.revisions,
                      maps(r['revisions']).reversed
                          .map((e) => w.revision(e, unit))
                          .toList(),
                    ),
                  const SizedBox(height: 18),
                  OutlinedButton.icon(
                    onPressed: () {
                      if (db.get('draft', 'incident:$id') != null) {
                        toast(
                          c,
                          c.t(
                            '请先完成或舍弃此记录的异常处理草稿。',
                            'Finish or discard the incident draft before correcting this reading.',
                          ),
                        );
                        return;
                      }
                      push(c, _Correction(r));
                    },
                    icon: const Icon(Icons.edit_outlined),
                    label: Text(c.t('修正记录', 'Correct reading')),
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: c.colors.error,
                    ),
                    onPressed: () async {
                      final accepted = await confirm(
                        c,
                        c.t('移至最近删除？', 'Move to Recently Deleted?'),
                        c.t(
                          '记录和附件将保留 30 天。删除后报告会排除此记录。',
                          'This reading and its attachments are kept for 30 days and excluded from reports.',
                        ),
                        action: c.t('删除', 'Delete'),
                        danger: true,
                      );
                      if (!accepted || !c.mounted) return;
                      try {
                        db.deleteRecord(id);
                        Navigator.pop(c);
                      } catch (_) {
                        toast(
                          c,
                          c.t('未能删除，请重试。', 'Could not delete. Please retry.'),
                        );
                      }
                    },
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: Text(c.t('删除记录', 'Delete reading')),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Photo extends StatelessWidget {
  const _Photo(this.name);
  final String name;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.words.photos)),
    body: Center(
      child: InteractiveViewer(
        maxScale: 6,
        child: Image.file(
          db.photo(name),
          errorBuilder: (c, _, _) => Text(c.t('无法读取照片', 'Photo unavailable')),
        ),
      ),
    ),
  );
}

class _Correction extends StatefulWidget {
  const _Correction(this.row);
  final J row;
  @override
  State<_Correction> createState() => _CorrectionState();
}

class _CorrectionState extends State<_Correction> {
  J get r => widget.row;
  String get unit => r['point']['unit'];
  late final input = TextEditingController(text: digits(r['value'], unit));
  late final person = TextEditingController(text: r['operator']);
  late final note = TextEditingController(text: r['note']);
  late final actions = [
    for (final a in maps(r['actions'])) TextEditingController(text: a['text']),
  ];
  final reason = TextEditingController();
  late DateTime measured = localTime(r['measured']);
  String? error;
  bool busy = false;
  @override
  void dispose() {
    for (final controller in [input, person, note, ...actions, reason]) {
      controller.dispose();
    }
    super.dispose();
  }

  void fail(String key) => setState(() => error = key);
  Future<void> save() async {
    if (busy) return;
    final normalized = input.text.trim().replaceAll(',', '.');
    final parsed = double.tryParse(normalized);
    if (!RegExp(r'^-?\d+(?:\.\d)?$').hasMatch(normalized) ||
        parsed == null ||
        !parsed.isFinite) {
      return fail('value');
    }
    if (reason.text.trim().isEmpty) return fail('reason');
    if (actions.any((e) => e.text.trim().isEmpty)) return fail('actions');
    final oldActions = maps(r['actions']);
    final changes = {
      'value':
          parsed == double.parse(fromC(r['value'], unit).toStringAsFixed(1))
          ? r['value']
          : toC(parsed, unit),
      'measured': measured.millisecondsSinceEpoch,
      'operator': person.text.trim(),
      'note': note.text.trim(),
      'actions': [
        for (int i = 0; i < actions.length; i++)
          {...oldActions[i], 'text': actions[i].text.trim()},
      ],
    };
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final next = revise(r, changes, reason.text, epoch);
      if ((exceptional(next) && r['value'] != next['value']) ||
          parsed.abs() > 150) {
        final accepted = await confirm(
          context,
          context.t('确认修正温度？', 'Confirm this temperature?'),
          '${temperature(next["value"], unit)} · ${resultLabel(context, next["result"])}\n${rangeText(context, r["point"])}',
        );
        if (!accepted || !mounted) return;
      }
      db.put('record', next);
      if (mounted) Navigator.pop(context);
    } on FormatException catch (e) {
      fail(e.message);
    } catch (_) {
      fail('save');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context;
    final w = c.words;
    final people = {
      for (final p in db.people)
        if (p['enabled'] != false) p['id'] as String: p['name'] as String,
    };
    final errors = {
      'value': c.t(
        '请填写数字，最多一位小数。',
        'Enter a number with up to one decimal place.',
      ),
      'reason': c.t('请填写修正原因。', 'Provide a reason.'),
      'actions': c.t('请保留处理措施的内容。', 'An action cannot be blank.'),
      'unchanged': c.t('请先修改记录内容。', 'Change at least one field.'),
      'future': c.t('测量时间不能晚于当前时间。', 'A reading cannot be in the future.'),
      'save': c.t(
        '保存失败。请检查设备空间后重试。',
        'Could not save. Check storage and retry.',
      ),
    };
    Widget field(
      TextEditingController controller,
      String label, {
      Widget? suffix,
      String? key,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextField(
        controller: controller,
        minLines: 1,
        maxLines: 5,
        onTapOutside: (_) => FocusScope.of(c).unfocus(),
        decoration: InputDecoration(
          labelText: label,
          suffixIcon: suffix,
          errorText: key != null && error == key ? errors[key] : null,
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(c.t('修正记录', 'Correct reading'))),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: pageInsets(c),
            children: [
              subhead(r['point']['name']),
              const SizedBox(height: 6),
              Text(rangeText(c, r['point']), style: c.caption),
              const SizedBox(height: 18),
              TextField(
                controller: input,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                onTapOutside: (_) => FocusScope.of(c).unfocus(),
                decoration: InputDecoration(
                  labelText: w.temperature,
                  suffixText: '°$unit',
                  errorText: error == 'value' ? errors[error] : null,
                  prefixIcon: IconButton(
                    tooltip: c.t('切换正负', 'Change sign'),
                    icon: const Icon(Icons.exposure),
                    onPressed: () {
                      input.text = input.text.startsWith('-')
                          ? input.text.substring(1)
                          : '-${input.text}';
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextButton.icon(
                onPressed: () async {
                  FocusScope.of(c).unfocus();
                  final next = await pickDay(c, measured, time: true);
                  if (next != null && mounted) setState(() => measured = next);
                },
                icon: const Icon(Icons.schedule_rounded),
                label: Text(
                  '${w.measured} · ${stamp(measured.millisecondsSinceEpoch)}',
                ),
              ),
              const SizedBox(height: 10),
              field(
                person,
                w.operatorLabel,
                suffix: people.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.person_search_outlined),
                        tooltip: w.operatorLabel,
                        onPressed: () async {
                          final id = await choose(c, w.operatorLabel, people);
                          if (id != null && mounted) person.text = people[id]!;
                        },
                      ),
              ),
              field(note, w.note),
              for (int i = 0; i < actions.length; i++)
                field(actions[i], '${w.actions} ${i + 1}', key: 'actions'),
              field(
                reason,
                c.t('修正原因（必填）', 'Reason (required)'),
                key: 'reason',
              ),
              Text(
                c.t(
                  '保留原值和原始结果。补录标记不会因修改时间而消失。',
                  'Original values and results are retained. A correction cannot erase a late entry.',
                ),
                style: c.caption,
              ),
              const SizedBox(height: 15),
              if (error != null && error != 'reason')
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    errors[error] ?? errors['save']!,
                    style: TextStyle(color: c.colors.error),
                  ),
                ),
              FilledButton(
                onPressed: busy ? null : save,
                child: Text(c.t('保存修正', 'Save correction')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
