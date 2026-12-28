import 'package:flutter/cupertino.dart'
    show
        CupertinoDatePicker,
        CupertinoDatePickerMode,
        CupertinoSwitch,
        showCupertinoModalPopup;
import 'package:flutter/material.dart';

import 'main.dart' show Onboarding;
import 'privacy_policy.dart';
import 'reports.dart' show exportCsv;
import 'services.dart';
import 'store.dart';
import 'ui.dart';

part 'points.dart';

extension _Copy on BuildContext {
  String s(String zh, String en) => tr(this, zh, en);
  ColorScheme get palette => Theme.of(this).colorScheme;
}

void _failed(BuildContext c) => toast(
  c,
  c.s(
    '未能保存，请检查可用空间后重试。',
    'Couldn’t save changes. Check free space and try again.',
  ),
);

bool _configure(BuildContext c, J values) {
  try {
    db.configure(values);
    return true;
  } catch (_) {
    _failed(c);
    return false;
  }
}

Future<void> _allowReminders(BuildContext c) async {
  var granted = false;
  try {
    granted = await scheduleReminders(request: true);
  } catch (_) {
    /* The schedule is saved even if the system declines. */
  }
  if (!granted && c.mounted) {
    toast(
      c,
      c.s(
        '暂时无法提醒，请在系统设置中允许通知。仍可在今日页查看巡检任务。',
        'Reminders unavailable. Allow notifications in Settings. Your tasks are still listed in Today.',
      ),
    );
  }
}

Widget _caption(BuildContext c, String label, {bool error = false}) => Text(
  label,
  style: Theme.of(c).textTheme.bodySmall?.copyWith(
    height: 1.48,
    color: error ? c.palette.error : c.palette.onSurfaceVariant,
  ),
);

Widget _header(BuildContext c, String title) => Padding(
  padding: const EdgeInsets.only(top: 22, bottom: 9, left: 4),
  child: Semantics(
    header: true,
    child: Text(
      title,
      style: Theme.of(c).textTheme.titleSmall?.copyWith(
        fontWeight: FontWeight.w700,
        color: c.palette.onSurfaceVariant,
      ),
    ),
  ),
);

Widget _group(List<Widget> items) => Panel(
  padding: EdgeInsets.zero,
  child: Column(
    children: [
      for (var i = 0; i < items.length; i++) ...[
        if (i > 0)
          const Divider(height: 1, indent: 16, endIndent: 16, thickness: .5),
        items[i],
      ],
    ],
  ),
);

