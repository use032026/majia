import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../core/agent_service.dart';
import '../core/api_client.dart';
import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../core/h5_attribution.dart';
import '../widgets/s86_widgets.dart';
import 'configured_card_support.dart';
import 'invite_code_field.dart';

String _copy(BuildContext context, String key, [Map<String, Object>? args]) =>
    AppScope.of(context).t('agentRebate.$key', args: args);

const _agentAccent = Color(0xffff8a1f);
const _agentHighlight = Color(0xffffbf4f);
const _agentNavy = Color(0xff0d2f6b);
const _agentHeroText = Color(0xc7ffffff);

Color _agentCardColor(BuildContext context) => configuredColor(
  context,
  Theme.of(context).brightness == Brightness.dark
      ? 'var(--color-bg-card)'
      : 'var(--color-bg-card-2)',
);

LinearGradient _agentHeroGradient(BuildContext context) => LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  stops: const [0, .55, 1],
  colors: Theme.of(context).brightness == Brightness.dark
      ? const [Color(0xff0b1d3f), Color(0xff10295a), Color(0xff163a7a)]
      : const [Color(0xff0a2a63), Color(0xff123d86), Color(0xff1b56b5)],
);

double _number(dynamic value) {
  final number = double.tryParse(textValue(value));
  return number != null && number.isFinite ? number : 0;
}

String _amount(dynamic value) => _number(value).toStringAsFixed(2);

int _monthNow() {
  final now = DateTime.now();
  return now.year * 100 + now.month;
}

String _formatMonth(dynamic value) {
  final month = _number(value).toInt();
  if (month < 100001 || month % 100 < 1 || month % 100 > 12) return '--';
  return '${month ~/ 100}-${(month % 100).toString().padLeft(2, '0')}';
}

String _date(dynamic value, {bool time = false}) {
  final milliseconds = _number(value).toInt();
  if (milliseconds <= 0 || milliseconds > 8640000000000000) return '--';
  return DateFormat(
    time ? 'yyyy-MM-dd HH:mm' : 'yyyy-MM-dd',
  ).format(DateTime.fromMillisecondsSinceEpoch(milliseconds));
}

String _uid(dynamic value) {
  final id = textValue(value).trim();
  if (id.isEmpty) return '--';
  if (id.contains('*')) return id;
  if (RegExp(r'^\d+$').hasMatch(id)) {
    return '****${id.substring(math.max(0, id.length - 4))}';
  }
  return id;
}

String agentInviteLink({
  required String raw,
  required String code,
  required String appBase,
  required String packageName,
}) {
  final link = raw.trim();
  final uri = Uri.tryParse(link);
  if (uri == null) return '';
  final base = appBase.replaceFirst(RegExp(r'/+$'), '');
  if (uri.hasScheme) {
    return (uri.isScheme('https') || uri.isScheme('http')) &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? link
        : '';
  }
  if (link.startsWith('//')) {
    return uri.host.isNotEmpty && uri.userInfo.isEmpty ? 'https:$link' : '';
  }
  if (link.startsWith('/')) {
    final site = base.replaceFirst(
      RegExp(r'/polymer$', caseSensitive: false),
      '',
    );
    return '$site$link';
  }
  if (link.isNotEmpty) return '$base/$link';
  if (code.isEmpty) return '';
  final package = Uri.encodeComponent(packageName);
  return '$base/common/#/download?packageName=$package&invite_code=${Uri.encodeComponent(code)}';
}

Future<void> openAgentInvite(BuildContext context) async {
  final app = AppScope.of(context);
  final owner = app.agent.owner;
  var enabled = false;
  try {
    enabled = (await app.agent.overview())['enabled'] == true;
  } catch (_) {
    // Customers retain access to the existing partner page.
  }
  if (!context.mounted || app.agent.owner != owner) return;
  if (enabled) {
    await openLink(context, '/agent');
  } else {
    await openLink(
      context,
      '/external',
      params: {'url': configuredWebUrl(context, '/partner/#/')},
    );
  }
}

abstract class _AgentVisibleState<W extends StatefulWidget> extends State<W>
    with RouteAware, WidgetsBindingObserver {
  RouteObserver<PageRoute<dynamic>>? _routes;
  PageRoute<dynamic>? _route;
  bool _backgrounded = false;
  bool _refreshQueued = false;

  Future<void> refreshVisible();

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (kIsWeb) return;
    final routes = AppScope.pageRoutesOf(context);
    final route = ModalRoute.of(context);
    final page = route is PageRoute<dynamic> ? route : null;
    if (identical(_routes, routes) && identical(_route, page)) return;
    _routes?.unsubscribe(this);
    _routes = routes;
    _route = page;
    if (page != null) routes?.subscribe(this, page);
  }

  @override
  void didPopNext() => _queueRefresh();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _backgrounded = true;
    } else if (state == AppLifecycleState.resumed && _backgrounded) {
      _backgrounded = false;
      _queueRefresh();
    }
  }

  void _queueRefresh() {
    if (_refreshQueued) return;
    _refreshQueued = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _refreshQueued = false;
      if (mounted && !_backgrounded && _route?.isCurrent != false) {
        unawaited(refreshVisible());
      }
    });
    binding.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _routes?.unsubscribe(this);
    if (!kIsWeb) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

class ConfiguredInviteCard extends StatefulWidget {
  const ConfiguredInviteCard({super.key, required this.config});

  final Map<String, dynamic> config;

  @override
  State<ConfiguredInviteCard> createState() => _ConfiguredInviteCardState();
}

