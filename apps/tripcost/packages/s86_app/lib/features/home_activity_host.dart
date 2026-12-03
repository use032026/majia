import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../core/terminal_entry_rules.dart';
import '../widgets/s86_widgets.dart';
import 'configured_card_support.dart' show configuredWebUrl, openConfiguredItem;

bool canShowHomeActivity(Map<String, dynamic> record, DateTime now) {
  final today = now.toUtc().toIso8601String().split('T').first;
  if (record['date'] != today) return true;
  final count = num.tryParse(textValue(record['count'])) ?? 0;
  final last = num.tryParse(textValue(record['lastShowTime'])) ?? 0;
  return count < 3 &&
      (last == 0 || now.millisecondsSinceEpoch - last >= 300000);
}

/// 首页精选活动和应用范围内的交易解锁提示。
class HomeActivityHost extends StatefulWidget {
  const HomeActivityHost({
    super.key,
    required this.child,
    this.preload,
    this.navigatorKey,
    this.topRoute,
    this.isFeaturedHome,
    this.loadAppWideUnlock = true,
  });
  final Widget child;
  final Future<bool> Function(BuildContext, String)? preload;
  final GlobalKey<NavigatorState>? navigatorKey;
  final ValueListenable<Route<dynamic>?>? topRoute;
  final bool Function(AppState, Route<dynamic>)? isFeaturedHome;
  final bool loadAppWideUnlock;

  /// Uses the result already fetched by a configured unlock card on this home.
  static void offerUnlockProgress(
    BuildContext context,
    Map<String, dynamic> progress,
  ) => context.findAncestorStateOfType<_HomeActivityHostState>()?._offerUnlock(
    progress,
  );

  @override
  State<HomeActivityHost> createState() => _HomeActivityHostState();
}

