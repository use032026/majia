import 'dart:async';
import 'package:flutter/material.dart';
import '../core/app_scope.dart';
import '../widgets/s86_widgets.dart';
import 'configured_card_support.dart';
import 'home_activity_host.dart';

class ConfiguredUnlockCard extends StatelessWidget {
  // Preserve the public constructor extracted by the configured-card owner.
  // ignore: use_key_in_widget_constructors
  const ConfiguredUnlockCard({required this.data, required this.style});
  final Map<String, dynamic> data;
  final String style;
  @override
  Widget build(BuildContext context) => ConfiguredReadCard(
    allowGuest: true,
    refreshOnReturn: true,
    refreshOnForeground: true,
    read: (context) async {
      final app = AppScope.of(context);
      final generation = app.api.sessionGeneration;
      final line = app.api.accessLineGeneration;
      final locale = app.locale;
      final progress = asMap(
        await app.api.get(
          '/violet/api/user_trade_unlock_activity/tasks/progress',
        ),
      );
      if (!context.mounted ||
          !identical(AppScope.of(context), app) ||
          app.api.sessionGeneration != generation ||
          app.api.accessLineGeneration != line ||
          app.locale != locale) {
        return {};
      }
      if (textValue(progress['stage']) == '1') {
        try {
          progress['symbols'] = await app.api.get(
            '/violet/api/user_trade_unlock_activity/symbol/configs',
          );
        } catch (_) {
          // Source fetchSymbolConfigs keeps the known progress card on failure.
          progress['symbols'] = <Map<String, dynamic>>[];
        }
      }
      if (!context.mounted ||
          !identical(AppScope.of(context), app) ||
          app.api.sessionGeneration != generation ||
          app.api.accessLineGeneration != line ||
          app.locale != locale) {
        return {};
      }
      return progress;
    },
    builder: (context, progress) {
      HomeActivityHost.offerUnlockProgress(context, progress);
      return _ActivityCountdown(data: progress, style: style);
    },
  );
}

num? _sourceNumber(dynamic value) {
  final match = RegExp(
    r'^[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?',
  ).firstMatch(textValue(value).trim());
  final number = num.tryParse(match?.group(0) ?? '');
  return number?.isFinite == true ? number : null;
}

class _ActivityCountdown extends StatefulWidget {
  const _ActivityCountdown({required this.data, required this.style});
  final Map<String, dynamic> data;
  final String style;
  @override
  State<_ActivityCountdown> createState() => _ActivityCountdownState();
}

class _ActivityCountdownState extends State<_ActivityCountdown> {
  Timer? _timer;
  bool get modern => widget.style == 'unlock_2';
  int get stage => int.tryParse(textValue(widget.data['stage'])) ?? 0;
  int get _now => DateTime.now().millisecondsSinceEpoch ~/ 1000;
  num get _end =>
      _sourceNumber(widget.data[stage == 0 ? 'activity_end' : 'valid_until']) ??
      0;
  bool get _visible {
    final app = AppScope.of(context);
    if (app.loggedIn) return widget.data['is_joined'] == true;
    final activityEnd = _sourceNumber(widget.data['activity_end']) ?? 0;
    return activityEnd != 0 && activityEnd >= _now;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTimer();
  }

  @override
  void didUpdateWidget(covariant _ActivityCountdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTimer();
  }

  void _syncTimer() {
    if (!_visible || _end <= _now) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() {});
        _syncTimer();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  List<String> get _timeParts {
    final remaining = (_end - _now).floor().clamp(0, 1000000000);
    String two(int value) => value.toString().padLeft(2, '0');
    return [
      two(remaining ~/ 86400),
      two(remaining ~/ 3600 % 24),
      two(remaining ~/ 60 % 60),
      two(remaining % 60),
    ];
  }

  List<Map<String, dynamic>> get _tasks => asMaps(widget.data['tasks']);
  String get _total {
    if (stage == 1) return textValue(widget.data['unlocked_amount'], '0');
    final sum = _tasks.fold<num>(
      0,
      (sum, task) => sum + (_sourceNumber(task['unlock_amount']) ?? 0),
    );
    return sum == sum.truncateToDouble()
        ? sum.toInt().toString()
        : sum.toString();
  }

