part of 'trade_pages.dart';

String _positionV3Copy(
  AppState app,
  String chinese,
  String traditional,
  String english,
  String german,
) => switch (app.locale.split('-').first) {
  'zh' => app.locale == 'zh-TW' ? traditional : chinese,
  'de' => german,
  _ => english,
};

double? _sumPositionV3Rows(
  Iterable<Map<String, dynamic>> rows,
  double? Function(Map<String, dynamic>) value,
) {
  var sum = 0.0;
  for (final row in rows) {
    final amount = value(row);
    if (amount == null || !amount.isFinite) return null;
    sum += amount;
  }
  return sum.isFinite ? sum : null;
}

String _positionV3Amount(AppState app, double? value, {bool pnl = false}) {
  if (value == null || !value.isFinite) return '--';
  final format = NumberFormat.decimalPattern(app.locale)
    ..minimumFractionDigits = 2
    ..maximumFractionDigits = pnl ? 2 : 8;
  return '${pnl && value > 0 ? '+' : ''}${format.format(value)}';
}

double _summaryNumber(Object? value) {
  final number = marketNumber(value);
  return number != null && number.isFinite ? number : 0;
}

String _summaryLotsLabel(Object? value) {
  final number = marketNumber(value);
  return number?.isFinite == true ? textValue(value) : '0.0';
}

class _PositionV3OrderSummary {
  _PositionV3OrderSummary._(Map<String, dynamic> data, this.count)
    : totalLots = _summaryLotsLabel(data['total_lots']),
      buyLots = _summaryLotsLabel(data['buy_lots']),
      sellLots = _summaryLotsLabel(data['sell_lots']),
      filledCount = _summaryNumber(data['deal_count'] ?? count).toInt(),
      profit = _summaryNumber(data['profit']),
      updatedAt = _readUpdatedAt(data['updated_at']);

  final String totalLots, buyLots, sellLots;
  final int count, filledCount;
  final double profit;
  final DateTime? updatedAt;

  static _PositionV3OrderSummary? parse(Map<String, dynamic> data) {
    final count = marketNumber(data['count']);
    if (count == null ||
        !count.isFinite ||
        count < 0 ||
        count > 9007199254740991 ||
        count != count.truncateToDouble()) {
      return null;
    }
    return _PositionV3OrderSummary._(data, count.toInt());
  }

  static DateTime? _readUpdatedAt(Object? value) {
    final seconds = _summaryNumber(value);
    // Leave room to apply any configured display timezone.
    if (seconds <= 0 || seconds >= 8640000000000 - 86400) return null;
    return DateTime.fromMillisecondsSinceEpoch(
      (seconds * 1000).round(),
      isUtc: true,
    );
  }
}

extension _PositionsV3Summary on _PositionsPageState {
  double? _v3Lots(AppState app, Map<String, dynamic> row) => marketNumber(
    _tab == 'historyPending' && app.platform == 'GTS2'
        ? row['initial_lots']
        : row['lots'],
  )?.abs();