class _ConfiguredInviteCardState
    extends _AgentVisibleState<ConfiguredInviteCard> {
  AppState? _app;
  (AgentOwner, String)? _owner;
  Map<String, dynamic> _data = {};
  int _revision = 0;
  int? _reading;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    final owner = app.loggedIn && app.api.isCustomer
        ? (app.agent.owner, app.locale)
        : null;
    if (identical(_app, app) && _owner == owner) return;
    _app = app;
    _owner = owner;
    _revision++;
    _data = {};
    unawaited(_read(refresh: !kIsWeb));
  }

  @override
  Future<void> refreshVisible() => _read(refresh: true);

  Future<void> _read({required bool refresh}) async {
    final revision = _revision;
    final app = _app!;
    if (_owner == null || _reading == revision) return;
    _reading = revision;
    try {
      final data = await app.agent.overview(refresh: refresh);
      if (!mounted ||
          _revision != revision ||
          _owner != (app.agent.owner, app.locale) ||
          !app.loggedIn ||
          !app.api.isCustomer) {
        return;
      }
      setState(() => _data = data);
    } on Exception {
      // Keep the last overview for this customer through a transient failure.
    } finally {
      if (_reading == revision) _reading = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_data['enabled'] != true) return const SizedBox.shrink();
    final app = _app!;
    final config = widget.config;
    final data = _data;
    final localized = asMap(config['title_i18n']);
    final title = textValue(
      localized[app.locale],
      textValue(config['title'], _copy(context, 'cardTitle')),
    );
    final rule = asMap(data['referral']);
    final code = textValue(data['invitation_code']);
    void open() => openLink(context, '/agent');
    return _AgentRibbon(
      onTap: open,
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _copy(
                    context,
                    rule['enabled'] == true
                        ? 'cardHighlight'
                        : 'heroNoReferral',
                  ),
                  style: const TextStyle(color: _agentHeroText, fontSize: 12),
                ),
                if (rule['enabled'] == true)
                  Text(
                    '${_amount(rule['amount'])} ${textValue(data['currency'], 'USD')}',
                    style: const TextStyle(
                      color: _agentHighlight,
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                if (code.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: const Color(0x24ffffff),
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 34),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        textStyle: const TextStyle(fontSize: 12),
                      ),
                      onPressed: () => _copyValue(context, code),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              '${_copy(context, 'cardMyCode')} $code',
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.copy_outlined, size: 14),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: _AgentAction(
              buttonKey: const ValueKey('agent-invite-card-open'),
              onPressed: open,
              horizontalPadding: 8,
              child: Text(
                _copy(context, 'cardButton'),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _copyValue(BuildContext context, String value) async {
  if (value.isEmpty) return;
  await Clipboard.setData(ClipboardData(text: value));
  if (context.mounted) {
    showMessage(context, AppScope.of(context).t('clipboard_success'));
  }
}

class AgentPage extends StatefulWidget {
  const AgentPage({
    super.key,
    required this.path,
    this.clientKey = '',
    this.selectedMonth,
    this.rebateTab,
  });

  final String path;
  final String clientKey;
  final int? selectedMonth;
  final String? rebateTab;

  @override
  State<AgentPage> createState() => _AgentPageState();
}

class _AgentPageState extends _AgentVisibleState<AgentPage> {
  final _scroll = ScrollController();
  AppState? _app;
  AgentOwner? _owner;
  String? _locale;
  Map<String, dynamic>? _overview;
  Map<String, dynamic>? _details;
  Map<String, dynamic> _lastResponse = {};
  List<Map<String, dynamic>> _items = [];
  Object? _error;
  Object? _listError;
  bool _loading = true, _loadingList = false, _finished = false;
  bool _submitting = false, _polling = false, _claimTimedOut = false;
  bool _claimConfirmationOpen = false;
  bool _refreshingVisible = false;
  (int, Future<void>)? _activationOverview;
  int _revision = 0, _listRevision = 0, _pollRevision = 0;
  int _detailRead = 0;
  int _page = 0, _total = 0, _month = 0;
  String _section = 'referrals', _rebateTab = 'clients', _filter = '';
  Timer? _claimTimer;
  Map<String, dynamic>? _localClaim;
  final _polledClaimIds = <String>{};

  String _t(String key, [Map<String, Object>? args]) =>
      _copy(context, key, args);
  Map<String, dynamic> get _data => _overview ?? {};
  Map<String, dynamic> get _referral => asMap(_data['referral']);
  Map<String, dynamic> get _summary => asMap(_data['current_month']);
  List<Map<String, dynamic>> get _tiers => asMaps(_data['tiers']);
  bool get _frozen => _data['agent_status'] == 'FROZEN';
  String get _currency => textValue(_data['currency'], 'USD');
  bool get _dashboard => widget.path == '/agent';
  int get _latestMonth {
    final value = int.tryParse(textValue(_summary['month']));
    return value == null || value <= 0 ? _monthNow() : value;
  }

  Map<String, dynamic> get _claim =>
      _localClaim ?? asMap(_data['pending_claim']);

  @override
  void initState() {
    super.initState();
    if (_dashboard) {
      _section = _dashboardSection(widget.rebateTab) ?? _section;
    } else if ([
      'clients',
      'rebates',
      'settlements',
    ].contains(widget.rebateTab)) {
      _rebateTab = widget.rebateTab!;
    }
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 220 && _listError == null) {
        unawaited(_loadList());
      }
    });
  }

  String? _dashboardSection(String? tab) => switch (tab) {
    'referral' => 'referrals',
    'tier' => 'tier',
    'rebate' => 'rebates',
    _ => null,
  };

  @override
  void didUpdateWidget(covariant AgentPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_dashboard || oldWidget.rebateTab == widget.rebateTab) return;
    final section = _dashboardSection(widget.rebateTab);
    if (section != null && section != _section) {
      _changeList(() => _section = section);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (identical(app, _app) &&
        _owner == app.agent.owner &&
        _locale == app.locale) {
      return;
    }
    _app = app;
    _owner = app.agent.owner;
    _locale = app.locale;
    _stopPoll();
    _polledClaimIds.clear();
    _overview = null;
    _details = null;
    _localClaim = null;
    _submitting = false;
    _claimTimedOut = false;
    unawaited(_reload());
  }

  @override
  void dispose() {
    _claimTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  bool _current(int revision) =>
      mounted &&
      revision == _revision &&
      _owner == _app?.agent.owner &&
      _locale == _app?.locale;

  @override
  Future<void> refreshVisible() async {
    if (_loading || _submitting || _refreshingVisible) return;
    if (_error != null) {
      await _reload();
      return;
    }
    final revision = _revision;
    _refreshingVisible = true;
    final overview = _refreshOverview(fromActivation: true);
    _activationOverview = (revision, overview);
    try {
      await overview;
      _activationOverview = null;
      if (!_current(revision) || _submitting || _data['enabled'] != true) {
        return;
      }
      if (widget.path == '/agent/client') {
        await _loadClient(revision);
      } else if (_preview || _page <= 1) {
        // Keep the reader's place in already-paginated lists until a pull.
        await _loadList(replace: true);
      }
    } on Exception {
      // A background read can fail without clearing the visible detail.
    } finally {
      _refreshingVisible = false;
    }
  }

  Future<void> _reload() async {
    if (_submitting) return;
    final revision = ++_revision;
    setState(() {
      _loading = true;
      _error = null;
      _resetList();
    });
    try {
      final app = _app!;
      final data = await app.agent.overview(refresh: true);
      if (!_current(revision)) return;
      setState(() {
        _overview = data;
        _loading = false;
        if (_month == 0) _month = _latestMonth;
      });
      if (data['enabled'] != true) return;
      if (_dashboard) _maybeResumeClaim();
      if (widget.path == '/agent/client') {
        await _loadClient(revision);
      } else {
        await _loadList();
      }
    } catch (error) {
      if (!_current(revision)) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _loadClient(int revision) async {
    final read = ++_detailRead;
    Map<String, dynamic> data = {};
    if (widget.clientKey.isNotEmpty) {
      try {
        data = await _app!.agent.read(
          'client_detail',
          query: {
            'client_key': widget.clientKey,
            if (widget.selectedMonth != null) 'month': widget.selectedMonth,
            'months': 3,
          },
        );
      } on ApiException catch (error) {
        if (error.code != 190308) rethrow;
      }
    }
    if (_current(revision) && read == _detailRead) {
      setState(() => _details = data);
    }
  }

  String? get _listEndpoint => switch (widget.path) {
    '/agent' when _section == 'referrals' => 'referrals',
    '/agent' when _section == 'rebates' && !_frozen => 'clients',
    '/agent/rebate' when !_frozen => _rebateTab,
    '/agent/clients' => 'clients',
    '/agent/referrals' => 'referrals',
    _ => null,
  };

  bool get _preview =>
      _dashboard || (widget.path == '/agent/rebate' && _rebateTab == 'clients');

  void _resetList() {
    _listRevision++;
    _loadingList = false;
    _finished = false;
    _page = 0;
    _total = 0;
    _items = [];
    _lastResponse = {};
    _listError = null;
  }

  void _changeList(VoidCallback change) {
    setState(() {
      change();
      _resetList();
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    unawaited(_loadList());
  }

  Future<void> _loadList({bool replace = false}) async {
    final endpoint = _listEndpoint;
    if (endpoint == null ||
        _loadingList ||
        _loading ||
        _finished && !replace ||
        _data['enabled'] != true) {
      return;
    }
    final revision = _revision, listRevision = _listRevision;
    final page = replace ? 1 : _page + 1;
    final size = _preview ? 3 : 20;
    bool current() => _current(revision) && _listRevision == listRevision;
    setState(() {
      _loadingList = true;
      _listError = null;
    });
    try {
      final data = await _app!.agent.read(
        endpoint,
        query: {
          'page': page,
          'page_size': size,
          if (endpoint == 'clients' && _filter.isNotEmpty) 'status': _filter,
          if (endpoint == 'rebates') 'month': _month,
        },
      );
      if (!current()) return;
      final rows = asMaps(data['items']);
      setState(() {
        _page = page;
        _items = replace ? rows : [..._items, ...rows];
        _total = _number(data['total']).toInt();
        _lastResponse = data;
        _finished = _preview || rows.length < size || _items.length >= _total;
      });
    } catch (error) {
      if (current() && (!replace || _items.isEmpty)) {
        setState(() => _listError = error);
      }
    } finally {
      if (current()) setState(() => _loadingList = false);
    }
  }

  void _stopPoll() {
    _pollRevision++;
    _claimTimer?.cancel();
    _polling = false;
  }

  void _maybeResumeClaim() {
    final claim = _claim;
    final id = textValue(claim['claim_id']);
    if (claim['status'] == 'CLAIMING' &&
        id.isNotEmpty &&
        _polledClaimIds.add(id)) {
      _pollClaim(id);
    }
  }

  void _pollClaim(String id) {
    _stopPoll();
    setState(() {
      _polling = true;
      _claimTimedOut = false;
    });
    final poll = _pollRevision, revision = _revision;
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    bool active() => _current(revision) && _pollRevision == poll;

    Future<void> check() async {
      if (!active()) return;
      try {
        final claim = await _app!.agent.read(
          'claim_status',
          query: {'claim_id': id},
        );
        if (!active()) return;
        if (claim.isNotEmpty) {
          setState(() => _localClaim = claim);
          if (['CLAIMED', 'FAILED'].contains(claim['status'])) {
            await _finishClaim(claim);
            return;
          }
        }
      } catch (_) {
        if (!active()) return;
      }
      if (!active()) return;
      if (DateTime.now().add(const Duration(seconds: 2)).isAfter(deadline)) {
        await _finishClaim(_claim, timedOut: true);
      } else {
        _claimTimer = Timer(const Duration(seconds: 2), check);
      }
    }

    _claimTimer = Timer(const Duration(seconds: 2), check);
  }

  Future<void> _finishClaim(
    Map<String, dynamic> claim, {
    bool timedOut = false,
  }) async {
    if (!mounted) return;
    _stopPoll();
    setState(() => _claimTimedOut = timedOut);
    if (timedOut) {
      showMessage(context, _t('claimTimeout'));
    } else if (claim['status'] == 'CLAIMED') {
      showMessage(
        context,
        _t('claimSucceeded', {
          'account': textValue(claim['account_no']),
          'amount': _amount(claim['amount']),
          'currency': _currency,
        }),
      );
    } else if (claim['status'] == 'FAILED') {
      showMessage(
        context,
        textValue(claim['error_message'], _t('claimFailedTip')),
      );
    }
    await _refreshOverview();
  }

  Future<void> _refreshOverview({bool fromActivation = false}) async {
    final revision = _revision;
    final pollRevision = _pollRevision;
    try {
      final activation = _activationOverview;
      if (!fromActivation && activation != null && activation.$1 == revision) {
        // A write result must read past any pre-write request the service
        // would otherwise share.
        await activation.$2;
        if (!_current(revision)) return;
      }
      final data = await _app!.agent.overview(refresh: true);
      if (!_current(revision) ||
          fromActivation && (_submitting || _pollRevision != pollRevision)) {
        return;
      }
      setState(() {
        _overview = data;
        // A fresh overview also releases a timed-out local claim if it no
        // longer reports the same claim. Don't mask newer authoritative data.
        final pending = asMap(data['pending_claim']);
        if (!_polling ||
            pending['claim_id'] == _localClaim?['claim_id'] &&
                pending['status'] != 'CLAIMING') {
          _localClaim = null;
        }
      });
      if (_dashboard) _maybeResumeClaim();
    } catch (_) {
      // Preserve the last confirmed state.
    }
  }

  String _claimRule() {
    final minutes = (_number(_data['min_hold_seconds']) / 60).ceil();
    final hold = minutes > 0
        ? _t(minutes == 1 ? 'claimRuleHoldOne' : 'claimRuleHold', {
            'minutes': minutes,
          })
        : '';
    return _number(_referral['unlock_lots']) > 0 &&
            _number(_referral['unlock_amount']) > 0
        ? _t('claimRule', {
            'amount': _amount(_referral['unlock_amount']),
            'currency': _currency,
            'lots': _amount(_referral['unlock_lots']),
            'hold': hold,
          })
        : _t('claimRuleGeneric', {'hold': hold});
  }

  Widget _claimConfirmation(
    BuildContext sheetContext, {
    required VoidCallback? onClose,
    required VoidCallback? onConfirm,
    String? error,
  }) {
    final count = _number(_data['referral_claimable_count']).toInt();
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        key: const ValueKey('agent-claim-confirm-sheet'),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetContext).height * .85,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const SizedBox(width: 48),
                  Expanded(
                    child: Text(
                      _t('claimTitle'),
                      textAlign: TextAlign.center,
                      style: Theme.of(sheetContext).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: MaterialLocalizations.of(
                      sheetContext,
                    ).closeButtonTooltip,
                    onPressed: onClose,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Text.rich(
                TextSpan(
                  text: _amount(_data['referral_claimable']),
                  children: [
                    TextSpan(
                      text: ' $_currency',
                      style: const TextStyle(fontSize: 15),
                    ),
                  ],
                ),
                style: const TextStyle(
                  color: _agentAccent,
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                ),
                textAlign: TextAlign.center,
              ),
              Text(
                _t(count == 1 ? 'claimCountOne' : 'claimCount', {
                  'count': count,
                }),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: configuredColor(sheetContext, 'var(--color-text-3)'),
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 12),
              const Divider(),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        _t('claimAccount'),
                        style: TextStyle(
                          color: configuredColor(
                            sheetContext,
                            'var(--color-text-3)',
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: Text(
                        _t('claimAccountValue'),
                        textAlign: TextAlign.end,
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(),
              const SizedBox(height: 12),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: configuredColor(
                    sheetContext,
                    'var(--color-danger-soft)',
                  ),
                  border: Border.all(
                    color: configuredColor(sheetContext, 'var(--color-danger)'),
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.warning_amber_outlined,
                        size: 18,
                        color: configuredColor(
                          sheetContext,
                          'var(--color-danger)',
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _claimRule(),
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    error,
                    style: TextStyle(
                      color: configuredColor(
                        sheetContext,
                        'var(--color-danger)',
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              _AgentAction(
                onPressed: onConfirm,
                child: Text(_t('claimConfirm'), textAlign: TextAlign.center),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool _canSubmitClaim(int revision) =>
      _current(revision) &&
      _app?.loggedIn == true &&
      _app?.api.isCustomer == true &&
      !_submitting &&
      !_polling &&
      _referral['enabled'] == true &&
      _claim['status'] != 'CLAIMING' &&
      textValue(_data['claim_block']).isEmpty &&
      _number(_data['referral_claimable']) > 0;

  Future<void> _requestClaim() async {
    final revision = _revision;
    if (_claimConfirmationOpen || !_canSubmitClaim(revision)) return;
    final app = _app!, owner = _owner, locale = _locale;
    _claimConfirmationOpen = true;
    String? error;
    var outcomeUnknown = false;
    try {
      await showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        enableDrag: false,
        backgroundColor: _agentCardColor(context),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (_) => StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final sheetApp = AppScope.of(sheetContext);
            final sheet = ModalRoute.of(sheetContext)!;
            void closeSheet() {
              if (sheet.isCurrent) {
                sheet.navigator?.pop();
              } else if (sheet.isActive) {
                sheet.navigator?.removeRoute(sheet);
              }
            }

            if (!identical(sheetApp, app) ||
                sheetApp.agent.owner != owner ||
                sheetApp.locale != locale ||
                !_current(revision)) {
              WidgetsBinding.instance.addPostFrameCallback((_) => closeSheet());
              return const SizedBox.shrink();
            }

            return PopScope(
              canPop: !_submitting,
              child: _claimConfirmation(
                sheetContext,
                onClose: _submitting ? null : closeSheet,
                onConfirm: outcomeUnknown || !_canSubmitClaim(revision)
                    ? null
                    : () async {
                        if (outcomeUnknown || !_canSubmitClaim(revision)) {
                          return;
                        }
                        setState(() => _submitting = true);
                        setSheetState(() => error = null);
                        try {
                          await _submitClaim(revision, closeSheet);
                        } catch (failure) {
                          if (!_current(revision) || !sheetContext.mounted) {
                            return;
                          }
                          setSheetState(() {
                            outcomeUnknown =
                                failure is ApiConnectionException ||
                                failure is ApiException &&
                                    failure.outcomeUnknown;
                            error = outcomeUnknown
                                ? _t('claimTimeout')
                                : '$failure';
                          });
                          await _refreshOverview();
                        } finally {
                          if (_current(revision)) {
                            setState(() => _submitting = false);
                            if (sheetContext.mounted && sheet.isActive) {
                              setSheetState(() {});
                            }
                          }
                        }
                      },
                error: error,
              ),
            );
          },
        ),
      );
    } finally {
      _claimConfirmationOpen = false;
    }
  }

  Future<void> _submitClaim(int revision, VoidCallback closeSheet) async {
    final claim = await _app!.agent.write('claim_rewards', {});
    if (!_current(revision)) return;
    closeSheet();
    if (claim.isNotEmpty) setState(() => _localClaim = claim);
    if (claim['status'] == 'CLAIMING') {
      _maybeResumeClaim();
      if (!_polling) await _refreshOverview();
    } else {
      await _finishClaim(claim);
    }
  }

  Future<void> _bind() async {
    final revision = _revision, agent = _app!.agent;
    bool available() =>
        _current(revision) &&
        !_submitting &&
        _data['bind_allowed'] == true &&
        _data['has_inviter'] != true;
    if (!available()) return;
    final bound = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _BindInviteDialog(
        limit: _bindLimit(),
        available: available,
        onBind: (code) async {
          await agent.write('bind_inviter', {'invite_code': code});
        },
      ),
    );
    if (bound != true || !mounted || !_current(revision)) return;
    setState(() => _overview = {..._data, 'has_inviter': true});
    showMessage(context, _t('bindSuccess'));
    await _refreshOverview();
  }

  String _bindLimit() {
    final days = _number(_data['bind_within_days']).toInt();
    if (days <= 0) return _t('bindLimit');
    return _t(days == 1 ? 'bindLimitDaysOne' : 'bindLimitDays', {'days': days});
  }

  Future<void> _editRemark(Map<String, dynamic> client) async {
    final revision = _revision;
    if (!_current(revision) || _submitting) return;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AgentRemarkDialog(
        initial: textValue(client['remark']),
        onSave: (value) async {
          if (!_current(revision)) throw ApiException(_t('loadFailedTapRetry'));
          await _app!.agent.write('client_remark', {
            'client_key': widget.clientKey,
            'remark': value,
          });
          if (_current(revision)) {
            setState(() {
              _details = {
                ...?_details,
                'client': {...asMap(_details?['client']), 'remark': value},
              };
            });
          }
        },
      ),
    );
    if (saved != true || !mounted || !_current(revision)) return;
    showMessage(context, _t('remarkSaved'));
    try {
      await _loadClient(revision);
    } on Exception {
      // The write already succeeded. Keep the saved remark if the read fails.
    }
  }

  Future<void> _release() async {
    final claim = _claim;
    final activity = textValue(claim['bonus_activity_id']);
    final participation = textValue(claim['participation_id']);
    final url =
        activity.isNotEmpty &&
            activity != '0' &&
            participation.isNotEmpty &&
            participation != '0'
        ? configuredWebUrl(
            context,
            '/activity/#/bonus/detail?activity_id=${Uri.encodeComponent(activity)}&participation_id=${Uri.encodeComponent(participation)}',
          )
        : textValue(asMap(_app!.schema['h5_config'])['activity_center_url']);
    if (url.isNotEmpty) {
      await openLink(context, '/external', params: {'url': url});
    }
  }

  String get _title => switch (widget.path) {
    '/agent/rebate' => 'rebateTitle',
    '/agent/referrals' => 'referralsTitle',
    '/agent/clients' => 'clientsTitle',
    '/agent/client' => 'clientDetailTitle',
    '/agent/rules' => 'rulesTitle',
    _ => 'title',
  };

  @override
  Widget build(BuildContext context) {
    final enabled = _data['enabled'] == true;
    return PageFrame(
      title: _t(_title),
      actions: [
        if (_dashboard || widget.path == '/agent/rebate')
          IconButton(
            tooltip: _t('rulesTitle'),
            onPressed: () => openLink(context, '/agent/rules'),
            icon: const Icon(Icons.help_outline),
          ),
      ],
      child: _loading
          ? const LoadingView()
          : _error != null
          ? ErrorView(message: _t('loadFailed'), onRetry: _reload)
          : !enabled
          ? Center(child: Text(_t('notOpen')))
          : ColoredBox(
              color: configuredColor(
                context,
                Theme.of(context).brightness == Brightness.dark
                    ? 'var(--color-bg)'
                    : 'var(--color-bg-2)',
              ),
              child: RefreshIndicator(
                onRefresh: _dashboard && _polling ? _refreshOverview : _reload,
                child: ListView(
                  key: ValueKey(widget.path),
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                  children: switch (widget.path) {
                    '/agent/rebate' => _rebate(),
                    '/agent/referrals' => _referrals(),
                    '/agent/clients' => _clients(),
                    '/agent/client' => _client(),
                    '/agent/rules' => _rules(),
                    _ => _overviewPage(),
                  },
                ),
              ),
            ),
    );
  }

  List<Widget> _overviewPage() => [
    _hero(),
    const SizedBox(height: 10),
    _inviteStats(),
    if (_referral['enabled'] == true) _rewards(),
    if (_data['bind_allowed'] == true && _data['has_inviter'] != true)
      _Panel(
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.confirmation_number_outlined),
          title: Text(_t('bindEntry')),
          subtitle: Text(_bindLimit()),
          trailing: const Icon(Icons.chevron_right),
          onTap: _submitting ? null : _bind,
        ),
      ),
    _pills(
      [
        ('referrals', _t('tabReferral')),
        ('tier', _t('tabTier')),
        ('rebates', _t('tabRebate')),
      ],
      _section,
      (value) => _changeList(() => _section = value),
    ),
    if (_section == 'referrals')
      _Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _heading(
              'myProgress',
              action: _total > 0 ? 'viewAll' : null,
              onAction: () => openLink(context, '/agent/referrals'),
            ),
            ..._listRows('referrals', 'noReferrals'),
          ],
        ),
      )
    else if (_section == 'tier')
      _tier()
    else if (_frozen)
      _frozenPanel()
    else ...[
      _rebateMetrics(),
      _clientPreview(),
      _AgentAction(
        onPressed: () => openLink(context, '/agent/rebate'),
        child: Text(_t('enterRebate'), textAlign: TextAlign.center),
      ),
    ],
  ];

  Widget _hero() {
    final code = textValue(_data['invitation_code']);
    final link = agentInviteLink(
      raw: textValue(_data['invitation_link']),
      code: code,
      appBase: _app!.h5BaseUrl,
      packageName: _app!.runtime.packageName,
    );
    final hasReferral = _referral['enabled'] == true;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final codeColor = dark ? Colors.white : _agentNavy;
    return _AgentRibbon(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _t('heroSlogan'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (hasReferral) ...[
                      Text(
                        '${_amount(_referral['amount'])} $_currency',
                        style: const TextStyle(
                          color: _agentHighlight,
                          fontSize: 32,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        _t('heroPerFriend'),
                        style: const TextStyle(color: Colors.white),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      hasReferral
                          ? _t(
                              _referral['basis'] == 'FIRST_DEPOSIT'
                                  ? 'heroCondFirst'
                                  : 'heroCondCum',
                              {
                                'threshold': _amount(_referral['threshold']),
                                'currency': _currency,
                              },
                            )
                          : _t('heroNoReferral'),
                      style: const TextStyle(
                        color: _agentHeroText,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(
                Icons.card_giftcard_rounded,
                color: _agentHighlight,
                size: 60,
              ),
            ],
          ),
          const SizedBox(height: 12),
          DecoratedBox(
            decoration: BoxDecoration(
              color: dark ? const Color(0x14ffffff) : Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _t('myCode'),
                          style: TextStyle(
                            fontSize: 12,
                            color: dark
                                ? _agentHeroText
                                : const Color(0xff8b929d),
                          ),
                        ),
                        SelectableText(
                          code.isEmpty ? '--' : code,
                          style: TextStyle(
                            color: codeColor,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: codeColor,
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        shape: const StadiumBorder(),
                        textStyle: const TextStyle(fontSize: 13),
                      ),
                      onPressed: code.isEmpty
                          ? null
                          : () => _copyValue(context, code),
                      child: Wrap(
                        spacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Icon(Icons.copy_outlined, size: 14),
                          Text(_t('copy')),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _AgentAction(
                  onPressed: link.isEmpty
                      ? null
                      : () => _copyValue(context, link),
                  child: Text(_t('copyLink'), textAlign: TextAlign.center),
                ),
              ),
              const SizedBox(width: 10),
              Builder(
                builder: (shareContext) => IconButton.filled(
                  tooltip: _t('share'),
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0x29ffffff),
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.share_outlined),
                  onPressed: link.isEmpty
                      ? null
                      : () {
                          final box =
                              shareContext.findRenderObject() as RenderBox?;
                          SharePlus.instance.share(
                            ShareParams(
                              text: link,
                              sharePositionOrigin: box?.hasSize == true
                                  ? box!.localToGlobal(Offset.zero) & box.size
                                  : null,
                            ),
                          );
                        },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _inviteStats() => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, stat) in [
            (
              Icons.person_outline,
              'statInvited',
              textValue(_data['invited_count'], '0'),
              '',
            ),
            (
              Icons.person_add_alt_1_outlined,
              'statEffective',
              textValue(_data['effective_count'], '0'),
              '',
            ),
            (
              Icons.payments_outlined,
              'statRewards',
              _amount(_data['total_rewards']),
              ' $_currency',
            ),
          ].indexed) ...[
            if (index > 0) const SizedBox(width: 8),
            Expanded(
              child: _Panel(
                margin: EdgeInsets.zero,
                padding: const EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 10,
                ),
                child: Column(
                  children: [
                    Icon(
                      stat.$1,
                      size: 20,
                      color: index == 2
                          ? _agentAccent
                          : Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xffa8afb8)
                          : _agentNavy,
                    ),
                    const SizedBox(height: 2),
                    Text.rich(
                      TextSpan(
                        text: stat.$3,
                        children: [
                          TextSpan(
                            text: stat.$4,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      _t(stat.$2),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: configuredColor(context, 'var(--color-text-3)'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _rewards() {
    final claim = _claim;
    final claimable = _number(_data['referral_claimable']);
    final credited = _number(_data['referral_credited']);
    final block = textValue(_data['claim_block']);
    final status = textValue(claim['status']);
    final showBlock =
        block.isNotEmpty &&
        (claimable > 0 || _number(_data['invited_count']) > 0);
    if (claimable <= 0 && credited <= 0 && claim.isEmpty && !showBlock) {
      return const SizedBox.shrink();
    }
    final activation = [
      'KYC_REQUIRED',
      'DEPOSIT_REQUIRED',
      'KYC_AND_DEPOSIT_REQUIRED',
    ].contains(block);
    final canClaim = claimable > 0 && block.isEmpty && status != 'CLAIMING';
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _t('claimableRewards'),
                      style: TextStyle(
                        fontSize: 12,
                        color: configuredColor(context, 'var(--color-text-3)'),
                      ),
                    ),
                    Text.rich(
                      TextSpan(
                        text: _amount(claimable),
                        children: [
                          TextSpan(
                            text: ' $_currency',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              if (canClaim) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: _AgentAction(
                    buttonKey: const ValueKey('agent-claim-rewards'),
                    onPressed: _submitting || _polling ? null : _requestClaim,
                    child: Text(
                      _t('claimButton', {
                        'amount': _amount(claimable),
                        'currency': _currency,
                      }),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (showBlock)
            Text(
              _t(
                activation
                    ? 'claimBlocked'
                    : block == 'FROZEN'
                    ? 'frozen'
                    : 'claimUnavailable',
              ),
            ),
          if (showBlock)
            Wrap(
              spacing: 6,
              children: [
                if (activation && _data['kyc_passed'] != true)
                  TextButton(
                    onPressed: () =>
                        openLink(context, '/mine/authentication/transit'),
                    child: Text(_t('goKyc')),
                  ),
                if (activation && _data['deposited'] != true)
                  TextButton(
                    onPressed: () => openLink(context, '/mine/wallet/diposit'),
                    child: Text(_t('goDeposit')),
                  ),
                if (!activation)
                  TextButton(
                    onPressed: () => openLink(context, '/mine/service'),
                    child: Text(_app!.t('online_custom')),
                  ),
              ],
            ),
          if (status == 'CLAIMING')
            Text(
              _t(_claimTimedOut ? 'claimTimeout' : 'claimProcessingTip', {
                'amount': _amount(claim['amount']),
                'currency': _currency,
              }),
            ),
          if (status == 'FAILED')
            Text(textValue(claim['error_message'], _t('claimFailedTip'))),
          if (status == 'CLAIMING' || status == 'FAILED')
            TextButton(
              onPressed: _polling ? null : _refreshOverview,
              child: Text(_t('refresh')),
            ),
          if (credited > 0)
            Text(
              _t('claimedTotal', {
                'amount': _amount(credited),
                'currency': _currency,
              }),
            ),
          if (status == 'CLAIMED')
            Text(
              _t('claimLast', {
                'amount': _amount(claim['amount']),
                'currency': _currency,
                'account': textValue(claim['account_no']),
              }),
            ),
          if (credited > 0 || status == 'CLAIMED')
            TextButton(onPressed: _release, child: Text(_t('viewRelease'))),
        ],
      ),
    );
  }

  Widget _tier() {
    final summary = _summary;
    final metrics = asMaps(summary['progress']);
    return Column(
      children: [
        _currentTierBanner(),
        const SizedBox(height: 10),
        _tierProgress(summary, metrics),
      ],
    );
  }

  Widget _currentTierBanner() {
    final tier = textValue(_summary['tier_name']);
    final hasTier = textValue(_summary['tier_code']).isNotEmpty;
    Widget column(String title, String value, Color color) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(color: _agentHeroText, fontSize: 12),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
    return _AgentRibbon(
      onTap: _showTiers,
      child: IntrinsicHeight(
        child: Row(
          children: [
            const CircleAvatar(
              backgroundColor: _agentHighlight,
              foregroundColor: Color(0xff8a4b00),
              child: Icon(Icons.emoji_events_outlined, size: 22),
            ),
            const SizedBox(width: 10),
            column(
              _t('currentTier'),
              tier.isEmpty ? _t('noTier') : tier,
              Colors.white,
            ),
            const VerticalDivider(width: 15, color: Color(0x4dffffff)),
            column(
              _t('rebatePerLot'),
              _perLot(hasTier ? _summary['rebate_per_lot'] : 0),
              _agentHighlight,
            ),
            const Icon(Icons.chevron_right, size: 18, color: Colors.white),
          ],
        ),
      ),
    );
  }

  Widget _tierProgress(
    Map<String, dynamic> summary,
    List<Map<String, dynamic>> metrics,
  ) => _Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (textValue(summary['next_tier_name']).isNotEmpty)
          _headingText(
            _t('upgradeTo', {'name': textValue(summary['next_tier_name'])}),
          )
        else if (textValue(summary['tier_code']).isNotEmpty)
          Text(_t('topTier'))
        else
          Center(child: Text(_t('empty'))),
        for (final metric in metrics)
          if (['LOTS', 'EFFECTIVE_CLIENTS', 'FUNDS'].contains(metric['metric']))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _t(switch (metric['metric']) {
                      'LOTS' => 'metricLots',
                      'EFFECTIVE_CLIENTS' => 'metricClients',
                      _ => 'metricFunds',
                    }),
                  ),
                  Text(
                    _number(metric['target']) <= 0
                        ? _t('noRequirement')
                        : '${textValue(metric['current'], '0')} / ${textValue(metric['target'])}',
                  ),
                  if (_number(metric['target']) > 0)
                    LinearProgressIndicator(
                      value: _number(metric['ratio']).clamp(0, 1).toDouble(),
                    ),
                  if (metric['metric'] == 'FUNDS')
                    Text(
                      _t('metricFundsSub', {
                        'netDeposit': _amount(metric['current_net_deposit']),
                        'equity': _amount(metric['current_equity']),
                        'currency': _currency,
                      }),
                    ),
                ],
              ),
            ),
      ],
    ),
  );

  String _perLot(dynamic value) =>
      _t('perLot', {'amount': _amount(value), 'currency': _currency});

  String _tierCondition(Map<String, dynamic> tier) {
    final result = [
      if (_number(tier['min_monthly_lots']) > 0)
        _t('condLots', {'lots': _amount(tier['min_monthly_lots'])}),
      if (_number(tier['min_effective_clients']) > 0)
        _t('condClients', {
          'clients': _number(tier['min_effective_clients']).toInt(),
        }),
      if (_number(tier['min_monthly_net_deposit']) > 0 ||
          _number(tier['min_month_end_equity']) > 0)
        _t('condFunds', {
          'netDeposit': _amount(tier['min_monthly_net_deposit']),
          'equity': _amount(tier['min_month_end_equity']),
          'currency': _currency,
        }),
    ];
    return result.isEmpty ? _t('condNone') : result.join(_t('condJoiner'));
  }

  Widget _tierRow(Map<String, dynamic> tier) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(
      textValue(asMap(tier['names'])[_app!.locale], textValue(tier['name'])),
    ),
    subtitle: Text(
      '${_perLot(tier['rebate_per_lot'])}\n${_tierCondition(tier)}',
    ),
  );

  void _showTiers() {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: .75,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _heading('tierSheetTitle'),
            for (final tier in _tiers) _tierRow(tier),
            Text(_t('tierSheetFootnote')),
          ],
        ),
      ),
    );
  }

  Widget _frozenPanel() => _Panel(
    child: ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.lock_outline),
      title: Text(_t('frozen')),
      onTap: () => openLink(context, '/mine/service'),
    ),
  );

  Widget _rebateMetrics() => _Panel(
    child: IntrinsicHeight(
      child: Row(
        children: [
          for (final (index, metric) in [
            ('monthLots', _amount(_summary['lots']), _t('unitLots')),
            ('monthRebate', _amount(_summary['rebate_amount']), _currency),
            ('lastMonthPaid', _amount(_data['last_month_paid']), _currency),
          ].indexed) ...[
            if (index > 0) const VerticalDivider(width: 13),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _t(metric.$1),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: configuredColor(context, 'var(--color-text-3)'),
                    ),
                  ),
                  Text.rich(
                    TextSpan(
                      text: metric.$2,
                      children: [
                        TextSpan(
                          text: ' ${metric.$3}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: index == 1 ? _agentAccent : null,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _clientPreview() => _Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _headingText(_t('contribution', {'month': _t('thisMonth')})),
        ..._listRows('clients', 'noClientsAll'),
        if (_total > 0)
          TextButton(
            onPressed: () => openLink(context, '/agent/clients'),
            child: Text(_t('viewAllClients')),
          ),
      ],
    ),
  );

  List<Widget> _referrals() => [
    _Panel(
      child: Text(
        _t(_total == 1 ? 'referralsTotalOne' : 'referralsTotal', {
          'count': _total,
        }),
      ),
    ),
    _Panel(child: Column(children: _listRows('referrals', 'noReferrals'))),
  ];

  List<Widget> _clients() => [
    _pills(
      [
        ('', _t('filterAll')),
        ('EFFECTIVE', _t('filterEffective')),
        ('NO_TRADE', _t('filterNoTrade')),
      ],
      _filter,
      (filter) => _changeList(() => _filter = filter),
    ),
    _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${_t(_total == 1 ? 'clientsTotalOne' : 'clientsTotal', {'count': _total})} · ${_t('sortByLots')}',
          ),
          ..._listRows('clients', switch (_filter) {
            'EFFECTIVE' => 'noClients',
            'NO_TRADE' => 'noClientsNoTrade',
            _ => 'noClientsAll',
          }),
        ],
      ),
    ),
  ];

  List<Widget> _rebate() => [
    if (_frozen)
      _frozenPanel()
    else ...[
      _tier(),
      _rebateMetrics(),
      _pills(
        [
          ('clients', _t('tabClients')),
          ('rebates', _t('tabRebates')),
          ('settlements', _t('tabSettlements')),
        ],
        _rebateTab,
        (tab) => _changeList(() => _rebateTab = tab),
      ),
      if (_rebateTab == 'clients')
        _clientPreview()
      else
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_rebateTab == 'rebates') ...[
                _monthSwitcher(),
                _monthlyRebateSummary(),
              ],
              ..._listRows(
                _rebateTab,
                _rebateTab == 'settlements' ? 'noSettlements' : 'empty',
              ),
            ],
          ),
        ),
    ],
  ];

  Widget _monthlyRebateSummary() {
    final month = _formatMonth(_month);
    final summary = asMap(_lastResponse['summary']);
    final lots = _amount(summary['lots']);
    final rebateLabel = _t(
      summary['final'] == true ? 'monthRebateFinal' : 'monthRebateEstimated',
    );
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              '${_t('monthLotsOf', {'month': month})} $lots ${_t('unitLots')}',
              style: TextStyle(
                fontSize: 13,
                color: configuredColor(context, 'var(--color-text-2)'),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$rebateLabel ${_amount(summary['rebate_amount'])} $_currency',
              textAlign: TextAlign.end,
              style: const TextStyle(fontSize: 13, color: _agentAccent),
            ),
          ),
        ],
      ),
    );
  }

  int _shiftMonth(int direction) {
    final date = DateTime(_month ~/ 100, _month % 100 + direction);
    return date.year * 100 + date.month;
  }

  Widget _monthSwitcher() => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      IconButton(
        tooltip: _t('prevMonth'),
        icon: const Icon(Icons.chevron_left),
        onPressed: () => _changeList(() => _month = _shiftMonth(-1)),
      ),
      Text(_formatMonth(_month)),
      IconButton(
        tooltip: _t('nextMonth'),
        icon: const Icon(Icons.chevron_right),
        onPressed: _month >= _latestMonth
            ? null
            : () => _changeList(() => _month = _shiftMonth(1)),
      ),
    ],
  );

  List<Widget> _listRows(String endpoint, String empty) => [
    for (final row in _items)
      switch (endpoint) {
        'referrals' => _referralRow(row),
        'settlements' => _settlementRow(row),
        _ => _clientRow(row, month: endpoint == 'rebates' ? _month : null),
      },
    if (_loadingList)
      const Padding(
        padding: EdgeInsets.all(12),
        child: Center(child: CircularProgressIndicator()),
      )
    else if (_listError != null)
      TextButton(onPressed: _loadList, child: Text(_t('loadFailedTapRetry')))
    else if (_items.isEmpty)
      Padding(
        key: ValueKey('agent-list-empty-$endpoint'),
        padding: const EdgeInsets.fromLTRB(0, 24, 0, 12),
        child: Center(
          child: Text(
            _t(empty),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: configuredColor(context, 'var(--color-text-3)'),
            ),
          ),
        ),
      )
    else if (!_finished)
      TextButton(onPressed: _loadList, child: Text(_t('viewAll'))),
  ];

  Widget _referralRow(Map<String, dynamic> row) {
    final registration = _t('registeredAt', {
      'date': _date(row['registered_at']),
    });
    final progress = switch (row['progress_status']) {
      'QUALIFIED' => 'statusQualified',
      'PENDING_DEPOSIT' => 'statusPendingDeposit',
      _ => 'statusNotQualified',
    };
    final reward = switch (row['reward_status']) {
      'WAITING_KYC' => 'rewardWaitingKyc',
      'CLAIMABLE' => 'rewardClaimable',
      'CLAIMING' => 'rewardClaiming',
      'CLAIMED' => 'rewardClaimed',
      'INELIGIBLE'
          when row['ineligible_reason'] == 'REGISTERED_BEFORE_PROGRAM' =>
        'rewardBeforeProgram',
      'INELIGIBLE' => 'rewardIneligible',
      'VOIDED' => 'rewardVoided',
      'FROZEN' => 'rewardFrozen',
      _ => '',
    };
    final first = _referral['basis'] == 'FIRST_DEPOSIT';
    final deposit = _number(
      row[first ? 'first_deposit_amount' : 'cum_net_deposit'],
    );
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        textValue(
          row['remark'],
          textValue(row['display_name'], _uid(row['invitee_id'])),
        ),
      ),
      subtitle: Text(
        [
          registration,
          _t(progress),
          if (deposit > 0)
            _t(first ? 'referralFirstDeposit' : 'referralCumDeposit', {
              'amount': _amount(deposit),
              'currency': _currency,
            })
          else
            _t('referralNotDeposited'),
          if (reward.isNotEmpty)
            _t(reward, {
              'amount': _amount(row['reward_amount']),
              'currency': _currency,
            }),
        ].join(' · '),
      ),
    );
  }

  Widget _clientRow(Map<String, dynamic> row, {int? month}) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.account_circle_outlined),
    title: Text(
      textValue(
        row['remark'],
        textValue(row['display_name'], _uid(row['client_id'])),
      ),
    ),
    subtitle: Text(
      [
        _uid(row['client_id']),
        _t(row['effective'] == true ? 'effectiveClient' : 'notEffective'),
        '${_amount(row['lots'])} ${_t('unitLots')}',
        if (row['excluded'] == true) _t('excluded'),
      ].join(' · '),
    ),
    trailing: Text('${_amount(row['rebate_amount'])} $_currency'),
    onTap: textValue(row['client_key']).isEmpty
        ? null
        : () async {
            final revision = _revision;
            await openLink(
              context,
              '/agent/client',
              params: {'key': row['client_key'], 'month': ?month},
            );
            if (_current(revision)) _changeList(() {});
          },
  );

  Widget _settlementRow(Map<String, dynamic> row) {
    final status = switch (row['status']) {
      'PENDING' => 'settlementStatusPending',
      'PAYING' => 'settlementStatusPaying',
      'SETTLED' => 'settlementStatusSettled',
      'PAY_FAILED' => 'settlementStatusFailed',
      'VOIDED' => 'settlementStatusVoided',
      'SKIPPED_FROZEN' => 'settlementStatusFrozen',
      _ => '',
    };
    final people = _number(row['effective_clients']).toInt();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        '${_formatMonth(row['month'])} · ${textValue(row['tier_name'])}',
      ),
      subtitle: Text(
        [
          _t(people == 1 ? 'settlementLotsOne' : 'settlementLots', {
            'lots': _amount(row['lots']),
            'clients': people,
          }),
          if (status.isNotEmpty) _t(status) else textValue(row['status']),
          if (_number(row['settled_at']) > 0)
            _t('settledAt', {'time': _date(row['settled_at'], time: true)}),
        ].join(' · '),
      ),
      trailing: Text('${_amount(row['amount'])} $_currency'),
    );
  }

  List<Widget> _client() {
    final details = _details;
    if (details == null) {
      return [const Center(child: CircularProgressIndicator())];
    }
    final client = asMap(details['client']);
    if (client.isEmpty) return [Center(child: Text(_t('clientMissing')))];
    final id = _uid(client['client_id']);
    final month = _formatMonth(details['month']);
    final categories = asMap(details['lots_by_category']);
    final palette = [
      const Color(0xffbe8220),
      const Color(0xff75849b),
      const Color(0xff7a5cda),
      const Color(0xffc35a3e),
      const Color(0xff0a8e7e),
      const Color(0xff3583d8),
    ];
    final segments = [
      for (final (index, category) in _categories.indexed)
        if (_number(categories[category.$1]) > 0)
          (
            caption: _t(category.$2),
            value: _number(categories[category.$1]),
            color: palette[index],
          ),
    ];
    final trend = [...asMaps(details['monthly'])]
      ..sort((a, b) => _number(a['month']).compareTo(_number(b['month'])));
    final maxTrend = trend.fold<double>(
      0,
      (max, item) => math.max(max, _number(item['lots'])),
    );
    return [
      _Panel(
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.account_circle_outlined),
          title: Text(
            textValue(client['remark'], textValue(client['display_name'], id)),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(id),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  _clientStatus(
                    _t(
                      client['effective'] == true
                          ? 'effectiveClient'
                          : 'notEffective',
                    ),
                    tone: client['effective'] == true
                        ? const Color(0xff218443)
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  if (client['excluded'] == true)
                    _clientStatus(
                      _t('excluded'),
                      tone: Theme.of(context).colorScheme.error,
                    ),
                ],
              ),
            ],
          ),
          trailing: IconButton(
            tooltip: _t('editRemark'),
            onPressed: _submitting ? null : () => _editRemark(client),
            icon: const Icon(Icons.edit_outlined),
          ),
        ),
      ),
      _Panel(
        child: _metrics([
          (_t('clientMonthLots', {'month': month}), _amount(client['lots'])),
          (
            _t('estimatedRebate'),
            '${_amount(client['rebate_amount'])} $_currency',
          ),
        ]),
      ),
      _Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _headingText(_t('distribution', {'month': month})),
            if (segments.isEmpty)
              Text(_t('noTrades'))
            else ...[
              Center(
                child: SizedBox.square(
                  dimension: 132,
                  child: CustomPaint(
                    painter: _AgentDonut(segments),
                    child: Center(
                      child: Text(
                        _amount(
                          segments.fold<double>(
                            0,
                            (sum, item) => sum + item.value,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              for (final segment in segments)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Icon(Icons.circle, size: 10, color: segment.color),
                      const SizedBox(width: 8),
                      Expanded(child: Text(segment.caption)),
                      Text(_amount(segment.value)),
                    ],
                  ),
                ),
            ],
            for (final item in asMaps(details['lots_by_symbol']))
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(textValue(item['symbol'])),
                trailing: Text('${_amount(item['lots'])} ${_t('unitLots')}'),
              ),
          ],
        ),
      ),
      _Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _headingText(_t('trend', {'n': 3})),
            if (maxTrend <= 0)
              Text(_t('noTrades'))
            else
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final item in trend)
                    Expanded(
                      child: Column(
                        children: [
                          Text(_amount(item['lots'])),
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              width: 20,
                              height: math.max(
                                0,
                                _number(item['lots']) / maxTrend * 80,
                              ),
                              decoration: BoxDecoration(
                                color: item['month'] == details['month']
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(
                                        context,
                                      ).colorScheme.primaryContainer,
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(4),
                                ),
                              ),
                            ),
                          ),
                          Text(_formatMonth(item['month'])),
                        ],
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
      _Panel(
        child: _metrics([
          (_t('registerTime'), _date(client['registered_at'])),
          (
            _t('cumNetDeposit'),
            '${_amount(client['cum_net_deposit'])} $_currency',
          ),
          (_t('cumLots'), _amount(client['cum_lots'])),
          (_t('lastTradeDate'), _date(client['last_close_at'])),
        ]),
      ),
    ];
  }

  Widget _clientStatus(String label, {required Color tone}) => DecoratedBox(
    decoration: BoxDecoration(
      color: tone.withValues(alpha: .1),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Text(label, style: TextStyle(color: tone, fontSize: 12)),
    ),
  );

  List<Widget> _rules() {
    final args = <String, Object>{
      'amount': _amount(_referral['amount']),
      'threshold': _amount(_referral['threshold']),
      'currency': _currency,
    };
    final minutes = (_number(_data['min_hold_seconds']) / 60).ceil();
    final day = _number(_data['payout_day_of_month']).toInt();
    final symbols = asMaps(_data['symbols']);
    return [
      _ruleGroup('ruleHowTitle', [
        _t('ruleHow1'),
        _t('ruleHow2'),
        _t('ruleHow3'),
      ]),
      if (_referral['enabled'] == true)
        _ruleGroup('ruleReferralTitle', [
          _t(
            _referral['basis'] == 'FIRST_DEPOSIT'
                ? 'ruleReferral1First'
                : 'ruleReferral1Cum',
            args,
          ),
          _t('ruleReferral2'),
          _claimRule(),
          _t('ruleReferral3'),
          '${_t('ruleReferral5')}${_bindLimit()}',
        ]),
      _ruleGroup('ruleRebateTitle', [
        _t('ruleRebate1'),
        _t('ruleRebate2'),
        '${_t('ruleRebate3')}${minutes > 0 ? ' ${_t(minutes == 1 ? 'ruleHoldMinutesOne' : 'ruleHoldMinutes', {'minutes': minutes})}' : ''}',
        day > 0 ? _t('ruleRebate4Day', {'day': day}) : _t('ruleRebate4'),
      ]),
      if (symbols.isNotEmpty)
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _heading('ruleSymbolsTitle'),
              for (final (category, title) in _categories)
                if (symbols.any((item) => item['category'] == category))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(_t(title)),
                    subtitle: Text(
                      symbols
                          .where((item) => item['category'] == category)
                          .map((item) => textValue(item['symbol']))
                          .where((item) => item.isNotEmpty)
                          .join(' / '),
                    ),
                  ),
            ],
          ),
        ),
      if (_tiers.isNotEmpty)
        _Panel(
          child: Column(
            children: [
              _heading('tierSheetTitle'),
              for (final tier in _tiers) _tierRow(tier),
            ],
          ),
        ),
      Text(_t('ruleFinal')),
    ];
  }

  Widget _ruleGroup(String title, List<String> rules) => _Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heading(title),
        for (final (index, rule) in rules.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('${index + 1}. $rule'),
          ),
      ],
    ),
  );

  Widget _heading(String key, {String? action, VoidCallback? onAction}) => Row(
    children: [
      Expanded(child: _headingText(_t(key))),
      if (action != null)
        Flexible(
          child: TextButton(
            onPressed: onAction,
            child: Text(_t(action), textAlign: TextAlign.end),
          ),
        ),
    ],
  );

  Widget _headingText(String value) =>
      Text(value, style: Theme.of(context).textTheme.titleMedium);

  Widget _pills(
    List<(String, String)> items,
    String selected,
    ValueChanged<String> change,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: _agentCardColor(context),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            for (final (key, label) in items)
              Expanded(
                child: Semantics(
                  selected: selected == key,
                  child: TextButton(
                    onPressed: () {
                      if (selected != key) change(key);
                    },
                    style: TextButton.styleFrom(
                      backgroundColor: selected == key
                          ? Theme.of(context).brightness == Brightness.dark
                                ? const Color(0xff2a5099)
                                : _agentNavy
                          : Colors.transparent,
                      foregroundColor: selected == key
                          ? Colors.white
                          : Theme.of(context).colorScheme.onSurface,
                      minimumSize: const Size(0, 38),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      textStyle: TextStyle(
                        fontSize: 14,
                        fontWeight: selected == key
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                    child: Text(label, textAlign: TextAlign.center),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _metrics(List<(String, String)> metrics) => LayoutBuilder(
    builder: (context, constraints) {
      final width = (constraints.maxWidth - 10) / 2;
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final (label, value) in metrics)
            SizedBox(
              width: width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Theme.of(context).textTheme.bodySmall),
                  Text(value, style: Theme.of(context).textTheme.titleMedium),
                ],
              ),
            ),
        ],
      );
    },
  );
}

