part of 'settings.dart';

const _types = ['fridge', 'freezer', 'hot', 'core', 'delivery', 'custom'];
J _freshRule({bool fullDay = false}) {
  final today = midnight(DateTime.now());
  return {
    'id': uid(),
    'days': [1, 2, 3, 4, 5, 6, 7],
    'start': fullDay ? 0 : 540,
    'end': fullDay ? 1439 : 600,
    'from': today.millisecondsSinceEpoch,
    'fromDay': dayKey(today),
    'toDay': null,
    'offset': null,
    'to': null,
    'enabled': true,
  };
}

// Persist calendar bounds independently of the time zone in which they were
// picked. Preserve the original instants for older backups and readers.
J _datedRule(J rule) => {
  ...rule,
  'fromDay': dayKey(ruleDate(rule, 'from')),
  'toDay': rule['to'] == null ? null : dayKey(ruleDate(rule, 'to')),
};

String _time(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, "0")}:${(minutes % 60).toString().padLeft(2, "0")}';
String _weekday(BuildContext c, int day) => c.s(
  '周${"一二三四五六日"[day - 1]}',
  const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][day - 1],
);

String _scheduleText(BuildContext c, J rule) {
  final days = List<int>.from(rule['days'])..sort();
  final repeated = days.length == 7
      ? c.s('每天', 'Daily')
      : days.map((d) => _weekday(c, d)).join(' ');
  final tomorrow = rule['end'] < rule['start'] ? c.s(' 次日', ' +1d') : '';
  final interval = rule['start'] == 0 && rule['end'] == 1439
      ? c.s('全天', 'All day')
      : '${_time(rule["start"])}–${_time(rule["end"])}$tomorrow';
  return '${rule["enabled"] == true ? "" : c.s("已停用 · ", "Paused · ")}$repeated  $interval';
}

// Keep the precise Celsius value when changing units without editing a limit.
class _Limit {
  _Limit(num? value, String unit) : raw = value?.toDouble() {
    display(unit);
  }
  final text = TextEditingController();
  double? raw;
  String? error;
  bool dirty = false;
  void display(String unit) {
    text.text = raw == null
        ? ''
        : fromC(raw!, unit)
              .toStringAsFixed(2)
              .replaceFirst(RegExp(r'\.?0+$'), '')
              .replaceAll('.', db.settings['decimal'] ?? '.');
    dirty = false;
  }

  void read(BuildContext c, String unit) {
    error = null;
    if (!dirty) return;
    final input = text.text.trim().replaceAll(',', '.');
    if (input.isEmpty) {
      raw = null;
      return;
    }
    final value = double.tryParse(input);
    if (value == null ||
        !RegExp(r'^[+-]?(?:\d+\.?\d*|\.\d+)$').hasMatch(input) ||
        !toC(value, unit).isFinite) {
      error = c.s('请输入有效温度', 'Enter a temperature');
      return;
    }
    raw = toC(value, unit);
  }
}

// At most one week of candidate weekdays is needed, even for long schedules.
bool _anyDay(DateTime start, DateTime? end, Set<int> weekdays) {
  if (weekdays.isEmpty) return false;
  if (end == null) return true;
  for (var i = 0; i < 7; i++) {
    final day = midnight(start, i);
    if (day.isAfter(end)) return false;
    if (weekdays.contains(day.weekday)) return true;
  }
  return false;
}

class PointPage extends StatefulWidget {
  const PointPage({super.key, this.point, this.first = false});
  final J? point;
  final bool first;
  @override
  State<PointPage> createState() => _PointPageState();
}