class _HomeActivityHostState extends State<HomeActivityHost>
    with WidgetsBindingObserver, RouteAware {
  AppState? _app;
  int _generation = -1, _line = -1, _revision = 0;
  String? _locale;
  RouteObserver<PageRoute<dynamic>>? _pageRoutes;
  PageRoute<dynamic>? _pageRoute;
  Route<dynamic>? _surfaceRoute;
  bool _visible = false,
      _featuredHome = false,
      _checkedUnlock = false,
      _surfaceQueued = false,
      _running = false,
      _backgrounded = false,
      _refreshPending = false,
      _refreshQueued = false,
      _skipOwnDialogReturn = false;
  Route<dynamic>? _dialog;
  bool _dialogRequiresTradingAccess = false;
  NavigatorState? _navigator;
  Map<String, dynamic>? _unlockProgress;
  SharedPreferences? _unlockPreferences;
  final _shownUnlockKeys = <(String, String)>{};
  bool get _global => widget.topRoute != null;
  Route<dynamic>? get _top =>
      _global ? widget.topRoute!.value : ModalRoute.of(context);
  NavigatorState? get _activityNavigator =>
      _global ? widget.navigatorKey?.currentState : Navigator.of(context);

  bool _activitySessionReady(AppState app) =>
      !app.api.isCustomer ||
      (app.loggedIn &&
          app.user.isNotEmpty &&
          !app.api.accountCalibrationPending);

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    _backgrounded = switch (binding.lifecycleState) {
      AppLifecycleState.hidden || AppLifecycleState.paused => true,
      _ => false,
    };
    binding.addObserver(this);
    widget.topRoute?.addListener(_scheduleSurfaceSync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (_global) {
      _syncGlobalSurface(app);
      return;
    }
    final route = ModalRoute.of(context);
    final page = route is PageRoute<dynamic> ? route : null;
    final routes = page == null ? null : AppScope.pageRoutesOf(context);
    if (routes != _pageRoutes || page != _pageRoute) {
      _pageRoutes?.unsubscribe(this);
      _pageRoutes = routes;
      _pageRoute = page;
      if (page != null) routes?.subscribe(this, page);
    }
    final visible = route?.isCurrent ?? true;
    final changed =
        !identical(app, _app) ||
        _generation != app.api.sessionGeneration ||
        _line != app.api.accessLineGeneration ||
        _locale != app.locale;
    final entering = visible && !_visible;
    final leaving = !visible && _visible && _dialog == null && routes == null;
    _visible = visible;
    if (changed) {
      _app = app;
      _generation = app.api.sessionGeneration;
      _line = app.api.accessLineGeneration;
      _locale = app.locale;
      _invalidateActivityRead();
      _removeDialog();
      _requestRefresh();
    } else if (leaving) {
      _invalidateActivityRead();
    }
    if (entering) {
      if (routes == null && !_skipOwnDialogReturn) _requestRefresh();
      _skipOwnDialogReturn = false;
      _schedule();
    }
  }

  void _scheduleSurfaceSync() {
    if (_surfaceQueued) return;
    _surfaceQueued = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _surfaceQueued = false;
      if (mounted) _syncGlobalSurface(AppScope.of(context));
    });
    binding.ensureVisualUpdate();
  }

  void _syncGlobalSurface(AppState app) {
    final route = _top;
    final changed =
        !identical(app, _app) ||
        _generation != app.api.sessionGeneration ||
        _line != app.api.accessLineGeneration ||
        _locale != app.locale;
    if (changed) {
      _app = app;
      _generation = app.api.sessionGeneration;
      _line = app.api.accessLineGeneration;
      _locale = app.locale;
      _checkedUnlock = false;
      _invalidateActivityRead();
      _removeDialog();
    }
    final sessionReady = _activitySessionReady(app);
    if (_dialog != null &&
        (!sessionReady ||
            (_dialogRequiresTradingAccess &&
                isTerminalCustomer(app.user, app.account)))) {
      _removeDialog();
    }
    if (route != null && identical(route, _dialog)) return;
    final readyPage =
        route is PageRoute<dynamic> &&
        !app.initializing &&
        app.startupError == null &&
        app.tabs.isNotEmpty &&
        !app.realtimeSuspended &&
        sessionReady;
    final featured =
        readyPage && (widget.isFeaturedHome?.call(app, route) ?? false);
    final ready = readyPage && (featured || widget.loadAppWideUnlock);
    final changedSurface =
        !identical(_surfaceRoute, route) ||
        _featuredHome != featured ||
        _visible != ready;
    if (changedSurface && !changed) _invalidateActivityRead();
    _surfaceRoute = route;
    _featuredHome = featured;
    _visible = ready;
    if (ready && (changed || changedSurface) && (featured || !_checkedUnlock)) {
      _requestRefresh();
    }
  }

  @override
  void didPushNext() => _invalidateActivityRead();

  @override
  void didPop() => _invalidateActivityRead();

  @override
  void didPopNext() => _requestRefresh();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final background =
        state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
    if (background && !_backgrounded) {
      _backgrounded = true;
      if (_dialog == null) {
        _invalidateActivityRead();
      } else {
        _unlockProgress = null;
        _unlockPreferences = null;
      }
    } else if (state == AppLifecycleState.resumed && _backgrounded) {
      _backgrounded = false;
      _requestRefresh();
    }
  }

  void _invalidateActivityRead() {
    _revision++;
    _running = false;
    _unlockProgress = null;
    _unlockPreferences = null;
  }

  void _removeDialog() {
    final route = _dialog, navigator = _navigator;
    _dialog = null;
    _dialogRequiresTradingAccess = false;
    if (route == null || navigator == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (navigator.mounted && route.isActive) navigator.removeRoute(route);
    });
  }

  bool _current(int revision) =>
      mounted &&
      revision == _revision &&
      !_backgrounded &&
      (!_global ||
          (_activitySessionReady(_app!) &&
              (identical(_top, _surfaceRoute) || identical(_top, _dialog)))) &&
      identical(AppScope.of(context), _app) &&
      _app!.api.sessionGeneration == _generation &&
      _app!.api.accessLineGeneration == _line &&
      _app!.locale == _locale;

  void _requestRefresh() {
    _refreshPending = true;
    _schedule();
  }

  void _schedule() {
    if (!_refreshPending || _refreshQueued) return;
    _refreshQueued = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _refreshQueued = false;
      if (mounted &&
          _visible &&
          !_backgrounded &&
          !_running &&
          _dialog == null) {
        _refreshPending = false;
        unawaited(_check());
      }
    });
    binding.ensureVisualUpdate();
  }

  Future<bool> _preload(String raw) async {
    if (raw.isEmpty) return false;
    if (widget.preload != null) return widget.preload!(context, raw);
    var source = bundledRemoteAssets[raw] ?? raw;
    if (source.startsWith('@/assets/')) {
      source = source.replaceFirst('@/assets/', 'assets/');
    }
    if (source.startsWith('//')) source = 'https:$source';
    if (source.startsWith('/')) {
      source = '${_app!.runtime.staticBaseUrl}$source';
    }
    final ImageProvider provider = source.startsWith('assets/')
        ? AssetImage(source, package: 's86_app')
        : NetworkImage(source);
    final stream = provider.resolve(createLocalImageConfiguration(context));
    final complete = Completer<bool>();
    late ImageStreamListener listener;
    listener = ImageStreamListener(
      (image, _) {
        image.dispose();
        if (!complete.isCompleted) complete.complete(true);
      },
      onError: (Object _, StackTrace? trace) {
        if (!complete.isCompleted) complete.complete(false);
      },
    );
    stream.addListener(listener);
    try {
      return await complete.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => false,
      );
    } finally {
      stream.removeListener(listener);
    }
  }

  Future<void> _check() async {
    _running = true;
    _unlockPreferences = null;
    final revision = _revision, app = _app!;
    try {
      final preferences = await SharedPreferences.getInstance();
      var higherPriority = false;
      for (final type in ['trial', 'bonus']) {
        if (!_current(revision) || !_visible || _dialog != null) return;
        if (type == 'trial' && isTerminalCustomer(app.user, app.account)) {
          continue;
        }
        final key = 's86.activityPopup.$type';
        Map<String, dynamic> record;
        try {
          record = asMap(jsonDecode(preferences.getString(key) ?? '{}'));
        } catch (_) {
          record = {};
        }
        final now = DateTime.now();
        if (!canShowHomeActivity(record, now)) continue;
        final data = asMap(
          await app.api.get('/violet/api/${type}_activity/check_active'),
        );
        if (!_current(revision) || !_visible || data['has_activity'] != true) {
          continue;
        }
        higherPriority = true;
        if (_global && !_featuredHome) break;
        final image = textValue(data['popup_image_url']);
        if (!await _preload(image)) continue;
        if (!mounted ||
            !_current(revision) ||
            !_visible ||
            (type == 'trial' && isTerminalCustomer(app.user, app.account)) ||
            (_top?.isCurrent == false)) {
          return;
        }
        final navigator = _activityNavigator;
        if (navigator == null) return;
        _navigator = navigator;
        final route = DialogRoute<void>(
          context: context,
          barrierDismissible: false,
          builder: (sheet) {
            void close({bool open = false}) {
              _skipOwnDialogReturn = !open;
              Navigator.of(sheet).pop();
              if (open && textValue(data['activity_url']).isNotEmpty) {
                openLink(
                  navigator.context,
                  '/webview',
                  params: {'url': data['activity_url']},
                );
              }
            }

            final trial = type == 'trial';
            final width = math.min(
              trial ? 283.0 : 300.0,
              MediaQuery.sizeOf(sheet).width * .85,
            );
            return Dialog(
              backgroundColor: Colors.transparent,
              elevation: 0,
              insetPadding: EdgeInsets.zero,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    key: const ValueKey('home-activity-open'),
                    onTap: () => close(open: true),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.sizeOf(sheet).height * .65,
                      ),
                      child: S86Image(
                        image,
                        width: width,
                        height: trial ? width * 359 / 283 : null,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  const SizedBox(height: 15),
                  InkWell(
                    key: const ValueKey('home-activity-close'),
                    onTap: close,
                    child: const S86Image(
                      'assets/images/home/close_icon.png',
                      width: 24,
                      height: 24,
                    ),
                  ),
                ],
              ),
            );
          },
        );
        _skipOwnDialogReturn = true;
        _dialog = route;
        _dialogRequiresTradingAccess = type == 'trial';
        if (_global) _checkedUnlock = true;
        unawaited(
          navigator.push(route).whenComplete(() {
            if (identical(_dialog, route)) {
              _dialog = null;
              if (mounted) _schedule();
            }
          }),
        );
        final today = now.toUtc().toIso8601String().split('T').first;
        await preferences.setString(
          key,
          jsonEncode({
            'date': today,
            'count': record['date'] == today
                ? (num.tryParse(textValue(record['count'])) ?? 0) + 1
                : 1,
            'lastShowTime': now.millisecondsSinceEpoch,
          }),
        );
        return;
      }
      if (!higherPriority && _current(revision) && _visible) {
        if (_global && widget.loadAppWideUnlock && _unlockProgress == null) {
          final progress = asMap(
            await app.api.get(
              '/violet/api/user_trade_unlock_activity/tasks/progress',
            ),
          );
          if (!_current(revision) || !_visible) return;
          _unlockProgress = progress;
        }
        _unlockPreferences = preferences;
        _showUnlock(revision);
      }
      if (_global && _current(revision) && _visible) _checkedUnlock = true;
    } catch (_) {
      // 暂时读不到活动时保留当前页面，等待下次可见时机重试。
    } finally {
      if (mounted && revision == _revision) _running = false;
    }
  }

  void _offerUnlock(Map<String, dynamic> progress) {
    if (_app == null ||
        !_current(_revision) ||
        !_visible ||
        _top?.isCurrent == false ||
        identical(_unlockProgress, progress)) {
      return;
    }
    _unlockProgress = progress;
    final revision = _revision;
    WidgetsBinding.instance.addPostFrameCallback((_) => _showUnlock(revision));
  }

  void _showUnlock(int revision) {
    final progress = _unlockProgress, preferences = _unlockPreferences;
    if (!_current(revision) ||
        !_visible ||
        _dialog != null ||
        progress == null ||
        preferences == null) {
      return;
    }
    final app = _app!, origin = _top;
    if (origin?.isCurrent == false ||
        isTerminalCustomer(app.user, app.account)) {
      return;
    }
    final notice = _TradeUnlockNotice.fromProgress(app, progress);
    if (notice == null) return;
    final now = DateTime.now();
    final environment = '${app.runtime.apiBaseUrl}|${app.runtime.packageName}';
    final owner = '$environment-${app.api.userId}';
    final key = notice.task == 'FIRST_DEPOSIT'
        ? 'first-deposit-notice-$owner'
        : 'trade-unlock-notice-$owner-${notice.task}';
    final marker = notice.complete
        ? textValue(
            progress['activity_id'] ?? progress['activity_end'],
            textValue(progress['valid_until']),
          )
        : now.toIso8601String().split('T').first;
    if (_shownUnlockKeys.contains((key, marker)) ||
        preferences.getString(key) == marker) {
      return;
    }

    final navigator = _activityNavigator;
    if (navigator == null) return;
    Widget builder(BuildContext dialog) =>
        _UnlockNoticeDialog(app: app, notice: notice);
    final route = notice.complete
        ? DialogRoute<String>(
            context: context,
            barrierDismissible: false,
            builder: builder,
          )
        : ModalBottomSheetRoute<String>(
            builder: builder,
            isScrollControlled: true,
            isDismissible: notice.task == 'REGISTER',
            enableDrag: false,
            useSafeArea: true,
          );
    _dialog = route;
    _dialogRequiresTradingAccess = true;
    _navigator = navigator;
    _skipOwnDialogReturn = true;
    _shownUnlockKeys.add((key, marker));
    unawaited(
      preferences
          .setString(key, marker)
          .then<void>((_) {}, onError: (Object _) {}),
    );
    unawaited(
      navigator.push(route).then((action) {
        if (identical(_dialog, route)) {
          _dialog = null;
          if (mounted) _schedule();
        }
        if (action == null ||
            !mounted ||
            !_current(revision) ||
            origin?.isCurrent == false ||
            isTerminalCustomer(app.user, app.account)) {
          return;
        }
        if (action == '/webview') {
          final link = textValue(
            asMap(app.schema['h5_config'])['trade_unlock_activity_url'],
          ).trim();
          unawaited(
            openConfiguredItem(navigator.context, {
              'router': action,
              'link': link.isNotEmpty
                  ? link
                  : configuredWebUrl(
                      navigator.context,
                      '/polymer/center/#/tardeUnlockActivity',
                      siteRoot: true,
                    ),
            }),
          );
        } else {
          unawaited(openLink(navigator.context, action));
        }
      }),
    );
  }

  @override
  void dispose() {
    _revision++;
    _removeDialog();
    widget.topRoute?.removeListener(_scheduleSurfaceSync);
    _pageRoutes?.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _TradeUnlockNotice {
  const _TradeUnlockNotice(
    this.task,
    this.amount,
    this.title,
    this.subtitle,
    this.icon,
    this.button,
    this.route,
  );

  final String task, amount, title, subtitle, icon, button, route;
  bool get complete => task == 'complete';

  static _TradeUnlockNotice? fromProgress(
    AppState app,
    Map<String, dynamic> progress,
  ) {
    final tasks = asMaps(progress['tasks']);
    if (tasks.isEmpty) return null;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    num number(dynamic value) {
      final parsed = num.tryParse(textValue(value));
      return parsed != null && parsed.isFinite ? parsed : 0;
    }

    String amount(num value) =>
        value == value.truncate() ? value.toInt().toString() : value.toString();
    final total = amount(
      tasks.fold<num>(0, (sum, task) => sum + number(task['unlock_amount'])),
    );
    final customer = app.loggedIn && app.api.isCustomer;
    final valid = number(progress['valid_until']) > now;
    if (tasks.every((task) => task['is_completed'] == true)) {
      if (!customer || !valid || number(progress['stage']) != 0) return null;
      final trade = app.tabs
          .map(configuredTabPath)
          .where(
            (path) => const {
              '/trade',
              '/trade1',
              '/trade2',
              '/trade3',
              '/positionmanager',
              '/positionmanager2',
            }.contains(path),
          )
          .firstOrNull;
      return _TradeUnlockNotice(
        'complete',
        total,
        'completed_all_tasks_tip',
        'completed_all_tasks_tip2',
        'complated_task_icon',
        'start_trading_to_unlock',
        trade ?? '/trade',
      );
    }
    for (final task in tasks) {
      if (task['is_completed'] == true) continue;
      final taskAmount = amount(number(task['unlock_amount']));
      switch (task['task_type']) {
        case 'REGISTER'
            when !customer && number(progress['activity_end']) > now:
          return _TradeUnlockNotice(
            'REGISTER',
            total,
            'new_user_exclusive_rewards_await_claiming_tip',
            'new_user_exclusive_rewards_await_claiming_tip2',
            'register_task_icon',
            'sign_up_to_receive',
            '/mine/login',
          );
        case 'KYC_ID_VERIFICATION'
            when customer && valid && progress['is_joined'] == true:
          return _TradeUnlockNotice(
            'KYC_ID_VERIFICATION',
            taskAmount,
            'complete_identity_verification_tip',
            'complete_identity_verification_tip2',
            'auth_task_icon',
            'claim_now',
            '/mine/authentication/transit',
          );
        case 'FIRST_DEPOSIT'
            when customer && valid && progress['is_joined'] == true:
          return _TradeUnlockNotice(
            'FIRST_DEPOSIT',
            taskAmount,
            'continue_to_claim_rewards_complete_your_first_deposit_tip',
            'complete_identity_verification_tip2',
            'deposit_task_icon',
            'deposit_now_to_claim',
            '/mine/wallet/diposit',
          );
      }
    }
    return null;
  }
}

class _UnlockNoticeDialog extends StatelessWidget {
  const _UnlockNoticeDialog({required this.app, required this.notice});
  final AppState app;
  final _TradeUnlockNotice notice;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: S86Image(
            'assets/images/common/${notice.icon}.png',
            height: notice.complete ? 80 : 110,
            fit: BoxFit.contain,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          app.t(notice.title),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        Text(
          app.t(
            notice.subtitle,
            args: {
              'amount': '\$${notice.amount}',
              'Quota': '\$${notice.amount}',
            },
          ),
          textAlign: TextAlign.center,
        ),
        if (notice.complete) ...[
          const SizedBox(height: 12),
          Text(
            '\$${notice.amount}',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          Text(app.t('completed_all_tasks_tip3'), textAlign: TextAlign.center),
        ],
        const SizedBox(height: 20),
        FilledButton(
          key: const ValueKey('trade-unlock-continue'),
          onPressed: () => Navigator.pop(context, notice.route),
          child: Text(
            app.t(notice.button, args: {'amount': notice.amount}),
            textAlign: TextAlign.center,
          ),
        ),
        TextButton(
          key: const ValueKey('trade-unlock-close'),
          onPressed: () =>
              Navigator.pop(context, notice.complete ? '/webview' : null),
          child: Text(
            app.t(
              notice.complete
                  ? 'trade_unlock_view_details'
                  : notice.task == 'REGISTER'
                  ? 'not_available_today'
                  : 'to_be_completed_later',
            ),
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
    return PopScope(
      canPop: notice.task == 'REGISTER',
      child: notice.complete
          ? Dialog(
              key: const ValueKey('trade-unlock-success'),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: content,
              ),
            )
          : SafeArea(
              top: false,
              child: SingleChildScrollView(
                key: ValueKey('trade-unlock-${notice.task}'),
                padding: const EdgeInsets.all(20),
                child: content,
              ),
            ),
    );
  }
}
