import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../core/gts2_trade_session.dart';
import '../core/terminal_entry_rules.dart';
import '../widgets/s86_widgets.dart';

typedef _FollowOwner = (AppState, String, int, String, String, String);

_FollowOwner? _followOwner(AppState state) {
  final id = textValue(state.session['transaction_account']);
  final type = textValue(state.session['transaction_account_type']);
  if (state.initializing ||
      state.startupError != null ||
      !state.loggedIn ||
      !state.api.isCustomer ||
      !const {'GTS2', 'MT5'}.contains(state.platform) ||
      id.isEmpty ||
      type.isEmpty ||
      isTerminalCustomer(state.user, state.account)) {
    return null;
  }
  return (
    state,
    state.api.apiBaseUrl,
    state.api.sessionGeneration,
    state.platform,
    id,
    type,
  );
}

int? _positiveInt(Object? raw) {
  final value = int.tryParse('$raw'.trim());
  return value != null && value > 0 && value <= 9007199254740991 ? value : null;
}

String? _positiveDecimal(Object? raw) {
  final value = textValue(raw).trim();
  final number = double.tryParse(value);
  return number != null && number.isFinite && number > 0 ? value : null;
}

int? _direction(Object? value) =>
    switch ('${value ?? ''}'.trim().toLowerCase()) {
      '0' || 'buy' => 0,
      '1' || 'sell' => 1,
      _ => null,
    };

String _followResultText(AppState app, CopyFollowSignal signal, bool success) {
  final heading = app.t(
    success ? 'copy_trading_auto_followed' : 'copy_trading_auto_follow_failed',
    args: {
      'name': signal.providerName.isEmpty ? '--' : signal.providerName,
      'symbol': signal.symbol.isEmpty ? '--' : signal.symbol,
    },
  );
  if (success) {
    final details = [
      if (signal.direction != null)
        app.t(signal.direction == 0 ? 'long_position' : 'short_position'),
      if (signal.suggestedLots != null)
        '${signal.suggestedLots} ${app.t('lots')}',
    ].join(' ');
    return [
      heading,
      if (details.isNotEmpty) details,
      if (signal.volumeCapped) app.t('copy_trading_follow_volume_capped'),
      if (signal.sltpAdjusted) app.t('copy_trading_follow_sltp_adjusted'),
    ].join('\n');
  }
  final code = signal.reasonCode?.toUpperCase();
  final reason = switch (code) {
    'SIGNAL_EXPIRED' || 'MANUAL_WINDOW_EXPIRED' => 'signal_expired',
    'SIGNAL_PROVIDER_INACTIVE' => 'provider_inactive',
    'FOLLOW_NOT_ACTIVE' => 'follow_inactive',
    'FOLLOWER_ACCOUNT_MISSING' => 'account_missing',
    'FOLLOWER_ACCOUNT_BLOCKED' ||
    'USER_TRADE_FORBIDDEN' => 'account_unavailable',
    'SYMBOL_UNAVAILABLE' ||
    'MARKET_CLOSED' ||
    'NO_QUOTE' ||
    'VOLUME_BELOW_MIN' ||
    'POSITION_LIMIT_REACHED' ||
    'INVALID_INPUT' ||
    'EQUITY_UNAVAILABLE' ||
    'MARGIN_INSUFFICIENT' ||
    'PRICE_OUT_OF_RANGE' ||
    'SLTP_INVALID' ||
    'GATEWAY_REJECTED' ||
    'ORDER_FAILED' ||
    'INTERNAL_ERROR' => code!.toLowerCase().replaceFirst(
      'position_limit_reached',
      'position_limit',
    ),
    _ => null,
  };
  return [
    heading,
    if (signal.reasonText?.isNotEmpty == true)
      signal.reasonText!
    else if (reason != null)
      app.t('copy_trading_follow_reason_$reason'),
  ].join('\n');
}

class CopyFollowSignal {
  const CopyFollowSignal._({
    required this.key,
    required this.platform,
    required this.result,
    required this.providerId,
    required this.orderId,
    required this.providerName,
    required this.symbol,
    this.direction,
    this.leaderLots,
    this.suggestedLots,
    this.deadline,
    this.version,
    this.publicProvider = false,
    this.reasonCode,
    this.reasonText,
    this.volumeCapped = false,
    this.sltpAdjusted = false,
  });