class _PointPageState extends State<PointPage> {
  late final bool first = widget.first || db.siteId.isEmpty;
  late final J original = widget.point ?? {};
  late final bool creating = widget.point == null;
  late final String id = original['id'] ?? uid();
  late String siteId = original['siteId'] ?? (first ? uid() : db.siteId);
  late String type = original['type'] ?? 'fridge';
  late String unit = original['unit'] ?? db.settings['unit'] ?? 'C';
  late final low = _Limit(original['low'], unit),
      high = _Limit(original['high'], unit);
  late String photo = original['photo'] ?? 'optional';
  late String? operatorId = original['personId'];
  late bool enabled = original['enabled'] ?? true;
  late final List<J> rules = creating
      ? [_freshRule(fullDay: true)]
      : List<J>.from(original['rules']).map(_datedRule).toList();
  final site = TextEditingController();
  final name = TextEditingController();
  late final location = TextEditingController(text: original['location']);
  late final memo = TextEditingController(text: original['note']);
  final basics = GlobalKey();
  final limits = GlobalKey();
  final schedules = GlobalKey();
  String? siteError, nameError, ruleError;
  bool ready = false, more = false, busy = false;
  List<J> get _people => db.allPeople
      .where((p) => p['siteId'] == siteId && p['enabled'] == true)
      .toList();
  String _templateName(BuildContext c, String type) {
    if (type == 'custom') return '';
    final base = kindLabel(c, type);
    final used = db.allPoints
        .where((p) => p['siteId'] == siteId)
        .map((p) => p['name'])
        .toSet();
    var i = 1;
    while (used.contains('$base $i')) {
      i++;
    }
    return '$base $i';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ready) return;
    ready = true;
    site.text = context.s('我的门店', 'My store');
    name.text = original['name'] ?? _templateName(context, type);
    more = !creating;
  }

  @override
  void dispose() {
    for (final field in [site, name, location, memo, low.text, high.text]) {
      field.dispose();
    }
    super.dispose();
  }

  void _focus(GlobalKey key) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = key.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 240),
          alignment: .25,
        );
      }
    });
  }

  bool _readLimits() {
    low.read(context, unit);
    high.read(context, unit);
    if (low.error == null &&
        high.error == null &&
        low.raw != null &&
        high.raw != null &&
        low.raw! > high.raw!) {
      high.error = context.s('上限不能低于下限', 'Must be at least the minimum');
    }
    return low.error == null && high.error == null;
  }

  Future<void> _save() async {
    if (busy) return;
    final c = context;
    FocusScope.of(c).unfocus();
    final siteName = site.text.trim(), pointName = name.text.trim();
    final limitsValid = _readLimits();
    setState(() {
      siteError = first && siteName.isEmpty
          ? c.s('请填写场所名称', 'Enter a site name')
          : null;
      nameError = pointName.isEmpty
          ? c.s('请填写检查点名称', 'Enter a checkpoint name')
          : null;
      if (db.allPoints.any(
        (p) =>
            p['siteId'] == siteId &&
            p['id'] != id &&
            p['name'].toString().toLowerCase() == pointName.toLowerCase(),
      )) {
        nameError = c.s(
          '该场所已有同名检查点，请换个名称',
          'This site already has a checkpoint by that name.',
        );
      }
      ruleError = _duplicates()
          ? c.s(
              '同日有重复的时间窗口，请调整计划。',
              'Two schedules have the same window on the same day. Update one of them.',
            )
          : null;
    });
    if (siteError != null || nameError != null) {
      _focus(basics);
      return;
    }
    if (!limitsValid) {
      _focus(limits);
      return;
    }
    if (ruleError != null) {
      _focus(schedules);
      return;
    }
    final point = <String, dynamic>{
      ...original,
      'id': id,
      'siteId': siteId,
      'type': type,
      'name': pointName,
      'unit': unit,
      'low': low.raw,
      'high': high.raw,
      'enabled': enabled,
      'rules': rules,
      'location': location.text.trim(),
      'note': memo.text.trim(),
      'personId': _people.any((p) => p['id'] == operatorId) ? operatorId : null,
      'photo': photo,
    };
    final notify =
        enabled &&
        rules.any(
          (r) =>
              r['enabled'] == true &&
              r['offset'] != null &&
              (original['enabled'] != true ||
                  !(original['rules'] as List).any(
                    (old) =>
                        old['id'] == r['id'] &&
                        old['offset'] != null &&
                        old['enabled'] == true,
                  )),
        );
    setState(() => busy = true);
    try {
      if (first) {
        db.setup({
          'id': siteId,
          'name': siteName,
          'address': '',
          'note': '',
          'enabled': true,
        }, point);
      } else {
        db.put('point', point);
        if (siteId != db.siteId) db.configure({'siteId': siteId});
      }
    } catch (_) {
      setState(() => busy = false);
      _failed(c);
      return;
    }
    if (notify && db.settings['reminders'] != false && c.mounted) {
      await _allowReminders(c);
    }
    if (c.mounted) Navigator.pop(c);
  }

  bool _duplicates() {
    for (var i = 0; i < rules.length; i++) {
      final a = rules[i];
      if (a['enabled'] == false) continue;
      for (final b in rules.skip(i + 1)) {
        if (b['enabled'] == false ||
            a['start'] != b['start'] ||
            a['end'] != b['end']) {
          continue;
        }
        final firstA = ruleDate(a, 'from'), firstB = ruleDate(b, 'from');
        final lastA = a['to'] == null ? null : ruleDate(a, 'to');
        final lastB = b['to'] == null ? null : ruleDate(b, 'to');
        final start = firstA.isAfter(firstB) ? firstA : firstB;
        final end = lastA == null || lastB != null && lastA.isAfter(lastB)
            ? lastB
            : lastA;
        final shared = Set<int>.from(a['days'])
            .intersection(Set<int>.from(b['days']));
        if (_anyDay(start, end, shared)) return true;
      }
    }
    return false;
  }

  Future<void> _editRule([int? index]) async {
    FocusScope.of(context).unfocus();
    final updated = await push<J>(
      context,
      _RuleEditor(index == null ? null : rules[index]),
    );
    if (!mounted || updated == null) return;
    setState(() {
      ruleError = null;
      if (index == null) {
        rules.add(updated);
      } else if (updated.isEmpty) {
        rules.removeAt(index);
      } else {
        rules[index] = updated;
      }
    });
  }

  Widget _limit(BuildContext c, _Limit limit, String label) {
    void edited(String input) {
      limit.dirty = true;
      if (high.error != null || low.error != null) {
        setState(() {
          high.error = low.error = null;
        });
      }
    }

    return TextField(
      controller: limit.text,
      keyboardType: const TextInputType.numberWithOptions(
        decimal: true,
        signed: true,
      ),
      onTapOutside: (_) => FocusScope.of(c).unfocus(),
      onChanged: edited,
      decoration: InputDecoration(
        labelText: '$label °$unit',
        errorText: limit.error,
        errorMaxLines: 5,
        suffixIcon: IconButton(
          tooltip: c.s('切换正负号', 'Change sign'),
          icon: const Icon(Icons.exposure_rounded, size: 19),
          onPressed: () {
            final v = limit.text.text;
            final next = v.startsWith('-')
                ? v.substring(1)
                : '-${v.replaceFirst(RegExp(r"^\+"), "")}';
            limit.text.value = TextEditingValue(
              text: next,
              selection: TextSelection.collapsed(offset: next.length),
            );
            edited(next);
          },
        ),
      ),
    );
  }

  Widget _range(BuildContext c) {
    final left = _limit(c, low, c.s('下限', 'Min'));
    final right = _limit(c, high, c.s('上限', 'Max'));
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            children: [
              for (final choice in ['C', 'F'])
                ChoiceChip(
                  label: Text('°$choice'),
                  selected: unit == choice,
                  onSelected: (_) {
                    if (unit == choice) return;
                    setState(() {
                      if (!_readLimits()) return;
                      unit = choice;
                      low.display(unit);
                      high.display(unit);
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (c, size) =>
                size.maxWidth < 300 || MediaQuery.textScalerOf(c).scale(16) > 19
                ? Column(children: [left, const SizedBox(height: 12), right])
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: left),
                      const SizedBox(width: 12),
                      Expanded(child: right),
                    ],
                  ),
          ),
          const SizedBox(height: 10),
          _caption(
            c,
            c.s(
              '按门店要求设置，可只填一侧。都留空时仅记录温度。',
              'Set either or both limits for your site. Leave both blank to record without a range check.',
            ),
          ),
        ],
      ),
    );
  }

  Widget _details(BuildContext c) {
    final people = {
      '': c.s('不指定', 'Unassigned'),
      for (final p in _people) p['id'] as String: p['name'] as String,
    };
    final policies = {
      'optional': c.s('可选', 'Optional'),
      'required': c.s('必填', 'Required'),
      'never': c.s('不使用', 'Off'),
    };
    return _group([
      _tile(
        c,
        c.s('其他选项', 'More options'),
        () => setState(() => more = !more),
        note: more
            ? null
            : c.s('位置、操作人员、照片、备注', 'Location, operator, photos and notes'),
        trailing: Icon(
          more ? Icons.expand_less_rounded : Icons.expand_more_rounded,
        ),
      ),
      if (more) ...[
        Padding(
          padding: const EdgeInsets.all(16),
          child: _field(
            c,
            c.s('位置（可选）', 'Location (optional)'),
            location,
            lines: 2,
          ),
        ),
        _tile(
          c,
          c.s('默认操作人员', 'Default operator'),
          people.length == 1
              ? null
              : () async {
                  final picked = await choose(
                    c,
                    c.s('默认操作人员', 'Default operator'),
                    people,
                  );
                  if (mounted && picked != null) {
                    setState(() => operatorId = picked.isEmpty ? null : picked);
                  }
                },
          note: people.length == 1
              ? c.s('可在设置中添加操作人员', 'Add operators in Settings')
              : people[operatorId] ?? people[''],
        ),
        _tile(c, c.s('现场照片', 'Photos'), () async {
          final picked = await choose(c, c.s('现场照片', 'Photos'), policies);
          if (mounted && picked != null) setState(() => photo = picked);
        }, note: policies[photo]),
        Padding(
          padding: const EdgeInsets.all(16),
          child: _field(c, c.s('备注（可选）', 'Note (optional)'), memo, lines: 4),
        ),
      ],
    ]);
  }

  @override
  Widget build(BuildContext c) {
    final sites = {
      for (final s in db.sites)
        if (s['enabled'] == true) s['id'] as String: s['name'] as String,
    };
    final save = first
        ? c.s('保存并开始巡检', 'Save and start')
        : c.s('保存检查点', 'Save checkpoint');
    final title = first
        ? c.s('首次设置', 'Set up')
        : creating
        ? c.s('添加检查点', 'Add checkpoint')
        : c.s('编辑检查点', 'Edit checkpoint');
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(title),
          actions: [
            TextButton(
              onPressed: busy ? null : _save,
              child: Text(c.s('保存', 'Save')),
            ),
          ],
        ),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: pageInsets(c),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  KeyedSubtree(
                    key: basics,
                    child: _group([
                      if (first)
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: _field(
                            c,
                            c.s('场所名称', 'Site name'),
                            site,
                            error: siteError,
                            changed: (_) {
                              if (siteError != null) {
                                setState(() => siteError = null);
                              }
                            },
                          ),
                        )
                      else
                        _tile(
                          c,
                          sites[siteId] ?? '',
                          creating && sites.length > 1
                              ? () async {
                                  final picked = await choose(
                                    c,
                                    c.s('所属场所', 'Site'),
                                    sites,
                                  );
                                  if (mounted &&
                                      picked != null &&
                                      picked != siteId) {
                                    setState(() {
                                      final auto =
                                          name.text == _templateName(c, type);
                                      siteId = picked;
                                      operatorId = null;
                                      if (auto) {
                                        name.text = _templateName(c, type);
                                      }
                                    });
                                  }
                                }
                              : null,
                          icon: Icons.storefront_outlined,
                        ),
                      _tile(
                        c,
                        kindLabel(c, type),
                        () async {
                          final picked = await choose(
                            c,
                            c.s('检查类型', 'Checkpoint type'),
                            {for (final t in _types) t: kindLabel(c, t)},
                          );
                          if (mounted && picked != null && picked != type) {
                            setState(() {
                              final auto =
                                  creating &&
                                  (name.text.isEmpty ||
                                      name.text == _templateName(c, type));
                              type = picked;
                              if (auto) name.text = _templateName(c, type);
                            });
                          }
                        },
                        icon: kindIcon(type),
                        note: creating
                            ? c.s('点按更换检查模板', 'Tap to change template')
                            : null,
                      ),
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: _field(
                          c,
                          c.s('检查点名称', 'Checkpoint name'),
                          name,
                          error: nameError,
                          lines: 2,
                          changed: (_) {
                            if (nameError != null) {
                              setState(() => nameError = null);
                            }
                          },
                        ),
                      ),
                    ]),
                  ),
                  KeyedSubtree(
                    key: limits,
                    child: _header(
                      c,
                      c.s('温度范围（可选）', 'Temperature range (optional)'),
                    ),
                  ),
                  _range(c),
                  KeyedSubtree(
                    key: schedules,
                    child: _header(c, c.s('巡检计划', 'Schedules')),
                  ),
                  _group([
                    for (var i = 0; i < rules.length; i++)
                      _tile(
                        c,
                        _scheduleText(c, rules[i]),
                        () => _editRule(i),
                        icon: Icons.schedule_rounded,
                        note: rules[i]['offset'] == null
                            ? c.s('无提醒', 'No reminder')
                            : _offsetText(c, rules[i]['offset']),
                      ),
                    _tile(
                      c,
                      c.s('添加计划', 'Add schedule'),
                      () => _editRule(),
                      icon: Icons.add_rounded,
                    ),
                    if (rules.isNotEmpty && creating)
                      _tile(c, c.s('暂不设置计划', 'Skip scheduling'), () async {
                        if (rules.length == 1 &&
                                rules.single['start'] == 0 &&
                                rules.single['end'] == 1439 &&
                                rules.single['offset'] == null ||
                            await confirm(
                              c,
                              c.s('移除这些计划？', 'Remove schedules?'),
                              c.s(
                                '仍可手动记录温度。',
                                'You can still log readings manually.',
                              ),
                            )) {
                          if (mounted) {
                            setState(() {
                              rules.clear();
                              ruleError = null;
                            });
                          }
                        }
                      }),
                  ]),
                  if (ruleError != null) ...[
                    const SizedBox(height: 8),
                    _caption(c, ruleError!, error: true),
                  ],
                  if (!creating) ...[
                    const SizedBox(height: 10),
                    _caption(
                      c,
                      c.s(
                        '修改范围和时间只影响尚未开始的计划。已开始的任务和历史记录保留原始设置。',
                        'Limit and time changes apply to future windows. Existing checks keep their original settings.',
                      ),
                    ),
                    const SizedBox(height: 16),
                    _group([
                      _toggle(
                        c,
                        c.s('启用检查点', 'Active checkpoint'),
                        enabled,
                        (v) => setState(() => enabled = v),
                        note: c.s(
                          '停用将取消未结束的待检任务，历史记录仍保留。',
                          'Deactivation cancels open tasks and keeps past records.',
                        ),
                      ),
                    ]),
                  ],
                  const SizedBox(height: 16),
                  _details(c),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: busy ? null : _save,
                    child: Text(save, textAlign: TextAlign.center),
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