  List<Map<String, dynamic>> get _symbols {
    final raw = widget.data['symbols'];
    final entries = asMaps(raw is List ? raw : asMap(raw)['symbol_configs']);
    // JS Array.sort is stable; keep the source order when rates compare equal.
    final indexed = [for (var i = 0; i < entries.length; i++) (i, entries[i])];
    indexed.sort((a, b) {
      final left = _sourceNumber(a.$2['settlement_per_unit_amount']);
      final right = _sourceNumber(b.$2['settlement_per_unit_amount']);
      final comparison = left == null || right == null
          ? 0
          : right.compareTo(left);
      return comparison == 0 ? a.$1.compareTo(b.$1) : comparison;
    });
    return indexed.take(modern ? 4 : 3).map((entry) => entry.$2).toList();
  }

  bool _completed(Map<String, dynamic> task) => task['is_completed'] == true;
  bool _disabled(Map<String, dynamic> task) =>
      _completed(task) ||
      (!AppScope.of(context).loggedIn && task['task_type'] != 'REGISTER');
  String _buttonName(Map<String, dynamic> task) => textValue(
    task[_completed(task)
        ? 'completed_button_name'
        : 'uncompleted_button_name'],
  );
  void _taskAction(Map<String, dynamic> task) {
    if (_disabled(task)) return;
    final rawRoute = textValue(task['route']);
    final route =
        const {
          '/login': '/mine/login',
          '/mine/deposit': '/mine/wallet/diposit',
        }[rawRoute] ??
        rawRoute;
    if (route.isEmpty || route == '/web' && textValue(task['link']).isEmpty) {
      final prompt = textValue(task['task_link_jump_prompt']);
      if (prompt.isNotEmpty) showMessage(context, prompt);
      return;
    }
    openConfiguredItem(context, {
      'router': route,
      'link': task['link'],
      'params': {'permission': task['router_permission']},
    });
  }

  void _openActivity() {
    final app = AppScope.of(context);
    final link = textValue(
      asMap(app.schema['h5_config'])['trade_unlock_activity_url'],
    );
    if (link.isNotEmpty) {
      openConfiguredItem(context, {'router': '/web', 'link': link});
    }
  }

  Widget _gesture(Map<String, dynamic> task, Widget child) => Semantics(
    button: true,
    enabled: !_disabled(task),
    child: InkWell(
      key: ValueKey('unlock-task-${task['id']}'),
      // A disabled task still owns this gesture, matching source @click.stop.
      onTap: () => _taskAction(task),
      canRequestFocus: !_disabled(task),
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      child: child,
    ),
  );

