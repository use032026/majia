part of 'settings.dart';

bool _saveSetting(BuildContext c, Store store, RowData patch) {
  try {
    store.configure(patch);
    return true;
  } catch (_) {
    if (c.mounted)
      toast(
        c,
        tr(c, '保存失败，请检查可用空间后重试。', 'Could not save. Check storage and retry.'),
      );
    return false;
  }
}

// A lock-setting change must not outlive its authentication session.
Future<void> _changeLock(BuildContext c, Store store, bool enabled) async {
  if (ModalRoute.of(c)?.isCurrent == false) return;
  final reason = tr(c, '确认更改应用锁设置', 'Confirm app lock change');
  var valid = true;
  final observer = Platform.isAndroid
      ? null
      : AppLifecycleListener(
          onHide: () => valid = false,
          onPause: () => valid = false,
        );
  try {
    final ok = await _waitFor(
      c,
      () => deviceRequest('unlock', {'reason': reason}),
    );
    if (!c.mounted || !valid) return;
    if (!ok) {
      toast(
        c,
        tr(
          c,
          '未验证，请确认设备已设置密码。',
          'Authentication failed. Check device passcode.',
        ),
      );
      return;
    }
    _saveSetting(c, store, {'lock': enabled});
  } finally {
    observer?.dispose();
  }
}

String _reminderBody(BuildContext c) =>
    tr(c, '有一张维修工单需要跟进。', 'A repair ticket is due for follow-up.');

// Rebuild the OS queue independently of a settings route. Scheduling must
// continue even if a restore changes the current screen or locale.
Future<bool> _reschedule(Store store, String body) async {
  var success = await deviceRequest('clear');
  if (!store.settings.flag('reminders')) return success;
  for (final t in store.reminders()) {
    final at = DateTime.tryParse(t.s('reminderAt'));
    if (at == null || !at.isAfter(DateTime.now())) continue;
    final ok = await deviceRequest('remind', {
      'id': t.s('id'),
      'time': at.millisecondsSinceEpoch / 1000,
      'body': body,
    });
    if (!ok) success = false;
  }
  return success;
}

Future<void> setReminders(BuildContext c, Store store, bool enabled) async {
  if (ModalRoute.of(c)?.isCurrent == false) return;
  final body = _reminderBody(c);
  try {
    await _waitFor(c, () async {
      if (enabled && !await deviceRequest('authorize')) {
        if (c.mounted)
          toast(c, tr(c, '请在系统设置中允许通知。', 'Enable notifications in Settings.'));
        return;
      }
      if (!c.mounted || !_saveSetting(c, store, {'reminders': enabled})) return;
      final ok = await _reschedule(store, body);
      if (!ok && c.mounted)
        toast(
          c,
          tr(
            c,
            '部分提醒未更新，请检查通知权限后重试。',
            'Some reminders were not updated. Check notification access and retry.',
          ),
        );
    });
  } catch (_) {
    if (c.mounted)
      toast(c, tr(c, '更新提醒失败，请重试。', 'Could not update reminders. Retry.'));
  }
}

Future<T> _waitFor<T>(BuildContext c, Future<T> Function() task) async {
  final nav = Navigator.of(c);
  final route = DialogRoute<void>(
    context: c,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: Center(child: CircularProgressIndicator()),
    ),
  );
  nav.push(route);
  try {
    return await task();
  } finally {
    if (route.isActive) nav.removeRoute(route);
  }
}

