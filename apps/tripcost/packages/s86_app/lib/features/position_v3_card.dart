part of 'trade_pages.dart';

extension _PositionV3Card on _PositionsPageState {
  Widget _positionV3Card(
    BuildContext context,
    Map<String, dynamic> item, {
    required Object? left,
    required Object? right,
    required String time,
    required int? direction,
    required double? profit,
    required String status,
    required bool terminal,
    VoidCallback? onToggleSelection,
  }) {
    final app = AppScope.of(context);
    final colors = _positionV3Colors(context);
    final active = _tab == 'handleStash';
    final pending = _tab == 'pendingOrder';
    final today = _tab == 'todayDeal';
    final historyPending = _tab == 'historyPending';
    final isPending = pending || historyPending;
    final todayType = today ? marketNumber(item['type']) : null;
    final openingFill = todayType == 0;
    final batch = _batchMode;
    final id = item['position_id'] ?? item['order_id'];
    final symbol = textValue(item['symbol']).trim();
    final details = _positionDetails[symbol];
    final alias = app.locale == 'zh-CN' || app.locale == 'zh-TW'
        ? [item['symbol_alias'], details?['symbol_alias']]
              .map((value) => textValue(value).trim())
              .firstWhere(
                (value) =>
                    value.isNotEmpty &&
                    value.toUpperCase() != symbol.toUpperCase(),
                orElse: () => '',
              )
        : '';
    final digits =
        [
              item['digits'],
              details?['digits'],
              _mt5Quotes.freshFor(symbol)?['digits'],
              _realtime?.quotes[symbol]?['digits'],
            ]
            .map((value) => int.tryParse(textValue(value)))
            .whereType<int>()
            .where((value) => value >= 0 && value <= 18)
            .firstOrNull;
    final separators = NumberFormat.decimalPattern(app.locale).symbols;
    String displayPrice(Object? value) {
      final raw = textValue(value).trim();
      final parsed = _R.parse(raw);
      if (parsed == null) return marketValue(value);
      final formatted = digits == null ? raw : parsed.fixed(digits);
      final parts = formatted.split('.');
      final integer = parts.first.replaceAll(
        RegExp(r'\B(?=(\d{3})+$)'),
        separators.GROUP_SEP,
      );
      return parts.length == 1
          ? integer
          : '$integer${separators.DECIMAL_SEP}${parts.last}';
    }

    final hasProfit = !openingFill && profit != null && profit.isFinite;
    final rise = configuredColor(context, 'var(--color-danger)');
    final fall = configuredColor(context, 'var(--color-success)');
    final profitTone = !hasProfit || profit == 0
        ? colors.text
        : profit > 0
        ? rise
        : fall;
    final directionTone = switch (direction) {
      0 => rise,
      1 => fall,
      _ => colors.muted,
    };
    final directionBackground = switch (direction) {
      0 => configuredColor(context, 'var(--color-danger-soft)'),
      1 => configuredColor(context, 'var(--color-success-soft)'),
      _ => colors.page,
    };
    final protection = [
      ('take_profit', item['take_profit']),
      ('stop_loss', item['stop_loss']),
    ];
    bool hasProtection(Object? value) {
      final price = marketNumber(value);
      return price != null && price.isFinite && price > 0;
    }

    final showProtection =
        (active || pending) &&
        protection.any((field) => hasProtection(field.$2));
    final canAct = !terminal && !batch && (active || pending);
    final canShare = !batch && !isPending && !openingFill;
    String translated(
      String key,
      String traditional,
      String german, {
      Map<String, Object>? args,
    }) => switch (app.locale) {
      'zh-TW' => traditional,
      'de-DE' => german,
      _ => app.t('position_manager.$key', args: args),
    };
    final inlineStatus = switch (_tab) {
      'pendingOrder' || 'historyPending' => switch ((
        resolvePendingMode(item),
        direction,
      )) {
        (1, 0) => translated('pm2_limit_buy', '限價買入', 'Buy Limit'),
        (1, 1) => translated('pm2_limit_sell', '限價賣出', 'Sell Limit'),
        (2, 0) => translated('pm2_stop_buy', '止損買入', 'Buy Stop'),
        (2, 1) => translated('pm2_stop_sell', '止損賣出', 'Sell Stop'),
        _ => '--',
      },
      'todayDeal' when openingFill => translated(
        'pm2_open_deal',
        '開倉成交',
        'Eröffnung',
      ),
      'todayDeal' => translated('pm2_close_deal', '平倉成交', 'Schließung'),
      'history' => app.tPreferLocale(
        'position_manager.pm2_closed_order',
        'position_manager.pm_position_closed',
      ),
      _ => '',
    };
    final orderPrice = displayPrice(left);
    final fillPrice = displayPrice(right ?? left);
    final tradePrice = isPending
        ? translated(
            'pm2_order_price',
            '委託 $orderPrice',
            'Auftrag $orderPrice',
            args: {'price': orderPrice},
          )
        : today
        ? translated(
            'pm2_deal_price',
            '成交 $fillPrice',
            'Ausführung $fillPrice',
            args: {'price': fillPrice},
          )
        : '$orderPrice → ${displayPrice(right)}';
    final profitLabel = switch (_tab) {
      'pendingOrder' => translated('pm2_pending_status', '待成交', 'Ausstehend'),
      'historyPending' when orderDetailPendingStatus(item) == 2 => app.t(
        'revoked',
      ),
      'historyPending' => status,
      _ => hasProfit ? _positionV3Amount(app, profit, pnl: true) : '—',
    };
    final lots = orderDetailLots(
      historyPending && app.platform == 'GTS2'
          ? item['initial_lots']
          : item['lots'],
      item['step_lot'],
    );

    void openChart() => openLink(
      context,
      '/market2/detail',
      params: {'symbol': symbol, 'sourceTradeRouteName': 'positionmanager2'},
    );

    Widget asset(String file, double size, Color color) =>
        S86Image(file, width: size, height: size, color: color);

    Widget action({
      required String tooltip,
      required Key key,
      required String file,
      required VoidCallback? onPressed,
    }) => SizedBox(
      width: 44,
      height: 48,
      child: IconButton(
        key: key,
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        alignment: Alignment.centerRight,
        onPressed: onPressed,
        icon: Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: colors.page, shape: BoxShape.circle),
          child: asset(
            file,
            16,
            onPressed == null ? colors.muted : colors.text,
          ),
        ),
      ),
    );

    Widget protectionField(String label, Object? value) => Text.rich(
      TextSpan(
        text: '${app.t(label)} ',
        style: TextStyle(fontSize: 12, height: 20 / 12, color: colors.muted),
        children: [
          TextSpan(
            text: hasProtection(value) ? displayPrice(value) : '--',
            style: TextStyle(
              fontSize: 14,
              height: 20 / 14,
              color: colors.secondary,
            ),
          ),
        ],
      ),
    );

    Widget facts() => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          children: [
            Text(
              '$lots ${app.t('hand')}',
              style: TextStyle(
                fontSize: 16,
                height: 24 / 16,
                fontWeight: FontWeight.w600,
                color: colors.text,
              ),
            ),
            if (inlineStatus.isNotEmpty)
              Text(
                inlineStatus,
                style: TextStyle(
                  fontSize: 12,
                  height: 18 / 12,
                  color: colors.muted,
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          tradePrice,
          style: TextStyle(
            fontSize: 14,
            height: 20 / 14,
            color: colors.secondary,
          ),
        ),
        if (showProtection) ...[
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (_, bounds) {
              final children = [
                for (final (label, value) in protection)
                  protectionField(label, value),
              ];
              return bounds.maxWidth >= 210
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 12,
                      children: children
                          .map((field) => Expanded(child: field))
                          .toList(),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: children,
                    );
            },
          ),
        ],
      ],
    );

    Widget result(double width) => ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: math.min(100.0, width),
        maxWidth: width,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Flexible(
            child: Semantics(
              label: !batch && symbol.isNotEmpty
                  ? app.t(
                      'position_manager.pm2_view_market',
                      args: {'symbol': symbol},
                    )
                  : null,
              child: InkWell(
                key: ValueKey('position-pnl-$id'),
                onTap: !batch && symbol.isNotEmpty ? openChart : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        profitLabel,
                        style: TextStyle(
                          fontSize: isPending ? 12 : 18,
                          height: isPending ? 20 / 12 : 24 / 18,
                          fontWeight: isPending
                              ? FontWeight.w400
                              : FontWeight.w700,
                          color: isPending ? colors.secondary : profitTone,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        time,
                        style: TextStyle(
                          fontSize: 12,
                          height: 18 / 12,
                          color: configuredColor(
                            context,
                            'var(--color-text-4)',
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (canShare)
            SizedBox(
              width: 24,
              height: 48,
              child: IconButton(
                key: ValueKey('position-share-$id'),
                padding: EdgeInsets.zero,
                alignment: Alignment.centerRight,
                tooltip: app.t('share'),
                onPressed: () =>
                    showTradeSharePoster(context, order: item, modern: true),
                icon: asset(
                  'assets/images/positionmanager2/position_icon_share_new.svg',
                  14,
                  colors.secondary,
                ),
              ),
            ),
        ],
      ),
    );

    final card = Material(
      key: ValueKey('position-card-modern-$_tab-$id'),
      color: colors.card,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: batch ? onToggleSelection : () => _showOrder(item),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    if (batch)
                      SizedBox(
                        width: 24,
                        height: 48,
                        child: Checkbox(
                          key: ValueKey('position-select-$id'),
                          value: _selectedIds.contains(_selectionId(item)),
                          onChanged: onToggleSelection == null
                              ? null
                              : (_) => onToggleSelection(),
                          semanticLabel: app.t(
                            'position_manager.pm2_select_order',
                            args: {'symbol': symbol, 'id': id ?? '--'},
                          ),
                          shape: const CircleBorder(),
                          side: BorderSide(color: colors.muted),
                          activeColor: colors.brand,
                          checkColor: Colors.white,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    Container(
                      constraints: const BoxConstraints(
                        minHeight: 18,
                        maxWidth: 78,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: directionBackground,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Align(
                        widthFactor: 1,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          direction == null
                              ? '--'
                              : app.t(
                                  direction == 0
                                      ? 'long_position'
                                      : 'short_position',
                                ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            height: 18 / 11,
                            fontWeight: FontWeight.w500,
                            color: directionTone,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (_, bounds) {
                          final nameWidth = math.max(
                            0.0,
                            bounds.maxWidth - (batch ? 0 : 20),
                          );
                          return Row(
                            spacing: 6,
                            children: [
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: alias.isEmpty
                                      ? nameWidth
                                      : math.max(0.0, (nameWidth - 6) * .6),
                                ),
                                child: Text(
                                  symbol.isEmpty ? '--' : symbol,
                                  key: ValueKey('position-symbol-$symbol'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 16,
                                    height: 24 / 16,
                                    fontWeight: FontWeight.w600,
                                    color: colors.text,
                                  ),
                                ),
                              ),
                              if (alias.isNotEmpty)
                                Flexible(
                                  child: Text(
                                    alias,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      height: 18 / 12,
                                      color: colors.secondary,
                                    ),
                                  ),
                                ),
                              if (!batch && bounds.maxWidth >= 20)
                                asset(
                                  'assets/images/positionmanager2/position_chevron_right.svg',
                                  14,
                                  colors.muted,
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                    if (canAct) ...[
                      const SizedBox(width: 4),
                      action(
                        key: ValueKey('position-tpsl-$id'),
                        tooltip: app.t(
                          pending
                              ? 'position_manager.pm_modify_pending'
                              : 'take_profit_and_stop_loss',
                        ),
                        file: 'assets/images/market2/edit.svg',
                        onPressed: _writing
                            ? null
                            : () => _executePositionOperation(
                                pending ? 'editPending' : 'updateTpsl',
                                [item],
                              ),
                      ),
                      action(
                        key: ValueKey('position-close-$id'),
                        tooltip: app.t(
                          pending ? 'cancel_order' : 'close_a_position',
                        ),
                        file: 'assets/images/positionmanager2/close.svg',
                        onPressed: _writing
                            ? null
                            : () => _positionAction(item, cancel: pending),
                      ),
                    ],
                  ],
                ),
              ),
              Divider(height: .5, thickness: .5, color: colors.border),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: LayoutBuilder(
                  builder: (_, bounds) => Row(
                    spacing: 12,
                    children: [
                      Expanded(child: facts()),
                      result(math.max(0.0, (bounds.maxWidth - 12) / 2)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: card,
    );
  }
}
