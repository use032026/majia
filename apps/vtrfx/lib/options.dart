part of 'main.dart';

class _SizeDialog extends StatefulWidget {
  const _SizeDialog(this.zh, this.bytes);
  final bool zh;
  final int bytes;
  @override
  State<_SizeDialog> createState() => _SizeDialogState();
}

class _SizeDialogState extends State<_SizeDialog> {
  late final controller = TextEditingController(
    text: (widget.bytes / 1000000)
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'\.?0+$'), ''),
  );
  bool invalid = false;
  @override
  void initState() {
    super.initState();
    controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: controller.text.length,
    );
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void submit() {
    final bytes = SizePlan.parse(controller.text);
    if (bytes == null) {
      setState(() => invalid = true);
      return;
    }
    Navigator.pop(context, bytes);
  }

  @override
  Widget build(BuildContext context) {
    final zh = widget.zh;
    return CupertinoAlertDialog(
      title: Text(zh ? '目标大小（MB）' : 'Target size (MB)'),
      content: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: CupertinoTextField(
              key: const Key('sizeEntry'),
              controller: controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => submit(),
              maxLength: 9,
              suffix: const Padding(
                padding: EdgeInsets.only(right: 10),
                child: Text('MB'),
              ),
            ),
          ),
          Text(
            invalid
                ? (zh
                      ? '输入 0.1 至 50000，最多两位小数。'
                      : 'Use 0.1–50000 with up to two decimal places.')
                : zh
                ? '按每个视频计算，尽量控制在目标内。'
                : 'Applied per video. Final sizes may vary.',
            style: TextStyle(color: invalid ? CupertinoColors.systemRed : null),
          ),
        ],
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(context),
          child: Text(zh ? '取消' : 'Cancel'),
        ),
        CupertinoDialogAction(
          key: const Key('sizeOK'),
          onPressed: submit,
          isDefaultAction: true,
          child: Text(zh ? '确定' : 'Done'),
        ),
      ],
    );
  }
}

extension _Options on _Studio {
  Future<int?> enterSize(int bytes) => showCupertinoDialog<int>(
    context: context,
    builder: (_) => _SizeDialog(zh, bytes),
  );
  Future<void> setTarget() async {
    final value = await enterSize(targetBytes);
    if (!mounted || value == null) return;
    targetBytes = value;
    chooseMode('target');
  }

  String targetStatus(int goal, int actual) {
    final name = fileSize(goal);
    if (actual <= goal) return t('已达到 $name 目标', 'Within $name target');
    final excess = fileSize(actual - goal);
    return t('比目标 $name 多 $excess', 'Over $name target by $excess');
  }

  Widget targetPanel() {
    final plan = SizePlan.from(input, targetBytes, audioIndex);
    final selected = mode == 'target';
    return card(
      stack([
        ListTile(
          key: const Key('target'),
          contentPadding: EdgeInsets.zero,
          title: label(t('目标大小', 'Target size'), size: 16),
          subtitle: note(
            selected
                ? fileSize(targetBytes)
                : t('自定义每个视频的 MB 数', 'Set a size in MB per video'),
          ),
          leading: Icon(CupertinoIcons.speedometer, color: colors.primary),
          trailing: Icon(
            selected
                ? CupertinoIcons.check_mark_circled_solid
                : CupertinoIcons.chevron_forward,
            color: colors.primary,
          ),
          onTap: setTarget,
        ),
        if (selected && plan.valid)
          note(
            t(
              '预计视频码率 ${(plan.videoBitrate / 1000).round()} kbps。超出目标会再尝试一次，实际大小以成片为准。',
              'Estimated video bitrate ${(plan.videoBitrate / 1000).round()} kbps. One retry if oversized. Final size may vary.',
            ),
          ),
        if (selected && !plan.valid)
          label(
            describe(const JobIssue('budget')),
            size: 14,
            color: colors.error,
          ),
      ]),
      pad: 12,
      stroke: selected ? colors.primary : null,
      background: selected ? colors.primaryContainer : null,
    );
  }

  String trackLabel(Fields item) {
    final index = (item['index'] as int) + 1;
    final detail = item['label'] ?? 'AAC';
    return t('音轨 $index · $detail', 'Track $index · $detail');
  }

  Future<void> pickTrack() async {
    final selected = await showCupertinoModalPopup<int>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(t('选择保留的音轨', 'Audio track to keep')),
        message: Text(
          t(
            '成片只保留选中的一路，原片不受影响。',
            'Only this track is included in the result. The source is unchanged.',
          ),
        ),
        actions: [
          for (final track in tracksOf(input))
            CupertinoActionSheetAction(
              key: Key("track${track['index']}"),
              onPressed: () => Navigator.pop(ctx, track['index']),
              isDefaultAction: track['index'] == audioIndex,
              child: Text(trackLabel(track)),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: Text(t('取消', 'Cancel')),
        ),
      ),
    );
    if (!mounted || selected == null || selected == audioIndex) return;
    audioIndex = selected;
    await inspect();
  }

  Widget trackPanel() {
    final tracks = tracksOf(input);
    final track = tracks
        .where((item) => item['index'] == audioIndex)
        .firstOrNull;
    return card(
      stack([
        ListTile(
          key: const Key('audioTracks'),
          contentPadding: EdgeInsets.zero,
          leading: Icon(CupertinoIcons.music_note_2, color: colors.primary),
          title: label(t('保留的音轨', 'Keep audio track'), size: 16),
          subtitle: note(
            track == null ? t('选择音轨', 'Select track') : trackLabel(track),
          ),
          trailing: const Icon(CupertinoIcons.chevron_down, size: 18),
          onTap: pickTrack,
        ),
        note(
          t(
            '原片有 ${tracks.length} 条音轨，成片只保留选中这条。',
            'The output keeps only this track out of ${tracks.length}.',
          ),
        ),
      ]),
      pad: 12,
    );
  }

  Widget togglePanel(
    String title,
    String desc,
    bool value,
    ValueChanged<bool> change,
    String key,
  ) => card(
    stack([
      Row(
        children: [
          Expanded(child: label(title, size: 16)),
          CupertinoSwitch(
            key: Key(key),
            value: value,
            onChanged: change,
            activeTrackColor: colors.primary,
          ),
        ],
      ),
      space(6),
      note(desc),
    ]),
  );
  Widget backgroundOptions() {
    final n = input['saved'] ?? 0;
    return stack([
      space(),
      if (n > 0 || paused) ...[
        label(
          t('已保存 $n 个分片，可继续下载。', 'Saved $n segments. Ready to resume.'),
          size: 15,
          color: colors.primary,
        ),
        space(8),
      ],
      togglePanel(
        t('切到后台继续下载', 'Continue in background'),
        t(
          '受系统时间限制。中断后重新打开同一清单可续传，已完成分片最多保留 7 天。',
          'Subject to system limits. Reopen the same playlist to resume. Segments are kept for up to 7 days.',
        ),
        background,
        (v) {
          background = v;
          redraw();
        },
        'background',
      ),
    ]);
  }

  void goBack() {
    if (busy) return;
    switch (stage) {
      case Stage.home:
        return;
      case Stage.settings:
      case Stage.config:
      case Stage.error:
        home();
      case Stage.intro:
        if (replay) {
          replay = false;
          go(Stage.settings);
        }
      case Stage.working:
      case Stage.inspect:
        stop();
      case Stage.done:
        if (restoring) {
          home();
        } else {
          go(Stage.config);
        }
      case Stage.batch:
        if (queueRunning) {
          pauseBatch();
        } else {
          home();
        }
    }
  }
}
