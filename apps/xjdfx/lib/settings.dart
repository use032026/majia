import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'media/files.dart';
import 'media/recovered_photo.dart';
import 'model.dart';
import 'privacy_policy.dart';
import 'store.dart';
import 'ui.dart';
import 'welcome.dart';
part 'storage.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.store});
  final Store store;
  @override
  Widget build(BuildContext c) {
    String l(String z, String e) => tr(c, z, e);
    final s = store.settings;
    final colors = Theme.of(c).colorScheme;
    Widget entry(
      IconData icon,
      String label,
      VoidCallback fn, {
      String? subtitle,
      bool danger = false,
    }) => ListTile(
      leading: Icon(icon, color: danger ? colors.error : colors.primary),
      title: Text(label, style: TextStyle(color: danger ? colors.error : null)),
      subtitle: subtitle == null || subtitle.isEmpty ? null : Text(subtitle),
      onTap: fn,
      trailing: const Icon(Icons.chevron_right_rounded),
    );
    Widget group(List<Widget> items) => panel(c, [
      for (int i = 0; i < items.length; i++) ...[
        if (i > 0) const Divider(indent: 50),
        items[i],
      ],
    ], padding: 0);
    Widget option(
      IconData icon,
      String key,
      String title,
      Map<String, String> values,
    ) => entry(icon, title, () async {
      final v = await choose(c, title, values);
      if (v != null && c.mounted)
        _saveSetting(c, store, {key: v.isEmpty ? null : v});
    }, subtitle: values[s.s(key)]);
    final system = l('跟随系统', 'System');
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
      children: [
        Text(
          l('设置', 'Settings'),
          style: const TextStyle(fontSize: 30, fontWeight: FontWeight.bold),
        ),
        heading(l('维修业务', 'Workshop')),
        group([
          entry(
            Icons.storefront_outlined,
            l('店铺资料', 'Shop profile'),
            () => push(c, ShopPage(store: store)),
            subtitle: s.s('shop'),
          ),
          entry(
            Icons.copy_all_rounded,
            l('常用模板', 'Templates'),
            () => push(c, _Templates(store: store)),
          ),
          entry(
            Icons.tag_rounded,
            l('工单编号前缀', 'Ticket prefix'),
            () async {
              final v = await prompt(
                c,
                l('编号前缀，留空恢复默认', 'Prefix (blank for default)'),
                value: s.s('prefix'),
              );
              if (v != null && c.mounted) _saveSetting(c, store, {'prefix': v});
            },
            subtitle:
                '${s.s("prefix")}${dateLabel(now()).replaceAll("-", "")}-001',
          ),
          SwitchListTile(
            title: Text(l('本地提醒', 'Local reminders')),
            subtitle: Text(l('在工单中选择提醒时间', 'Set a time on each ticket')),
            value: s.flag('reminders'),
            onChanged: (v) => setReminders(c, store, v),
          ),
        ]),
        heading(l('隐私与显示', 'Privacy & display')),
        group([
          SwitchListTile(
            title: Text(l('隐藏部分联系方式', 'Mask phone numbers')),
            value: s['mask'] != false,
            onChanged: (v) => _saveSetting(c, store, {'mask': v}),
          ),
          SwitchListTile(
            title: Text(l('应用锁', 'App lock')),
            subtitle: Text(
              l('打开应用或从后台返回时验证身份', 'Authenticate at launch and on return'),
            ),
            value: s.flag('lock'),
            onChanged: (v) => _changeLock(c, store, v),
          ),
          option(Icons.contrast, 'theme', l('外观', 'Appearance'), {
            '': system,
            'light': l('浅色', 'Light'),
            'dark': l('深色', 'Dark'),
          }),
          option(Icons.text_fields_rounded, 'font', l('字体', 'Text size'), {
            '': system,
            'large': l('在系统字号上放大 20%', '20% above system size'),
          }),
          option(Icons.language_rounded, 'language', l('语言', 'Language'), {
            '': system,
            'zh': '简体中文',
            'en': 'English',
          }),
        ]),
        heading(l('本机数据', 'Local data')),
        group([
          entry(
            Icons.drive_folder_upload_outlined,
            l('创建完整备份', 'Create backup'),
            () => exportData(c, store, false),
          ),
          entry(
            Icons.settings_backup_restore,
            l('从备份恢复', 'Restore backup'),
            () => restoreData(c, store),
          ),
          entry(
            Icons.table_chart_outlined,
            l('导出 CSV', 'Export CSV'),
            () => exportData(c, store, true),
          ),
          entry(
            Icons.restore_from_trash_outlined,
            l('最近删除', 'Recently deleted'),
            () => push(c, _Trash(store: store)),
            subtitle: l('保留 30 天', 'Kept for 30 days'),
          ),
          entry(
            Icons.delete_forever_outlined,
            l('删除全部数据', 'Erase all data'),
            () async {
              if (!await confirm(
                    c,
                    l('删除全部本机数据？', 'Erase all local data?'),
                    l(
                      '包括工单、草稿、照片、最近删除和设置。请先备份。',
                      'Includes drafts, tickets, photos, trash and preferences. Back up first.',
                    ),
                    destructive: true,
                  ) ||
                  !c.mounted)
                return;
              if (!await confirm(
                    c,
                    l('确认永久清空？', 'Erase permanently?'),
                    l(
                      '本次操作无法撤销。已导出的文件不受影响。',
                      'This cannot be undone. External copies are unaffected.',
                    ),
                    destructive: true,
                  ) ||
                  !c.mounted)
                return;
              try {
                await _waitFor(c, () async {
                  await discardRecoveredPhoto();
                  await purgeExports(wipe: true);
                  await deviceRequest('clear');
                  store.wipe();
                  PaintingBinding.instance.imageCache
                    ..clear()
                    ..clearLiveImages();
                });
              } catch (_) {
                if (c.mounted)
                  toast(c, l('清理未完成，请重试。', 'Could not finish cleanup. Retry.'));
              }
            },
            danger: true,
          ),
        ]),
        heading(l('关于 XJDFX', 'About XJDFX')),
        group([
          entry(
            Icons.explore_outlined,
            l('重看使用引导', 'View introduction'),
            () => push(c, Welcome(store: store, replay: true)),
          ),
          entry(
            Icons.shield_outlined,
            l('免费与隐私说明', 'Free use & privacy'),
            () => push(
              c,
              Scaffold(
                appBar: AppBar(title: Text(l('免费与隐私说明', 'Free use & privacy'))),
                body: centered(
                  ListView(
                    padding: EdgeInsets.fromLTRB(20, 8, 20, tail(c)),
                    children: [
                      heading(l('全部功能免费', 'Free to use')),
                      Text(
                        l(
                          '无需账号，无广告、订阅、购买或导出水印。费用仅作为维修记录，应用不代收款。',
                          'No account, ads, subscriptions, purchases or export watermarks. Payments are records only.',
                        ),
                      ),
                      heading(l('资料保存在本机', 'Local storage')),
                      Text(
                        l(
                          '本应用不向服务器上传客户资料。删除档案不会清除工单快照。工单、客户和设备移至最近删除后保留 30 天。请在换机或卸载前自行保存备份。',
                          'No customer data is uploaded by the app. Deleting a contact leaves ticket snapshots intact. Deleted tickets, clients and devices remain in Trash for 30 days. Save a backup before uninstalling or changing devices.',
                        ),
                      ),
                      heading(l('权限与分享', 'Permissions & sharing')),
                      Text(
                        l(
                          '相机用于扫码和拍照，系统选择器用于选图与文件，通知用于本地提醒。设备验证由系统完成。切换到后台自动遮挡画面。仅在你操作时导出，外部副本由你管理。备份未加密，请妥善保管。',
                          'Camera access supports scanning and photos. System pickers select photos and files. Notifications run locally. The OS handles authentication. Background previews are obscured. Exports are manual. Protect exported copies and unencrypted backups.',
                        ),
                      ),
                      const PrivacyPolicyButton(),
                    ],
                  ),
                ),
              ),
            ),
            subtitle: Platform.isIOS
                ? "XJDFX ${const String.fromEnvironment('IOS_DISPLAY_VERSION', defaultValue: '—')}"
                : 'XJDFX 1.0.0 (1)',
          ),
          entry(
            Icons.open_in_new_rounded,
            l('隐私政策', 'Privacy policy'),
            () => openPrivacyPolicy(c),
          ),
        ]),
      ],
    );
  }
}

