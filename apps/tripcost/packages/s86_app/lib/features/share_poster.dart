import 'dart:math';
import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:gal/gal.dart';
import 'package:intl/intl.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/app_scope.dart';
import '../core/owned_image_file.dart';
import '../core/app_state.dart';
import '../widgets/s86_widgets.dart';
import 'poster_download_stub.dart'
    if (dart.library.js_interop) 'poster_download_web.dart';

int? tradePosterDirection(dynamic value) => value == 0 || value == '0'
    ? 0
    : value == 1 || value == '1'
    ? 1
    : null;
double? _number(dynamic value) => value == null || value == '' || value is bool
    ? null
    : double.tryParse('$value');

/// 与 H5 symbolRelatedRange 同口径：报价和合约字段完整时重算，否则采用后端 profit。
double tradePosterProfit(Map<String, dynamic> order) {
  final raw = _number(order['profit']) ?? 0;
  final direction = tradePosterDirection(order['direction']);
  if (direction == null) return raw;
  final gts = order['source'] == 'gts2' || order['market_source'] == 'gts2';
  final detail = asMap(order['gts2_detail']);
  final open = _number(
    order['open_price'] ??
        order['pending_price'] ??
        (gts ? order['price'] : null),
  );
  final close = _number(
    !gts && order['close_price'] != null
        ? order['close_price']
        : direction == 0
        ? order['bid_price'] ?? order['bid']
        : order['ask_price'] ?? order['ask'],
  );
  final lots = _number(order['lots']);
  final size = _number(
    order['contract_size'] ?? (gts ? detail['contractSize'] : null),
  );
  final rate = gts
      ? [
          _number(order['profitCurrencyToAccount']),
          _number(order['profitForUSD']),
        ].whereType<double>().where((n) => n > 0).firstOrNull
      : _number(order['profitForUSD']);
  if ([
    open,
    close,
    lots,
    size,
    rate,
  ].any((n) => n == null || !n.isFinite || (gts && n <= 0))) {
    return raw;
  }
  final calculated =
      (direction == 0 ? close! - open! : open! - close!) *
      lots! *
      size! *
      rate!;
  return calculated.isFinite ? calculated : raw;
}

String tradePosterRatio(Map<String, dynamic> order) {
  final margin = _number(
    order['margin'] ?? order['margin_used'] ?? order['initial_margin'],
  );
  double? ratio;
  if (margin != null && margin.isFinite && margin != 0) {
    ratio = tradePosterProfit(order) / margin * 100;
  } else {
    final direction = tradePosterDirection(order['direction']);
    final open = _number(order['open_price'] ?? order['pending_price']);
    final close = _number(
      order['close_price'] ?? order['price'] ?? order['bid'] ?? order['ask'],
    );
    if (direction != null && open != null && open != 0 && close != null) {
      ratio = (direction == 1 ? open - close : close - open) / open * 100;
    }
  }
  if (ratio == null || !ratio.isFinite) return '--';
  return '${ratio > 0 ? '+' : ''}${ratio.toStringAsFixed(2)}%';
}

String tradePosterInviteUrl(
  String h5Base,
  String packageName,
  Map<String, dynamic> summary,
) {
  final link = textValue(summary['invitation_link']);
  if (link.isNotEmpty) return link;
  final base =
      '${h5Base.replaceFirst(RegExp(r'/+$'), '')}/common/#/download?packageName=${Uri.encodeComponent(packageName)}';
  final code = textValue(summary['invitation_code']);
  return code.isEmpty ? base : '$base&invite_code=${Uri.encodeComponent(code)}';
}

/// 对齐旧版 sharePosterIllustration 的 5 档盈利、2 档亏损。
String tradePosterIllustration(double profit) =>
    'assets/images/share-poster/${profit < 0
        ? (profit.abs() >= 10 ? 'loss_319' : 'loss_318')
        : profit >= 30
        ? 'profit_292'
        : profit >= 10
        ? 'profit_293'
        : profit >= 3
        ? 'profit_294'
        : profit >= 1
        ? 'profit_296'
        : 'profit_297'}.png';

