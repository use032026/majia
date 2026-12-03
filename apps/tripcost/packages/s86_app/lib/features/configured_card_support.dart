import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../core/app_scope.dart';
import '../widgets/s86_widgets.dart';
import 'bonus_settlement.dart';
import 'customer_service_badge.dart';
import 'webview_launch.dart';

String configuredAmount(dynamic value) {
  final number = num.tryParse('$value');
  return number == null || !number.isFinite
      ? '— —'
      : NumberFormat('#,##0.00', 'en_US').format(number);
}

class ConfiguredReadCard extends StatefulWidget {
  const ConfiguredReadCard({
    super.key,
    required this.read,
    required this.builder,
    this.allowGuest = false,
    this.keepContentOnError = false,
    this.loading,
    this.refreshOnReturn = false,
    this.refreshOnForeground = false,
  });
  final Future<Map<String, dynamic>> Function(BuildContext) read;
  final Widget Function(BuildContext, Map<String, dynamic>) builder;
  final bool allowGuest;
  final bool keepContentOnError;
  final Widget? loading;
  final bool refreshOnReturn;
  final bool refreshOnForeground;
  @override
  State<ConfiguredReadCard> createState() => ConfiguredReadCardState();
}

class ConfiguredReadCardState extends State<ConfiguredReadCard>
    with WidgetsBindingObserver, RouteAware {
  String _owner = '';
  Object? _appOwner;
  RouteObserver<PageRoute<dynamic>>? _pageRoutes;
  PageRoute<dynamic>? _pageRoute;
  bool? _wasVisible;
  bool _backgrounded = false;
  bool _refreshPending = false, _refreshQueued = false;
  late Future<Map<String, dynamic>> _future;

  bool get _observesLifecycle =>
      widget.refreshOnReturn || widget.refreshOnForeground;

  @override
  void initState() {
    super.initState();
    if (_observesLifecycle) _observeLifecycle();
  }

  @override
  void didUpdateWidget(covariant ConfiguredReadCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final observedLifecycle =
        oldWidget.refreshOnReturn || oldWidget.refreshOnForeground;
    if (_observesLifecycle && !observedLifecycle) {
      _observeLifecycle();
    } else if (!_observesLifecycle && observedLifecycle) {
      WidgetsBinding.instance.removeObserver(this);
      _backgrounded = false;
    }
    if (oldWidget.refreshOnReturn != widget.refreshOnReturn) _observePage();
  }

  void _observeLifecycle() {
    final binding = WidgetsBinding.instance;
    _backgrounded = switch (binding.lifecycleState) {
      AppLifecycleState.hidden || AppLifecycleState.paused => true,
      _ => false,
    };
    binding.addObserver(this);
  }

  void _observePage() {
    final route = widget.refreshOnReturn ? ModalRoute.of(context) : null;
    final page = route is PageRoute<dynamic> ? route : null;
    final routes = page == null ? null : AppScope.pageRoutesOf(context);
    if (routes == _pageRoutes && page == _pageRoute) return;
    _pageRoutes?.unsubscribe(this);
    _pageRoutes = routes;
    _pageRoute = page;
    if (page != null) routes?.subscribe(this, page);
  }

  @override
  void didPopNext() => _requestRefresh();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _backgrounded = true;
    } else if (state == AppLifecycleState.resumed && _backgrounded) {
      _backgrounded = false;
      if (widget.refreshOnForeground || _refreshPending) _requestRefresh();
    }
  }

  void _requestRefresh() {
    _refreshPending = true;
    if (_refreshQueued) return;
    _refreshQueued = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _refreshQueued = false;
      if (mounted &&
          _refreshPending &&
          !_backgrounded &&
          ModalRoute.isCurrentOf(context) != false) {
        setState(_refresh);
      }
    });
    binding.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _pageRoutes?.unsubscribe(this);
    if (_observesLifecycle) {
      WidgetsBinding.instance.removeObserver(this);
    }
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _observePage();
    final app = AppScope.of(context);
    final line = widget.refreshOnForeground ? app.api.accessLineGeneration : 0;
    final owner =
        '${app.api.sessionGeneration}:${app.locale}:${app.loggedIn}:$line';
    final visible =
        !_observesLifecycle || ModalRoute.isCurrentOf(context) != false;
    final returning =
        widget.refreshOnReturn &&
        _pageRoutes == null &&
        _wasVisible == false &&
        visible;
    _wasVisible = visible;
    if (owner != _owner || !identical(_appOwner, app)) {
      _owner = owner;
      _appOwner = app;
      _refreshPending = true;
      if (!visible || _backgrounded) _future = Future.value({});
    }
    if (returning) _refreshPending = true;
    if (_refreshPending && visible && !_backgrounded) _refresh();
  }

  void _refresh() {
    _refreshPending = false;
    _read();
  }

  void _read() {
    _future = widget.allowGuest || AppScope.of(context).loggedIn
        ? widget.read(context)
        : Future.value({});
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
    future: _future,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return widget.loading ??
            const SizedBox(height: 80, child: LoadingView());
      }
      if (snapshot.hasError && !widget.keepContentOnError) {
        return SizedBox(
          height: 150,
          child: ErrorView(
            message: '${snapshot.error}',
            onRetry: () => setState(_read),
          ),
        );
      }
      return widget.builder(context, snapshot.data ?? {});
    },
  );
}

