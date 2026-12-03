import 'dart:convert';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../core/app_scope.dart';
import '../core/terminal_entry_rules.dart';
import '../features/online_business_page.dart' show onlineBusinessPageIsLegal;

Map<String, String> bundledRemoteAssets = {};

Future<void> loadBundledRemoteAssets() async {
  final value = jsonDecode(
    await rootBundle.loadString(
      'packages/s86_app/assets/config/remote_assets.json',
    ),
  );
  bundledRemoteAssets = Map<String, String>.from(value as Map);
  bundledRemoteAssets.addAll(
    Map<String, String>.from(
      jsonDecode(
            await rootBundle.loadString(
              'packages/s86_app/assets/config/asset_aliases.json',
            ),
          )
          as Map,
    ),
  );
}

Map<String, dynamic> asMap(dynamic value) {
  if (value is Map) return Map<String, dynamic>.from(value);
  if (value is String) {
    try {
      return asMap(jsonDecode(value));
    } catch (_) {
      return {};
    }
  }
  return {};
}

List<Map<String, dynamic>> asMaps(dynamic value) => value is List
    ? value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
    : <Map<String, dynamic>>[];

String configuredCardStyle(Map<String, dynamic> card) {
  final style = textValue(card['style'] ?? card['card_style']);
  final fallback = style.isEmpty ? textValue(card['type']) : style;
  return fallback == 'web' ? 'web_' : fallback;
}

/// 后台卡片允许原始 JSON 字符串；解码与显示、入口过滤共用同一负载。
dynamic configuredCardPayload(Map<String, dynamic> card) {
  final raw = card['payloadObj'] ?? card['payload'];
  if (raw is String) {
    try {
      return jsonDecode(raw);
    } catch (_) {
      return <String, dynamic>{};
    }
  }
  return raw ?? <String, dynamic>{};
}

// 仅在字符串卡片负载需要适配时复制容器，原后台配置保持不变。
dynamic _normalizeConfiguredPayloads(dynamic value) {
  if (value is List) {
    final next = value.map(_normalizeConfiguredPayloads).toList();
    return List.generate(
          value.length,
          (i) => identical(value[i], next[i]),
        ).every((same) => same)
        ? value
        : next;
  }
  if (value is Map) {
    Map<String, dynamic>? changed;
    final raw = value['payloadObj'] ?? value['payload'];
    if (raw is String &&
        ['style', 'card_style', 'type'].any(value.containsKey)) {
      changed = Map<String, dynamic>.from(value);
      changed['payloadObj'] = configuredCardPayload(changed);
    }
    final current = changed ?? value;
    for (final entry in current.entries.toList()) {
      if (entry.value is! Map && entry.value is! List) continue;
      final next = _normalizeConfiguredPayloads(entry.value);
      if (!identical(next, entry.value)) {
        changed ??= Map<String, dynamic>.from(value);
        changed[entry.key] = next;
      }
    }
    return changed ?? value;
  }
  return value;
}

/// 后台显式路由优先，未配置路由时仅沿用源页面编码的两个兼容映射。
String configuredTabPath(Map<String, dynamic> tab) {
  final path = textValue(asMap(tab['page'])['router']).trim();
  if (path.isNotEmpty) {
    return path == '/home' && tab['is_home'] == true ? '/' : path;
  }
  return const {
        'page-market': '/market',
        'page-positionmanager': '/positionmanager',
      }[textValue(tab['page_code'] ?? tab['pageCode'])] ??
      '/';
}

const positionManagerTabs = [
  'handleStash',
  'pendingOrder',
  'todayDeal',
  'history',
  'historyPending',
];

String textValue(dynamic value, [String fallback = '']) =>
    value == null ? fallback : '$value';

FontWeight configuredFontWeight(
  dynamic raw, [
  FontWeight fallback = FontWeight.w400,
]) => switch (textValue(raw)) {
  '100' => FontWeight.w100,
  '200' => FontWeight.w200,
  'light' || '300' => FontWeight.w300,
  'regular' || 'normal' || '400' => FontWeight.w400,
  'medium' || '500' => FontWeight.w500,
  'semibold' || '600' => FontWeight.w600,
  'bold' || '700' => FontWeight.w700,
  '800' => FontWeight.w800,
  '900' => FontWeight.w900,
  _ => fallback,
};