Widget _tile(
  BuildContext c,
  String title,
  VoidCallback? action, {
  String? note,
  IconData? icon,
  Widget? trailing,
  bool danger = false,
}) {
  final color = danger ? c.palette.error : c.palette.primary;
  return Semantics(
    button: action != null,
    child: InkWell(
      onTap: action,
      borderRadius: BorderRadius.circular(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
          child: Row(
            children: [
              if (icon != null) ...[
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .09),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(7),
                    child: Icon(icon, color: color, size: 20),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: danger ? color : c.palette.onSurface,
                      ),
                    ),
                    if (note != null && note.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      _caption(c, note),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              if (trailing != null)
                trailing
              else if (action != null)
                Icon(
                  Icons.chevron_right_rounded,
                  size: 21,
                  color: c.palette.onSurfaceVariant,
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

Widget _toggle(
  BuildContext c,
  String title,
  bool value,
  ValueChanged<bool> changed, {
  String? note,
  IconData? icon,
}) {
  return MergeSemantics(
    child: _tile(
      c,
      title,
      () => changed(!value),
      note: note,
      icon: icon,
      trailing: CupertinoSwitch(
        value: value,
        onChanged: changed,
        activeTrackColor: const Color(0xff08795f),
      ),
    ),
  );
}

Widget _page(
  BuildContext c,
  String title,
  List<Widget> content, {
  List<Widget>? actions,
}) {
  return Scaffold(
    appBar: AppBar(title: Text(title), actions: actions),
    body: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: pageInsets(c),
          children: content,
        ),
      ),
    ),
  );
}

Widget _field(
  BuildContext c,
  String label,
  TextEditingController controller, {
  String? error,
  int lines = 1,
  String? hint,
  ValueChanged<String>? changed,
}) {
  return TextField(
    controller: controller,
    minLines: 1,
    maxLines: lines,
    textCapitalization: TextCapitalization.sentences,
    onChanged: changed,
    onTapOutside: (_) => FocusScope.of(c).unfocus(),
    textInputAction: lines > 1 ? TextInputAction.newline : TextInputAction.done,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      errorText: error,
      errorMaxLines: 5,
    ),
  );
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: db, builder: (c, _) => _body(c));

  Widget _body(BuildContext c) {
    final settings = db.settings;
    final missing = db.siteId.isEmpty;
    final follow = c.s('跟随系统', 'Use system');
    final current = db.site['name'] as String?;
    void manage(String kind) {
      if (missing && kind != 'site') {
        push(
          c,
          kind == 'point'
              ? const PointPage(first: true)
              : const _Profile(site: true),
        );
      } else {
        push(c, _Directory(kind));
      }
    }

    Widget choice(
      IconData icon,
      String name,
      String key,
      Map<String, String> choices, {
      String initial = '',
    }) => _tile(
      c,
      name,
      () async {
        final next = await choose(c, name, choices);
        if (c.mounted && next != null) {
          _configure(c, {key: next.isEmpty ? null : next});
        }
      },
      note: choices[settings[key] ?? initial],
      icon: icon,
    );
    return ListView(
      padding: pageInsets(c),
      children: [
        Semantics(
          header: true,
          child: Text(
            c.s('设置', 'Settings'),
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 30),
          ),
        ),
        _header(c, c.s('巡检管理', 'Workspace')),
        _group([
          _tile(
            c,
            c.s('场所管理', 'Sites'),
            () => manage('site'),
            icon: Icons.storefront_outlined,
            note: current ?? c.s('添加第一个场所', 'Add your first site'),
          ),
          _tile(
            c,
            c.s('检查点与计划', 'Checkpoints & schedules'),
            () => manage('point'),
            icon: Icons.event_repeat_outlined,
            note: c.s('检查模板、温度范围和照片要求', 'Templates, limits and photo rules'),
          ),
          _tile(
            c,
            c.s('操作人员', 'Operators'),
            () => manage('person'),
            icon: Icons.people_outline_rounded,
            note: missing ? c.s('请先创建场所', 'Create a site first') : null,
          ),
          _toggle(
            c,
            c.s('本地提醒', 'Local reminders'),
            settings['reminders'] ?? true,
            (enabled) async {
              if (_configure(c, {'reminders': enabled}) && enabled) {
                await _allowReminders(c);
              }
            },
            icon: Icons.notifications_none_rounded,
            note: c.s('在各个计划中设置提醒时间', 'Set a reminder time on each schedule'),
          ),
        ]),
        _header(c, c.s('偏好设置', 'Preferences')),
        _group([
          choice(
            Icons.thermostat_outlined,
            c.s('新检查点默认单位', 'Default unit for new checkpoints'),
            'unit',
            {
              'C': c.s('摄氏度 °C', 'Celsius °C'),
              'F': c.s('华氏度 °F', 'Fahrenheit °F'),
            },
            initial: 'C',
          ),
          choice(
            Icons.numbers_outlined,
            c.s('小数分隔符', 'Decimal separator'),
            'decimal',
            {
              '.': c.s('点号 · 3.5', 'Decimal point · 3.5'),
              ',': c.s('逗号 · 3,5', 'Comma · 3,5'),
            },
            initial: '.',
          ),
          choice(Icons.translate_rounded, c.s('语言', 'Language'), 'language', {
            '': follow,
            'zh': '简体中文',
            'en': 'English',
          }),
          choice(Icons.contrast_rounded, c.s('外观', 'Appearance'), 'theme', {
            '': follow,
            'light': c.s('浅色', 'Light'),
            'dark': c.s('深色', 'Dark'),
          }),
        ]),
        _header(c, c.s('隐私与安全', 'Privacy & security')),
        _group([
          _toggle(
            c,
            c.s('应用锁', 'App lock'),
            settings['locked'] ?? false,
            (enabled) async {
              var passed = false;
              try {
                passed = await authenticate(
                  c.s(
                    '验证身份以更改 CoCFX 应用锁',
                    'Authenticate to change the CoCFX app lock',
                  ),
                );
              } catch (_) {
                /* Show recovery below. */
              }
              if (!c.mounted) return;
              if (passed) {
                _configure(c, {'locked': enabled, if (enabled) 'mask': true});
              } else {
                toast(
                  c,
                  c.s(
                    '未能验证身份。请检查设备密码或生物识别设置后重试。',
                    'Authentication failed. Check your device passcode or biometric settings and retry.',
                  ),
                );
              }
            },
            icon: Icons.lock_outline_rounded,
            note: c.s(
              '使用设备密码或生物识别解锁',
              'Unlock with biometrics or device passcode',
            ),
          ),
          _toggle(
            c,
            c.s('后台隐私遮罩', 'Hide app preview'),
            settings['mask'] ?? true,
            (enabled) {
              if (settings['locked'] == true && !enabled) {
                toast(
                  c,
                  c.s(
                    '应用锁开启时，后台预览始终隐藏。',
                    'Previews stay hidden while app lock is on.',
                  ),
                );
              } else {
                _configure(c, {'mask': enabled});
              }
            },
            icon: Icons.visibility_off_outlined,
            note: c.s('在应用切换器中隐藏巡检内容', 'Hide checks in the app switcher'),
          ),
        ]),
        _header(c, c.s('数据管理', 'Data')),
        _group([
          _tile(
            c,
            c.s('创建完整备份', 'Create backup'),
            () => createBackup(c),
            icon: Icons.folder_zip_outlined,
            note: c.s('包含所有场所、照片和设置', 'All sites, photos and settings'),
          ),
          _tile(
            c,
            c.s('从备份恢复', 'Restore backup'),
            () => restoreBackup(c),
            icon: Icons.settings_backup_restore_rounded,
          ),
          _tile(
            c,
            c.s('导出 CSV', 'Export CSV'),
            () async {
              try {
                final rows = missing
                    ? <J>[]
                    : db.records(DateTime(1), DateTime(9999, 12, 31));
                if (rows.isEmpty) {
                  toast(c, c.s('当前场所暂无记录。', 'No records at this site yet.'));
                } else {
                  await exportCsv(c, rows);
                }
              } catch (_) {
                if (c.mounted) {
                  toast(
                    c,
                    c.s(
                      '未能导出。请检查可用存储空间。',
                      'Couldn’t export. Check available storage.',
                    ),
                  );
                }
              }
            },
            icon: Icons.table_view_outlined,
            note: c.s('当前场所的全部记录', 'All records at the current site'),
          ),
          _tile(
            c,
            c.s('最近删除', 'Recently deleted'),
            () => push(c, const _Trash()),
            icon: Icons.delete_outline_rounded,
          ),
          _tile(
            c,
            c.s('清除全部数据', 'Erase all data'),
            () => eraseAll(c),
            danger: true,
            icon: Icons.delete_forever_outlined,
          ),
        ]),
        _header(c, c.s('帮助与说明', 'Support')),
        _group([
          _tile(
            c,
            c.s('重看引导', 'Replay introduction'),
            () => push(c, Onboarding(replay: true)),
            icon: Icons.explore_outlined,
          ),
          _privacyTile(c),
          _tile(
            c,
            c.s('帮助、隐私与关于', 'Help, privacy & about'),
            () => push(c, const _About()),
            icon: Icons.info_outline_rounded,
            note: 'CoCFX 1.0.0 (1)',
          ),
        ]),
      ],
    );
  }
}