  final String key, platform, result, providerName, symbol;
  final int? providerId, orderId, direction, deadline;
  final BigInt? version;
  final String? leaderLots, suggestedLots;
  final String? reasonCode, reasonText;
  final bool publicProvider, volumeCapped, sltpAdjusted;

  bool expired(int now) => deadline != null && deadline! <= now;
  bool get actionable =>
      result == 'PROMPTED' &&
      providerId != null &&
      orderId != null &&
      symbol.isNotEmpty &&
      deadline != null;

  static CopyFollowSignal? gts2(
    Object? raw, {
    Object? executionId,
    Object? version,
  }) {
    final row = asMap(raw);
    final id = _positiveInt(executionId ?? row['execution_id']);
    final rawVersion = BigInt.tryParse('${version ?? row['version']}');
    final rawResult = textValue(row['result']).trim().toUpperCase();
    final result =
        const {'SUBMITTED', 'ACCEPTED', 'UNKNOWN'}.contains(rawResult)
        ? 'PENDING'
        : rawResult;
    final platform = textValue(row['platform'], 'GTS2').trim().toUpperCase();
    if (id == null ||
        platform != 'GTS2' ||
        rawVersion == null ||
        rawVersion <= BigInt.zero ||
        !const {
          'PROMPTED',
          'PENDING',
          'FILLED',
          'SKIPPED',
          'REJECTED',
        }.contains(result)) {
      return null;
    }
    return CopyFollowSignal._(
      key: 'gts2:$id',
      platform: platform,
      result: result,
      providerId: _positiveInt(row['signal_provider_id']),
      orderId: _positiveInt(row['origin_order_id']),
      providerName: textValue(row['signal_provider_name']).trim(),
      symbol: textValue(row['symbol']).trim(),
      direction: _direction(row['direction']),
      leaderLots: _positiveDecimal(row['leader_volume']),
      suggestedLots: _positiveDecimal(row['volume']),
      deadline: _positiveInt(row['manual_deadline']),
      version: rawVersion,
      publicProvider: textValue(row['follow_type']) == '1',
      reasonCode: textValue(row['reason_code']).trim(),
      reasonText: textValue(row['reason_text']).trim(),
      volumeCapped: row['volume_capped'] == true,
      sltpAdjusted: row['sltp_adjusted'] == true,
    );
  }

  static Iterable<CopyFollowSignal> gts2Frame(
    Map<String, dynamic> frame,
  ) sync* {
    if (frame['topic'] != Gts2TradeSession.copyExecutionsTopic) return;
    final payload = asMap(frame['payload']);
    if (payload['schemaVersion'] != 3) return;
    for (final patch in asMaps(asMap(payload['data'])['patches'])) {
      if (patch['resource'] != 'copy_executions' ||
          (patch['operation'] != null && patch['operation'] != 'upsert')) {
        continue;
      }
      final signal = gts2(
        patch['fields'],
        executionId:
            _positiveInt(asMap(patch['key'])['execution_id']) ??
            payload['entityId'],
        version: payload['version'],
      );
      if (signal != null) yield signal;
    }
  }