String _offsetText(BuildContext c, int? offset) => switch (offset) {
  null => c.s('不提醒', 'Off'),
  0 => c.s('开始时提醒', 'At start'),
  _ => c.s('提前 $offset 分钟', '$offset min before'),
};

class _RuleEditor extends StatefulWidget {
  const _RuleEditor(this.current);
  final J? current;
  @override
  State<_RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<_RuleEditor> {
  late final J rule = {...widget.current ?? _freshRule()};
  late final Set<int> days = Set<int>.from(rule['days']);

  Future<void> _picker(String field, {bool time = false}) async {
    final c = context;
    final minutes = time ? rule[field] as int : 0;
    final initial = time
        ? DateTime(2024, 1, 1, minutes ~/ 60, minutes % 60)
        : ruleDate(rule, rule[field] == null ? 'from' : field);
    var selected = initial;
    final value = await showCupertinoModalPopup<DateTime>(
      context: c,
      builder: (ctx) => Material(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: Text(ctx.s('取消', 'Cancel')),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, selected),
                      child: Text(ctx.s('完成', 'Done')),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SizedBox(
                  height: 230,
                  child: CupertinoDatePicker(
                    initialDateTime: initial,
                    mode: time
                        ? CupertinoDatePickerMode.time
                        : CupertinoDatePickerMode.date,
                    use24hFormat: true,
                    minimumDate: time
                        ? null
                        : field == 'to'
                        ? ruleDate(rule, 'from')
                        : midnight(initial).isBefore(midnight(DateTime.now()))
                        ? midnight(initial)
                        : midnight(DateTime.now()),
                    onDateTimeChanged: (v) => selected = v,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted && value != null) {
      setState(() {
        if (time) {
          rule[field] = value.hour * 60 + value.minute;
          return;
        }
        rule[field] = midnight(value).millisecondsSinceEpoch;
        rule['${field}Day'] = dayKey(value);
        if (field == 'from' &&
            rule['to'] != null &&
            ruleDate(rule, 'to').isBefore(ruleDate(rule, 'from'))) {
          rule['to'] = rule['from'];
          rule['toDay'] = rule['fromDay'];
        }
      });
    }
  }

  @override
  Widget build(BuildContext c) {
    final creating = widget.current == null;
    final crosses = rule['end'] < rule['start'];
    final today = DateTime.now().weekday;
    final reminderTitle = c.s('提醒时间', 'Reminder');
    final start = ruleDate(rule, 'from');
    final until = rule['to'] == null ? null : ruleDate(rule, 'to');
    final canSave =
        rule['enabled'] == false && days.isNotEmpty ||
        _anyDay(start, until, days);
    void keep() {
      rule['days'] = days.toList()..sort();
      Navigator.pop(c, rule);
    }

    Widget repeat(String label, List<int> values) => ChoiceChip(
      label: Text(label),
      selected: values.length == days.length && days.containsAll(values),
      onSelected: (_) => setState(() {
        days
          ..clear()
          ..addAll(values);
      }),
    );
    return _page(
      c,
      creating ? c.s('添加计划', 'Add schedule') : c.s('编辑计划', 'Edit schedule'),
      [
        _group([
          _toggle(
            c,
            c.s('启用计划', 'Active schedule'),
            rule['enabled'],
            (v) => setState(() => rule['enabled'] = v),
          ),
          _tile(
            c,
            c.s('开始时间', 'Window opens'),
            () => _picker('start', time: true),
            note: _time(rule['start']),
            icon: Icons.schedule_outlined,
          ),
          _tile(
            c,
            c.s('结束时间', 'Window closes'),
            () => _picker('end', time: true),
            note:
                '${_time(rule["end"])}${crosses ? c.s(" · 次日", " · Next day") : ""}',
            icon: Icons.history_toggle_off_rounded,
          ),
        ]),
        _header(c, c.s('重复日期', 'Repeat')),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                children: [
                  repeat(c.s('每天', 'Daily'), [1, 2, 3, 4, 5, 6, 7]),
                  repeat(c.s('每周一次', 'Weekly'), [
                    days.length == 1 ? days.single : today,
                  ]),
                  repeat(c.s('工作日', 'Weekdays'), [1, 2, 3, 4, 5]),
                ],
              ),
              const SizedBox(height: 10),
              _caption(
                c,
                c.s('也可选择每周的任意几天。', 'Or choose any days of the week.'),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: [
                  for (var d = 1; d <= 7; d++)
                    FilterChip(
                      showCheckmark: false,
                      label: Text(_weekday(c, d)),
                      selected: days.contains(d),
                      selectedColor: c.palette.primary,
                      labelStyle: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: days.contains(d)
                            ? c.palette.onPrimary
                            : c.palette.onSurface,
                      ),
                      onSelected: (v) => setState(() {
                        if (v) {
                          days.add(d);
                        } else {
                          days.remove(d);
                        }
                      }),
                    ),
                ],
              ),
              if (days.isEmpty)
                _caption(
                  c,
                  c.s('请至少选择一天', 'Select at least one day'),
                  error: true,
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _group([
          _tile(
            c,
            c.s('生效日期', 'Start date'),
            () => _picker('from'),
            note: dayKey(start),
          ),
          _tile(
            c,
            c.s('截止日期', 'End date'),
            () => _picker('to'),
            note: until == null ? c.s('长期有效', 'No end date') : dayKey(until),
            trailing: until == null
                ? null
                : IconButton(
                    tooltip: c.s('移除截止日期', 'Remove end date'),
                    onPressed: () => setState(() {
                      rule['to'] = null;
                      rule['toDay'] = null;
                    }),
                    icon: const Icon(Icons.clear_rounded),
                  ),
          ),
        ]),
        if (!canSave && days.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _caption(
              c,
              c.s(
                '日期范围内没有符合重复条件的日期，请更改日期或星期。',
                'No selected weekdays occur in this date range. Adjust the dates or weekdays.',
              ),
              error: true,
            ),
          ),
        _header(c, c.s('本地通知', 'Local notification')),
        _group([
          _tile(
            c,
            reminderTitle,
            () async {
              final result = await choose<int>(c, reminderTitle, {
                -1: _offsetText(c, null),
                for (final n in [0, 5, 10, 15, 30, 60]) n: _offsetText(c, n),
              });
              if (mounted && result != null) {
                setState(() => rule['offset'] = result == -1 ? null : result);
              }
            },
            note: _offsetText(c, rule['offset']),
            icon: Icons.notifications_none_rounded,
          ),
        ]),
        const SizedBox(height: 10),
        _caption(
          c,
          db.settings['reminders'] == false
              ? c.s(
                  '所有提醒已暂停。可在设置中开启本地提醒。',
                  'All reminders are paused. Enable local reminders in Settings.',
                )
              : c.s(
                  '保存检查点后生效。系统提醒数量有限，优先安排最近的任务。请定期打开应用更新提醒。',
                  'Changes apply when you save the checkpoint. The number of queued reminders is limited, so the nearest checks take priority. Open the app regularly to refresh reminders.',
                ),
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: canSave ? keep : null,
          child: Text(c.s('完成', 'Done')),
        ),
        if (!creating)
          TextButton.icon(
            onPressed: () async {
              final remove = await confirm(
                c,
                c.s('移除计划？', 'Remove schedule?'),
                c.s(
                  '保存检查点后，未结束的待检任务将被取消。历史记录仍保留。',
                  'Saving the checkpoint will cancel open tasks for this schedule. History will be kept.',
                ),
                action: c.s('移除', 'Remove'),
                danger: true,
              );
              if (remove && c.mounted) Navigator.pop(c, <String, dynamic>{});
            },
            icon: const Icon(Icons.remove_circle_outline_rounded),
            label: Text(c.s('移除计划', 'Remove schedule')),
            style: TextButton.styleFrom(foregroundColor: c.palette.error),
          ),
      ],
      actions: [
        TextButton(
          onPressed: canSave ? keep : null,
          child: Text(c.s('完成', 'Done')),
        ),
      ],
    );
  }
}
