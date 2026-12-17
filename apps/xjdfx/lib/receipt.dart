import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import 'media.dart';
import 'media/files.dart';
import 'media/render.dart';
import 'media/slip.dart';
import 'model.dart';
import 'store.dart';
import 'ui.dart';

class ReceiptPage extends StatefulWidget {
  const ReceiptPage({
    super.key,
    required this.store,
    required this.ticket,
    this.initialKind = 0,
  });

  final Store store;
  final RowData ticket;
  final int initialKind;

  @override
  State<ReceiptPage> createState() => _ReceiptPageState();
}

class _ReceiptPageState extends State<ReceiptPage> {
  late int _kind = widget.initialKind;
  final _issuedAt = now();
  bool _name = true;
  bool _phone = false;
  bool _serial = false;
  final _photos = <String>{};
  SlipRenderer? _renderer;
  double _progress = 0;
  bool _cancelled = false;

  RowData get _ticket => widget.ticket;
  String _t(String zh, String en) => tr(context, zh, en);

  @override
  void dispose() {
    _renderer?.cancel();
    super.dispose();
  }

  void _recordUse() {
    if (_photos.isEmpty) return;
    // An unconfirmed handover preview may have form-only edits. Never write
    // those edits or a stale history back when recording a successful export.
    final latest = widget.store.ticket(_ticket.s('id'));
    if (latest == null || latest.s('deletedAt').isNotEmpty) return;
    var changed = false;
    for (final photo in latest.rows('photos')) {
      if (_photos.contains(photo.s('id')) && !photo.flag('exported')) {
        photo['exported'] = true;
        changed = true;
      }
    }
    if (changed) {
      widget.store.save(
        latest,
        type: 'photo',
        content: _t('照片已用于单据', 'Photos used in receipt'),
      );
    }
  }

