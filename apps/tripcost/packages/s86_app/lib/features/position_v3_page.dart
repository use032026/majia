part of 'trade_pages.dart';

({
  Color page,
  Color card,
  Color control,
  Color text,
  Color secondary,
  Color muted,
  Color border,
  Color brand,
})
_positionV3Colors(BuildContext context) {
  final theme = Theme.of(context);
  return (
    page: configuredColor(context, 'var(--color-bg-2)'),
    card: configuredColor(context, 'var(--color-bg-card-2)'),
    control: configuredColor(context, 'var(--color-bg-2)'),
    text: theme.colorScheme.onSurface,
    secondary: configuredColor(context, 'var(--color-text-2)'),
    muted: configuredColor(context, 'var(--color-text-3)'),
    border: theme.dividerColor,
    brand: theme.colorScheme.primary,
  );
}

extension _PositionV3Page on _PositionsPageState {
  double get _positionV3OverviewHeight {
    final overview = _positionV3OverviewKey.currentContext?.findRenderObject();
    return overview is RenderBox && overview.hasSize ? overview.size.height : 0;
  }

  void _positionV3ScrollToTabs() {
    if (!_orderScroll.hasClients) return;
    final height = _positionV3OverviewHeight;
    final position = _orderScroll.position;
    if (position.pixels <= height) return;
    _orderScroll.jumpTo(height.clamp(0, position.maxScrollExtent).toDouble());
  }