/// H5 HandleTextColorClass：正文中的已知中性色随主题变化。
Color configuredColor(BuildContext context, dynamic raw, [Color? fallback]) {
  const aliases = {
    '#111318': 'var(--color-text)',
    '#000000': 'var(--color-text)',
    '#5e6672': 'var(--color-text-2)',
    '#60656d': 'var(--color-text-2)',
    '#8b929d': 'var(--color-text-3)',
    '#9a9da2': 'var(--color-text-3)',
    '#98a0aa': 'var(--color-text-4)',
    '#d9d9d9': 'var(--color-text-4)',
  };
  final value = textValue(raw).toLowerCase().trim();
  return configuredRawColor(context, aliases[value] ?? value, fallback);
}

/// H5 HandleBackgroundColorClass 区分页面 B1/B2 和卡片 C1/C2。
Color configuredBackgroundColor(
  BuildContext context,
  dynamic raw, [
  Color? fallback,
  bool card = true,
]) {
  final value = textValue(raw).toLowerCase().trim();
  final mapping = <String, String>{
    '#f7f9fc': 'var(--color-bg-card)',
    '#f4f6fa': 'var(--color-bg-2)',
    '#eef2f8': 'var(--color-bg-3)',
    '#f7f7f7': card ? 'var(--color-bg-card)' : 'var(--color-bg-2)',
    '#ffffff': card ? 'var(--color-bg-card-2)' : 'var(--color-bg)',
    '#fff': card ? 'var(--color-bg-card-2)' : 'var(--color-bg)',
    if (card) '#feffff': 'var(--color-bg-card-2)',
    if (!card) '#f8f8f8': 'var(--color-bg-2)',
    if (!card) '#f6f7f7': 'var(--color-bg-2)',
  };
  return configuredRawColor(context, mapping[value] ?? value, fallback);
}

