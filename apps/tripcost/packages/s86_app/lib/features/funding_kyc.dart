import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api_client.dart';
import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../widgets/s86_widgets.dart';

typedef _FundingReadOwner = ({
  int generation,
  int line,
  int foreground,
  String user,
});

class _FundingReadLifecycle with WidgetsBindingObserver {
  _FundingReadLifecycle() {
    WidgetsBinding.instance.addObserver(this);
    clock.start();
  }

  final clock = Stopwatch();
  int foreground = 0;
  bool get visible {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) foreground++;
  }

  _FundingReadOwner owner(AppState app) => (
    generation: app.api.sessionGeneration,
    line: app.api.accessLineGeneration,
    foreground: foreground,
    user: app.api.userId,
  );
}

final _fundingReadLifecycle = _FundingReadLifecycle();
final _fundingReads = Expando<_FundingRead>();

class _FundingRead {
  int version = 0;
  ({_FundingReadOwner owner, Duration startedAt, Set<String> allowed})? recent;
}

const _fundingReadKeys = {
  'DEPOSIT': 'deposit',
  'WITHDRAWAL': 'withdrawal',
  'TRADING': 'trading',
};

/// 仅记录只读接口已放行的操作。prepare 的结果仍只属于本次操作。
Future<Map<String, dynamic>> readFundingVerification(AppState app) async {
  final lifecycle = _fundingReadLifecycle;
  final owner = lifecycle.owner(app);
  final startedAt = lifecycle.clock.elapsed;
  final cache = _fundingReads[app] ??= _FundingRead();
  final version = ++cache.version;
  final foreground = lifecycle.visible;
  bool current() => version == cache.version && owner == lifecycle.owner(app);
  try {
    final status = asMap(
      await app.api.get('/violet/api/user/get/verification_status'),
    );
    if (current() && foreground && lifecycle.visible && app.api.isCustomer) {
      cache.recent = (
        owner: owner,
        startedAt: startedAt,
        allowed: {
          for (final operation in _fundingReadKeys.entries)
            if (asMap(status[operation.value])['operation'] == operation.key &&
                _entryKind(asMap(status[operation.value])) ==
                    _EntryKind.allowed)
              operation.key,
        },
      );
    }
    return status;
  } catch (_) {
    if (current()) cache.recent = null;
    rethrow;
  }
}

bool _canEnterFromFundingRead(AppState app, String operation) {
  final recent = _fundingReads[app]?.recent;
  if (recent == null || !app.api.isCustomer) return false;
  final lifecycle = _fundingReadLifecycle;
  return lifecycle.visible &&
      recent.owner == lifecycle.owner(app) &&
      lifecycle.clock.elapsed - recent.startedAt <=
          const Duration(seconds: 30) &&
      recent.allowed.contains(operation);
}

Future<String?> promptFundingPassword(
  BuildContext context, {
  String? error,
}) async {
  final app = AppScope.of(context);
  final generation = app.api.sessionGeneration;
  final source = ModalRoute.of(context);
  var answered = false;
  final answer = await showModalBottomSheet<({String? password, bool recover})>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => Padding(
      padding: EdgeInsets.fromLTRB(
        24,
        20,
        24,
        MediaQuery.viewInsetsOf(sheet).bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            app.t('sum_password_input'),
            style: Theme.of(sheet).textTheme.titleLarge,
          ),
          if (error != null) Text(error, textAlign: TextAlign.center),
          const SizedBox(height: 24),
          TextField(
            obscureText: true,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            textAlign: TextAlign.center,
            onChanged: (value) {
              if (value.length != 6 ||
                  answered ||
                  generation != app.api.sessionGeneration ||
                  ModalRoute.of(sheet)?.isCurrent == false) {
                return;
              }
              answered = true;
              Navigator.pop(sheet, (
                password: app.api.hashPassword(value),
                recover: false,
              ));
            },
          ),
          const SizedBox(height: 24),
          TextButton(
            key: const ValueKey('funding-password-recovery'),
            onPressed: () {
              if (answered || generation != app.api.sessionGeneration) return;
              answered = true;
              Navigator.pop(sheet, (password: null, recover: true));
            },
            child: Text(app.t('forget_the_capital_password')),
          ),
        ],
      ),
    ),
  );
  if (!context.mounted ||
      !identical(AppScope.of(context), app) ||
      generation != app.api.sessionGeneration ||
      source?.isCurrent == false ||
      answer == null) {
    return null;
  }
  if (answer.recover) {
    await openLink(
      context,
      app.runtime.clientVariant == 'legacy' ? '/mine/vcode' : '/mine/vcode2',
      params: {'type': '7'},
    );
    return null;
  }
  return answer.password;
}