  void _restorePositionV3Scroll() {
    if (!_positionV3UsesLayout || _positionV3PendingScrollOffset == null) {
      return;
    }
    final tab = _tab, owner = _identity;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final offset = _positionV3PendingScrollOffset;
      if (!mounted ||
          tab != _tab ||
          owner != _identity ||
          offset == null ||
          !_orderScroll.hasClients) {
        return;
      }
      final position = _orderScroll.position;
      if (!position.hasContentDimensions) return;
      final target = offset.clamp(0, position.maxScrollExtent).toDouble();
      if (offset == 0 ||
          !_loading &&
              (target == offset || _nextOrderOffset == null || _moreFailed)) {
        _positionV3PendingScrollOffset = null;
      }
      if (position.pixels != target) position.jumpTo(target);
    });
  }

  void _finishPositionV3Swipe(TextDirection direction) {
    if (_positionV3SwipeDelta.abs() < 50) return;
    final order = _tabs.keys.toList();
    final forward =
        (_positionV3SwipeDelta < 0) == (direction == TextDirection.ltr);
    final index = order.indexOf(_tab) + (forward ? 1 : -1);
    if (index >= 0 && index < order.length) _selectPositionV3Tab(order[index]);
  }

  Widget _positionV3Tabs(AppState app, {required bool history}) {
    final colors = _positionV3Colors(context);
    if (_scrolledTab != '${app.locale}:$_tab') {
      _scrolledTab = '${app.locale}:$_tab';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _tabKeys[_tab]?.currentContext?.findRenderObject();
        if (mounted && target != null && _positionV3TabScroll.hasClients) {
          // Keep the selected tab in view without moving the vertical page.
          final position = _positionV3TabScroll.position;
          position.ensureVisible(
            target,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
          );
          position.ensureVisible(
            target,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          );
        }
      });
    }

    return ColoredBox(
      key: const ValueKey('position-source-tabs'),
      color: colors.page,
      child: SizedBox(
        height: history ? 52 : 68,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, history ? 8 : 16, 16, 0),
          child: LayoutBuilder(
            builder: (_, bounds) {
              final chinese = app.locale.startsWith('zh');
              final scale = ((bounds.maxWidth - 16) / 342).clamp(0.0, 1.0);
              return SingleChildScrollView(
                controller: _positionV3TabScroll,
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: bounds.maxWidth),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    spacing: 4,
                    children: [
                      for (final (index, entry) in _tabs.entries.indexed)
                        _positionV3Tab(
                          app,
                          entry,
                          minWidth: chinese
                              ? (index < 2 ? 57.6 : 75.6) * scale
                              : 50,
                          horizontalPadding: chinese
                              ? (scale < .95 ? 2 : 8)
                              : 12,
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _positionV3Tab(
    AppState app,
    MapEntry<String, String> entry, {
    required double minWidth,
    required double horizontalPadding,
  }) {
    final colors = _positionV3Colors(context);
    final active = entry.key == _tab;
    final showsCount =
        entry.key == 'handleStash' || entry.key == 'pendingOrder';
    final count = entry.key == 'handleStash'
        ? _positionV3HoldingsCount
        : _positionV3PendingSummary?.count;
    final countLabel = count == null
        ? '—'
        : count > 99
        ? '99+'
        : '$count';
    final label = app.t(entry.value);
    return Semantics(
      key: _tabKeys.putIfAbsent(entry.key, GlobalKey.new),
      selected: active,
      button: true,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Material(
            color: active ? colors.card : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: _writing ? null : () => _selectPositionV3Tab(entry.key),
              child: Container(
                height: 36,
                constraints: BoxConstraints(minWidth: minWidth),
                padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
                alignment: Alignment.center,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 14,
                    height: 20 / 14,
                    color: active ? colors.brand : colors.muted,
                    fontWeight: active ? FontWeight.w500 : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
          if (showsCount)
            Positioned(
              right: 0,
              top: -8,
              child: IgnorePointer(
                child: Container(
                  key: ValueKey('position-tab-count-${entry.key}'),
                  height: 18,
                  constraints: const BoxConstraints(minWidth: 18),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.center,
                  decoration: ShapeDecoration(
                    shape: const StadiumBorder(),
                    color: colors.brand,
                  ),
                  child: Text(
                    countLabel,
                    semanticsLabel: count?.toString() ?? countLabel,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _positionV3Page(
    AppState app,
    Map<String, dynamic> account, {
    required VoidCallback onToggleVisibility,
    required VoidCallback onToggleExpanded,
  }) {
    final colors = _positionV3Colors(context);
    final history = _tab == 'history' || _tab == 'historyPending';
    final hasSnapshot = !_loading && _error == null;
    final hasOrders = hasSnapshot && _items.isNotEmpty;
    final hasSummary =
        !app.api.accountCalibrationPending &&
        (hasOrders || (_positionV3CurrentSummary?.count ?? 0) > 0);

    return Material(
      color: colors.page,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _positionAccountHeader(
              context,
              app,
              onToggle: _switchAccount,
              onDeposit: () => openLink(context, '/mine/wallet/diposit'),
            ),
            ..._positionMessages(context),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  await app.refreshUser();
                  if (mounted) {
                    await _load(keepSnapshot: true, refreshTabCounts: true);
                  }
                },
                child: GestureDetector(
                  onHorizontalDragStart: _batchMode
                      ? null
                      : (_) => _positionV3SwipeDelta = 0,
                  onHorizontalDragUpdate: _batchMode
                      ? null
                      : (details) =>
                            _positionV3SwipeDelta += details.primaryDelta ?? 0,
                  onHorizontalDragEnd: _batchMode
                      ? null
                      : (_) =>
                            _finishPositionV3Swipe(Directionality.of(context)),
                  child: CustomScrollView(
                    key: const ValueKey('position-v3-scroll'),
                    controller: _orderScroll,
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverToBoxAdapter(
                        child: KeyedSubtree(
                          key: _positionV3OverviewKey,
                          child: Column(
                            children: [
                              if (marketNumber(
                                    app.account['trading_channel'],
                                  ) ==
                                  2)
                                Mt5TerminalAccessCard(account: app.account),
                              _positionV3AccountOverview(
                                account,
                                onToggleVisibility: onToggleVisibility,
                                onToggleExpanded: onToggleExpanded,
                              ),
                            ],
                          ),
                        ),
                      ),
                      PinnedHeaderSliver(
                        child: ColoredBox(
                          color: colors.page,
                          child: Column(
                            children: [
                              _positionV3Tabs(app, history: history),
                              if (history) ...[
                                _positionV3HistoryFilterBar(
                                  onSelect: _selectPositionHistoryPreset,
                                ),
                                const SizedBox(height: 8),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (hasSummary) ...[
                        if (!history)
                          const SliverToBoxAdapter(child: SizedBox(height: 12)),
                        SliverToBoxAdapter(child: _v3Summary(context)),
                      ],
                      if (hasOrders)
                        PinnedHeaderSliver(child: _v3ListHeading(context)),
                      if (_loading)
                        const SliverToBoxAdapter(
                          child: SizedBox(height: 200, child: LoadingView()),
                        )
                      else if (_error != null)
                        SliverToBoxAdapter(
                          child: SizedBox(
                            height: 220,
                            child: ErrorView(message: _error!, onRetry: _load),
                          ),
                        )
                      else if (_items.isEmpty && _nextOrderOffset == null)
                        SliverToBoxAdapter(child: _positionV3Empty(app))
                      else
                        SliverList.builder(
                          itemCount: _items.length,
                          itemBuilder: (context, index) =>
                              _positionCard(context, _items[index]),
                        ),
                      if (hasSnapshot &&
                          (history || hasOrders || _nextOrderOffset != null))
                        SliverToBoxAdapter(child: _orderListFooter(app)),
                      // A short, fully loaded list still lets the overview scroll away.
                      if (_nextOrderOffset == null)
                        SliverLayoutBuilder(
                          builder: (_, constraints) {
                            final fill =
                                constraints.viewportMainAxisExtent -
                                (constraints.precedingScrollExtent -
                                    _positionV3OverviewHeight);
                            return SliverToBoxAdapter(
                              child: SizedBox(height: math.max(0, fill)),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (_batchMode) _v3BatchFooter(context),
          ],
        ),
      ),
    );
  }

  Future<bool> _confirmPositionV3Cancel(Map<String, dynamic> order) async {
    final app = AppScope.of(context);
    final direction = tradePosterDirection(order['direction']);
    final price = orderDetailPrice(
      order,
      'pending_price',
      fallbackSide: 'left',
    );
    return await showModalBottomSheet<bool>(
          context: context,
          showDragHandle: true,
          useSafeArea: true,
          builder: (sheetContext) => SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    app.t('market_cancel_this_pending_order'),
                    style: Theme.of(sheetContext).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(textValue(order['symbol'], '--')),
                    subtitle: Text(
                      '${switch (direction) {
                        0 => app.t('long_position'),
                        1 => app.t('short_position'),
                        _ => '--',
                      }} · ${orderDetailLots(order['lots'], order['step_lot'])} ${app.t('hand')}',
                    ),
                    trailing: Text(
                      '${app.t('entrust_price')} ${marketValue(price)}',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(sheetContext, false),
                          child: Text(app.t('cancel')),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          key: const ValueKey(
                            'position-v3-confirm-cancel-order',
                          ),
                          onPressed: () => Navigator.pop(sheetContext, true),
                          child: Text(app.t('confirm')),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ) ??
        false;
  }

  void _showPositionV3BatchResult(List<Map<String, dynamic>> items) {
    final snapshot = List.of(items);
    final owner = _identity;
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (resultContext) {
            final app = AppScope.of(resultContext);
            final route = ModalRoute.of(resultContext);
            if (_tradeContextIdentity(app) != owner) {
              if (route != null && route.isCurrent) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (resultContext.mounted &&
                      route.isCurrent &&
                      _tradeContextIdentity(AppScope.of(resultContext)) !=
                          owner) {
                    route.navigator?.removeRoute(route);
                  }
                });
              }
              return const Scaffold();
            }
            return Scaffold(
              appBar: AppBar(title: Text(app.t('batch_close_position'))),
              body: SafeArea(
                child: ListView.separated(
                  key: const ValueKey('position-v3-batch-result'),
                  padding: const EdgeInsets.all(16),
                  itemCount: snapshot.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, index) {
                    final item = snapshot[index];
                    final order = asMap(item['request']);
                    final status = switch (item['state']) {
                      'confirmed' => 'close_success',
                      'failed' => 'close_fail',
                      'unsent' => 'position_manager.pm_not_submitted',
                      _ => 'gts2_order_result_unknown',
                    };
                    final reference = '#${textValue(order['position_id'])}';
                    final volume =
                        '${textValue(order['lots'], '--')} ${app.t('hand')}';
                    final message = textValue(item['message']);
                    return ListTile(
                      title: Text(
                        '${textValue(order['symbol'], '--')} $reference',
                      ),
                      subtitle: Text(
                        [
                          volume,
                          if (message.isNotEmpty && item['state'] == 'failed')
                            message,
                        ].join(' · '),
                      ),
                      trailing: Text(app.t(status)),
                    );
                  },
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _positionV3Empty(AppState app) {
    final key =
        'position_manager.pm2_empty_${switch (_tab) {
          'pendingOrder' => 'pending',
          'todayDeal' => 'today_deals',
          'history' => 'history_orders',
          'historyPending' => 'history_pending',
          _ => 'positions',
        }}';
    return Semantics(
      key: const ValueKey('position-v3-empty'),
      container: true,
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 36, 24, 24),
        child: Column(
          children: [
            const S86Image(
              'assets/images/positionmanager2/empty_positions.png',
              width: 124,
              height: 124,
              fit: BoxFit.contain,
            ),
            const SizedBox(height: 12),
            Text(
              app.t(key),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              app.t('${key}_desc'),
              textAlign: TextAlign.center,
              style: TextStyle(color: _positionV3Colors(context).secondary),
            ),
            if (!isTerminalCustomer(app.user, app.account)) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () => openLink(context, '/market2'),
                child: Text(app.t('position_manager.pm2_empty_trade')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