const _categories = [
  ('GOLD', 'catGold'),
  ('SILVER', 'catSilver'),
  ('OIL', 'catOil'),
  ('GAS', 'catGas'),
  ('US_INDEX', 'catUsIndex'),
  ('OTHER', 'catOther'),
];

class _Panel extends StatelessWidget {
  const _Panel({
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.margin = const EdgeInsets.only(bottom: 10),
  });

  final Widget child;
  final EdgeInsets padding;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) => Card(
    margin: margin,
    elevation: 0,
    color: _agentCardColor(context),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    child: Padding(padding: padding, child: child),
  );
}

class _AgentRibbon extends StatelessWidget {
  const _AgentRibbon({required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final border = BorderRadius.circular(16);
    return Material(
      borderRadius: border,
      color: _agentNavy,
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(gradient: _agentHeroGradient(context)),
        child: InkWell(
          onTap: onTap,
          child: Padding(padding: const EdgeInsets.all(14), child: child),
        ),
      ),
    );
  }
}

class _AgentAction extends StatelessWidget {
  const _AgentAction({
    required this.onPressed,
    required this.child,
    this.buttonKey,
    this.horizontalPadding = 12,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final Key? buttonKey;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: onPressed == null ? .55 : 1,
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xffffab3a), Color(0xffff7a12)],
        ),
        borderRadius: BorderRadius.circular(999),
      ),
      child: FilledButton(
        key: buttonKey,
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          foregroundColor: Colors.white,
          disabledForegroundColor: Colors.white,
          backgroundColor: Colors.transparent,
          disabledBackgroundColor: Colors.transparent,
          minimumSize: const Size(0, 44),
          padding: EdgeInsets.symmetric(
            horizontal: horizontalPadding,
            vertical: 8,
          ),
          elevation: 0,
          shape: const StadiumBorder(),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        child: child,
      ),
    ),
  );
}