  static CopyFollowSignal? mt5Frame(
    Map<String, dynamic> frame, {
    required String userId,
    required int now,
  }) {
    if (frame['type'] != 'COPY_TRADING_AUTO_FOLLOW') return null;
    final payload = asMap(
      frame['data'] is Map ? frame['data'] : frame['message'],
    );
    final platform = textValue(payload['platform'], 'MT5').trim().toUpperCase();
    final user = _positiveInt(userId);
    final follower = _positiveInt(payload['follow_user_id']);
    final provider = _positiveInt(payload['signal_provider_id']);
    final order = _positiveInt(payload['original_order_id']);
    final auto = payload['is_auto_follow'];
    if (platform != 'MT5' ||
        user == null ||
        (textValue(payload['follow_user_id']).isNotEmpty && follower != user) ||
        provider == null ||
        order == null ||
        auto is! bool) {
      return null;
    }
    final reasonCode = textValue(payload['reason_code']).trim();
    return CopyFollowSignal._(
      key: 'mt5:$provider:$order',
      platform: platform,
      result: !auto
          ? 'PROMPTED'
          : payload['is_success'] == true
          ? 'FILLED'
          : 'SKIPPED',
      providerId: provider,
      orderId: order,
      providerName: textValue(payload['signal_provider_user_name']).trim(),
      symbol: textValue(payload['symbol']).trim(),
      direction: _direction(payload['direction']),
      reasonCode: reasonCode.isEmpty
          ? textValue(payload['reason']).trim()
          : reasonCode,
      deadline: _positiveInt(payload['manual_deadline_ms']) ?? now + 55000,
      publicProvider: textValue(payload['follow_type']) == '1',
    );
  }
}

/// One book belongs to one logged-in account and effective tenant line.
class CopyFollowBook {
  final _prompts = <String, CopyFollowSignal>{};
  final _applied = <String, CopyFollowSignal>{};
  final _dismissed = <String>{};
  final _notified = <String>{};

  List<CopyFollowSignal> visible(int now) {
    _prompts.removeWhere(
      (_, signal) => signal.deadline != null && signal.deadline! + 10000 <= now,
    );
    return _prompts.values.take(2).toList(growable: false);
  }

  CopyFollowSignal? current(String key) => _prompts[key];

  Map<String, CopyFollowSignal> snapshot() => Map.of(_prompts);

  bool shouldNotify(CopyFollowSignal signal) {
    if (!const {'FILLED', 'SKIPPED', 'REJECTED'}.contains(signal.result) ||
        !_notified.add('${signal.key}:${signal.result}')) {
      return false;
    }
    if (_notified.length > 500) _notified.remove(_notified.first);
    return true;
  }

  void dismiss(String key) {
    _prompts.remove(key);
    _dismissed.add(key);
    if (_dismissed.length > 500) _dismissed.remove(_dismissed.first);
  }

  bool apply(CopyFollowSignal signal, int now) {
    final previous = _applied[signal.key];
    final version = signal.version;
    if (previous != null &&
        (version != null &&
                previous.version != null &&
                version <= previous.version! ||
            version == null &&
                (signal.result == 'PROMPTED' ||
                    signal.result == previous.result))) {
      return false;
    }
    // Update insertion order so the bound retains recent versions.
    _applied.remove(signal.key);
    _applied[signal.key] = signal;
    if (_applied.length > 1000) _applied.remove(_applied.keys.first);
    if (signal.actionable &&
        !signal.expired(now) &&
        !_dismissed.contains(signal.key)) {
      _prompts[signal.key] = signal;
    } else {
      _prompts.remove(signal.key);
    }
    return true;
  }

  void baseline(
    List<CopyFollowSignal> signals,
    Map<String, CopyFollowSignal> beforeRead,
    int now, {
    required bool complete,
  }) {
    if (complete) {
      final kept = signals.map((signal) => signal.key).toSet();
      for (final entry in beforeRead.entries) {
        if (!kept.contains(entry.key) &&
            identical(_prompts[entry.key], entry.value)) {
          _prompts.remove(entry.key);
        }
      }
    }
    for (final signal in signals) {
      apply(signal, now);
    }
  }
}

class ManualFollowDraft {
  ManualFollowDraft._({
    required this.signal,
    required this.targetPath,
    required this.direction,
    required this.lots,
    required this.takeProfit,
    required this.stopLoss,
    required _FollowOwner owner,
    required CopyFollowBook book,
    required VoidCallback onAccepted,
  }) : _owner = owner,
       _book = book,
       _onAccepted = onAccepted;

  final CopyFollowSignal signal;
  final String targetPath;
  final int direction;
  final String? lots, takeProfit, stopLoss;
  final _FollowOwner _owner;
  final CopyFollowBook _book;
  final VoidCallback _onAccepted;

  String get symbol => signal.symbol;

  bool belongsTo(AppState state, String path) =>
      path == targetPath && _followOwner(state) == _owner;

