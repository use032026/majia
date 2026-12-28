import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import 'backup.dart';
import 'reminders.dart';
import 'store.dart';
import 'ui.dart';

const _device = MethodChannel('cocfx/device');

Future<bool> _call(String method, [Object? arguments]) async {
  try {
    return await _device.invokeMethod<bool>(method, arguments) ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

Future<bool> authenticate(String message) => _call('authenticate', message);
Future<void> setPrivacyMask(bool enabled) async {
  final zh =
      (db.settings['language'] ??
          WidgetsBinding.instance.platformDispatcher.locale.languageCode) ==
      'zh';
  await _call('mask', {
    'mask': enabled,
    'lock': db.settings['locked'] == true,
    'title': zh ? '解锁 CoCFX' : 'Unlock CoCFX',
  });
}

Future<bool> excludeFromBackup(String path) => _call('exclude', path);

// Serialize changes so an earlier reminder request cannot finish after a
// subsequent edit or a full reset and resurrect obsolete notifications.

Future<void>? _lastSchedule;
Future<bool> scheduleReminders({bool request = false}) async {
  final previous = _lastSchedule;
  final done = Completer<void>();
  _lastSchedule = done.future;
  try {
    if (previous != null) await previous;
    final enabled = db.settings['reminders'] != false;
    final updated = await _call('reminders', {
      'request': request && enabled,
      'locked': db.settings['locked'] == true,
      'language': db.settings['language'],
      'items': reminderQueue(db, DateTime.now()),
    });
    return updated && (!request || enabled);
  } catch (_) {
    return false;
  } finally {
    if (identical(_lastSchedule, done.future)) _lastSchedule = null;
    done.complete();
  }
}

Directory get _temporary => Directory('${db.root.parent.path}/backups');
void _discard(Directory? folder) {
  try {
    if (folder != null && folder.existsSync()) {
      folder.deleteSync(recursive: true);
    }
  } on FileSystemException {
    // Retry the next time the application starts.
  }
}

Future<void> cleanBackupTemps() async => _discard(_temporary);

bool _busy = false;
Future<void> _exclusive(
  BuildContext c,
  Future<void> Function(Directory) action,
) async {
  if (_busy) return;
  _busy = true;
  Directory? work;
  try {
    _temporary.createSync(recursive: true);
    work = _temporary.createTempSync('transfer-');
    await action(work);
  } catch (error) {
    if (!c.mounted) return;
    final version = error is FormatException && error.message == 'version';
    final message = version
        ? tr(
            c,
            '此备份版本不受支持，请检查应用版本。当前数据已保留。',
            'This backup version is unsupported. Check the app version. Current data was kept.',
          )
        : error is PlatformException
        ? tr(
            c,
            '无法打开文件选择器。请关闭其他窗口后重试。',
            'Could not open Files. Close other dialogs and retry.',
          )
        : error is FileSystemException
        ? tr(
            c,
            '无法读写文件。请检查文件、可用空间和权限。',
            'Could not read or write files. Check storage, access and file availability.',
          )
        : tr(
            c,
            '数据校验失败，请检查照片和备份文件，或换一份完整备份。当前数据已保留。',
            'Verification failed. Check the photos and backup or select another complete backup. Current data was kept.',
          );
    toast(c, message);
  } finally {
    _discard(work);
    _busy = false;
  }
}

Future<T> _progress<T>(
  BuildContext c,
  String label,
  Future<T> Function() work,
) async {
  final navigator = Navigator.of(c, rootNavigator: true);
  final route = CupertinoDialogRoute<void>(
    context: c,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: CupertinoAlertDialog(
        title: Text(label),
        content: const Padding(
          padding: EdgeInsets.only(top: 16),
          child: CupertinoActivityIndicator(),
        ),
      ),
    ),
  );
  unawaited(navigator.push(route));
  try {
    await WidgetsBinding.instance.endOfFrame;
    return await work();
  } finally {
    if (navigator.mounted && route.isActive) navigator.removeRoute(route);
  }
}

Future<void> _export(Directory stage, File output) {
  final live = db.root;
  db.snapshot(stage);
  return Isolate.run(() => packBackup(stage, live, output));
}

Future<J> _import(File source, Directory stage) =>
    Isolate.run(() => unpackBackup(source, stage));

Future<void> createBackup(BuildContext c) => _exclusive(c, (stage) async {
  if (!await confirm(
        c,
        tr(c, '创建完整备份？', 'Create full backup?'),
        tr(
          c,
          'ZIP 文件包含所有场所、操作人员、记录、最近删除、草稿、照片和设置。文件未加密，请保存在受信任的位置。',
          'The ZIP includes every site, operator, record, deleted item, draft, photo and preference. It is unencrypted. Save it somewhere private.',
        ),
        action: tr(c, '选择保存位置', 'Choose location'),
      ) ||
      !c.mounted) {
    return;
  }
  final output = File(
    '${stage.path}/CoCFX-${dayKey(DateTime.now())}-$epoch.zip',
  );
  await _progress(
    c,
    tr(c, '正在打包和校验', 'Preparing backup'),
    () => _export(stage, output),
  );
  if (!c.mounted) return;
  final saved = await _device.invokeMethod<String>('export', output.path);
  if (saved != null && c.mounted) {
    toast(c, tr(c, '完整备份已保存。', 'Full backup saved.'));
  }
});

Future<void> restoreBackup(BuildContext c) => _exclusive(c, (stage) async {
  final source = await _device.invokeMethod<String>(
    'import',
    '${stage.path}/input.zip',
  );
  if (source == null || !c.mounted) return;
  final stats = await _progress(
    c,
    tr(c, '正在校验备份', 'Verifying backup'),
    () => _import(File(source), stage),
  );
  if (!c.mounted) return;
  final created = stamp(stats['createdAt']);
  if (!await confirm(
        c,
        tr(c, '已校验备份', 'Backup verified'),
        tr(
          c,
          "$created\n${stats['site']} 个场所 · ${stats['point']} 个检查点\n${stats['record']} 条记录 · ${stats['photo']} 张照片\n记录数含最近删除。恢复将替换全部数据和设置，不会合并。",
          "$created\n${stats['site']} sites · ${stats['point']} checkpoints\n${stats['record']} records · ${stats['photo']} photos\nIncludes deleted records. Restoring replaces all data and settings without merging.",
        ),
        action: tr(c, '继续', 'Continue'),
      ) ||
      !c.mounted) {
    return;
  }
  if (!await confirm(
        c,
        tr(c, '覆盖当前数据？', 'Replace current data?'),
        tr(
          c,
          '此操作无法撤销。请确认当前数据已另行备份。',
          'This cannot be undone. Save a separate backup of your current data first.',
        ),
        action: tr(c, '覆盖并恢复', 'Replace and restore'),
        danger: true,
      ) ||
      !c.mounted) {
    return;
  }
  if (stats['locked'] == true || db.settings['locked'] == true) {
    if (!await authenticate(
      tr(c, '验证身份以恢复应用锁设置', 'Authenticate to restore app lock settings'),
    )) {
      if (c.mounted) {
        toast(
          c,
          tr(
            c,
            '身份验证未通过。请检查设备密码或生物识别设置后重试。',
            'Authentication failed. Check your device passcode or biometric settings and try again.',
          ),
        );
      }
      return;
    }
  }
  if (!c.mounted) return;
  final navigator = Navigator.of(c);
  final message = tr(c, '备份恢复成功。', 'Backup restored.');
  db.replace(Directory('${stage.path}/verified'));
  _afterChange(c, navigator, message);
});

Future<void> eraseAll(BuildContext c) => _exclusive(c, (stage) async {
  if (!await confirm(
        c,
        tr(c, '清除全部数据？', 'Erase all data?'),
        tr(
          c,
          '所有门店、计划、人员、照片、记录、草稿、最近删除、临时报告和设置都将清除。已导出的文件会保留。',
          'This clears all sites, schedules, operators, photos, records, drafts, trash, temporary reports and settings. Exported files will remain.',
        ),
        action: tr(c, '继续', 'Continue'),
      ) ||
      !c.mounted) {
    return;
  }
  if (!await confirm(
        c,
        tr(c, '确认永久清除？', 'Permanently erase?'),
        tr(
          c,
          '此操作无法撤销。如需保留数据，请先创建备份。',
          'This cannot be undone. Back up first if you need to keep your data.',
        ),
        danger: true,
        action: tr(c, '永久清除', 'Erase permanently'),
      ) ||
      !c.mounted) {
    return;
  }
  final navigator = Navigator.of(c);
  final message = tr(c, '已清除全部应用数据。', 'All app data erased.');
  db.reset();
  _discard(_temporary);
  _afterChange(c, navigator, message);
});

void _afterChange(BuildContext c, NavigatorState navigator, String message) {
  unawaited(_call('clearDelivered'));
  unawaited(scheduleReminders());
  if (navigator.mounted) navigator.popUntil((route) => route.isFirst);
  if (c.mounted) toast(c, message);
}