  Future<void> _export(List<SlipLine> lines) async {
    if (_renderer != null) return;
    final result = await choose(context, receiptKind(context, _kind), {
      'save_pdf': _t('保存 PDF', 'Save PDF'),
      'save_png': _t('保存长图', 'Save long image'),
      'share_pdf': _t('分享 PDF', 'Share PDF'),
      'share_png': _t('分享长图', 'Share long image'),
      'print': _t('打印', 'Print'),
    });
    if (!mounted || result == null) return;
    final pdf = !result.endsWith('png');
    final name =
        '${_ticket.s("number")}-${['Intake', 'Estimate', 'Handover'][_kind]}.${pdf ? 'pdf' : 'png'}';
    final renderer = SlipRenderer(
      directory: widget.store.media,
      asPdf: pdf,
      progress: (n) {
        if (mounted) setState(() => _progress = n);
      },
    );
    setState(() {
      _progress = 0;
      _cancelled = false;
      _renderer = renderer;
    });
    try {
      await WidgetsBinding.instance.endOfFrame;
      final bytes = await renderer.render(lines);
      if (!mounted || _cancelled) return;
      final success = await switch (result) {
        'print' => Printing.layoutPdf(
          name: name,
          dynamicLayout: false,
          onLayout: (_) => bytes,
        ),
        'share_pdf' || 'share_png' => shareLocalFile(context, name, bytes),
        _ => saveLocalFile(name, bytes),
      };
      if (!mounted || !success) return;
      try {
        _recordUse();
        toast(context, _t('单据已导出', 'Receipt exported'));
      } catch (_) {
        toast(
          context,
          _t(
            '导出完成，未能更新照片使用记录。',
            'Exported, but photo usage could not be recorded.',
          ),
        );
      }
    } on CancelledExport {
      // No document was handed off.
    } catch (_) {
      if (mounted) {
        toast(
          context,
          _t(
            '无法导出。请检查所选照片、存储空间和系统服务后重试。',
            'Could not export. Check the selected photos, storage and system services.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _renderer = null);
    }
  }

  Widget _toggle(String label, bool value, ValueChanged<bool> onChange) =>
      FilterChip(selected: value, label: Text(label), onSelected: onChange);

  Widget _photoPicker(List<RowData> photos) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              _t(
                '照片与说明 · ${_photos.length}',
                'Photos & captions · ${_photos.length}',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            TextButton(
              onPressed: () => setState(() {
                if (_photos.length == photos.length) {
                  _photos.clear();
                } else {
                  _photos.addAll(photos.map((row) => row.s('id')));
                }
              }),
              child: Text(
                _photos.length == photos.length
                    ? _t('全不选', 'Clear')
                    : _t('全选', 'Select all'),
              ),
            ),
          ],
        ),
        SizedBox(
          height: 76,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: photos.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final row = photos[index];
              return Semantics(
                selected: _photos.contains(row.s('id')),
                button: true,
                label: [
                  photoStage(context, row.i('stage')),
                  row.s('caption'),
                ].join(' '),
                child: InkWell(
                  onTap: () => setState(() {
                    final id = row.s('id');
                    if (!_photos.remove(id)) _photos.add(id);
                  }),
                  borderRadius: BorderRadius.circular(12),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: SizedBox.square(
                      dimension: 76,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ColoredBox(color: colors.surfaceContainerHighest),
                          Image.file(
                            mediaFile(widget.store.media, row.s('thumb')),
                            cacheWidth: 176,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) =>
                                const Icon(Icons.broken_image_outlined),
                          ),
                          Positioned(
                            right: 4,
                            top: 4,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _photos.contains(row.s('id'))
                                    ? blue
                                    : Colors.black38,
                              ),
                              child: Icon(
                                _photos.contains(row.s('id'))
                                    ? Icons.check_circle_outline
                                    : Icons.circle_outlined,
                                size: 22,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _preview(List<SlipLine> lines) => DecoratedSliver(
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      boxShadow: const [
        BoxShadow(
          color: Color(0x0c11264b),
          blurRadius: 12,
          offset: Offset(0, 3),
        ),
      ],
    ),
    sliver: SliverPadding(
      padding: const EdgeInsets.all(22),
      sliver: SliverList.builder(
        itemCount: lines.length,
        itemBuilder: (context, index) {
          final line = lines[index];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (index == 0) ...[
                const Align(
                  alignment: Alignment.centerLeft,
                  child: SizedBox(
                    height: 4,
                    width: 44,
                    child: ColoredBox(color: blue),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (line.kind == LineKind.section)
                const Divider(height: 24, color: Color(0xffcfd8e7)),
              if (line.kind == LineKind.photo)
                Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 8),
                  child: line.photo.isEmpty
                      ? _missingPhoto()
                      : Image.file(
                          mediaFile(widget.store.media, line.photo),
                          cacheWidth: 820,
                          height: 220,
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => _missingPhoto(),
                        ),
                ),
              Padding(
                padding: EdgeInsets.only(
                  bottom: line.kind == LineKind.item ? 2 : 6,
                ),
                child: Text.rich(line.span()),
              ),
            ],
          );
        },
      ),
    ),
  );

  Widget _missingPhoto() => Text(
    _t('照片缺失，请取消选择。', 'Unavailable photo. Deselect to export.'),
    style: const TextStyle(color: Color(0xffa42317)),
  );

  Widget _overlay() {
    return Positioned.fill(
      child: Stack(
        children: [
          const ModalBarrier(dismissible: false, color: Colors.black45),
          Center(
            child: SingleChildScrollView(
              child: Container(
                constraints: const BoxConstraints(maxWidth: 320),
                margin: const EdgeInsets.all(24),
                child: panel(context, [
                  Text(
                    _progress == 1
                        ? _t('等待系统操作', 'Waiting for system action')
                        : _t('正在生成单据', 'Preparing document'),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  LinearProgressIndicator(value: _progress),
                  const SizedBox(height: 6),
                  Text(
                    '${(_progress * 100).round()}%',
                    textAlign: TextAlign.center,
                  ),
                  if (_progress != 1)
                    TextButton(
                      onPressed: _cancelled
                          ? null
                          : () {
                              _renderer?.cancel();
                              setState(() => _cancelled = true);
                            },
                      child: Text(
                        _cancelled
                            ? _t('正在取消', 'Cancelling')
                            : _t('取消', 'Cancel'),
                      ),
                    ),
                ], padding: 20),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lines = receiptLines(
      context,
      _ticket,
      widget.store.settings,
      kind: _kind,
      issuedAt: _issuedAt,
      customer: _name,
      phone: _phone,
      serial: _serial,
      selected: _photos,
    );
    final photos = _ticket.rows('photos');
    return PopScope(
      canPop: _renderer == null,
      child: Stack(
        children: [
          Scaffold(
            appBar: AppBar(title: Text(_t('单据预览', 'Receipt preview'))),
            bottomNavigationBar: actionBar(
              context,
              primary(
                _t('导出与打印', 'Export or print'),
                _renderer == null ? () => _export(lines) : null,
                icon: Icons.ios_share_rounded,
              ),
            ),
            body: centered(
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 8),
                          CupertinoSlidingSegmentedControl<int>(
                            groupValue: _kind,
                            children: {
                              for (var i = 0; i < 3; i++)
                                i: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 7,
                                  ),
                                  child: Text(
                                    receiptKind(context, i),
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurface,
                                    ),
                                  ),
                                ),
                            },
                            onValueChanged: (i) {
                              if (i != null) setState(() => _kind = i);
                            },
                          ),
                          const SizedBox(height: 14),
                          panel(context, [
                            Text(
                              _t('单据包含的信息', 'What to include'),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            if (_ticket.s('customer').isNotEmpty ||
                                _ticket.s('phone').isNotEmpty ||
                                _ticket.s('serial').isNotEmpty ||
                                _ticket.s('imei').isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                ),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  children: [
                                    if (_ticket.s('customer').isNotEmpty)
                                      _toggle(
                                        _t('客户姓名', 'Customer'),
                                        _name,
                                        (v) => setState(() => _name = v),
                                      ),
                                    if (_ticket.s('phone').isNotEmpty)
                                      _toggle(
                                        _t('电话', 'Phone'),
                                        _phone,
                                        (v) => setState(() => _phone = v),
                                      ),
                                    if (_ticket.s('serial').isNotEmpty ||
                                        _ticket.s('imei').isNotEmpty)
                                      _toggle(
                                        _t('编号与 IMEI', 'Serial & IMEI'),
                                        _serial,
                                        (v) => setState(() => _serial = v),
                                      ),
                                  ],
                                ),
                              ),
                            Text(
                              _t(
                                '仅导出预览内容。请检查描述和照片中的个人信息。',
                                'Only the preview is exported. Check descriptions and photos for personal information.',
                              ),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            if (photos.isNotEmpty) _photoPicker(photos),
                          ]),
                          const SizedBox(height: 14),
                        ],
                      ),
                    ),
                    _preview(lines),
                    const SliverToBoxAdapter(child: SizedBox(height: 20)),
                  ],
                ),
              ),
            ),
          ),
          if (_renderer != null)
            Material(
              type: MaterialType.transparency,
              child: Stack(children: [_overlay()]),
            ),
        ],
      ),
    );
  }
}