class ShopPage extends StatefulWidget {
  const ShopPage({super.key, required this.store});
  final Store store;
  @override
  State<ShopPage> createState() => _ShopPageState();
}

class _ShopPageState extends State<ShopPage> {
  final edits = <String, dynamic>{};
  @override
  Widget build(BuildContext c) {
    String l(String z, String e) => tr(c, z, e);
    return Scaffold(
      appBar: AppBar(title: Text(l('店铺资料', 'Shop profile'))),
      body: centered(
        ListView(
          padding: EdgeInsets.fromLTRB(18, 12, 18, tail(c)),
          children: [
            panel(c, [
              for (final item in {
                'shop': l('店铺名称', 'Shop name'),
                'shopPhone': l('电话', 'Phone'),
                'address': l('地址', 'Address'),
              }.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: TextFormField(
                    initialValue: widget.store.settings.s(item.key),
                    onChanged: (s) => edits[item.key] = s.trim(),
                    decoration: InputDecoration(labelText: item.value),
                  ),
                ),
            ]),
            const SizedBox(height: 16),
            Text(
              l(
                '均为选填，填写的资料会显示在导出的单据上。',
                'Optional. These details will appear on exported documents.',
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: actionBar(
        c,
        primary(l('保存', 'Save'), () {
          if (_saveSetting(c, widget.store, edits)) Navigator.pop(c);
        }),
      ),
    );
  }
}

class _Templates extends StatelessWidget {
  const _Templates({required this.store});
  final Store store;
  @override
  Widget build(BuildContext c) => ListenableBuilder(
    listenable: store,
    builder: (c, _) {
      String l(String z, String e) => tr(c, z, e);
      final fields = {
        'type': l('设备类型', 'Device type'),
        'fault': l('常见故障', 'Issue'),
        'accessory': l('随附配件', 'Accessory'),
        'charge': l('费用项目', 'Charge'),
        'warranty': l('保修说明', 'Warranty'),
      };
      final rows = store.settings.rows('templates');
      Future<void> edit(String kind, [RowData? row]) async {
        final value = await prompt(
          c,
          fields[kind]!,
          value: row?.s('name') ?? '',
        );
        if (value == null || value.isEmpty || !c.mounted) return;
        String? content = '';
        if (kind == 'charge' || kind == 'warranty') {
          content = await prompt(
            c,
            kind == 'charge'
                ? l('单价或说明（选填）', 'Price or note (optional)')
                : l('保修条款', 'Warranty terms'),
            value: row?.s('content') ?? '',
            multiline: kind == 'warranty',
          );
          if (content == null) return;
        }
        final item = {
          'id': row?['id'] ?? uid(),
          'category': kind,
          'name': value,
          'content': content,
        };
        while (c.mounted) {
          try {
            store.configure({
              'templates': [
                for (final old in store.settings.rows('templates'))
                  if (old.s('id') != item['id']) old,
                item,
              ],
            });
            return;
          } catch (_) {
            if (!c.mounted) return;
            if (!await confirm(
              c,
              l('重试保存模板？', 'Retry saving template?'),
              l('写入失败。请检查可用空间。', 'Could not save. Check available storage.'),
            ))
              return;
          }
        }
      }

      return Scaffold(
        appBar: AppBar(title: Text(l('常用模板', 'Templates'))),
        body: centered(
          ListView(
            padding: EdgeInsets.fromLTRB(16, 0, 16, tail(c)),
            children: [
              for (final field in fields.entries) ...[
                heading(field.value),
                panel(c, [
                  for (final row in rows.where(
                    (x) => x.s('category') == field.key,
                  ))
                    ListTile(
                      title: Text(row.s('name')),
                      subtitle: row.s('content').isEmpty
                          ? null
                          : Text(row.s('content')),
                      onTap: () => edit(field.key, row),
                      trailing: IconButton(
                        tooltip: l('删除模板', 'Delete template'),
                        onPressed: () async {
                          if (await confirm(
                                c,
                                l('删除模板？', 'Delete template?'),
                                l(
                                  '不会影响已有工单。',
                                  'Existing tickets will be unchanged.',
                                ),
                                destructive: true,
                              ) &&
                              c.mounted) {
                            _saveSetting(c, store, {
                              'templates': store.settings
                                  .rows('templates')
                                  .where((x) => x.s('id') != row.s('id'))
                                  .toList(),
                            });
                          }
                        },
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ),
                  ListTile(
                    leading: Icon(
                      Icons.add_circle_outline,
                      color: Theme.of(c).colorScheme.primary,
                    ),
                    title: Text(l('添加模板', 'Add template')),
                    onTap: () => edit(field.key),
                  ),
                ], padding: 0),
              ],
            ],
          ),
        ),
      );
    },
  );
}
