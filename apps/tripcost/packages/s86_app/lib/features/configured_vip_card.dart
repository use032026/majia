import 'package:flutter/material.dart';
import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../widgets/s86_widgets.dart';
import 'configured_card_support.dart';
import 'level_change_notice.dart';

({List<Map<String, dynamic>> groups, String between}) _requirements(
  Map<String, dynamic> level,
) {
  final upgrade = asMap(level['upgrade_requirement']);
  final groups = <Map<String, dynamic>>[];
  var between = 'OR';
  void add(dynamic values, String logic) {
    final items = asMaps(values)
        .where((item) => ['FUNDS', 'ORDER', 'INVITE'].contains(item['event']))
        .toList();
    if (items.isNotEmpty) groups.add({'logic': logic, 'items': items});
  }

  if (upgrade.isEmpty) {
    add(level['requirements'], 'AND');
    add(level['requirements_or'], 'OR');
  } else {
    final logic = upgrade['logic'] == 'OR' ? 'OR' : 'AND';
    add(upgrade['requirements'], logic);
    final sub = asMaps(upgrade['sub_requirements']).firstOrNull;
    if (sub != null) {
      between = logic;
      add(sub['requirements'], sub['logic'] == 'OR' ? 'OR' : 'AND');
    }
    groups.sort(
      (a, b) => a['logic'] == b['logic']
          ? 0
          : a['logic'] == 'AND'
          ? -1
          : 1,
    );
  }
  return (groups: groups, between: between);
}

num? _number(dynamic value) {
  final number = num.tryParse(textValue(value));
  return number != null && number.isFinite ? number : null;
}

String _plain(dynamic value, {bool rounded = false}) {
  final number = _number(value);
  if (number == null) return '--';
  return rounded || number == number.roundToDouble()
      ? number.round().toString()
      : value.toString();
}

String _grouped(dynamic value) {
  final raw = _plain(value);
  final parts = raw.split('.');
  parts[0] = parts[0].replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
    (m) => '${m[1]},',
  );
  return parts.join('.');
}

Widget _track(
  double value, {
  double height = 3,
  required Color background,
  Color? color,
  List<Color>? gradient,
  List<double>? stops,
}) => ClipRRect(
  borderRadius: BorderRadius.circular(999),
  child: SizedBox(
    width: double.infinity,
    height: height,
    child: Stack(
      children: [
        Positioned.fill(child: ColoredBox(color: background)),
        FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: value.clamp(0, 1),
          heightFactor: 1,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(999),
              gradient: gradient == null
                  ? null
                  : LinearGradient(colors: gradient, stops: stops),
            ),
          ),
        ),
      ],
    ),
  ),
);

class ConfiguredVipCard extends StatelessWidget {
  const ConfiguredVipCard({super.key, required this.data, required this.style});
  final Map<String, dynamic> data;
  final String style;
  @override
  Widget build(BuildContext context) => ConfiguredReadCard(
    read: (context) => readVipLevel(AppScope.of(context)),
    builder: (context, level) {
      final app = AppScope.of(context), t = app.t;
      final current = asMap(level['current_level']),
          pending = asMap(level['pending_level']),
          fallback = asMap(level['next_level']);
      // VipAdapter falls back independently: a partial pending record must not
      // erase a usable name or VIP label from the next-level record.
      final next = <String, dynamic>{
        for (final key in ['name', 'vip_level'])
          key: textValue(pending[key]).isNotEmpty
              ? pending[key]
              : fallback[key],
      };
      final currentName = app.loggedIn ? textValue(current['name']) : 'VIP1';
      final currentLabel = textValue(current['vip_level']);
      final levelLabel = currentLabel.isNotEmpty ? currentLabel : currentName;
      final displayLevel = app.loggedIn && levelLabel.isNotEmpty
          ? levelLabel
          : 'VIP1';
      final nextLabel = textValue(next['vip_level']),
          nextName = textValue(next['name']);
      int? rank(String label) =>
          int.tryParse(RegExp(r'\d+').firstMatch(label)?.group(0) ?? '');
      final currentRank = rank(levelLabel);
      final nextRank = rank(nextLabel.isNotEmpty ? nextLabel : nextName);
      final retention =
          currentRank != null && nextRank != null && nextRank < currentRank;
      final showNext = nextLabel.isNotEmpty && !retention;
      final rawProgress = level['progress'];
      final progress =
          app.loggedIn && rawProgress is num && rawProgress.isFinite
          ? (rawProgress.clamp(0, 1) * 100).floor()
          : 0;
      final brief = retention
          ? t('vip_retain_level', args: {'VIP': levelLabel})
          : nextName.isNotEmpty
          ? t('vip_next_level', args: {'VIP': nextName})
          : t('vip_looking_forward');
      final theme = Theme.of(context),
          dark = theme.brightness == Brightness.dark;
      final secondary = configuredColor(context, 'var(--color-text-2)'),
          muted = configuredColor(context, 'var(--color-text-3)');
      Widget line(
        String text, {
        double size = 12,
        Color color = Colors.white,
        FontWeight weight = FontWeight.w400,
        double? height,
      }) => Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: size,
          color: color,
          fontWeight: weight,
          height: height,
        ),
      );
      void openCenter() => openLink(
        context,
        '/webview',
        params: {'url': configuredWebUrl(context, '/level/#/')},
      );
      void upgrade() {
        if (app.loggedIn) {
          openCenter();
        } else {
          openLink(context, '/mine/login');
        }
      }

