import 'dart:async';

import 'package:flutter/material.dart';

import 's86_funding_controller.dart';
import 's86_funding_data.dart';

typedef S86OpenCheckout =
    Future<void> Function(
      BuildContext context,
      Uri url,
      bool Function(Uri uri) acceptReturn,
    );

class S86FundingScreen extends StatefulWidget {
  const S86FundingScreen({
    super.key,
    required this.controller,
    required S86OpenCheckout openCheckout,
    required this.pickImage,
    this.hashFundsPassword,
    this.fixture = false,
    this.afterReturn,
    this.approveFixture,
    this.settleFixture,
  }) : _openCheckout = openCheckout;

  S86FundingScreen.identityOnly({
    super.key,
    required this.controller,
    required this.pickImage,
  }) : _openCheckout = null,
       hashFundsPassword = null,
       fixture = false,
       afterReturn = null,
       approveFixture = null,
       settleFixture = null {
    if (!controller.identityOnlyMode) {
      throw ArgumentError('An identity-only controller is required.');
    }
  }

  final S86FundingController controller;
  final S86OpenCheckout? _openCheckout;
  S86OpenCheckout get openCheckout =>
      _openCheckout ?? (throw StateError('Checkout is unavailable.'));
  final S86FundingImagePicker pickImage;
  final String Function(String)? hashFundsPassword;
  final bool fixture;
  final ValueChanged<Uri>? afterReturn;
  final VoidCallback? approveFixture;
  final VoidCallback? settleFixture;

  @override
  State<S86FundingScreen> createState() => _S86FundingScreenState();
}

class _S86FundingScreenState extends State<S86FundingScreen> {
  final _name = TextEditingController();
  final _number = TextEditingController();
  final _amount = TextEditingController();
  S86FundingOperation _operation = S86FundingOperation.identity;
  S86FundingImage? _image;
  DateTime? _expiry;
  String? _methodId;
  bool _openingExtra = false;
  Route<dynamic>? _dialogRoute;

  S86FundingController get _funding => widget.controller;
  bool get _fixture => !_funding.identityOnlyMode && widget.fixture;

  @override
  void initState() {
    super.initState();
    _funding.addListener(_ownerChanged);
    unawaited(_funding.load());
  }

  void _ownerChanged() {
    if (_funding.current) return;
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    final dialog = _dialogRoute;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !navigator.mounted) return;
      _clearDocument();
      if (dialog != null && dialog.isActive) navigator.removeRoute(dialog);
      if (route != null && route.isActive) navigator.removeRoute(route);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _clearDocument() {
    _name.clear();
    _number.clear();
    if (_image case final S86FundingImage image) _clearImage(image);
    _image = null;
    _expiry = null;
  }

  static void _clearImage(S86FundingImage image) =>
      image.bytes.fillRange(0, image.bytes.length, 0);

  @override
  void dispose() {
    _funding.removeListener(_ownerChanged);
    _clearDocument();
    _name.dispose();
    _number.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _switch(S86FundingOperation operation) async {
    if (_funding.identityOnlyMode ||
        _funding.busy ||
        _openingExtra ||
        operation == _operation) {
      return;
    }
    setState(() {
      _clearDocument();
      _amount.clear();
      _methodId = null;
      _operation = operation;
    });
    await _funding.loadMethods(operation);
  }

  Future<T?> _modal<T>(
    Future<T?> Function() action, {
    void Function(T value)? discard,
  }) async {
    if (_openingExtra || !_funding.current) return null;
    setState(() => _openingExtra = true);
    try {
      final result = await action();
      if (mounted && _funding.current) return result;
      if (result != null) discard?.call(result);
      return null;
    } finally {
      if (mounted) setState(() => _openingExtra = false);
    }
  }

  Future<T?> _dialog<T>(WidgetBuilder builder) {
    return _modal(() async {
      final route = DialogRoute<T>(context: context, builder: builder);
      _dialogRoute = route;
      try {
        return await Navigator.of(context).push<T>(route);
      } finally {
        if (identical(_dialogRoute, route)) _dialogRoute = null;
      }
    });
  }

  Future<void> _pick() async {
    try {
      final image = await _modal(widget.pickImage, discard: _clearImage);
      if (image == null) return;
      if (!mounted || !_funding.current) {
        _clearImage(image);
        return;
      }
      setState(() {
        if (_image case final S86FundingImage previous) _clearImage(previous);
        _image = image;
      });
    } catch (_) {
      if (!mounted || !_funding.current) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法读取所选图片')));
    }
  }

  Future<void> _pickExpiry() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final expiry = await _dialog<DateTime>(
      (_) => DatePickerDialog(
        firstDate: today.add(const Duration(days: 1)),
        lastDate: DateTime(today.year + 30),
        initialDate:
            _expiry ?? DateTime(today.year + 1, today.month, today.day),
      ),
    );
    if (mounted && expiry != null) setState(() => _expiry = expiry);
  }