Future<Map<String, dynamic>> prepareFundingKyc(
  AppState app,
  Map<String, dynamic> request,
) async {
  final view = asMap(
    await app.api.post('/violet/api/user/kyc/funding/prepare', request),
  );
  if (view['operation'] != request['operation'] || view['entry'] is! Map) {
    throw ApiException(app.t('please_try_again_later'));
  }
  return view;
}

class FundingEntryPage extends StatefulWidget {
  const FundingEntryPage({
    super.key,
    required this.operation,
    required this.child,
  });

  final String operation;
  final Widget child;

  @override
  State<FundingEntryPage> createState() => _FundingEntryPageState();
}

class _FundingEntryPageState extends State<FundingEntryPage> with RouteAware {
  AppState? _app;
  int? _generation;
  int _revision = 0;
  RouteObserver<PageRoute<dynamic>>? _observer;
  PageRoute<dynamic>? _route;
  bool _allowed = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    final observer = AppScope.pageRoutesOf(context);
    final route = ModalRoute.of(context);
    if (_observer != observer || _route != route) {
      _observer?.unsubscribe(this);
      _observer = observer;
      _route = route is PageRoute<dynamic> ? route : null;
      if (_route != null) observer?.subscribe(this, _route!);
    }
    final generation = app.api.sessionGeneration;
    if (identical(_app, app) && _generation == generation) return;
    _app = app;
    _generation = generation;
    _revision++;
    _allowed = false;
    _error = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_app, app) && _generation == generation) {
        unawaited(_check());
      }
    });
  }

  Future<void> _check() async {
    final app = _app!;
    final generation = _generation;
    final revision = ++_revision;
    final route = ModalRoute.of(context);
    bool current() =>
        mounted &&
        identical(_app, app) &&
        app.api.sessionGeneration == generation &&
        _revision == revision &&
        route?.isCurrent != false;
    if (!current()) return;
    final request = <String, dynamic>{'operation': widget.operation};
    if (_canEnterFromFundingRead(app, widget.operation)) {
      setState(() => _allowed = true);
      unawaited(
        prepareFundingKyc(
          app,
          request,
        ).then<void>((_) {}, onError: (Object _) {}),
      );
      return;
    }
    setState(() => _error = null);
    try {
      final view = await prepareFundingKyc(app, request);
      if (!mounted || !current()) return;
      final allowed = await showFundingKycGuidance(
        context,
        view,
        request: request,
        offerContinue: true,
      );
      if (!mounted || !current()) return;
      if (allowed) {
        setState(() => _allowed = true);
        return;
      }
      setState(
        () => _error = textValue(
          asMap(view['entry'])['message'],
          app.t('please_try_again_later'),
        ),
      );
      await Navigator.maybePop(context);
    } on ApiException catch (error) {
      if (current()) setState(() => _error = error.message);
    }
  }

  @override
  void didPushNext() => _revision++;

  @override
  void didPopNext() {
    if (!_allowed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_check());
      });
    }
  }

  @override
  void dispose() {
    _observer?.unsubscribe(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_allowed) return widget.child;
    final app = AppScope.of(context);
    return PageFrame(
      title: app.t(widget.operation == 'DEPOSIT' ? 'charge' : 'withdrawal'),
      child: _error == null
          ? const LoadingView()
          : ErrorView(message: _error!, onRetry: _check),
    );
  }
}