String configuredWebUrl(
  BuildContext context,
  String path, {
  bool siteRoot = false,
}) {
  final appBase = AppScope.of(
    context,
  ).h5BaseUrl.replaceFirst(RegExp(r'/+$'), '');
  final base = siteRoot
      ? appBase.replaceFirst(RegExp(r'/polymer$', caseSensitive: false), '')
      : appBase;
  return '$base${path.isEmpty || path.startsWith('/') || path.startsWith('?') || path.startsWith('#') ? path : '/$path'}';
}

Future<void> openConfiguredItem(
  BuildContext context,
  Map<String, dynamic> item, {
  bool navigation = false,
}) async {
  final model = {
    ...item,
    ...asMap(item['routerModel'] ?? item['router_model']),
  };
  var router = textValue(model['router']);
  var link = textValue(model['link']);
  final target = Uri.tryParse(router.isNotEmpty ? router : link);
  if (target != null &&
      !target.hasScheme &&
      !target.hasAuthority &&
      target.path == bonusSettlementRoute) {
    await openBonusSettlement(context);
    return;
  }
  final logicalPath = (link.isEmpty ? router : link).trim();
  final plan = logicalPath == '/davmu/documentary/plan';
  if (navigation && (plan || logicalPath == '/davmu/documentary/statement')) {
    final hidden = terminalEntryForCurrentCustomer(context, model);
    if (hidden != null) {
      await showTerminalEntryNotice(context, hidden);
      return;
    }
    final app = AppScope.of(context);
    final links = asMap(app.schema['h5_config']);
    var destination = (key: 'copy_trading_explanation_url', path: logicalPath);
    if (plan) {
      destination = (key: 'trader_exam_url', path: '/davmu/exam/');
      if (app.loggedIn && app.api.isCustomer) {
        final route = ModalRoute.of(context);
        final generation = app.api.sessionGeneration;
        final tab = app.tabIndex;
        final schema = app.schema;
        try {
          final identity = asMap(
            await app.api.get('/violet/api/copytrading/is_signal_provider'),
          );
          if (identity['is_take_exam'] == true) {
            destination = (
              key: 'trader_center_url',
              path: '/davmu/documentary/detail/management',
            );
          }
        } on Exception {
          // 与源配置一致，身份读取失败时仍使用考试入口。
        }
        if (!context.mounted ||
            route?.isCurrent == false ||
            !identical(AppScope.of(context), app) ||
            app.api.sessionGeneration != generation ||
            !app.loggedIn ||
            app.tabIndex != tab ||
            !identical(app.schema, schema)) {
          return;
        }
      }
    }
    final configured = textValue(links[destination.key]).trim();
    router = '/web';
    link = configured.isNotEmpty
        ? configured
        : configuredWebUrl(context, destination.path, siteRoot: true);
    model['router'] = router;
    model['link'] = link;
  }
  if (!context.mounted) return;
  final params = <String, dynamic>{
    ...asMap(model['params']),
    if (['/mine/transfer', '/mine/wallet/transfer'].contains(router))
      'type': 'real',
  };
  if (isConfiguredCustomerService(context, model)) {
    await openLink(context, '/mine/service', params: {'fallbackUrl': link});
  } else if (router == '/web' ||
      router == '/webview' ||
      router == '/webview/outer') {
    await openLink(
      context,
      router == '/web'
          ? (link.endsWith('.html') ? '/webview/outer' : '/webview')
          : router,
      params: {
        ...params,
        'url': link.isNotEmpty ? link : textValue(params['url']),
        'title': model['title'],
        if (kIsWeb && link.isNotEmpty)
          'webviewSource': H5WebviewSource.configured,
      },
    );
  } else {
    await openLink(context, router.isNotEmpty ? router : link, params: params);
  }
}

String configuredImage(
  BuildContext context,
  Map<String, dynamic> item,
  String key,
) {
  final themed = Theme.of(context).brightness == Brightness.dark
      ? textValue(item['${key}_dark'])
      : '';
  return themed.isNotEmpty ? themed : textValue(item[key]);
}