Future<void> exportData(BuildContext c, Store store, bool csv) async {
  String l(String z, String e) => tr(c, z, e);
  if (!await confirm(
        c,
        csv
            ? l('导出工单 CSV？', 'Export CSV?')
            : l('创建完整备份？', 'Create full backup?'),
        csv
            ? l(
                '包含客户称呼、完整电话、设备编号、故障和金额。请妥善保管。',
                'Includes names, full phone numbers, device IDs, issues and amounts. Keep it private.',
              )
            : l(
                '未加密的 ZIP 包含本机数据、内部备注、照片、附件和最近删除的资料。请保存到安全位置。',
                'The unencrypted ZIP includes private notes, photos, attachments and recently deleted data. Choose a secure location.',
              ),
      ) ||
      !c.mounted)
    return;
  try {
    final saved = await _waitFor(c, () async {
      final bytes = csv ? store.csv() : await store.backup();
      return saveLocalFile('${dateLabel(now())}.${csv ? "csv" : "zip"}', bytes);
    });
    if (saved && c.mounted) toast(c, l('已导出', 'Exported'));
  } catch (_) {
    if (c.mounted)
      toast(c, l('导出失败，请检查可用空间。', 'Export failed. Check available storage.'));
  }
}

Future<void> restoreData(BuildContext c, Store store) async {
  String l(String z, String e) => tr(c, z, e);
  String? path;
  try {
    final file = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['zip'],
      withData: false,
    );
    path = file?.files.single.path;
    if (path == null || !c.mounted) return;
    final input = File(path);
    final (bytes, info) = await _waitFor<(Uint8List, RowData)>(c, () async {
      final handle = await input.open();
      try {
        final signature = await handle.read(4);
        if (signature.length != 4 ||
            ByteData.sublistView(signature).getUint32(0, Endian.little) !=
                0x04034b50) {
          throw const FormatException('ZIP file required');
        }
      } finally {
        await handle.close();
      }
      final data = await input.readAsBytes();
      return (data, await store.inspect(data));
    });
    if (!c.mounted) return;
    String count(int n, String singular) => '$n $singular${n == 1 ? "" : "s"}';
    final tickets = info.i('tickets');
    final photos = info.i('photos');
    final counts = l(
      '$tickets 张工单 · $photos 张照片',
      '${count(tickets, "ticket")} · ${count(photos, "photo")}',
    );
    final msg = '${dateLabel(info.s("createdAt"), time: true)}\n$counts';
    final how = await choose(c, msg, {
      'merge': l('合并导入', 'Merge'),
      'replace': l('覆盖当前资料', 'Replace local data'),
    }, destructive: 'replace');
    if (how == null || !c.mounted) return;
    final merge = how == 'merge';
    if (!await confirm(
          c,
          msg,
          merge
              ? l(
                  '保留本机设置和现有草稿，跳过 ID 或编号重复的工单。',
                  'Local settings and existing drafts stay. Tickets with matching IDs or numbers are skipped.',
                )
              : l(
                  '本机资料将被替换，应用锁沿用本机设置。此操作无法撤销。',
                  'This permanently replaces local data. Your device lock setting will stay.',
                ),
          destructive: !merge,
        ) ||
        !c.mounted)
      return;
    final body = _reminderBody(c);
    final (result, remindersOk) = await _waitFor(c, () async {
      final restored = await store.importBackup(bytes, merge: merge);
      if (!merge) {
        PaintingBinding.instance.imageCache
          ..clear()
          ..clearLiveImages();
      }
      // The restore is already committed. A scheduling failure should not
      // mislead the user into retrying an otherwise successful import.
      try {
        return (restored, await _reschedule(store, body));
      } catch (_) {
        return (restored, false);
      }
    });
    if (!c.mounted) return;
    toast(
      c,
      l(
            '已导入 ${result.i("imported")} 张，跳过重复工单 ${result.i("skipped")} 张。',
            'Imported ${count(result.i("imported"), "ticket")}. Skipped ${count(result.i("skipped"), "duplicate")}.',
          ) +
          (remindersOk
              ? ''
              : l(
                  ' 部分提醒未更新，请检查通知权限。',
                  ' Check notification access to restore reminders.',
                )),
    );
  } catch (error) {
    if (c.mounted)
      toast(
        c,
        error is FileSystemException
            ? l(
                '读写失败，请检查存储空间或文件权限。',
                'Read or write failed. Check storage or file access.',
              )
            : l(
                '备份无法读取、格式不兼容或完整性校验失败。',
                'Backup is unreadable, incompatible or failed integrity checks.',
              ),
      );
  } finally {
    if (path != null) await releasePickedFile(path);
  }
}

