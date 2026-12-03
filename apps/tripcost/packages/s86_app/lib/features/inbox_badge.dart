import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../widgets/s86_widgets.dart';
import 'inbox_page_events_stub.dart'
    if (dart.library.js_interop) 'inbox_page_events_web.dart'
    as page_events;

final _absoluteHttpPath = RegExp(
  r'^https?://[^/?#]+([^?#]*)',
  caseSensitive: false,
);

/// 与 H5 同样按真实目标识别，部署路径和片段保留原始编码。
bool matchesInboxEntry(
  Map<String, dynamic> item, {
  required String h5BaseUrl,
  required String currentOrigin,
}) {
  final nested = item['routerModel'] ?? item['router_model'];
  final model = nested == null ? item : asMap(nested);
  if (model['router'] != '/web' || model['link'] is! String) return false;
  final link = model['link'] as String;
  final basePath = _absoluteHttpPath.firstMatch(h5BaseUrl)?.group(1);
  final targetPath = _absoluteHttpPath.firstMatch(link)?.group(1);
  final base = Uri.tryParse(h5BaseUrl);
  final target = Uri.tryParse(link);
  if (basePath == null ||
      targetPath == null ||
      base == null ||
      target == null ||
      base.host.isEmpty ||
      target.host.isEmpty ||
      base.userInfo.isNotEmpty ||
      target.userInfo.isNotEmpty ||
      base.hasQuery ||
      base.hasFragment ||
      !target.hasFragment) {
    return false;
  }
  if (target.origin != base.origin && target.origin != currentOrigin) {
    return false;
  }
  final commonPath = '${basePath.replaceFirst(RegExp(r'/+$'), '')}/common';
  final hashPath = link.substring(link.indexOf('#') + 1).split('?').first;
  return (targetPath == commonPath || targetPath == '$commonPath/') &&
      (hashPath == '/inbox' || hashPath == '/inbox/');
}

bool isConfiguredInbox(BuildContext context, Map<String, dynamic> item) =>
    matchesInboxEntry(
      item,
      h5BaseUrl: AppScope.of(context).h5BaseUrl,
      currentOrigin: kIsWeb ? Uri.base.origin : '',
    );

bool? _readUnread(dynamic data) {
  final items = asMap(data)['items'];
  if (items is! List) return null;
  final totals = asMaps(items).where((item) => item['is_virtual_all'] == true);
  if (totals.length != 1) return null;
  final count = totals.single['unread_count'];
  if (count is! num ||
      !count.isFinite ||
      count < 0 ||
      count > 9007199254740991 ||
      count != count.truncateToDouble()) {
    return null;
  }
  return count > 0;
}

typedef _Customer = (AppState, String, String, String);

