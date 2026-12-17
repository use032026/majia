import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'media.dart';
import 'model.dart';
import 'store.dart';
import 'ui.dart';

const deviceKeys = [
  'type',
  'brand',
  'model',
  'serial',
  'imei',
  'color',
  'deviceNote',
];
const personKeys = ['customer', 'phone', 'customerNote'];
RowData reuse(RowData t) => {
  for (final k in [...deviceKeys, ...personKeys, 'deviceId', 'customerId'])
    if (t[k] != null) k: t[k],
};
List<String> templates(Store s, String kind) => s.settings
    .rows('templates')
    .where((x) => x.s('category') == kind && x['enabled'] != false)
    .map((x) => x.s('content').isEmpty ? x.s('name') : x.s('content'))
    .toList();

Future<RowData?> editTicket(
  BuildContext c,
  Store store, {
  RowData? ticket,
  bool duplicate = false,
  bool resume = false,
}) async {
  String l(String z, String e) => tr(c, z, e);
  final draft = store.draft;
  RowData? data = duplicate ? reuse(ticket!) : ticket?.copy();
  if (draft != null) {
    if (resume) {
      data = draft;
    } else {
      final match = !duplicate && draft.s('id') == (ticket?.s('id') ?? '');
      final answer = await choose(c, l('已有未完成的草稿', 'A draft is in progress'), {
        if (match) 'resume': l('继续填写', 'Continue draft'),
        'replace': l('删除草稿并重新填写', 'Discard draft and start over'),
      }, destructive: 'replace');
      if (answer == null || !c.mounted) return null;
      if (answer == 'replace') {
        if (!await confirm(
              c,
              l('删除草稿？', 'Discard draft?'),
              l(
                '未保存的内容和照片将被移除。',
                'Unsaved changes and draft photos will be removed.',
              ),
              destructive: true,
            ) ||
            !c.mounted)
          return null;
        store.saveDraft(null);
        store.pruneFiles();
      } else {
        data = draft;
      }
    }
  }
  if (!c.mounted) return null;
  if (data != null && data.s('id').isNotEmpty) {
    final current = store.ticket(data.s('id'));
    if (current == null || current.s('deletedAt').isNotEmpty) {
      toast(c, l('请先恢复已删除的工单', 'Restore the deleted ticket first.'));
      return null;
    }
    if (current.i('status') >= 6 &&
        !await confirm(
          c,
          l('更正已结束的工单？', 'Correct a closed ticket?'),
          l('更正会记入时间线。', 'Corrections will be recorded in the history.'),
        ))
      return null;
  }
  if (!c.mounted) return null;
  return push<RowData>(c, _Editor(store: store, data: data ?? {}));
}

