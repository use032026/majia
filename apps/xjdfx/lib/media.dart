import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import 'media/files.dart';
import 'media/markup.dart';
import 'media/recovered_photo.dart';
import 'model.dart';
import 'store.dart';
import 'ui.dart';

String photoStage(BuildContext context, int stage) => switch (stage) {
  1 => tr(context, '维修中', 'Repair'),
  2 => tr(context, '交付', 'Handover'),
  _ => tr(context, '接机', 'Intake'),
};

class EvidencePanel extends StatefulWidget {
  const EvidencePanel({
    super.key,
    required this.store,
    required this.ticket,
    required this.onChanged,
    this.stage = 0,
  });

  final Store store;
  final RowData ticket;
  final ValueChanged<RowData> onChanged;
  final int stage;

  @override
  State<EvidencePanel> createState() => _EvidencePanelState();
}

class _EvidencePanelState extends State<EvidencePanel> {
  late int _stage = widget.stage;
  bool _busy = false;
  int _page = 0;

  @override
  void didUpdateWidget(EvidencePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stage != widget.stage) _stage = widget.stage;
  }

  String _t(String zh, String en) => tr(context, zh, en);
  File _file(String name) => mediaFile(widget.store.media, name);

  void _update(String key, List<RowData> rows) {
    widget.onChanged({...widget.ticket, key: rows});
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await operation();
    } on PlatformException catch (e) {
      if (!mounted) return;
      final camera = e.code.toLowerCase().contains('camera');
      toast(
        context,
        camera
            ? _t(
                '相机不可用。请检查系统权限，或从相册选取。',
                'Camera unavailable. Check permission or pick a photo.',
              )
            : _t(
                '无法访问，请检查权限或改用其他来源。',
                'Access unavailable. Check permissions or try another source.',
              ),
      );
    } catch (_) {
      if (mounted) {
        toast(
          context,
          _t(
            '操作未完成，请检查文件格式和可用空间后重试。',
            'Check the file format and available storage, then try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addPhoto(ImageSource source) async {
    final picker = ImagePicker();
    final id = widget.ticket.s('id');
    final number = widget.ticket.s('number');
    final stage = _stage;
    bool sameTarget() =>
        mounted &&
        widget.ticket.s('id') == id &&
        widget.ticket.s('number') == number &&
        _stage == stage;
    bool canReview() =>
        sameTarget() &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        !AppPrivacy.lockedOf(context) &&
        ModalRoute.of(context)?.isCurrent == true;

    XFile? recovered;
    if (Platform.isAndroid) {
      // A new picker request would overwrite any interrupted Android result.
      recovered = await recoveredPhoto.check(picker);
      if (!mounted || !canReview()) return;
      if (recovered != null) {
        final target = [
          number.isEmpty ? _t('当前草稿', 'Current draft') : number,
          deviceName(context, widget.ticket),
          photoStage(context, stage),
        ].where((s) => s.isNotEmpty).join(' · ');
        final choice = await reviewRecoveredPhoto(context, recovered, target);
        if (choice == null || !canReview() || !recoveredPhoto.take(recovered))
          return;
        if (choice == RecoveryChoice.discard) {
          await releasePickedFile(recovered.path);
          return;
        }
      }
    }
    final picked =
        recovered ??
        await picker.pickImage(source: source, requestFullMetadata: false);
    if (picked == null) return;
    final original = '${uid()}.${safeExtension(picked.name)}';
    final thumb = '${uid()}.png';
    try {
      await File(picked.path).copy(_file(original).path);
      await writeThumbnail(_file(original), _file(thumb));
      if (!mounted || (Platform.isAndroid && !sameTarget())) return;
      final photo = <String, dynamic>{
        'id': uid(),
        'stage': _stage,
        'original': original,
        'thumb': thumb,
        'createdAt': now(),
        'marks': [],
        'exported': false,
      };
      _page = 0;
      _update('photos', [...widget.ticket.rows('photos'), photo]);
    } finally {
      await releasePickedFile(picked.path);
    }
  }

  Future<void> _attach() async {
    final result = await FilePicker.pickFiles();
    if (result == null) return;
    final picked = result.files.single;
    final path = picked.path;
    if (path == null) throw const FormatException();
    final file = '${uid()}.${safeExtension(picked.name)}';
    try {
      await File(path).copy(_file(file).path);
      if (!mounted) return;
      _update('attachments', [
        ...widget.ticket.rows('attachments'),
        {
          'id': uid(),
          'original': file,
          'name': picked.name,
          'createdAt': now(),
        },
      ]);
    } finally {
      await releasePickedFile(path);
    }
  }

  Future<void> _delete(String key, RowData row) async {
    final photo = key == 'photos';
    final message = photo
        ? row.flag('exported')
              ? _t(
                  '这张照片曾用于导出。删除原图和标记不会影响已导出的文件。',
                  'This photo has been exported. Removing it and its edits will not change existing exports.',
                )
              : _t(
                  '这张照片尚无导出记录。将同时移除原图和标记。',
                  'No export recorded. Both the original and the edits will be removed.',
                )
        : row.s('name');
    if (!await confirm(
          context,
          photo ? _t('删除照片？', 'Delete photo?') : _t('删除附件？', 'Delete file?'),
          message,
          destructive: true,
        ) ||
        !mounted)
      return;
    _update(
      key,
      widget.ticket.rows(key).where((r) => r['id'] != row['id']).toList(),
    );
  }

  Future<void> _fileMenu(RowData row) async {
    final action = await choose(context, row.s('name'), {
      'save': _t('保存到文件', 'Save to Files'),
      'delete': _t('删除附件', 'Delete file'),
    }, destructive: 'delete');
    if (!mounted) return;
    if (action == 'delete') {
      await _delete('attachments', row);
    } else if (action == 'save') {
      final success = await saveLocalFile(
        row.s('name'),
        await _file(row.s('original')).readAsBytes(),
      );
      if (mounted && success) toast(context, _t('附件已保存', 'File saved'));
    }
  }

  Future<String?> _stageMenu() => choose(context, _t('照片阶段', 'Photo stage'), {
    for (var i = 0; i < 3; i++) '$i': photoStage(context, i),
  });

  Future<void> _photoMenu(RowData row) async {
    final choice = await choose(
      context,
      [
        _t('照片', 'Photo'),
        photoStage(context, row.i('stage')),
        row.s('caption'),
      ].where((s) => s.isNotEmpty).join(' · '),
      {
        'view': _t('放大查看', 'Zoom in'),
        'edit': _t('标记照片', 'Annotate'),
        'caption': _t('编辑说明', 'Edit caption'),
        'stage': _t('修改阶段', 'Change stage'),
        'delete': _t('删除照片', 'Delete photo'),
      },
      destructive: 'delete',
    );
    if (!mounted) return;
    RowData? updated;
    switch (choice) {
      case 'view':
        final source = row.s('edited').isEmpty
            ? row.s('original')
            : row.s('edited');
        await push<void>(
          context,
          Scaffold(
            appBar: AppBar(title: Text(photoStage(context, row.i('stage')))),
            backgroundColor: Colors.black,
            body: SafeArea(
              child: Column(
                children: [
                  Expanded(
                    child: InteractiveViewer(
                      maxScale: 8,
                      child: Center(
                        child: Image.file(
                          _file(source),
                          cacheWidth: 2048,
                          errorBuilder: (_, _, _) => const Icon(
                            Icons.broken_image_outlined,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (row.s('caption').isNotEmpty)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.sizeOf(context).height * .25,
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          row.s('caption'),
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      case 'edit':
        updated = await push<RowData>(
          context,
          PhotoEditor(directory: widget.store.media, photo: row),
        );
      case 'caption':
        final caption = await prompt(
          context,
          _t('照片说明', 'Photo caption'),
          value: row.s('caption'),
          multiline: true,
        );
        if (caption != null) updated = {...row, 'caption': caption.trim()};
      case 'stage':
        final stage = await _stageMenu();
        if (stage != null) updated = {...row, 'stage': int.parse(stage)};
      case 'delete':
        await _delete('photos', row);
    }
    if (!mounted || updated == null) return;
    _update('photos', [
      for (final photo in widget.ticket.rows('photos'))
        if (photo['id'] == row['id']) updated else photo,
    ]);
  }

  Widget _tile(RowData photo) {
    final colors = Theme.of(context).colorScheme;
    final caption = photo.s('caption');
    return Semantics(
      button: true,
      label: _t('查看或标记照片', 'View or annotate photo'),
      child: InkWell(
        onTap: () => _run(() => _photoMenu(photo)),
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: AspectRatio(
                aspectRatio: 1.14,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: colors.surfaceContainerHighest),
                    Image.file(
                      _file(photo.s('thumb')),
                      fit: BoxFit.cover,
                      cacheWidth: 320,
                      errorBuilder: (_, _, _) =>
                          const Icon(Icons.broken_image_outlined),
                    ),
                    if (photo.s('edited').isNotEmpty)
                      const Positioned(
                        top: 6,
                        right: 6,
                        child: CircleAvatar(
                          backgroundColor: Colors.black54,
                          radius: 13,
                          child: Icon(
                            Icons.draw_rounded,
                            size: 15,
                            color: Colors.white,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              [
                photoStage(context, photo.i('stage')),
                if (caption.isNotEmpty) caption,
              ].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final photos = widget.ticket.rows('photos');
    final attachments = widget.ticket.rows('attachments');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text(
              _t('验机照片', 'Device photos'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            TextButton.icon(
              onPressed: _busy
                  ? null
                  : () async {
                      final result = await _stageMenu();
                      if (mounted && result != null)
                        setState(() => _stage = int.parse(result));
                    },
              icon: const Icon(Icons.expand_more_rounded),
              label: Text(photoStage(context, _stage)),
            ),
          ],
        ),
        Text(
          _t(
            '记录外观与损伤，轻点缩略图添加标记。',
            'Capture damage or condition. Tap a photo to mark it up.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final (source, icon, label) in [
              (
                ImageSource.camera,
                Icons.photo_camera_outlined,
                _t('拍照', 'Camera'),
              ),
              (ImageSource.gallery, Icons.image_outlined, _t('相册', 'Photos')),
            ])
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _run(() => _addPhoto(source)),
                icon: Icon(icon, size: 19),
                label: Text(label),
              ),
            TextButton.icon(
              onPressed: _busy ? null : () => _run(_attach),
              icon: const Icon(Icons.attach_file, size: 19),
              label: Text(_t('附件', 'Attach')),
            ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
        if (photos.isNotEmpty) ...[
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = (constraints.maxWidth / 102).floor().clamp(2, 5);
              final width =
                  (constraints.maxWidth - 9 * (columns - 1)) / columns;
              final count = columns * 3;
              final pages = (photos.length / count).ceil();
              final page = _page.clamp(0, pages - 1);
              final pagePhotos = photos.reversed.skip(page * count).take(count);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 10,
                    children: [
                      for (final photo in pagePhotos)
                        SizedBox(width: width, child: _tile(photo)),
                    ],
                  ),
                  if (pages > 1)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton(
                          tooltip: _t('上一页', 'Previous page'),
                          onPressed: page < 1
                              ? null
                              : () => setState(() => _page = page - 1),
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        Flexible(
                          child: Text(
                            '${page + 1} / $pages',
                            textAlign: TextAlign.center,
                          ),
                        ),
                        IconButton(
                          tooltip: _t('下一页', 'Next page'),
                          onPressed: page + 1 >= pages
                              ? null
                              : () => setState(() => _page = page + 1),
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      ],
                    ),
                ],
              );
            },
          ),
        ],
        for (final attachment in attachments)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.insert_drive_file_outlined),
            title: Text(attachment.s('name')),
            trailing: const Icon(Icons.more_horiz_rounded),
            onTap: _busy ? null : () => _run(() => _fileMenu(attachment)),
          ),
      ],
    );
  }
}
