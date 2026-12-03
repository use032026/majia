part of 'trade_pages.dart';

const double _positionV3HistoryFilterHeight = 44;

extension _PositionV3Account on _PositionsPageState {
  Widget _positionV3AccountOverview(
    Map<String, dynamic> account, {
    required VoidCallback onToggleVisibility,
    required VoidCallback onToggleExpanded,
  }) {
    final app = AppScope.of(context);
    final colors = _positionV3Colors(context);
    final numberFormat = NumberFormat.decimalPatternDigits(
      locale: app.locale,
      decimalDigits: 2,
    );
    double? number(Object? raw) {
      final value = marketNumber(
        textValue(
          raw,
        ).trim().replaceAll(',', '').replaceFirst(RegExp(r'%$'), ''),
      );
      return value != null && value.isFinite ? value : null;
    }

    String amount(Object? raw, {bool percent = false}) {
      if (!_visible) return '••••••';
      final value = number(raw);
      return value == null
          ? '--'
          : '${numberFormat.format(value)}${percent ? '%' : ''}';
    }

    final metricsStatusKey = switch (_realtime?.accountMetricsStatus) {
      Gts2AccountMetricsStatus.incomplete => 'gts2_metrics_incomplete',
      Gts2AccountMetricsStatus.unavailable ||
      Gts2AccountMetricsStatus.stale => 'gts2_metrics_unavailable',
      _ => null,
    };
    final equity = number(account['equity'] ?? account['net_value']);
    final usedMargin = number(account['margin_used'] ?? account['margin']);
    final marginLevel =
        number(account['margin_level']) ??
        (equity != null && usedMargin != null && usedMargin > 0
            ? equity / usedMargin * 100
            : null);
    final profit = number(
      account['float_profit'] ??
          account['profit'] ??
          account['floating_profit'],
    );
    final profitText = !_visible
        ? '••••'
        : profit == null
        ? '--'
        : '${profit > 0 ? '+' : ''}${numberFormat.format(profit)}';
    final labelStyle = TextStyle(
      fontSize: 12,
      height: 1.5,
      color: colors.muted,
    );
    Widget amountText(
      String value, {
      required double size,
      required FontWeight weight,
      Color? color,
      bool trailing = false,
    }) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: trailing
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: Text(
        value,
        maxLines: 1,
        style: TextStyle(
          height: size >= 18 ? 4 / 3 : 10 / 7,
          fontSize: size,
          fontWeight: weight,
          color: color ?? colors.text,
        ),
      ),
    );

    Widget detail(
      String label,
      Object? value, {
      bool isMarginLevel = false,
    }) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: Text(
                  app.t(label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: labelStyle,
                ),
              ),
              if (isMarginLevel)
                Tooltip(
                  message: app.t('margin_level'),
                  child: InkWell(
                    key: const ValueKey('position-v3-margin-info'),
                    onTap: _positionV3ShowMarginInfo,
                    borderRadius: BorderRadius.circular(10),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: S86Image(
                        'assets/images/positionmanager2/account_margin_level_info.svg',
                        width: 10,
                        height: 10,
                        color: colors.muted,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          amountText(
            amount(value, percent: isMarginLevel),
            size: 14,
            weight: FontWeight.w600,
          ),
        ],
      ),
    );