Future<bool> showFundingKycGuidance(
  BuildContext context,
  Map<String, dynamic> view, {
  Map<String, dynamic>? request,
  bool offerContinue = false,
}) async {
  if (_entryKind(view) == _EntryKind.allowed) return true;
  final app = AppScope.of(context);
  final generation = app.api.sessionGeneration;
  final sourceRoute = ModalRoute.of(context);
  final selection = await showModalBottomSheet<({String route, String? mode})>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => _FundingKycSheet(
      app: app,
      generation: generation,
      initialView: view,
      request: request,
      offerContinue: offerContinue,
    ),
  );
  if (!context.mounted ||
      generation != app.api.sessionGeneration ||
      !identical(AppScope.of(context), app) ||
      sourceRoute?.isCurrent == false ||
      selection == null) {
    return false;
  }
  if (selection.route.isEmpty) return true;
  await openLink(
    context,
    selection.route,
    params: {if (selection.mode != null) 'applyType': selection.mode},
  );
  return false;
}

enum _EntryKind { allowed, noPermission, action, waiting }

_EntryKind _entryKind(Map<String, dynamic> view) {
  final entry = asMap(view['entry']);
  if (entry['allowed'] == true) return _EntryKind.allowed;
  if (entry['reason'] == 'NO_PERMISSION') return _EntryKind.noPermission;
  if (entry['reason'] == 'ACTION_REQUIRED' ||
      (entry['reason'] != 'IN_REVIEW' && _requirements(entry).isNotEmpty)) {
    return _EntryKind.action;
  }
  return _EntryKind.waiting;
}

List<String> _requirements(Map<String, dynamic> entry) =>
    entry['verifications'] is List
    ? (entry['verifications'] as List).whereType<String>().toList()
    : [];

bool _automaticallyReviewing(Map<String, dynamic> view) {
  bool reviewing(dynamic action, dynamic mode) =>
      (action == 'REVIEW_STARTED' || action == 'IN_REVIEW') && mode == 'AUTO';
  final bank = asMap(view['bank_card']);
  return _entryKind(view) == _EntryKind.waiting &&
      (reviewing(view['kyc_action'], view['review_mode']) ||
          reviewing(bank['action'], bank['review_mode']));
}

class _FundingKycSheet extends StatefulWidget {
  const _FundingKycSheet({
    required this.app,
    required this.generation,
    required this.initialView,
    required this.request,
    required this.offerContinue,
  });

  final AppState app;
  final int generation;
  final Map<String, dynamic> initialView;
  final Map<String, dynamic>? request;
  final bool offerContinue;

  @override
  State<_FundingKycSheet> createState() => _FundingKycSheetState();
}