  Widget _classicClock() {
    final time = _timeParts,
        dark = Theme.of(context).brightness == Brightness.dark;
    Widget box(String value, String unit) => Container(
      key: ValueKey('unlock-clock-$unit'),
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: dark ? const Color(0xff402c26) : Colors.white,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        value,
        style: TextStyle(
          fontFamily: 'packages/s86_app/SourceHanSansCN',
          fontSize: 12,
          height: 22 / 12,
          fontWeight: FontWeight.w400,
          letterSpacing: 0,
          color: dark ? const Color(0xffedf1f8) : Colors.black,
        ),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        box(time[0], 'day'),
        const SizedBox(width: 3),
        Text(
          AppScope.of(context).t('Unlock.trade_unlock_days'),
          style: TextStyle(
            fontSize: 10,
            color: dark ? const Color(0xffedf1f8) : Colors.black,
          ),
        ),
        const SizedBox(width: 3),
        box(time[1], 'hour'),
        for (final part in [(time[2], 'minute'), (time[3], 'second')]) ...[
          const SizedBox(width: 3),
          Text(
            ':',
            style: TextStyle(
              fontSize: 10,
              color: dark ? const Color(0xffedf1f8) : Colors.black,
            ),
          ),
          const SizedBox(width: 3),
          box(part.$1, part.$2),
        ],
      ],
    );
  }

  Alignment _alignment(int index) => index == 1
      ? Alignment.center
      : index == 2
      ? Alignment.centerRight
      : Alignment.centerLeft;
  CrossAxisAlignment _cross(int index) => index == 1
      ? CrossAxisAlignment.center
      : index == 2
      ? CrossAxisAlignment.end
      : CrossAxisAlignment.start;
  TextAlign _textAlign(int index) => index == 1
      ? TextAlign.center
      : index == 2
      ? TextAlign.right
      : TextAlign.left;
  Widget _classicTask(Map<String, dynamic> task, int index) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = dark ? const Color(0xffedf1f8) : Colors.black;
    return Column(
      crossAxisAlignment: _cross(index),
      children: [
        Text(
          '\$${textValue(task['unlock_amount'])}',
          key: ValueKey('unlock-amount-${task['id']}'),
          style: const TextStyle(
            fontFamily: 'packages/s86_app/SourceHanSansCN',
            fontSize: 14,
            color: Color(0xffff7d54),
            fontWeight: FontWeight.w700,
            letterSpacing: 0,
          ),
        ),
        CustomPaint(
          key: ValueKey('unlock-node-${task['id']}'),
          painter: _UnlockLine(
            classic: true,
            first: index == 0,
            last: index == 2,
          ),
          child: SizedBox(
            height: 20,
            width: double.infinity,
            child: Align(
              alignment: _alignment(index),
              child: _completed(task)
                  ? Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: dark
                            ? const Color(0xff97523d)
                            : const Color(0xffffbaa3),
                      ),
                    )
                  : Container(
                      key: ValueKey('unlock-incomplete-dot-${task['id']}'),
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: dark
                            ? const Color(0xff402c26)
                            : const Color(0xfffff7f4),
                      ),
                      child: const S86Image(
                        'assets/images/home/completed_icon.png',
                        width: 20,
                        height: 20,
                      ),
                    ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          textValue(task['task_name']),
          key: ValueKey('unlock-name-${task['id']}'),
          textAlign: _textAlign(index),
          style: TextStyle(fontSize: 14, height: 1, color: color),
        ),
        const Spacer(),
        const SizedBox(height: 8),
        Align(
          alignment: _alignment(index),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: index == 1 ? 4 : 0),
            child: _gesture(
              task,
              Container(
                key: ValueKey('unlock-pill-${task['id']}'),
                constraints: const BoxConstraints(minHeight: 20),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(33),
                  color: _disabled(task)
                      ? (dark
                            ? const Color(0xff2f3340)
                            : const Color(0xffececec))
                      : null,
                  gradient: _disabled(task) ? null : _orange,
                ),
                child: Text(
                  _buttonName(task),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1,
                    color: _disabled(task)
                        ? configuredColor(context, 'var(--color-text-3)')
                        : Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  static const _orange = LinearGradient(
    begin: Alignment.bottomRight,
    end: Alignment.topLeft,
    colors: [Color(0xffff7d54), Color(0xffffbe6a)],
  );
  Widget _classic() {
    final app = AppScope.of(context),
        dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  app.t(
                    stage == 0
                        ? 'Unlock.trade_unlock_new_user'
                        : 'Unlock.trade_unlock_status_unlocking',
                  ),
                  style: TextStyle(
                    fontSize: 12,
                    color: dark
                        ? const Color(0xff979fac)
                        : configuredColor(context, 'var(--color-text-2)'),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _classicClock(),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  '\$$_total',
                  key: const ValueKey('unlock-total'),
                  style: const TextStyle(
                    fontFamily: 'packages/s86_app/SourceHanSansCN',
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0,
                    color: Color(0xffff7d54),
                  ),
                ),
              ),
              const Icon(
                Icons.chevron_right,
                color: Color(0xffa9a9a9),
                size: 14,
              ),
            ],
          ),
          if (stage == 0) ...[
            const SizedBox(height: 7),
            if (_tasks.isNotEmpty)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < _tasks.length; i++)
                      Expanded(child: _classicTask(_tasks[i], i)),
                  ],
                ),
              ),
          ] else ...[
            const SizedBox(height: 11),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        for (final symbol in _symbols) _symbolTag(symbol),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    key: const ValueKey('unlock-details'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      gradient: _orange,
                      borderRadius: BorderRadius.circular(33),
                    ),
                    child: Text(
                      app.t('Unlock.trade_unlock_view_details'),
                      style: const TextStyle(fontSize: 12, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _symbolTag(Map<String, dynamic> symbol) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final name = modern
        ? textValue(symbol['name']).isNotEmpty
              ? textValue(symbol['name'])
              : textValue(symbol['symbol'], 'XAUUSD')
        : textValue(symbol['name']);
    return Container(
      key: ValueKey('unlock-symbol-$name'),
      padding: EdgeInsets.symmetric(horizontal: 8, vertical: modern ? 4 : 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(modern ? 2 : 4),
        color: modern
            ? const Color(0x1a2d7aff)
            : dark
            ? const Color(0xff18191a)
            : const Color(0xfff5f5f5),
      ),
      child: Text(
        name,
        style: TextStyle(
          fontSize: 12,
          height: modern ? 1 : 1.5,
          color: modern
              ? const Color(0xff60656d)
              : dark
              ? const Color(0xffedf1f8)
              : const Color(0xff666666),
        ),
      ),
    );
  }

  Widget _modernTask(Map<String, dynamic> task) {
    final complete = _completed(task),
        theme = Theme.of(context).colorScheme.primary;
    final pillColor = complete ? theme : const Color(0xffe8e8e8);
    return _gesture(
      task,
      Column(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                key: ValueKey('unlock-pill-${task['id']}'),
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                decoration: BoxDecoration(
                  color: pillColor,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _buttonName(task),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.4,
                    color: complete ? Colors.white : const Color(0xff60656d),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: -4,
                child: Center(
                  child: CustomPaint(
                    size: const Size(8, 4),
                    painter: _UnlockTriangle(pillColor),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            key: ValueKey('unlock-node-${task['id']}'),
            width: 16,
            height: 16,
            decoration: const BoxDecoration(
              color: Color(0xffececec),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: S86Image(
              'assets/images/home/activity_icon.png',
              width: complete ? 16 : 10,
              height: complete ? 16 : 10,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Text(
              '+\$${textValue(task['unlock_amount'])}',
              key: ValueKey('unlock-amount-${task['id']}'),
              style: const TextStyle(
                fontFamily: 'packages/s86_app/SourceHanSansCN',
                fontSize: 16,
                height: 1,
                color: Colors.black,
                fontWeight: FontWeight.w500,
                letterSpacing: 0,
              ),
            ),
          ),
          Text(
            textValue(task['task_name']),
            key: ValueKey('unlock-name-${task['id']}'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: Color(0xff60656d)),
          ),
        ],
      ),
    );
  }

  Widget _modernHeader(String status, List<String> time) {
    final title = AppScope.of(context).t('Unlock.trade_unlock_new_user');
    final countdown = '限时${time[0]}天${time[1]}:${time[2]}:${time[3]}';
    final accent = configuredColor(context, 'var(--color-brand-secondary)');
    const titleStyle = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w500,
      color: Colors.black,
      letterSpacing: 0,
    );
    const countdownStyle = TextStyle(
      fontSize: 10,
      height: 1,
      color: Colors.white,
      letterSpacing: 0,
    );
    const statusStyle = TextStyle(
      fontSize: 12,
      color: Color(0xff9a9da2),
      letterSpacing: 0,
    );
    final statusPadding = stage == 0 ? 6.0 : 0.0;
    final leading = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              key: const ValueKey('unlock-accent'),
              width: 2,
              height: 10,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 4),
            Flexible(child: Text(title, style: titleStyle)),
          ],
        ),
        Container(
          key: const ValueKey('unlock-limit-pill'),
          padding: const EdgeInsets.fromLTRB(7, 3, 6, 3),
          decoration: BoxDecoration(
            color: accent,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(8),
              topRight: Radius.circular(8),
              bottomRight: Radius.circular(8),
            ),
          ),
          child: Text(countdown, style: countdownStyle),
        ),
      ],
    );
    final trailing = Padding(
      padding: EdgeInsets.only(right: statusPadding),
      child: Text(
        status,
        key: const ValueKey('unlock-status'),
        style: statusStyle,
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        double width(String value, TextStyle style) {
          final painter = TextPainter(
            text: TextSpan(
              text: value,
              style: DefaultTextStyle.of(context).style.merge(style),
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1,
          )..layout();
          final measured = painter.width;
          painter.dispose();
          return measured;
        }

        // 标题、倒计时或状态翻译较长时，保留状态右对齐并换行。
        final requiredWidth =
            width(title, titleStyle) +
            width(countdown, countdownStyle) +
            width(status, statusStyle) +
            6 + // 标题竖线与空隙
            13 + // 倒计时胶囊左右留白
            16 + // 两处项目间距
            statusPadding;
        if (requiredWidth <= constraints.maxWidth) {
          return Row(
            children: [
              Expanded(child: leading),
              const SizedBox(width: 8),
              trailing,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            leading,
            const SizedBox(height: 8),
            Align(alignment: Alignment.centerRight, child: trailing),
          ],
        );
      },
    );
  }

  Widget _modern() {
    final app = AppScope.of(context), time = _timeParts;
    final completed = _tasks.where(_completed).length;
    final status = app.t(
      stage == 0
          ? 'Unlock.trade_unlock_completed_count'
          : 'Unlock.trade_unlock_status_unlocking',
      args: stage == 0 ? {'current': completed, 'total': _tasks.length} : null,
    );
    return Padding(
      padding: stage == 0
          ? const EdgeInsets.fromLTRB(16, 10, 12, 8)
          : const EdgeInsets.fromLTRB(12, 12, 12, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _modernHeader(status, time),
          const SizedBox(height: 8),
          if (stage == 0) ...[
            const SizedBox(height: 15),
            if (_tasks.isNotEmpty)
              CustomPaint(
                key: const ValueKey('unlock-modern-timeline'),
                painter: _UnlockLine(
                  classic: false,
                  progress: completed > 1 ? .5 : 0,
                  color: Theme.of(context).colorScheme.primary,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (var i = 0; i < _tasks.length; i++) ...[
                      if (i > 0) const SizedBox(width: 4),
                      Flexible(child: _modernTask(_tasks[i])),
                    ],
                  ],
                ),
              ),
          ] else ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    '\$$_total',
                    key: const ValueKey('unlock-total'),
                    style: const TextStyle(
                      fontFamily: 'packages/s86_app/SourceHanSansCN',
                      fontSize: 30,
                      fontWeight: FontWeight.w700,
                      color: Colors.black,
                      letterSpacing: 0,
                    ),
                  ),
                ),
                const Icon(
                  Icons.chevron_right,
                  size: 16,
                  color: Color(0xff9a9da2),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [for (final symbol in _symbols) _symbolTag(symbol)],
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    final app = AppScope.of(context);
    final link = textValue(
      asMap(app.schema['h5_config'])['trade_unlock_activity_url'],
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(modern ? 10 : 12),
      child: Container(
        key: ValueKey('${widget.style}-stage-$stage'),
        decoration: BoxDecoration(
          gradient: modern
              ? const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.white, Color(0xffedf3ff)],
                )
              : null,
          image: modern
              ? null
              : DecorationImage(
                  image: AssetImage(
                    'packages/s86_app/assets/images/home/${stage == 1 ? 'activity_bg_02' : 'activity_bg'}${Theme.of(context).brightness == Brightness.dark ? '_dark' : ''}.png',
                  ),
                  fit: BoxFit.fill,
                ),
        ),
        child: InkWell(
          onTap: link.isEmpty ? null : _openActivity,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          child: modern ? _modern() : _classic(),
        ),
      ),
    );
  }
}

