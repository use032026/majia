import 'dart:async';

import 'package:flutter/material.dart';
import 'package:s86_market/src/account/s86_account_controller.dart';
import 'package:s86_market/src/account/s86_account_data.dart';

/// The host owns the private session; this route activates its read views.
class S86AccountScreen extends StatefulWidget {
  const S86AccountScreen({
    super.key,
    required this.controller,
    this.openFunding,
    this.openIdentityVerification,
  });

  final S86AccountController controller;
  final VoidCallback? openFunding;
  final VoidCallback? openIdentityVerification;

  @override
  State<S86AccountScreen> createState() => _S86AccountScreenState();
}

class _S86AccountScreenState extends State<S86AccountScreen>
    with WidgetsBindingObserver {
  final _form = GlobalKey<FormState>();
  final _identifier = TextEditingController();
  final _password = TextEditingController();
  final _dialingCode = TextEditingController();
  S86LoginKind _loginKind = S86LoginKind.email;
  bool? _remember;
  bool _showHistory = false;

  S86AccountController get _account => widget.controller;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    final state = binding.lifecycleState;
    _account.setActive(state == null || state == AppLifecycleState.resumed);
    unawaited(_account.initialize());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _account.setActive(state == AppLifecycleState.resumed);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _account.setActive(false);
    _identifier.dispose();
    _password.dispose();
    _dialingCode.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    if (_account.busy || !(_form.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    final login = S86Login(
      kind: _loginKind,
      identifier: _identifier.text,
      password: _password.text,
      dialingCode: _dialingCode.text,
    );
    _password.clear();
    await _account.signIn(
      login,
      rememberSession: _remember ?? _account.rememberSession,
    );
  }

  void _setKind(S86LoginKind kind) {
    if (kind == _loginKind) return;
    _identifier.clear();
    _password.clear();
    setState(() => _loginKind = kind);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _account,
    builder: (context, _) {
      final session = _account.session;
      return Scaffold(
        appBar: AppBar(
          title: const Text('S86 账户'),
          actions: [
            if (session != null)
              IconButton(
                onPressed: _account.busy ? null : _account.refresh,
                tooltip: '刷新订单',
                icon: const Icon(Icons.refresh),
              ),
            if (session != null)
              TextButton(
                onPressed: _account.busy ? null : _account.signOut,
                child: const Text('退出登录'),
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                children: [
                  if (_account.busy) const LinearProgressIndicator(),
                  if (_account.error case final String error)
                    _Message(error: error),
                  if (session != null &&
                      widget.openIdentityVerification != null)
                    OutlinedButton(
                      key: const Key('s86-open-identity-verification'),
                      onPressed: _account.busy
                          ? null
                          : widget.openIdentityVerification,
                      child: Text(
                        Localizations.localeOf(context).languageCode == 'zh'
                            ? '实名认证'
                            : 'Identity verification',
                      ),
                    ),
                  if (session != null && widget.openFunding != null)
                    OutlinedButton(
                      onPressed: _account.busy ? null : widget.openFunding,
                      child: const Text('实名与资金联调'),
                    ),
                  if (session == null) _loginForm() else ..._portfolio(session),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _loginForm() {
    final busy = _account.busy;
    final phone = _loginKind == S86LoginKind.phone;
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              for (final kind in S86LoginKind.values)
                ChoiceChip(
                  label: Text(_loginLabel(kind)),
                  selected: kind == _loginKind,
                  onSelected: busy ? null : (_) => _setKind(kind),
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (phone) ...[
            TextFormField(
              controller: _dialingCode,
              enabled: !busy,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: '电话区号',
                border: OutlineInputBorder(),
              ),
              validator: (value) =>
                  RegExp(r'^\+?\d{1,4}$').hasMatch(value?.trim() ?? '')
                  ? null
                  : '请输入电话区号',
            ),
            const SizedBox(height: 12),
          ],
          TextFormField(
            controller: _identifier,
            enabled: !busy,
            keyboardType: switch (_loginKind) {
              S86LoginKind.email => TextInputType.emailAddress,
              S86LoginKind.phone => TextInputType.phone,
              S86LoginKind.customerNumber => TextInputType.text,
            },
            textInputAction: TextInputAction.next,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: _loginLabel(_loginKind),
              border: const OutlineInputBorder(),
            ),
            validator: (value) =>
                (value?.trim().isEmpty ?? true) ? '请输入登录账号' : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _password,
            enabled: !busy,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _signIn(),
            decoration: const InputDecoration(
              labelText: '密码',
              border: OutlineInputBorder(),
            ),
            validator: (value) => (value?.isEmpty ?? true) ? '请输入密码' : null,
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('在此设备记住会话'),
            value: _remember ?? _account.rememberSession,
            onChanged: busy
                ? null
                : (value) => setState(() => _remember = value),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              onPressed: busy ? null : _signIn,
              child: const Text('登录'),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _portfolio(S86Session session) {
    final accounts = _account.accounts;
    final selected = accounts.where(session.matches).firstOrNull;
    final orders = _showHistory ? _account.history : _account.positions;
    final loading = _showHistory
        ? _account.historyLoading
        : _account.positionsLoading;
    final error = _showHistory
        ? _account.historyError
        : _account.positionsError;
    final more = _showHistory
        ? _account.hasMoreHistory
        : _account.hasMorePositions;
    return [
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(
          selected == null ? session.accountId : _accountLabel(selected),
        ),
        subtitle: Text(session.platform),
        trailing: PopupMenuButton<S86Account>(
          enabled: !_account.busy && accounts.length > 1,
          tooltip: '切换账户',
          onSelected: _account.switchAccount,
          itemBuilder: (context) => [
            for (final account in accounts)
              PopupMenuItem(
                value: account,
                enabled: !session.matches(account),
                child: Text(_accountLabel(account)),
              ),
          ],
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Text('切换账户'),
          ),
        ),
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        children: [
          ChoiceChip(
            label: const Text('持仓'),
            selected: !_showHistory,
            onSelected: (_) => setState(() => _showHistory = false),
          ),
          ChoiceChip(
            label: const Text('历史订单'),
            selected: _showHistory,
            onSelected: (_) => setState(() => _showHistory = true),
          ),
        ],
      ),
      const SizedBox(height: 12),
      if (loading) const LinearProgressIndicator(),
      if (error != null) _Message(error: error, retry: _account.refresh),
      if (!loading && !_account.busy && error == null && orders.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(_showHistory ? '暂无历史订单' : '暂无持仓'),
        ),
      for (final order in orders)
        _OrderRow(order: order, history: _showHistory),
      if (more)
        Align(
          child: TextButton(
            onPressed: loading || _account.busy
                ? null
                : _showHistory
                ? _account.loadMoreHistory
                : _account.loadMorePositions,
            child: const Text('加载更多'),
          ),
        ),
    ];
  }
}

String _loginLabel(S86LoginKind kind) => switch (kind) {
  S86LoginKind.email => '邮箱',
  S86LoginKind.phone => '手机号',
  S86LoginKind.customerNumber => '交易账号',
};

String _accountLabel(S86Account account) =>
    account.name.isEmpty || account.name == account.id
    ? account.id
    : '${account.name} · ${account.id}';

class _OrderRow extends StatelessWidget {
  const _OrderRow({required this.order, required this.history});

  final S86Order order;
  final bool history;

  @override
  Widget build(BuildContext context) {
    final labels = MaterialLocalizations.of(context);
    final direction = switch (order.direction) {
      0 => '买入',
      1 => '卖出',
      _ => null,
    };
    final time = (history ? order.closedAt ?? order.openedAt : order.openedAt)
        ?.toLocal();
    final lastPrice = history ? order.closePrice : order.currentPrice;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                children: [
                  Text(
                    order.symbol,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (direction != null) Text(direction),
                  if (order.lots case final String lots) Text('$lots 手'),
                ],
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  if (order.openPrice case final String price)
                    Text('开仓价 $price'),
                  if (lastPrice != null)
                    Text(history ? '平仓价 $lastPrice' : '当前价 $lastPrice'),
                  if (order.profit case final String profit) Text('盈亏 $profit'),
                ],
              ),
              if (time != null)
                Text(
                  '${labels.formatCompactDate(time)} ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(time))}',
                ),
              if (order.id.isNotEmpty)
                Text(
                  '订单 ${order.id}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.error, this.retry});

  final String error;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(
      error,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
    trailing: retry == null
        ? null
        : TextButton(onPressed: retry, child: const Text('重试')),
  );
}