Widget _privacyTile(BuildContext c) => _tile(
  c,
  c.s('隐私政策', 'Privacy policy'),
  () => openPrivacyPolicy(c),
  icon: Icons.privacy_tip_outlined,
  trailing: Icon(
    Icons.open_in_new,
    size: 18,
    color: c.palette.onSurfaceVariant,
  ),
);

class _About extends StatelessWidget {
  const _About();
  @override
  Widget build(BuildContext c) {
    List<Widget> section(String name, String text) => [
      _header(c, name),
      Panel(child: Text(text, style: const TextStyle(height: 1.55))),
    ];
    return _page(c, c.s('关于 CoCFX', 'About CoCFX'), [
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'CoCFX  1.0.0 (1)',
              style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              c.s(
                '所有功能免费，无账号、广告、订阅或内购。',
                'Free to use. No accounts, ads, subscriptions or purchases.',
              ),
            ),
          ],
        ),
      ),
      ...section(
        c.s('怎样巡检', 'Record a check'),
        c.s(
          '在设置中建立场所和检查点，设置自己的温度范围和计划。点击今日任务输入读数。超出范围时先核对数值，记录处理措施，并按需复测。历史页可查询和修正记录。',
          'Add a site and checkpoint in Settings. Choose your own limits and schedule. Tap a task in Today to enter a reading. Confirm out-of-range values, note your actions and recheck if needed. Use History to find and correct entries.',
        ),
      ),
      ...section(
        c.s('备份和恢复', 'Back up and restore'),
        c.s(
          '在设置中创建完整备份并妥善保存。恢复会替换当前全部数据，请先备份现有记录。CSV 仅用于查阅，无法用来恢复。',
          'Create a backup in Settings and store it securely. Restoring replaces all app data, so save your current records first. CSV files cannot restore your data.',
        ),
      ),
      ...section(
        c.s('隐私与权限', 'Privacy & permissions'),
        c.s(
          '门店资料、人员名称、读数和照片保存在本机，应用不上传数据，不使用追踪服务。导出、打印和分享时，所选接收方将获得相关内容。请检查目标位置及系统备份设置。清除全部数据不会删除已导出的副本。',
          'Site information, operator names, readings and photos are stored locally. The app does not upload data or use trackers. Exports, prints and shares send selected information to your chosen destination. Review it and your system backup settings. Erasing the app’s data does not erase exported copies.',
        ),
      ),
      const SizedBox(height: 10),
      Panel(
        child: Text(
          c.s(
            '需要附图时使用相机或选取照片。系统通知用于本地提醒，应用锁由系统验证身份。可在设备设置中更改权限。若不能拍照，可将检查点的照片要求改为可选。',
            'Use the camera or photo picker for attachments. Notifications provide local reminders. App lock uses system authentication. Manage permissions in device settings. If a camera is unavailable, set photos to optional for the checkpoint.',
          ),
          style: const TextStyle(height: 1.55),
        ),
      ),
      const SizedBox(height: 10),
      _group([_privacyTile(c)]),
      ...section(
        c.s('记录用途', 'Scope'),
        c.s(
          'CoCFX 根据你设置的范围标记读数，不判断食品安全，不提供认证或合规证明。请使用经过校准的设备，并按当地规定和门店制度处理。',
          'CoCFX compares readings to the limits you set. It cannot determine food safety or certify compliance. Use calibrated instruments and follow local and site procedures.',
        ),
      ),
      const SizedBox(height: 16),
      TextButton(
        onPressed: () => showLicensePage(
          context: c,
          applicationName: 'CoCFX',
          applicationVersion: '1.0.0 (1)',
        ),
        child: Text(c.s('开源许可', 'Open-source licenses')),
      ),
    ]);
  }
}