/// 图片叠字、CTA 与任意自定义颜色保留 CSS 原色及透明度。
Color configuredRawColor(BuildContext context, dynamic raw, [Color? fallback]) {
  final theme = Theme.of(context), dark = theme.brightness == Brightness.dark;
  final value = textValue(raw).toLowerCase().trim();
  final greenUp =
      context
          .dependOnInheritedWidgetOfExactType<AppScope>()
          ?.notifier
          ?.greenUp ??
      true;
  const green = Color(0xff009e4a), red = Color(0xffea394c);
  final semantic = <String, Color>{
    'var(--color-theme)': theme.colorScheme.primary,
    'var(--color-on-theme)': Colors.white,
    'var(--button-primary-text)': Colors.white,
    'var(--color-theme-soft)': const Color(0xffe4eeff),
    'var(--color-theme-pressed)': const Color(0xffe4eeff),
    'var(--color-brand-secondary)': const Color(0xff475569),
    'var(--color-text)': theme.colorScheme.onSurface,
    'var(--color-text-2)': dark
        ? const Color(0xffa8afb8)
        : const Color(0xff5e6672),
    'var(--color-text-3)': dark
        ? const Color(0xff747b87)
        : const Color(0xff8b929d),
    'var(--color-text-4)': dark
        ? const Color(0xff6c7380)
        : const Color(0xff98a0aa),
    'var(--color-bg)': theme.scaffoldBackgroundColor,
    'var(--color-bg-2)': dark
        ? const Color(0xff111318)
        : const Color(0xfff4f6fa),
    'var(--color-bg-3)': dark
        ? const Color(0xff222733)
        : const Color(0xffeef2f8),
    'var(--color-bg-card)': dark
        ? const Color(0xff111318)
        : const Color(0xfff7f9fc),
    'var(--color-bg-card-2)': dark ? const Color(0xff181b22) : Colors.white,
    'var(--color-popup-bg)': dark ? const Color(0xff111318) : Colors.white,
    'var(--color-popup-overlay)': Colors.black.withValues(
      alpha: dark ? .64 : .56,
    ),
    'var(--color-border)': theme.dividerColor,
    'var(--color-success)': green,
    'var(--color-sub)': green,
    'var(--color-danger)': red,
    'var(--color-warning)': const Color(0xfffc820a),
    'var(--color-success-soft)': dark
        ? const Color(0xff183a2a)
        : const Color(0xffe8f8f2),
    'var(--color-danger-soft)': dark
        ? const Color(0xff4a232a)
        : const Color(0xfffff0f3),
    'var(--color-warning-soft)': const Color(0xfffff4e8),
    'var(--color-up)': greenUp ? green : red,
    'var(--color-down)': greenUp ? red : green,
    'var(--market-green)': green,
    'var(--market-red)': red,
    'transparent': Colors.transparent,
    'white': Colors.white,
    'black': Colors.black,
  };
  if (semantic.containsKey(value)) return semantic[value]!;
  if (value.startsWith('#')) {
    var hex = value.substring(1);
    if (hex.length == 3 || hex.length == 4) {
      hex = hex.split('').map((c) => '$c$c').join();
    }
    if (hex.length == 6) {
      hex = 'ff$hex';
    } else if (hex.length == 8) {
      hex = '${hex.substring(6)}${hex.substring(0, 6)}';
    }
    final parsed = int.tryParse(hex, radix: 16);
    if (parsed != null && hex.length == 8) return Color(parsed);
  }
  final rgba = RegExp(r'^rgba?\(([^)]+)\)$').firstMatch(value);
  if (rgba != null) {
    final parts = rgba.group(1)!.split(',').map((p) => p.trim()).toList();
    double? component(String part, double max) {
      final percent = part.endsWith('%');
      final number = double.tryParse(
        percent ? part.substring(0, part.length - 1) : part,
      );
      return number == null || !number.isFinite
          ? null
          : (percent ? number * max / 100 : number).clamp(0, max);
    }

    if (parts.length == 3 || parts.length == 4) {
      final r = component(parts[0], 255),
          g = component(parts[1], 255),
          b = component(parts[2], 255),
          a = parts.length == 4 ? component(parts[3], 1) : 1.0;
      if (r != null && g != null && b != null && a != null) {
        return Color.fromRGBO(r.round(), g.round(), b.round(), a);
      }
    }
  }
  return fallback ?? theme.colorScheme.onSurface;
}

class S86Image extends StatelessWidget {
  const S86Image(
    this.source, {
    super.key,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.color,
  });
  final String source;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final content = _buildImage(context);
    return color == null
        ? content
        : ColorFiltered(
            colorFilter: ColorFilter.mode(color!, BlendMode.srcIn),
            child: content,
          );
  }

  Widget _buildImage(BuildContext context) {
    var src = bundledRemoteAssets[source] ?? source;
    if (src.startsWith('@/assets/')) {
      src = src.replaceFirst('@/assets/', 'assets/');
    }
    if (src.startsWith('/src/assets/')) {
      src = src.replaceFirst('/src/assets/', 'assets/');
    }
    if (src.startsWith('src/assets/')) {
      src = src.replaceFirst('src/assets/', 'assets/');
    }
    if (src.startsWith('//')) src = 'https:$src';
    if (src.startsWith('/')) {
      src = '${AppScope.of(context).runtime.staticBaseUrl}$src';
    }
    final fallback = SizedBox(
      width: width,
      height: height,
      child: Icon(
        Icons.image_outlined,
        color: Theme.of(context).disabledColor,
        size: (height ?? 24).clamp(16, 32),
      ),
    );
    if (src.isEmpty) return SizedBox(width: width, height: height);
    final svg = Uri.tryParse(src)?.path.toLowerCase().endsWith('.svg') ?? false;
    if (src.startsWith('assets/')) {
      return svg
          ? SvgPicture.asset(
              src,
              package: 's86_app',
              width: width,
              height: height,
              fit: fit,
              placeholderBuilder: (_) => fallback,
              errorBuilder: (_, _, _) => fallback,
            )
          : Image.asset(
              src,
              package: 's86_app',
              width: width,
              height: height,
              fit: fit,
              errorBuilder: (_, _, _) => fallback,
            );
    }
    if (src.startsWith('https://') || src.startsWith('http://')) {
      return svg
          ? SvgPicture.network(
              src,
              width: width,
              height: height,
              fit: fit,
              placeholderBuilder: (_) => fallback,
              errorBuilder: (_, _, _) => fallback,
            )
          : Image.network(
              src,
              width: width,
              height: height,
              fit: fit,
              errorBuilder: (_, _, _) => fallback,
            );
    }
    return fallback;
  }
}

