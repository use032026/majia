import 'dart:io';
import 'dart:isolate';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'services.dart';
import 'store.dart';
import 'ui.dart';

class EntryPage extends StatefulWidget {
  const EntryPage({super.key, this.task, this.point, this.record});
  final J? task, point, record;
  @override
  State<EntryPage> createState() => _EntryState();
}

class _EntryState extends State<EntryPage> {
  late J point;
  late String input, operatorName;
  late List<String> photos;
  final note = TextEditingController(),
      action = TextEditingController(),
      recheck = TextEditingController();
  final selected = <String>{};
  int? measured, followUp;
  String? error;
  bool confirming = false, details = false, busy = false, restored = false;
  bool get incident => widget.record != null;
  bool get standalone => !incident && widget.task == null;
  int? start, end;
  bool get missed => end != null && epoch > end!;
  String get draftId => incident
      ? 'incident:${widget.record!["id"]}'
      : standalone
      ? 'quick:${point["id"]}'
      : 'task:${widget.task!["id"]}';
  String t(String zh, String en) => tr(context, zh, en);
  String get unit => point['unit'];
  double? get value {
    if (incident) return (widget.record!['value'] as num).toDouble();
    final n = double.tryParse(input);
    if (n == null || !toC(n, unit).isFinite) return null;
    return toC(n, unit);
  }

  String get outcome => value == null ? '' : result(value!, point);
  bool get outside => outcome == 'high' || outcome == 'low';
  ColorScheme get colors => Theme.of(context).colorScheme;
  List<String> get operators => [
    for (final op in db.people)
      if (op['enabled'] == true) op['name'],
  ];
  @override
  void initState() {
    super.initState();
    _load(widget.point ?? widget.task?['point'] ?? widget.record!['point']);
  }

  void _load(J p) {
    point = p;
    final J? d = db.get('draft', draftId);
    restored = d != null;
    start = d?['start'] ?? widget.task?['start'];
    end = d?['end'] ?? widget.task?['end'];
    if (!incident && d?['point'] != null) point = d!['point'];
    final current = db.get('point', p['id']);
    point = {...point, if (current != null) 'photo': current['photo']};
    final last = db.settings['lastOperator'];
    final defaultName = db.people
        .where((op) => op['id'] == p['personId'] && op['enabled'] == true)
        .firstOrNull?['name'];
    operatorName =
        d?['operator'] ?? defaultName ?? (operators.contains(last) ? last : '');
    measured = d?['measured'];
    input = d?['input'] ?? '';
    note.text = d?['note'] ?? '';
    action.text = d?['action'] ?? '';
    recheck.text = d?['recheck'] ?? '';
    selected
      ..clear()
      ..addAll(List<String>.from(d?['selected'] ?? []));
    photos = List<String>.from(d?['photos'] ?? []);
    followUp = d == null ? (widget.record?['followUp']) : d['followUp'];
    confirming = incident || (d?['confirmed'] == true && outside);
    details =
        note.text.isNotEmpty ||
        photos.isNotEmpty ||
        point['photo'] == 'required';
    error = null;
  }

  @override
  void dispose() {
    note.dispose();
    action.dispose();
    recheck.dispose();
    super.dispose();
  }

  void _change(VoidCallback update) {
    setState(() {
      error = null;
      update();
      try {
        db.put('draft', {
          'id': draftId,
          'pointId': point['id'],
          if (!incident) 'point': point,
          if (widget.task != null) ...{'start': start, 'end': end},
          'siteId': point['siteId'],
          'input': input,
          'measured': measured,
          'operator': operatorName,
          'photos': photos,
          'note': note.text,
          'action': action.text,
          'recheck': recheck.text,
          'selected': selected.toList(),
          'confirmed': confirming,
          'followUp': followUp,
        });
      } catch (_) {
        error = t('草稿未保存，请检查存储空间。', 'Draft not saved. Check available space.');
      }
    });
  }

  Future<void> _discard() async {
    if (!await confirm(
          context,
          t('放弃草稿？', 'Discard draft?'),
          t(
            '未提交的内容和新照片将被移除。',
            'Unsaved changes and new photos will be removed.',
          ),
          action: t('放弃', 'Discard'),
          danger: true,
        ) ||
        !mounted) {
      return;
    }
    db.remove('draft', draftId);
    db.cleanPhotos();
    Navigator.pop(context);
  }