/// 导出必须等待背景、品牌和头像解码；头像失败时明确换用项目独立默认头像。
Future<String> prepareTradePosterImages({
  required String background,
  required String brand,
  required String avatar,
  required Future<void> Function(String) load,
}) async {
  var resolved = avatar;
  await Future.wait([
    load(background),
    load(brand),
    (() async {
      try {
        await load(avatar);
      } catch (_) {
        resolved = 'assets/images/profile/avatar.svg';
        await load(resolved);
      }
    })(),
  ]);
  return resolved;
}

Future<ui.Image> decodeTradePosterImage(
  BuildContext context,
  String source,
) async {
  if (source.toLowerCase().endsWith('.svg')) {
    final SvgLoader loader;
    if (source == 'assets/images/profile/avatar.svg') {
      // 原 SVG 使用 CSS class，Flutter SVG 不解析 style 块；内联原值保证默认头像一致。
      var data = await rootBundle.loadString('packages/s86_app/$source');
      data = data
          .replaceAll(RegExp(r'<style>[\s\S]*?</style>'), '')
          .replaceAll('class="a"', 'fill="#ececec"')
          .replaceAll('class="b"', 'clip-path="url(#a)"')
          .replaceAll('class="c"', 'fill="#e5e5e5"')
          .replaceAll('class="d"', 'fill="#fff"');
      loader = SvgStringLoader(data);
    } else {
      loader = source.startsWith('assets/')
          ? SvgAssetLoader(source)
          : SvgNetworkLoader(source);
    }
    if (!context.mounted) throw StateError('海报已关闭');
    final picture = await vg.loadPicture(loader, context);
    try {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..scale(3);
      canvas.drawPicture(picture.picture);
      final raster = recorder.endRecording();
      try {
        return await raster.toImage(
          (picture.size.width * 3).ceil(),
          (picture.size.height * 3).ceil(),
        );
      } finally {
        raster.dispose();
      }
    } finally {
      picture.picture.dispose();
    }
  }
  final ImageProvider provider = source.startsWith('assets/')
      ? AssetImage(source, package: 's86_app')
      : NetworkImage(source);
  final stream = provider.resolve(createLocalImageConfiguration(context));
  final completer = Completer<ui.Image>();
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) {
      try {
        if (!completer.isCompleted) completer.complete(info.image.clone());
      } finally {
        info.dispose();
      }
    },
    onError: (Object error, StackTrace? stack) {
      if (!completer.isCompleted) completer.completeError(error, stack);
    },
  );
  stream.addListener(listener);
  try {
    return await completer.future.timeout(const Duration(seconds: 12));
  } finally {
    stream.removeListener(listener);
  }
}

