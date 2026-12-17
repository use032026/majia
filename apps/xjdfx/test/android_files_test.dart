import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xjdfx/media/files.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const uuid = '54d77780-e9bf-4f6d-8982-14118a92a604';
  const picker = 'file_picker/1797123456789';
  late Directory sandbox;
  late Directory root;
  late AndroidPickerCache cache;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('xjdfx_android_');
    root = Directory('${sandbox.path}/cache')..createSync();
    cache = AndroidPickerCache(root);
  });
  tearDown(() => sandbox.deleteSync(recursive: true));

  File create(String path) => File('${root.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync('private');

  test(
    'release deletes only the chosen file under an Android picker path',
    () async {
      final backup = create('$picker/备份.zip');
      final other = create('$picker/other.pdf');
      final photo = create('$uuid/photo.heic');
      final camera = create('${uuid}1234567.jpg');
      final receipt = create('share_plus/XJDFX-out-a.pdf');
      for (final file in [backup, photo, camera]) {
        await cache.release(file.path);
        expect(file.existsSync(), isFalse);
      }
      await cache.release(receipt.path);
      expect(other.existsSync(), isTrue);
      expect(receipt.existsSync(), isTrue);
      expect(photo.parent.existsSync(), isFalse);
    },
  );

  test(
    'release and wipe cannot follow links, traversal or a similar prefix',
    () async {
      final outside = File('${sandbox.path}/cache-other/$uuid/user.jpg')
        ..createSync(recursive: true);
      final dirLink = Link('${root.path}/$uuid')
        ..createSync(outside.parent.path);
      final link = Link('${root.path}/$picker/user.jpg')
        ..createSync(outside.path, recursive: true);
      final unrelated = create('other/$uuid/photo.jpg');
      final private = create('private.db');
      for (final path in [
        outside.path,
        '${dirLink.path}/user.jpg',
        link.path,
        '${root.path}/../cache-other/$uuid/user.jpg',
        unrelated.path,
        private.path,
      ]) {
        await cache.release(path);
      }
      await cache.purge(wipe: true);
      for (final entry in [outside, dirLink, link, unrelated, private]) {
        expect(entry.existsSync(), isTrue, reason: entry.path);
      }
    },
  );

  test(
    'restart ages out abandoned copies while wipe removes fresh ones',
    () async {
      final recent = create('share_plus/XJDFX-out-new.pdf');
      final other = create('share_plus/other.pdf');
      final old = [
        create('share_plus/XJDFX-out-old.pdf'),
        create('XJDFX-out-staged.pdf'),
        create('$picker/backup.zip'),
        create('$uuid/photo.png'),
        create('${uuid}123456.jpg'),
      ];
      for (final file in old) {
        file.setLastModifiedSync(
          DateTime.now().subtract(const Duration(days: 2)),
        );
      }
      await cache.purge();
      for (final file in old) {
        expect(file.existsSync(), isFalse, reason: file.path);
      }
      expect(recent.existsSync(), isTrue);
      final picked = create('$picker/another.zip');
      await cache.purge(wipe: true);
      expect(recent.existsSync(), isFalse);
      expect(picked.existsSync(), isFalse);
      expect(other.existsSync(), isTrue);
    },
  );

  test(
    'cancelled save never reports success or deletes the destination',
    () async {
      const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final output = create('user.zip');
      for (final result in [null, '', output.path]) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'save');
          return result;
        });
        expect(
          await saveLocalFile('backup.zip', Uint8List(1)),
          result == output.path,
        );
        expect(output.existsSync(), isTrue);
      }
    },
  );
}