class _AgentDonut extends CustomPainter {
  const _AgentDonut(this.segments);

  final List<({String caption, double value, Color color})> segments;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 14.0;
    final bounds = (Offset.zero & size).deflate(stroke / 2);
    final total = segments.fold<double>(0, (sum, item) => sum + item.value);
    if (total <= 0) return;
    var start = -math.pi / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    for (final segment in segments) {
      final sweep = segment.value / total * 2 * math.pi;
      canvas.drawArc(bounds, start, sweep, false, paint..color = segment.color);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_AgentDonut old) => old.segments != segments;
}

class _BindInviteDialog extends StatefulWidget {
  const _BindInviteDialog({
    required this.limit,
    required this.available,
    required this.onBind,
  });

  final String limit;
  final bool Function() available;
  final Future<void> Function(String) onBind;

  @override
  State<_BindInviteDialog> createState() => _BindInviteDialogState();
}

class _BindInviteDialogState extends State<_BindInviteDialog> {
  final _controller = TextEditingController();
  bool _verifying = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    final agent = AppScope.of(context).agent;
    final owner = agent.owner;
    final route = ModalRoute.of(context);
    final code = normalizeInviteCode(_controller.text);
    bool current() =>
        mounted &&
        route?.isCurrent == true &&
        agent.owner == owner &&
        widget.available() &&
        normalizeInviteCode(_controller.text) == code;
    if (code.isEmpty || _verifying || !current()) return;
    setState(() {
      _verifying = true;
      _error = null;
    });
    try {
      ({bool valid, String name})? result;
      try {
        result = await agent.checkCode(code);
      } catch (_) {
        // The server can decide when the optional preview is unavailable.
      }
      if (!mounted || !current()) return;
      if (result?.valid == false) {
        setState(() => _error = _copy(context, 'bindInvalid'));
        return;
      }
      final name = result?.name ?? '';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          key: const ValueKey('agent-bind-confirmation'),
          scrollable: true,
          title: Text(_copy(dialog, 'bindTitle')),
          content: Text(
            _copy(dialog, 'bindConfirmTip', {
              'name': name.isEmpty ? code : name,
            }),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(MaterialLocalizations.of(dialog).cancelButtonLabel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(MaterialLocalizations.of(dialog).okButtonLabel),
            ),
          ],
        ),
      );
      if (confirmed != true || !current()) return;
      await widget.onBind(code);
      if (!mounted || route?.isActive != true) return;
      final navigator = Navigator.of(context);
      final bound = agent.owner == owner && widget.available();
      if (route!.isCurrent) {
        navigator.pop(bound);
      } else {
        navigator.removeRoute(route, bound);
      }
    } catch (error) {
      if (current()) {
        setState(
          () => _error = error is ApiException ? error.message : '$error',
        );
      }
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_verifying,
    child: AlertDialog(
      key: const ValueKey('agent-bind-invite'),
      title: Text(_copy(context, 'bindTitle')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${_copy(context, 'bindDesc')}${widget.limit}'),
            const SizedBox(height: 10),
            InviteCodeField(
              controller: _controller,
              enabled: !_verifying,
              binding: true,
            ),
            if (_error case final message?)
              Text(
                message,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _verifying ? null : () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: _verifying ? null : _verify,
          child: Text(_copy(context, 'bindConfirm')),
        ),
      ],
    ),
  );
}

class _AgentRemarkDialog extends StatefulWidget {
  const _AgentRemarkDialog({required this.initial, required this.onSave});

  final String initial;
  final Future<void> Function(String) onSave;

  @override
  State<_AgentRemarkDialog> createState() => _AgentRemarkDialogState();
}

class _AgentRemarkDialogState extends State<_AgentRemarkDialog> {
  late final _text = TextEditingController(text: widget.initial);
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    if (_saving) return;
    final route = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(_text.text.trim());
      if (!mounted || route == null || !route.isActive) return;
      if (route.isCurrent) {
        navigator.pop(true);
      } else {
        navigator.removeRoute(route, true);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = error is ApiException ? error.message : '$error';
        });
      }
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      scrollable: true,
      title: Text(_copy(context, 'editRemark')),
      content: TextField(
        controller: _text,
        maxLength: 32,
        enabled: !_saving,
        decoration: InputDecoration(
          hintText: _copy(context, 'remarkPlaceholder', {'max': 32}),
          error: _error == null ? null : Text(_error!),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(MaterialLocalizations.of(context).saveButtonLabel),
        ),
      ],
    ),
  );
}