class _FundingKycSheetState extends State<_FundingKycSheet>
    with WidgetsBindingObserver {
  static const _interval = Duration(seconds: 5);
  static const _reviewLimit = Duration(minutes: 2);
  late var _view = widget.initialView;
  final _reviewElapsed = Stopwatch();
  Timer? _timer;
  bool _checking = false;
  bool _timedOut = false;
  bool _resumed = true;
  bool get _current =>
      mounted && widget.app.api.sessionGeneration == widget.generation;
  bool get _active =>
      _current && _resumed && ModalRoute.of(context)?.isCurrent != false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _resumed =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_current &&
          widget.request != null &&
          _automaticallyReviewing(_view)) {
        _reviewElapsed.start();
        _schedule();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    if (_resumed) {
      _schedule();
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _schedule() {
    if (!_active ||
        _checking ||
        _timer != null ||
        widget.request == null ||
        !_automaticallyReviewing(_view)) {
      return;
    }
    if (_reviewElapsed.elapsed >= _reviewLimit) {
      if (!_timedOut) setState(() => _timedOut = true);
      return;
    }
    _timer = Timer(_interval, _refreshReview);
  }

  Future<void> _refreshReview() async {
    _timer = null;
    if (!_active) return;
    _checking = true;
    try {
      final request = widget.request!;
      final key = _fundingReadKeys[request['operation']];
      final status = await readFundingVerification(widget.app);
      final readGate = asMap(status[key]);
      if (!_active ||
          readGate['operation'] != request['operation'] ||
          readGate['entry'] is! Map ||
          _entryKind(readGate) == _EntryKind.waiting) {
        return;
      }
      final fresh = await prepareFundingKyc(widget.app, request);
      if (!mounted || !_active) return;
      if (_entryKind(fresh) == _EntryKind.allowed && !widget.offerContinue) {
        showMessage(context, widget.app.t('fundingKyc.readyToContinue'));
        Navigator.pop(context);
        return;
      }
      setState(() => _view = fresh);
    } on ApiException {
      // 状态读取失败时保留现有审核提示，等待下次刷新。
    } finally {
      _checking = false;
      if (mounted) _schedule();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _reviewElapsed.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (!_current || !identical(app, widget.app)) {
      return SafeArea(
        child: TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(app.t('cancel')),
        ),
      );
    }
    final t = app.t;
    final entry = asMap(_view['entry']);
    final kind = _entryKind(_view);
    final operation = textValue(
      _view['operation'] ?? widget.request?['operation'],
    );
    final needs = _requirements(entry);
    final chooseOne = entry['choose_one_of'] is List
        ? (entry['choose_one_of'] as List)
              .whereType<String>()
              .where(needs.contains)
              .toSet()
        : <String>{};
    final automatic = _automaticallyReviewing(_view) && widget.request != null;
    final groups = [
      (
        label: 'fundingKyc.groupRequired',
        items: needs.where((key) => !chooseOne.contains(key)),
      ),
      (
        label: 'fundingKyc.groupChooseOne',
        items: needs.where(chooseOne.contains),
      ),
    ].where((group) => group.items.isNotEmpty);
    final title = switch (kind) {
      _EntryKind.allowed => t('fundingKyc.passedTitle'),
      _EntryKind.action => t(_actionTitle(operation, needs)),
      _ => textValue(entry['message'], t('info_un_tip')),
    };
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (kind == _EntryKind.waiting) ...[
              const SizedBox(height: 8),
              Text(
                t(
                  automatic
                      ? _timedOut
                            ? 'fundingKyc.reviewLater'
                            : 'fundingKyc.autoReviewing'
                      : 'fundingKyc.manualReviewing',
                ),
              ),
            ],
            if (kind == _EntryKind.action) ...[
              const SizedBox(height: 8),
              Text(textValue(entry['message'], t('info_un_tip'))),
              for (final group in groups) ...[
                if (groups.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(t(group.label)),
                  ),
                for (final key in group.items) _actionRow(key),
              ],
            ],
            const SizedBox(height: 16),
            if (kind == _EntryKind.allowed && widget.offerContinue)
              FilledButton(
                key: const ValueKey('funding-kyc-continue'),
                onPressed: () =>
                    Navigator.pop(context, (route: '', mode: null)),
                child: Text(t('fundingKyc.continue')),
              )
            else
              TextButton(
                key: const ValueKey('funding-kyc-close'),
                onPressed: () => Navigator.pop(context),
                child: Text(t('cancel')),
              ),
          ],
        ),
      ),
    );
  }

  String _actionTitle(String operation, List<String> needs) {
    if (!_fundingReadKeys.containsKey(operation)) return 'info_un_tip';
    const payoutRequirements = {'bankcard_verify', 'ewallet_verify'};
    const waitingActions = {'REVIEW_AVAILABLE', 'REVIEW_STARTED', 'IN_REVIEW'};
    final unmet = _view['unmet_requirements'];
    final waitingForVerification =
        unmet is List &&
        unmet.whereType<String>().any((key) => !needs.contains(key));
    final payouts = needs.where(payoutRequirements.contains).length;
    final waitingForPayout =
        operation == 'WITHDRAWAL' &&
        textValue(_view['payout_type']).isEmpty &&
        payouts == 0 &&
        ['bank_card', 'e_wallet'].any((key) {
          final instrument = asMap(_view[key]);
          return instrument['required'] == true &&
              waitingActions.contains(instrument['action']);
        });
    if (waitingForVerification || waitingForPayout) {
      return 'fundingKyc.titlePending.$operation';
    }
    if (operation != 'WITHDRAWAL' || payouts == 0) {
      return 'fundingKyc.title.$operation';
    }
    if (payouts < needs.length) return 'fundingKyc.titlePending.$operation';
    return payouts == 1
        ? 'fundingKyc.titlePayoutOne'
        : 'fundingKyc.titlePayoutAny';
  }

  Widget _actionRow(String key) {
    final t = widget.app.t;
    final (label, route, action, rejection) = switch (key) {
      'document_verify' => (
        'real_name_identity',
        '/mine/authentication/transit',
        _view['kyc_action'],
        _view['rejection_reason'],
      ),
      'bankcard_verify' => (
        'fundingKyc.bankCardVerify',
        '/mine/authentication/bank',
        asMap(_view['bank_card'])['action'],
        asMap(_view['bank_card'])['rejection_reason'],
      ),
      'ewallet_verify' => (
        'fundingKyc.eWalletVerify',
        '/mine/authentication/wallet',
        asMap(_view['e_wallet'])['action'],
        asMap(_view['e_wallet'])['rejection_reason'],
      ),
      'bind_tel' => ('bind_mobile', '/mine/phone', null, null),
      'set_funds_pwd' => (
        'set_sum_password',
        widget.app.runtime.clientVariant == 'legacy'
            ? '/mine/assestpwd'
            : '/mine/fundPassword2',
        null,
        null,
      ),
      _ => (key, '', null, null),
    };
    final renew = key == 'document_verify' && _view['identity_expired'] == true;
    final resubmit = action == 'RESUBMIT_REQUIRED';
    final button = renew
        ? 'fundingKyc.renewDocument'
        : resubmit
        ? key == 'document_verify'
              ? 'fundingKyc.resubmit'
              : 'fundingKyc.goModify'
        : action == 'SUPPLEMENT_REQUIRED'
        ? 'fundingKyc.goSupplement'
        : switch (key) {
            'document_verify' => 'fundingKyc.goVerify',
            'bind_tel' => 'go_bind',
            'set_funds_pwd' => 'fundingKyc.goSet',
            _ => 'fundingKyc.goAdd',
          };
    final reason = textValue(rejection);
    final entryMessage = textValue(asMap(_view['entry'])['message']);
    final materialCodes = _view['missing_materials'];
    final materials =
        key == 'document_verify' &&
            action == 'SUPPLEMENT_REQUIRED' &&
            materialCodes is List
        ? materialCodes
              .whereType<String>()
              .where((code) => code.isNotEmpty)
              .map((code) {
                final translation = 'fundingKyc.material.$code';
                final label = t(translation);
                return label == translation ? code : label;
              })
              .join(t('fundingKyc.listSeparator'))
        : '';
    final description = switch ((renew, resubmit, materials.isNotEmpty)) {
      (true, _, _) =>
        reason.isNotEmpty && !entryMessage.contains(reason) ? reason : '',
      (_, true, _) =>
        reason.isEmpty
            ? t('fundingKyc.rejected')
            : entryMessage.contains(reason)
            ? ''
            : t('fundingKyc.rejectionReason', args: {'reason': reason}),
      (_, _, true) => t(
        'fundingKyc.supplementMaterials',
        args: {'materials': materials},
      ),
      _ => '',
    };
    final mode = key != 'document_verify'
        ? null
        : renew
        ? 'renew'
        : resubmit
        ? 're-apply'
        : null;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(t(label)),
      subtitle: description.isEmpty ? null : Text(description),
      trailing: route.isEmpty
          ? null
          : TextButton(
              key: ValueKey('funding-kyc-$key'),
              onPressed: () =>
                  Navigator.pop(context, (route: route, mode: mode)),
              child: Text(t(button)),
            ),
    );
  }
}
