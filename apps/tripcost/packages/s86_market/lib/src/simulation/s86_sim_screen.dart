import 'dart:async';

import 'package:flutter/material.dart';
import 'package:s86_market/src/simulation/s86_sim_controller.dart';
import 'package:s86_market/src/simulation/s86_sim_data.dart';

class S86SimScreen extends StatefulWidget {
  const S86SimScreen({
    super.key,
    required this.controller,
    this.delayNextConfirmation,
  });

  final S86SimController controller;
  final void Function(S86SimAccount account)? delayNextConfirmation;

  @override
  State<S86SimScreen> createState() => _S86SimScreenState();
}

class _S86SimScreenState extends State<S86SimScreen> {
  S86SimController get _simulation => widget.controller;
  bool _dialogOpen = false;

  @override
  void initState() {
    super.initState();
    unawaited(_simulation.initialize());
  }

  Future<void> _compose(S86SimAction action, [S86SimTrade? target]) async {
    if (!_simulation.canSubmit || _dialogOpen) return;
    _dialogOpen = true;
    final account = _simulation.account;
    final command = await showDialog<S86SimCommand>(
      context: context,
      useRootNavigator: false,
      builder: (context) =>
          _SimulationOrderDialog(action: action, target: target),
    );
    _dialogOpen = false;
    if (mounted && command != null && _simulation.account == account) {
      await _simulation.submit(command);
      if (mounted &&
          _simulation.account == account &&
          _simulation.operation?.result.outcome == S86SimOutcome.pending &&
          _simulation.canReconcile) {
        await _simulation.reconcile();
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _simulation,
    builder: (context, _) {
      final operation = _simulation.operation;
      return Scaffold(
        appBar: AppBar(
          title: const Text('模拟交易'),
          actions: [
            IconButton(
              onPressed: _simulation.busy ? null : _simulation.refresh,
              tooltip: '刷新模拟账户',
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 660),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                children: [
                  const Text('本地模拟 · 使用测试数据'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final account in S86SimAccount.values)
                        ChoiceChip(
                          label: Text(account.platform),
                          selected: _simulation.account == account,
                          onSelected: _simulation.busy
                              ? null
                              : (_) => _simulation.selectAccount(account),
                        ),
                    ],
                  ),
                  if (_simulation.busy) const LinearProgressIndicator(),
                  if (_simulation.error case final String error)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(error),
                    ),
                  if (operation != null) _OperationStatus(operation: operation),
                  if (_simulation.canReconcile ||
                      operation?.result.unresolved == true)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.tonal(
                        onPressed: _simulation.canReconcile
                            ? _simulation.reconcile
                            : null,
                        child: const Text('查询结果'),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      FilledButton(
                        onPressed: _simulation.canSubmit
                            ? () => _compose(S86SimAction.placeMarket)
                            : null,
                        child: const Text('市价下单'),
                      ),
                      OutlinedButton(
                        onPressed: _simulation.canSubmit
                            ? () => _compose(S86SimAction.placePending)
                            : null,
                        child: const Text('新建挂单'),
                      ),
                      if (widget.delayNextConfirmation case final delay?)
                        TextButton(
                          onPressed: _simulation.canSubmit
                              ? () {
                                  delay(_simulation.account);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('下一次成交查询将模拟超时'),
                                    ),
                                  );
                                }
                              : null,
                          child: const Text('模拟确认超时'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _TradeSection(
                    title: '持仓',
                    empty: '暂无持仓',
                    rows: _simulation.portfolio.positions,
                    actions: const [
                      S86SimAction.amendProtection,
                      S86SimAction.closePosition,
                    ],
                    onAction: _simulation.canSubmit ? _compose : null,
                  ),
                  _TradeSection(
                    title: '挂单',
                    empty: '暂无挂单',
                    rows: _simulation.portfolio.pending,
                    actions: const [
                      S86SimAction.amendPending,
                      S86SimAction.cancelPending,
                    ],
                    onAction: _simulation.canSubmit ? _compose : null,
                  ),
                  _TradeSection(
                    title: '历史',
                    empty: '暂无历史记录',
                    rows: _simulation.portfolio.history,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _OperationStatus extends StatelessWidget {
  const _OperationStatus({required this.operation});

  final S86SimOperation operation;

  @override
  Widget build(BuildContext context) {
    final text = switch (operation.result.outcome) {
      S86SimOutcome.pending => '已受理，等待确认',
      S86SimOutcome.confirmed => '结果已确认',
      S86SimOutcome.rejected => '操作已拒绝',
      S86SimOutcome.unknown => '结果待确认',
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('${_actionLabel(operation.command.action)} · $text'),
      subtitle: operation.result.message.isEmpty
          ? null
          : Text(operation.result.message),
    );
  }
}

class _TradeSection extends StatelessWidget {
  const _TradeSection({
    required this.title,
    required this.empty,
    required this.rows,
    this.actions = const [],
    this.onAction,
  });

  final String title;
  final String empty;
  final List<S86SimTrade> rows;
  final List<S86SimAction> actions;
  final void Function(S86SimAction, S86SimTrade)? onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(empty),
          ),
        for (final row in rows)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              '${row.symbol} · ${_sideLabel(row.side)} · ${row.lots} 手',
            ),
            subtitle: Text(
              '#${row.id}　${row.price}${_historyLabel(row.status)}',
            ),
            trailing: actions.isEmpty
                ? null
                : PopupMenuButton<S86SimAction>(
                    tooltip: '操作 ${row.id}',
                    enabled: onAction != null,
                    onSelected: (action) => onAction?.call(action, row),
                    itemBuilder: (context) => [
                      for (final action in actions)
                        PopupMenuItem(
                          value: action,
                          child: Text(_actionLabel(action)),
                        ),
                    ],
                  ),
          ),
      ],
    ),
  );
}

String _historyLabel(String status) => switch (status) {
  'closed' => ' · 已平仓',
  'cancelled' || 'canceled' || 'deleted' => ' · 已撤单',
  'filled' => ' · 已成交',
  _ => '',
};

String _sideLabel(S86SimSide side) => side == S86SimSide.buy ? '买入' : '卖出';

String _actionLabel(S86SimAction action) => switch (action) {
  S86SimAction.placeMarket => '市价下单',
  S86SimAction.placePending => '建立挂单',
  S86SimAction.amendPending => '修改挂单',
  S86SimAction.amendProtection => '修改止盈止损',
  S86SimAction.cancelPending => '撤单',
  S86SimAction.closePosition => '平仓',
};

class _SimulationOrderDialog extends StatefulWidget {
  const _SimulationOrderDialog({required this.action, this.target});

  final S86SimAction action;
  final S86SimTrade? target;

  @override
  State<_SimulationOrderDialog> createState() => _SimulationOrderDialogState();
}

class _SimulationOrderDialogState extends State<_SimulationOrderDialog> {
  late S86SimSide _side = widget.target?.side ?? S86SimSide.buy;
  late S86SimPendingKind _pendingKind =
      widget.target?.pendingKind ?? S86SimPendingKind.limit;
  late final _lots = TextEditingController(text: widget.target?.lots ?? '0.01');
  late final _price = TextEditingController(
    text: widget.target?.price ?? '1.08000',
  );
  late final _takeProfit = TextEditingController(
    text: widget.target?.takeProfit ?? '0',
  );
  late final _stopLoss = TextEditingController(
    text: widget.target?.stopLoss ?? '0',
  );
  String? _error;
  bool _submitted = false;

  bool get _market => widget.action == S86SimAction.placeMarket;
  bool get _newPending => widget.action == S86SimAction.placePending;
  bool get _pending =>
      _newPending || widget.action == S86SimAction.amendPending;
  bool get _closing => widget.action == S86SimAction.closePosition;

  @override
  void dispose() {
    _lots.dispose();
    _price.dispose();
    _takeProfit.dispose();
    _stopLoss.dispose();
    super.dispose();
  }

  void _submit() {
    if (_submitted) return;
    final useAsk = _closing
        ? _side == S86SimSide.sell
        : _side == S86SimSide.buy;
    final command = S86SimCommand(
      action: widget.action,
      targetId: widget.target?.id,
      symbol: widget.target?.symbol ?? 'EURUSD',
      side: _side,
      lots: _lots.text.trim(),
      price: _market || _closing
          ? (useAsk ? '1.08430' : '1.08420')
          : _price.text.trim(),
      takeProfit: _takeProfit.text.trim(),
      stopLoss: _stopLoss.text.trim(),
      expireTime:
          widget.target?.expireTime ??
          (_newPending
              ? DateTime.now()
                        .add(const Duration(days: 1))
                        .millisecondsSinceEpoch ~/
                    1000
              : 0),
      pendingKind: _pendingKind,
    );
    final error = command.validate();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    _submitted = true;
    Navigator.of(context).pop(command);
  }

  Widget _field(String label, TextEditingController controller) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_actionLabel(widget.action)),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.target == null
              ? 'EURUSD'
              : '${widget.target!.symbol}　#${widget.target!.id}',
        ),
        if (_market || _newPending) ...[
          Wrap(
            spacing: 8,
            children: [
              for (final side in S86SimSide.values)
                ChoiceChip(
                  label: Text(_sideLabel(side)),
                  selected: _side == side,
                  onSelected: (_) => setState(() => _side = side),
                ),
            ],
          ),
          _field('手数', _lots),
        ],
        if (_newPending)
          Wrap(
            spacing: 8,
            children: [
              for (final kind in S86SimPendingKind.values)
                ChoiceChip(
                  label: Text(kind == S86SimPendingKind.limit ? '限价' : '止损挂单'),
                  selected: _pendingKind == kind,
                  onSelected: (_) => setState(() => _pendingKind = kind),
                ),
            ],
          ),
        if (_pending) _field('挂单价格', _price),
        if (_newPending) const Text('有效期 24 小时'),
        if (_pending ||
            _market ||
            widget.action == S86SimAction.amendProtection) ...[
          _field('止盈（0 表示关闭）', _takeProfit),
          _field('止损（0 表示关闭）', _stopLoss),
        ],
        if (_closing) Text('平掉 ${widget.target!.lots} 手'),
        if (_error case final String error)
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('返回'),
      ),
      FilledButton(onPressed: _submit, child: const Text('提交模拟操作')),
    ],
  );
}
