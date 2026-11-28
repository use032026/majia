import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_report/data/app_database.dart';
import 'package:photo_report/data/backup_service.dart';

class _SnapshotDatabase implements AppDatabase {
  _SnapshotDatabase(this.photo);

  final Map<String, Object?> photo;

  @override
  Future<Map<String, Object?>> exportSnapshot() async => {
    'projects': <Map<String, Object?>>[],
    'issues': <Map<String, Object?>>[],
    'photos': [photo],
  };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory root;
  late Directory documents;
  late String storedPath;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('jovfx-backup-test-');
    documents = Directory(p.join(root.path, 'current', 'Documents'));
    storedPath = p.join(root.path, 'old', 'Documents', 'site-photo.PNG');
    messenger.setMockMethodCallHandler(pathProvider, (call) async {
      expect(call.method, 'getApplicationDocumentsDirectory');
      return documents.path;
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(pathProvider, null);
    await root.delete(recursive: true);
  });

  Future<void> writePhoto(String path, List<int> bytes) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
  }

  String relocatedPhoto() =>
      p.join(documents.path, 'PhotoReport', 'photos', p.basename(storedPath));

  Future<Map<String, Object?>> exportPhoto(
    Map<String, Object?> snapshotPhoto,
  ) async {
    final backupPath = await BackupService().create(
      _SnapshotDatabase(snapshotPhoto),
    );
    final payload =
        jsonDecode(await File(backupPath).readAsString())
            as Map<String, dynamic>;
    expect(payload['format'], 'photo-report-backup');
    expect(payload['version'], 1);
    final photos = payload['photos'] as List<dynamic>;
    return photos.single as Map<String, Object?>;
  }

  test(
    'backs up a relocated photo before its database path is repaired',
    () async {
      await writePhoto(relocatedPhoto(), const [11, 12, 13]);
      final snapshotPhoto = <String, Object?>{
        'path': storedPath,
        'annotations': '[]',
      };

      final exported = await exportPhoto(snapshotPhoto);

      expect(exported, {
        'data': base64Encode(const [11, 12, 13]),
        'extension': '.PNG',
        'annotations': '[]',
      });
      expect(snapshotPhoto['path'], storedPath);
    },
  );

  test(
    'prefers the original photo when a same-named relocated file exists',
    () async {
      await writePhoto(storedPath, const [21, 22]);
      await writePhoto(relocatedPhoto(), const [31, 32]);

      final exported = await exportPhoto({'path': storedPath});

      expect(base64Decode(exported['data']! as String), [21, 22]);
    },
  );

  test(
    'fails without creating a backup when both photo paths are missing',
    () async {
      await expectLater(
        BackupService().create(_SnapshotDatabase({'path': storedPath})),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            '照片文件缺失，无法完成备份：site-photo.PNG',
          ),
        ),
      );
      final backups = Directory(
        p.join(documents.path, 'PhotoReport', 'Backups'),
      );
      expect(await backups.exists(), isFalse);
    },
  );
}
