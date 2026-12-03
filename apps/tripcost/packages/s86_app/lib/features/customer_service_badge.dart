import 'dart:async';
import 'package:flutter/material.dart';
import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../widgets/s86_widgets.dart';

bool isConfiguredCustomerService(
  BuildContext context,
  Map<String, dynamic> item,
) {
  final model = {
    ...item,
    ...asMap(item['routerModel'] ?? item['router_model']),
  };
  if (textValue(model['router']).trim() == '/mine/service') return true;
  if (textValue(model['router']).trim() != '/web') return false;
  final raw = textValue(model['link']).trim(),
      uri = Uri.tryParse(textValue(model['link']).trim());
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      !uri.hasAuthority) {
    return false;
  }
  if (RegExp(
    r'/(chat-widget|zt-widget)(/|$)',
    caseSensitive: false,
  ).hasMatch(uri.path)) {
    return true;
  }
  if (uri.fragment.split('?').first.replaceFirst(RegExp(r'/+$'), '') ==
      '/customer-service') {
    return true;
  }
  bool same(String other) {
    final candidate = Uri.tryParse(other);
    return candidate != null &&
        ['http', 'https'].contains(candidate.scheme) &&
        candidate.hasAuthority &&
        candidate.origin == uri.origin &&
        candidate.path.replaceFirst(RegExp(r'/+$'), '') ==
            uri.path.replaceFirst(RegExp(r'/+$'), '');
  }

  return raw.isNotEmpty &&
      (same(
            textValue(
              asMap(
                AppScope.of(context).schema['h5_config'],
              )['customer_support_url'],
            ),
          ) ||
          same(_BadgeData.of(context)?.entryUrl ?? ''));
}

/// 一个可见配置页拥有的客服只读刷新；没有新增全局状态或持久记录。
class CustomerServiceBadgeScope extends StatefulWidget {
  const CustomerServiceBadgeScope({
    super.key,
    required this.child,
    this.poll = false,
    this.now,
  });
  final Widget child;
  final bool poll;
  final DateTime Function()? now;
  @override
  State<CustomerServiceBadgeScope> createState() =>
      _CustomerServiceBadgeScopeState();
}

class _CustomerServiceBadgeScopeState extends State<CustomerServiceBadgeScope>
    with WidgetsBindingObserver {
  AppState? _app;
  int _generation = -1, _revision = 0;
  bool _visible = false, _resumed = true, _busy = false, _unread = false;
  String _entryUrl = '';
  DateTime? _entryFetched;
  Timer? _timer;
  DateTime get _now => widget.now?.call() ?? DateTime.now();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context),
        visible = ModalRoute.of(context)?.isCurrent ?? true;
    final changed =
        !identical(_app, app) || _generation != app.api.sessionGeneration;
    final entering = visible && !_visible;
    _visible = visible;
    if (changed) {
      _revision++;
      _app = app;
      _generation = app.api.sessionGeneration;
      _busy = false;
      _unread = false;
      _entryUrl = '';
      _entryFetched = null;
    }
    _syncTimer(reset: changed);
    if (changed || entering) _schedule();
  }

  @override
  void didUpdateWidget(covariant CustomerServiceBadgeScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.poll != widget.poll) _syncTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    _syncTimer();
    if (_resumed) _schedule();
  }

  void _syncTimer({bool reset = false}) {
    final eligible =
        widget.poll && _visible && _resumed && _app?.loggedIn == true;
    if (reset || !eligible) {
      _timer?.cancel();
      _timer = null;
    }
    if (eligible) {
      _timer ??= Timer.periodic(const Duration(seconds: 10), (_) => _refresh());
    }
  }

  void _schedule() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) unawaited(_refresh());
  });
  bool _current(int revision, AppState app) =>
      mounted &&
      revision == _revision &&
      identical(AppScope.of(context), app) &&
      app.api.sessionGeneration == _generation;
  Future<void> _refresh() async {
    final app = _app;
    if (_busy ||
        !_visible ||
        !_resumed ||
        app == null ||
        !app.loggedIn ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    _busy = true;
    final revision = _revision;
    try {
      if (_entryFetched == null ||
          _now.difference(_entryFetched!) >= const Duration(minutes: 5)) {
        try {
          final entry = asMap(
            await app.api.get('/violet/api/user/customer_service/entry'),
          );
          if (!_current(revision, app)) return;
          final nextUrl = entry['enabled'] == true
              ? textValue(entry['url']).trim()
              : '';
          if (_entryUrl != nextUrl) setState(() => _entryUrl = nextUrl);
          _entryFetched = _now;
          if (_entryUrl.isEmpty) {
            if (_unread) setState(() => _unread = false);
            return;
          }
        } catch (_) {
          if (!_current(revision, app) || _entryUrl.isEmpty) return;
        }
      }
      if (_entryUrl.isEmpty) return;
      final data = asMap(
        await app.api.get('/violet/api/user/customer_service/unread'),
      );
      if (!_current(revision, app)) return;
      final count = num.tryParse(textValue(data['unread_count']));
      final unread = count != null && count.isFinite && count.floor() > 0;
      if (_unread != unread) setState(() => _unread = unread);
    } catch (_) {
      // 同一会话的普通读取失败保留最后一次成功状态；换会话在依赖入口清空。
    } finally {
      if (_current(revision, app)) _busy = false;
    }
  }

  @override
  void dispose() {
    _revision++;
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _BadgeData(
    unread: _app?.loggedIn == true && _unread,
    entryUrl: _entryUrl,
    child: widget.child,
  );
}

class _BadgeData extends InheritedWidget {
  const _BadgeData({
    required super.child,
    required this.unread,
    required this.entryUrl,
  });
  final bool unread;
  final String entryUrl;
  static _BadgeData? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_BadgeData>();
  @override
  bool updateShouldNotify(covariant _BadgeData oldWidget) =>
      oldWidget.unread != unread || oldWidget.entryUrl != entryUrl;
}

class CustomerServiceUnreadDot extends StatelessWidget {
  const CustomerServiceUnreadDot({
    super.key,
    required this.child,
    this.enabled = true,
  });
  final Widget child;
  final bool enabled;

  static Widget inline(BuildContext context) =>
      _BadgeData.of(context)?.unread == true
      ? const Padding(
          padding: EdgeInsets.only(left: 8),
          child: _CustomerServiceDot(inline: true),
        )
      : const SizedBox.shrink();

  @override
  Widget build(BuildContext context) {
    if (!enabled || _BadgeData.of(context)?.unread != true) return child;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        const Positioned(top: 1, right: 1, child: _CustomerServiceDot()),
      ],
    );
  }
}

class _CustomerServiceDot extends StatelessWidget {
  const _CustomerServiceDot({this.inline = false});
  final bool inline;

  @override
  Widget build(BuildContext context) => Container(
    key: ValueKey(
      inline
          ? 'customer-service-unread-dot-inline'
          : 'customer-service-unread-dot',
    ),
    width: 6,
    height: 6,
    decoration: const BoxDecoration(
      color: Color(0xfff04452),
      shape: BoxShape.circle,
    ),
  );
}