Future<void> showTradeSharePoster(
  BuildContext context, {
  required Map<String, dynamic> order,
  bool modern = true,
}) {
  final overlay = configuredColor(context, 'var(--color-popup-overlay)');
  final sheet = _PosterSheet(
    order: Map<String, dynamic>.unmodifiable(order),
    modern: modern,
  );
  if (!modern) {
    return showDialog<void>(
      context: context,
      useRootNavigator: false,
      barrierColor: overlay,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: EdgeInsets.zero,
        child: sheet,
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    barrierColor: overlay,
    constraints: const BoxConstraints(maxWidth: 390),
    backgroundColor: configuredColor(context, 'var(--color-bg-card-2)'),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => sheet,
  );
}

class _PosterSheet extends StatefulWidget {
  const _PosterSheet({required this.order, required this.modern});
  final bool modern;
  final Map<String, dynamic> order;
  @override
  State<_PosterSheet> createState() => _PosterSheetState();
}

class _PosterSheetState extends State<_PosterSheet> {
  final _capture = GlobalKey();
  final _background = Random().nextInt(2);
  final _slogan = Random().nextInt(24);
  String? _owner;
  int _timezone = 8;
  bool _ratio = false, _busy = false, _ready = false;
  String _url = '';
  String _avatar = 'assets/images/profile/avatar.svg';
  final Map<String, ui.Image> _images = {};
  @override
  void dispose() {
    for (final image in _images.values) {
      image.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    if (_owner == null) {
      _owner = _identity(state);
      _url = tradePosterInviteUrl(
        state.h5BaseUrl,
        state.runtime.packageName,
        {},
      );
      _load();
    }
  }

  String _identity(AppState state) =>
      '${identityHashCode(state)}:${state.runtime.apiBaseUrl}:${state.api.userId}:${state.api.sessionGeneration}:${state.platform}:${state.account['id']}:${state.account['type']}';
  bool get _current => mounted && _owner == _identity(AppScope.of(context));
  Future<void> _load() async {
    final state = AppScope.of(context);
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || !_current) return;
    _timezone = prefs.getInt('s86.timezone') ?? 8;
    final background = widget.modern
        ? 'assets/images/positionmanager2/share-poster/poster-background-${tradePosterProfit(widget.order) < 0 ? 'loss-' : ''}${_background + 1}.png'
        : tradePosterIllustration(tradePosterProfit(widget.order));
    final dark = Theme.of(context).brightness == Brightness.dark;
    final brand = widget.modern
        ? 'assets/images/positionmanager2/share-poster/brand-${state.locale.startsWith('zh') ? 'zh' : 'en'}.svg'
        : 'assets/images/share-poster/logo_h${dark ? '_dark' : ''}.svg';
    var avatar = textValue(state.user['avatar']);
    if (avatar.isEmpty) avatar = 'assets/images/profile/avatar.svg';
    avatar = bundledRemoteAssets[avatar] ?? avatar;
    if (avatar.startsWith('/')) {
      avatar = '${state.runtime.staticBaseUrl}$avatar';
    }
    try {
      _avatar = await prepareTradePosterImages(
        background: background,
        brand: brand,
        avatar: avatar,
        load: (source) async {
          final image = await decodeTradePosterImage(context, source);
          if (!_current) {
            image.dispose();
            return;
          }
          _images[source] = image;
        },
      );
      if (mounted && !widget.modern && _current) {
        final source =
            'assets/images/share-poster/poster_divider${dark ? '_dark' : ''}.svg';
        final image = await decodeTradePosterImage(context, source);
        if (_current) {
          _images[source] = image;
        } else {
          image.dispose();
        }
      }
    } catch (error) {
      if (mounted) showMessage(context, '海报图片加载失败，请关闭后重试。');
      return;
    }
    if (!_current) return;
    Map<String, dynamic> summary = {};
    try {
      summary = asMap(
        await state.api.get('/violet/api/taskcenter/get_partner_summary'),
      );
    } catch (_) {
      /* 原版失败时使用真实下载页，不捏造邀请码。 */
    }
    if (!_current) return;
    setState(() {
      _url = tradePosterInviteUrl(
        state.h5BaseUrl,
        state.runtime.packageName,
        summary,
      );
      _ready = true;
    });
  }

  Future<Uint8List> _png() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!_current) throw StateError('登录状态已变化，请重新打开海报。');
    final boundary =
        _capture.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null || boundary.debugNeedsPaint) {
      throw StateError('海报尚未准备好，请稍后重试。');
    }
    final image = await boundary.toImage(pixelRatio: 3);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) throw StateError('海报生成失败，请重试。');
      return bytes.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  Future<void> _export({required bool share}) async {
    if (_busy || !_ready || !_current) return;
    setState(() => _busy = true);
    final state = AppScope.of(context);
    try {
      final bytes = await _png();
      if (!mounted || !_current) return;
      final basename = 'S86-${DateTime.now().millisecondsSinceEpoch}';
      final name = '$basename.png';
      if (kIsWeb && !share) {
        downloadPosterPng(bytes, name);
      } else if (!share &&
          !kIsWeb &&
          [
            TargetPlatform.android,
            TargetPlatform.iOS,
          ].contains(defaultTargetPlatform)) {
        await Gal.putImageBytes(
          bytes,
          name: defaultTargetPlatform == TargetPlatform.android
              ? basename
              : name,
        );
        if (mounted && _current) {
          showMessage(
            context,
            state.t('position_manager.pm_share_download_success'),
          );
        }
      } else {
        final box = context.findRenderObject() as RenderBox?;
        await shareOwnedImage(
          bytes: bytes,
          mimeType: 'image/png',
          name: name,
          sharePositionOrigin: box == null
              ? null
              : box.localToGlobal(Offset.zero) & box.size,
          downloadFallbackEnabled: true,
        );
        // 系统分享返回只表示用户已选动作/关闭弹窗，不宣称图片已保存。
      }
    } catch (error) {
      if (mounted && _current) {
        showMessage(
          context,
          '${state.t('position_manager.pm_share_download_fail')}\n$error',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _displayOptions(BuildContext context) {
    final modern = widget.modern;
    final t = AppScope.of(context).t;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final brand = configuredColor(context, 'var(--color-theme)');
    final muted = configuredColor(context, 'var(--color-text-3)');
    return Container(
      key: const ValueKey('poster-display-options'),
      width: modern ? double.infinity : 274,
      height: modern ? 48 : 40,
      padding: EdgeInsets.symmetric(
        horizontal: modern ? 8 : 7,
        vertical: modern ? 7 : 4,
      ),
      decoration: BoxDecoration(
        color: configuredColor(
          context,
          modern && !dark ? 'var(--color-bg)' : 'var(--color-bg-card)',
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        spacing: modern ? 16 : 12,
        children: [
          for (final ratio in [false, true])
            Expanded(
              child: Semantics(
                selected: _ratio == ratio,
                button: true,
                child: Material(
                  color: _ratio != ratio
                      ? Colors.transparent
                      : modern
                      ? brand
                      : configuredColor(context, 'var(--color-bg-card-2)'),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(modern ? 8 : 6),
                    side: !modern && _ratio == ratio
                        ? BorderSide(color: Theme.of(context).dividerColor)
                        : BorderSide.none,
                  ),
                  child: InkWell(
                    onTap: _busy ? null : () => setState(() => _ratio = ratio),
                    borderRadius: BorderRadius.circular(modern ? 8 : 6),
                    child: Center(
                      child: Text(
                        t(
                          ratio
                              ? 'position_manager.pm_share_ratio'
                              : 'position_manager.pm_share_amount',
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _ratio != ratio
                              ? muted
                              : modern
                              ? Colors.white
                              : brand,
                          fontSize: 14,
                          height: 18 / 14,
                          fontWeight: _ratio == ratio
                              ? FontWeight.w500
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final t = state.t;
    if (!_current) {
      return const SafeArea(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text('登录状态已变化，请关闭后重新打开海报。'),
        ),
      );
    }
    final modern = widget.modern;
    final viewport = MediaQuery.sizeOf(context);
    final short = viewport.height <= 720;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final maxHeight = min(764.0, max(0.0, viewport.height - 64));
    final close = IconButton(
      tooltip: t('close'),
      padding: EdgeInsets.zero,
      onPressed: _busy ? null : () => Navigator.pop(context),
      icon: modern
          ? S86Image(
              'assets/images/positionmanager2/close.svg',
              width: 24,
              height: 24,
              color: dark ? const Color(0xc7ffffff) : null,
            )
          : const Icon(Icons.close, color: Colors.white, size: 20),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: modern ? maxHeight : 0,
        maxHeight: maxHeight,
        maxWidth: 390,
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          modern ? 16 : 24,
          16,
          (modern ? 24 : 32) + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          children: [
            if (modern) ...[
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: configuredColor(context, 'var(--color-text-3)'),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              SizedBox(height: short ? 16 : 24),
              SizedBox(
                height: 28,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        t('share'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          height: 28 / 20,
                        ),
                      ),
                    ),
                    close,
                  ],
                ),
              ),
              SizedBox(height: short ? 20 : 31),
            ],
            _displayOptions(context),
            SizedBox(height: modern ? 12 : 20),
            LayoutBuilder(
              builder: (context, constraints) {
                final width = min(
                  widget.modern ? 358.0 : 320.0,
                  constraints.maxWidth,
                );
                return SizedBox(
                  width: width,
                  height: width * (widget.modern ? 480 / 358 : 500 / 320),
                  child: FittedBox(
                    child: RepaintBoundary(
                      key: _capture,
                      child: TradeSharePoster(
                        order: widget.order,
                        modern: widget.modern,
                        user: {...state.user, 'avatar': _avatar},
                        images: _images,
                        qrUrl: _url,
                        locale: state.locale,
                        translate: t,
                        timezoneHours: _timezone,
                        greenUp: state.greenUp,
                        ratio: _ratio,
                        backgroundIndex: _background,
                        sloganIndex: _slogan,
                      ),
                    ),
                  ),
                );
              },
            ),
            SizedBox(height: modern && !short ? 35 : 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: t(
                    widget.modern
                        ? 'position_manager.pm2_share_download'
                        : 'click_download',
                  ),
                  onPressed: _busy || !_ready
                      ? null
                      : () => _export(share: false),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 40,
                    height: 40,
                  ),
                  icon: S86Image(
                    widget.modern
                        ? 'assets/images/positionmanager2/share-poster/download.svg'
                        : 'assets/images/share-poster/icon_download${Theme.of(context).brightness == Brightness.dark ? '_dark' : ''}.svg',
                    width: 40,
                    height: 40,
                  ),
                ),
                if (!kIsWeb) ...[
                  const SizedBox(width: 16),
                  IconButton(
                    tooltip: t('share'),
                    onPressed: _busy || !_ready
                        ? null
                        : () => _export(share: true),
                    icon: const Icon(Icons.ios_share, size: 28),
                  ),
                ],
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.only(left: 12),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
              ],
            ),
            if (!modern) ...[const SizedBox(height: 24), close],
          ],
        ),
      ),
    );
  }
}

/// 固定 358×480 的原生画布；展示和导出的 PNG 使用同一棵组件树。
class TradeSharePoster extends StatelessWidget {
  const TradeSharePoster({
    super.key,
    required this.order,
    required this.user,
    required this.qrUrl,
    required this.locale,
    required this.translate,
    this.timezoneHours = 8,
    this.greenUp = true,
    this.ratio = false,
    this.backgroundIndex = 0,
    this.sloganIndex = 0,
    this.images = const {},
    this.modern = true,
  });
  final Map<String, dynamic> order, user;
  final Map<String, ui.Image> images;
  final String qrUrl, locale;
  final String Function(String) translate;
  final int timezoneHours, backgroundIndex, sloganIndex;
  final bool greenUp, ratio, modern;
  @override
  Widget build(BuildContext context) {
    Widget picture(
      String source, {
      double? width,
      double? height,
      BoxFit fit = BoxFit.contain,
    }) => images.containsKey(source)
        ? RawImage(
            image: images[source],
            width: width,
            height: height,
            fit: fit,
          )
        : S86Image(source, width: width, height: height, fit: fit);
    if (!modern) return _classicPoster(context, picture);
    final profit = tradePosterProfit(order);
    final direction = tradePosterDirection(order['direction']);
    final rise = greenUp ? const Color(0xff009e4a) : const Color(0xffea394c);
    final fall = greenUp ? const Color(0xffea394c) : const Color(0xff009e4a);
    final color = profit > 0
        ? rise
        : profit < 0
        ? fall
        : const Color(0xff111318);
    final exact = ['zh-CN', 'zh-TW', 'en-US'].contains(locale);
    final slogan = translate(
      'position_manager.${exact ? 'pm2_share' : 'pm_share'}_slogan_${profit < 0 ? 'loss' : 'profit'}_${sloganIndex % 3 + 1}',
    ).trim().split('\n');
    final alias = textValue(
      order['symbol_alias'] ?? order['alias'] ?? order['displayName'],
    );
    final ts = _number(
      order['open_time'] ?? order['created_time'] ?? order['close_time'],
    );
    final date = ts == null
        ? DateTime.now().toUtc()
        : DateTime.fromMillisecondsSinceEpoch(
            (ts.abs() < 100000000000 ? ts * 1000 : ts).round(),
            isUtc: true,
          );
    final amount =
        '${profit > 0 ? '+' : ''}${NumberFormat('#,##0.00', 'en_US').format(profit)}';
    return SizedBox(
      width: 358,
      height: 480,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: DefaultTextStyle(
          style: const TextStyle(
            color: Color(0xff111318),
            fontFamily: 'packages/s86_app/SourceHanSansCN',
          ),
          child: Stack(
            children: [
              Positioned.fill(
                child: picture(
                  'assets/images/positionmanager2/share-poster/poster-background-${profit < 0 ? 'loss-' : ''}${backgroundIndex % 2 + 1}.png',
                  width: 358,
                  height: 480,
                  fit: BoxFit.cover,
                ),
              ),
              Positioned(
                top: 25,
                left: 20,
                child: Row(
                  children: [
                    ClipOval(
                      child: picture(
                        textValue(
                          user['avatar'],
                          'assets/images/profile/avatar.svg',
                        ),
                        width: 40,
                        height: 40,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 180,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            textValue(user['nickname'] ?? user['name'], '--'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              height: 1.45,
                            ),
                          ),
                          Text(
                            DateFormat(
                              'yyyy/MM/dd HH:mm',
                            ).format(date.add(Duration(hours: timezoneHours))),
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xff5e6672),
                              height: 1.33,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                top: 125,
                left: 20,
                width: 230,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      slogan.first,
                      style: const TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w700,
                        height: 1.44,
                        letterSpacing: -.64,
                      ),
                    ),
                    if (slogan.length > 1)
                      Text(
                        slogan.skip(1).join(' '),
                        style: const TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w700,
                          height: 1.44,
                          letterSpacing: -.64,
                          color: Color(0xff2d7aff),
                        ),
                      ),
                  ],
                ),
              ),
              Positioned(
                top: 272,
                left: 30,
                width: 180,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      textValue(order['symbol'], '--'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        height: 1.12,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: (direction == 0 ? rise : fall).withValues(
                              alpha: .1,
                            ),
                            borderRadius: BorderRadius.circular(2),
                          ),
                          child: Text(
                            direction == null
                                ? '--'
                                : translate(
                                    direction == 0
                                        ? 'long_position'
                                        : 'short_position',
                                  ),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: direction == null
                                  ? Colors.grey
                                  : direction == 0
                                  ? rise
                                  : fall,
                              height: 1.45,
                            ),
                          ),
                        ),
                        if (alias.isNotEmpty) ...[
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              alias,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xff5e6672),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 5),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        ratio ? tradePosterRatio(order) : amount,
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w500,
                          height: 1.23,
                          color: color,
                        ),
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      translate(
                        'position_manager.pm_share_current_profit_order',
                      ),
                      style: const TextStyle(
                        fontSize: 11,
                        height: 1.45,
                        color: Color(0xff8b929d),
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 13,
                bottom: 24,
                child: picture(
                  'assets/images/positionmanager2/share-poster/brand-${locale.startsWith('zh') ? 'zh' : 'en'}.svg',
                  height: 28,
                ),
              ),
              Positioned(
                left: 120,
                right: 11,
                bottom: 14,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        translate(
                          'position_manager.${exact ? 'pm2_share' : 'pm_share'}_qr_tip',
                        ),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          fontSize: 11,
                          height: 1.45,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: QrImageView(
                        data: qrUrl,
                        size: 48,
                        padding: const EdgeInsets.all(2),
                        backgroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _classicPoster(
    BuildContext context,
    Widget Function(String, {double? width, double? height, BoxFit fit})
    picture,
  ) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final profit = tradePosterProfit(order),
        direction = tradePosterDirection(order['direction']);
    final rise = greenUp ? const Color(0xff009e4a) : const Color(0xffea394c);
    final fall = greenUp ? const Color(0xffea394c) : const Color(0xff009e4a);
    final text = Theme.of(context).colorScheme.onSurface;
    final rawTime = _number(
      order['open_time'] ?? order['created_time'] ?? order['close_time'],
    );
    final date = rawTime == null
        ? DateTime.now().toUtc()
        : DateTime.fromMillisecondsSinceEpoch(
            (rawTime < 1e12 ? rawTime * 1000 : rawTime).round(),
            isUtc: true,
          );
    final value = ratio
        ? tradePosterRatio(order)
        : '${profit > 0 ? '+' : ''}${NumberFormat('#,##0.00', 'en_US').format(profit)}';
    return Container(
      key: const ValueKey('trade-poster-classic'),
      width: 320,
      height: 500,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, .3712, 1],
          colors: dark
              ? [
                  const Color(0xff1c2a40),
                  Theme.of(context).colorScheme.surface,
                  Theme.of(context).colorScheme.surface,
                ]
              : const [Color(0xffd6e6ff), Colors.white, Colors.white],
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: DefaultTextStyle(
        style: TextStyle(
          color: text,
          fontFamily: 'packages/s86_app/SourceHanSansCN',
        ),
        child: Stack(
          children: [
            Positioned(
              top: 14,
              left: 14,
              right: 14,
              child: Row(
                children: [
                  ClipOval(
                    child: picture(
                      textValue(
                        user['avatar'],
                        'assets/images/profile/avatar.svg',
                      ),
                      width: 35,
                      height: 35,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          textValue(user['nickname'] ?? user['name'], '--'),
                          style: const TextStyle(fontSize: 14),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          DateFormat(
                            'yyyy/MM/dd HH:mm',
                          ).format(date.add(Duration(hours: timezoneHours))),
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              top: 79,
              left: 14,
              right: 14,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      textValue(order['symbol'], '--'),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: (direction == 0 ? rise : fall).withValues(
                        alpha: .1,
                      ),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      direction == null
                          ? '--'
                          : translate(
                              direction == 0
                                  ? 'long_position'
                                  : 'short_position',
                            ),
                      style: TextStyle(
                        fontSize: 10,
                        color: direction == null
                            ? text
                            : direction == 0
                            ? rise
                            : fall,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              top: 115,
              left: 28.5,
              child: picture(
                'assets/images/share-poster/poster_divider${dark ? '_dark' : ''}.svg',
                width: 263,
                height: 7,
              ),
            ),
            Positioned(
              top: 130,
              left: 14,
              right: 14,
              child: Column(
                children: [
                  Text(
                    value,
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w500,
                      color: profit > 0
                          ? rise
                          : profit < 0
                          ? fall
                          : text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    translate('position_manager.pm_share_current_profit_order'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
            Positioned(
              top: 199,
              left: 14,
              right: 14,
              child: Text(
                translate(
                  'position_manager.pm_share_slogan_${profit < 0 ? 'loss' : 'profit'}_${sloganIndex % 8 + 1}',
                ),
                textAlign: TextAlign.center,
                maxLines: 2,
                style: const TextStyle(fontSize: 14, height: 1.4),
              ),
            ),
            Positioned(
              top: 227,
              left: 60,
              child: picture(
                tradePosterIllustration(profit),
                width: 200,
                height: 200,
              ),
            ),
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                height: 65,
                padding: const EdgeInsets.fromLTRB(12, 5, 12, 12),
                color: Theme.of(context).colorScheme.surface,
                child: Row(
                  children: [
                    picture(
                      'assets/images/share-poster/logo_h${dark ? '_dark' : ''}.svg',
                      width: 68,
                      height: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        translate('position_manager.pm_share_qr_tip'),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: const TextStyle(fontSize: 11, height: 1.45),
                      ),
                    ),
                    const SizedBox(width: 12),
                    QrImageView(
                      data: qrUrl,
                      size: 50,
                      padding: const EdgeInsets.all(2),
                      backgroundColor: Colors.white,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
