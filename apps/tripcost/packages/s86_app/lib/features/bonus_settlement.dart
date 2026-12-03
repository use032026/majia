import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../widgets/s86_widgets.dart';

const bonusSettlementRoute = '/action/bonussettle';
const _activityPath = '/violet/api/bonus_activity';

bool _needsSettlement(Map<String, dynamic> brief) =>
    brief['is_participated'] == true &&
    textValue(brief['participation_status']) == '1';

class BonusSettlement {
  const BonusSettlement(
    this.id,
    this.rewarded,
    this.unlocked,
    this.detail,
    this.progress,
  );

  final Object id;
  final String rewarded, unlocked;
  final Map<String, dynamic> detail, progress;

  static Future<BonusSettlement?> read(
    AppState app, {
    required bool Function() isActive,
  }) async {
    final Map<String, dynamic> brief;
    try {
      brief = asMap(await app.api.get('$_activityPath/activity_brief'));
    } on Exception {
      throw ApiException(app.t('bonusActivity.statusCheckFailed'));
    }
    if (!isActive() || !_needsSettlement(brief)) return null;
    final id = brief['activity_id'];
    if (id == null || (int.tryParse(textValue(id)) ?? 0) <= 0) {
      throw ApiException(app.t('bonusActivity.statusCheckFailed'));
    }

    final parameters = {'activity_id': id};
    final data = await Future.wait([
      _readSettlementDisplay(app, 'detail', parameters),
      _readSettlementDisplay(app, 'progress', parameters),
    ]);
    return BonusSettlement(
      id,
      textValue(brief['rewarded_amount'], '0'),
      textValue(brief['unlocked_amount'], '0'),
      data[0],
      data[1],
    );
  }

  static Future<Map<String, dynamic>> _readSettlementDisplay(
    AppState app,
    String path,
    Map<String, dynamic> parameters,
  ) async {
    try {
      return asMap(
        await app.api.get('$_activityPath/$path', query: parameters),
      );
    } on Exception {
      // The brief is sufficient for confirmation when detail/progress is unavailable.
      return {};
    }
  }

  Future<bool> apply(AppState app, {required bool Function() isActive}) async {
    if (!isActive()) return false;
    await app.api.post('$_activityPath/settle', {'activity_id': id});
    final elapsed = Stopwatch()..start();
    for (var attempt = 0; attempt < 15 && isActive(); attempt++) {
      if (attempt > 0) await Future<void>.delayed(const Duration(seconds: 1));
      if (!isActive() || elapsed.elapsed >= const Duration(seconds: 15)) break;
      try {
        final brief = asMap(await app.api.get('$_activityPath/activity_brief'));
        if (!isActive()) return false;
        final participation = brief['is_participated'];
        final status = textValue(brief['participation_status']);
        final currentId = textValue(brief['activity_id']);
        if (participation == false ||
            participation == true &&
                (status == '0' ||
                    status == '2' ||
                    currentId.isNotEmpty && currentId != textValue(id))) {
          return true;
        }
      } on Exception {
        // Retain the pending state and read it again within the polling window.
      }
    }
    return false;
  }
}

enum _SettlementChoice { trade, confirm }

Future<bool> showBonusSettlement(
  BuildContext context,
  BonusSettlement activity, {
  required bool Function() isActive,
  String? operation,
}) async {
  final app = AppScope.of(context);
  final result = await showDialog<_SettlementChoice>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _BonusSettlementDialog(
      app: app,
      activity: activity,
      operation: operation,
    ),
  );
  if (!context.mounted || !isActive()) return false;
  if (result == _SettlementChoice.trade) {
    unawaited(openLink(context, '/market'));
  }
  return result == _SettlementChoice.confirm;
}

class _BonusSettlementDialog extends StatefulWidget {
  const _BonusSettlementDialog({
    required this.app,
    required this.activity,
    required this.operation,
  });

  final AppState app;
  final BonusSettlement activity;
  final String? operation;

  @override
  State<_BonusSettlementDialog> createState() => _BonusSettlementDialogState();
}

class _BonusSettlementDialogState extends State<_BonusSettlementDialog> {
  late bool _confirm = widget.operation == null;