class _Directory extends StatelessWidget {
  const _Directory(this.kind);
  final String kind;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: db,
    builder: (c, _) {
      final site = kind == 'site', point = kind == 'point';
      final rows = site
          ? db.sites
          : point
          ? db.points
          : db.people;
      final title = site
          ? c.s('场所', 'Sites')
          : point
          ? c.s('检查点', 'Checkpoints')
          : c.s('操作人员', 'Operators');
      final add = site
          ? c.s('添加场所', 'Add site')
          : point
          ? c.s('添加检查点', 'Add checkpoint')
          : c.s('添加操作人员', 'Add operator');
      final hint = site
          ? c.s(
              '点按场所切换，使用编辑按钮修改资料。',
              'Tap a site to switch. Use the pencil to edit.',
            )
          : point
          ? c.s(
              '选择检查点以编辑范围、计划和提醒。',
              'Choose a checkpoint to edit limits, schedules and reminders.',
            )
          : c.s(
              '姓名只用于标记本机上的巡检记录。',
              'Operator names label checks on this device.',
            );
      void edit([J? row]) => push(
        c,
        point ? PointPage(point: row) : _Profile(site: site, item: row),
      );
      return _page(c, title, [
        if (!site)
          Text(
            db.site['name'],
            style: Theme.of(c).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
        const SizedBox(height: 6),
        _caption(c, hint),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () => edit(),
          icon: const Icon(Icons.add_rounded),
          label: Text(add),
        ),
        const SizedBox(height: 16),
        if (rows.isNotEmpty)
          _group([
            for (final row in rows)
              _tile(
                c,
                row['name'],
                () {
                  if (!site || row['enabled'] == false) {
                    edit(row);
                    return;
                  }
                  if (_configure(c, {'siteId': row['id']})) Navigator.pop(c);
                },
                note: [
                  if (row['enabled'] == false) c.s('已停用', 'Inactive'),
                  if (site) row['address'] ?? '',
                  if (point) kindLabel(c, row['type']),
                  if (point) rangeText(c, row),
                  if (point)
                    for (final r in row['rules']) _scheduleText(c, r),
                  if (kind == 'person') row['role'] ?? '',
                ].where((v) => v != '').join(' · '),
                icon: site
                    ? (row['id'] == db.siteId
                          ? Icons.check_circle_rounded
                          : Icons.storefront_outlined)
                    : point
                    ? kindIcon(row['type'])
                    : Icons.person_outline_rounded,
                trailing: site
                    ? IconButton(
                        tooltip: c.s('编辑场所', 'Edit site'),
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () => edit(row),
                      )
                    : null,
              ),
          ]),
      ]);
    },
  );
}

