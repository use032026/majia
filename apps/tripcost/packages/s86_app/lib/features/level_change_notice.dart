import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../widgets/s86_widgets.dart';

final _levelReads =
    Expando<({int generation, Future<Map<String, dynamic>> result})>();

Future<Map<String, dynamic>> readVipLevel(AppState app) async {
  final generation = app.api.sessionGeneration;
  final current = _levelReads[app];
  if (current?.generation == generation) return current!.result;
  final pending = (
    generation: generation,
    result: app.api.get('/violet/api/user/level').then(asMap),
  );
  _levelReads[app] = pending;
  try {
    return await pending.result;
  } finally {
    if (identical(_levelReads[app], pending)) _levelReads[app] = null;
  }
}

class LevelChangeNotice extends StatefulWidget {
  const LevelChangeNotice({
    super.key,
    required this.child,
    this.enabled = true,
  });

  final Widget child;
  final bool enabled;

  @override
  State<LevelChangeNotice> createState() => _LevelChangeNoticeState();
}

class _LevelChangeNoticeState extends State<LevelChangeNotice> {
  AppState? _app;
  int? _generation;
  int _revision = 0;
  bool _visible = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _observe();
  }

  @override
  void didUpdateWidget(LevelChangeNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled) _observe();
  }

  void _observe() {
    final app = AppScope.of(context);
    final generation = app.api.sessionGeneration;
    final visible =
        widget.enabled && (ModalRoute.of(context)?.isCurrent ?? true);
    if (identical(_app, app) &&
        _generation == generation &&
        _visible == visible) {
      return;
    }
    _app = app;
    _generation = generation;
    _visible = visible;
    final revision = ++_revision;
    if (visible && app.loggedIn && app.api.isCustomer) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && revision == _revision) unawaited(_check(app, revision));
      });
    }
  }

  Future<void> _check(AppState app, int revision) async {
    final owner = app.api.sessionGeneration;
    final user = app.api.userId;
    final day = DateTime.now().toUtc().toIso8601String().split('T').first;
    final key =
        's86.level_change.${app.runtime.apiBaseUrl}.${app.runtime.packageName}.$user';
    bool current() =>
        mounted &&
        _visible &&
        revision == _revision &&
        app.loggedIn &&
        app.api.sessionGeneration == owner &&
        app.api.userId == user;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!current() || prefs.getString(key) == day) return;
      final level = await readVipLevel(app);
      if (!current() ||
          (num.tryParse(textValue(level['pending_change_level_id'])) ?? 0) <=
              0) {
        return;
      }
      var positions = 0;
      try {
        final facts = asMap(
          await app.api.get(
            '/violet/api/user/check/wallet_and_account_balance',
          ),
        );
        positions = int.tryParse(textValue(facts['position_count'])) ?? 0;
      } on Exception {
        // 持仓数读取失败时仍保留后端给出的等级变更提醒。
      }
      if (!mounted || !current() || prefs.getString(key) == day) return;
      unawaited(prefs.setString(key, day).then<void>((_) {}, onError: (_) {}));
      await showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (context) => _NoticeContents(
          app: app,
          owner: owner,
          level: level,
          positions: positions,
        ),
      );
    } on Exception {
      // 提醒数据不可用时继续显示当前页面。
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _NoticeContents extends StatelessWidget {
  const _NoticeContents({
    required this.app,
    required this.owner,
    required this.level,
    required this.positions,
  });

  final AppState app;
  final int owner;
  final Map<String, dynamic> level;
  final int positions;

  @override
  Widget build(BuildContext context) {
    final t = app.t;
    if (!identical(AppScope.of(context), app) ||
        app.api.sessionGeneration != owner) {
      return SafeArea(
        child: TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('cancel')),
        ),
      );
    }
    final upgrade = level['pending_change_level_direction'] != 'DOWN';
    final current = asMap(level['current_level']);
    final currentName = textValue(current['name']);
    final nextName = textValue(asMap(level['pending_level'])['name']);
    final reasonTypes = asMaps(
      level['change_level_reason'],
    ).map((r) => textValue(r['action']));
    final reasonKeys = {
      'DEPOSIT': 'deposit',
      'NET_DEPOSIT': 'level_net_deposit',
      'REGISTER_COUNT': 'invite_count',
      'NUMBER_OF_CLOSURES': 'level_closing_positions',
    };
    final durationKey = const {
      'WEEK': 'last_7_days',
      'MONTH': 'last_30_days',
      'QUARTER': 'last_90_days',
      'HALF': 'last_180_days',
      'YEAR': 'last_365_days',
      'AS_OF_YESTERDAY': 'as_of_now',
      'DAY': 'last_1_days',
    }[current['duration']];
    final reasons = reasonTypes
        .map((action) => reasonKeys[action])
        .whereType<String>()
        .map((key) => t(key))
        .join(t('fundingKyc.listSeparator'));
    final title = upgrade
        ? '${t('user_upgrade_up_1')} $nextName'
        : t('user_upgrade_down_1');
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            if (upgrade)
              for (final suffix in ['2', '2_a', '2_b', '2_c'])
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(t('user_upgrade_up_$suffix')),
                )
            else ...[
              Text('${t('user_upgrade_down_2')} $currentName → $nextName'),
              const SizedBox(height: 12),
              Text(t('user_upgrade_down_3')),
              if (reasonTypes.contains('MANUAL_ADJUSTMENT'))
                Text(t('manual_adjust'))
              else if (reasons.isNotEmpty)
                Text(
                  [
                    if (durationKey != null) t(durationKey),
                    t('account_2'),
                    reasons,
                    t('not_reached'),
                    currentName,
                    t('level_standard'),
                  ].join(' '),
                ),
            ],
            if (positions > 0) ...[
              const SizedBox(height: 12),
              Text(
                t(
                  'user_upgrade_current_position_h5',
                ).replaceAll(r'[$num]', '$positions'),
              ),
            ],
            const SizedBox(height: 12),
            Text(t(upgrade ? 'user_upgrade_up_3' : 'user_upgrade_down_4')),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('i_know')),
            ),
          ],
        ),
      ),
    );
  }
}
