part of 'main.dart';

extension _Screens on _Studio {
  ColorScheme get colors => Theme.of(context).colorScheme;
  bool get dark => colors.brightness == Brightness.dark;
  Widget label(
    String title, {
    double size = 17,
    Color? color,
    FontWeight weight = FontWeight.w600,
    bool center = false,
  }) => Text(
    title,
    textAlign: center ? TextAlign.center : TextAlign.start,
    style: TextStyle(
      fontSize: size,
      color: color ?? colors.onSurface,
      fontWeight: weight,
      height: 1.36,
    ),
  );
  Widget note(String text, {bool center = false}) => label(
    text,
    size: 14,
    weight: FontWeight.w400,
    color: colors.onSurfaceVariant,
    center: center,
  );
  Widget space([double size = 14]) => SizedBox(height: size);
  Widget primary(
    String title,
    VoidCallback? tap, {
    IconData? icon,
    String? key,
    bool soft = false,
  }) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        key: key == null ? null : Key(key),
        style: FilledButton.styleFrom(
          backgroundColor: soft ? colors.primaryContainer : colors.primary,
          foregroundColor: soft ? colors.primary : colors.onPrimary,
          minimumSize: const Size(44, 55),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        onPressed: tap,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 23),
              const SizedBox(width: 9),
            ],
            Flexible(
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget textButton(
    String title,
    VoidCallback? tap, {
    String? key,
    bool danger = false,
    IconData? icon,
  }) {
    return TextButton(
      key: key == null ? null : Key(key),
      onPressed: tap,
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 46),
        foregroundColor: danger ? colors.error : colors.primary,
        padding: const EdgeInsets.symmetric(horizontal: 6),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.center,
        spacing: 7,
        children: [
          if (icon != null) Icon(icon, size: 21),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  Widget card(
    Widget child, {
    Color? background,
    Color? stroke,
    double pad = 16,
  }) => Container(
    width: double.infinity,
    decoration: BoxDecoration(
      color: background ?? colors.surface,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: stroke ?? Colors.transparent, width: 1.4),
      boxShadow: dark
          ? null
          : const [
              BoxShadow(
                color: Color(0x08003428),
                blurRadius: 20,
                offset: Offset(0, 6),
              ),
            ],
    ),
    padding: EdgeInsets.all(pad),
    child: Material(type: MaterialType.transparency, child: child),
  );
  Widget stack(List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: children,
  );
  Widget padded(List<Widget> children) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: stack(children),
  );
  Widget bar(String title, VoidCallback back) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 10, 14, 16),
    child: Row(
      children: [
        IconButton.filledTonal(
          key: const Key('back'),
          onPressed: back,
          tooltip: t('返回', 'Back'),
          icon: const Icon(CupertinoIcons.back),
          style: IconButton.styleFrom(
            backgroundColor: colors.surface,
            foregroundColor: colors.onSurface,
            minimumSize: const Size.square(44),
          ),
        ),
        Expanded(child: label(title, center: true, size: 18)),
        const SizedBox(width: 44),
      ],
    ),
  );
  Widget section(String title) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 12),
    child: label(title, size: 19),
  );
  Widget _render() {
    final hero = stage == Stage.home;
    final media = MediaQuery.of(context);
    final bottom = math.max(24.0, media.viewPadding.bottom);
    final surface = switch (stage) {
      Stage.intro => intro(),
      Stage.home => landing(),
      Stage.batch => batchPage(),
      Stage.settings => settings(),
      Stage.config => configure(),
      Stage.done => finished(),
      Stage.inspect || Stage.working => waiting(),
      Stage.error => problem(),
    };
    return PopScope(
      canPop: stage == Stage.home || stage == Stage.intro && !replay,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) goBack();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        child: Scaffold(
          body: SafeArea(
            top: !hero,
            bottom: false,
            child: SingleChildScrollView(
              key: ValueKey(stage),
              padding: EdgeInsets.only(bottom: bottom),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: surface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget heroImage({bool welcome = false}) {
    final top = welcome ? 8.0 : MediaQuery.paddingOf(context).top;
    final light = dark ? const Color(0xffeffff9) : const Color(0xff0c393b);
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(22, top + 10, 19, 146),
      decoration: BoxDecoration(
        image: DecorationImage(
          image: const AssetImage('assets/coast.png'),
          fit: BoxFit.cover,
          alignment: Alignment.bottomCenter,
          colorFilter: ColorFilter.mode(
            dark ? const Color(0x99082e37) : const Color(0x33e1f6ee),
            BlendMode.srcOver,
          ),
        ),
      ),
      foregroundDecoration: null,
      child: stack([
        Row(
          children: [
            Image.asset('assets/mark.png', width: 32, height: 32),
            const SizedBox(width: 9),
            Expanded(
              child: label(
                _appName,
                size: 20,
                color: light,
                weight: FontWeight.bold,
              ),
            ),
            if (!welcome)
              IconButton.filledTonal(
                key: const Key('settings'),
                tooltip: t('设置', 'Settings'),
                onPressed: () => go(Stage.settings),
                style: IconButton.styleFrom(
                  backgroundColor: dark ? Colors.black38 : Colors.white60,
                  minimumSize: const Size.square(44),
                ),
                icon: Icon(CupertinoIcons.slider_horizontal_3, color: light),
              ),
          ],
        ),
        space(16),
        label(
          t('视频转 MP4', 'Video to MP4'),
          size: 31,
          weight: FontWeight.w800,
          color: light,
        ),
        space(5),
        Align(
          alignment: Alignment.centerLeft,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: dark ? const Color(0xaa10353a) : const Color(0xbfe8faf0),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 6),
              child: label(
                t('本机处理，保留原片', 'On device. Originals kept.'),
                size: 14,
                color: light,
                weight: FontWeight.w500,
              ),
            ),
          ),
        ),
      ]),
    );
  }

  Widget landing() {
    final items = recent.take(6);
    return stack([
      heroImage(),
      FractionalTranslation(
        translation: const Offset(0, -.15),
        child: padded([
          card(
            stack([
              primary(
                t('选择视频', 'Choose video'),
                () => pick('pickVideo'),
                key: 'photos',
                icon: CupertinoIcons.add_circled,
              ),
              space(8),
              primary(
                batch.isEmpty
                    ? t('批量转换', 'Batch conversion')
                    : t(
                        '批量队列 · ${batch.length}',
                        'Batch queue · ${batch.length}',
                      ),
                () {
                  if (!busy) go(Stage.batch);
                },
                icon: CupertinoIcons.square_stack_3d_up,
                key: 'batch',
                soft: true,
              ),
              space(4),
              Row(
                children: [
                  Expanded(
                    child: textButton(
                      t('从文件导入', 'Import file'),
                      () => pick('pickFile'),
                      key: 'files',
                      icon: CupertinoIcons.folder,
                    ),
                  ),
                  SizedBox(
                    height: 24,
                    child: VerticalDivider(color: colors.outlineVariant),
                  ),
                  Expanded(
                    child: textButton(
                      t('M3U8 链接', 'M3U8 link'),
                      () => pick('url'),
                      key: 'link',
                      icon: CupertinoIcons.link,
                    ),
                  ),
                ],
              ),
            ]),
            pad: 14,
          ),
        ]),
      ),
      padded([
        if (resumable > 0) ...[
          card(
            guide(
              CupertinoIcons.arrow_clockwise,
              t('有 $resumable 个未完成下载', '$resumable unfinished downloads'),
              t(
                '重新导入同一清单即可续传。访问链接不会保存在下载记录中。',
                'Import the same playlist to resume. Links are not saved in download history.',
              ),
            ),
          ),
          space(),
        ],
        if (recent.isNotEmpty) ...[
          Row(
            children: [
              Expanded(child: label(t('最近任务', 'Recent tasks'), size: 19)),
              textButton(t('查看全部', 'All tasks'), () => allTasks(), key: 'all'),
            ],
          ),
          card(stack([for (final item in items) task(item)]), pad: 12),
          space(),
          note(
            t(
              '完成的视频保留在本机，可再次打开并另存。',
              'Completed files stay on this device until cleared.',
            ),
          ),
        ] else ...[
          label(t('从其他 App 导入', 'From another app'), size: 19),
          space(10),
          card(
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(CupertinoIcons.share, color: colors.primary, size: 25),
                const SizedBox(width: 12),
                Expanded(
                  child: stack([
                    label(t('分享给 $_appName', 'Share to $_appName'), size: 16),
                    space(5),
                    note(
                      t(
                        '在相册或“文件”里轻点分享，选择「$_appName」。接收后回到这里选择转换方式。',
                        'Share a video or playlist from Photos or Files to $_appName. Return here to choose a conversion.',
                      ),
                    ),
                  ]),
                ),
              ],
            ),
          ),
          space(18),
          note(
            t(
              '可导入 MP4 和 MOV 视频，也可选择完整、未加密的 M3U8 点播清单。',
              'Choose an MP4, MOV or complete, unencrypted M3U8 playlist.',
            ),
          ),
        ],
      ]),
    ]);
  }

  Widget task(Source item, {bool modal = false}) {
    final done = item.location.startsWith('${store.exports.path}/');
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      leading: Icon(
        done
            ? CupertinoIcons.checkmark_circle_fill
            : item.hls
            ? CupertinoIcons.list_bullet
            : CupertinoIcons.film,
        color: colors.primary,
      ),
      title: label(item.name, size: 15),
      subtitle: note(
        done
            ? t('成片 · 预览与保存', 'Output · Preview and save')
            : t('素材 · 选择转换方式', 'Input · Set up conversion'),
      ),
      trailing: const Icon(CupertinoIcons.chevron_forward, size: 16),
      onTap: () {
        if (modal) {
          Navigator.of(context).pop(item);
        } else {
          open(item);
        }
      },
    );
  }

  Future<void> allTasks() async {
    final selected = await showModalBottomSheet<Source>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => ListView.builder(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          math.max(20.0, MediaQuery.viewPaddingOf(ctx).bottom),
        ),
        itemCount: recent.length,
        itemBuilder: (_, i) => task(recent[i], modal: true),
      ),
    );
    if (mounted && selected != null) await open(selected);
  }

  Widget intro() {
    void finish() {
      if (replay) {
        replay = false;
        go(Stage.settings);
      } else {
        preferences(seen: true);
      }
    }

    return padded([
      Align(
        alignment: Alignment.centerRight,
        child: textButton(t('跳过', 'Skip'), finish, key: 'skip'),
      ),
      space(18),
      Center(child: Image.asset('assets/mark.png', width: 78, height: 78)),
      space(18),
      label(
        t('选择适合的 MP4', 'Choose your MP4'),
        size: 27,
        weight: FontWeight.w700,
        center: true,
      ),
      space(8),
      note(
        t(
          '只创建副本，原片保留在原处。',
          'Only a new copy is made. Originals stay in place.',
        ),
        center: true,
      ),
      space(22),
      card(
        stack([
          guide(
            CupertinoIcons.shield,
            t('无损重封装', 'Lossless remux'),
            t(
              '保留视频和音频编码，文件大小通常接近原片。',
              'Keep the original streams and a similar file size.',
            ),
          ),
          const Divider(height: 28),
          guide(
            CupertinoIcons.arrow_down_right_arrow_up_left,
            t('兼容压缩', 'Better compatibility'),
            t(
              '转为 H.264，可设目标 MB。分辨率不变，画质会有损失。',
              'Convert to H.264 with an optional size target. Same resolution, some quality loss.',
            ),
          ),
          const Divider(height: 28),
          guide(
            CupertinoIcons.list_bullet,
            t('合并点播分片', 'Merge an HLS playlist'),
            t(
              '选择有权保存的未加密 M3U8，按提示补选分片目录。',
              'Use authorized, unencrypted playlists. Select the segment folder when asked.',
            ),
          ),
        ]),
      ),
      space(22),
      primary(
        replay ? t('完成', 'Done') : t('开始使用', 'Get started'),
        finish,
        key: 'begin',
      ),
    ]);
  }

  Widget guide(IconData icon, String title, String desc) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, color: colors.primary),
      const SizedBox(width: 12),
      Expanded(child: stack([label(title), space(4), note(desc)])),
    ],
  );
  Widget settings() => stack([
    bar(t('设置', 'Settings'), home),
    padded([
      section(t('语言', 'Language')),
      card(
        stack([
          for (final l in ['system', 'zh', 'en'])
            setting(
              l == 'system'
                  ? t('跟随系统', 'System')
                  : l == 'zh'
                  ? '简体中文'
                  : 'English',
              (prefs.language ?? 'system') == l,
              () => preferences(language: l),
              l,
            ),
        ]),
        pad: 6,
      ),
      section(t('外观', 'Appearance')),
      card(
        stack([
          for (final m in ThemeMode.values)
            setting(
              m == ThemeMode.system
                  ? t('跟随系统', 'System')
                  : m == ThemeMode.light
                  ? t('浅色', 'Light')
                  : t('深色', 'Dark'),
              prefs.appearance == m,
              () => preferences(theme: m),
              '${m.name}Theme',
            ),
        ]),
        pad: 6,
      ),
      space(18),
      primary(
        t('重看使用引导', 'Replay introduction'),
        () {
          replay = true;
          go(Stage.intro);
        },
        key: 'replay',
        soft: true,
      ),
      space(10),
      textButton(
        t('清除本机任务', 'Clear local tasks'),
        cleanup,
        danger: true,
        key: 'clear',
      ),
      space(8),
      note(
        t(
          '视频在本机处理。网络清单需要访问来源站点，原片和成片不会上传至我们的服务器。',
          'Video stays on this device. Network playlists contact the source site. No media is sent to us.',
        ),
      ),
    ]),
  ]);
  Widget setting(String title, bool active, VoidCallback onTap, String key) =>
      ListTile(
        key: Key(key),
        title: Text(title),
        selected: active,
        trailing: active
            ? Icon(CupertinoIcons.check_mark, color: colors.primary)
            : null,
        onTap: onTap,
      );

  String durationText(dynamic value) {
    if (value is! num || value <= 0) return '—';
    final d = Duration(milliseconds: (value * 1000).round());
    String pad(int x) => x.toString().padLeft(2, '0');
    return '${d.inHours == 0 ? '' : '${pad(d.inHours)}:'}${pad(d.inMinutes % 60)}:${pad(d.inSeconds % 60)}.${(d.inMilliseconds % 1000).toString().padLeft(3, '0')}';
  }

  String sizeOf(Map data) =>
      data['width'] is num && data['width'] > 0 && data['height'] > 0
      ? '${data['width']} × ${data['height']}'
      : '—';
  String audio(dynamic audio) => switch (audio) {
    'None' => t('无音轨', 'No audio'),
    'AAC 2ch' => t('AAC 双声道', 'AAC stereo'),
    'AAC 1ch' => t('AAC 单声道', 'AAC mono'),
    _ => audio?.toString() ?? '—',
  };
  Widget attribute(String title, String value) =>
      stack([note(title), space(3), label(value, size: 15)]);
  Widget pair(Widget one, Widget two) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(child: one),
      const SizedBox(width: 8),
      Expanded(child: two),
    ],
  );
  Widget fileHeading(String path, {bool playable = true}) => Row(
    children: [
      Icon(
        merging && stage != Stage.done
            ? CupertinoIcons.list_bullet
            : CupertinoIcons.film,
        color: colors.primary,
        size: 26,
      ),
      const SizedBox(width: 10),
      Expanded(
        child: label(
          stage == Stage.done ? File(path).uri.pathSegments.last : source!.name,
          size: 16,
        ),
      ),
      if (playable)
        IconButton(
          key: const Key('play'),
          onPressed: () => fileAction('play', path),
          tooltip: t('播放', 'Play'),
          icon: Icon(
            CupertinoIcons.play_circle,
            color: colors.primary,
            size: 30,
          ),
        ),
    ],
  );
  List get variants => stage == Stage.error && merging
      ? hls.availableVariants
      : input['variants'] as List? ?? [];
  Map get videoSize => variants.isNotEmpty ? variants[variant] as Map : input;
  Widget configure() {
    final copy = mode == 'copy';
    return stack([
      bar(
        editing == null
            ? t('转换设置', 'Conversion settings')
            : t('队列设置', 'Queue settings'),
        home,
      ),
      padded([
        card(
          stack([
            fileHeading(address, playable: !merging),
            const Divider(height: 24),
            pair(
              attribute(t('时长', 'Duration'), durationText(input['duration'])),
              merging
                  ? attribute(t('分片数', 'Segments'), '${input['count']}')
                  : attribute(t('文件大小', 'File size'), fileSize(input['bytes'])),
            ),
            space(12),
            pair(
              attribute(t('分辨率', 'Resolution'), sizeOf(videoSize)),
              merging
                  ? attribute(t('类型', 'Type'), 'M3U8')
                  : attribute(t('音频', 'Audio'), audio(input['audio'])),
            ),
          ]),
        ),
        if (merging) ...[
          if (variants.isNotEmpty) ...[
            section(t('选择清晰度', 'Choose resolution')),
            primary(
              variants[variant]['label'] as String,
              selectVariant,
              key: 'quality',
              icon: CupertinoIcons.chevron_down,
              soft: true,
            ),
          ],
          section(t('合并为 MP4', 'Merge into MP4')),
          card(
            guide(
              CupertinoIcons.list_bullet,
              t('按顺序合并分片', 'Combine in playlist order'),
              t(
                '保留原编码，将视频保存为一个可离线播放的 MP4 文件。',
                'Keep the original streams in one MP4 that plays offline.',
              ),
            ),
          ),
          if (input['network'] == true) backgroundOptions(),
        ] else ...[
          if (tracksOf(input).length > 1) ...[space(), trackPanel()],
          section(t('转换方式', 'Conversion mode')),
          choice(
            true,
            t('无损重封装', 'Lossless remux'),
            tracksOf(input).length > 1
                ? t(
                    '视频和选中的音轨不重新编码。',
                    'Keep video and selected audio without re-encoding.',
                  )
                : t(
                    '音画不重新编码。文件大小通常接近原片。',
                    'Keep the original streams. Size usually stays similar.',
                  ),
          ),
          space(10),
          choice(
            false,
            t('兼容压缩 · H.264', 'Compress · H.264'),
            t(
              '保留分辨率并重新编码。画质会有损失，体积以成片为准。',
              'Keep resolution and re-encode for compatibility. Quality will change. Size may increase.',
            ),
          ),
          if (!copy) ...[
            space(10),
            Row(
              children: [
                for (final key in ['high', 'small'])
                  Expanded(
                    child: Semantics(
                      selected: mode == key,
                      child: textButton(
                        key == 'high'
                            ? t('画质优先', 'Higher quality')
                            : t('体积优先', 'Smaller size'),
                        () => chooseMode(key),
                        key: key,
                        icon: mode == key
                            ? CupertinoIcons.check_mark_circled_solid
                            : CupertinoIcons.circle,
                      ),
                    ),
                  ),
              ],
            ),
            space(6),
            targetPanel(),
            if (input['hdr'] == true) ...[
              space(),
              togglePanel(
                t('HDR 转 SDR', 'HDR to SDR'),
                t(
                  '映射高光和色彩以适配 SDR 屏幕，成片不再保留 HDR。',
                  'Map highlights and colors to SDR. HDR is removed from the output.',
                ),
                toneMap,
                (v) {
                  toneMap = v;
                  redraw();
                },
                'toneMap',
              ),
            ],
          ],
          space(),
          card(
            stack([
              note(t('视频编码', 'Video codec')),
              space(4),
              label(
                "${input['codec']}${input['hdr'] == true ? ' · HDR' : ''} → ${copy
                    ? input['codec']
                    : Platform.isAndroid
                    ? 'H.264'
                    : 'H.264 High'}${input['hdr'] == true
                    ? copy
                          ? ' · HDR'
                          : ' · SDR'
                    : ''}",
                size: 16,
              ),
              if (Platform.isAndroid && !copy)
                note(t('编码档次由设备决定。', 'Profile depends on the encoder.')),
            ]),
          ),
          if (copy && editing == null)
            textButton(
              t('直接分享原片', 'Share original'),
              () => fileAction('share', address),
              icon: CupertinoIcons.share,
            ),
        ],
        space(16),
        primary(
          editing != null
              ? t('保存到队列', 'Save to queue')
              : merging
              ? (input['saved'] ?? 0) > 0
                    ? t('继续合并', 'Resume merge')
                    : t('合并为 MP4', 'Merge into MP4')
              : copy
              ? t('无损重封装', 'Remux MP4')
              : t('转为 H.264', 'Convert to H.264'),
          !merging && recipe.issue(input) != null ? null : convert,
          key: 'start',
        ),
        space(),
        if (!merging && editing == null)
          textButton(
            t('加入批量队列', 'Add to queue'),
            () => addBatch(item: source),
            key: 'enqueue',
            icon: CupertinoIcons.plus_circle,
          ),
        if (editing == null && !(background && merging))
          note(
            t('转换期间请保持应用在前台。', 'Keep the app open during conversion.'),
            center: true,
          ),
      ]),
    ]);
  }

  Widget choice(bool copy, String title, String desc) {
    final selected = copy == (mode == 'copy');
    return Semantics(
      selected: selected,
      button: true,
      child: GestureDetector(
        key: Key(copy ? 'copy' : 'compress'),
        onTap: () => chooseMode(copy ? 'copy' : 'high'),
        child: card(
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: guide(
                  copy
                      ? CupertinoIcons.shield
                      : CupertinoIcons.arrow_down_right_arrow_up_left,
                  title,
                  desc,
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                selected
                    ? CupertinoIcons.check_mark_circled_solid
                    : CupertinoIcons.circle,
                color: selected ? colors.primary : colors.onSurfaceVariant,
              ),
            ],
          ),
          stroke: selected ? colors.primary : null,
          background: selected ? colors.primaryContainer : null,
        ),
      ),
    );
  }

  Future<void> selectVariant() async {
    final choice = await showCupertinoModalPopup<int>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(t('选择清晰度', 'Choose resolution')),
        actions: [
          for (var i = 0; i < variants.length; i++)
            CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(ctx, i),
              isDefaultAction: i == variant,
              child: Text(variants[i]['label']),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: Text(t('取消', 'Cancel')),
        ),
      ),
    );
    if (!mounted || choice == null || choice == variant) return;
    variant = choice;
    await inspect();
  }

  Widget waiting() {
    final processing = stage == Stage.working;
    final pct = (fraction * 100).floor();
    final count = input['count'] as int? ?? 0;
    final title = cancelled
        ? t('正在停止', 'Stopping')
        : !processing
        ? t('正在检查素材', 'Checking source')
        : fraction >= .96
        ? t('正在检查成片', 'Verifying output')
        : merging
        ? t('正在合并分片', 'Merging segments')
        : pass == 2
        ? t('正在调整码率 · 第 2 次', 'Adjusting bitrate · Pass 2')
        : mode == 'copy'
        ? t('正在重封装', 'Remuxing')
        : t('正在转为 H.264', 'Encoding H.264');
    return padded([
      space(MediaQuery.sizeOf(context).height * .16),
      Center(
        child: SizedBox.square(
          dimension: 148,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: CircularProgressIndicator(
                  value: processing ? fraction : null,
                  strokeWidth: 9,
                  backgroundColor: colors.primaryContainer,
                ),
              ),
              if (processing)
                label('$pct%', size: 28)
              else
                Icon(CupertinoIcons.film, size: 38, color: colors.primary),
            ],
          ),
        ),
      ),
      space(35),
      label(title, center: true, size: 23),
      space(10),
      note(source!.name, center: true),
      if (processing && merging && count > 0)
        note('${(count * fraction / .96).round()} / $count', center: true),
      space(45),
      if (processing && merging && input['network'] == true) ...[
        primary(
          t('暂停并保留进度', 'Pause and keep progress'),
          cancelled ? null : pauseTransfer,
          key: 'pauseTransfer',
        ),
        space(),
      ],
      primary(
        t('取消', 'Cancel'),
        cancelled ? null : stop,
        soft: true,
        key: 'cancel',
      ),
    ]);
  }

  Widget problem() {
    final needFolder =
        failure is HlsException &&
        (failure as HlsException).code == 'missing' &&
        merging &&
        !source!.remote;
    return stack([
      bar(t('检查素材', 'Check source'), home),
      padded([
        space(50),
        Icon(
          CupertinoIcons.exclamationmark_circle,
          color: colors.primary,
          size: 58,
        ),
        space(),
        label(t('无法继续', 'Unable to continue'), size: 22, center: true),
        space(),
        note(describe(failure!), center: true),
        space(30),
        if (needFolder) ...[
          primary(
            t('选择清单所在文件夹', 'Choose playlist folder'),
            folder,
            key: 'folder',
          ),
          space(),
        ],
        if (variants.length > 1) ...[
          primary(
            t('更换清晰度', 'Switch resolution'),
            selectVariant,
            key: 'changeVariant',
            soft: true,
          ),
          space(),
        ],
        primary(t('重试', 'Retry'), inspect, key: 'retry', soft: needFolder),
        if (input.isNotEmpty && !merging)
          textButton(t('更改转换方式', 'Change mode'), () => go(Stage.config)),
        textButton(t('返回首页', 'Back to home'), home),
      ]),
    ]);
  }

  Widget finished() {
    final difference = (input['bytes'] as num? ?? 0) - (result['bytes'] as num);
    final sub = restoring || merging
        ? fileSize(result['bytes'])
        : difference == 0
        ? t('大小与原片相同', 'Same size as source')
        : difference > 0
        ? t('节省 ${fileSize(difference)}', 'Saved ${fileSize(difference)}')
        : t(
            '比原片大 ${fileSize(-difference)}',
            'Larger by ${fileSize(-difference)}',
          );
    List<String> values(Fields data) => [
      data['codec'] ?? '—',
      data['pixel'] ?? '—',
      audio(data['audio']),
      durationText(data['duration']),
      fileSize(data['bytes']),
    ];
    final src = values(input)..insert(3, sizeOf(videoSize));
    final out = values(result)..insert(3, sizeOf(result));
    final labels = zh
        ? ['视频编码', '像素格式', '音频', '分辨率', '时长', '文件大小']
        : ['Codec', 'Pixels', 'Audio', 'Resolution', 'Duration', 'File size'];
    return stack([
      bar(
        t('成片详情', 'Output details'),
        restoring ? home : () => go(Stage.config),
      ),
      padded([
        Icon(
          CupertinoIcons.check_mark_circled_solid,
          size: 50,
          color: colors.primary,
        ),
        space(6),
        label(
          restoring
              ? t('已保存的成片', 'Local result')
              : t('转换完成', 'Conversion complete'),
          size: 23,
          center: true,
        ),
        space(4),
        label(sub, size: 15, center: true, color: colors.primary),
        if (!merging &&
            mode == 'target' &&
            (!restoring || viewingJob != null)) ...[
          space(6),
          label(
            targetStatus(targetBytes, result['bytes']),
            size: 15,
            center: true,
            color: result['bytes'] <= targetBytes
                ? colors.primary
                : colors.error,
          ),
        ],
        if (input['hdr'] == true || result['hdr'] == true) ...[
          space(6),
          note(
            restoring
                ? 'HDR'
                : result['hdr'] == true
                ? 'HDR → HDR'
                : 'HDR → SDR',
            center: true,
          ),
        ],
        if (tracksOf(input).length > 1)
          note(
            t('已保留音轨 ${audioIndex + 1}', 'Kept track ${audioIndex + 1}'),
            center: true,
          ),
        space(18),
        card(
          stack([
            fileHeading(output!),
            if (!restoring)
              note(t("原片 · ${source!.name}", "Source · ${source!.name}")),
            const Divider(height: 24),
            if (!restoring)
              pair(note(t('原片', 'Source')), note(t('成片', 'Output'))),
            for (var i = 0; i < labels.length; i++) ...[
              space(10),
              note(labels[i]),
              space(3),
              if (restoring)
                label(out[i], size: 15)
              else
                pair(
                  label(src[i], size: 15),
                  label(
                    out[i],
                    size: 15,
                    color: src[i] == out[i] ? colors.onSurface : colors.primary,
                  ),
                ),
            ],
          ]),
        ),
        space(20),
        primary(
          t('保存到文件', 'Save to Files'),
          () => fileAction('saveFile', output!),
          key: 'save',
          icon: CupertinoIcons.folder,
        ),
        space(6),
        Row(
          children: [
            Expanded(
              child: textButton(
                t('存入相册', 'Save to Photos'),
                () => fileAction('savePhoto', output!),
                icon: CupertinoIcons.photo,
              ),
            ),
            Expanded(
              child: textButton(
                t('分享', 'Share'),
                () => fileAction('share', output!),
                icon: CupertinoIcons.share,
              ),
            ),
          ],
        ),
        textButton(
          viewingJob != null
              ? t('返回队列', 'Back to queue')
              : t('返回首页', 'Back to home'),
          home,
          key: 'home',
        ),
      ]),
    ]);
  }
}