    return Padding(
      key: const ValueKey('position-v3-account-overview'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        children: [
          if (metricsStatusKey != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Semantics(
                liveRegion: true,
                child: Text(app.t(metricsStatusKey), style: labelStyle),
              ),
            ),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 54),
            child: Row(
              spacing: 16,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  flex: 3,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        spacing: 3,
                        children: [
                          Flexible(
                            child: Text(
                              app.t('position_manager.account_net_value'),
                              style: labelStyle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Tooltip(
                            message: app.t(
                              'position_manager.toggle_amount_visibility',
                            ),
                            child: Semantics(
                              button: true,
                              toggled: _visible,
                              child: InkWell(
                                key: const ValueKey('position-v3-hide-amounts'),
                                onTap: onToggleVisibility,
                                borderRadius: BorderRadius.circular(12),
                                child: SizedBox(
                                  width: 24,
                                  height: 22,
                                  child: Icon(
                                    _visible
                                        ? Icons.visibility_outlined
                                        : Icons.visibility_off_outlined,
                                    size: 16,
                                    color: colors.muted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      amountText(
                        amount(equity),
                        size: 24,
                        weight: FontWeight.w700,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        _positionV3Copy(
                          app,
                          '浮动盈亏',
                          '浮動盈虧',
                          'Floating P/L',
                          'Offener G/V',
                        ),
                        style: labelStyle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      amountText(
                        profitText,
                        size: 18,
                        weight: FontWeight.w700,
                        color: _visible && profit != null && profit != 0
                            ? marketTone(context, profit)
                            : colors.text,
                        trailing: true,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Tooltip(
              message: app.t(
                _expanded
                    ? 'chart_period_collapse_details'
                    : 'chart_period_expand_details',
              ),
              child: Semantics(
                button: true,
                expanded: _expanded,
                child: InkWell(
                  key: const ValueKey('position-v3-toggle-funds'),
                  onTap: onToggleExpanded,
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: 44,
                    height: 20,
                    child: Icon(
                      _expanded
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                      color: colors.muted,
                      size: 18,
                    ),
                  ),
                ),
              ),
            ),
          ),
          AnimatedSize(
            alignment: Alignment.topCenter,
            duration: const Duration(milliseconds: 250),
            curve: const Cubic(.2, .7, .2, 1),
            child: _expanded
                ? Container(
                    key: const ValueKey('position-v3-funds'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.card,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      spacing: 8,
                      children: [
                        Row(
                          spacing: 24,
                          children: [
                            detail('balance', account['balance']),
                            detail('free_margin', account['margin_free']),
                          ],
                        ),
                        Row(
                          spacing: 24,
                          children: [
                            detail('used_margin', usedMargin),
                            detail(
                              'margin_level',
                              marginLevel,
                              isMarginLevel: true,
                            ),
                          ],
                        ),
                      ],
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  Future<void> _positionV3ShowMarginInfo() {
    final app = AppScope.of(context);
    final colors = _positionV3Colors(context);
    final title = app.t('margin_level');
    final equity = app.t('position_manager.account_net_value');
    final used = app.t('used_margin');
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: colors.card,
      constraints: const BoxConstraints(maxWidth: 600),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: colors.text,
                ),
              ),
              Text(
                '$title = $equity ÷ $used × 100%',
                style: TextStyle(color: colors.secondary),
              ),
              FilledButton(
                onPressed: () => Navigator.of(sheetContext).pop(),
                style: FilledButton.styleFrom(
                  backgroundColor: colors.brand,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                child: Text(app.t('i_know')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _positionV3HistoryFilterBar({required ValueChanged<String> onSelect}) {
    final app = AppScope.of(context);
    final colors = _positionV3Colors(context);
    final filter = _historyFilters[_tab] ?? const {'key': 'all'};
    const presets = {
      'all': 'all',
      'today': 'position_manager.pm_filter_today',
      'last7': 'last_7_days',
      'last1month': 'past_month',
    };

    return Material(
      key: const ValueKey('position-v3-history-strip'),
      color: colors.page,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.border, width: .5)),
        ),
        child: SizedBox(
          height: _positionV3HistoryFilterHeight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        for (final entry in presets.entries)
                          Semantics(
                            selected: filter['key'] == entry.key,
                            button: true,
                            child: InkWell(
                              key: ValueKey('history-range-${entry.key}'),
                              onTap: () => onSelect(entry.key),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: 44,
                                  minHeight: _positionV3HistoryFilterHeight,
                                ),
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                      child: Text(
                                        app.t(entry.value),
                                        maxLines: 1,
                                        style: TextStyle(
                                          fontSize: 14,
                                          color: filter['key'] == entry.key
                                              ? colors.text
                                              : colors.muted,
                                        ),
                                      ),
                                    ),
                                    if (filter['key'] == entry.key)
                                      Positioned(
                                        bottom: 1,
                                        child: SizedBox(
                                          width: 25,
                                          height: 2,
                                          child: ColoredBox(color: colors.text),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('history-filter-options'),
                  tooltip: app.t('filtering'),
                  constraints: const BoxConstraints.tightFor(
                    width: 44,
                    height: 44,
                  ),
                  onPressed: _chooseHistoryFilter,
                  icon: S86Image(
                    'assets/images/trade/filter_unselected.native.svg',
                    width: 20,
                    height: 20,
                    color: filter.length > 1 || filter['key'] != 'all'
                        ? colors.brand
                        : colors.text,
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
