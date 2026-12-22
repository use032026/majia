part of 'main.dart';

extension _Batch on _Studio {
  Future<bool> persistBatch() async {
    try {
      await batchStore.save(batch);
      return true;
    } catch (_) {
      if (mounted) {
        message(t('无法保存队列，请检查可用空间。', 'Cannot save queue. Check free space.'));
      }
      return false;
    }
  }

  Future<void> addBatch({Source? item}) async {
    if (busy || queueRunning) return;
    if (batch.length >= BatchStore.limit) {
      message(
        t(
          '队列最多 20 个，请先移除已完成项。',
          'Up to 20 videos. Remove finished items first.',
        ),
      );
      return;
    }
    busy = true;
    try {
      final chosen = item != null ? [item] : await native.pickBatch();
      if (!mounted || chosen.isEmpty) return;
      final room = BatchStore.limit - batch.length;
      var added = 0;
      for (final clip in chosen) {
        if (clip.hls ||
            batch.any((job) => job.source.location == clip.location)) {
          continue;
        }
        if (added >= room) break;
        batch.add(
          BatchItem(
            clip,
            recipe: item == null ? const Recipe() : recipe,
            chosen: item != null,
          ),
        );
        added++;
      }
      await persistBatch();
      if (!mounted) return;
      if (added < chosen.length) {
        message(
          t(
            '跳过重复或超出容量的项目，可在最近任务中查找。',
            'Skipped duplicates or extra items. Check recent tasks.',
          ),
        );
      }
      source = null;
      input = {};
      editing = null;
      go(Stage.batch);
    } catch (e) {
      if (mounted) message(describe(e));
    } finally {
      busy = false;
    }
  }

  Future<void> editItem(BatchItem item) async {
    if (queueRunning || busy) return;
    editing = item;
    await open(item.source);
  }

  Future<void> saveItem() async {
    if (busy || editing == null) return;
    final issue = recipe.issue(input);
    if (issue != null) {
      message(describe(JobIssue(issue)));
      return;
    }
    busy = true;
    editing!
      ..recipe = recipe
      ..error = null
      ..chosen = true;
    await persistBatch();
    busy = false;
    leaveEditor();
  }

  void leaveEditor() {
    editing = null;
    source = null;
    input = {};
    result = {};
    output = null;
    failure = null;
    go(Stage.batch);
  }

  Future<void> modifyBatch(void Function() change) async {
    if (busy || queueRunning) return;
    busy = true;
    change();
    redraw();
    await persistBatch();
    busy = false;
    redraw();
  }