class _Profile extends StatefulWidget {
  const _Profile({required this.site, this.item});
  final bool site;
  final J? item;
  @override
  State<_Profile> createState() => _ProfileState();
}

class _ProfileState extends State<_Profile> {
  late final name = TextEditingController(text: widget.item?['name']);
  late final extra = TextEditingController(
    text: widget.item?[widget.site ? 'address' : 'role'],
  );
  late final memo = TextEditingController(text: widget.item?['note']);
  late bool enabled = widget.item?['enabled'] ?? true;
  String? error;
  @override
  void dispose() {
    name.dispose();
    extra.dispose();
    memo.dispose();
    super.dispose();
  }

  void _save() {
    final c = context;
    final text = name.text.trim();
    final rows = widget.site ? db.sites : db.people;
    if (text.isEmpty) {
      setState(() => error = c.s('请填写名称', 'Enter a name'));
      return;
    }
    if (rows.any(
      (e) =>
          e['id'] != widget.item?['id'] &&
          e['name'].toString().toLowerCase() == text.toLowerCase(),
    )) {
      setState(
        () => error = c.s(
          '已有同名条目，请添加区分信息',
          'That name is taken. Add a distinguishing detail.',
        ),
      );
      return;
    }
    final item = <String, dynamic>{
      ...?widget.item,
      'id': widget.item?['id'] ?? uid(),
      'name': text,
      'enabled': enabled,
      if (widget.site) ...{
        'address': extra.text.trim(),
        'note': memo.text.trim(),
      } else ...{
        'role': extra.text.trim(),
        'order': widget.item?['order'] ?? rows.length,
        'siteId': db.siteId,
      },
    };
    try {
      db.put(widget.site ? 'site' : 'person', item);
      if (widget.site && widget.item == null) {
        db.configure({'siteId': item['id']});
      }
      Navigator.pop(c);
    } catch (_) {
      _failed(c);
    }
  }