  Future<void> _choosePoint() async {
    final id = await choose<String>(context, t('检查点', 'Checkpoint'), {
      for (final p in db.points)
        if (p['enabled'] == true) p['id']: p['name'],
    });
    if (id != null && mounted) setState(() => _load(db.get('point', id)!));
  }

  Future<void> _operator() async {
    final name = await choose<String>(context, t('操作人员', 'Operator'), {
      '': t('不指定', 'Unassigned'),
      for (final name in operators) name: name,
    });
    if (name != null && mounted) _change(() => operatorName = name);
  }

  Future<void> _time({bool reminder = false}) async {
    final now = DateTime.now();
    final initial = reminder
        ? now.add(const Duration(minutes: 15))
        : measured != null
        ? localTime(measured!)
        : missed
        ? localTime(end!)
        : now;
    DateTime chosen = initial;
    final value = await showCupertinoModalPopup<DateTime>(
      context: context,
      builder: (c) => Material(
        color: colors.surface,
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 310,
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: Text(t('取消', 'Cancel')),
                    ),
                    Flexible(
                      child: Text(
                        reminder
                            ? t('复测提醒', 'Recheck at')
                            : t('实测时间', 'Measured at'),
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(c, chosen),
                      child: Text(t('完成', 'Done')),
                    ),
                  ],
                ),
                Expanded(
                  child: CupertinoDatePicker(
                    initialDateTime: initial,
                    minimumDate: reminder ? now : null,
                    maximumDate: reminder ? null : now,
                    use24hFormat: true,
                    onDateTimeChanged: (d) => chosen = d,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (value != null && mounted) {
      _change(() {
        if (reminder) {
          followUp = value.millisecondsSinceEpoch;
        } else {
          measured = value.millisecondsSinceEpoch;
        }
      });
    }
  }

  Future<void> _photo() async {
    final src = await choose(context, t('添加现场照片', 'Add evidence'), {
      ImageSource.camera: t('拍照', 'Camera'),
      ImageSource.gallery: t('从相册选择', 'Photo library'),
    });
    if (src == null || !mounted) return;
    setState(() => busy = true);
    XFile? file;
    final name = '${uid()}.jpg';
    try {
      file = await ImagePicker().pickImage(
        source: src,
        requestFullMetadata: false,
      );
      if (file == null) return;
      final path = file.path,
          full = db.photo(name).path,
          thumb = db.photo(name, thumb: true).path;
      await processPhoto(path, full, thumb);
      if (mounted) _change(() => photos.add(name));
    } catch (_) {
      if (mounted) {
        setState(
          () => error = t(
            '无法添加照片，请检查权限、图片格式或改用相册。',
            'Check photo access, try another image or choose from your library.',
          ),
        );
      }
    } finally {
      if (file != null) await discardPickerCopy(file.path);
      if (mounted) setState(() => busy = false);
    }
  }

  void _fail(String zh, String en) => setState(() => error = t(zh, en));
  Future<void> _save({bool close = false}) async {
    if (busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (value == null) {
      _fail('请输入实测温度', 'Enter a reading');
      return;
    }
    if (!incident && !confirming && (value! < -100 || value! > 300)) {
      if (!await confirm(
            context,
            t('请核对数值', 'Check this reading'),
            temperature(value!, unit),
          ) ||
          !mounted) {
        return;
      }
    }
    if (outside && !confirming) {
      _change(() => confirming = true);
      return;
    }
    if (missed && measured == null) {
      _fail('补录请先确认实际测量时间', 'Choose the actual measurement time first');
      return;
    }
    if (!incident && point['photo'] == 'required' && photos.isEmpty) {
      setState(() => details = true);
      _fail(
        '请添加照片，或在检查点设置中更改照片要求。',
        'Add a photo or change the checkpoint’s photo policy.',
      );
      return;
    }
    final now = epoch;
    final r = widget.record;
    final actions = List<J>.from(r?['actions'] ?? []);
    final tests = List<J>.from(r?['rechecks'] ?? []);
    if (confirming) {
      for (final text in [
        ...selected,
        action.text.trim(),
      ].where((s) => s.isNotEmpty)) {
        actions.add({'at': now, 'text': text, 'operator': operatorName});
      }
      if (close && actions.isEmpty) {
        _fail(
          '请先选择处理措施或填写原因。',
          'Choose an action or give a reason before closing.',
        );
        return;
      }
      final str = recheck.text.trim().replaceAll(',', '.');
      if (str.isNotEmpty) {
        final v = double.tryParse(str);
        if (v == null ||
            !toC(v, unit).isFinite ||
            !RegExp(r'^[-+]?\d+(\.\d)?$').hasMatch(str)) {
          _fail('请输入有效的复测值，最多一位小数。', 'Enter a recheck with up to one decimal.');
          return;
        }
        final converted = toC(v, unit);
        tests.add({
          'at': now,
          'value': converted,
          'result': result(converted, point),
          'operator': operatorName,
          'note': note.text.trim(),
        });
      }
    }
    final task = widget.task;
    final data = <String, dynamic>{
      if (r == null) ...{
        'id': uid(),
        'siteId': point['siteId'],
        'pointId': point['id'],
        'point': point,
        'taskId': task?['id'],
        'start': start,
        'end': end,
        'measured': measured ?? now,
        'entered': now,
        'late':
            missed || task != null && measured != null && measured! < start!,
        'value': value,
        'result': outcome,
        'operator': operatorName,
        'revisions': <J>[],
      } else
        ...r,
      'note': [
        if (r != null && r['note'] != '') r['note'],
        if (note.text.trim().isNotEmpty) note.text.trim(),
      ].join('\n'),
      'photos': [...?r?['photos'], ...photos],
      'actions': actions,
      'rechecks': tests,
      'closed': close ? now : null,
      'followUp': close || !outside ? null : followUp,
      'updated': now,
    };
    setState(() => busy = true);
    try {
      db.commit(data, draftId);
    } catch (_) {
      setState(() => busy = false);
      _fail(
        '未能保存，请检查可用空间后重试。',
        'Couldn’t save. Check available space and retry.',
      );
      return;
    }
    bool granted = true;
    if (data['followUp'] != null && data['followUp'] != r?['followUp']) {
      granted = await scheduleReminders(request: true);
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final message = granted
        ? t('已保存记录', 'Reading saved')
        : t(
            '记录已保存，提醒未启用。请检查通知权限。',
            'Saved without reminder. Check notification access.',
          );
    final undo = t('撤销', 'Undo');
    Navigator.pop(context, true);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        action: incident
            ? null
            : SnackBarAction(
                label: undo,
                onPressed: () {
                  final latest = db.get('record', data['id']);
                  if (latest != null &&
                      latest['updated'] == now &&
                      latest['deleted'] == null) {
                    db.deleteRecord(data['id']);
                  }
                },
              ),
      ),
    );
  }

  void _key(String key) {
    _change(() {
      if (key == '±') {
        input = input.startsWith('-') ? input.substring(1) : '-$input';
        return;
      }
      if (key == 'del') {
        if (input.isNotEmpty) input = input.substring(0, input.length - 1);
        return;
      }
      if (key == '.') {
        if (!input.contains('.')) {
          input = '${input == "" || input == "-" ? "${input}0" : input}.';
        }
        return;
      }
      if (input.contains('.') && !input.endsWith('.')) return;
      if (input == '0' || input == '-0') {
        input = input.substring(0, input.length - 1);
      }
      input += key;
    });
  }

  Widget _pad() {
    Widget key(String label) => Expanded(
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Material(
          color: colors.surface,
          borderRadius: BorderRadius.circular(15),
          child: InkWell(
            onTap: () => _key(label),
            borderRadius: BorderRadius.circular(15),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (MediaQuery.sizeOf(context).height * .085).clamp(
                  52,
                  76,
                ),
              ),
              child: Center(
                child: label == 'del'
                    ? Icon(
                        CupertinoIcons.delete_left,
                        semanticLabel: t('退格', 'Delete digit'),
                      )
                    : Text(
                        label == '.' ? db.settings['decimal'] ?? '.' : label,
                        style: const TextStyle(
                          fontSize: 25,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
    return Column(
      children: [
        for (final row in [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
          ['.', '0', 'del'],
        ])
          Row(children: [for (final label in row) key(label)]),
      ],
    );
  }

  Widget _actions() {
    final labels = [
      t('调整设备', 'Adjust equipment'),
      t('转移物品', 'Move items'),
      t('暂停使用', 'Pause use'),
      t('联系维修', 'Call for repair'),
      t('重新检查', 'Check again'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!incident)
          TextButton.icon(
            onPressed: () => _change(() => confirming = false),
            icon: const Icon(CupertinoIcons.pencil),
            label: Text(t('返回修改读数', 'Edit reading')),
          ),
        if (incident) ...[
          Text(
            t('原始记录', 'Original reading'),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          Text(
            '${stamp(widget.record!["measured"])}  ${widget.record!["note"]}',
          ),
          for (final a in widget.record!['actions'])
            Text('${stamp(a["at"])}  ${a["text"]}'),
          for (final a in widget.record!['rechecks'])
            Text('${stamp(a["at"])}  ${temperature(a["value"], unit)}'),
        ],
        const SizedBox(height: 14),
        Text(
          t('处理措施', 'Corrective actions'),
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          children: [
            for (final label in labels)
              FilterChip(
                label: Text(label),
                selected: selected.contains(label),
                onSelected: (v) => _change(() {
                  v ? selected.add(label) : selected.remove(label);
                }),
              ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: action,
          onChanged: (_) => _change(() {}),
          maxLines: null,
          decoration: InputDecoration(
            labelText: t('原因或其他措施', 'Reason or other action'),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: recheck,
          onChanged: (_) => _change(() {}),
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          decoration: InputDecoration(
            labelText: t('复测值（可选）', 'Recheck (optional)'),
            suffixText: '°$unit',
            prefixIcon: IconButton(
              onPressed: () {
                _change(
                  () => recheck.text = recheck.text.startsWith('-')
                      ? recheck.text.substring(1)
                      : '-${recheck.text}',
                );
              },
              icon: const Icon(Icons.exposure),
              tooltip: t('正负号', 'Change sign'),
            ),
          ),
        ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(
              onPressed: () => _time(reminder: true),
              icon: const Icon(CupertinoIcons.bell),
              label: Text(
                followUp == null
                    ? t('设置复测提醒', 'Remind me to recheck')
                    : stamp(followUp!),
              ),
            ),
            if (followUp != null)
              IconButton(
                onPressed: () => _change(() => followUp = null),
                icon: const Icon(Icons.close),
                tooltip: t('取消提醒', 'Remove reminder'),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext c) {
    final text = incident
        ? digits(value!, unit)
        : input.isEmpty
        ? '—'
        : input.replaceAll('.', db.settings['decimal'] ?? '.');
    final title = incident
        ? t('处理异常', 'Follow up')
        : missed
        ? t('补录温度', 'Late reading')
        : t('快速记录', 'Quick log');
    final accent = outside ? colors.error : colors.primary;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(title),
          actions: [
            if (db.get('draft', draftId) != null)
              IconButton(
                tooltip: t('放弃草稿', 'Discard draft'),
                onPressed: busy ? null : _discard,
                icon: const Icon(CupertinoIcons.trash, size: 21),
              ),
          ],
        ),
        body: AbsorbPointer(
          absorbing: busy,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: SingleChildScrollView(
                key: ValueKey(confirming),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: pageInsets(c),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (restored)
                      Text(
                        t('已恢复上次草稿', 'Draft restored'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: colors.primary),
                      ),
                    InkWell(
                      onTap: standalone ? _choosePoint : null,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Flexible(
                            child: Text(
                              point['name'],
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (standalone) const Icon(Icons.keyboard_arrow_down),
                        ],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      rangeText(c, point),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: .08),
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              if (!confirming)
                                IconButton.outlined(
                                  tooltip: t('切换正负号', 'Change sign'),
                                  onPressed: () => _key('±'),
                                  icon: const Text(
                                    '±',
                                    style: TextStyle(fontSize: 22),
                                  ),
                                ),
                              Expanded(
                                child: Semantics(
                                  liveRegion: true,
                                  child: Center(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        '$text °$unit',
                                        style: TextStyle(
                                          fontSize: 52,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: -2,
                                          color: accent,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (!confirming) const SizedBox(width: 44),
                            ],
                          ),
                          Wrap(
                            spacing: 5,
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Icon(
                                outside
                                    ? CupertinoIcons
                                          .exclamationmark_triangle_fill
                                    : value == null
                                    ? CupertinoIcons.thermometer
                                    : CupertinoIcons.check_mark_circled_solid,
                                color: accent,
                                size: 18,
                              ),
                              Text(
                                value == null
                                    ? t('输入实测温度', 'Enter reading')
                                    : resultLabel(c, outcome),
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: accent,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      alignment: WrapAlignment.center,
                      children: [
                        if (!incident)
                          TextButton.icon(
                            onPressed: _time,
                            icon: const Icon(CupertinoIcons.clock, size: 18),
                            label: Text(
                              measured != null
                                  ? stamp(measured!)
                                  : missed
                                  ? t('选择实测时间', 'Set actual time')
                                  : t('现在', 'Now'),
                            ),
                          ),
                        if (operators.isNotEmpty)
                          TextButton.icon(
                            onPressed: _operator,
                            icon: const Icon(CupertinoIcons.person, size: 18),
                            label: Text(
                              operatorName.isEmpty
                                  ? t('操作人员', 'Operator')
                                  : operatorName,
                            ),
                          ),
                        if (!confirming)
                          TextButton.icon(
                            onPressed: () => setState(() => details = !details),
                            icon: const Icon(
                              CupertinoIcons.paperclip,
                              size: 18,
                            ),
                            label: Text(t('备注与照片', 'Notes & photos')),
                          ),
                      ],
                    ),
                    if (confirming) _actions(),
                    if (details || confirming) ...[
                      TextField(
                        controller: note,
                        decoration: InputDecoration(
                          labelText: t('备注', 'Notes'),
                        ),
                        maxLines: null,
                        onChanged: (_) => _change(() {}),
                      ),
                      if (photos.isNotEmpty || point['photo'] != 'never')
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            for (final name in photos)
                              TextButton(
                                onPressed: () async {
                                  if (await confirm(
                                        c,
                                        t('移除照片？', 'Remove photo?'),
                                        t(
                                          '将从这份草稿移除。',
                                          'Remove it from this draft.',
                                        ),
                                        danger: true,
                                      ) &&
                                      mounted) {
                                    _change(() => photos.remove(name));
                                    db.cleanPhotos();
                                  }
                                },
                                child: Image.file(
                                  db.photo(name, thumb: true),
                                  width: 60,
                                  height: 60,
                                  fit: BoxFit.cover,
                                  semanticLabel: t('移除照片', 'Remove photo'),
                                ),
                              ),
                            if (point['photo'] != 'never')
                              TextButton.icon(
                                onPressed: busy ? null : _photo,
                                icon: const Icon(CupertinoIcons.camera),
                                label: Text(t('添加照片', 'Add photo')),
                              ),
                          ],
                        ),
                    ],
                    if (!confirming) _pad(),
                  ],
                ),
              ),
            ),
          ),
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(20, 6, 20, 12),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(color: colors.error),
                      textAlign: TextAlign.center,
                    ),
                  if (confirming)
                    TextButton(
                      onPressed: busy ? null : () => _save(),
                      child: Text(t('先保存，稍后处理', 'Save for later')),
                    ),
                  FilledButton(
                    onPressed: busy || value == null
                        ? null
                        : () => _save(close: confirming),
                    child: Text(
                      confirming
                          ? t('完成处理', 'Resolve')
                          : outside
                          ? t('确认读数，处理异常', 'Confirm & follow up')
                          : t('保存记录', 'Save reading'),
                    ),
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

Future<void> processPhoto(String path, String full, String thumb) =>
    Isolate.run(() => savePhoto(path, full, thumb));

void savePhoto(String path, String full, String thumb) {
  final decoded = img.decodeImage(File(path).readAsBytesSync());
  if (decoded == null) throw const FormatException('Invalid image');
  final original = img.bakeOrientation(decoded);
  final small = original.width > original.height
      ? img.copyResize(original, width: 300)
      : img.copyResize(original, height: 300);
  File(full).writeAsBytesSync(img.encodeJpg(original, quality: 95));
  File(thumb).writeAsBytesSync(img.encodeJpg(small, quality: 80));
}

Future<void> discardPickerCopy(String path) async {
  try {
    // Android's picker uses cacheDir, while Dart may use code_cache.
    final cache = Platform.isAndroid
        ? await getTemporaryDirectory()
        : Directory.systemTemp;
    final root = await cache.resolveSymbolicLinks();
    final source = File(path);
    if (await FileSystemEntity.type(path, followLinks: false) !=
        FileSystemEntityType.file) {
      return;
    }
    final resolved = await source.resolveSymbolicLinks();
    if (resolved.startsWith('$root/')) await source.delete();
  } on Exception {
    // A missing or unavailable cache should not interrupt entry or saving.
  }
}