  String? blocked({
    required AppState state,
    required String path,
    required String symbol,
    required int direction,
    required int mode,
    required int now,
  }) {
    if (!belongsTo(state, path) ||
        symbol != this.symbol ||
        direction != this.direction) {
      return 'copy_trading_manual_mismatch';
    }
    if (mode != 0) return 'copy_trading_manual_market_only';
    if (signal.expired(now) || !identical(_book.current(signal.key), signal)) {
      return 'copy_trading_manual_window_expired';
    }
    return null;
  }

  Map<String, int> get copyTrading => {
    'signal_provider_id': signal.providerId!,
    'origin_order_id': signal.orderId!,
  };

  void accepted() {
    _book.dismiss(signal.key);
    _onAccepted();
  }

  /// A pending signal, current owner and route are all required before prefill.
  static Future<ManualFollowDraft?> prepare(
    AppState app,
    CopyFollowBook book,
    CopyFollowSignal signal, {
    required String targetPath,
    required VoidCallback onAccepted,
    int Function()? clock,
  }) async {
    final now = clock ?? _nowMs;
    final owner = _followOwner(app);
    if (owner == null ||
        app.platform != signal.platform ||
        !signal.actionable ||
        signal.expired(now()) ||
        !identical(book.current(signal.key), signal) ||
        !const {'/transaction', '/transaction2'}.contains(targetPath)) {
      return null;
    }
    Map<String, dynamic> order = {};
    try {
      final raw = asMap(
        await app.api.get(
          '/violet/api/copytrading/signal_provider/position_orders',
          query: {'sp_id': signal.providerId, 'offset': 0, 'limit': 100},
        ),
      );
      order =
          asMaps(raw['orders'])
              .where(
                (order) =>
                    _positiveInt(order['position_id']) == signal.orderId &&
                    (textValue(order['symbol']).isEmpty ||
                        order['symbol'] == signal.symbol),
              )
              .firstOrNull ??
          {};
    } catch (_) {
      // GTS2 already supplies the exact direction and suggested volume.
    }
    if (_followOwner(app) != owner ||
        !identical(book.current(signal.key), signal) ||
        signal.expired(now())) {
      return null;
    }
    final direction = signal.direction ?? _direction(order['direction']);
    if (direction == null) return null;
    return ManualFollowDraft._(
      signal: signal,
      targetPath: targetPath,
      direction: direction,
      lots:
          signal.suggestedLots ??
          signal.leaderLots ??
          _positiveDecimal(order['lots']),
      stopLoss: _positiveDecimal(order['stop_loss']),
      takeProfit: _positiveDecimal(order['take_profit']),
      owner: owner,
      book: book,
      onAccepted: onAccepted,
    );
  }
}

int _nowMs() => DateTime.now().millisecondsSinceEpoch;

String _countdown(AppState app, CopyFollowSignal signal, int now) {
  if (signal.expired(now)) return app.t('copy_trading_manual_expired');
  final deadline = signal.deadline;
  return deadline == null
      ? ''
      : app.t(
          'copy_trading_manual_countdown',
          args: {'seconds': ((deadline - now) / 1000).ceil()},
        );
}

String? _directionLabel(AppState app, int? direction) => switch (direction) {
  0 => app.t('long_position'),
  1 => app.t('short_position'),
  _ => null,
};

class ManualFollowBanner extends StatefulWidget {
  const ManualFollowBanner({
    super.key,
    required this.draft,
    required this.onCancel,
    this.active = true,
  });
  final ManualFollowDraft draft;
  final VoidCallback? onCancel;
  final bool active;

  @override
  State<ManualFollowBanner> createState() => _ManualFollowBannerState();
}