      Widget button({bool benefits = false}) {
        final colors = switch (style) {
          'vip_3' => [const Color(0xfffff7f0), const Color(0xffffba8a)],
          'vip_4' => [const Color(0xffff9a3c), const Color(0xffff7a1a)],
          _ => [const Color(0xff475569), const Color(0xff2d7aff)],
        };
        final textOnly = style == 'vip_2';
        return InkWell(
          key: ValueKey('$style-upgrade'),
          onTap: upgrade,
          child: Container(
            height: benefits
                ? 25
                : style == 'vip_3'
                ? 20
                : textOnly
                ? 24
                : style == 'vip_4'
                ? 24
                : 22,
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(
              horizontal: benefits || textOnly
                  ? 0
                  : style == 'vip_3'
                  ? 19
                  : style == 'vip_4'
                  ? 10
                  : 8,
            ),
            decoration: textOnly
                ? null
                : BoxDecoration(
                    color: benefits
                        ? theme.colorScheme.primary.withValues(alpha: .1)
                        : null,
                    gradient: benefits ? null : LinearGradient(colors: colors),
                    borderRadius: BorderRadius.circular(16),
                  ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (style == 'vip_4') ...[
                  const S86Image(
                    'assets/images/profile/vip4_right.svg',
                    width: 11,
                    height: 11,
                  ),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: line(
                    '${t(benefits ? 'Vip_5.view_benefits' : 'vip_go_upgrade')}${benefits
                        ? ' ›'
                        : textOnly
                        ? '＞'
                        : ''}',
                    size: benefits || textOnly
                        ? 12
                        : style == 'vip_3'
                        ? 10
                        : style == 'vip_4'
                        ? 11
                        : 12,
                    weight: style == 'vip_4'
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: benefits
                        ? theme.colorScheme.primary
                        : style == 'vip_3'
                        ? const Color(0xff111430)
                        : Colors.white,
                  ),
                ),
              ],
            ),
          ),
        );
      }

      void details() {
        final generation = app.api.sessionGeneration;
        showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          backgroundColor: configuredColor(context, 'var(--color-bg)'),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
          ),
          builder: (sheet) => _LevelSheet(
            level: level,
            owner: app,
            generation: generation,
            onUpgrade: () {
              Navigator.pop(sheet);
              if (context.mounted &&
                  identical(AppScope.of(context), app) &&
                  app.api.sessionGeneration == generation) {
                openCenter();
              }
            },
          ),
        );
      }

      Widget content;
      if (style == 'vip_5') {
        final title = '$displayLevel${showNext ? ' → $nextLabel' : ''}';
        content = SizedBox(
          height: 72,
          child: Stack(
            children: [
              const Positioned(
                left: 12,
                top: 6,
                width: 60,
                height: 60,
                child: S86Image('assets/images/profile/vip_icon_1.png'),
              ),
              Positioned(
                left: 84,
                right: 132,
                top: 8,
                child: ShaderMask(
                  blendMode: BlendMode.srcIn,
                  shaderCallback: (rect) => const LinearGradient(
                    colors: [Color(0xff1984ff), Color(0xff95bcff)],
                  ).createShader(rect),
                  child: line(
                    title,
                    size: 14,
                    weight: FontWeight.w500,
                    height: 22 / 14,
                  ),
                ),
              ),
              Positioned(
                left: 84,
                right: 135,
                top: 35,
                child: _track(
                  progress / 100,
                  height: 6,
                  background: const Color(0xffd6e6ff),
                  color: theme.colorScheme.primary,
                ),
              ),
              Positioned(
                right: 99,
                top: 29,
                width: 32,
                child: line(
                  '$progress%',
                  size: 11,
                  color: muted,
                  height: 16 / 11,
                ),
              ),
              Positioned(
                left: 84,
                right: 10,
                top: 49,
                child: line(
                  t('Vip_5.upgrade_brief'),
                  size: 11,
                  color: muted,
                  height: 14 / 11,
                ),
              ),
              Positioned(
                right: 10,
                top: 23.5,
                width: 70,
                child: button(benefits: true),
              ),
            ],
          ),
        );
      } else if (style == 'vip_4') {
        final first =
            asMaps(
              asMap(level['upgrade_requirement'])['requirements'],
            ).firstOrNull ??
            {};
        final cur = _number(first['current']),
            target = _number(first['target']);
        final ratio = cur != null && target != null && target > 0
            ? (cur / target).clamp(0.0, 1.0).toDouble()
            : progress / 100;
        content = Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              const S86Image(
                'assets/images/profile/vip4_icon.svg',
                width: 56,
                height: 56,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    line(
                      displayLevel,
                      size: 14,
                      color: const Color(0xffff8c42),
                      weight: FontWeight.w600,
                      height: 1,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _track(
                            ratio,
                            height: 6,
                            background: dark
                                ? const Color(0xffffeef0).withValues(alpha: .15)
                                : const Color(0xffffeef0),
                            gradient: const [
                              Color(0xffff9ec5),
                              Color(0xffff8c42),
                            ],
                          ),
                        ),
                        if (cur != null && target != null) ...[
                          const SizedBox(width: 8),
                          Flexible(
                            child: line(
                              '${_grouped(cur)} / ${_grouped(target)}',
                              size: 10,
                              color: muted,
                              height: 1,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    line(brief, size: 10, color: muted),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              button(),
            ],
          ),
        );
      } else if (style == 'vip_3') {
        content = Padding(
          padding: const EdgeInsets.fromLTRB(12, 44, 25, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (showNext)
                _NextLevelBrief(
                  message: t('Vip_3.next_level', args: {'vip': nextName}),
                  level: nextName,
                ),
              const SizedBox(height: 5),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Flexible(
                          child: line(
                            levelLabel,
                            color: const Color(0xffffdec0),
                            weight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Padding(
                          padding: const EdgeInsets.only(top: 11),
                          child: SizedBox(
                            width: 100,
                            child: _track(
                              progress / 100,
                              height: 2,
                              background: Colors.white.withValues(alpha: .5),
                              gradient: const [
                                Color(0xffefd7a7),
                                Color(0xffbc7200),
                              ],
                            ),
                          ),
                        ),
                        if (showNext) ...[
                          const SizedBox(width: 4),
                          Flexible(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: line(
                                nextLabel,
                                size: 10,
                                color: const Color(0xffabafb7),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 7),
                    child: button(),
                  ),
                ],
              ),
            ],
          ),
        );
      } else if (style == 'vip_2') {
        content = Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const S86Image(
                    'assets/images/profile/vip_icon.png',
                    width: 24,
                    height: 24,
                  ),
                  const SizedBox(width: 3),
                  const S86Image(
                    'assets/images/profile/vip_text.svg',
                    width: 33,
                    height: 12,
                  ),
                  const SizedBox(width: 3),
                  Expanded(
                    child: line(
                      currentName.isEmpty
                          ? ''
                          : currentName.substring(currentName.length - 1),
                      size: 18,
                      color: const Color(0xffc5a87b),
                      weight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 10),
                  button(),
                ],
              ),
              const SizedBox(height: 7),
              line(brief, color: secondary),
              _track(
                progress / 100,
                background: Colors.white,
                gradient: const [
                  Color(0xffffcc66),
                  Color(0xffffb43a),
                  Color(0xffff8a2a),
                ],
                stops: const [0, .45, 1],
              ),
              Row(
                children: [
                  Expanded(child: line(levelLabel, size: 10, color: secondary)),
                  if (showNext) line(nextLabel, size: 10, color: secondary),
                ],
              ),
            ],
          ),
        );
      } else {
        content = Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Row(
                children: [
                  const S86Image(
                    'assets/images/profile/vip_fill.svg',
                    width: 18,
                    height: 18,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: line(currentName, size: 14, weight: FontWeight.w700),
                  ),
                  button(),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: SizedBox(
                  height: 2,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      _track(
                        progress / 100,
                        background: (dark ? Colors.white : Colors.black)
                            .withValues(alpha: .1),
                        color: Colors.white,
                      ),
                      Positioned.fill(
                        child: OverflowBox(
                          minHeight: 16,
                          maxHeight: 16,
                          child: Align(
                            alignment: Alignment(progress / 50 - 1, 0),
                            child: Container(
                              constraints: const BoxConstraints(minWidth: 24),
                              padding: const EdgeInsets.all(1),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(2),
                              ),
                              child: line(
                                '$progress%',
                                size: 10,
                                height: 14 / 10,
                                color: const Color(0xff60656d),
                                weight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  line(currentLabel),
                  const SizedBox(width: 8),
                  Expanded(child: Center(child: line(brief))),
                  const SizedBox(width: 8),
                  if (showNext) line(nextLabel),
                ],
              ),
            ],
          ),
        );
      }
      final modern = style == 'vip_4' || style == 'vip_5';
      return DecoratedBox(
        decoration: BoxDecoration(
          color: modern
              ? configuredColor(
                  context,
                  style == 'vip_5' && dark
                      ? 'var(--color-bg-card)'
                      : 'var(--color-bg-card-2)',
                )
              : Colors.transparent,
          image: modern
              ? null
              : DecorationImage(
                  image: AssetImage(
                    'packages/s86_app/assets/images/profile/${style == 'vip_2'
                        ? 'vip_2_bg'
                        : style == 'vip_3'
                        ? 'vip_3_bg'
                        : 'vip_bg'}.png',
                  ),
                  fit: style == 'vip_' || style == 'vip'
                      ? BoxFit.fitWidth
                      : BoxFit.fill,
                  alignment: Alignment.topCenter,
                ),
          borderRadius: BorderRadius.circular(modern ? 14 : 8),
          border: style == 'vip_5'
              ? Border.all(color: theme.dividerColor, width: .5)
              : null,
          boxShadow: style == 'vip_4'
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: .06),
                    offset: const Offset(0, 2),
                    blurRadius: 12,
                  ),
                ]
              : null,
        ),
        child: InkWell(
          key: ValueKey('$style-level-details'),
          onTap: details,
          child: content,
        ),
      );
    },
  );
}