class _UnlockTriangle extends CustomPainter {
  const _UnlockTriangle(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    Path()
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close(),
    Paint()..color = color,
  );
  @override
  bool shouldRepaint(covariant _UnlockTriangle old) => old.color != color;
}

class _UnlockLine extends CustomPainter {
  const _UnlockLine({
    required this.classic,
    this.first = false,
    this.last = false,
    this.progress = 0,
    this.color = const Color(0xff2d7aff),
  });
  final bool classic, first, last;
  final double progress;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    if (classic) {
      final paint = Paint()
        ..color = const Color(0x80ff7d54)
        ..strokeWidth = 1;
      for (double x = first ? 4 : 0; x < size.width - (last ? 4 : 0); x += 7) {
        canvas.drawLine(
          Offset(x, 10),
          Offset((x + 4).clamp(0, size.width - (last ? 4 : 0)), 10),
          paint,
        );
      }
    } else {
      final width = (size.width - 45).clamp(0.0, double.infinity),
          left = (size.width - width) / 2;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, 32.5, width, 3),
        const Radius.circular(4),
      );
      canvas.drawRRect(rect, Paint()..color = const Color(0xffececec));
      if (progress > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(left, 32.5, width * progress, 3),
            const Radius.circular(4),
          ),
          Paint()..color = color,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _UnlockLine old) =>
      old.classic != classic ||
      old.first != first ||
      old.last != last ||
      old.progress != progress ||
      old.color != color;
}