  Future<void> applyToAll() async {
    final selected = await showCupertinoModalPopup<String>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(t('应用到所有未完成项', 'Apply to all unfinished videos')),
        actions: [
          for (final value in ['copy', 'high', 'small', 'target'])
            CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(ctx, value),
              child: Text(modeName(value)),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: Text(t('取消', 'Cancel')),
        ),
      ),
    );
    if (!mounted || selected == null) return;
    final bytes = selected == 'target' ? await enterSize(25000000) : null;
    if (!mounted || selected == 'target' && bytes == null) return;
    await modifyBatch(() {
      for (final item in batch.where((e) => e.output == null)) {
        item.recipe = item.recipe.withMode(selected, bytes: bytes);
        item.error = null;
      }
    });
  }

  Future<void> runBatch() async {
    if (queueRunning || busy || stage != Stage.batch) return;
    queueRunning = true;
    cancelled = false;
    redraw();
    try {
      if (!await persistBatch()) return;
      for (final job in batch) {
        if (!job.ready) continue;
        if (cancelled || !mounted) break;
        activeJob = job;
        fraction = 0;
        pass = 1;
        redraw();
        try {
          final metadata = await native.inspectTrack(
            job.source.location,
            job.recipe.audioIndex,
          );
          if (cancelled || !mounted) break;
          if (tracksOf(metadata).length > 1 && !job.chosen) {
            throw const JobIssue('track');
          }
          final done = await VideoJob(native, store).run(
            job.source,
            metadata,
            job.recipe,
            stopped: () => cancelled || !mounted,
            onPass: onPass,
          );
          job.output = done.path;
          job.error = null;
        } catch (e) {
          if (cancelled || !mounted) break;
          job.error = e is JobIssue
              ? e.code
              : e is PlatformException
              ? e.code
              : 'read';
        }
        if (!await persistBatch()) break;
        redraw();
      }
    } finally {
      activeJob = null;
      queueRunning = false;
      cancelled = false;
      redraw();
    }
  }

  Future<void> pauseBatch() async {
    if (!queueRunning || cancelled) return;
    if (!await confirm(
      t('暂停队列？', 'Pause queue?'),
      t(
        '已完成的成片会保留。继续时会重新处理当前视频。',
        'Completed files are kept. The current video will restart when resumed.',
      ),
      t('暂停', 'Pause'),
    )) {
      return;
    }
    if (!queueRunning || !mounted) return;
    cancelled = true;
    redraw();
    try {
      await native.call('cancel');
    } catch (_) {}
  }

  Future<void> saveBatch() async {
    if (queueRunning || busy) return;
    final files = batch.where((item) => item.output != null).toList();
    if (files.isEmpty ||
        !await confirm(
          t('存入相册？', 'Save to Photos?'),
          t(
            '将另存 ${files.length} 个视频。重复保存会新建副本。',
            'Save ${files.length} videos. Saving again creates duplicates.',
          ),
          t('保存', 'Save'),
        )) {
      return;
    }
    if (!mounted) return;
    busy = true;
    exporting = true;
    redraw();
    var saved = 0;
    try {
      for (final item in files) {
        if (!await native.file('savePhoto', item.output!)) break;
        saved++;
      }
      if (mounted) {
        message(
          t(
            '已存入相册 $saved / ${files.length}',
            'Saved to Photos $saved / ${files.length}',
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        message(
          '${t("已保存", "Saved")} $saved / ${files.length} · ${describe(e)}',
        );
      }
    } finally {
      exporting = false;
      busy = false;
      redraw();
    }
  }

  String modeName(String kind) => switch (kind) {
    'copy' => t('无损重封装', 'Lossless remux'),
    'high' => t('画质优先', 'Higher quality'),
    'small' => t('体积优先', 'Smaller size'),
    _ => t('目标大小', 'Target size'),
  };
  String batchError(String code) => describe(
    const ['budget', 'hdr', 'track', 'missingOutput', 'verify'].contains(code)
        ? JobIssue(code)
        : PlatformException(code: code),
  );

  Widget batchPage() {
    final ready = batch.where((j) => j.ready).length;
    final completed = batch.where((j) => j.output != null).length;
    final failed = batch.length - ready - completed;
    final locked = queueRunning || exporting || busy;
    return stack([
      bar(
        t('批量转换', 'Batch conversion'),
        () => queueRunning ? pauseBatch() : home(),
      ),
      padded([
        card(
          stack([
            label(
              t(
                '已完成 $completed / ${batch.length}',
                'Completed $completed / ${batch.length}',
              ),
              size: 22,
            ),
            space(8),
            LinearProgressIndicator(
              value: batch.isEmpty
                  ? 0
                  : (completed + (activeJob == null ? 0 : fraction)) /
                        batch.length,
              minHeight: 7,
              borderRadius: BorderRadius.circular(6),
            ),
            space(10),
            if (activeJob != null) ...[
              label(activeJob!.source.name, size: 15),
              note(
                '${pass == 2 ? t("调整码率", "Adjusting bitrate") : modeName(activeJob!.recipe.mode)} · ${(fraction * 100).floor()}%',
              ),
            ] else
              note(
                t(
                  '待处理 $ready  ·  需检查 $failed',
                  'Ready $ready  ·  Needs attention $failed',
                ),
              ),
            space(),
            if (queueRunning)
              primary(
                cancelled ? t('正在暂停', 'Pausing') : t('暂停队列', 'Pause queue'),
                cancelled ? null : pauseBatch,
                soft: true,
                key: 'pauseBatch',
              )
            else if (ready > 0)
              primary(
                t('开始处理 $ready 个视频', 'Process $ready videos'),
                locked ? null : runBatch,
                key: 'runBatch',
                icon: CupertinoIcons.play_fill,
              )
            else if (completed > 0)
              primary(
                exporting
                    ? t('正在保存', 'Saving')
                    : t('全部成片存入相册', 'Save results to Photos'),
                locked ? null : saveBatch,
                key: 'saveBatch',
                icon: CupertinoIcons.photo,
              )
            else if (batch.isEmpty)
              primary(
                t('选择多个视频', 'Select videos'),
                locked ? null : () => addBatch(),
                key: 'pickBatch',
                icon: CupertinoIcons.plus,
              ),
            if (batch.isNotEmpty)
              Wrap(
                alignment: WrapAlignment.spaceEvenly,
                children: [
                  if (batch.length < BatchStore.limit)
                    textButton(
                      t('添加视频', 'Add videos'),
                      locked ? null : () => addBatch(),
                      key: 'addBatch',
                      icon: CupertinoIcons.add,
                    ),
                  if (completed < batch.length)
                    textButton(
                      t('统一设置', 'Set mode for all'),
                      locked ? null : applyToAll,
                      key: 'applyBatch',
                      icon: CupertinoIcons.slider_horizontal_3,
                    ),
                ],
              ),
          ]),
        ),
        space(),
        note(
          t(
            '最多 20 个本地视频，按顺序在前台处理。点单项可单独选音轨和调整压缩设置。',
            'Up to 20 local videos, processed one at a time in the foreground. Tap a video to adjust audio or size.',
          ),
        ),
        if (completed > 0 && ready > 0 && !locked)
          textButton(
            t('保存已完成的视频', 'Save completed videos'),
            saveBatch,
            key: 'saveBatch',
          ),
        for (final (i, item) in batch.indexed) ...[
          space(10),
          batchRow(i, item, locked),
        ],
        if (batch.isNotEmpty && !locked)
          textButton(
            t('清空队列', 'Clear queue'),
            () async {
              if (await confirm(
                t('清空队列？', 'Clear queue?'),
                t(
                  '移除所有队列设置，素材和成片仍在最近任务中。',
                  'Items and results remain available in Recent tasks.',
                ),
                t('清空', 'Clear'),
                destructive: true,
              )) {
                await modifyBatch(batch.clear);
              }
            },
            key: 'clearBatch',
            danger: true,
          ),
      ]),
    ]);
  }

  Widget batchRow(int index, BatchItem job, bool locked) {
    final done = job.output != null;
    final target = job.recipe.mode == 'target';
    final title = done
        ? File(job.output!).uri.pathSegments.last
        : job.source.name;
    final error = job.error;
    return card(
      stack([
        ListTile(
          contentPadding: EdgeInsets.zero,
          key: Key('job$index'),
          leading: Icon(
            done
                ? CupertinoIcons.check_mark_circled_solid
                : error != null
                ? CupertinoIcons.exclamationmark_circle
                : CupertinoIcons.film,
            color: error != null ? colors.error : colors.primary,
          ),
          title: label(title, size: 15),
          subtitle: note(
            done
                ? t('成片 · 预览与保存', 'Output · Preview and save')
                : target
                ? fileSize(job.recipe.targetBytes)
                : modeName(job.recipe.mode),
          ),
          trailing: const Icon(CupertinoIcons.chevron_forward, size: 17),
          onTap: locked
              ? null
              : () async {
                  if (done) {
                    viewingJob = job;
                    await open(Source(title, job.output!));
                  } else {
                    await editItem(job);
                  }
                },
        ),
        if (error != null)
          label(batchError(error), size: 14, color: colors.error),
        if (done && target)
          FutureBuilder<int>(
            future: File(job.output!).length(),
            builder: (_, snap) {
              if (!snap.hasData) return const SizedBox.shrink();
              return note(targetStatus(job.recipe.targetBytes, snap.data!));
            },
          ),
        if (!locked)
          Wrap(
            alignment: WrapAlignment.end,
            children: [
              if (error != null)
                textButton(
                  t('重新排队', 'Requeue'),
                  () => modifyBatch(() => job.error = null),
                  key: 'retry$index',
                ),
              textButton(
                t('移除', 'Remove'),
                () => modifyBatch(() => batch.remove(job)),
                key: 'remove$index',
                danger: true,
              ),
            ],
          ),
      ]),
      pad: 12,
      stroke: activeJob == job ? colors.primary : null,
    );
  }
}