class _NextLevelBrief extends StatelessWidget {
  const _NextLevelBrief({required this.message, required this.level});
  final String message, level;
  @override
  Widget build(BuildContext context) {
    final index = level.isEmpty ? -1 : message.indexOf(level);
    return Text.rich(
      TextSpan(
        children: index < 0
            ? [TextSpan(text: message)]
            : [
                TextSpan(text: message.substring(0, index)),
                TextSpan(
                  text: level,
                  style: const TextStyle(color: Color(0xffffdec0)),
                ),
                TextSpan(text: message.substring(index + level.length)),
              ],
      ),
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: Colors.white,
        height: 19 / 12,
      ),
    );
  }
}

class _LevelSheet extends StatelessWidget {
  const _LevelSheet({
    required this.level,
    required this.owner,
    required this.generation,
    required this.onUpgrade,
  });
  final Map<String, dynamic> level;
  final AppState owner;
  final int generation;
  final VoidCallback onUpgrade;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), t = app.t;
    final current =
        identical(app, owner) && app.api.sessionGeneration == generation;
    final groups = _requirements(level),
        upgrade = asMap(level['upgrade_requirement']);
    final condition = upgrade.isEmpty
        ? asMaps(level['requirements_or']).isNotEmpty
              ? 'condition_any_one'
              : 'condition_all_three'
        : upgrade['logic'] == 'OR'
        ? 'condition_any_one'
        : 'upgrade_confidition_3';
    final secondary = configuredColor(context, 'var(--color-text-2)'),
        muted = configuredColor(context, 'var(--color-text-3)');
    Widget separator(String logic, {bool between = false}) => Center(
      child: Container(
        width: between ? 40 : 32,
        height: between ? 40 : 32,
        margin: EdgeInsets.only(
          top: !between && logic == 'OR' ? 10 : 0,
          bottom: 10,
        ),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: configuredColor(
            context,
            between ? 'var(--color-bg-card)' : 'var(--color-bg)',
          ),
          border: between
              ? Border.all(
                  color: configuredColor(context, 'var(--color-bg)'),
                  width: 4,
                )
              : null,
        ),
        child: Text(
          logic == 'AND' ? '+' : t('or'),
          style: TextStyle(
            fontSize: logic == 'AND' ? 20 : 14,
            fontWeight: logic == 'AND' ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
    Widget groupJoin(String logic, int previousItems) {
      if (logic == 'AND' && previousItems > 1) return separator('AND');
      return SizedBox(
        width: double.infinity,
        height: 0,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              top: -32,
              left: 0,
              right: 0,
              child: separator(logic, between: true),
            ),
          ],
        ),
      );
    }

    Widget item(Map<String, dynamic> row) {
      final event = row['event'], rawProgress = _number(row['progress']) ?? 0;
      final label = t(
        event == 'FUNDS'
            ? 'level_net_deposit'
            : event == 'ORDER'
            ? 'trading_volume'
            : 'level_registrations',
      );
      final cur = row['current_str'] ?? row['current'], target = row['target'];
      final round = event == 'INVITE';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '$label：${_plain(cur, rounded: round)}/${_plain(target, rounded: round)}（${(rawProgress * 100).toStringAsFixed(2)}%）',
            style: const TextStyle(fontSize: 14),
          ),
          const SizedBox(height: 12),
          _track(
            rawProgress.toDouble(),
            height: 4,
            background: const Color.fromRGBO(77, 203, 115, .15),
            color: const Color(0xff475569),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                event == 'FUNDS' ? r'$0' : '0',
                style: TextStyle(fontSize: 12, color: muted),
              ),
              Text(
                '${_plain(target, rounded: round)}${event == 'ORDER' ? t('hand') : ''}',
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ],
          ),
        ],
      );
    }

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight:
              MediaQuery.sizeOf(context).height -
              MediaQuery.paddingOf(context).top -
              24,
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                alignment: Alignment.center,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          t('upgrade_progress'),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 2),
                        if (current)
                          Text(
                            '(${((_number(level['progress']) ?? 0) * 100).toStringAsFixed(2)}%)',
                            key: const ValueKey('vip-total-progress'),
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w500,
                              color: Color(0xff2d7aff),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    child: InkWell(
                      key: const ValueKey('vip-sheet-close'),
                      onTap: () => Navigator.pop(context),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(Icons.close, size: 16, color: secondary),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (!current)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('登录身份已变化，请重新打开等级详情。'),
                )
              else ...[
                Text(
                  '${t('upgrade_confidition')}：${t(condition)}',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: secondary),
                ),
                const SizedBox(height: 10),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (var i = 0; i < groups.groups.length; i++) ...[
                          Container(
                            key: ValueKey('vip-requirement-group-$i'),
                            margin: const EdgeInsets.only(bottom: 24),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 15,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: configuredColor(
                                context,
                                'var(--color-bg-card)',
                              ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              children: [
                                for (
                                  var j = 0;
                                  j < asMaps(groups.groups[i]['items']).length;
                                  j++
                                ) ...[
                                  item(asMaps(groups.groups[i]['items'])[j]),
                                  if (j <
                                      asMaps(groups.groups[i]['items']).length -
                                          1)
                                    separator(
                                      textValue(groups.groups[i]['logic']),
                                    ),
                                ],
                              ],
                            ),
                          ),
                          if (i < groups.groups.length - 1)
                            groupJoin(
                              groups.between,
                              asMaps(groups.groups[i]['items']).length,
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (current)
                      SizedBox(
                        height: 44,
                        child: FilledButton(
                          key: const ValueKey('vip-member-center'),
                          style: FilledButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(15),
                            ),
                            textStyle: const TextStyle(
                              fontFamily: 'packages/s86_app/SourceHanSansCN',
                              fontSize: 16,
                            ),
                          ),
                          onPressed: onUpgrade,
                          child: Text(t('enter_member_center')),
                        ),
                      ),
                    const SizedBox(height: 10),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      style: TextButton.styleFrom(
                        foregroundColor: Theme.of(
                          context,
                        ).colorScheme.onSurface,
                        padding: EdgeInsets.zero,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        textStyle: const TextStyle(
                          fontFamily: 'packages/s86_app/SourceHanSansCN',
                          fontSize: 16,
                          height: 24 / 16,
                        ),
                      ),
                      child: Text(t('got_it'), textAlign: TextAlign.center),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