/// 当前应用会话内的首页红点状态，离开首页时保留最后一次有效结果。
class InboxBadgeScope extends StatelessWidget {
  const InboxBadgeScope({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      kIsWeb ? _WebInboxBadgeScope(child: child) : child;
}

class _WebInboxBadgeScope extends StatefulWidget {
  const _WebInboxBadgeScope({required this.child});
  final Widget child;

  @override
  State<_WebInboxBadgeScope> createState() => _WebInboxBadgeScopeState();
}

class _WebInboxBadgeScopeState extends State<_WebInboxBadgeScope>
    with WidgetsBindingObserver {
  final _visibleHomeEntries = <Object>{};
  _Customer? _customer;
  String? _invalidToken;
  String _token = '';
  bool _unread = false;
  bool _foreground = true;
  bool _queued = false;
  int _sequence = 0;
  late final VoidCallback _stopPageShow;

  @override
  void initState() {
    super.initState();
    _foreground = _isForeground(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
    _stopPageShow = page_events.listenInboxPageShow(_schedule);
  }

  static bool _isForeground(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = _isForeground(state);
    if (foreground && !_foreground) _schedule();
    _foreground = foreground;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = _currentCustomer;
    final token = next?.$1.api.token ?? '';
    if (next != _customer) {
      _customer = next;
      _sequence++;
      _unread = false;
      _invalidToken = null;
      _schedule();
    } else if (_invalidToken == _token && token != _token) {
      _schedule();
    }
    _token = token;
  }

  _Customer? get _currentCustomer {
    final app = AppScope.of(context);
    final api = app.api;
    final package = app.runtime.packageName;
    return app.loggedIn && api.isCustomer && package.isNotEmpty
        ? (app, api.customerSessionEpoch, api.userId, package)
        : null;
  }

  void _reportHome(Object owner, bool visible) {
    if (!visible) {
      _visibleHomeEntries.remove(owner);
      return;
    }
    final hadEntries = _visibleHomeEntries.isNotEmpty;
    _visibleHomeEntries.add(owner);
    if (!hadEntries) _schedule();
  }

  void _schedule() {
    if (_queued || !mounted) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (mounted) unawaited(_refresh());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _refresh() async {
    final customer = _currentCustomer;
    if (!_foreground ||
        _visibleHomeEntries.isEmpty ||
        customer == null ||
        customer != _customer) {
      return;
    }
    final api = customer.$1.api;
    final token = api.token;
    if (_invalidToken == token) return;
    final sequence = ++_sequence;
    bool current() =>
        mounted &&
        sequence == _sequence &&
        customer == _currentCustomer &&
        api.token == token;
    try {
      final unread = _readUnread(await api.getInboxNavigation());
      if (unread != null && current() && unread != _unread) {
        setState(() => _unread = unread);
      }
    } on ApiException catch (error) {
      if (current() && (error.sessionExpired || error.code == 20065)) {
        setState(() {
          _unread = false;
          _invalidToken = token;
        });
      }
    } on Exception {
      // 普通网络、超时或数据异常保留同一客户的最后结果。
    }
  }

  @override
  void dispose() {
    _stopPageShow();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _InboxData(
    state: this,
    unread: _customer != null && _unread && _invalidToken != _token,
    child: widget.child,
  );
}

class _InboxData extends InheritedWidget {
  const _InboxData({
    required this.state,
    required this.unread,
    required super.child,
  });
  final _WebInboxBadgeScopeState state;
  final bool unread;

  @override
  bool updateShouldNotify(_InboxData oldWidget) =>
      oldWidget.unread != unread || !identical(oldWidget.state, state);
}

/// 只登记首页实际渲染的导航和宫格。弹层不会改变所属 PageRoute。
class HomeInboxEntries extends StatefulWidget {
  const HomeInboxEntries({
    super.key,
    required this.hasEntry,
    required this.navigationConfigured,
    required this.child,
  });
  final bool hasEntry;
  final bool navigationConfigured;
  final Widget child;

  static bool contains(BuildContext context, {bool navigation = false}) {
    if (!kIsWeb) return false;
    final marker = context
        .dependOnInheritedWidgetOfExactType<_HomeInboxMarker>();
    return marker != null && (!navigation || marker.navigationConfigured);
  }

  @override
  State<HomeInboxEntries> createState() => _HomeInboxEntriesState();
}

class _HomeInboxEntriesState extends State<HomeInboxEntries> with RouteAware {
  _WebInboxBadgeScopeState? _scope;
  RouteObserver<PageRoute<dynamic>>? _observer;
  PageRoute<dynamic>? _route;
  bool _active = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!kIsWeb) return;
    final scope = context
        .dependOnInheritedWidgetOfExactType<_InboxData>()
        ?.state;
    if (!identical(_scope, scope)) {
      _scope?._reportHome(this, false);
      _scope = scope;
    }
    final route = ModalRoute.of(context);
    final page = route is PageRoute<dynamic> ? route : null;
    final observer = AppScope.pageRoutesOf(context);
    if (!identical(page, _route) || !identical(observer, _observer)) {
      _observer?.unsubscribe(this);
      _route = page;
      _observer = observer;
      _active = route?.isCurrent ?? true;
      if (page != null) observer?.subscribe(this, page);
    } else if (observer == null || page == null) {
      _active = route?.isCurrent ?? true;
    }
    _sync();
  }

  @override
  void didUpdateWidget(HomeInboxEntries oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() => _scope?._reportHome(this, widget.hasEntry && _active);

  void _setActive(bool active) {
    _active = active;
    _sync();
  }

  @override
  void didPush() => _setActive(_route?.isCurrent ?? true);
  @override
  void didPopNext() => _setActive(true);
  @override
  void didPushNext() => _setActive(false);
  @override
  void didPop() => _setActive(false);

  @override
  void dispose() {
    _observer?.unsubscribe(this);
    _scope?._reportHome(this, false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _HomeInboxMarker(
    navigationConfigured: widget.navigationConfigured,
    child: widget.child,
  );
}

class _HomeInboxMarker extends InheritedWidget {
  const _HomeInboxMarker({
    required this.navigationConfigured,
    required super.child,
  });
  final bool navigationConfigured;

  @override
  bool updateShouldNotify(_HomeInboxMarker oldWidget) =>
      oldWidget.navigationConfigured != navigationConfigured;
}

class InboxUnreadDot extends StatelessWidget {
  const InboxUnreadDot({super.key, this.child, this.navigation = false});
  final Widget? child;
  final bool navigation;

  @override
  Widget build(BuildContext context) {
    final child = this.child;
    final unread =
        context.dependOnInheritedWidgetOfExactType<_InboxData>()?.unread ==
        true;
    if (!unread) return child ?? const SizedBox.shrink();
    final inline = child == null;
    final size = inline ? 6.0 : 8.0;
    final dot = IgnorePointer(
      child: SizedBox.square(
        key: ValueKey(inline ? 'inbox-unread-dot-inline' : 'inbox-unread-dot'),
        dimension: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xffea394c),
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: configuredColor(context, 'var(--color-bg-2)'),
                spreadRadius: 1.5,
              ),
            ],
          ),
        ),
      ),
    );
    if (child == null) {
      return Padding(padding: const EdgeInsets.only(left: 8), child: dot);
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        Positioned(
          top: navigation ? 4 : 0,
          right: navigation ? 4 : -2,
          child: dot,
        ),
      ],
    );
  }
}