class _Trash extends StatefulWidget {
  const _Trash({required this.store});
  final Store store;
  @override
  State<_Trash> createState() => _TrashState();
}

class _TrashState extends State<_Trash> {
  int limit = 30;
  Store get store => widget.store;
  String _suffix(RowData row) {
    final id = row.s('id');
    return id.length <= 8 ? id : id.substring(0, 8);
  }

  @override
  Widget build(BuildContext c) => ListenableBuilder(
    listenable: store,
    builder: (c, _) {
      String l(String z, String e) => tr(c, z, e);
      final tickets = store.find(trash: true, limit: limit + 1);
      final customers = store.directory(
        'customer',
        trash: true,
        limit: limit + 1,
      );
      final devices = store.directory('device', trash: true, limit: limit + 1);
      final more = [
        tickets,
        customers,
        devices,
      ].any((list) => list.length > limit);
      final rows = [
        for (final t in tickets.take(limit))
          ('ticket', t, '${t.s("number")} · ${deviceName(c, t)}'),
        for (final p in customers.take(limit))
          (
            'customer',
            p,
            [
              l('客户', 'Client'),
              p.s('customer'),
              displayPhone(store, p),
              '#${_suffix(p)}',
            ].where((s) => s.isNotEmpty).join(' · '),
          ),
        for (final d in devices.take(limit))
          (
            'device',
            d,
            [
              l('设备', 'Device'),
              deviceName(c, d),
              d.s('serial'),
              d.s('imei'),
              '#${_suffix(d)}',
            ].where((s) => s.isNotEmpty).join(' · '),
          ),
      ];
      return Scaffold(
        appBar: AppBar(title: Text(l('最近删除', 'Recently deleted'))),
        body: centered(
          ListView.builder(
            padding: EdgeInsets.fromLTRB(16, 10, 16, tail(c)),
            itemCount: rows.length + (more ? 2 : 1),
            itemBuilder: (c, i) {
              if (i == 0)
                return Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Text(
                    rows.isEmpty
                        ? l('暂无已删除的资料', 'Nothing in trash')
                        : l(
                            '删除 30 天后自动清理。点击资料可恢复或永久删除。',
                            'Items expire after 30 days. Tap to restore or erase.',
                          ),
                  ),
                );
              if (i > rows.length)
                return TextButton(
                  onPressed: () => setState(() => limit += 30),
                  child: Text(l('加载更多', 'Load more')),
                );
              final (kind, row, label) = rows[i - 1];
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: panel(c, [
                  ListTile(
                    title: Text(label),
                    subtitle: Text(dateLabel(row.s('deletedAt'), time: true)),
                    trailing: const Icon(Icons.more_horiz),
                    onTap: () async {
                      final v = await choose(c, label, {
                        'restore': l('恢复', 'Restore'),
                        'erase': l('永久删除', 'Erase permanently'),
                      }, destructive: 'erase');
                      if (!c.mounted || v == null) return;
                      try {
                        if (v == 'restore') {
                          store.restore(kind, row.s('id'));
                          if (kind == 'ticket') {
                            final ticket = store.ticket(row.s('id'));
                            if (ticket != null && c.mounted)
                              await syncReminder(c, store, ticket);
                          }
                        } else if (await confirm(
                              c,
                              l('永久删除？', 'Erase permanently?'),
                              '$label\n${l("此操作无法撤销。", "This cannot be undone.")}',
                              destructive: true,
                            ) &&
                            c.mounted) {
                          store.remove(kind, row.s('id'), permanent: true);
                        }
                      } catch (_) {
                        if (c.mounted)
                          toast(
                            c,
                            l(
                              '操作未完成，请检查存储空间后重试。',
                              'Could not finish. Check storage and retry.',
                            ),
                          );
                      }
                    },
                  ),
                ], padding: 0),
              );
            },
          ),
        ),
      );
    },
  );
}