  String _progressCopy() {
    final t = widget.app.t;
    final progress = widget.activity.progress;
    final detail = widget.activity.detail;
    num number(Map<String, dynamic> values, String key) =>
        num.tryParse(textValue(values[key])) ?? 0;
    final level = number(progress, 'current_tier_level');
    final unlocked = t('bonusActivity.unlocked', args: {'level': 'L$level'});
    final tier = asMaps(
      detail['tiers'],
    ).where((row) => number(row, 'level') > level).firstOrNull;
    if (detail['is_tier_designated'] != true || tier == null) return unlocked;
    final missing =
        number(tier, 'net_deposit_start') -
        number(progress, 'current_net_deposit');
    final bonus =
        number(tier, 'total_gift_amount') + number(tier, 'total_posted_amount');
    final next = t(
      'bonusActivity.rechargeUnlockTip',
      args: {
        'level': 'L${tier['level']}',
        'rechargeAmount': _formatBonusAmount(missing.clamp(0, double.infinity)),
        'bonusAmount': _formatBonusAmount(bonus),
      },
    );
    return '$unlocked，$next';
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final t = app.t;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final briefViewport = MediaQuery.sizeOf(context).height < 620;
    final iconWidth = briefViewport ? 104.0 : 118.0;
    final overhang = briefViewport ? 50.0 : 58.0;
    final titleColor = configuredColor(context, 'var(--color-text)');
    final body = TextStyle(
      fontSize: 15,
      height: 1.55,
      color: configuredColor(context, 'var(--color-text-2)'),
    );
    final secondary = TextButton.styleFrom(
      backgroundColor: dark
          ? Theme.of(context).colorScheme.surfaceContainerHighest
          : const Color(0xfff5f5f5),
      foregroundColor: dark ? body.color : const Color(0xff666666),
      shape: const StadiumBorder(),
      minimumSize: const Size(0, 42),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
    );
    final icon = S86Image(
      'assets/images/profile/withdraw/wallet_icon.png',
      width: iconWidth,
      height: iconWidth,
    );
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(vertical: overhang),
        child: SizedBox(
          width: 310,
          child: Stack(
            alignment: Alignment.topCenter,
            clipBehavior: Clip.none,
            children: [
              Material(
                color: configuredColor(context, 'var(--color-bg-card-2)'),
                borderRadius: BorderRadius.circular(18),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: briefViewport ? 342 : 374,
                  ),
                  child: IntrinsicHeight(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        briefViewport ? 60 : 66,
                        16,
                        18,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_confirm) ...[
                                    Text(
                                      t('bonusActivity.activitySettlement'),
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: titleColor,
                                        fontSize: 21,
                                        height: 1.35,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 18),
                                    Text(
                                      _settlementMessage(app, widget.activity),
                                      textAlign: TextAlign.center,
                                      style: body,
                                    ),
                                    const SizedBox(height: 14),
                                    Text(
                                      t('bonusActivity.support'),
                                      textAlign: TextAlign.center,
                                      style: body,
                                    ),
                                  ] else ...[
                                    Text.rich(
                                      TextSpan(
                                        children: [
                                          TextSpan(
                                            text:
                                                "${t(widget.operation == 'withdraw' ? 'bonusActivity.settlementPromptWithdraw' : 'bonusActivity.settlementPromptTransfer')}\n",
                                          ),
                                          TextSpan(
                                            text: t(
                                              'bonusActivity.settlementPromptActivity',
                                            ),
                                          ),
                                          TextSpan(
                                            text: t(
                                              'bonusActivity.settlementPromptEmphasis',
                                            ),
                                            style: const TextStyle(
                                              color: Color(0xffd51f2b),
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: titleColor,
                                        fontSize: 18,
                                        height: 1.4,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    Text(
                                      _progressCopy(),
                                      textAlign: TextAlign.center,
                                      style: body,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: TextButton(
                                  key: const ValueKey(
                                    'bonus-settlement-cancel',
                                  ),
                                  onPressed: () => Navigator.pop(context),
                                  style: secondary,
                                  child: Text(
                                    t('cancel'),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextButton(
                                  key: const ValueKey(
                                    'bonus-settlement-market',
                                  ),
                                  onPressed: () => Navigator.pop(
                                    context,
                                    _SettlementChoice.trade,
                                  ),
                                  style: secondary,
                                  child: Text(
                                    t('goTrade'),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          FilledButton(
                            key: ValueKey(
                              _confirm
                                  ? 'bonus-settlement-confirm'
                                  : 'bonus-settlement-next',
                            ),
                            onPressed: _confirm
                                ? () => Navigator.pop(
                                    context,
                                    _SettlementChoice.confirm,
                                  )
                                : () => setState(() => _confirm = true),
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xffff7700),
                              foregroundColor: Colors.white,
                              minimumSize: const Size(0, 44),
                              shape: const StadiumBorder(),
                              textStyle: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            child: Text(
                              t(
                                _confirm
                                    ? 'bonusActivity.confirmSettle'
                                    : 'bonusActivity.settle',
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: -overhang,
                child: IgnorePointer(child: ExcludeSemantics(child: icon)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void showBonusSettlementNotice(BuildContext context, String message) {
  final overlay = Overlay.of(context, rootOverlay: true);
  final previous = _notices[overlay];
  previous?.remove();
  previous?.dispose();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _BonusNotice(
      message: message,
      onExpire: () {
        if (_notices[overlay] != entry) return;
        _notices[overlay] = null;
        entry.remove();
        entry.dispose();
      },
    ),
  );
  _notices[overlay] = entry;
  overlay.insert(entry);
}

final _notices = Expando<OverlayEntry>();

class _BonusNotice extends StatefulWidget {
  const _BonusNotice({required this.message, required this.onExpire});

  final String message;
  final VoidCallback onExpire;

  @override
  State<_BonusNotice> createState() => _BonusNoticeState();
}

class _BonusNoticeState extends State<_BonusNotice> {
  late final Timer _duration;

  @override
  void initState() {
    super.initState();
    _duration = Timer(const Duration(seconds: 2), widget.onExpire);
  }

  @override
  void dispose() {
    _duration.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Semantics(
          liveRegion: true,
          child: Material(
            color: Colors.black.withValues(alpha: .8),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Text(
                widget.message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

String _formatBonusAmount(num amount) =>
    amount.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

String _settlementMessage(AppState app, BonusSettlement activity) {
  final rewarded = (num.tryParse(activity.rewarded) ?? 0) > 0;
  final unlocked = (num.tryParse(activity.unlocked) ?? 0) > 0;
  final detail = switch ((rewarded, unlocked)) {
    (true, true) => app.t(
      'bonusActivity.cancelTips_4',
      args: {'amount1': activity.rewarded, 'amount2': activity.unlocked},
    ),
    (true, false) => app.t(
      'bonusActivity.cancelTips_2',
      args: {'amount': activity.rewarded},
    ),
    (false, true) => app.t(
      'bonusActivity.cancelTips_1',
      args: {'amount': '\$${activity.unlocked}'},
    ),
    _ => app.t('bonusActivity.cancelTips_3'),
  };
  return '${app.t('bonusActivity.cancelTitle')}，$detail';
}

final _opening = Expando<bool>();

Future<T> _whileLoading<T>(
  BuildContext context,
  Future<T> Function() action,
) async {
  final loading = OverlayEntry(
    builder: (_) => const Stack(
      children: [
        Positioned.fill(child: ModalBarrier(color: Colors.black26)),
        Center(child: CircularProgressIndicator()),
      ],
    ),
  );
  Overlay.of(context, rootOverlay: true).insert(loading);
  try {
    return await action();
  } finally {
    loading.remove();
    loading.dispose();
  }
}

Future<void> openBonusSettlement(BuildContext context) async {
  final app = AppScope.of(context);
  if (!app.loggedIn || !app.api.isCustomer) {
    await openLink(context, '/mine/login');
    return;
  }
  if (_opening[app] == true) return;
  _opening[app] = true;
  final route = ModalRoute.of(context);
  final generation = app.api.sessionGeneration;
  final line = app.api.accessLineGeneration;
  final tab = app.tabIndex;
  bool active() =>
      context.mounted &&
      route?.isCurrent != false &&
      identical(AppScope.of(context), app) &&
      app.loggedIn &&
      app.api.isCustomer &&
      app.api.sessionGeneration == generation &&
      app.api.accessLineGeneration == line &&
      app.tabIndex == tab;
  try {
    final activity = await _whileLoading(
      context,
      () => BonusSettlement.read(app, isActive: active),
    );
    if (!context.mounted || !active()) return;
    if (activity == null) {
      showBonusSettlementNotice(
        context,
        app.t('bonusActivity.noSettleableActivity'),
      );
      return;
    }
    if (!await showBonusSettlement(context, activity, isActive: active) ||
        !context.mounted ||
        !active()) {
      return;
    }
    final settled = await _whileLoading(context, () async {
      final applied = await activity.apply(app, isActive: active);
      if (active()) await app.refreshWallet(afterWrite: applied);
      return applied;
    });
    if (settled && context.mounted && active()) {
      showBonusSettlementNotice(
        context,
        app.t('bonusActivity.settlementSuccess'),
      );
    }
  } on Exception catch (error) {
    if (context.mounted && active()) {
      showBonusSettlementNotice(
        context,
        error is ApiException
            ? error.message
            : app.t('bonusActivity.statusCheckFailed'),
      );
    }
  } finally {
    _opening[app] = null;
  }
}