class _ManualFollowBannerState extends State<ManualFollowBanner> {
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), now = _nowMs();
    final signal = widget.draft.signal;
    final expired = !widget.active || signal.expired(now);
    final muted = configuredColor(context, 'var(--color-text-2)');
    return Opacity(
      opacity: expired ? .6 : 1,
      child: Container(
        key: const ValueKey('manual-follow-banner'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: configuredColor(context, 'var(--color-bg-card-2)'),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: configuredColor(context, 'var(--color-border)'),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          spacing: 8,
          children: [
            Expanded(
              flex: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    app.t(
                      'copy_trading_manual_banner',
                      args: {
                        'name': signal.providerName.isEmpty
                            ? '--'
                            : signal.providerName,
                      },
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      height: 18 / 13,
                      fontWeight: FontWeight.w500,
                      color: configuredColor(context, 'var(--color-text)'),
                    ),
                  ),
                  Text(
                    [
                      signal.symbol,
                      ?_directionLabel(app, widget.draft.direction),
                      if (expired)
                        app.t('copy_trading_manual_expired')
                      else if (signal.deadline != null)
                        _countdown(app, signal, now),
                    ].join(' · '),
                    style: TextStyle(
                      fontSize: 12,
                      height: 16 / 12,
                      color: muted,
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: _FollowTextAction(
                label: app.t('copy_trading_manual_cancel'),
                color: muted,
                onTap: widget.onCancel,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FollowTextAction extends StatelessWidget {
  const _FollowTextAction({
    required this.label,
    required this.color,
    this.onTap,
  });
  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      onTap: onTap,
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          height: 16 / 12,
          color: color,
          decoration: TextDecoration.underline,
        ),
      ),
    ),
  );
}

/// Global H5 prompt stack. No trading action is sent until the order page confirms.
class ManualFollowPromptScope extends StatefulWidget {
  const ManualFollowPromptScope({
    super.key,
    required this.child,
    required this.navigatorKey,
    this.currentRoute,
    this.connectGts2,
  });
  final Widget child;
  final GlobalKey<NavigatorState> navigatorKey;
  final Route<dynamic>? Function()? currentRoute;
  final Gts2TradeSession Function(AppState)? connectGts2;

  @override
  State<ManualFollowPromptScope> createState() =>
      _ManualFollowPromptScopeState();
}

class _ManualFollowPromptScopeState extends State<ManualFollowPromptScope> {
  _FollowOwner? _owner;
  CopyFollowBook _book = CopyFollowBook();
  Gts2TradeSession? _gts2;
  StreamSubscription<Map<String, dynamic>>? _events;
  Timer? _clock, _noticeTimer;
  ({String text, bool success})? _notice;
  int? _baselineConnection;
  String? _opening;
  bool _tradePageOpen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    final owner = _followOwner(app);
    if (owner == _owner) return;
    _detach();
    _owner = owner;
    if (owner == null) return;
    if (app.platform == 'GTS2') {
      final session = widget.connectGts2?.call(app) ?? Gts2TradeSession(app);
      _gts2 = session;
      session.addListener(_connectionChanged);
      _events = session.events.listen((frame) {
        if (!_current(owner) || !identical(session, _gts2) || !session.ready) {
          return;
        }
        for (final signal in CopyFollowSignal.gts2Frame(frame)) {
          _apply(signal);
        }
      });
      // Do not notify any listeners while Flutter is constructing the subtree.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_current(owner) && identical(session, _gts2)) {
          unawaited(session.watchCopyExecutions().catchError((Object _) {}));
        }
      });
    } else {
      _events = app.mt5Market.manualFollowFrames.listen((frame) {
        if (!_current(owner)) return;
        final signal = CopyFollowSignal.mt5Frame(
          frame,
          userId: app.api.userId,
          now: _nowMs(),
        );
        if (signal != null) _apply(signal);
      });
    }
  }

  bool _current(_FollowOwner owner) =>
      mounted && _owner == owner && _followOwner(owner.$1) == owner;

  void _connectionChanged() {
    final session = _gts2, owner = _owner;
    if (session == null ||
        owner == null ||
        !_current(owner) ||
        !session.ready ||
        session.connectionRevision == _baselineConnection) {
      return;
    }
    final revision = session.connectionRevision;
    _baselineConnection = revision;
    unawaited(_loadBaseline(owner, session, revision));
  }

  Future<void> _loadBaseline(
    _FollowOwner owner,
    Gts2TradeSession session,
    int revision,
  ) async {
    final beforeRead = _book.snapshot();
    try {
      const limit = 20;
      final raw = asMap(
        await owner.$1.api.get(
          '/violet/api/copytrading/follow/executions',
          query: {'offset': 0, 'limit': limit, 'pending_manual': true},
        ),
      );
      if (!_current(owner) ||
          !identical(session, _gts2) ||
          !session.ready ||
          session.connectionRevision != revision ||
          raw['list'] is! List) {
        return;
      }
      final list = raw['list'] as List;
      _book.baseline(
        list.map(CopyFollowSignal.gts2).nonNulls.toList(),
        beforeRead,
        _nowMs(),
        complete: list.length < limit,
      );
      _changed();
    } catch (_) {
      // Older tenants can reject the optional baseline without hiding push prompts.
    }
  }

  void _apply(CopyFollowSignal signal) {
    if (!_book.apply(signal, _nowMs())) return;
    final app = _owner?.$1;
    if (app != null && _book.shouldNotify(signal)) {
      final success = signal.result == 'FILLED';
      _notice = (
        text: _followResultText(app, signal, success),
        success: success,
      );
      _noticeTimer?.cancel();
      _noticeTimer = Timer(Duration(seconds: success ? 4 : 5), () {
        if (mounted) setState(() => _notice = null);
      });
    }
    _changed();
  }

  void _changed() {
    if (!mounted) return;
    final hasPrompts = _book.visible(_nowMs()).isNotEmpty;
    if (hasPrompts && _clock == null) {
      _clock = Timer.periodic(const Duration(seconds: 1), (_) => _changed());
    } else if (!hasPrompts) {
      _clock?.cancel();
      _clock = null;
    }
    setState(() {});
  }

  void _detach() {
    final events = _events;
    _events = null;
    if (events != null) unawaited(events.cancel());
    _gts2?.removeListener(_connectionChanged);
    _gts2?.dispose();
    _gts2 = null;
    _clock?.cancel();
    _clock = null;
    _noticeTimer?.cancel();
    _noticeTimer = null;
    _notice = null;
    _baselineConnection = null;
    _opening = null;
    _tradePageOpen = false;
    _book = CopyFollowBook();
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  Future<void> _follow(CopyFollowSignal signal) async {
    final owner = _owner, nav = widget.navigatorKey.currentState;
    if (owner == null ||
        nav == null ||
        !_current(owner) ||
        _opening != null ||
        _tradePageOpen ||
        signal.expired(_nowMs())) {
      return;
    }
    final app = owner.$1;
    final configuredTrade = app.tabs
        .map(configuredTabPath)
        .firstWhere(
          (path) => const {
            '/trade',
            '/trade1',
            '/trade2',
            '/trade3',
            '/positionmanager',
            '/positionmanager2',
          }.contains(path),
          orElse: () => '',
        );
    final path = configuredTrade == '/positionmanager2'
        ? '/transaction2'
        : '/transaction';
    final origin = widget.currentRoute?.call();
    setState(() => _opening = signal.key);
    try {
      final draft = await ManualFollowDraft.prepare(
        app,
        _book,
        signal,
        targetPath: path,
        onAccepted: () {
          if (_current(owner)) _changed();
        },
      );
      if (!_current(owner) ||
          !nav.mounted ||
          !identical(origin, widget.currentRoute?.call())) {
        return;
      }
      if (draft == null) {
        final context = nav.overlay?.context;
        if (context != null && context.mounted) {
          showMessage(
            context,
            app.t(
              signal.expired(_nowMs())
                  ? 'copy_trading_manual_window_expired'
                  : 'copy_trading_manual_mismatch',
            ),
          );
        }
        return;
      }
      setState(() => _tradePageOpen = true);
      await nav.pushNamed(path, arguments: {'manualFollow': draft});
    } finally {
      if (_current(owner)) {
        setState(() {
          _opening = null;
          _tradePageOpen = false;
        });
      }
    }
  }

  void _settings(CopyFollowSignal signal) {
    final owner = _owner, nav = widget.navigatorKey.currentState;
    if (owner == null ||
        nav == null ||
        !_current(owner) ||
        _opening != null ||
        _tradePageOpen ||
        signal.providerId == null) {
      return;
    }
    final base = owner.$1.h5BaseUrl.replaceFirst(RegExp(r'/+$'), '');
    final url = Uri.parse('$base/davmu/documentary/copyTrading').replace(
      queryParameters: {
        'sp_id': '${signal.providerId}',
        'custom_public': '${signal.publicProvider}',
      },
    );
    unawaited(nav.pushNamed('/webview', arguments: {'url': '$url'}));
  }

  @override
  Widget build(BuildContext context) {
    final now = _nowMs();
    final prompts = _tradePageOpen
        ? const <CopyFollowSignal>[]
        : _book.visible(now);
    final notice = _notice;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (notice != null)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Material(
              color: notice.success
                  ? const Color(0xff178343)
                  : const Color(0xffa45406),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Text(
                    notice.text,
                    key: const ValueKey('copy-follow-result'),
                    style: const TextStyle(color: Colors.white),
                    textAlign: TextAlign.center,
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ),
        if (prompts.isNotEmpty)
          Positioned(
            top: MediaQuery.paddingOf(context).top + 52,
            left: 16,
            right: 16,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 338),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    for (final signal in prompts)
                      _ManualFollowPrompt(
                        key: ValueKey('copy-prompt-${signal.key}'),
                        signal: signal,
                        now: now,
                        opening: _opening == signal.key,
                        onFollow: _opening == null
                            ? () => _follow(signal)
                            : null,
                        onSettings: _opening == null
                            ? () => _settings(signal)
                            : null,
                        onDismiss: () {
                          _book.dismiss(signal.key);
                          _changed();
                        },
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ManualFollowPrompt extends StatelessWidget {
  const _ManualFollowPrompt({
    super.key,
    required this.signal,
    required this.now,
    required this.opening,
    required this.onFollow,
    required this.onSettings,
    required this.onDismiss,
  });

  final CopyFollowSignal signal;
  final int now;
  final bool opening;
  final VoidCallback? onFollow;
  final VoidCallback? onSettings;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final muted = configuredColor(context, 'var(--color-text-2)');
    final expired = signal.expired(now);
    final small = TextStyle(fontSize: 12, height: 16 / 12, color: muted);
    return Semantics(
      liveRegion: true,
      child: Opacity(
        opacity: expired ? .6 : 1,
        child: Material(
          color: configuredColor(context, 'var(--color-bg-card-2)'),
          shadowColor: Colors.black.withValues(alpha: .15),
          elevation: 7,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: configuredColor(context, 'var(--color-border)'),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(
                        app.t(
                          'copy_trading_manual_prompt_title',
                          args: {
                            'name': signal.providerName.isEmpty
                                ? '--'
                                : signal.providerName,
                          },
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          height: 18 / 14,
                          fontWeight: FontWeight.w500,
                          color: configuredColor(context, 'var(--color-text)'),
                        ),
                      ),
                      Text(
                        [
                          signal.symbol,
                          ?_directionLabel(app, signal.direction),
                          if (signal.leaderLots case final lots?)
                            '$lots ${app.t('lots')}',
                        ].join(' · '),
                        style: small,
                      ),
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        children: [
                          if (signal.deadline != null)
                            Text(_countdown(app, signal, now), style: small),
                          _FollowTextAction(
                            label: app.t('copy_trading_enable_auto'),
                            color: muted,
                            onTap: onSettings,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: const TextStyle(
                      fontFamily: 'packages/s86_app/SourceHanSansCN',
                      fontSize: 12,
                      height: 16 / 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  onPressed: expired ? null : onFollow,
                  child: opening
                      ? const SizedBox.square(
                          dimension: 12,
                          child: CircularProgressIndicator(strokeWidth: 1),
                        )
                      : Text(app.t('copy_trading_manual_follow')),
                ),
                Semantics(
                  label: MaterialLocalizations.of(context).closeButtonTooltip,
                  child: IconButton(
                    onPressed: onDismiss,
                    constraints: const BoxConstraints(
                      minWidth: 24,
                      minHeight: 32,
                    ),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    color: muted,
                    icon: const Icon(Icons.close, size: 16),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
