part of 'main.dart';

class _Studio extends State<Studio> with WidgetsBindingObserver {
  late final segments = SegmentCache(
    Directory('${store.imports.path}/.segments'),
  );
  late final hls = HlsEngine(cache: segments);
  late final batchStore = BatchStore(store);
  List<BatchItem> batch = [];
  BatchItem? editing, activeJob, viewingJob;
  bool queueRunning = false,
      exporting = false,
      background = false,
      paused = false;
  int pass = 1, resumable = 0, audioIndex = 0, targetBytes = 25000000;
  bool toneMap = false;
  Recipe get recipe => Recipe(
    mode: mode,
    audioIndex: audioIndex,
    toneMap: toneMap,
    targetBytes: targetBytes,
  );
  void redraw() {
    if (mounted) setState(() {});
  }

  void onPass(int value) {
    pass = value;
    fraction = 0;
    redraw();
  }

  late Stage stage;
  bool replay = false, busy = false, cancelled = false, restoring = false;
  Source? source;
  String? directorySource, output;
  List<Source> recent = [];
  Fields input = {}, result = {};
  Object? failure;
  double fraction = 0;
  int variant = 0;
  String mode = 'copy';
  Native get native => widget.native;
  TempStore get store => widget.store;
  Preferences get prefs => widget.prefs;
  bool get zh => Localizations.localeOf(context).languageCode == 'zh';
  String t(String cn, String en) => zh ? cn : en;
  String get address => directorySource ?? source!.location;
  bool get merging => source?.hls ?? false;
  bool get running => stage == Stage.working || stage == Stage.inspect;
  @override
  void initState() {
    super.initState();
    stage = prefs.ready ? Stage.home : Stage.intro;
    WidgetsBinding.instance.addObserver(this);
    native.listen(
      updateProgress,
      onInbox: refresh,
      onExpiry: () {
        if (stage == Stage.working && merging && background) pauseTransfer();
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && prefs.ready) refresh();
    });
  }

  @override
  void dispose() {
    hls.cancel();
    WidgetsBinding.instance.removeObserver(this);
    Native.channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && stage == Stage.home) refresh();
  }

  void chooseMode(String next) => setState(() => mode = next);
  void go(Stage next) {
    if (mounted) setState(() => stage = next);
  }

  void updateProgress(double value) {
    if (mounted && (stage == Stage.working || queueRunning) && !cancelled) {
      setState(() => fraction = value.clamp(0, 1));
    }
  }

  void message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<bool> confirm(
    String title,
    String detail,
    String action, {
    bool destructive = false,
  }) async {
    return await showCupertinoDialog<bool>(
          context: context,
          builder: (ctx) => CupertinoAlertDialog(
            title: Text(title),
            content: Text(detail),
            actions: [
              CupertinoDialogAction(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(t('取消', 'Cancel')),
              ),
              CupertinoDialogAction(
                isDestructiveAction: destructive,
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> preferences({
    String? language,
    ThemeMode? theme,
    bool? seen,
  }) async {
    if (busy) return;
    busy = true;
    try {
      await prefs.change(locale: language, mode: theme, seen: seen);
      if (!mounted) return;
      if (seen == true) {
        go(Stage.home);
      }
    } catch (_) {
      message(
        t('设置未能保存，请检查剩余空间。', 'Could not save settings. Check free storage.'),
      );
    } finally {
      busy = false;
    }
    if (mounted && stage == Stage.home) await refresh();
  }

  Future<void> refresh() async {
    if (!mounted ||
        busy ||
        stage != Stage.home ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    busy = true;
    try {
      final items = await store.pending();
      final restored = await batchStore.load();
      final partials = await segments.pruneAndCount();
      if (!mounted || stage != Stage.home) return;
      setState(() {
        recent = items;
        batch = restored;
        resumable = partials;
      });
      final shared = await native.pick('inbox');
      if (!mounted || stage != Stage.home) return;
      if (shared != null) {
        busy = false;
        await open(shared);
        return;
      }
    } catch (e) {
      if (mounted) message(describe(e));
    } finally {
      busy = false;
    }
  }

  Future<void> home() async {
    if (busy || stage == Stage.working || queueRunning) return;
    if (editing != null || viewingJob != null) {
      viewingJob = null;
      leaveEditor();
      return;
    }
    if (directorySource != null) {
      try {
        await native.call('releaseFolder');
      } catch (_) {}
    }
    directorySource = null;
    hls.authorizedOrigin = null;
    source = null;
    output = null;
    input = {};
    result = {};
    failure = null;
    restoring = false;
    background = false;
    paused = false;
    go(Stage.home);
    await refresh();
  }

  Future<void> pick(String kind) async {
    if (busy) return;
    busy = true;
    try {
      final item = kind == 'url'
          ? await showCupertinoDialog<Source>(
              context: context,
              builder: (_) => _LinkInput(zh),
            )
          : await native.pick(kind);
      if (!mounted || item == null) return;
      busy = false;
      await open(item);
    } catch (e) {
      if (mounted) message(describe(e));
    } finally {
      busy = false;
    }
  }

  Future<bool> network(String origin) => confirm(
    t('读取网络清单？', 'Load network playlist?'),
    t(
      '将访问 $origin 获取清单和分片，可能消耗移动数据。请确认你有权保存。',
      'Load the playlist and media from $origin? Data charges may apply. Only save content you have rights to.',
    ),
    t('继续', 'Continue'),
  );
  Future<void> open(Source item) async {
    if (busy) return;
    if (item.remote) {
      final accepted = await network(Uri.parse(item.location).origin);
      if (!mounted) return;
      if (item.receipt != null) {
        await Native.channel.invokeMethod<bool>('acknowledge', item.receipt);
      }
      if (!mounted || !accepted) return;
    }
    source = item;
    restoring = item.location.startsWith('${store.exports.path}/');
    hls.authorizedOrigin = null;
    final options = editing?.recipe ?? viewingJob?.recipe ?? const Recipe();
    mode = item.hls ? 'merge' : options.mode;
    targetBytes = options.targetBytes;
    audioIndex = restoring ? 0 : options.audioIndex;
    toneMap = options.toneMap;
    background = false;
    paused = false;
    input = {};
    result = {};
    variant = 0;
    await inspect();
  }

  Future<void> inspect() async {
    if (busy) return;
    cancelled = false;
    failure = null;
    go(Stage.inspect);
    try {
      final metadata = merging
          ? await hls.inspect(address, variant)
          : await native.inspectTrack(address, audioIndex);
      if (cancelled || !mounted) return;
      if (restoring) {
        result = metadata;
        output = address;
        go(Stage.done);
      } else {
        input = metadata;
        audioIndex = (metadata['audioIndex'] as int?) ?? audioIndex;
        go(Stage.config);
      }
    } on HlsException catch (e) {
      if (!mounted || cancelled) return;
      if (e.code == 'confirm' && e.origin != null) {
        if (await network(e.origin!)) {
          hls.authorizedOrigin = e.origin;
          if (mounted) await inspect();
        } else {
          await home();
        }
      } else {
        failure = e;
        go(Stage.error);
      }
    } catch (e) {
      if (!cancelled) {
        failure = e;
        go(Stage.error);
      }
    } finally {
      if (cancelled && stage == Stage.inspect) await home();
    }
  }

  Future<void> folder() async {
    if (busy) return;
    busy = true;
    try {
      final path = await native.call<String>('pickFolder', {
        'path': source!.location,
      });
      if (path == null || !mounted) return;
      directorySource = path;
      busy = false;
      await inspect();
    } catch (e) {
      if (mounted) message(describe(e));
    } finally {
      busy = false;
    }
  }

  Future<void> convert() async {
    if (busy || stage != Stage.config) return;
    if (editing != null) return saveItem();
    if (!merging && recipe.issue(input) != null) {
      message(describe(JobIssue(recipe.issue(input)!)));
      return;
    }
    cancelled = false;
    paused = false;
    pass = 1;
    output = null;
    failure = null;
    fraction = 0;
    go(Stage.working);
    File? partial;
    var backgroundStarted = false;
    var complete = false;
    try {
      if (!merging) {
        final done = await VideoJob(native, store).run(
          source!,
          input,
          recipe,
          stopped: () => cancelled || !mounted,
          onPass: onPass,
        );
        result = done.info;
        output = done.path;
        go(Stage.done);
        return;
      }
      if (background && input['network'] == true) {
        try {
          backgroundStarted =
              await native.call<bool>('backgroundStart') ?? false;
        } catch (_) {}
        if (!backgroundStarted && mounted) {
          message(
            t(
              '系统未提供后台时间，请保持在前台。',
              'Background access unavailable. Keep the app open.',
            ),
          );
        }
      }
      final dest = await store.destination(
        source!.remote ? 'Video' : source!.name,
        suffix: '-HLS',
      );
      partial = File('$dest.pending.mp4');
      if (cancelled) throw const HlsException('cancelled');
      {
        await hls.merge(address, partial.path, variant, (v) {
          updateProgress(v * .96);
          if (backgroundStarted && Platform.isIOS) {
            unawaited(reportBackground(v));
          }
        }, retainUntilCommit: true);
        if (cancelled) throw const HlsException('cancelled');
        final info = await native.inspect(partial.path);
        if (variants.isNotEmpty) {
          final v = videoSize;
          if ((v['width'] ?? 0) > 0 &&
              (v['width'] != info['width'] || v['height'] != info['height'])) {
            throw const HlsException('changed');
          }
        }
        final expected = (input['duration'] as num).toDouble();
        if (((info['duration'] as num) - expected).abs() >
            math.max(.35, expected * .002)) {
          throw const HlsException('timeline');
        }
        result = info;
      }
      if (cancelled) throw const HlsException('cancelled');
      await partial.rename(dest);
      partial = null;
      complete = true;
      await hls.discard();
      input['saved'] = 0;
      output = dest;
      go(Stage.done);
    } catch (e) {
      if (!cancelled) failure = e;
      if (partial != null) {
        try {
          await partial.delete();
        } on FileSystemException {
          /* Already removed by the engine. */
        }
      }
      if (merging && input['network'] == true) {
        if (cancelled && !paused) await hls.discard();
        input['saved'] = await hls.savedCount();
      }
      go(cancelled ? Stage.config : Stage.error);
    } finally {
      if (backgroundStarted) {
        try {
          await Native.channel.invokeMethod<bool>('backgroundEnd', complete);
        } catch (_) {}
      }
    }
  }

  Future<void> reportBackground(double value) async {
    try {
      await Native.channel.invokeMethod<bool>('backgroundProgress', value);
    } catch (_) {}
  }

  void pauseTransfer() {
    if (cancelled || stage != Stage.working || !merging) return;
    paused = true;
    cancelled = true;
    hls.cancel();
    redraw();
  }

  Future<void> stop() async {
    if (cancelled) return;
    final current = stage;
    if (!await confirm(
      t('停止处理？', 'Stop processing?'),
      t(
        '保留原片，删除本次未完成的成片及下载分片。',
        'Keep the original and remove the unfinished output and cached segments.',
      ),
      t('停止', 'Stop'),
      destructive: true,
    )) {
      return;
    }
    if (!mounted || stage != current) return;
    setState(() => cancelled = true);
    hls.cancel();
    try {
      await native.call('cancel');
    } catch (_) {}
  }

  Future<void> fileAction(String op, String path) async {
    if (busy) return;
    busy = true;
    try {
      final ok = await native.file(op, path);
      if (mounted && ok && op.startsWith('save')) {
        message(t('已保存 MP4 副本', 'MP4 copy saved'));
      }
    } catch (e) {
      if (mounted) message(describe(e));
    } finally {
      busy = false;
    }
  }

  Future<void> cleanup() async {
    if (busy ||
        !await confirm(
          t('清除本机任务？', 'Clear local tasks?'),
          t(
            '删除批量队列、续传分片、导入副本和应用内全部成片。原片及已另存的文件不受影响。',
            'Removes the queue, cached segments, imports and all in-app results. Originals and exported copies are kept.',
          ),
          t('清除', 'Clear'),
          destructive: true,
        )) {
      return;
    }
    try {
      await store.clean();
      if (mounted) {
        setState(() {
          recent = [];
          batch = [];
          resumable = 0;
        });
        message(t('已清除应用内任务', 'Local tasks cleared'));
      }
    } catch (e) {
      if (mounted) message(describe(e));
    }
  }

  String describe(Object e) {
    if (e is JobIssue) {
      return switch (e.code) {
        'budget' => t(
          '目标过小，容不下音频和视频。请增加目标 MB。',
          'Target too small for the audio and video. Increase the size.',
        ),
        'track' => t(
          '请打开设置，确认要保留的音轨。',
          'Open settings to choose the audio track to keep.',
        ),
        'hdr' => t(
          '请确认 HDR 转 SDR，或保留原编码。',
          'Confirm HDR to SDR or keep the original video.',
        ),
        'missingOutput' => t('成片已移除，可以重新转换。', 'Result missing. Convert again.'),
        _ => t('成片未通过检查。', 'Output verification failed.'),
      };
    }
    if (e is HlsException) return e.message(zh);
    if (e is FormatException) {
      return t('请使用有效的 HTTPS 点播清单直链。', 'Choose a direct HTTPS playlist link.');
    }
    final code = e is PlatformException ? e.code : '';
    return switch (code) {
      'video_1' || 'read' => t(
        '无法读取，请确认文件完整且已下载到本机。',
        'Download a complete copy and retry.',
      ),
      'video_2' => t('不支持受保护的内容。', 'Protected content is not supported.'),
      'video_3' => t(
        '请选择单视频轨、无字幕且音轨兼容的视频。',
        'Choose one video track with supported audio and no subtitles.',
      ),
      'video_4' || 'unsupported' => t(
        '当前设备或格式不支持这个操作，请尝试其他素材或方式。',
        'Unsupported media or device. Try a different source or mode.',
      ),
      'video_5' => t(
        '当前设备或素材无法完成 HDR 转 SDR，请尝试重封装。',
        'HDR mapping unavailable for this device or video. Try remuxing.',
      ),
      'video_6' => t(
        '转换失败，请检查源文件或改用其他方式。',
        'Conversion failed. Check the source or try another mode.',
      ),
      'video_7' => t(
        '成片未通过音画复检，未保存。',
        'Output verification failed. No file was saved.',
      ),
      'video_8' => t(
        '文件已存在，重试以更换名称。',
        'File already exists. Retry for a new name.',
      ),
      'video_9' ||
      'storage' => t('请清理设备存储空间后重试。', 'Free up storage and try again.'),
      'folder' => t(
        '请选择包含这份清单和分片的文件夹。',
        'Select the folder containing this playlist and segments.',
      ),
      'photoDenied' => t(
        '没有相册添加权限，仍可保存到文件。',
        'Photos access denied. Save to Files instead.',
      ),
      'play' => t('无法播放此视频，请检查文件格式。', 'This video cannot be played.'),
      'save' || 'share' => t(
        '未能导出成片，请重试或换个位置。',
        'Could not export. Retry or choose a different destination.',
      ),
      'group' => t(
        '无法打开共享容器，请从文件导入。',
        'Shared storage unavailable. Import from Files instead.',
      ),
      _ => t(
        '操作未完成，请检查文件和可用空间后重试。',
        'Check the file and available space, then retry.',
      ),
    };
  }

  @override
  Widget build(BuildContext context) => _render();
}