  Widget _v3Summary(BuildContext context) {
    final app = AppScope.of(context);
    final colors = _positionV3Colors(context);
    final title = app.t(
      'position_manager.${switch (_tab) {
        'pendingOrder' => 'pm_pending_summary',
        'todayDeal' => 'pm_today_deals_summary',
        'history' => 'pm_history_orders_summary',
        'historyPending' => 'pm_history_pending_summary',
        _ => 'pm_positions_summary',
      }}',
    );
    final summary = _positionV3CurrentSummary;
    final hasMore = _nextOrderOffset != null;
    final serverCount = _positionV3TotalCount;
    final loadedCount = _items.length;

    var totalLots = 0.0, buyLots = 0.0, sellLots = 0.0;
    var localProfit = 0.0, filledCount = 0;
    final isPosition = _tab == 'handleStash';
    final isPending = _tab == 'pendingOrder';
    final isHistoryPending = _tab == 'historyPending';
    for (final row in _items) {
      if (summary == null) {
        final lots = _summaryNumber(row['lots']);
        totalLots += lots;
        switch (tradePosterDirection(row['direction'])) {
          case 0:
            buyLots += lots;
          case 1:
            sellLots += lots;
        }
        if (isHistoryPending && orderDetailPendingStatus(row) == 5) {
          filledCount++;
        }
      }

      if (isPosition) {
        final priceProfit =
            _positionRowProfit(app, row) ??
            (row['profit'] == '' ? marketNumber(row['pnl']) : null);
        final rawInterest =
            row['swap'] ??
            row['overnight_interest'] ??
            row['overnightInterest'];
        final interest = rawInterest == null || rawInterest == ''
            ? 0.0
            : marketNumber(rawInterest);
        if (priceProfit != null &&
            priceProfit.isFinite &&
            interest != null &&
            interest.isFinite) {
          localProfit += double.parse(
            (priceProfit + interest).toStringAsFixed(2),
          );
        }
      } else if (summary == null && !isPending && !isHistoryPending) {
        localProfit +=
            _summaryNumber(row['profit']) +
            _summaryNumber(row['overnight_interest']);
      }
    }

    final profit = isPosition && _items.isNotEmpty
        ? localProfit
        : summary?.profit ?? localProfit;
    final roundedProfit = double.parse(profit.toStringAsFixed(2));
    final resultPnl = roundedProfit == 0 ? 0.0 : roundedProfit;
    final resultLabel = app.t(switch (_tab) {
      'pendingOrder' => 'position_manager.pm2_pending_status',
      'historyPending' => 'position_manager.pm_filled_count',
      'todayDeal' => 'position_manager.pm2_deal_pnl',
      'history' => 'position_manager.pm2_realized_pnl',
      _ => 'position_manager.pm2_position_pnl',
    });
    final resultText = isPending || isHistoryPending
        ? app.t(
            'position_manager.pm2_order_count',
            args: {
              'count': isPending
                  ? summary?.count ?? serverCount ?? loadedCount
                  : summary?.filledCount ?? filledCount,
            },
          )
        : '${resultPnl > 0 ? '+' : ''}'
              '${NumberFormat('#,##0.00', 'en_US').format(resultPnl)}';
    final updatedAt = summary?.updatedAt ?? _ordersUpdatedAt;
    final time = updatedAt == null
        ? '--'
        : DateFormat(
            'HH:mm:ss',
          ).format(updatedAt.toUtc().add(Duration(hours: _displayTimezone)));
    final subtitle = app.t(
      'position_manager.pm_updated_at',
      args: {'time': time},
    );

    String formatLots(double value) =>
        value == 0 ? '0.0' : value.toStringAsFixed(2);
    final metrics = <(String, String)>[
      (
        app.t('position_manager.pm_total_lots'),
        summary?.totalLots ?? formatLots(totalLots),
      ),
      (
        app.t('position_manager.pm_trade_count'),
        '${summary?.count ?? loadedCount}',
      ),
      (app.t('long_position'), summary?.buyLots ?? formatLots(buyLots)),
      (app.t('short_position'), summary?.sellLots ?? formatLots(sellLots)),
    ];
    final detail = serverCount != null && serverCount > loadedCount
        ? '$loadedCount/$serverCount'
        : '$loadedCount';

    Widget metric(String label, String value, {bool main = false}) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: main
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: main ? Alignment.centerRight : Alignment.centerLeft,
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(fontSize: 12, height: 1.5, color: colors.muted),
          ),
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: main
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          child: Text(
            value,
            maxLines: 1,
            style: TextStyle(
              fontSize: main ? (isHistoryPending ? 16 : 18) : 14,
              height: main ? 24 / 18 : 20 / 14,
              fontWeight: main ? FontWeight.w700 : FontWeight.w500,
              color: main && !isPending && !isHistoryPending && resultPnl != 0
                  ? configuredColor(
                      context,
                      resultPnl > 0
                          ? 'var(--color-danger)'
                          : 'var(--color-success)',
                    )
                  : colors.text,
            ),
          ),
        ),
      ],
    );

    return Container(
      key: const ValueKey('position-v3-summary'),
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
      constraints: const BoxConstraints(minHeight: 104),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                flex: 3,
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    height: 1.5,
                    fontWeight: FontWeight.w500,
                    color: colors.text,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: Text(
                  subtitle,
                  textAlign: TextAlign.end,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: app.locale.startsWith('zh') ? 12 : 11,
                    color: colors.muted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) => Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                SizedBox(
                  width: math.min(
                    188.0,
                    math.max(0.0, constraints.maxWidth - 112),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (final (index, (label, value)) in metrics.indexed)
                        Expanded(
                          child: Padding(
                            padding: EdgeInsetsDirectional.only(
                              end: index == 3 ? 0 : 3,
                            ),
                            child: metric(label, value),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: metric(resultLabel, resultText, main: true)),
              ],
            ),
          ),
          if (hasMore) ...[
            const SizedBox(height: 6),
            Text(
              _positionV3Copy(
                app,
                '已加载 $detail',
                '已載入 $detail',
                '$detail loaded',
                '$detail geladen',
              ),
              style: TextStyle(fontSize: 12, color: colors.muted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _v3ListHeading(BuildContext context) {
    final app = AppScope.of(context);
    final colors = _positionV3Colors(context);
    final (key, traditional, german) = switch (_tab) {
      'pendingOrder' => ('pm2_pending_heading', '掛單明細', 'Pending-Orders'),
      'todayDeal' => ('pm2_deals_heading', '成交記錄', 'Ausführungen'),
      'history' => ('pm2_closed_heading', '已平倉訂單', 'Geschlossene Orders'),
      'historyPending' => (
        'pm2_pending_history_heading',
        '掛單紀錄',
        'Pending-Historie',
      ),
      _ => ('pm2_positions_heading', '持倉明細', 'Positionsdetails'),
    };
    final label = _batchMode
        ? app.t('batch_close_position')
        : switch (app.locale) {
            'zh-TW' => traditional,
            'de-DE' => german,
            _ => app.t('position_manager.$key'),
          };
    final canStart =
        _tab == 'handleStash' &&
        _batchClose &&
        _items.isNotEmpty &&
        !isTerminalCustomer(app.user, app.account);
    final loadedIds = _items
        .map(_selectionId)
        .where((id) => id.isNotEmpty)
        .toSet();
    final selectedCount = loadedIds.intersection(_selectedIds).length;
    final heading = _batchMode && selectedCount > 0
        ? _positionV3SelectionCount(app, label, selectedCount)
        : label;
    return ColoredBox(
      color: colors.page,
      child: Container(
        constraints: const BoxConstraints(minHeight: 46),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Row(
          children: [
            Expanded(
              child: Text(
                heading,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  height: 1.5,
                  fontWeight: FontWeight.w600,
                  color: colors.text,
                ),
              ),
            ),
            if (_batchMode || canStart) ...[
              const SizedBox(width: 8),
              TextButton(
                key: ValueKey(
                  _batchMode
                      ? 'position-v3-cancel-batch'
                      : 'position-v3-start-batch',
                ),
                style: TextButton.styleFrom(
                  foregroundColor: _batchMode ? colors.brand : colors.text,
                  disabledForegroundColor: colors.muted,
                  backgroundColor: colors.card,
                  disabledBackgroundColor: colors.card,
                  minimumSize: Size(_batchMode ? 52 : 0, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: const StadiumBorder(),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: TextStyle(
                    fontSize: _batchMode ? 14 : 12,
                    fontWeight: FontWeight.w400,
                    fontFamily: 'packages/s86_app/SourceHanSansCN',
                  ),
                ),
                onPressed: _writing || (!_batchMode && loadedIds.isEmpty)
                    ? null
                    : () => _setPositionV3Batch(!_batchMode),
                child: _batchMode
                    ? Text(app.t('cancel'))
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          S86Image(
                            'assets/images/positionmanager2/batch_close.svg',
                            width: 12,
                            height: 12,
                            color: loadedIds.isEmpty
                                ? colors.muted
                                : colors.text,
                          ),
                          const SizedBox(width: 4),
                          Text(app.t('batch_close_position')),
                        ],
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _positionV3SelectionCount(AppState app, String label, int count) =>
      app.locale.startsWith('zh') ? '$label（$count）' : '$label ($count)';

  Widget _v3BatchFooter(BuildContext context) {
    final app = AppScope.of(context);
    final colors = _positionV3Colors(context);
    final loaded = _items
        .map(_selectionId)
        .where((id) => id.isNotEmpty)
        .toSet();
    final selectedIds = loaded.intersection(_selectedIds);
    final count = selectedIds.length;
    final rows = _items.where(
      (item) => selectedIds.contains(_selectionId(item)),
    );
    final allSelected = count > 0 && count == loaded.length;
    final hasMore = _nextOrderOffset != null;
    final lots = _sumPositionV3Rows(rows, (row) => _v3Lots(app, row));
    String copy(String zh, String tw, String en, String de) =>
        _positionV3Copy(app, zh, tw, en, de);
    final lotAmount = _positionV3Amount(app, lots);
    final unit = app.t('hand');
    final selected = copy(
      '已选$count笔 · $lotAmount$unit',
      '已選$count筆 · $lotAmount$unit',
      '$count selected · $lotAmount $unit',
      '$count ausgewählt · $lotAmount $unit',
    );
    final confirm = app.t('close_a_position');
    final allLabel = hasMore
        ? copy(
            '全选已加载项目',
            '全選已載入項目',
            'Select loaded orders',
            'Geladene auswählen',
          )
        : app.t('select_all');
    void toggleAll() =>
        _setPositionV3Selection(allSelected ? const [] : loaded);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.card,
        border: Border(top: BorderSide(color: colors.border, width: .5)),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                count == 0
                    ? copy(
                        '未选择订单',
                        '未選擇訂單',
                        'No orders selected',
                        'Keine Orders ausgewählt',
                      )
                    : selected,
                style: TextStyle(
                  fontSize: 14,
                  height: 20 / 14,
                  fontWeight: FontWeight.w600,
                  color: colors.text,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    flex: 4,
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          child: Semantics(
                            label: allLabel,
                            child: Checkbox(
                              key: const ValueKey('position-v3-select-all'),
                              tristate: true,
                              value: allSelected
                                  ? true
                                  : count > 0
                                  ? null
                                  : false,
                              shape: const CircleBorder(),
                              side: BorderSide(color: colors.muted, width: 1.5),
                              activeColor: colors.brand,
                              checkColor: Colors.white,
                              onChanged: _writing || loaded.isEmpty
                                  ? null
                                  : (_) => toggleAll(),
                            ),
                          ),
                        ),
                        Expanded(
                          child: InkWell(
                            excludeFromSemantics: true,
                            onTap: _writing || loaded.isEmpty
                                ? null
                                : toggleAll,
                            child: Text(
                              allLabel,
                              style: TextStyle(
                                fontSize: 14,
                                color: colors.text,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 5,
                    child: FilledButton(
                      key: const ValueKey('position-v3-confirm-batch'),
                      onPressed: _writing || count == 0 ? null : _batchAction,
                      style: FilledButton.styleFrom(
                        backgroundColor: colors.brand,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: colors.control,
                        disabledForegroundColor: colors.muted,
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 16,
                          fontFamily: 'packages/s86_app/SourceHanSansCN',
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      child: Text(
                        count == 0
                            ? confirm
                            : _positionV3SelectionCount(app, confirm, count),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