class PageFrame extends StatelessWidget {
  const PageFrame({
    super.key,
    required this.title,
    required this.child,
    this.actions,
    this.bottomNavigationBar,
  });
  final String title;
  final Widget child;
  final List<Widget>? actions;
  final Widget? bottomNavigationBar;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title), actions: actions),
    body: SafeArea(top: false, child: child),
    bottomNavigationBar: bottomNavigationBar,
  );
}

class LoadingView extends StatelessWidget {
  const LoadingView({super.key});
  @override
  Widget build(BuildContext context) =>
      const Center(child: CircularProgressIndicator(strokeWidth: 2));
}

class ErrorView extends StatelessWidget {
  const ErrorView({
    super.key,
    required this.message,
    required this.onRetry,
    this.secondaryAction,
  });
  final String message;
  final VoidCallback onRetry;
  final Widget? secondaryAction;
  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.wifi_off_rounded,
            size: 42,
            color: Theme.of(context).disabledColor,
          ),
          const SizedBox(height: 16),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: onRetry,
            child: Text(AppScope.of(context).t('startup_retry')),
          ),
          ?secondaryAction,
        ],
      ),
    ),
  );
}

class EmptyView extends StatelessWidget {
  const EmptyView({super.key, this.message});
  final String? message;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final compact =
          constraints.hasBoundedHeight && constraints.maxHeight < 200;
      return Center(
        child: SingleChildScrollView(
          child: Padding(
            padding: EdgeInsets.all(compact ? 8 : 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                S86Image(
                  'assets/images/common/empty.png',
                  width: compact ? 88 : 132,
                  height: compact ? 72 : 112,
                ),
                const SizedBox(height: 12),
                Text(
                  message ?? AppScope.of(context).t('noData'),
                  style: Theme.of(context).textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

Widget primaryButton(
  BuildContext context,
  String label,
  VoidCallback? onPressed,
) => FilledButton(onPressed: onPressed, child: Text(label));

void showMessage(BuildContext context, String message) => ScaffoldMessenger.of(
  context,
).showSnackBar(SnackBar(content: Text(message)));

List<String> _configuredCopyTradingUrls(BuildContext context) {
  final links = asMap(AppScope.of(context).schema['h5_config']);
  return [
        'copy_trading_explanation_url',
        'trader_center_url',
        'trader_exam_url',
      ]
      .map((key) => textValue(links[key]))
      .where((value) => value.isNotEmpty)
      .toList();
}

TerminalHiddenEntry? terminalEntryForCurrentCustomer(
  BuildContext context,
  Map<String, dynamic> entry,
) {
  final app = AppScope.of(context);
  if (!app.loggedIn || !isTerminalCustomer(app.user, app.account)) return null;
  return terminalHiddenEntry(
    entry,
    copyTradingUrls: _configuredCopyTradingUrls(context),
  );
}

dynamic configurationForCurrentCustomer(BuildContext context, dynamic value) {
  final app = AppScope.of(context);
  final normalized = _normalizeConfiguredPayloads(value);
  return app.loggedIn && isTerminalCustomer(app.user, app.account)
      ? withoutTerminalEntries(
          normalized,
          copyTradingUrls: _configuredCopyTradingUrls(context),
        )
      : normalized;
}

Future<void> showTerminalEntryNotice(
  BuildContext context,
  TerminalHiddenEntry kind,
) {
  final app = AppScope.of(context);
  return showDialog<void>(
    context: context,
    builder: (sheet) => AlertDialog(
      title: Text(app.t('mt5Terminal.title')),
      content: Text(
        app.t(
          kind == TerminalHiddenEntry.trading
              ? 'mt5Terminal.tradeBlocked'
              : 'mt5Terminal.featureUnavailable',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(sheet),
          child: Text(app.t('confirm')),
        ),
      ],
    ),
  );
}

bool isNativeLegalWebview(Uri url, Map<String, dynamic> schema) {
  if (kIsWeb ||
      (defaultTargetPlatform != TargetPlatform.iOS &&
          defaultTargetPlatform != TargetPlatform.android) ||
      (!url.isScheme('http') && !url.isScheme('https')) ||
      url.host.isEmpty ||
      url.userInfo.isNotEmpty) {
    return false;
  }
  final links = asMap(schema['h5_config']);
  return onlineBusinessPageIsLegal(
    url,
    legalLinks: [
      textValue(links['user_agreement_url']),
      textValue(links['privacy_policy_url']),
    ],
  );
}

Future<void> openLink(
  BuildContext context,
  String raw, {
  Map<String, dynamic>? params,
}) async {
  if (raw.isEmpty) return;
  final hiddenEntry = terminalEntryForCurrentCustomer(context, {
    'router': raw,
    'link': params?['url'] ?? params?['link'],
  });
  if (hiddenEntry != null) {
    await showTerminalEntryNotice(context, hiddenEntry);
    return;
  }

  var target = raw;
  final uri = Uri.tryParse(raw);
  final arguments = <String, dynamic>{...?params};
  if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
    final app = AppScope.of(context);
    if (uri.host == Uri.parse(app.h5BaseUrl).host &&
        uri.fragment.startsWith('/') &&
        (textValue(arguments['presentation']).trim().toLowerCase() == 'h5' ||
            !isNativeLegalWebview(uri, app.schema))) {
      target = uri.fragment;
    } else {
      await Navigator.of(
        context,
      ).pushNamed('/external', arguments: {...arguments, 'url': raw});
      return;
    }
  }
  if (target.startsWith('#')) target = target.substring(1);
  final parsed = Uri.tryParse(target);
  if (parsed != null) {
    arguments.addAll(parsed.queryParameters);
    target = parsed.path;
  }
  final state = AppScope.of(context);
  final segments = target
      .trim()
      .replaceFirst(RegExp(r'^/+'), '')
      .split('/')
      .where((part) => part.isNotEmpty)
      .toList();
  if (segments.length >= 2 && segments.first == 'tabbar') {
    final tab = state.tabs
        .where(
          (tab) =>
              textValue(tab['page_code'] ?? tab['pageCode']) == segments[1],
        )
        .firstOrNull;
    if (tab != null) {
      final page = asMap(tab['page']);
      target = configuredTabPath(tab);
      if (segments.length >= 3) {
        final tabs = asMaps(asMap(page['nav'])['tabs']);
        final selected = tabs.indexWhere(
          (tab) =>
              textValue(tab['page_code'] ?? tab['pageCode']) == segments[2],
        );
        if (selected >= 0) {
          arguments.putIfAbsent('tabIndex', () => selected.toString());
        }
      }
      final blocked = terminalEntryForCurrentCustomer(context, {
        'router': target,
        'link': page['link'],
      });
      if (blocked != null) {
        await showTerminalEntryNotice(context, blocked);
        return;
      }
    }
  }
  final index = state.tabs.indexWhere((tab) {
    final path = configuredTabPath(tab);
    return path == target ||
        (tab['is_home'] == true && (target == '/' || target == '/home'));
  });
  final agentSection =
      target == '/agent' &&
      const {'referral', 'tier', 'rebate'}.contains(arguments['tab']);
  if (index >= 0 && !agentSection) {
    final positionTab =
        target == '/positionmanager' || target == '/positionmanager2'
        ? positionManagerTabs.indexOf(textValue(arguments['tab']))
        : -1;
    state.selectTab(
      index,
      pageTab: positionTab >= 0
          ? positionTab
          : int.tryParse(textValue(arguments['tabIndex'])),
    );
    Navigator.of(context).popUntil((route) => route.isFirst);
    return;
  }
  await Navigator.of(
    context,
  ).pushNamed(target.isEmpty ? '/' : target, arguments: arguments);
}