  Future<void> _submitDocument() async {
    final image = _image;
    final expiry = _expiry;
    final name = _name.text;
    final number = _number.text;
    if (image == null || expiry == null) return;
    final allowed = await _dialog<bool>(
      (context) => AlertDialog(
        title: const Text('确认提交实名资料'),
        content: Text(
          _fixture
              ? '请使用合成样例。资料只在本次本地演练中处理。'
              : '姓名、护照号码、有效期及所选照片将发送至当前配置的 S86 服务，用于实名审核。应用会临时处理所选照片，仅保留核对操作所需的记录。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('提交审核'),
          ),
        ],
      ),
    );
    if (!mounted ||
        allowed != true ||
        !_funding.current ||
        !identical(image, _image) ||
        expiry != _expiry ||
        name != _name.text ||
        number != _number.text) {
      return;
    }
    await _funding.submitPassport(
      name: name,
      number: number,
      image: image,
      expiry: expiry,
    );
    if (!mounted) return;
    if (!_funding.current ||
        _funding.pending != null ||
        _funding.identity != S86IdentityStatus.unsubmitted) {
      setState(_clearDocument);
    }
  }

  Future<void> _syncIdentity() async {
    await _funding.recheck();
    if (mounted && _funding.current) await _refresh();
  }

  Future<void> _refresh() async {
    await _funding.load();
    if (mounted && !_funding.identityOnlyMode) {
      await _funding.loadMethods(_operation);
    }
  }

  Future<void> _openPayment(Uri url) async {
    if (_funding.identityOnlyMode) return;
    try {
      await _modal(() async {
        await widget.openCheckout(context, url, (uri) {
          if (!_funding.consumeReturn(uri)) return false;
          widget.afterReturn?.call(uri);
          unawaited(_funding.recheck());
          return true;
        });
        return null;
      });
    } catch (_) {
      if (!mounted || !_funding.current) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('当前环境无法打开支付页，可查询订单结果')));
    }
  }

  Future<void> _confirmQuote(S86FundingQuote quote) async {
    if (!_matchesInput(quote) || _openingExtra) return;
    final require = await _funding.requiresFundsPassword(quote);
    if (!mounted || require == null || !_funding.current) return;
    final hashed = await _dialog<String>(
      (_) => _ConfirmQuoteDialog(
        quote: quote,
        requiresPassword: require,
        hashPassword: widget.hashFundsPassword,
      ),
    );
    if (!mounted || hashed == null || !_matchesInput(quote)) return;
    await _funding.submitQuote(
      quote,
      hashedPassword: hashed.isEmpty ? null : hashed,
    );
    if (!mounted) return;
    if (_funding.checkout case final Uri url) await _openPayment(url);
  }

  bool _matchesInput(S86FundingQuote quote) =>
      quote.operation == _operation &&
      quote.methodId == _methodId &&
      quote.input == _amount.text.trim();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _funding,
    builder: (context, child) {
      final active = _funding.current && !_funding.busy && !_openingExtra;
      final ready = active && _funding.canSubmit;
      final identityOnly = _funding.identityOnlyMode;
      return Scaffold(
        appBar: AppBar(
          title: Text(
            identityOnly ? '实名认证' : (_fixture ? '实名与资金演练' : '实名与资金联调'),
          ),
          actions: [
            IconButton(
              tooltip: '刷新资料',
              onPressed: active ? _refresh : null,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (_fixture) const Text('请使用合成资料。演练不产生真实资金或实名记录。'),
              if (_funding.busy) const LinearProgressIndicator(),
              if (_funding.error case final String message)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    message,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (_funding.result case final S86FundingResult result)
                _resultCard(result, active),
              if (_funding.loaded) ...[
                if (!identityOnly) ...[
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final operation in S86FundingOperation.values)
                        ChoiceChip(
                          label: Text(_title(operation)),
                          selected: _operation == operation,
                          onSelected: active ? (_) => _switch(operation) : null,
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                if (identityOnly || _operation == S86FundingOperation.identity)
                  ..._identityForm(ready)
                else
                  ..._fundingForm(ready),
              ],
            ],
          ),
        ),
      );
    },
  );

  Widget _resultCard(S86FundingResult result, bool active) {
    final pending = _funding.pending;
    final title = _funding.lastOperation == null
        ? ''
        : _title(_funding.lastOperation!);
    final text = switch (result) {
      S86FundingResult.checking => '正在提交',
      S86FundingResult.pending => title == '实名' ? '审核中' : '已受理，等待确认',
      S86FundingResult.completed => '已确认完成',
      S86FundingResult.rejected => '未通过或已取消',
      S86FundingResult.unknown => '结果暂未确认',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$title · $text'),
            if (_funding.lastReference case final String reference
                when !_funding.identityOnlyMode)
              Text('订单 $reference'),
            if (pending != null)
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: active ? _funding.recheck : null,
                    child: const Text('查询结果'),
                  ),
                  if (_funding.checkout case final Uri checkout
                      when !_funding.identityOnlyMode)
                    OutlinedButton(
                      onPressed: active ? () => _openPayment(checkout) : null,
                      child: const Text('继续支付'),
                    ),
                  if (_fixture &&
                      pending.operation == S86FundingOperation.identity &&
                      widget.approveFixture != null)
                    OutlinedButton(
                      onPressed: active
                          ? () {
                              widget.approveFixture!();
                              unawaited(_syncIdentity());
                            }
                          : null,
                      child: const Text('模拟审核通过'),
                    ),
                  if (_fixture &&
                      pending.operation == S86FundingOperation.withdrawal &&
                      widget.settleFixture != null)
                    OutlinedButton(
                      onPressed: active
                          ? () {
                              widget.settleFixture!();
                              unawaited(_funding.recheck());
                            }
                          : null,
                      child: const Text('模拟出金到账'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _identityForm(bool enabled) {
    final status = switch (_funding.identity) {
      S86IdentityStatus.unsubmitted => '待提交',
      S86IdentityStatus.reviewing => '审核中',
      S86IdentityStatus.verified => '已通过',
      S86IdentityStatus.rejected => '未通过',
      S86IdentityStatus.unavailable => '暂无法确认',
    };
    return [
      Text('实名状态 · $status'),
      if (_funding.passportAvailable) ...[
        const SizedBox(height: 12),
        TextField(
          controller: _name,
          enabled: enabled,
          decoration: const InputDecoration(labelText: '护照姓名'),
        ),
        TextField(
          controller: _number,
          enabled: enabled,
          enableSuggestions: false,
          autocorrect: false,
          decoration: const InputDecoration(labelText: '护照号码'),
        ),
        OutlinedButton(
          onPressed: enabled ? _pick : null,
          child: Text(_image == null ? '选择护照照片' : '已选择照片，点击更换'),
        ),
        OutlinedButton(
          onPressed: enabled ? _pickExpiry : null,
          child: Text(
            _expiry == null
                ? '选择证件有效期'
                : MaterialLocalizations.of(context).formatMediumDate(_expiry!),
          ),
        ),
        FilledButton(
          onPressed: enabled && _image != null && _expiry != null
              ? _submitDocument
              : null,
          child: const Text('继续实名'),
        ),
      ],
    ];
  }

  List<Widget> _fundingForm(bool enabled) {
    final deposit = _operation == S86FundingOperation.deposit;
    final available = deposit
        ? _funding.depositAvailable
        : _funding.withdrawalAvailable;
    if (!available) return [Text('当前账户未获${_title(_operation)}权限，请核对实名状态。')];
    final methods = deposit
        ? _funding.channels.map(
            (item) => (id: item.id, label: '${item.label} · ${item.currency}'),
          )
        : _funding.banks;
    final quote = _funding.quote;
    final hasQuote = quote != null && _matchesInput(quote);
    return [
      if (methods.isEmpty) const Text('当前没有可用方式，请刷新资料。'),
      if (methods.isNotEmpty)
        DropdownButtonFormField<String>(
          key: ValueKey(_operation),
          initialValue: methods.any((item) => item.id == _methodId)
              ? _methodId
              : null,
          isExpanded: true,
          decoration: InputDecoration(labelText: deposit ? '入金渠道' : '已绑定银行卡'),
          items: [
            for (final item in methods)
              DropdownMenuItem(value: item.id, child: Text(item.label)),
          ],
          onChanged: enabled
              ? (value) => setState(() => _methodId = value)
              : null,
        ),
      TextField(
        controller: _amount,
        enabled: enabled && methods.isNotEmpty,
        onChanged: (_) => setState(() {}),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: deposit ? '支付金额' : '收款金额'),
      ),
      OutlinedButton(
        onPressed:
            enabled && _methodId != null && _amount.text.trim().isNotEmpty
            ? () => _funding.requestQuote(_operation, _methodId!, _amount.text)
            : null,
        child: const Text('查看报价'),
      ),
      if (hasQuote) ...[
        Text(_quoteText(quote)),
        FilledButton(
          onPressed: enabled ? () => _confirmQuote(quote) : null,
          child: Text(deposit ? '确认入金' : '确认出金'),
        ),
      ],
    ];
  }
}

String _quoteText(S86FundingQuote quote) {
  final account = '${quote.accountAmount} ${quote.accountCurrency}';
  final input = '${quote.input} ${quote.inputCurrency}';
  return quote.operation == S86FundingOperation.deposit
      ? '支付 $input，预计到账 $account'
      : '预计扣减 $account，收款 $input';
}

String _title(S86FundingOperation operation) => switch (operation) {
  S86FundingOperation.identity => '实名',
  S86FundingOperation.deposit => '入金',
  S86FundingOperation.withdrawal => '出金',
};

class _ConfirmQuoteDialog extends StatefulWidget {
  const _ConfirmQuoteDialog({
    required this.quote,
    required this.requiresPassword,
    required this.hashPassword,
  });

  final S86FundingQuote quote;
  final bool requiresPassword;
  final String Function(String)? hashPassword;

  @override
  State<_ConfirmQuoteDialog> createState() => _ConfirmQuoteDialogState();
}

class _ConfirmQuoteDialogState extends State<_ConfirmQuoteDialog> {
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.clear();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canConfirm =
        !widget.requiresPassword ||
        (widget.hashPassword != null && _password.text.isNotEmpty);
    return AlertDialog(
      title: Text('确认${_title(widget.quote.operation)}金额'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_quoteText(widget.quote)),
          if (widget.requiresPassword)
            TextField(
              controller: _password,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: '资金密码'),
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: canConfirm
              ? () => Navigator.pop(
                  context,
                  widget.requiresPassword
                      ? widget.hashPassword!(_password.text)
                      : '',
                )
              : null,
          child: const Text('提交'),
        ),
      ],
    );
  }
}