class _Editor extends StatefulWidget {
  const _Editor({required this.store, required this.data});
  final Store store;
  final RowData data;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> with WidgetsBindingObserver {
  late RowData t = widget.data;
  Store get store => widget.store;
  bool get editing => t.s('id').isNotEmpty;
  final keys = List.generate(5, (_) => GlobalKey());
  final errors = <String, String>{};
  final fields = <String, TextEditingController>{};
  Timer? timer;
  bool dirty = false, failed = false, done = false;
  String l(String z, String e) => tr(context, z, e);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) flush();
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    for (final x in fields.values) {
      x.dispose();
    }
    super.dispose();
  }

  void flush() {
    timer?.cancel();
    if (!dirty || done) return;
    try {
      store.saveDraft(t);
      if (mounted)
        setState(() {
          dirty = false;
          failed = false;
        });
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  void change(RowData patch, {bool bind = false, bool immediate = false}) {
    setState(() {
      for (final e in patch.entries) {
        errors.remove(e.key);
        t[e.key] = e.value;
        if (bind && fields[e.key] != null) fields[e.key]!.text = t.s(e.key);
      }
      dirty = true;
    });
    timer?.cancel();
    if (immediate) {
      flush();
      if (!failed) store.pruneFiles();
    } else {
      timer = Timer(const Duration(milliseconds: 220), flush);
    }
  }

  void jump(int i) {
    FocusScope.of(context).unfocus();
    Scrollable.ensureVisible(
      keys[i].currentContext!,
      duration: const Duration(milliseconds: 220),
      alignment: .04,
    );
  }

  Future<void> scan(String key) async {
    FocusScope.of(context).unfocus();
    final v = await push<String>(context, const ScannerPage());
    if (mounted && v != null) change({key: v}, bind: true);
  }

  void save() {
    FocusScope.of(context).unfocus();
    final record = t.copy();
    errors.clear();
    if (t.s('type').isEmpty)
      errors['type'] = l('请选择设备类型', 'Choose a device type');
    if (t.s('problem').trim().isEmpty)
      errors['problem'] = l('请简述故障或选择标签', 'Describe the fault or choose a tag');
    for (final key in ['_estimate', '_deposit']) {
      final text = record.remove(key)?.toString().trim() ?? '';
      if (text.isEmpty || editing) continue;
      final val = cents(text);
      if (val == null) {
        errors[key] = l(
          '请输入非负金额，最多两位小数',
          'Enter a non-negative amount with up to two decimals',
        );
        continue;
      }
      if (key == '_estimate') {
        record['charges'] = [
          {
            'id': uid(),
            'type': 'other',
            'name': l('预计维修费', 'Repair estimate'),
            'price': val,
            'quantity': 1,
            'cost': 0,
          },
        ];
      } else {
        record['payments'] = [
          {'id': uid(), 'type': 'deposit', 'amount': val, 'paidAt': now()},
        ];
      }
    }
    if (errors.isNotEmpty) {
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted)
          jump(
            errors.containsKey('type')
                ? 0
                : errors.containsKey('problem')
                ? 1
                : 4,
          );
      });
      return;
    }
    timer?.cancel();
    try {
      final result = store.save(
        record,
        finishDraft: true,
        content: editing
            ? l('更正接机资料', 'Intake details updated')
            : l('完成接机登记', 'Device received'),
      );
      done = true;
      Navigator.pop(context, result);
      store.pruneFiles();
    } catch (_) {
      if (mounted && !done) {
        flush();
        toast(
          context,
          l(
            '保存失败，请检查金额或本机空间后重试。',
            'Could not save. Check amounts and storage, then retry.',
          ),
        );
      }
    }
  }

  Widget field(
    String key,
    String label, {
    String? hint,
    bool multiline = false,
    bool scanCode = false,
    bool amount = false,
  }) {
    final ctrl = fields.putIfAbsent(
      key,
      () => TextEditingController(text: t.s(key)),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 11),
      child: TextField(
        key: ValueKey('field-$key'),
        controller: ctrl,
        onChanged: (s) => change({key: s}),
        maxLines: multiline ? 5 : 1,
        minLines: multiline ? 2 : 1,
        textInputAction: multiline
            ? TextInputAction.newline
            : TextInputAction.done,
        keyboardType: amount
            ? const TextInputType.numberWithOptions(decimal: true)
            : key == 'phone'
            ? TextInputType.phone
            : multiline
            ? TextInputType.multiline
            : TextInputType.text,
        decoration: InputDecoration(
          label: Text(label),
          hintText: hint,
          errorText: errors[key],
          errorMaxLines: 3,
          prefixText: amount ? '¥ ' : null,
          suffixIcon: amount || key == 'phone'
              ? IconButton(
                  tooltip: l('完成输入', 'Done'),
                  onPressed: () => FocusScope.of(context).unfocus(),
                  icon: const Icon(Icons.keyboard_hide_outlined),
                )
              : scanCode
              ? IconButton(
                  onPressed: () => scan(key),
                  tooltip: l('扫描编号', 'Scan code'),
                  icon: const Icon(Icons.qr_code_scanner),
                )
              : null,
        ),
      ),
    );
  }

  Widget section(
    int i,
    String title,
    List<Widget> children, {
    Widget? action,
  }) => Padding(
    key: keys[i],
    padding: const EdgeInsets.only(bottom: 14),
    child: panel(context, [
      Row(
        children: [
          Text(
            '0${i + 1}',
            style: TextStyle(
              fontSize: 14,
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
          ?action,
        ],
      ),
      ...children,
    ]),
  );
  Future<void> selectContact(String kind) async {
    FocusScope.of(context).unfocus();
    final person = kind == 'customer';
    final x = await push<RowData>(
      context,
      DirectoryPicker(store: store, kind: kind),
    );
    if (!mounted || x == null) return;
    final owner = person
        ? x
        : store.activeContact('customer', x.s('customerId'));
    change({
      if (!person) ...{
        'deviceId': x.s('id'),
        for (final key in deviceKeys) key: x.s(key),
      },
      'customerId': owner?.s('id') ?? '',
      for (final key in personKeys) key: owner?.s(key) ?? '',
    }, bind: true);
  }

  Widget? select(String kind) => !store.hasDirectory(kind)
      ? null
      : TextButton(
          onPressed: () => selectContact(kind),
          child: Text(l('从记录选择', 'Choose saved')),
        );
  @override
  Widget build(BuildContext c) {
    final types = {
      'phone',
      'tablet',
      'computer',
      'other',
      ...templates(store, 'type'),
      if (t.s('type').isNotEmpty) t.s('type'),
    };
    final acc = List<String>.from(t['accessories'] ?? []);
    final sections = [
      l('设备', 'Device'),
      l('故障', 'Issue'),
      l('客户', 'Client'),
      l('验机', 'Photos'),
      l('费用', 'Fees'),
    ];
    final filled = [
      t.s('type').isNotEmpty,
      t.s('problem').trim().isNotEmpty,
      personKeys.any((k) => t.s(k).isNotEmpty),
      acc.isNotEmpty ||
          t.rows('photos').isNotEmpty ||
          t.rows('attachments').isNotEmpty,
      t.s('_estimate').isNotEmpty ||
          t.s('expectedAt').isNotEmpty ||
          t.s('_deposit').isNotEmpty ||
          t.rows('charges').isNotEmpty,
    ];
    final keyboard = MediaQuery.viewInsetsOf(c).bottom > 0;
    final color = Theme.of(c).colorScheme;
    return PopScope(
      canPop: !dirty || done,
      onPopInvokedWithResult: (popped, result) {
        if (popped) return;
        flush();
        if (!failed)
          Navigator.pop(c);
        else
          toast(c, l('草稿未能保存，请检查可用空间。', 'Draft not saved. Check storage.'));
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: l('返回', 'Back'),
            onPressed: () {
              flush();
              if (!failed) Navigator.pop(c);
            },
            icon: const Icon(Icons.close_rounded),
          ),
          title: Text(
            editing ? l('编辑接机单', 'Edit intake') : l('新建接机单', 'New ticket'),
          ),
        ),
        body: centered(
          Column(
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    for (int i = 0; i < 5; i++)
                      TextButton(
                        onPressed: () => jump(i),
                        child: Row(
                          children: [
                            Icon(
                              filled[i]
                                  ? Icons.check_circle
                                  : Icons.circle_outlined,
                              size: 15,
                            ),
                            const SizedBox(width: 4),
                            Text(sections[i]),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      section(0, l('设备类型 *', 'Device type *'), [
                        Wrap(
                          spacing: 7,
                          children: [
                            for (final type in types)
                              ChoiceChip(
                                label: Text(typeName(c, type)),
                                selected: t.s('type') == type,
                                onSelected: (_) => change({'type': type}),
                              ),
                          ],
                        ),
                        if (errors['type'] != null)
                          Text(
                            errors['type']!,
                            style: TextStyle(color: color.error),
                          ),
                        Row(
                          children: [
                            Expanded(child: field('brand', l('品牌', 'Brand'))),
                            const SizedBox(width: 8),
                            Expanded(child: field('model', l('型号', 'Model'))),
                          ],
                        ),
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          shape: const Border(),
                          collapsedShape: const Border(),
                          title: Text(
                            l('编号、IMEI 和颜色', 'Serial, IMEI and color'),
                          ),
                          children: [
                            field(
                              'serial',
                              l('序列号 / 自定义编号', 'Serial / custom ID'),
                              scanCode: true,
                            ),
                            field('imei', 'IMEI', scanCode: true),
                            field('color', l('颜色', 'Color')),
                            field('deviceNote', l('设备备注', 'Device notes')),
                          ],
                        ),
                      ], action: select('device')),
                      section(1, l('故障描述 *', 'Issue *'), [
                        field(
                          'problem',
                          l('故障现象', 'Reported issue'),
                          multiline: true,
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 7,
                          children: [
                            for (final tag in {
                              l('碎屏', 'Cracked screen'),
                              l('无法开机', 'No power'),
                              l('进水', 'Liquid damage'),
                              l('电池异常', 'Battery fault'),
                              ...templates(store, 'fault'),
                            })
                              ActionChip(
                                label: Text(tag),
                                onPressed: () {
                                  final parts = t
                                      .s('problem')
                                      .split(' · ')
                                      .where((s) => s.trim().isNotEmpty)
                                      .toList();
                                  if (!parts.remove(tag)) parts.add(tag);
                                  change({
                                    'problem': parts.join(' · '),
                                  }, bind: true);
                                },
                              ),
                          ],
                        ),
                      ]),
                      section(2, l('客户', 'Customer'), [
                        field('customer', l('称呼', 'Name')),
                        field('phone', l('联系方式', 'Phone')),
                        field('customerNote', l('客户备注', 'Customer notes')),
                      ], action: select('customer')),
                      section(3, l('验机留证', 'Inspection'), [
                        const SizedBox(height: 10),
                        Text(l('随附配件', 'Included accessories')),
                        Wrap(
                          spacing: 6,
                          children: [
                            for (final tag in {
                              l('充电器', 'Charger'),
                              l('数据线', 'Cable'),
                              l('保护壳', 'Case'),
                              l('SIM 卡', 'SIM card'),
                              ...templates(store, 'accessory'),
                              ...acc,
                            })
                              FilterChip(
                                label: Text(tag),
                                selected: acc.contains(tag),
                                onSelected: (yes) {
                                  yes ? acc.add(tag) : acc.remove(tag);
                                  change({'accessories': acc});
                                },
                              ),
                            ActionChip(
                              label: Text(l('+ 其他', '+ Other')),
                              onPressed: () async {
                                final v = await prompt(
                                  c,
                                  l('添加配件', 'Accessory'),
                                );
                                if (mounted &&
                                    v != null &&
                                    v.isNotEmpty &&
                                    !acc.contains(v))
                                  change({
                                    'accessories': [...acc, v],
                                  });
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        EvidencePanel(
                          store: store,
                          ticket: t,
                          stage: 0,
                          onChanged: (data) => change({
                            'photos': data.rows('photos'),
                            'attachments': data.rows('attachments'),
                          }, immediate: true),
                        ),
                      ]),
                      section(4, l('费用与安排', 'Costs & timing'), [
                        if (!editing) ...[
                          field(
                            '_estimate',
                            l('预计费用', 'Estimate'),
                            amount: true,
                          ),
                          field('_deposit', l('已收订金', 'Deposit'), amount: true),
                        ] else
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              l(
                                '合计 ${money(total(t))}，请在工单「费用」中调整明细。',
                                'Total ${money(total(t))}. Edit line items under Costs.',
                              ),
                            ),
                          ),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(l('预计完成', 'Expected completion')),
                          subtitle: Text(
                            t.s('expectedAt').isEmpty
                                ? l('选择日期和时间', 'Choose date and time')
                                : dateLabel(t.s('expectedAt'), time: true),
                          ),
                          trailing: t.s('expectedAt').isEmpty
                              ? const Icon(Icons.calendar_month_outlined)
                              : IconButton(
                                  tooltip: l('清除', 'Clear'),
                                  onPressed: () => change({'expectedAt': ''}),
                                  icon: const Icon(Icons.clear),
                                ),
                          onTap: () async {
                            final dt = await pickDate(
                              c,
                              initial: DateTime.tryParse(t.s('expectedAt')),
                              time: true,
                            );
                            if (dt != null && mounted)
                              change({'expectedAt': dt.toIso8601String()});
                          },
                        ),
                        field(
                          'note',
                          l('内部备注', 'Private notes'),
                          multiline: true,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          l(
                            '请勿记录解锁密码、银行卡号等敏感信息。',
                            'Avoid saving passcodes or bank card numbers.',
                          ),
                          style: TextStyle(
                            color: color.onSurfaceVariant,
                            fontSize: 13,
                          ),
                        ),
                      ]),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: actionBar(
          c,
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (keyboard)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => FocusScope.of(c).unfocus(),
                    child: Text(l('完成输入', 'Done')),
                  ),
                )
              else ...[
                Text(
                  failed
                      ? l('草稿未保存，点击保存重试', 'Draft not saved. Retry.')
                      : dirty
                      ? l('正在保存草稿…', 'Saving draft…')
                      : store.draft != null
                      ? l('已自动保存草稿', 'Draft saved')
                      : l(
                          '仅设备类型和故障描述必填',
                          'Only device type and issue are required',
                        ),
                  style: TextStyle(
                    fontSize: 13,
                    color: failed ? color.error : color.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 7),
                primary(
                  editing
                      ? l('保存更改', 'Save changes')
                      : l('保存接机单', 'Save ticket'),
                  save,
                  key: const Key('save-ticket'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class ScannerPage extends StatefulWidget {
  const ScannerPage({super.key});
  @override
  State<ScannerPage> createState() => _ScannerState();
}

class _ScannerState extends State<ScannerPage> {
  bool finished = false;
  @override
  Widget build(BuildContext c) => Scaffold(
    appBar: AppBar(title: Text(tr(c, '扫描设备条码', 'Scan device barcode'))),
    body: AppPrivacy.lockedOf(c)
        ? const SizedBox.shrink()
        : MobileScanner(
            errorBuilder: (c, _) => Center(
              child: TextButton(
                onPressed: () => Navigator.pop(c),
                child: Text(
                  tr(c, '相机不可用，返回手动输入', 'Camera unavailable. Enter manually.'),
                ),
              ),
            ),
            onDetect: (capture) {
              final v = capture.barcodes.firstOrNull?.rawValue;
              if (!finished &&
                  mounted &&
                  WidgetsBinding.instance.lifecycleState ==
                      AppLifecycleState.resumed &&
                  !AppPrivacy.lockedOf(c) &&
                  v != null &&
                  v.isNotEmpty &&
                  ModalRoute.of(c)!.isCurrent) {
                finished = true;
                Navigator.pop(c, v);
              }
            },
          ),
  );
}

class DirectoryPicker extends StatefulWidget {
  const DirectoryPicker({super.key, required this.store, required this.kind});
  final Store store;
  final String kind;
  @override
  State<DirectoryPicker> createState() => _DirectoryPickerState();
}

class _DirectoryPickerState extends State<DirectoryPicker> {
  int limit = 40;
  String query = '';
  @override
  Widget build(BuildContext c) {
    final customer = widget.kind == 'customer';
    final rows = widget.store.directory(
      widget.kind,
      search: query,
      limit: limit + 1,
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(
          customer
              ? tr(c, '选择客户', 'Choose customer')
              : tr(c, '选择设备', 'Choose device'),
        ),
      ),
      body: centered(
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                onChanged: (s) => setState(() {
                  query = s;
                  limit = 40;
                }),
                decoration: InputDecoration(
                  fillColor: Theme.of(c).colorScheme.surface,
                  hintText: tr(c, '搜索资料', 'Search records'),
                  prefixIcon: const Icon(Icons.search),
                ),
              ),
            ),
            if (rows.isEmpty)
              Text(tr(c, '没有匹配项，请尝试其他关键词', 'No match. Try another keyword.')),
            Expanded(
              child: ListView.builder(
                padding: EdgeInsets.only(bottom: tail(c)),
                itemCount: rows.length,
                itemBuilder: (c, i) {
                  if (i == limit)
                    return TextButton(
                      onPressed: () => setState(() => limit += 40),
                      child: Text(tr(c, '加载更多', 'More')),
                    );
                  final row = rows[i];
                  final owner = customer
                      ? row
                      : widget.store.activeContact(
                          'customer',
                          row.s('customerId'),
                        );
                  final label = [
                    if (!customer) ...[
                      deviceName(c, row),
                      row.s('serial'),
                      row.s('imei'),
                    ],
                    if (owner != null) ...[
                      owner.s('customer'),
                      displayPhone(widget.store, owner),
                    ],
                  ].where((s) => s.isNotEmpty).join(' · ');
                  return ListTile(
                    title: Text(
                      label.isEmpty ? tr(c, '未命名', 'Unnamed') : label,
                    ),
                    onTap: () => Navigator.pop(c, row),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