  @override
  Widget build(BuildContext c) {
    final site = widget.site, creating = widget.item == null;
    return _page(
      c,
      site
          ? (creating ? c.s('添加场所', 'Add site') : c.s('编辑场所', 'Edit site'))
          : (creating
                ? c.s('添加操作人员', 'Add operator')
                : c.s('编辑操作人员', 'Edit operator')),
      [
        Panel(
          child: Column(
            children: [
              _field(
                c,
                site ? c.s('场所名称', 'Site name') : c.s('姓名', 'Name'),
                name,
                error: error,
                changed: (_) {
                  if (error != null) setState(() => error = null);
                },
              ),
              const SizedBox(height: 16),
              _field(
                c,
                site
                    ? c.s('地址（可选）', 'Address (optional)')
                    : c.s('岗位（可选）', 'Role (optional)'),
                extra,
                lines: 2,
              ),
              if (site) ...[
                const SizedBox(height: 16),
                _field(c, c.s('备注（可选）', 'Note (optional)'), memo, lines: 3),
              ],
            ],
          ),
        ),
        if (!creating) ...[
          const SizedBox(height: 12),
          if (site && widget.item?['id'] == db.siteId)
            _caption(
              c,
              c.s(
                '如要停用当前场所，请先切换到其他场所。',
                'To deactivate this site, switch to another site first.',
              ),
            )
          else
            _group([
              _toggle(
                c,
                c.s('启用', 'Active'),
                enabled,
                (v) => setState(() => enabled = v),
                note: c.s('停用后会保留历史记录。', 'Deactivation keeps the history.'),
              ),
            ]),
        ],
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _save,
          child: Text(
            creating && site
                ? c.s('保存并切换', 'Save and switch')
                : c.s('保存', 'Save'),
          ),
        ),
      ],
    );
  }
}

class _Trash extends StatelessWidget {
  const _Trash();
  Future<void> _action(BuildContext c, J record, bool purge) async {
    if (purge) {
      final accepted = await confirm(
        c,
        c.s('永久删除记录？', 'Delete permanently?'),
        c.s(
          '此记录及其附件无法恢复。',
          'You cannot recover this record or its attachments.',
        ),
        danger: true,
        action: c.s('永久删除', 'Delete forever'),
      );
      if (!accepted || !c.mounted) return;
    }
    try {
      if (purge) {
        db.purge(record['id']);
      } else {
        db.restoreRecord(record['id']);
      }
      toast(
        c,
        purge
            ? c.s('已永久删除', 'Deleted permanently')
            : c.s('已恢复记录', 'Record restored'),
      );
    } on StateError {
      toast(
        c,
        c.s(
          '任务已有新读数或已标记无法检查。请先查看任务并解除冲突。',
          'This task has another reading or was marked unavailable. Review the task first.',
        ),
      );
    } catch (_) {
      _failed(c);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: db,
    builder: (c, _) {
      final records = db.trash;
      final sites = {for (final s in db.sites) s['id']: s['name']};
      return _page(c, c.s('最近删除', 'Recently deleted'), [
        _caption(
          c,
          c.s(
            '删除的记录在此保留 30 天，恢复时会同时恢复相关措施和照片。',
            'Deleted records stay here for 30 days. Restoring also recovers their actions and photos.',
          ),
        ),
        const SizedBox(height: 16),
        if (records.isEmpty)
          Panel(child: Text(c.s('暂无已删除的记录。', 'No deleted records.'))),
        for (final record in records) ...[
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${record["point"]["name"]}  ·  ${temperature(record["value"], record["point"]["unit"])}',
                  style: Theme.of(c).textTheme.titleMedium,
                ),
                _caption(
                  c,
                  '${sites[record["siteId"]] ?? ""}  ·  ${stamp(record["measured"])}',
                ),
                _caption(
                  c,
                  '${c.s("删除时间", "Deleted")}  ${stamp(record["deleted"])}',
                ),
                Wrap(
                  children: [
                    TextButton(
                      onPressed: () => _action(c, record, false),
                      child: Text(c.s('恢复', 'Restore')),
                    ),
                    TextButton(
                      onPressed: () => _action(c, record, true),
                      child: Text(
                        c.s('永久删除', 'Delete forever'),
                        style: TextStyle(color: c.palette.error),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
      ]);
    },
  );
}
