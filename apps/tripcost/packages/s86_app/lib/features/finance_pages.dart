import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart'
    show
        CupertinoDatePicker,
        CupertinoDatePickerMode,
        CupertinoLocalizations,
        CupertinoTextThemeData,
        CupertinoTheme,
        CupertinoThemeData,
        DatePickerDateOrder,
        DefaultCupertinoLocalizations;
import 'package:flutter/foundation.dart'
    show SynchronousFuture, defaultTargetPlatform, kIsWeb, mapEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/api_client.dart';
import '../core/app_state.dart';
import '../core/gts2_trade_session.dart';
import '../core/terminal_entry_rules.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/file_upload.dart';
import '../core/owned_image_file.dart';
import 'bonus_settlement.dart';
import 'captcha_sheet.dart';
import 'external_page.dart';
import 'funding_kyc.dart';
import 'home_activity_host.dart' show canShowHomeActivity;
import 'identity_page.dart' show openIdentityFromAuthenticationCenter;
import 'trade_pages.dart' show Mt5AccountMetricsScope;
import '../core/app_scope.dart';
import '../widgets/account_safety_sheet.dart';
import '../widgets/s86_widgets.dart';

// 资金流水的三个滚轮沿用 H5 的数字年、月、日。
class _FlowDateLabels extends DefaultCupertinoLocalizations {
  const _FlowDateLabels();

  @override
  String datePickerMonth(int monthIndex) =>
      monthIndex.toString().padLeft(2, '0');

  @override
  String datePickerDayOfMonth(int dayIndex, [int? weekDay]) =>
      dayIndex.toString().padLeft(2, '0');
}

class _FlowDateLabelsDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const _FlowDateLabelsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<CupertinoLocalizations> load(Locale locale) =>
      SynchronousFuture(const _FlowDateLabels());

  @override
  bool shouldReload(_FlowDateLabelsDelegate old) => false;
}

typedef _FinanceOwner = ({
  AppState scope,
  Object api,
  String environment,
  String user,
  int generation,
  int line,
});

_FinanceOwner _financeOwner(BuildContext context) =>
    _financeAppOwner(AppScope.of(context));

_FinanceOwner _financeAppOwner(AppState app) => (
  scope: app,
  api: app.api,
  environment: '${app.runtime.apiBaseUrl}|${app.runtime.packageName}',
  user: app.api.userId,
  generation: app.api.sessionGeneration,
  line: app.api.accessLineGeneration,
);

class _WithdrawalEmptyBorder extends CustomPainter {
  const _WithdrawalEmptyBorder(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final border = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(.5),
          const Radius.circular(8),
        ),
      );
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final edge in border.computeMetrics()) {
      for (var offset = 0.0; offset < edge.length; offset += 7) {
        canvas.drawPath(
          edge.extractPath(offset, math.min(offset + 4, edge.length)),
          stroke,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_WithdrawalEmptyBorder oldDelegate) =>
      color != oldDelegate.color;
}

String money(dynamic value) {
  final number = num.tryParse('$value');
  return number == null
      ? '— —'
      : NumberFormat('#,##0.00', 'en_US').format(number);
}

class FinancePage extends StatefulWidget {
  const FinancePage({
    super.key,
    required this.path,
    this.metricsSessionFactory,
  });
  final String path;
  final Gts2TradeSession Function(AppState)? metricsSessionFactory;
  @override
  State<FinancePage> createState() => _FinancePageState();
}

class _FinancePageState extends State<FinancePage> {
  bool loading = true;
  String? error;
  bool visible = false;
  bool get deposit =>
      widget.path.contains('diposit') || widget.path.contains('deposit');
  bool get withdraw => widget.path.contains('withdraw');
  bool get transfer => widget.path.contains('transfer');
  bool get accountDetail =>
      widget.path.contains('/info2') ||
      widget.path.endsWith('/info') ||
      widget.path.endsWith('/list') ||
      widget.path.endsWith('/detail');
  @override
  void initState() {
    super.initState();
    if (!(deposit || withdraw || transfer || accountDetail)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => load());
    }
  }

  Future<void> load() async {
    if (!mounted) return;
    setState(() {
      loading = true;
      error = null;
    });
    final app = AppScope.of(context);
    try {
      await app.refreshUser(allowMissingAccount: true);
      if (!mounted) return;
    } catch (failure) {
      error = '$failure';
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) {
    if (deposit || withdraw || transfer) {
      return _FundingOperationPage(path: widget.path);
    }
    if (accountDetail) {
      return widget.path.endsWith('/detail')
          ? _AssetFlowDetailPage(bordered: !widget.path.contains('/info2'))
          : _AssetAccountPage(
              flowOnly: widget.path.endsWith('/list'),
              legacy: !widget.path.contains('/info2'),
              metricsSessionFactory: widget.metricsSessionFactory,
            );
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      children: [
        Positioned.fill(
          child: ColoredBox(
            color: configuredColor(context, 'var(--color-bg-2)'),
          ),
        ),
        if (!dark)
          Positioned(
            top: -28,
            left: 0,
            right: 0,
            child: S86Image(
              'assets/images/profile/wallet_bg.png',
              height: 355,
              fit: BoxFit.fill,
            ),
          ),
        Scaffold(
          backgroundColor: dark ? Colors.black : Colors.transparent,
          appBar: AppBar(
            title: Text(
              AppScope.of(context).t('wallet_assets'),
              style: const TextStyle(color: Colors.white),
            ),
            backgroundColor: Colors.transparent,
            foregroundColor: Colors.white,
            actions: [
              IconButton(
                onPressed: () => openLink(context, '/mine/service'),
                icon: const S86Image(
                  'assets/images/profile/service_white.svg',
                  width: 24,
                  height: 24,
                ),
              ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: loading
                ? const LoadingView()
                : error != null
                ? ErrorView(message: error!, onRetry: load)
                : RefreshIndicator(onRefresh: load, child: _wallet()),
          ),
        ),
      ],
    );
  }

  Widget _wallet() {
    final app = AppScope.of(context), t = app.t;
    final wallet = asMaps(app.wallet['Wallet']).firstOrNull;
    final accounts = asMaps(app.wallet['TransAccount']);
    final real =
        accounts.where((a) => textValue(a['type']) == '0').firstOrNull ??
        accounts.where((a) => textValue(a['type']) == '4').firstOrNull;
    final secondary = configuredColor(context, 'var(--color-text-3)');
    final divider = configuredColor(context, 'var(--color-text-4)');
    final foreground = configuredColor(context, 'var(--color-text)');
    final total = num.tryParse(textValue(app.wallet['total_amount_usd']));
    final local = textValue(app.wallet['total_local_amount']);
    final currency = textValue(app.wallet['local_currency']);
    const missing = '— —';

    Widget metric(
      String label,
      String amount, {
      required CrossAxisAlignment alignment,
      bool separated = true,
      Color? color,
    }) => Container(
      decoration: separated
          ? BoxDecoration(
              border: Border(right: BorderSide(color: divider, width: .5)),
            )
          : null,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        crossAxisAlignment: alignment,
        children: [
          Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: secondary),
          ),
          Text(
            amount,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: color ?? foreground,
              fontWeight: separated ? null : FontWeight.w500,
            ),
          ),
        ],
      ),
    );

    Widget accountCard(Map<String, dynamic> account, bool wallet) {
      final profit = account['profit'] ?? account['float_profit'];
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Material(
          color: configuredColor(context, 'var(--color-bg)'),
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            key: ValueKey(
              'wallet-summary-${wallet ? 'wallet' : 'real'}-${account['id']}',
            ),
            borderRadius: BorderRadius.circular(16),
            onTap: () => openLink(
              context,
              '/mine/wallet/info',
              params: {
                'kind': wallet ? 'wallet' : 'real',
                'type': wallet ? 'wallet' : 'real',
                'walletId': account['id'],
                if (!wallet) 'accountType': account['type'],
                if (!wallet) 'platform': account['platform'],
              },
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(15, 10, 13, wallet ? 20 : 10),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                t(wallet ? 'my_wallet' : 'real_account_title'),
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const Icon(
                              Icons.chevron_right,
                              size: 14,
                              color: Color(0xffcccccc),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          textValue(account['id']),
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: secondary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 9),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      S86Image(
                        wallet
                            ? 'assets/images/profile/wallet.svg'
                            : 'assets/images/profile/account_0.svg',
                        width: 32,
                        height: 32,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              t('balance'),
                              style: TextStyle(
                                fontSize: wallet ? 10 : 12,
                                height: 1,
                                color: secondary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              textValue(account['balance'], missing),
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                height: 1,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (!wallet) ...[
                    const SizedBox(height: 11),
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: metric(
                              t('net_worth'),
                              textValue(account['equity'], missing),
                              alignment: CrossAxisAlignment.start,
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: metric(
                              t('free_margin'),
                              _walletMarginText(account['margin_free']),
                              alignment: CrossAxisAlignment.center,
                            ),
                          ),
                          Expanded(
                            child: metric(
                              t('total_profit_and_loss'),
                              textValue(profit, missing),
                              alignment: CrossAxisAlignment.end,
                              separated: false,
                              color: switch (_financialNumber(profit)) {
                                final value? when value.isFinite && value > 0 =>
                                  configuredColor(context, 'var(--color-up)'),
                                final value? when value.isFinite && value < 0 =>
                                  configuredColor(context, 'var(--color-down)'),
                                _ => const Color(0xff9a9da2),
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(30, 20, 30, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    t('total_assets_title'),
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0x80ffffff),
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    key: const ValueKey('wallet-total-visibility'),
                    onTap: () => setState(() => visible = !visible),
                    child: S86Image(
                      visible
                          ? 'assets/images/profile/view.svg'
                          : 'assets/images/profile/no_view.svg',
                      width: visible ? 24 : 26,
                      height: visible ? 24 : 26,
                    ),
                  ),
                ],
              ),
              if (!visible)
                const Text(
                  '* * * *',
                  style: TextStyle(color: Colors.white, fontSize: 16),
                )
              else
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: 10,
                  children: [
                    Text(
                      total != null && total.isFinite
                          ? total.toStringAsFixed(2)
                          : missing,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (local.isNotEmpty)
                      Text(
                        '≈ $local${currency.isEmpty ? '' : ' ($currency)'}',
                        style: const TextStyle(
                          fontSize: 10,
                          color: Color(0x80ffffff),
                        ),
                      ),
                  ],
                ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final action in [
                    ('deposit', 'diposit', '/mine/wallet/diposit'),
                    ('withdrawal', 'withdraw', '/mine/wallet/withdraw'),
                    ('transfer', 'transfer', '/mine/wallet/transfer'),
                  ])
                    InkWell(
                      onTap: () => openLink(context, action.$3),
                      child: Column(
                        children: [
                          S86Image(
                            'assets/images/profile/${action.$2}.svg',
                            width: 48,
                            height: 48,
                          ),
                          Text(
                            t(action.$1),
                            style: const TextStyle(
                              fontSize: 14,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        Container(
          constraints: BoxConstraints(
            minHeight: MediaQuery.sizeOf(context).height - 300,
          ),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: configuredColor(context, 'var(--color-bg-2)'),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                t('my_account'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              if (wallet != null) accountCard(wallet, true),
              if (real != null) accountCard(real, false),
              if (wallet == null && real == null) const EmptyView(),
            ],
          ),
        ),
      ],
    );
  }
}

String _walletMarginText(dynamic raw) {
  final value = textValue(raw).trim();
  final magnitude = _Decimal.parse(value.replaceFirst(RegExp(r'^[+-]'), ''));
  if (magnitude == null) {
    final number = num.tryParse(value);
    return number != null && number.isFinite ? number.toStringAsFixed(2) : '--';
  }
  final divisor = BigInt.from(10).pow(math.max(0, magnitude.scale - 2));
  final rounded = magnitude.scale <= 2
      ? magnitude.scaled(2)
      : (magnitude.value + divisor ~/ BigInt.two) ~/ divisor;
  final digits = rounded.toString().padLeft(3, '0');
  final sign = value.startsWith('-') && magnitude.value != BigInt.zero
      ? '-'
      : '';
  return '$sign${digits.substring(0, digits.length - 2)}.${digits.substring(digits.length - 2)}';
}

String _time(dynamic value, {int? offsetHours}) {
  final seconds = int.tryParse('$value');
  if (seconds == null) return textValue(value);
  return DateFormat('yyyy-MM-dd HH:mm:ss').format(
    DateTime.fromMillisecondsSinceEpoch(
      seconds < 100000000000 ? seconds * 1000 : seconds,
      isUtc: offsetHours != null,
    ).add(Duration(hours: offsetHours ?? 0)),
  );
}

String? _alipayManagementUrl(AppState app) {
  final url = textValue(
    asMap(app.schema['h5_config'])['alipay_management_url'],
  ).trim();
  final uri = Uri.tryParse(url);
  return uri != null &&
          uri.isScheme('https') &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty
      ? url
      : null;
}

class _AlipayManagementPage extends StatefulWidget {
  const _AlipayManagementPage({required this.url});
  final String url;

  @override
  State<_AlipayManagementPage> createState() => _AlipayManagementPageState();
}

typedef _AlipayOwner = ({AppState app, String userId, String customerEpoch});

_AlipayOwner _alipayOwner(AppState app) => (
  app: app,
  userId: app.api.userId,
  customerEpoch: app.api.customerSessionEpoch,
);

class _AlipayManagementPageState extends State<_AlipayManagementPage> {
  _AlipayOwner? _owner;
  bool _opened = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _owner ??= _alipayOwner(AppScope.of(context));
  }

  bool _ownsCustomer(AppState app) =>
      app.loggedIn && app.api.isCustomer && _owner == _alipayOwner(app);

  Future<void> _refreshOnReturn(AppState app, bool opened) async {
    if (!opened || !_ownsCustomer(app)) return;
    _opened = false;
    await Future.wait<void>([
      app.refreshUser(allowMissingAccount: true).catchError((_) {}),
      readFundingVerification(app).then<void>((_) {}, onError: (Object _) {}),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final title = app.t('alipay.title');
    if (!_ownsCustomer(app)) {
      return PageFrame(title: title, child: const SizedBox.shrink());
    }
    final native =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.android);
    final page = WebviewRouteContent(
      url: widget.url,
      title: title,
      preferWebNavigation: native,
      onPageReady: () {
        if (mounted && _ownsCustomer(app)) _opened = true;
      },
    );
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) unawaited(_refreshOnReturn(app, _opened || !native));
      },
      child: native ? page : PageFrame(title: title, child: page),
    );
  }
}

class AuthenticationPage extends StatefulWidget {
  const AuthenticationPage({super.key, required this.path});
  final String path;
  @override
  State<AuthenticationPage> createState() => _AuthenticationPageState();
}

class _AuthenticationPageState extends State<AuthenticationPage> {
  Future<dynamic>? future;
  bool _changing = false;
  _FinanceOwner? _owner;
  String _opened = '';
  double _dragDistance = 0;
  bool _leavingUnsupportedAlipay = false;
  bool get hub => widget.path == '/mine/authentication';
  bool get submitted => widget.path.endsWith('/result');
  bool get bank => widget.path.contains('/bank');
  bool get wallet => widget.path.contains('/wallet');
  bool get alipay => widget.path.contains('/alipay');
  String? get _managementUrl => switch (widget.path) {
    '/mine/alipay' ||
    '/mine/authentication/alipay' ||
    '/mine/authentication/alipay/add' ||
    '/mine/authentication/alipay/proof' => _alipayManagementUrl(
      AppScope.of(context),
    ),
    _ => null,
  };
  bool get _missingAlipayManagement =>
      alipay &&
      AppScope.of(context).runtime.clientVariant != 'legacy' &&
      _managementUrl == null;
  String get _type => bank
      ? 'BankCard'
      : wallet
      ? 'Wallet'
      : 'AliPay';
  String get title => AppScope.of(context).t(
    bank
        ? 'bank_card'
        : wallet
        ? 'e_wallet'
        : alipay
        ? 'alipay.title'
        : 'real_name_identity',
  );
  String get _family => bank
      ? 'bank_card'
      : wallet
      ? 'e_wallet'
      : 'alipay';
  String get _listKey => bank
      ? 'bank_cards'
      : wallet
      ? 'e_wallets'
      : 'alipay_accounts';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final owner = _financeOwner(context);
    if (_missingAlipayManagement) {
      if (ModalRoute.isCurrentOf(context) != false &&
          !_leavingUnsupportedAlipay) {
        _leavingUnsupportedAlipay = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _leavingUnsupportedAlipay = false;
          if (owner != _financeOwner(context) ||
              !_missingAlipayManagement ||
              ModalRoute.isCurrentOf(context) == false) {
            return;
          }
          final navigator = Navigator.of(context);
          if (navigator.canPop()) {
            navigator.pop();
          } else {
            unawaited(navigator.pushReplacementNamed('/mine'));
          }
        });
      }
      return;
    }
    if (_managementUrl != null ||
        submitted ||
        widget.path.contains('/add') ||
        widget.path.contains('/proof')) {
      _owner = owner;
      return;
    }
    if (future == null || _owner != owner) {
      _owner = owner;
      _changing = false;
      _opened = '';
      future = load();
    }
  }

  Future<dynamic> load({bool refreshUser = true}) async {
    if (submitted) return <String, dynamic>{};
    if (hub) {
      final app = AppScope.of(context);
      if (refreshUser) await app.refreshUser(allowMissingAccount: true);
      return app.api
          .get('/violet/api/user/get/alipay/list')
          .catchError((_) => <String, dynamic>{});
    }
    return AppScope.of(context).api.get(
      bank || wallet || alipay
          ? '/violet/api/user/get/$_family/list'
          : '/violet/api/user/get/verification_status',
    );
  }

  void _reload() {
    setState(() {
      _opened = '';
      future = load();
    });
  }

  Future<void> _openHubEntry(String entry) async {
    final owner = _financeOwner(context);
    final app = owner.scope;
    final managed = entry == 'alipay' && _alipayManagementUrl(app) != null;
    final managedOwner = managed ? _alipayOwner(app) : null;
    if (entry == 'alipay' &&
        !managed &&
        app.runtime.clientVariant != 'legacy') {
      return;
    }
    if (entry == 'user') {
      await openIdentityFromAuthenticationCenter(context);
    } else {
      await openLink(context, '/mine/authentication/$entry');
    }
    if (!mounted ||
        ModalRoute.isCurrentOf(context) == false ||
        (managed
            ? !app.loggedIn ||
                  !app.api.isCustomer ||
                  _alipayOwner(AppScope.of(context)) != managedOwner
            : owner != _financeOwner(context))) {
      return;
    }
    final updated = load(refreshUser: !managed);
    setState(() {
      future = updated;
    });
  }

  bool _isDefault(Map<String, dynamic> item) =>
      [true, 1, '1'].contains(item['is_default']);
  bool _canRemove(Map<String, dynamic> item) =>
      alipay || ['1', '2'].contains(textValue(item['status']));
  bool _canDefault(Map<String, dynamic> item) =>
      textValue(item['status']) == '1' &&
      !_isDefault(item) &&
      (!alipay || item['enable'] == true);

  Future<void> _edit({Map<String, dynamic>? account}) async {
    if (_changing) return;
    final app = AppScope.of(context), owner = _owner;
    if (alipay && account == null) {
      // 新增只认成功读取的当前列表；已有待审、失败或可用账户均不能再新增。
      try {
        final current = asMaps(asMap(await future)[_listKey]);
        if (!mounted || owner != _financeOwner(context) || current.isNotEmpty) {
          return;
        }
      } catch (_) {
        return;
      }
    }
    if (!mounted ||
        owner != _financeOwner(context) ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    final user = app.user;
    bool bound(String key) => [true, 1, '1'].contains(user[key]);
    final identity = int.tryParse(textValue(user['identity_status'])) ?? 0;
    final needsIdentity = bank && !bound('bank_card_status') && identity != 2;
    final needsEmail =
        wallet && bound('tel_bind_status') && !bound('email_bind_status');
    final needsPhone = alipay && account == null && !bound('tel_bind_status');
    if (needsIdentity || needsEmail || needsPhone) {
      final destination = await showAccountSafetySheet(
        context,
        title: needsIdentity ? 'bind_bank_need_identifity' : 'account_security',
        subtitle: needsIdentity
            ? 'bind_bank_please_identifity'
            : needsPhone
            ? 'alipay.phone_required'
            : null,
        options: [
          if (needsIdentity)
            (
              icon: 'infoNu_realname',
              label: 'real_name_identity',
              action: identity == 1 ? 'under_review' : 'to_complete',
              destination: identity > 0
                  ? '/mine/authentication/user'
                  : '/mine/authentication/transit',
            ),
          if (needsEmail)
            (
              icon: 'email',
              label: 'bind_email',
              action: 'go_bind',
              destination: '/mine/email',
            ),
          if (needsEmail || needsPhone)
            (
              icon: 'tel',
              label: 'bind_mobile',
              action: needsPhone ? 'go_bind' : 'bind',
              destination: needsPhone ? '/mine/phone' : null,
            ),
        ],
      );
      if (destination != null && mounted && owner == _financeOwner(context)) {
        await openLink(context, destination);
      }
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => _PayoutEditor(type: _type, proofAccount: account),
      ),
    );
    if (mounted && owner == _financeOwner(context)) _reload();
  }

  Future<void> _action(Map<String, dynamic> account, bool remove) async {
    final owner = _owner, app = AppScope.of(context);
    bool current() =>
        mounted && _owner == owner && _financeOwner(context) == owner;
    if (_changing ||
        !current() ||
        !(ModalRoute.of(context)?.isCurrent ?? true) ||
        (remove ? !_canRemove(account) : !_canDefault(account))) {
      return;
    }
    final t = app.t;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(t('warm_tips')),
        content: Text(
          remove
              ? alipay
                    ? t('alipay.delete_confirm')
                    : bank
                    ? t('sure_to_unbind_bank_card')
                    : t('sure_to_unbind_digital_wallet')
              : '${t('confirm_other')}${t('set_default')}?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(t('cancel')),
          ),
          TextButton(
            key: const ValueKey('payout-confirm-action'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(remove ? '删除' : t('confirm')),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (confirmed != true ||
        !current() ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    setState(() => _changing = true);
    try {
      await app.api.post(
        '/violet/api/user/${remove ? 'delete' : 'set/default'}/$_family',
        {'id': account['id']},
      );
      if (!mounted) return;
      if (current()) _reload();
    } catch (e) {
      if (!mounted) return;
      if (current()) showMessage(context, '$e');
    } finally {
      if (current()) setState(() => _changing = false);
    }
  }

  String _maskedCard(Map<String, dynamic> item) {
    if (textValue(item['card_number_masked']).isNotEmpty) {
      return textValue(item['card_number_masked']);
    }
    final raw = textValue(
      item['card_number'],
    ).split('').where((c) => c.trim().isNotEmpty).join();
    if (raw.length <= 8) return raw.isEmpty ? '--' : raw;
    return '${raw.substring(0, 4)}${'*' * (raw.length - 8)}${raw.substring(raw.length - 4)}';
  }

  Future<void> _copy(Map<String, dynamic> item) async {
    if (_owner != _financeOwner(context) || textValue(item['status']) != '1') {
      return;
    }
    final value = textValue(item[bank ? 'card_number' : 'payment_address']);
    if (value.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) {
      showMessage(context, AppScope.of(context).t('clipboard_success'));
    }
  }

  Widget _card(Map<String, dynamic> item) {
    final theme = Theme.of(context), t = AppScope.of(context).t;
    final status = textValue(item['status']), key = '$_family:${item['id']}';
    final approved = status == '1', failed = status == '2';
    final proofMissing = alipay && textValue(item['proof_image']).isEmpty;
    final canOpen = _canRemove(item) || _canDefault(item);
    final opened = _opened == key;
    final actionWidth = bank ? 64.0 : 60.0;
    final revealWidth = actionWidth * (_canDefault(item) ? 2 : 1);
    final reason = textValue(item['remark'] ?? item['rejection_reason']);
    final badge = status == '0'
        ? t('under_review')
        : approved && _isDefault(item)
        ? t('default_text')
        : '';
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!bank) ...[
              S86Image(
                wallet
                    ? 'assets/images/profile/e_wallet_icon.png'
                    : 'assets/images/authentication/svg/alipay.svg',
                width: 32,
                height: 32,
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    bank
                        ? textValue(item['bank_name'], title)
                        : wallet
                        ? textValue(item['currency'], title)
                        : textValue(item['account_masked'], '--'),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (bank || alipay) ...[
                    const SizedBox(height: 5),
                    Text(
                      bank
                          ? textValue(item['holder_name'], '--')
                          : '${t('alipay.holder')}：${textValue(item['holder_name'], '--')}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  if (bank && textValue(item['branch_name']).isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Text(
                      '${t('branch_name')}：${item['branch_name']}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        if (!alipay) ...[
          const SizedBox(height: 12),
          Padding(
            padding: EdgeInsets.only(left: wallet ? 42 : 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    bank
                        ? _maskedCard(item)
                        : textValue(item['payment_address'], '--'),
                    style: TextStyle(fontSize: bank ? 16 : 12, height: 1.3),
                  ),
                ),
                if (approved &&
                    textValue(
                      item[bank ? 'card_number' : 'payment_address'],
                    ).isNotEmpty)
                  IconButton(
                    key: ValueKey('payout-copy-${item['id']}'),
                    tooltip: t('copy'),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 20,
                      height: 20,
                    ),
                    visualDensity: VisualDensity.compact,
                    style: IconButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => _copy(item),
                    icon: const Icon(Icons.copy_outlined, size: 15),
                  ),
                if (bank)
                  Text(
                    textValue(item['currency']),
                    style: const TextStyle(fontSize: 13),
                  ),
              ],
            ),
          ),
          if (wallet && textValue(item['network']).isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 42),
              child: Text(
                textValue(item['network']),
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
        if (bank && status == '0' && reason.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              reason,
              style: const TextStyle(fontSize: 11, height: 1.45),
            ),
          ),
        if (alipay &&
            status == '0' &&
            [
              'ACCOUNT_BOUND_BY_OTHER_USER',
              'HOLDER_NAME_MISMATCH',
              'ACCOUNT_NOT_REGISTERED_PHONE',
            ].contains(item['review_reason']))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              t('alipay.reason_${item['review_reason']}'),
              style: const TextStyle(fontSize: 12, color: Color(0xffff732a)),
            ),
          ),
        if (alipay && approved && item['enable'] != true)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              t('alipay.disabled'),
              style: TextStyle(fontSize: 12, color: theme.colorScheme.error),
            ),
          ),
        if (alipay && approved && item['enable'] == true && proofMissing)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              t('alipay.proof_missing'),
              style: const TextStyle(fontSize: 12, color: Color(0xffff732a)),
            ),
          ),
        if (alipay && !failed && proofMissing)
          TextButton(
            key: ValueKey('payout-proof-${item['id']}'),
            onPressed: _changing ? null : () => _edit(account: item),
            child: Text(t('alipay.proof_supplement')),
          ),
      ],
    );
    final body = Container(
      key: ValueKey('payout-card-${item['id']}'),
      constraints: BoxConstraints(minHeight: bank || failed ? 130 : 106),
      decoration: BoxDecoration(
        color: approved && (!alipay || item['enable'] == true && !proofMissing)
            ? theme.brightness == Brightness.dark
                  ? Colors.black
                  : Colors.white
            : theme.dividerColor,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.all(15),
            child: ImageFiltered(
              enabled: failed,
              imageFilter: ui.ImageFilter.blur(sigmaX: 1, sigmaY: 1),
              child: Opacity(opacity: failed ? .2 : 1, child: content),
            ),
          ),
          if (badge.isNotEmpty)
            PositionedDirectional(
              top: 0,
              end: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color:
                      (status == '0'
                              ? const Color(0xffff732a)
                              : theme.colorScheme.primary)
                          .withValues(alpha: .6),
                  borderRadius: const BorderRadius.only(
                    topRight: Radius.circular(10),
                    bottomLeft: Radius.circular(10),
                  ),
                ),
                child: Text(
                  badge,
                  style: const TextStyle(fontSize: 12, color: Colors.white),
                ),
              ),
            ),
          if (failed)
            Positioned.fill(
              child: Container(
                key: ValueKey('payout-failure-${item['id']}'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 15,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: const Color(0x4d2b2b2e),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.error,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        t('fail'),
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      t(
                        bank
                            ? 'bank_card_fail_tip'
                            : wallet
                            ? 'wallet_fail_tip'
                            : 'alipay.fail_tip',
                      ),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                    if (reason.isNotEmpty)
                      Text(
                        '${t('reason')}$reason',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xccffffff),
                        ),
                      ),
                    if (alipay) ...[
                      const SizedBox(height: 4),
                      TextButton(
                        key: ValueKey('payout-proof-${item['id']}'),
                        style: TextButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: const Color(0xfff46b2b),
                          minimumSize: const Size(0, 28),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: _changing
                            ? null
                            : () => _edit(account: item),
                        child: Text(
                          t('alipay.proof_replace'),
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          if (bank && canOpen && !opened)
            PositionedDirectional(
              top: 0,
              bottom: 0,
              end: 0,
              child: Row(
                children: [
                  if (_canDefault(item))
                    Container(width: 3, color: const Color(0xfff4c957)),
                  Container(
                    width: _canDefault(item) ? 3 : 4,
                    color: const Color(0xfff46b2b),
                  ),
                ],
              ),
            ),
          if (canOpen)
            PositionedDirectional(
              top: 35,
              end: 8,
              child: IconButton(
                key: ValueKey('payout-expand-${item['id']}'),
                tooltip: opened ? '收起操作' : '展开操作',
                onPressed: _changing
                    ? null
                    : () => setState(() => _opened = opened ? '' : key),
                icon: Icon(
                  opened
                      ? Icons.keyboard_double_arrow_right
                      : Icons.keyboard_double_arrow_left,
                  size: 20,
                  color: failed ? const Color(0xe0eef3fa) : theme.disabledColor,
                ),
              ),
            ),
        ],
      ),
    );
    Widget action(bool remove) => SizedBox(
      width: actionWidth,
      child: Material(
        color: remove ? const Color(0xfff46b2b) : const Color(0xfff4c957),
        child: InkWell(
          key: ValueKey(
            'payout-${remove ? 'remove' : 'default'}-${item['id']}',
          ),
          onTap: _changing ? null : () => _action(item, remove),
          child: Center(
            child: Text(
              t(
                remove
                    ? (alipay || failed ? 'remove' : 'unbind')
                    : 'set_default',
              ),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 15),
      child: GestureDetector(
        dragStartBehavior: DragStartBehavior.down,
        key: ValueKey('payout-swipe-${item['id']}'),
        onHorizontalDragStart: !canOpen || _changing
            ? null
            : (_) => _dragDistance = 0,
        onHorizontalDragUpdate: !canOpen || _changing
            ? null
            : (details) => _dragDistance += details.primaryDelta ?? 0,
        onHorizontalDragEnd: !canOpen || _changing
            ? null
            : (details) {
                final velocity = details.primaryVelocity ?? 0;
                if (_dragDistance < -24 || velocity < -80) {
                  setState(() => _opened = key);
                } else if (_dragDistance > 24 || velocity > 80) {
                  setState(() => _opened = '');
                }
                _dragDistance = 0;
              },
        onHorizontalDragCancel: () => _dragDistance = 0,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Stack(
            children: [
              if (opened && canOpen)
                Positioned.fill(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_canDefault(item)) action(false),
                      if (_canRemove(item)) action(true),
                    ],
                  ),
                ),
              AnimatedContainer(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                transform: Matrix4.translationValues(
                  opened && canOpen ? -revealWidth : 0,
                  0,
                  0,
                ),
                child: body,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _hub(Map<String, dynamic> data) {
    final app = AppScope.of(context),
        dark = Theme.of(context).brightness == Brightness.dark;
    final boundAlipay = asMaps(data['alipay_accounts']).any(
      (a) =>
          textValue(a['status']) == '1' &&
          a['enable'] == true &&
          textValue(a['proof_image']).isNotEmpty,
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(15, 20, 15, 30),
      children: [
        const Center(
          child: S86Image(
            'assets/images/authentication/mian_bg.png',
            width: 141,
            height: 112,
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40),
          child: Text(
            app.t('identify_center_tip'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        const SizedBox(height: 20),
        Container(
          decoration: BoxDecoration(
            color: dark ? Colors.black : Colors.white,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              for (final entry in [
                (
                  'user',
                  'real_name_identity',
                  [true, 1, '1', 2, '2'].contains(app.user['identity_status']),
                  'user_icon',
                ),
                (
                  'bank',
                  'bank_info',
                  [true, 1, '1'].contains(app.user['bank_card_status']),
                  'bank_icon',
                ),
                (
                  'wallet',
                  'wallet_info',
                  [true, 1, '1'].contains(app.user['wallet_binding_status']),
                  'wallet_icon',
                ),
                ('alipay', 'alipay.title', boundAlipay, 'alipay'),
              ])
                InkWell(
                  key: ValueKey('authentication-hub-${entry.$1}'),
                  onTap: () => _openHubEntry(entry.$1),
                  child: Container(
                    padding: const EdgeInsets.all(15),
                    decoration: BoxDecoration(
                      border: entry.$1 == 'alipay'
                          ? null
                          : Border(
                              bottom: BorderSide(
                                width: .5,
                                color: Theme.of(context).dividerColor,
                              ),
                            ),
                    ),
                    child: Row(
                      children: [
                        S86Image(
                          entry.$1 == 'alipay'
                              ? 'assets/images/authentication/svg/alipay.svg'
                              : 'assets/images/authentication/${entry.$4}${dark ? '_dark' : ''}.png',
                          width: 24,
                          height: 24,
                        ),
                        const SizedBox(width: 15),
                        Expanded(
                          child: Text(
                            app.t(entry.$2),
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 15,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: entry.$3
                                ? Theme.of(context).dividerColor
                                : Theme.of(context).colorScheme.primary,
                            borderRadius: BorderRadius.circular(15),
                          ),
                          child: Text(
                            app.t(
                              entry.$3
                                  ? entry.$1 == 'user'
                                        ? 'already_auth'
                                        : 'bind'
                                  : 'to_complete',
                            ),
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final managementUrl = _managementUrl;
    if (managementUrl != null) {
      return _AlipayManagementPage(url: managementUrl);
    }
    if (_missingAlipayManagement) {
      return const Scaffold();
    }
    if (submitted) {
      return _PayoutSubmissionResult(
        modern: widget.path.contains('authentication2'),
      );
    }
    if (widget.path.contains('/add')) {
      return _PayoutEditor(
        type: _type,
        missingBankDraft: widget.path.endsWith('/submit'),
      );
    }
    if (widget.path.contains('/proof')) {
      final settings = ModalRoute.of(context)?.settings;
      final args = {
        ...?Uri.tryParse(settings?.name ?? '')?.queryParameters,
        ...asMap(settings?.arguments),
      };
      return _PayoutEditor(type: 'AliPay', proofId: textValue(args['id']));
    }
    return FutureBuilder(
      future: future,
      builder: (context, snapshot) {
        final waiting = snapshot.connectionState != ConnectionState.done;
        final data = !waiting && !snapshot.hasError
            ? asMap(snapshot.data)
            : <String, dynamic>{};
        final items = asMaps(data[_listKey]);
        final canAdd =
            bank ||
            wallet ||
            alipay &&
                !waiting &&
                !snapshot.hasError &&
                snapshot.hasData &&
                items.isEmpty;
        Widget body;
        if (waiting || !snapshot.hasData && !snapshot.hasError) {
          body = const LoadingView();
        } else if (snapshot.hasError) {
          body = ErrorView(message: '${snapshot.error}', onRetry: _reload);
        } else if (hub) {
          body = _hub(data);
        } else if (!(bank || wallet || alipay)) {
          body = Center(
            child: primaryButton(
              context,
              '查看身份资料',
              () => openLink(context, '/mine/authentication2/user'),
            ),
          );
        } else {
          body = LayoutBuilder(
            builder: (context, bounds) => RefreshIndicator(
              onRefresh: () async {
                _reload();
                try {
                  await future;
                } catch (_) {
                  /* FutureBuilder展示失败与重试。 */
                }
              },
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.symmetric(horizontal: bank ? 10 : 15),
                children: [
                  if (items.isEmpty)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: math.max(0, bounds.maxHeight),
                      ),
                      child: Center(
                        child: Column(
                          key: const ValueKey('payout-empty-group'),
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const S86Image(
                              'assets/images/authentication/svg/bank_empty.svg',
                              height: 108,
                            ),
                            const SizedBox(height: 15),
                            Text(
                              AppScope.of(context).t(
                                bank
                                    ? 'no_bank_card_tip1'
                                    : wallet
                                    ? 'no_ewallet_tip1'
                                    : 'alipay.empty',
                              ),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: configuredColor(
                                  context,
                                  'var(--color-text-3)',
                                ),
                              ),
                            ),
                            const SizedBox(height: 30),
                            if (canAdd)
                              TextButton(
                                key: const ValueKey('payout-empty-add'),
                                onPressed: _changing ? null : () => _edit(),
                                style: TextButton.styleFrom(
                                  foregroundColor: configuredColor(
                                    context,
                                    'var(--color-bg)',
                                  ),
                                  backgroundColor: configuredColor(
                                    context,
                                    'var(--color-text)',
                                  ),
                                  minimumSize: const Size(91, 0),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(15),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                ),
                                child: Text(
                                  AppScope.of(context).t(
                                    bank
                                        ? 'add_bank_card'
                                        : wallet
                                        ? 'add_wallet'
                                        : 'alipay.add',
                                  ),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  for (final item in items) _card(item),
                  if (items.isNotEmpty)
                    Center(
                      child: Text(
                        AppScope.of(context).t('no_more'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
          );
        }
        return Scaffold(
          backgroundColor: configuredColor(context, 'var(--color-bg-card)'),
          appBar: AppBar(
            backgroundColor: configuredColor(
              context,
              hub ? 'var(--color-bg-2)' : 'var(--color-bg-card)',
            ),
            title: Text(hub ? AppScope.of(context).t('auth_center') : title),
            actions: [
              if (canAdd)
                IconButton(
                  key: const ValueKey('payout-add'),
                  onPressed: _changing ? null : () => _edit(),
                  icon: Icon(
                    Icons.add,
                    color: Theme.of(context).colorScheme.primary,
                    size: 18,
                  ),
                ),
            ],
          ),
          body: SafeArea(top: false, child: body),
        );
      },
    );
  }
}

/// 使用十进制整数比较通道金额，避免步长校验受浮点误差影响。
String? fundingAmountError(
  String raw,
  Map<String, dynamic> rule, {
  bool custom = false,
  bool realAccount = false,
}) {
  final amount = _Decimal.parse(raw);
  if (amount == null || amount.compare(_Decimal.zero) <= 0) return '请输入有效金额';
  final minimum = _Decimal.parse(textValue(rule['min_amount']));
  final maximum = _Decimal.parse(textValue(rule['max_amount']));
  if (minimum != null &&
      minimum.compare(_Decimal.zero) > 0 &&
      amount.compare(minimum) < 0) {
    return '金额不得低于 ${rule['min_amount']}';
  }
  if (maximum != null &&
      maximum.compare(_Decimal.zero) > 0 &&
      amount.compare(maximum) > 0) {
    return '金额不得高于 ${rule['max_amount']}';
  }
  if (custom &&
      realAccount &&
      [true, 1, '1', 'true'].contains(rule['customized_status'])) {
    final min = _Decimal.parse(textValue(rule['min_customized_amount']));
    if (min == null) return null;
    final exclusive = textValue(rule['identification']) == '2';
    if (amount.compare(min) < 0 || exclusive && amount.compare(min) == 0) {
      return '自定义金额须${exclusive ? '大于' : '不低于'} ${rule['min_customized_amount']}';
    }
    final step = _Decimal.parse(textValue(rule['step_amount']));
    if (step != null &&
        step.compare(_Decimal.zero) > 0 &&
        !amount.matchesStep(min, step)) {
      return '金额须从 ${rule['min_customized_amount']} 起按 ${rule['step_amount']} 递增';
    }
  }
  return null;
}

String _fundingAmountLimitRange(Map<String, dynamic> rule, String currency) {
  String bound(dynamic raw) {
    final value = _Decimal.parse(textValue(raw));
    if (value == null || value.compare(_Decimal.zero) <= 0) return '';
    final parts = textValue(raw).trim().replaceAll(',', '').split('.');
    final integer = parts.first.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    final fraction = parts.length > 1
        ? parts[1].replaceFirst(RegExp(r'0+$'), '')
        : '';
    return '${integer.isEmpty ? '0' : integer}${fraction.isEmpty ? '' : '.$fraction'}';
  }

  final minimum = bound(rule['min_amount']),
      maximum = bound(rule['max_amount']);
  final unit = currency.isEmpty ? '' : ' ${currency.toUpperCase()}';
  if (minimum.isNotEmpty && maximum.isNotEmpty) {
    return '$minimum - $maximum$unit';
  }
  if (minimum.isNotEmpty) return '≥ $minimum$unit';
  if (maximum.isNotEmpty) return '≤ $maximum$unit';
  return '';
}

class _PayoutSubmissionResult extends StatelessWidget {
  const _PayoutSubmissionResult({this.modern = false});
  final bool modern;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: () => openLink(context, '/mine')),
      ),
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.fromLTRB(16, modern ? 43 : 20, 16, 30),
          children: [
            Center(
              child: modern
                  ? const S86Image(
                      'assets/images/authentication2/result-approved.svg',
                      width: 52,
                      height: 52,
                    )
                  : Container(
                      width: 54,
                      height: 54,
                      decoration: const BoxDecoration(
                        color: Color(0xffe5f8ef),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.check,
                        size: 30,
                        color: Color(0xff009e4a),
                      ),
                    ),
            ),
            const SizedBox(height: 16),
            Text(
              app.t('bank_submit'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: modern ? 17.3 : 18,
                fontWeight: FontWeight.w600,
                color: modern ? null : const Color(0xff009e4a),
              ),
            ),
            const SizedBox(height: 11),
            Center(
              child: SizedBox(
                width: 214,
                child: Text(
                  app.t('bank_submit_result_tip'),
                  textAlign: TextAlign.center,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(height: 1.5),
                ),
              ),
            ),
            SizedBox(height: modern ? 22 : 125),
            Center(
              child: SizedBox(
                width: 154,
                height: modern ? 39 : 45,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: Size.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(modern ? 8 : 41),
                    ),
                  ),
                  onPressed: () => openLink(context, '/mine'),
                  child: Text(
                    app.t('back'),
                    style: TextStyle(fontSize: modern ? 13.5 : 16),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Decimal {
  const _Decimal(this.value, this.scale);
  final BigInt value;
  final int scale;
  static final zero = _Decimal(BigInt.zero, 0);
  static _Decimal? parse(String raw) {
    final text = raw.trim().replaceAll(',', '');
    if (!RegExp(r'^(?:\d+(?:\.\d+)?|\.\d+)$').hasMatch(text)) return null;
    final parts = text.split('.');
    final fraction = parts.length > 1 ? parts[1] : '';
    return _Decimal(
      BigInt.parse('${parts[0].isEmpty ? '0' : parts[0]}$fraction'),
      fraction.length,
    );
  }

  BigInt scaled(int digits) => value * BigInt.from(10).pow(digits - scale);
  int compare(_Decimal other) {
    final digits = math.max(scale, other.scale);
    return scaled(digits).compareTo(other.scaled(digits));
  }

  bool matchesStep(_Decimal min, _Decimal step) {
    final digits = math.max(scale, math.max(min.scale, step.scale));
    return (scaled(digits) - min.scaled(digits)) % step.scaled(digits) ==
        BigInt.zero;
  }
}

bool fundingIsWallet(Map<String, dynamic> account) =>
    !account.containsKey('type');
String fundingAccountKey(Map<String, dynamic> account) =>
    '${fundingIsWallet(account) ? 'WALLET' : '${account['platform']}|${account['type']}'}|${account['id']}';
num? _financialNumber(dynamic raw) =>
    num.tryParse(textValue(raw).replaceAll(',', ''));
num fundingAvailable(Map<String, dynamic> account, {bool transfer = false}) {
  num? value(String key) => _financialNumber(account[key]);
  if (fundingIsWallet(account)) return math.max(0, value('balance') ?? 0);
  final frozen =
      [
        'upfront_bonus_frozen',
        'frozen_balance',
        'freeze_balance',
        'frozenBalance',
        'frozen_balance_amount',
      ].map(value).whereType<num>().firstOrNull ??
      0;
  final free = value('margin_free'),
      balance = value('balance'),
      equity = value('equity');
  num minimum(num? a, num? b) => a == null
      ? b ?? 0
      : b == null
      ? a
      : math.min(a, b);
  if ((value('margin_used') ?? 0) > 0 || transfer) {
    final base = math.max(0, minimum(free, balance) - math.max(0, frozen));
    return (value('margin_used') ?? 0) > 0 ? base * .9 : base;
  }
  return math.max(
    0,
    minimum(free, equity == null ? null : equity - math.max(0, frozen)),
  );
}

String fundingNetworkCode(String network) {
  final value = network.trim().toUpperCase();
  if (value.contains('TRC') || value.contains('TRON')) return 'TRC20';
  if (value.contains('ERC') || value.contains('ETHEREUM') || value == 'ETH') {
    return 'ERC20';
  }
  return '';
}

(String, String) _splitDrawCurrency(String raw) {
  final value = raw.trim().toUpperCase();
  final paren = RegExp(r'^([A-Z0-9]+)\s*\(([A-Z0-9]+)\)$').firstMatch(value);
  if (paren != null) {
    return (
      paren[1]!,
      fundingNetworkCode(paren[2]!) == ''
          ? paren[2]!
          : fundingNetworkCode(paren[2]!),
    );
  }
  final split = RegExp(r'^([^-_]+)[-_](.+)$').firstMatch(value);
  if (split != null) {
    return (
      split[1]!,
      fundingNetworkCode(split[2]!).isEmpty
          ? split[2]!
          : fundingNetworkCode(split[2]!),
    );
  }
  final suffix = RegExp(
    r'^([A-Z]{3,5}?)(TRC20|ERC20|BEP20|TRC|ERC)$',
  ).firstMatch(value);
  if (suffix != null) {
    return (
      suffix[1]!,
      fundingNetworkCode(suffix[2]!).isEmpty
          ? suffix[2]!
          : fundingNetworkCode(suffix[2]!),
    );
  }
  return (value, '');
}

int fundingDrawScore(String template, String actual) {
  final t = _splitDrawCurrency(template), a = _splitDrawCurrency(actual);
  if (t.$1.isEmpty || t.$1 != a.$1) return -1;
  if (t.$2 == a.$2) return 20;
  if (t.$2.isEmpty) return 10;
  if (a.$2.isEmpty) return 5;
  return -1;
}

String fundingDrawCurrency(String type, Map<String, dynamic> recipient) {
  if (type == 'AliPay') return 'CNY';
  final currency = textValue(recipient['currency']).toUpperCase();
  final network = textValue(recipient['network']);
  return type != 'Wallet' || network.isEmpty
      ? currency
      : '$currency-${fundingNetworkCode(network).isEmpty ? network.toUpperCase() : fundingNetworkCode(network)}';
}

Map<String, dynamic>? fundingWithdrawalTemplate(
  List<Map<String, dynamic>> templates, {
  required String type,
  required String accountCurrency,
  required String drawCurrency,
  String payType = '',
  bool allowUnselectedRecipient = false,
}) {
  var best = -1;
  Map<String, dynamic>? result;
  for (final template in templates) {
    var score = allowUnselectedRecipient && drawCurrency.isEmpty
        ? 0
        : fundingDrawScore(textValue(template['draw_currency']), drawCurrency);
    if (score < 0 ||
        textValue(template['account_currency']).toUpperCase() !=
            accountCurrency.toUpperCase()) {
      continue;
    }
    score += 4;
    if (textValue(template['type']).isNotEmpty) {
      score += template['type'] == type ? 2 : -1;
    }
    if (payType.isNotEmpty && textValue(template['pay_type']).isNotEmpty) {
      score += template['pay_type'] == payType ? 1 : -1;
    }
    if (score > best) {
      best = score;
      result = template;
    }
  }
  return result;
}

class _TrialFundingDialog extends StatelessWidget {
  const _TrialFundingDialog(this.app);

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final t = app.t;
    const accent = Color(0xfff5820d);
    final amount = t('trialActivity.settleBonusAmount');
    final description = t(
      'trialActivity.settleBenefit1Desc',
      args: {'amount': amount},
    );
    final amountStart = description.indexOf(amount);
    return Dialog(
      key: const ValueKey('trial-funding-confirmation'),
      insetPadding: const EdgeInsets.all(18),
      backgroundColor: Colors.transparent,
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: Stack(
            alignment: Alignment.topCenter,
            children: [
              Container(
                margin: const EdgeInsets.only(top: 54),
                decoration: const BoxDecoration(
                  color: Color(0xfffffaf3),
                  borderRadius: BorderRadius.all(Radius.circular(20)),
                  image: DecorationImage(
                    image: AssetImage(
                      'packages/s86_app/assets/images/home/trial_popup_bg.png',
                    ),
                    fit: BoxFit.cover,
                    alignment: Alignment.topCenter,
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(20, 55, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      t('trialActivity.settleTitle'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xff333333),
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      t('trialActivity.settleSubTitle'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Color(0xff666666)),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xe6f7f7f7),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t('trialActivity.settleBenefit1Title'),
                            style: const TextStyle(
                              color: accent,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text.rich(
                            TextSpan(
                              style: const TextStyle(
                                color: Color(0xff666666),
                                fontSize: 13,
                                height: 1.5,
                              ),
                              children: amountStart < 0 || amount.isEmpty
                                  ? [TextSpan(text: description)]
                                  : [
                                      TextSpan(
                                        text: description.substring(
                                          0,
                                          amountStart,
                                        ),
                                      ),
                                      TextSpan(
                                        text: amount,
                                        style: const TextStyle(
                                          color: accent,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      TextSpan(
                                        text: description.substring(
                                          amountStart + amount.length,
                                        ),
                                      ),
                                    ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 44),
                              backgroundColor: const Color(0xfff5f5f5),
                              foregroundColor: const Color(0xff666666),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                            ),
                            onPressed: () => Navigator.pop(context, false),
                            child: Text(
                              t('cancel'),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton(
                            key: const ValueKey('funding-confirm'),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 44),
                              backgroundColor: accent,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                            ),
                            onPressed: () => Navigator.pop(context, true),
                            child: Text(
                              t('confirm'),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const ExcludeSemantics(
                child: S86Image(
                  'assets/images/home/trial_type_icon_02.png',
                  width: 110,
                  height: 110,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TrialOutgoingDialog extends StatelessWidget {
  const _TrialOutgoingDialog(this.app);

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final t = app.t;
    return Dialog(
      key: const ValueKey('trial-outgoing-notice'),
      insetPadding: const EdgeInsets.all(18),
      backgroundColor: Colors.transparent,
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280),
          child: Stack(
            alignment: Alignment.topCenter,
            children: [
              Container(
                margin: const EdgeInsets.only(top: 48),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.all(Radius.circular(16)),
                  image: DecorationImage(
                    image: AssetImage(
                      'packages/s86_app/assets/images/home/trial_popup_bg.png',
                    ),
                    fit: BoxFit.cover,
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(22, 67, 22, 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      t('trialActivity.statusDepositTip'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Color(0xff333333)),
                    ),
                    const SizedBox(height: 28),
                    FilledButton(
                      key: const ValueKey('trial-outgoing-deposit'),
                      onPressed: () => Navigator.pop(context, true),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        backgroundColor: const Color(0xfff5820d),
                        foregroundColor: Colors.white,
                      ),
                      child: Text(
                        t('trialActivity.goDeposit'),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                ),
              ),
              const S86Image(
                'assets/images/home/trial_type_icon_02.png',
                width: 110,
                height: 110,
                fit: BoxFit.contain,
              ),
              Positioned(
                top: 52,
                right: 4,
                child: IconButton(
                  key: const ValueKey('trial-outgoing-close'),
                  tooltip: t('close'),
                  color: const Color(0xff666666),
                  onPressed: () => Navigator.pop(context, false),
                  icon: const Icon(Icons.close, size: 20),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FundingOperationPage extends StatefulWidget {
  const _FundingOperationPage({required this.path});
  final String path;
  @override
  State<_FundingOperationPage> createState() => _FundingOperationPageState();
}

class _FirstDepositReminderNavigation with RouteAware {
  bool didLeave = false;

  @override
  void didPushNext() => didLeave = true;

  @override
  void didPop() => didLeave = true;
}

typedef _DepositQuoteInput = ({
  _FinanceOwner owner,
  String account,
  String platform,
  String accountKey,
  String channel,
  String amount,
});

typedef _PendingTransfer = ({
  String user,
  String from,
  String to,
  _Decimal amount,
});

class _FundingOperationPageState extends State<_FundingOperationPage>
    with RouteAware, WidgetsBindingObserver {
  final _amount = TextEditingController();
  bool _loading = true,
      _busy = false,
      _resolving = false,
      _preset = false,
      _uncertain = false,
      _expandedChannels = false,
      _expandedRecipients = false;
  String? _error, _quoteError, _fromKey, _toKey, _recipientKey;
  String _type = 'BankCard';
  int _channelIndex = 0,
      _quoteVersion = 0,
      _revision = 0,
      _withdrawConfirmedRevision = -1;
  _FinanceOwner? _owner;
  Timer? _debounce, _transferRecheck, _withdrawalReopen;
  final _pendingTransfers = <_PendingTransfer>[];
  int _transferBonusCheck = 0;
  int? _readingTransferBonus;
  int _withdrawalExposure = 0;
  _FinanceOwner? _checkedWithdrawalBonusOwner;
  (_FinanceOwner?, String)? _outgoingAccount;
  RouteObserver<PageRoute<dynamic>>? _pageRoutes;
  PageRoute<dynamic>? _fundingRoute;
  bool _transferBackgrounded = false, _refreshingTransfer = false;
  bool _transferRefreshQueued = false, _transferRefreshPending = false;
  bool _transferWalletRefreshFailed = false;
  (_FinanceOwner?, String?, String?, String)? _presentedTransferBonus;
  int _hoursVersion = 0;
  bool _refreshingRecipient = false;
  bool _skipFirstDepositReminder = false;
  Map<String, dynamic> _serviceHours = {};
  List<Map<String, dynamic>> _channels = [], _types = [], _templates = [];
  Map<String, List<Map<String, dynamic>>> _recipients = {};
  final _recipientErrors = <String>{};
  List<String>? _networks;
  Map<String, dynamic> _quote = {};
  _DepositQuoteInput? _quotedDeposit;
  bool get _deposit =>
      widget.path.contains('diposit') || widget.path.contains('deposit');
  bool get _transfer => widget.path.contains('transfer');
  bool get _withdraw => !_deposit && !_transfer;
  String get _operation => _deposit
      ? 'deposit'
      : _transfer
      ? 'transfer'
      : 'withdraw';
  String get _title => AppScope.of(context).t(
    _deposit
        ? 'charge'
        : _transfer
        ? 'transfer'
        : 'withdrawal',
  );
  bool get _dark => Theme.of(context).brightness == Brightness.dark;
  bool get _cnyWithdrawal =>
      !_deposit && !_transfer && _draw.toUpperCase() == 'CNY';
  bool get _showCnyWithdrawal =>
      _cnyWithdrawal ||
      (_recipient == null &&
          textValue(
                _withdrawalTemplate(
                  allowUnselectedRecipient: true,
                )['draw_currency'],
              ).toUpperCase() ==
              'CNY');
  Map<String, dynamic>? get _withdrawalOption =>
      _types.where((option) => option['type'] == _type).firstOrNull;
  bool get _outsideHours => _withdrawalOption?['in_service_hours'] == false;
  bool get _restrictedHours {
    final payType = textValue(_withdrawalOption?['pay_type']);
    final payTypes = _serviceHours['pay_types'];
    return _serviceHours['enabled'] == true &&
        payType.isNotEmpty &&
        (payTypes is! List || payTypes.isEmpty || payTypes.contains(payType));
  }

  String get _withdrawalClosed {
    final next = textValue(_withdrawalOption?['next_open']).trim();
    return AppScope.of(
      context,
    ).t('withdraw_hours_closed', args: {'time': next.isEmpty ? '-' : next});
  }

  Color get _fundingBackground => !_deposit && !_transfer && !_dark
      ? (_showCnyWithdrawal ? const Color(0xfff6f7f7) : const Color(0xfff5f6f6))
      : configuredColor(
          context,
          (_deposit || _transfer) && _dark
              ? 'var(--color-bg-2)'
              : 'var(--color-bg)',
        );
  List<Map<String, dynamic>> get _accounts {
    final wallet = AppScope.of(context).wallet;
    return [
      ...asMaps(
        wallet['TransAccount'],
      ).where((a) => !['1', '3'].contains(textValue(a['type']))),
      ...asMaps(wallet['Wallet']),
    ];
  }

  Map<String, dynamic>? _find(String? key) => _accounts
      .where(
        (a) =>
            fundingAccountKey(a) == key && a['${_operation}_allowed'] != false,
      )
      .firstOrNull;
  Map<String, dynamic>? get _from => _find(_fromKey);
  Map<String, dynamic>? get _to => _find(_toKey);
  Map<String, dynamic> get _channel => _channels.isEmpty
      ? {}
      : _channels[_channelIndex.clamp(0, _channels.length - 1)];
  _DepositQuoteInput? get _depositQuoteInput {
    final owner = _financeOwner(context);
    if (owner != _owner || owner.scope.api.accountCalibrationPending) {
      return null;
    }
    final account = _from;
    final amount = _amount.text.trim();
    final value = _Decimal.parse(amount);
    final accountId = textValue(account?['id']).trim();
    final channelId = textValue(_channel['id']).trim();
    if (account == null ||
        accountId.isEmpty ||
        channelId.isEmpty ||
        value == null ||
        value.compare(_Decimal.zero) <= 0) {
      return null;
    }
    final platform = _fundingPlatform(account);
    if (platform == null) return null;
    return (
      owner: owner,
      account: accountId,
      platform: platform,
      accountKey: fundingAccountKey(account),
      channel: channelId,
      amount: amount,
    );
  }

  Map<String, dynamic> get _depositQuote =>
      _quotedDeposit != null && _quotedDeposit == _depositQuoteInput
      ? _quote
      : const {};

  String get _depositPaymentCurrency => textValue(
    _depositQuote['payment_currency'],
    textValue(_channel['currency']),
  );

  String get _depositCreditText {
    final quote = _depositQuote;
    if (quote.isEmpty) return '—';
    return '${quote['credited_amount']} ${quote['credited_currency']}';
  }

  Color get _depositAccent =>
      _dark ? const Color(0xff83b1ff) : const Color(0xff2163d1);

  List<Map<String, dynamic>> get _targets => _targetsFor(_type);

  List<Map<String, dynamic>> _targetsFor(String type) {
    final account = _from;
    if (account == null) return [];
    return (_recipients[type] ?? []).where((r) {
      if (r['enable'] != true || textValue(r['status']) != '1') return false;
      if (type == 'AliPay' && textValue(r['proof_image']).trim().isEmpty) {
        return false;
      }
      if (type == 'Wallet' && _networks != null) {
        final network = fundingNetworkCode(textValue(r['network']));
        if (network.isEmpty ||
            !_networks!.any((open) => fundingNetworkCode(open) == network)) {
          return false;
        }
      }
      final draw = fundingDrawCurrency(type, r);
      return _templates.any(
        (template) =>
            fundingDrawScore(textValue(template['draw_currency']), draw) >= 0 &&
            (textValue(template['account_currency']).isEmpty ||
                textValue(template['account_currency']).toUpperCase() ==
                    textValue(account['currency']).toUpperCase()),
      );
    }).toList()..sort(
      (a, b) => (b['is_default'] == true ? 1 : 0).compareTo(
        a['is_default'] == true ? 1 : 0,
      ),
    );
  }

  Map<String, dynamic>? get _recipient =>
      _targets.where((r) => textValue(r['id']) == _recipientKey).firstOrNull;
  String get _draw =>
      _recipient == null ? '' : fundingDrawCurrency(_type, _recipient!);
  num? get _withdrawalFee {
    final raw = textValue(_quote['fee']).trim();
    if (raw.isEmpty) return 0;
    final fee = _financialNumber(raw);
    return fee != null && fee.isFinite ? fee : null;
  }

  Map<String, dynamic> get _template => _withdrawalTemplate();
  List<Map<String, dynamic>> get _withdrawalAmounts =>
      asMaps(_template['amount_details']);
  Map<String, dynamic>? get _defaultWithdrawalAmount {
    final amounts = _withdrawalAmounts;
    return amounts.where((item) => item['is_default'] == true).firstOrNull ??
        amounts.firstOrNull;
  }

  Map<String, dynamic> _withdrawalTemplate({
    bool allowUnselectedRecipient = false,
  }) =>
      fundingWithdrawalTemplate(
        _templates,
        type: _type,
        accountCurrency: textValue(_from?['currency']),
        drawCurrency: _draw,
        allowUnselectedRecipient: allowUnselectedRecipient,
        payType: textValue(
          _types.where((t) => t['type'] == _type).firstOrNull?['pay_type'],
        ),
      ) ??
      {};
  @override
  void initState() {
    super.initState();
    if (!_deposit && (!_transfer || !kIsWeb)) {
      WidgetsBinding.instance.addObserver(this);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_deposit || kIsWeb) return;
    final routes = AppScope.pageRoutesOf(context);
    final route = ModalRoute.of(context);
    if (_pageRoutes == routes && _fundingRoute == route) return;
    _pageRoutes?.unsubscribe(this);
    _pageRoutes = routes;
    _fundingRoute = route is PageRoute<dynamic> ? route : null;
    if (_fundingRoute != null) routes?.subscribe(this, _fundingRoute!);
  }

  @override
  void didPushNext() {
    if (_withdraw) _withdrawalExposure++;
  }

  @override
  void didPopNext() {
    if (_transfer) _requestTransferRefresh();
  }

  @override
  void dispose() {
    _pageRoutes?.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    _quoteVersion++;
    _debounce?.cancel();
    _transferRecheck?.cancel();
    _withdrawalReopen?.cancel();
    _amount.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_transfer) {
      if (state == AppLifecycleState.hidden ||
          state == AppLifecycleState.paused) {
        if (!_transferBackgrounded &&
            _readingTransferBonus == _transferBonusCheck) {
          _transferBonusCheck++;
        }
        _transferBackgrounded = true;
      } else if (state == AppLifecycleState.resumed && _transferBackgrounded) {
        _transferBackgrounded = false;
        _requestTransferRefresh();
      }
      return;
    }
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _withdrawalExposure++;
    }
    if (state == AppLifecycleState.resumed &&
        ModalRoute.isCurrentOf(context) != false &&
        (_serviceHours['enabled'] == true ||
            _types.any((option) => option['in_service_hours'] is bool))) {
      unawaited(_recheckWithdrawalHours());
    }
  }

  void _requestTransferRefresh() {
    _transferRefreshPending = true;
    _scheduleTransferRefresh();
  }

  void _scheduleTransferRefresh() {
    if (_transferRefreshQueued) return;
    _transferRefreshQueued = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _transferRefreshQueued = false;
      if (_transferRefreshPending) unawaited(_refreshVisibleTransfer());
    });
    binding.ensureVisualUpdate();
  }

  Future<void> _refreshVisibleTransfer() async {
    final owner = _owner;
    bool current() =>
        mounted &&
        !_transferBackgrounded &&
        !_loading &&
        !_busy &&
        !_uncertain &&
        _error == null &&
        owner == _financeOwner(context) &&
        ModalRoute.isCurrentOf(context) != false;
    if (_refreshingTransfer || owner == null || !current()) return;
    _transferRefreshPending = false;
    _refreshingTransfer = true;
    try {
      final app = owner.scope;
      if (app.api.accountCalibrationPending) return;
      await app.refreshWallet();
      if (!current()) return;
      final failed = app.wallet.isEmpty;
      if (_transferWalletRefreshFailed != failed) {
        setState(() => _transferWalletRefreshFailed = failed);
      }
      if (!failed) await _checkTransferBonus(onReappearance: true);
    } on Exception {
      // Entry and submission have their own validation and retry paths.
    } finally {
      _refreshingTransfer = false;
      if (mounted && _transferRefreshPending) _scheduleTransferRefresh();
    }
  }

  bool _sameContext(int revision, _FinanceOwner? owner) =>
      mounted && owner == _financeOwner(context) && revision == _revision;
  bool _current(int revision, _FinanceOwner? owner) =>
      _sameContext(revision, owner) &&
      (ModalRoute.of(context)?.isCurrent ?? true);
  String? _fundingPlatform(Map<String, dynamic> account) {
    if (fundingIsWallet(account)) return 'WALLET';
    final platform = textValue(account['platform']).toUpperCase();
    return ['GTS2', 'MT5'].contains(platform) ? platform : null;
  }

  String _platform(Map<String, dynamic> account) =>
      _fundingPlatform(account) ??
      (throw const ApiException('无法确定资金账户平台，请刷新账户资料'));

  Map<String, dynamic>? _defaultAccount(
    Iterable<Map<String, dynamic>> accounts, {
    bool preferWallet = false,
  }) =>
      (preferWallet ? accounts.where(fundingIsWallet).firstOrNull : null) ??
      accounts.where((a) => textValue(a['type']) == '0').firstOrNull ??
      accounts.where((a) => textValue(a['type']) == '4').firstOrNull ??
      accounts.firstOrNull;

  Future<void> _load() async {
    if (!mounted || _busy || _refreshingRecipient) return;
    final app = AppScope.of(context);
    final owner = _financeOwner(context);
    final ownerChanged = _owner != null && _owner != owner;
    _owner = owner;
    setState(() {
      if (_deposit && ownerChanged) {
        _fromKey = null;
        _channels = [];
        _channelIndex = 0;
        _expandedChannels = false;
        _amount.clear();
        _preset = false;
        _quote = {};
        _quotedDeposit = null;
        _quoteError = null;
        _resolving = false;
        _quoteVersion++;
        _debounce?.cancel();
      }
      _loading = true;
      _error = null;
    });
    try {
      Map<String, dynamic>? permission;
      if (_transfer) {
        try {
          permission = await _readTransferPermission(app);
        } catch (_) {
          permission = null;
        }
        if (!mounted || owner != _financeOwner(context)) return;
        if (permission?['allowed'] != true) {
          _error = permission == null
              ? app.t('please_try_again_later')
              : app.t('no_limit');
          await _blockTransferEntry(owner, noPermission: true);
          return;
        }
      }
      await app.refreshUser(allowMissingAccount: true);
      if (!mounted || owner != _financeOwner(context)) return;
      _owner = owner;
      final selectable = _accounts
          .where((a) => a['${_operation}_allowed'] != false)
          .toList();
      if (_find(_fromKey) == null) {
        final route = ModalRoute.of(context)?.settings;
        final args = {
          ...?Uri.tryParse(route?.name ?? '')?.queryParameters,
          ...asMap(route?.arguments),
        };
        final explicitId = textValue(
          args['walletId'] ?? args['wallet_id'] ?? args['id'],
        );
        if (explicitId.isNotEmpty) {
          final explicit = resolveAssetDetailAccount(
            args: args,
            wallets: selectable.where(fundingIsWallet).toList(),
            tradingAccounts: selectable
                .where((a) => !fundingIsWallet(a))
                .toList(),
            currentAccount: app.account,
            platform: app.platform,
          );
          if (explicit == null) {
            throw const ApiException('指定账户当前不能进行此资金操作，请返回资产页重新选择');
          }
          _fromKey = fundingAccountKey(explicit);
        }
        if (explicitId.isEmpty) {
          final preferred = _defaultAccount(
            selectable,
            preferWallet:
                args['type'] == 'wallet' ||
                (_transfer && args['type'] != 'real'),
          );
          _fromKey = preferred == null ? null : fundingAccountKey(preferred);
        }
      }
      if (_transfer) {
        final missing = _missingTransferVerifications(app, permission!);
        if (missing.isNotEmpty) {
          _error = '请先完成内部划转所需的账户验证';
          await _blockTransferEntry(owner, missing: missing);
          return;
        }
        final candidates = selectable
            .where(
              (a) =>
                  _from != null &&
                  fundingIsWallet(a) != fundingIsWallet(_from!),
            )
            .toList();
        if (_to == null ||
            _from == null ||
            fundingIsWallet(_to!) == fundingIsWallet(_from!)) {
          final preferred = _defaultAccount(candidates);
          _toKey = preferred == null ? null : fundingAccountKey(preferred);
        }
      } else if (_deposit) {
        final data = asMap(
          await app.api.get('/violet/api/finance/get/pay_channel/list'),
        );
        if (!mounted || owner != _financeOwner(context)) return;
        final oldId = textValue(_channel['id']);
        _channels = asMaps(data['pay_channels']);
        final index = _channels.indexWhere(
          (item) => textValue(item['id']) == oldId,
        );
        _channelIndex = index < 0 ? 0 : index;
      } else {
        await _loadWithdrawal();
      }
      if (mounted && owner == _financeOwner(context)) {
        _revision++;
        if (_withdraw) {
          _queueWithdrawalQuote();
        } else {
          _queueQuote(
            preset: _deposit && _preset && _channelHasAmount(_amount.text),
          );
        }
      }
    } catch (e) {
      if (mounted && owner == _financeOwner(context)) _error = '$e';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
    if (mounted && owner == _financeOwner(context)) {
      unawaited(_checkOutgoingAccount());
    }
  }

  Future<void> _checkOutgoingAccount() async {
    final owner = _owner, key = _fromKey;
    if (_deposit ||
        owner == null ||
        key == null ||
        _loading ||
        _busy ||
        _uncertain ||
        _error != null ||
        _transferBackgrounded ||
        !_current(_revision, owner)) {
      return;
    }
    final selection = (owner, key);
    final changed = _outgoingAccount != selection;
    _outgoingAccount = selection;
    if (textValue(_from?['type']) == '4') {
      if (changed) {
        if (_transfer) _transferBonusCheck++;
        final revision = _revision;
        await _showTrialOutgoing(() => _current(revision, owner));
      }
    } else if (_transfer) {
      await _checkTransferBonus();
    } else {
      await _checkWithdrawalBonus(owner, key);
    }
  }

  Future<void> _showTrialOutgoing(bool Function() isActive) async {
    final app = AppScope.of(context);
    final deposit = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _TrialOutgoingDialog(app),
    );
    if (deposit == true && mounted && isActive()) {
      await openLink(context, '/mine/wallet/diposit');
    }
  }

  Future<void> _checkWithdrawalBonus(_FinanceOwner owner, String key) async {
    final app = owner.scope;
    final exposure = _withdrawalExposure;
    bool active() =>
        mounted &&
        owner == _financeOwner(context) &&
        key == _fromKey &&
        exposure == _withdrawalExposure &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.hidden &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused &&
        textValue(_from?['type']) == '0' &&
        app.loggedIn &&
        app.api.isCustomer &&
        !app.api.accountCalibrationPending &&
        ModalRoute.isCurrentOf(context) != false;
    if (_checkedWithdrawalBonusOwner == owner || !active()) return;
    _checkedWithdrawalBonusOwner = owner;
    final BonusSettlement? activity;
    try {
      activity = await BonusSettlement.read(
        app,
        isActive: () => active() && !_busy && !_uncertain,
      );
    } on Exception {
      // Entry failures leave the form available. Submit still rechecks the activity.
      return;
    }
    if (!mounted ||
        activity == null ||
        !active() ||
        _busy ||
        _uncertain ||
        _refreshingRecipient) {
      return;
    }
    final confirmed = await showBonusSettlement(
      context,
      activity,
      isActive: active,
      operation: 'withdraw',
    );
    if (!confirmed || !active() || _busy || _uncertain) return;
    setState(() => _busy = true);
    try {
      await _applyFundingBonus(app, activity, isActive: active);
    } on Exception catch (error) {
      if (mounted && active()) showBonusSettlementNotice(context, '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _transferBonusEligible =>
      _transfer &&
      textValue(_from?['type']) == '0' &&
      _to != null &&
      fundingIsWallet(_to!);

  Future<void> _checkTransferBonus({bool onReappearance = false}) async {
    final check = ++_transferBonusCheck;
    if (!_transferBonusEligible ||
        _loading ||
        _error != null ||
        _busy ||
        _uncertain ||
        _transferBackgrounded) {
      return;
    }
    final app = AppScope.of(context);
    final owner = _owner;
    final pair = (_fromKey, _toKey);
    bool active() =>
        mounted &&
        owner == _financeOwner(context) &&
        check == _transferBonusCheck &&
        pair == (_fromKey, _toKey) &&
        app.loggedIn &&
        app.api.isCustomer &&
        !app.api.accountCalibrationPending &&
        _transferBonusEligible &&
        ModalRoute.isCurrentOf(context) != false;
    if (!active()) return;

    final BonusSettlement? activity;
    _readingTransferBonus = check;
    try {
      activity = await BonusSettlement.read(
        app,
        isActive: () => active() && !_busy && !_transferBackgrounded,
      );
    } on Exception {
      // An entry check must not prevent choosing accounts. Submit rechecks it.
      return;
    } finally {
      if (_readingTransferBonus == check) _readingTransferBonus = null;
    }
    if (!mounted || !active() || _busy || _transferBackgrounded) return;
    if (activity == null) {
      _presentedTransferBonus = null;
      return;
    }
    final presentation = (owner, pair.$1, pair.$2, textValue(activity.id));
    if (onReappearance && _presentedTransferBonus == presentation) return;
    _presentedTransferBonus = presentation;
    final confirm = await showBonusSettlement(
      context,
      activity,
      isActive: active,
      operation: 'transfer',
    );
    if (!confirm || !active() || _busy) return;

    setState(() => _busy = true);
    try {
      // A confirmation opened on entry settles the activity only. The customer
      // still needs to choose an amount and initiate the transfer themselves.
      await _applyFundingBonus(app, activity, isActive: active);
    } on Exception catch (error) {
      if (mounted && active()) showBonusSettlementNotice(context, '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _applyFundingBonus(
    AppState app,
    BonusSettlement activity, {
    required bool Function() isActive,
  }) async {
    final applied = await activity.apply(app, isActive: isActive);
    if (!isActive()) return false;
    // 等待结算超时时，仍需用最新的资产数据更新可划转额度。
    if (applied || _transfer) {
      await app.refreshUser(allowMissingAccount: true);
    }
    if (!mounted || !isActive()) return false;
    if (applied) {
      showBonusSettlementNotice(
        context,
        app.t('bonusActivity.settlementSuccess'),
      );
    }
    return applied;
  }

  Future<Map<String, dynamic>> _readTransferPermission(AppState app) async =>
      asMaps(
            asMap(
              await app.api.get('/violet/api/user/get/verification_config'),
            )['permissions'],
          )
          .where(
            (permission) => permission['permission'] == 'internal_transfer',
          )
          .firstOrNull ??
      {};

  List<String> _missingTransferVerifications(
    AppState app,
    Map<String, dynamic> permission, {
    bool requireFundsPassword = false,
  }) {
    final requirements = permission['kyc_verification_config'];
    final keys = <String>{
      if (requirements is List) ...requirements.whereType<String>(),
      if (requireFundsPassword) 'set_funds_pwd',
    };
    const statuses = {
      'set_funds_pwd': 'funds_password_status',
      'bind_tel': 'tel_bind_status',
      'document_verify': 'identity_status',
      'bankcard_verify': 'bank_card_status',
      'ewallet_verify': 'wallet_binding_status',
    };
    return keys.where((key) {
      final value = app.user[statuses[key]];
      return key == 'document_verify'
          ? textValue(value) != '2'
          : ![true, 1, '1'].contains(value);
    }).toList();
  }

  Future<bool> _showTransferGuidance({required List<String> missing}) =>
      showFundingKycGuidance(context, {
        'operation': 'TRANSFER',
        'entry': {
          'allowed': false,
          'reason': 'ACTION_REQUIRED',
          'message': '请先完成内部划转所需的账户验证',
          'verifications': missing,
        },
      });

  Future<bool?> _showTransferNoPermission() {
    final t = AppScope.of(context).t;
    return showModalBottomSheet<bool>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      showDragHandle: false,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheet) {
        final primaryText = configuredColor(sheet, 'var(--color-text)');
        final secondaryText = configuredColor(sheet, 'var(--color-text-2)');
        final muted = configuredColor(sheet, 'var(--color-text-3)');
        final buttonShape = RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
        );
        const buttonText = TextStyle(fontSize: 16, fontWeight: FontWeight.w700);
        void dismiss() => Navigator.pop(sheet, false);

        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 40, 20, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        t('no_limit'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 18,
                          color: primaryText,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        t('temp_unable_use'),
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 14, color: secondaryText),
                      ),
                      const SizedBox(height: 32),
                      FilledButton(
                        key: const ValueKey('funding-kyc-close'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(44),
                          shape: buttonShape,
                          textStyle: buttonText,
                        ),
                        onPressed: dismiss,
                        child: Text(t('i_know')),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(44),
                          backgroundColor:
                              Theme.of(sheet).brightness == Brightness.dark
                              ? configuredColor(sheet, 'var(--color-bg-card-2)')
                              : const Color(0xfff7f7f7),
                          foregroundColor: primaryText,
                          shape: buttonShape,
                          textStyle: buttonText,
                        ),
                        onPressed: () => Navigator.pop(sheet, true),
                        child: Text(t('online_custom')),
                      ),
                    ],
                  ),
                ),
                PositionedDirectional(
                  top: 4,
                  end: 4,
                  child: IconButton(
                    key: const ValueKey('transfer-permission-dismiss'),
                    tooltip: MaterialLocalizations.of(sheet).closeButtonTooltip,
                    iconSize: 20,
                    color: muted,
                    onPressed: dismiss,
                    icon: const Icon(Icons.close),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _blockTransferEntry(
    _FinanceOwner owner, {
    bool noPermission = false,
    List<String> missing = const [],
  }) async {
    if (ModalRoute.isCurrentOf(context) == false) return;
    setState(() => _loading = false);
    final contact = noPermission ? await _showTransferNoPermission() : false;
    if (!noPermission) await _showTransferGuidance(missing: missing);
    if (mounted &&
        owner == _financeOwner(context) &&
        ModalRoute.isCurrentOf(context) != false) {
      final navigator = Navigator.of(context);
      await navigator.maybePop();
      if (contact == true &&
          navigator.mounted &&
          _financeAppOwner(owner.scope) == owner) {
        await navigator.pushNamed('/mine/service');
      }
    }
  }

  Future<Map<String, dynamic>> _readWithdrawalTypes(
    AppState app,
    Map<String, dynamic> from,
  ) async => asMap(
    await app.api.get(
      '/violet/api/finance/get/withdrawal_types',
      query: {'account_currency': from['currency']},
    ),
  );

  void _scheduleWithdrawalReopen({int after = 0}) {
    _withdrawalReopen?.cancel();
    final next = _types
        .where((option) => option['in_service_hours'] == false)
        .map((option) => int.tryParse(textValue(option['next_open_at'])) ?? 0)
        .where((boundary) => boundary > after)
        .fold<int?>(
          null,
          (earliest, boundary) =>
              earliest == null ? boundary : math.min(earliest, boundary),
        );
    if (next == null) return;
    final delay = next - DateTime.now().millisecondsSinceEpoch;
    if (delay > const Duration(days: 1).inMilliseconds) return;
    _withdrawalReopen = Timer(
      Duration(milliseconds: math.max(delay, 0) + 1000),
      () => unawaited(_recheckWithdrawalHours(after: next)),
    );
  }

  Future<void> _recheckWithdrawalHours({int after = 0}) async {
    if (_busy || _loading) return;
    try {
      await _refreshWithdrawalHours(after: after);
    } catch (_) {}
  }

  Future<void> _refreshWithdrawalHours({int after = 0}) async {
    final from = _from;
    if (from == null) return;
    final owner = _financeOwner(context), key = _fromKey;
    if (_owner != owner) return;
    final version = ++_hoursVersion;
    final data = await _readWithdrawalTypes(AppScope.of(context), from);
    if (!mounted ||
        owner != _financeOwner(context) ||
        key != _fromKey ||
        version != _hoursVersion) {
      return;
    }
    final fresh = {
      for (final option in asMaps(data['types'])) option['type']: option,
    };
    setState(() {
      _serviceHours = asMap(data['service_hours']);
      _types = _types.map((option) {
        final updated = fresh[option['type']];
        return {
          ...option,
          'in_service_hours': updated == null
              ? false
              : updated['in_service_hours'],
          'next_open_at': updated?['next_open_at'],
          'next_open': updated?['next_open'],
        };
      }).toList();
    });
    _scheduleWithdrawalReopen(after: after);
  }

  Future<void> _loadWithdrawal() async {
    _withdrawalReopen?.cancel();
    final version = ++_hoursVersion;
    final from = _from;
    if (from == null) return;
    final app = AppScope.of(context);
    final key = fundingAccountKey(from);
    final owner = _financeOwner(context);
    final data = await _readWithdrawalTypes(app, from);
    if (!mounted ||
        owner != _financeOwner(context) ||
        _fromKey != key ||
        version != _hoursVersion) {
      return;
    }
    _serviceHours = asMap(data['service_hours']);
    _types = asMaps(data['types'])
        .where((t) => ['BankCard', 'Wallet', 'AliPay'].contains(t['type']))
        .toList();
    _templates = asMaps(data['templates']);
    _networks = data['crypto_networks'] is List
        ? (data['crypto_networks'] as List).map((v) => '$v').toList()
        : null;
    final methods = _types.map((t) => textValue(t['type'])).toList();
    final values = await Future.wait(
      methods.map((type) async {
        try {
          return (type, await _readRecipients(app, type));
        } on Exception {
          return (type, null);
        }
      }),
    );
    if (!mounted ||
        owner != _financeOwner(context) ||
        _fromKey != key ||
        version != _hoursVersion) {
      return;
    }
    _recipientErrors.clear();
    _recipients = {};
    for (final (type, recipients) in values) {
      if (recipients == null) {
        _recipientErrors.add(type);
      } else {
        _recipients[type] = recipients;
      }
    }
    final previousType = _type;
    final fallback = methods.contains(_type) ? _type : methods.firstOrNull;
    _type = _targetsFor(fallback ?? '').isNotEmpty
        ? fallback!
        : methods.where((type) => _targetsFor(type).isNotEmpty).firstOrNull ??
              fallback ??
              _type;
    if (_type != previousType || _recipient == null) {
      _recipientKey = textValue(_targets.firstOrNull?['id']);
    }
    _scheduleWithdrawalReopen();
  }

  Future<List<Map<String, dynamic>>> _readRecipients(
    AppState app,
    String type,
  ) async {
    final (family, list) = switch (type) {
      'BankCard' => ('bank_card', 'bank_cards'),
      'Wallet' => ('e_wallet', 'e_wallets'),
      _ => ('alipay', 'alipay_accounts'),
    };
    final data = asMap(await app.api.get('/violet/api/user/get/$family/list'));
    return asMaps(data[list]);
  }

  void _queueWithdrawalQuote({bool resetAmount = false}) {
    if (resetAmount) {
      _amount.clear();
      _preset = false;
    }
    if (_recipient != null && _amount.text.isEmpty) {
      final fallback = textValue(
        _defaultWithdrawalAmount?['target_currency_amount'],
      );
      if (fallback.isNotEmpty) {
        _amount.text = fallback;
        _preset = true;
      }
    }
    _queueQuote(preset: _preset);
  }

  void _queueQuote({bool preset = false, bool manualDepositEdit = false}) {
    _debounce?.cancel();
    _quoteVersion++;
    _quote = {};
    _quotedDeposit = null;
    _quoteError = null;
    final depositInput = _deposit ? _depositQuoteInput : null;
    final amount = _deposit ? null : _Decimal.parse(_amount.text);
    if (_transfer ||
        (_deposit
            ? depositInput == null
            : amount == null ||
                  amount.compare(_Decimal.zero) <= 0 ||
                  _from == null ||
                  _recipient == null)) {
      if (mounted) setState(() => _resolving = false);
      return;
    }
    final quoteVersion = _quoteVersion;
    setState(() {
      _resolving = true;
      _preset = preset;
    });
    _debounce = Timer(
      Duration(milliseconds: _deposit ? (manualDepositEdit ? 120 : 0) : 400),
      () => _resolveQuote(quoteVersion, depositInput),
    );
  }

  Future<void> _resolveQuote(
    int version,
    _DepositQuoteInput? depositInput,
  ) async {
    final app = AppScope.of(context);
    final owner = _financeOwner(context);
    final from = _from;
    bool current() =>
        mounted &&
        owner == _financeOwner(context) &&
        version == _quoteVersion &&
        (depositInput == null || depositInput == _depositQuoteInput);
    final value = _amount.text.trim();
    try {
      if (from == null || !current()) return;
      final result = depositInput != null
          ? await app.api.get(
              '/violet/api/finance/get/deposit_quote',
              query: {
                'pay_channel_id': depositInput.channel,
                'amount': depositInput.amount,
                'account': depositInput.account,
                'account_platform': depositInput.platform,
              },
            )
          : await app.api.post('/violet/api/finance/get/reverse_calc', {
              'target_currency_amount': value,
              'account_currency': from['currency'],
              'draw_currency': _draw,
            });
      if (!current()) return;
      final quote = asMap(result);
      if (depositInput != null) {
        final credit = textValue(quote['credited_amount']);
        final creditedCurrency = textValue(quote['credited_currency']).trim();
        final paymentCurrency = textValue(quote['payment_currency']).trim();
        if (!RegExp(r'^\d+(?:\.\d+)?$').hasMatch(credit) ||
            creditedCurrency.isEmpty ||
            paymentCurrency.isEmpty) {
          return;
        }
        quote['credited_amount'] = credit;
        quote['credited_currency'] = creditedCurrency;
        quote['payment_currency'] = paymentCurrency;
      }
      setState(() {
        _quote = quote;
        _quotedDeposit = depositInput;
      });
    } catch (e) {
      if (current()) {
        setState(() => _quoteError = '$e');
      }
    } finally {
      if (mounted && version == _quoteVersion) {
        setState(() => _resolving = false);
      }
    }
  }

  Future<void> _selectAccount({bool destination = false}) async {
    if (_busy || _uncertain) return;
    final owner = _owner;
    final checkAtOpen = _readingTransferBonus;
    final other = destination ? _from : _to;
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _financeOwner(context) != owner
          ? const Padding(
              padding: EdgeInsets.all(24),
              child: Text('账户身份已变化，请关闭后重新选择'),
            )
          : SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .7,
                ),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final a in _accounts.where(
                      (a) =>
                          !_transfer ||
                          other == null ||
                          fundingIsWallet(a) != fundingIsWallet(other),
                    ))
                      ListTile(
                        enabled: a['${_operation}_allowed'] != false,
                        leading: S86Image(
                          fundingIsWallet(a)
                              ? 'assets/images/profile/wallet.svg'
                              : 'assets/images/profile/account_0.svg',
                          width: 28,
                          height: 28,
                        ),
                        title: Text(_accountLabel(a)),
                        subtitle: Text(
                          a['${_operation}_allowed'] == false
                              ? '该账户未开放此资金操作'
                              : '${money(a['balance'])} ${a['currency']}',
                        ),
                        trailing:
                            (destination ? _toKey : _fromKey) ==
                                fundingAccountKey(a)
                            ? const Icon(Icons.check_circle)
                            : null,
                        onTap: a['${_operation}_allowed'] == false
                            ? null
                            : () =>
                                  Navigator.pop(context, fundingAccountKey(a)),
                      ),
                  ],
                ),
              ),
            ),
    );
    if (!mounted || owner != _financeOwner(context)) {
      return;
    }
    final recheckAfterPicker =
        checkAtOpen != null &&
        checkAtOpen == _transferBonusCheck &&
        _readingTransferBonus == null;
    if (selected == null) {
      if (recheckAfterPicker) unawaited(_checkTransferBonus());
      return;
    }
    final changed = selected != (destination ? _toKey : _fromKey);
    if (_deposit && !changed) return;
    if (changed && _withdraw) _withdrawalExposure++;
    setState(() {
      if (destination) {
        _toKey = selected;
      } else {
        _fromKey = selected;
      }
      _revision++;
      if (!_deposit) _amount.clear();
      _queueQuote(preset: _deposit && _preset);
    });
    if (_transfer && (changed || recheckAfterPicker)) {
      unawaited(_checkOutgoingAccount());
    }
    if (!_deposit && !_transfer) {
      setState(() => _loading = true);
      try {
        await _loadWithdrawal();
        if (mounted && owner == _financeOwner(context)) {
          _queueWithdrawalQuote();
        }
      } catch (e) {
        if (mounted && owner == _financeOwner(context)) _error = '$e';
      } finally {
        if (mounted) setState(() => _loading = false);
      }
      if (mounted && owner == _financeOwner(context) && changed) {
        unawaited(_checkOutgoingAccount());
      }
    }
  }

  String _accountLabel(Map<String, dynamic> account) {
    final t = AppScope.of(context).t;
    if (fundingIsWallet(account)) {
      return '${t('wallet_account_title')} ${textValue(account['currency'])}';
    }
    final name = textValue(account['wallet_name']);
    final title =
        ['0', '4'].contains(textValue(account['type'])) || name.isEmpty
        ? t('real_account_title')
        : name;
    return '$title ${textValue(account['id'])}'.trim();
  }

  Future<bool> _confirm(
    String title,
    String message, {
    String confirm = '确认',
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            TextButton(
              key: const ValueKey('funding-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(confirm),
            ),
          ],
        ),
      ) ==
      true;
  Future<void> _showTransferProcessing(
    AppState app,
    _FinanceOwner owner,
    _PendingTransfer intent,
    String amount,
    String walletId,
  ) async {
    setState(() {
      _pendingTransfers.add(intent);
      _amount.clear();
      _quote = {};
    });
    unawaited(app.refreshWallet(afterWrite: true));
    _transferRecheck?.cancel();
    _transferRecheck = Timer(const Duration(seconds: 75), () {
      if (mounted && owner == _financeOwner(context)) {
        unawaited(app.refreshWallet());
      }
    });
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final details = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(app.t('transfer_processing_title')),
        content: Text(
          [
            if (amount.isNotEmpty) amount,
            app.t('transfer_processing_desc'),
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(app.t('i_know')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(app.t('transfer_processing_view_detail')),
          ),
        ],
      ),
    );
    if (details == true && mounted && owner == _financeOwner(context)) {
      await openLink(
        context,
        '/mine/wallet/info',
        params: {
          'kind': 'wallet',
          'type': 'wallet',
          if (walletId.isNotEmpty) 'walletId': walletId,
        },
      );
    }
  }

  Future<bool> _activities(int revision, _FinanceOwner? owner) async {
    final app = AppScope.of(context);
    final from = _from, to = _to;
    if (from == null) return false;
    if (!_deposit && textValue(from['type']) == '4') {
      await _showTrialOutgoing(() => _current(revision, owner));
      return false;
    }
    final target = _deposit ? from : to;
    if ((_deposit || _transfer) &&
        target != null &&
        textValue(target['type']) == '4') {
      final trial = asMap(
        await app.api.get('/violet/api/trial_activity/progress'),
      );
      if (!mounted || !_current(revision, owner)) return false;
      final expiry = _financialNumber(trial['reward_expiry_time']) ?? 0;
      if (trial['is_participated'] == true &&
          expiry > DateTime.now().millisecondsSinceEpoch ~/ 1000) {
        final confirmed = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _TrialFundingDialog(app),
        );
        if (confirmed != true) {
          return false;
        }
        if (!_current(revision, owner)) return false;
      }
    }
    if (!_deposit &&
        textValue(from['type']) == '0' &&
        (!_transfer || _transferBonusEligible)) {
      bool active() => _current(revision, owner);
      final activity = await BonusSettlement.read(app, isActive: active);
      if (!mounted || !active()) return false;
      if (activity != null) {
        if (!await showBonusSettlement(
          context,
          activity,
          isActive: active,
          operation: _operation,
        )) {
          return false;
        }
        if (!await _applyFundingBonus(app, activity, isActive: active)) {
          return false;
        }
        final validation = _validation();
        if (validation != null) throw ApiException(validation);
      }
    }
    return _current(revision, owner);
  }

  String? _validation() {
    if (_outsideHours) return _withdrawalClosed;
    if (_refreshingRecipient) {
      return AppScope.of(context).t('please_try_again_later');
    }
    final from = _from;
    if (from == null) return '暂无可用于此操作的账户';
    if (from['${_operation}_allowed'] == false) return '该账户未开放此资金操作';
    final raw = _amount.text.trim();
    final positive = _Decimal.parse(raw);
    if (positive == null || positive.compare(_Decimal.zero) <= 0) {
      return '请输入有效金额';
    }
    if (_transfer) {
      final to = _to;
      if (to == null || fundingIsWallet(to) == fundingIsWallet(from)) {
        return '仅支持钱包与交易账户之间划转';
      }
      if (textValue(from['id']) == textValue(to['id'])) return '不能选择同一个账户进行划转';
      if (to['transfer_allowed'] == false) return '目标账户未开放内部划转';
      final fromKey = fundingAccountKey(from), toKey = fundingAccountKey(to);
      if (_pendingTransfers.any(
        (intent) =>
            intent.user == _owner?.user &&
            intent.from == fromKey &&
            intent.to == toKey &&
            intent.amount.compare(positive) == 0,
      )) {
        return AppScope.of(context).t('transfer_processing_desc');
      }
      if ((_financialNumber(raw) ?? 0) >
          fundingAvailable(from, transfer: true)) {
        return '划转金额超过当前可划转金额';
      }
      return null;
    }
    final error = fundingAmountError(
      raw,
      _deposit ? _channel : _template,
      custom: !_preset,
      realAccount: textValue(from['type']) == '0',
    );
    if (error != null) return error;
    if (_deposit) {
      if (_channels.isEmpty) return '暂无可用入金通道';
      final t = AppScope.of(context).t;
      if (_fundingPlatform(from) == null) return t('account_platform_unknown');
      final quote = _depositQuote;
      final credited = _Decimal.parse(textValue(quote['credited_amount']));
      if (quote['can_submit'] != true ||
          credited == null ||
          credited.compare(_Decimal.zero) <= 0) {
        return t('please_try_again_later');
      }
      return null;
    }
    if (_recipient == null) return '请选择已认证并启用的收款账户';
    if (textValue(
      _recipient![_type == 'BankCard'
          ? 'card_number'
          : _type == 'Wallet'
          ? 'payment_address'
          : 'account'],
    ).isEmpty) {
      return '收款账户资料不完整，请刷新或联系客户服务';
    }
    if (_draw.toUpperCase() == 'CNY' && !RegExp(r'^[1-9]\d*$').hasMatch(raw)) {
      return '人民币到账金额须为正整数元';
    }
    final rate = _financialNumber(_quote['exchange_rate']);
    if (_resolving || rate == null || !rate.isFinite || rate <= 0) {
      return '请等待金额反算和汇率加载完成';
    }
    final deduction = _financialNumber(_quote['withdraw_amount']);
    final fee = _withdrawalFee;
    final net = deduction == null || fee == null ? null : deduction - fee;
    if (deduction == null ||
        deduction <= 0 ||
        net == null ||
        !net.isFinite ||
        net <= 0) {
      return '扣款金额或手续费无效，请重新计算';
    }
    final available = fundingAvailable(from);
    if (!available.isFinite || deduction > available) {
      return '出金金额超过当前可提现额度';
    }
    if (_draw.toUpperCase() != 'CNY') {
      final sameCurrency =
          textValue(from['currency']).toUpperCase() == _draw.toUpperCase();
      final check = sameCurrency ? deduction : _financialNumber(raw);
      if (check == null || !check.isFinite) return '请输入有效金额';
      if ((check - check.round()).abs() > .00000001) return '此出金方式的金额须为整数';
    }
    return null;
  }

  Future<void> _submit() async {
    if (_busy ||
        _uncertain ||
        _resolving ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    final validation = _validation();
    if (validation != null) {
      showMessage(context, validation);
      return;
    }
    final app = AppScope.of(context);
    final revision = _revision, owner = _financeOwner(context);
    var wrote = false;
    Map<String, dynamic>? fundingRequest;
    if (_transfer) _transferBonusCheck++;
    setState(() => _busy = true);
    try {
      if (!_deposit &&
          !_transfer &&
          _draw.toUpperCase() == 'CNY' &&
          _withdrawConfirmedRevision != revision) {
        if (!await _confirm(
              app.t('withdraw_confirm_details'),
              _withdrawSummary(),
              confirm: app.t('withdraw_confirm_submit_and'),
            ) ||
            !_current(revision, owner)) {
          return;
        }
        setState(() => _withdrawConfirmedRevision = revision);
      }
      if (!_deposit &&
          !_transfer &&
          (_restrictedHours ||
              _withdrawalOption?['in_service_hours'] is bool)) {
        await _refreshWithdrawalHours();
        if (!_current(revision, owner)) return;
        if (_outsideHours) throw ApiException(_withdrawalClosed);
      }
      await app.refreshUser(allowMissingAccount: true);
      if (!mounted || !_current(revision, owner)) return;
      final refreshedValidation = _validation();
      if (refreshedValidation != null) throw ApiException(refreshedValidation);
      if (_deposit && await _showDepositRequirements(app, revision, owner)) {
        return;
      }
      if (!_deposit &&
          (!await _activities(revision, owner) || !_current(revision, owner))) {
        return;
      }
      final from = _from;
      if (from == null) return;
      String? password;
      if (_transfer) {
        final permission = await _readTransferPermission(app);
        if (!mounted || !_current(revision, owner)) return;
        if (permission['allowed'] != true) {
          throw const ApiException('当前用户没有内部转账权限');
        }
        final missing = _missingTransferVerifications(
          app,
          permission,
          requireFundsPassword: true,
        );
        if (missing.isNotEmpty) {
          await _showTransferGuidance(missing: missing);
          return;
        }
        password = await promptFundingPassword(context);
        if (password == null || !_current(revision, owner)) return;
      } else {
        final prepare = fundingRequest = <String, dynamic>{
          'operation': _deposit ? 'DEPOSIT' : 'WITHDRAWAL',
        };
        if (!_deposit) {
          prepare['payout_type'] = _type == 'BankCard'
              ? 'BANK_CARD'
              : _type == 'Wallet'
              ? 'E_WALLET'
              : 'OTHER';
          if (_type == 'BankCard') prepare['bank_card_id'] = _recipient!['id'];
          if (_type == 'Wallet') prepare['e_wallet_id'] = _recipient!['id'];
        }
        final view = await prepareFundingKyc(app, prepare);
        if (!mounted || !_current(revision, owner)) return;
        if (!await showFundingKycGuidance(context, view, request: prepare) ||
            !mounted ||
            !_current(revision, owner)) {
          return;
        }
        if (!_deposit && view['funds_password_input_required'] == true) {
          password = await promptFundingPassword(context);
          if (password == null || !_current(revision, owner)) return;
        }
        if (_deposit &&
            (!await _activities(revision, owner) ||
                !_current(revision, owner))) {
          return;
        }
      }
      if (!mounted || !_current(revision, owner)) return;
      final finalValidation = _validation();
      if (finalValidation != null) throw ApiException(finalValidation);
      wrote = true;
      dynamic result;
      if (_deposit) {
        result = await app.api.get(
          '/violet/api/finance/get/payment_address',
          query: {
            'pay_channel_id': _channel['id'],
            'amount': _amount.text.trim(),
            'account': from['id'],
            'account_platform': _platform(from),
            'currency': _channel['currency'],
          },
        );
      } else if (_transfer) {
        final to = _to!;
        final amount = _amount.text.trim();
        try {
          result = await app.api.post('/violet/api/finance/add/transaction', {
            'from_account': from['id'],
            'from_account_platform': _platform(from),
            'to_account': to['id'],
            'to_account_platform': _platform(to),
            'amount': amount,
            'funds_password': password,
          });
        } on ApiException catch (error) {
          if (error.outcomeUnknown || error.code != 140027) rethrow;
          if (_sameContext(revision, owner)) {
            final wallet = fundingIsWallet(to) ? to : from;
            await _showTransferProcessing(
              app,
              owner,
              (
                user: owner.user,
                from: fundingAccountKey(from),
                to: fundingAccountKey(to),
                amount: _Decimal.parse(amount)!,
              ),
              amount,
              textValue(wallet['id']),
            );
          }
          return;
        }
      } else {
        final recipient = _recipient!;
        final payload = <String, dynamic>{
          'type': _type,
          'id': recipient['id'],
          'account': textValue(
            recipient[_type == 'BankCard'
                ? 'card_number'
                : _type == 'Wallet'
                ? 'payment_address'
                : 'account'],
          ),
          'amount': textValue(_quote['withdraw_amount']),
          'target_currency_amount': _draw.toUpperCase() == 'CNY'
              ? _amount.text.trim()
              : (_financialNumber(_amount.text) ?? 0).toStringAsFixed(2),
          'with_account': from['id'],
          'with_account_platform': _platform(from),
        };
        while (true) {
          try {
            result = await app.api.post('/violet/api/finance/add/withdrawal', {
              ...payload,
              if (password != null && password.isNotEmpty)
                'funds_password': password,
            });
            break;
          } on ApiException catch (error) {
            final rejection = asMap(error.data);
            final entry = asMap(rejection['entry']);
            if (error.outcomeUnknown ||
                error.code != 20094 ||
                (rejection['operation'] == 'WITHDRAWAL' &&
                    (entry['allowed'] != true ||
                        rejection['funds_password_input_required'] != true))) {
              rethrow;
            }
            if (!mounted || !_current(revision, owner)) return;
            password = await promptFundingPassword(
              context,
              error: error.message,
            );
            if (password == null || !_current(revision, owner)) return;
            final validation = _validation();
            if (validation != null) throw ApiException(validation);
          }
        }
      }
      if (!mounted || !_sameContext(revision, owner)) return;
      if (!(ModalRoute.of(context)?.isCurrent ?? true)) {
        setState(() {
          _uncertain = true;
          if (_deposit) _skipFirstDepositReminder = true;
          _amount.clear();
          _quote = {};
        });
        return;
      }
      final data = asMap(result);
      if (!_deposit && textValue(data['order_id']).trim().isEmpty) {
        setState(() => _uncertain = true);
        throw const ApiException('资金服务没有返回可核对的订单号，请先查看资金流水');
      }
      if (_deposit) {
        if ((result != null && result is! Map) ||
            (data['pay_url'] != null && data['pay_url'] is! String)) {
          throw const ApiException.unknownOutcome('支付服务返回格式不正确');
        }
        final url = textValue(data['pay_url']).trim();
        if (url.isEmpty) {
          setState(() {
            _uncertain = true;
            _amount.clear();
            _quote = {};
          });
          showMessage(context, '支付请求已返回，但没有可用支付地址，请先核对资金流水');
          return;
        }
        _skipFirstDepositReminder = true;
        _amount.clear();
        _quote = {};
        final uri = Uri.tryParse(url);
        if (uri == null ||
            ['javascript', 'data', 'file', 'content'].contains(uri.scheme)) {
          throw const ApiException('支付服务返回的地址不可打开，请联系客服');
        }
        if (uri.scheme == 'https' || uri.scheme == 'http') {
          if (!mounted) return;
          await openLink(context, url, params: {'presentation': 'h5'});
        } else {
          if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
            throw const ApiException('无法打开支付应用，请核对安装状态并在资金流水查看本次订单');
          }
        }
      } else {
        _amount.clear();
        _quote = {};
        try {
          await app.refreshUser(allowMissingAccount: true);
        } catch (_) {
          /* 已收到受理结果，余额刷新失败不改变该结果。 */
        }
        if (!mounted || !_current(revision, owner)) return;
        if (!mounted) return;
        final zone = await SharedPreferences.getInstance()
            .then((p) => p.getInt('s86.timezone') ?? 8)
            .catchError((_) => 8);
        if (!mounted || !_current(revision, owner)) return;
        final timestamp =
            [
                  'order_time',
                  'timestamp',
                  'transaction_time',
                  'created_at',
                  'completion_time',
                  'success_time',
                ]
                .map((key) => _financialNumber(data[key]))
                .whereType<num>()
                .where((value) => value > 0 && value.isFinite)
                .firstOrNull;
        final completedAt = timestamp == null
            ? DateTime.now().millisecondsSinceEpoch ~/ 1000
            : timestamp > 1e12
            ? timestamp ~/ 1000
            : timestamp.toInt();
        if (!mounted) return;
        await Navigator.pushReplacement(
          context,
          MaterialPageRoute<void>(
            builder: (_) => _FundingReceiptPage(
              transfer: _transfer,
              receipt: data,
              from: from,
              to: _to ?? {},
              owner: owner,
              time: _time(completedAt, offsetHours: zone),
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted || owner != _financeOwner(context)) return;
      if (wrote &&
          (e is! ApiException ||
              e.outcomeUnknown ||
              e.code == null ||
              (_deposit && (e.code == 408 || e.code == 429)) ||
              (e.code! >= 200 && e.code! < 400) ||
              (e.code! >= 500 && e.code! < 600))) {
        setState(() {
          _uncertain = true;
          if (_deposit) _skipFirstDepositReminder = true;
        });
        _amount.clear();
        _quote = {};
        showMessage(context, '暂未确认资金请求结果，请先核对资金流水或联系客服，请勿重复提交');
      } else if (e is ApiException && asMap(e.data)['entry'] is Map) {
        final view = asMap(e.data);
        await showFundingKycGuidance(context, view, request: fundingRequest);
        if (mounted && owner == _financeOwner(context)) {
          showMessage(context, '$e');
        }
      } else {
        showMessage(context, '$e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _showDepositRequirements(
    AppState app,
    int revision,
    _FinanceOwner owner,
  ) async {
    final status = int.tryParse(textValue(app.user['identity_status'])) ?? 0;
    bool bound(String key) => [true, 1, '1'].contains(app.user[key]);
    final options = <AccountSafetyOption>[
      if (_channel['need_name'] == true && status != 2)
        (
          icon: 'infoNu_realname',
          label: 'real_name_identity',
          action: status == 1 ? 'under_review' : 'to_complete',
          destination: status != 0
              ? '/mine/authentication/user'
              : '/mine/authentication/transit',
        ),
      if (_channel['need_phone'] == true && !bound('tel_bind_status'))
        (
          icon: 'tel',
          label: 'bind_mobile',
          action: 'go_bind',
          destination: '/mine/phone',
        ),
      if (_channel['need_email'] == true && !bound('email_bind_status'))
        (
          icon: 'email',
          label: 'bind_email',
          action: 'go_bind',
          destination: '/mine/email',
        ),
    ];
    if (options.isEmpty) return false;
    final destination = await showAccountSafetySheet(
      context,
      title: 'account_security',
      subtitle: 'account_security_tip',
      options: options,
    );
    if (destination != null && mounted && _current(revision, owner)) {
      await openLink(context, destination);
    }
    return true;
  }

  Future<void> _showFirstDepositReminder() async {
    if (!_deposit || _skipFirstDepositReminder || _busy || _loading) return;
    final owner = _owner;
    if (owner == null) return;
    final navigator = Navigator.of(context);
    final app = owner.scope;
    final tab = app.tabIndex;
    Route<dynamic>? top;
    // The deposit route has popped. Accept the first candidate to read the
    // newly exposed route without popping any more routes.
    navigator.popUntil((route) {
      top = route;
      return true;
    });
    final destination = top;
    if (destination is! PageRoute<dynamic>) return;
    final routes = AppScope.pageRoutesOf(context);
    final navigation = _FirstDepositReminderNavigation();
    bool current() {
      final overlay = navigator.overlay;
      return navigator.mounted &&
          overlay != null &&
          overlay.mounted &&
          identical(
            overlay.context.getInheritedWidgetOfExactType<AppScope>()?.notifier,
            app,
          ) &&
          destination.isCurrent &&
          !navigation.didLeave &&
          app.tabIndex == tab &&
          app.api.isCustomer &&
          !isTerminalCustomer(app.user, app.account) &&
          owner == _financeAppOwner(app) &&
          const [
            null,
            AppLifecycleState.resumed,
          ].contains(WidgetsBinding.instance.lifecycleState);
    }

    if (!current()) return;
    routes?.subscribe(navigation, destination);
    try {
      final preferences = await SharedPreferences.getInstance();
      final day = DateTime.now().toIso8601String().split('T').first;
      final key = 's86.firstDepositNotice.${owner.environment}-${owner.user}';
      if (!current() || preferences.getString(key) == day) return;
      final progress = asMap(
        await app.api.get(
          '/violet/api/user_trade_unlock_activity/tasks/progress',
        ),
      );
      final now = DateTime.now();
      final expiry = _financialNumber(progress['valid_until']) ?? 0;
      final task = asMaps(
        progress['tasks'],
      ).where((item) => item['task_type'] == 'FIRST_DEPOSIT').firstOrNull;
      final reward = task == null
          ? null
          : _financialNumber(task['unlock_amount']);
      if (!current() ||
          progress['is_joined'] != true ||
          expiry <= now.millisecondsSinceEpoch ~/ 1000 ||
          task == null ||
          task['is_completed'] != false ||
          reward == null ||
          reward <= 0) {
        return;
      }
      for (final type in ['trial', 'bonus']) {
        final raw = preferences.getString('s86.activityPopup.$type');
        final record = raw == null
            ? <String, dynamic>{}
            : asMap(jsonDecode(raw));
        if (!canShowHomeActivity(record, now)) continue;
        final activity = asMap(
          await app.api.get('/violet/api/${type}_activity/check_active'),
        );
        if (!current() || activity['has_activity'] == true) return;
      }
      if (!current() || preferences.getString(key) == day) return;
      final overlayContext = navigator.overlay?.context;
      if (!current() || overlayContext == null || !overlayContext.mounted) {
        return;
      }
      final dismissal = showModalBottomSheet<bool>(
        context: overlayContext,
        isScrollControlled: true,
        isDismissible: false,
        enableDrag: false,
        builder: (sheet) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              key: const ValueKey('first-deposit-reminder'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Center(
                  child: S86Image(
                    'assets/images/common/deposit_task_icon.png',
                    width: 115,
                    height: 115,
                  ),
                ),
                Text(
                  app.t(
                    'continue_to_claim_rewards_complete_your_first_deposit_tip',
                  ),
                  textAlign: TextAlign.center,
                  style: Theme.of(sheet).textTheme.titleLarge,
                ),
                const SizedBox(height: 10),
                Text(
                  app.t(
                    'complete_identity_verification_tip2',
                    args: {
                      'amount':
                          '\$${reward == reward.toInt() ? reward.toInt() : reward}',
                    },
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: () => Navigator.pop(sheet, true),
                  child: Text(app.t('deposit_now_to_claim')),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(sheet, false),
                  child: Text(app.t('to_be_completed_later')),
                ),
              ],
            ),
          ),
        ),
      );
      try {
        await preferences.setString(key, day);
      } on Exception {
        // A storage failure should not prevent the visible reminder action.
      }
      final open = await dismissal;
      if (open == true && current()) {
        await navigator.pushNamed('/mine/wallet/diposit');
      }
    } on Exception {
      // Candidate or priority checks failed. Keep the page the user returned to.
    } finally {
      routes?.unsubscribe(navigation);
    }
  }

  Widget _withdrawalMethods(bool disabled) => GridView.builder(
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    itemCount: _types.length,
    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 2,
      mainAxisExtent: 53,
      crossAxisSpacing: 10,
      mainAxisSpacing: 10,
    ),
    itemBuilder: (_, i) {
      final type = _types[i], selected = _type == type['type'];
      final label = type['type'] == 'AliPay'
          ? AppScope.of(context).t('alipay.title')
          : textValue(type['label'], textValue(type['type']));
      final icon = type['type'] == 'BankCard'
          ? 'assets/images/profile/bank.svg'
          : type['type'] == 'Wallet'
          ? 'assets/images/profile/ewallet.png'
          : 'assets/images/authentication/svg/alipay.svg';
      return InkWell(
        key: ValueKey('withdraw-method-${type['type']}'),
        onTap: disabled
            ? null
            : () {
                setState(() {
                  _type = textValue(type['type']);
                  _expandedRecipients = false;
                  _recipientKey = textValue(_targets.firstOrNull?['id']);
                  _revision++;
                  _queueWithdrawalQuote(resetAmount: true);
                });
                if (_recipients[_type]?.isNotEmpty != true) {
                  unawaited(_refreshWithdrawalRecipient());
                }
              },
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: selected
                ? Theme.of(context).colorScheme.primary.withValues(alpha: .1)
                : configuredColor(context, 'var(--color-bg-card-2)'),
            border: Border.all(
              width: selected ? .5 : 1,
              color: selected
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).dividerColor,
            ),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            children: [
              S86Image(icon, width: 24, height: 24),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14),
                ),
              ),
              Icon(
                selected ? Icons.check_circle : Icons.radio_button_unchecked,
                size: 16,
                color: selected
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).dividerColor,
              ),
            ],
          ),
        ),
      );
    },
  );

  Future<void> _openWithdrawalRecipient(
    String route, {
    Map<String, dynamic>? params,
  }) async {
    final type = _type;
    final owner = _financeOwner(context), key = _fromKey;
    final app = AppScope.of(context);
    if (type == 'AliPay' &&
        app.runtime.clientVariant != 'legacy' &&
        _alipayManagementUrl(app) == null) {
      return;
    }
    await openLink(context, route, params: params);
    if (!mounted ||
        ModalRoute.isCurrentOf(context) == false ||
        owner != _financeOwner(context) ||
        key != _fromKey ||
        _type != type) {
      return;
    }
    await _refreshWithdrawalRecipient();
  }

  Future<void> _refreshWithdrawalRecipient() async {
    if (_refreshingRecipient || _loading || _busy || _uncertain) return;
    final type = _type;
    final owner = _financeOwner(context), key = _fromKey;
    final app = owner.scope;
    setState(() => _refreshingRecipient = true);
    try {
      final data = await _readRecipients(app, type);
      if (!mounted ||
          owner != _financeOwner(context) ||
          key != _fromKey ||
          _type != type) {
        return;
      }
      setState(() {
        final selected = _recipient;
        _recipients[type] = data;
        _recipientErrors.remove(type);
        if (_recipient == null || !mapEquals(selected, _recipient)) {
          if (_recipient == null) {
            _recipientKey = textValue(_targets.firstOrNull?['id']);
          }
          _revision++;
          _queueWithdrawalQuote(resetAmount: true);
        }
      });
    } catch (_) {
      if (!mounted ||
          owner != _financeOwner(context) ||
          key != _fromKey ||
          _type != type) {
        return;
      }
      setState(() {
        _recipients.remove(type);
        _recipientErrors.add(type);
        _recipientKey = null;
        _amount.clear();
        _revision++;
        _queueQuote();
      });
      showMessage(context, app.t('please_try_again_later'));
    } finally {
      if (mounted) setState(() => _refreshingRecipient = false);
    }
  }

  Widget _recipientPanel(bool disabled) {
    final t = AppScope.of(context).t;
    final route = _type == 'BankCard'
        ? '/mine/authentication/bank'
        : _type == 'Wallet'
        ? '/mine/authentication/wallet'
        : '/mine/authentication/alipay';
    if (_recipientErrors.contains(_type)) {
      return _withdrawEmpty(
        key: const ValueKey('withdraw-recipient-error'),
        label: t('network_connection_failed_retry'),
        action: TextButton(
          key: const ValueKey('withdraw-recipient-retry'),
          onPressed: disabled ? null : _refreshWithdrawalRecipient,
          child: Text(t('retry')),
        ),
      );
    }
    if (_targets.isEmpty) {
      final missingProof =
          (_type == 'AliPay'
                  ? _recipients['AliPay'] ?? []
                  : <Map<String, dynamic>>[])
              .where(
                (r) =>
                    textValue(r['status']) == '1' &&
                    r['enable'] == true &&
                    textValue(r['proof_image']).isEmpty,
              )
              .firstOrNull;
      return _withdrawEmpty(
        key: const ValueKey('withdraw-recipient-empty'),
        label: t(
          _type == 'BankCard'
              ? 'no_bank_card_tip1'
              : _type == 'Wallet'
              ? 'no_ewallet_tip1'
              : missingProof != null
              ? 'alipay.withdraw_need_proof'
              : 'alipay.empty',
        ),
        action: TextButton(
          style: TextButton.styleFrom(
            minimumSize: const Size(44, 44),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle: const TextStyle(fontSize: 12),
          ),
          onPressed: disabled
              ? null
              : () => _openWithdrawalRecipient(
                  _type == 'AliPay' && missingProof != null
                      ? '/mine/authentication/alipay/proof'
                      : route,
                  params: _type == 'AliPay' && missingProof != null
                      ? {'id': missingProof['id']}
                      : null,
                ),
          child: Text(
            t(
              _type == 'AliPay' && missingProof != null
                  ? 'alipay.proof_supplement'
                  : _type == 'AliPay'
                  ? 'alipay.go_bind'
                  : 'no_bank_card_tip2',
            ),
          ),
        ),
      );
    }
    final recipients = _expandedRecipients
        ? _targets
        : [_recipient ?? _targets.first];
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: configuredColor(context, 'var(--color-bg-card-2)'),
            border: Border.all(color: Theme.of(context).dividerColor),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Column(
            children: [
              for (final recipient in recipients)
                InkWell(
                  key: ValueKey('withdraw-recipient-${recipient['id']}'),
                  onTap: disabled
                      ? null
                      : () => setState(() {
                          _recipientKey = textValue(recipient['id']);
                          _revision++;
                          _queueWithdrawalQuote(resetAmount: true);
                        }),
                  child: Container(
                    constraints: BoxConstraints(
                      minHeight: _type == 'BankCard' ? 50 : 72,
                    ),
                    decoration: recipient == recipients.first
                        ? null
                        : BoxDecoration(
                            border: Border(
                              top: BorderSide(
                                width: .5,
                                color: Theme.of(context).dividerColor,
                              ),
                            ),
                          ),
                    child: Row(
                      children: [
                        if (_type == 'Wallet') ...[
                          const S86Image(
                            'assets/images/profile/ewallet.png',
                            width: 24,
                            height: 24,
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: _type == 'BankCard'
                              ? Text(
                                  '${textValue(recipient['bank_name'])} ****${textValue(recipient['card_number']).length > 4 ? textValue(recipient['card_number']).substring(textValue(recipient['card_number']).length - 4) : textValue(recipient['card_number'])}',
                                  style: const TextStyle(fontSize: 14),
                                )
                              : Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _type == 'Wallet'
                                          ? textValue(recipient['network'])
                                          : textValue(
                                              recipient['account_masked'] ??
                                                  recipient['currency'],
                                            ),
                                      key: _type == 'Wallet'
                                          ? ValueKey(
                                              'withdraw-network-${recipient['id']}',
                                            )
                                          : null,
                                      style: TextStyle(
                                        fontSize: _type == 'Wallet' ? 16 : 14,
                                        fontWeight: _type == 'Wallet'
                                            ? FontWeight.w700
                                            : FontWeight.w600,
                                      ),
                                    ),
                                    if (_type == 'Wallet')
                                      const SizedBox(height: 4),
                                    Text(
                                      _type == 'Wallet'
                                          ? textValue(
                                              recipient['payment_address'],
                                            )
                                          : textValue(
                                              recipient['holder_name'] ??
                                                  recipient['payment_address'],
                                            ),
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                        ),
                        const SizedBox(width: 10),
                        Icon(
                          _recipientKey == textValue(recipient['id'])
                              ? Icons.check_circle
                              : Icons.radio_button_unchecked,
                          size: 16,
                          color: _recipientKey == textValue(recipient['id'])
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).dividerColor,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (_targets.length > 1)
          TextButton(
            key: const ValueKey('withdraw-more-recipients'),
            onPressed: () =>
                setState(() => _expandedRecipients = !_expandedRecipients),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  t(
                    _expandedRecipients
                        ? 'pack_up'
                        : _type == 'BankCard'
                        ? 'more_bank_card'
                        : 'more',
                  ),
                  style: const TextStyle(fontSize: 12),
                ),
                Icon(
                  _expandedRecipients
                      ? Icons.keyboard_arrow_up
                      : Icons.keyboard_arrow_down,
                  size: 16,
                ),
              ],
            ),
          ),
        if (_type == 'AliPay' &&
            _alipayManagementUrl(AppScope.of(context)) != null)
          TextButton(
            key: const ValueKey('withdraw-alipay-management'),
            onPressed: disabled ? null : () => _openWithdrawalRecipient(route),
            child: Text(t('manage')),
          ),
      ],
    );
  }

  String _availableTransferText() {
    final value = _Decimal.parse(
      textValue(fundingAvailable(_from ?? {}, transfer: true)),
    );
    if (value == null) return '0.00';
    final cents = value.scale > 2
        ? value.value ~/ BigInt.from(10).pow(value.scale - 2)
        : value.scaled(2);
    final digits = cents.toString().padLeft(3, '0');
    return '${digits.substring(0, digits.length - 2)}.${digits.substring(digits.length - 2)}';
  }

  String _withdrawSummary() => AppScope.of(context).t(
    'withdraw_summary_banner',
    args: {
      'cny': _amount.text,
      'usd': money(_quote['withdraw_amount']),
      'currency': textValue(_from?['currency']),
    },
  );

  bool _channelHasAmount(String value) {
    final amount = _Decimal.parse(value);
    return amount != null &&
        asMaps(_channel['pay_channel_amount']).any(
          (row) =>
              _Decimal.parse(textValue(row['amount']))?.compare(amount) == 0,
        );
  }

  void _selectChannel(int index) {
    if (index == _channelIndex) return;
    final wasPreset = _preset;
    setState(() {
      _channelIndex = index;
      _revision++;
      _queueQuote(preset: wasPreset && _channelHasAmount(_amount.text));
    });
  }

  Widget _channelGrid(bool disabled) {
    final channels = _expandedChannels ? _channels : _channels.take(4).toList();
    return Column(
      children: [
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: channels.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisExtent: 46,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
          ),
          itemBuilder: (_, i) {
            final channel = channels[i], selected = _channelIndex == i;
            return InkWell(
              key: ValueKey('funding-channel-${channel['id']}'),
              onTap: disabled ? null : () => _selectChannel(i),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: selected
                      ? Theme.of(context).brightness == Brightness.dark
                            ? Colors.black
                            : Colors.white
                      : configuredColor(context, 'var(--color-bg-card)'),
                  border: Border.all(
                    color: selected
                        ? const Color(0xffececec)
                        : Colors.transparent,
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    S86Image(
                      textValue(channel['icon_url']).isEmpty
                          ? 'assets/images/profile/charge_by.svg'
                          : textValue(channel['icon_url']),
                      width: 24,
                      height: 24,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        textValue(channel['name']),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          color: configuredColor(
                            context,
                            selected
                                ? 'var(--color-text)'
                                : 'var(--color-text-2)',
                          ),
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                    const SizedBox(width: 3),
                    Icon(
                      selected
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      size: 17,
                      color: selected
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).dividerColor,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        if (!_expandedChannels && _channels.length > 4)
          TextButton(
            key: const ValueKey('funding-more-channels'),
            onPressed: disabled
                ? null
                : () => setState(() => _expandedChannels = true),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.only(top: 14),
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: configuredColor(context, 'var(--color-text-2)'),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  AppScope.of(context).t('more_pay_channel'),
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.keyboard_arrow_down, size: 16),
              ],
            ),
          ),
      ],
    );
  }

  Widget _presetGrid(bool disabled) {
    final values = _deposit
        ? asMaps(
            _channel['pay_channel_amount'],
          ).map((a) => textValue(a['amount'])).toList()
        : _withdrawalAmounts
              .map((a) => textValue(a['target_currency_amount']))
              .toList();
    Widget presetLabel(String value, TextStyle style) {
      final label = Text(value, style: style);
      return _deposit ? label : FittedBox(fit: BoxFit.scaleDown, child: label);
    }

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: values.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisExtent: math.max(
          _deposit ? 55 : 56,
          MediaQuery.textScalerOf(context).scale(_deposit ? 14 : 18) * 1.45 +
              MediaQuery.textScalerOf(context).scale(_deposit ? 10 : 12) *
                  1.45 +
              9,
        ),
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
      ),
      itemBuilder: (_, i) {
        final value = values[i],
            selected = _preset && _amount.text == values[i];
        final depositAmount = _deposit ? _financialNumber(value) : null;
        final selectedColor = _deposit
            ? _depositAccent
            : Theme.of(context).colorScheme.primary;
        final tile = InkWell(
          key: ValueKey('funding-preset-$value'),
          onTap: disabled
              ? null
              : () {
                  _amount.text = value;
                  _revision++;
                  _queueQuote(preset: true);
                },
          borderRadius: BorderRadius.circular(8),
          child: Container(
            decoration: BoxDecoration(
              color: selected
                  ? !_deposit
                        ? Theme.of(
                            context,
                          ).colorScheme.primary.withValues(alpha: .1)
                        : Theme.of(context).brightness == Brightness.dark
                        ? Colors.black
                        : Colors.white
                  : configuredColor(
                      context,
                      _deposit
                          ? 'var(--color-bg-card)'
                          : 'var(--color-bg-card-2)',
                    ),
              border: Border.all(
                color: selected
                    ? selectedColor
                    : _deposit
                    ? Colors.transparent
                    : Theme.of(context).dividerColor,
              ),
              borderRadius: BorderRadius.circular(_deposit ? 8 : 9),
            ),
            child: Stack(
              children: [
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      presetLabel(
                        depositAmount != null && depositAmount.isFinite
                            ? NumberFormat.decimalPattern(
                                'en_US',
                              ).format(depositAmount)
                            : value,
                        TextStyle(
                          fontSize: _deposit ? 14 : 18,
                          fontWeight: _deposit
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: selected ? selectedColor : null,
                        ),
                      ),
                      presetLabel(
                        _deposit ? textValue(_channel['currency']) : _draw,
                        TextStyle(
                          fontSize: _deposit ? 10 : 12,
                          color: selected
                              ? selectedColor
                              : Theme.of(context).disabledColor,
                        ),
                      ),
                    ],
                  ),
                ),
                if (selected && _deposit)
                  Positioned(
                    bottom: 0,
                    right: 0,
                    child: S86Image(
                      'assets/images/profile/charge_check.svg',
                      width: 16,
                      height: 16,
                    ),
                  ),
              ],
            ),
          ),
        );
        return _deposit
            ? Semantics(button: true, selected: selected, child: tile)
            : tile;
      },
    );
  }

  InputDecoration _depositAmountDecoration(bool disabled) {
    final t = AppScope.of(context).t;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide(
        color: configuredColor(context, 'var(--color-text-3)'),
      ),
    );
    return InputDecoration(
      labelText: t('withdraw_custom_amount'),
      labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      floatingLabelBehavior: FloatingLabelBehavior.always,
      hintText: '0.00',
      filled: true,
      fillColor: configuredColor(context, 'var(--color-bg-card-2)'),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(color: _depositAccent, width: 2),
      ),
      suffixIcon: Padding(
        padding: const EdgeInsetsDirectional.only(start: 6, end: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _depositPaymentCurrency,
              textDirection: TextDirection.ltr,
              style: TextStyle(
                color: configuredColor(context, 'var(--color-text-2)'),
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (_amount.text.isNotEmpty)
              IconButton(
                key: const ValueKey('deposit-clear-amount'),
                tooltip: t('reset'),
                onPressed: disabled
                    ? null
                    : () {
                        _amount.clear();
                        _onAmountChanged('');
                      },
                icon: const Icon(Icons.close, size: 20),
              ),
          ],
        ),
      ),
    );
  }

  void _onAmountChanged(String _) {
    _revision++;
    _preset = false;
    _queueQuote(manualDepositEdit: _deposit);
  }

  Widget _amountField(bool disabled) => TextField(
    key: const ValueKey('funding-amount-input'),
    style: _deposit
        ? const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)
        : !_transfer
        ? const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, height: 1)
        : null,
    controller: _amount,
    enabled: !disabled,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [
      TextInputFormatter.withFunction(
        (previous, next) =>
            RegExp(r'^-?[0-9]*(?:\.[0-9]*)?$').hasMatch(next.text)
            ? next
            : previous,
      ),
    ],
    decoration: _deposit
        ? _depositAmountDecoration(disabled)
        : InputDecoration(
            constraints: !_deposit && !_transfer
                ? const BoxConstraints.tightFor(height: 60)
                : null,
            isDense: !_deposit ? true : null,
            filled: !_deposit && !_transfer,
            fillColor: configuredColor(context, 'var(--color-bg-card-2)'),
            enabledBorder: _deposit || _transfer
                ? UnderlineInputBorder(
                    borderSide: BorderSide(
                      color: Theme.of(context).dividerColor,
                    ),
                  )
                : OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(
                      color: Theme.of(context).dividerColor,
                    ),
                  ),
            focusedBorder: _deposit || _transfer
                ? UnderlineInputBorder(
                    borderSide: BorderSide(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  )
                : OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
            hintText: !_deposit && !_transfer
                ? (_fundingAmountLimitRange(_template, _draw).isEmpty
                      ? AppScope.of(context).t('please_input')
                      : AppScope.of(context).t(
                          'amount_limit_placeholder',
                          args: {
                            'range': _fundingAmountLimitRange(_template, _draw),
                          },
                        ))
                : AppScope.of(context).t(
                    _deposit ? 'withdraw_custom_amount' : 'transfer_input_tip',
                  ),
            hintStyle: !_deposit
                ? TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                    color: configuredColor(
                      context,
                      _transfer ? 'var(--color-text-2)' : 'var(--color-text-3)',
                    ),
                  )
                : null,
            // Unlike prefixText, the leading widget stays visible while empty and unfocused.
            prefixIcon: !_deposit && !_transfer
                ? Padding(
                    padding: const EdgeInsets.only(left: 13, right: 6),
                    child: Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Text(
                        _withdrawCurrencySymbol(),
                        key: const ValueKey('withdraw-currency-symbol'),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  )
                : null,
            prefixIconConstraints: !_deposit && !_transfer
                ? const BoxConstraints()
                : null,
            contentPadding: _transfer
                ? const EdgeInsets.symmetric(vertical: 12)
                : !_deposit
                ? const EdgeInsets.symmetric(horizontal: 13, vertical: 16)
                : null,
            suffixIcon: _transfer
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        textValue(_from?['currency']),
                        style: TextStyle(
                          fontSize: 14,
                          color: configuredColor(
                            context,
                            'var(--color-text-3)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 40,
                        child: TextButton(
                          key: const ValueKey('funding-transfer-all'),
                          style: TextButton.styleFrom(
                            minimumSize: Size.zero,
                            padding: EdgeInsets.zero,
                          ),
                          onPressed: disabled
                              ? null
                              : () {
                                  _amount.text = _availableTransferText();
                                  _revision++;
                                  _preset = false;
                                  _queueQuote();
                                },
                          child: Text(
                            AppScope.of(context).t('all'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14),
                          ),
                        ),
                      ),
                    ],
                  )
                : null,
          ),
    onChanged: _onAmountChanged,
  );

  String _withdrawCurrencySymbol() =>
      const {
        'CNY': '¥',
        'USD': r'$',
        'EUR': '€',
        'GBP': '£',
        'JPY': '¥',
        'HKD': r'HK$',
        'AUD': r'A$',
        'CAD': r'C$',
        'SGD': r'S$',
        'NZD': r'NZ$',
      }[_draw.toUpperCase()] ??
      _draw.toUpperCase();

  Widget _transferAccount(
    Map<String, dynamic>? account, {
    required bool destination,
  }) {
    final app = AppScope.of(context),
        muted = configuredColor(context, 'var(--color-text-3)');
    final String title;
    if (account == null) {
      title = app.t('no_account_for_transfer');
    } else if (fundingIsWallet(account)) {
      final currency = textValue(account['currency']).trim();
      title = '${app.t('my_wallet')}${currency.isEmpty ? '' : '($currency)'}';
    } else if (['0', '4'].contains(textValue(account['type']))) {
      title = app.t('real_account_title');
    } else {
      final name = textValue(account['wallet_name']);
      final platform = textValue(account['platform']);
      title = name.isNotEmpty
          ? name
          : platform.isNotEmpty
          ? platform
          : app.t('real_account_title');
    }
    return InkWell(
      key: ValueKey(
        destination ? 'funding-transfer-card-to' : 'funding-transfer-card-from',
      ),
      onTap: _busy || _uncertain
          ? null
          : () => _selectAccount(destination: destination),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 26),
        decoration: BoxDecoration(
          color: configuredColor(context, 'var(--color-bg-card)'),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 5),
              child: Text(
                app.t(destination ? 'transfer_to' : 'transfer_from'),
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ),
            Row(
              children: [
                if (account != null) ...[
                  S86Image(
                    fundingIsWallet(account)
                        ? 'assets/images/profile/wallet.svg'
                        : 'assets/images/profile/account_0.svg',
                    width: 32,
                    height: 32,
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: account == null
                                    ? FontWeight.w400
                                    : FontWeight.w700,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (account != null || _accounts.isNotEmpty) ...[
                            const SizedBox(width: 5),
                            _fundingDropdownArrow(),
                          ],
                        ],
                      ),
                      if (account != null)
                        Text(
                          textValue(account['id']),
                          style: TextStyle(fontSize: 12, color: muted),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      app.t('balance'),
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                    if (account != null)
                      Text(
                        textValue(account['balance'], '0.00'),
                        style: const TextStyle(fontSize: 12),
                      ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _transferAccounts(bool disabled) => Stack(
    alignment: Alignment.center,
    children: [
      Column(
        children: [
          _transferAccount(_from, destination: false),
          const SizedBox(height: 12),
          _transferAccount(_to, destination: true),
        ],
      ),
      Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: _fundingBackground,
          shape: BoxShape.circle,
        ),
        child: IconButton(
          key: const ValueKey('funding-transfer-swap'),
          padding: const EdgeInsets.all(6),
          onPressed: disabled || _from == null || _to == null
              ? null
              : () {
                  setState(() {
                    final key = _fromKey;
                    _fromKey = _toKey;
                    _toKey = key;
                    _amount.clear();
                    _revision++;
                  });
                  unawaited(_checkOutgoingAccount());
                },
          icon: Opacity(
            opacity: disabled || _to == null ? .5 : 1,
            child: const S86Image(
              'assets/images/profile/wallet_change.png',
              width: 32,
              height: 32,
            ),
          ),
        ),
      ),
    ],
  );

  Future<void> _withdrawTip(String kind) async {
    final owner = _owner, revision = _revision;
    if (!_current(revision, owner)) return;
    final app = AppScope.of(context);
    final label = kind == 'arrival'
        ? 'withdraw_arrival_amount'
        : 'withdraw_equivalent_amount';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: configuredColor(context, 'var(--color-bg-card-2)'),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheet) {
        if (!_sameContext(revision, owner) || _financeOwner(sheet) != owner) {
          return const SizedBox.shrink();
        }
        return SafeArea(
          top: false,
          child: Padding(
            key: const ValueKey('withdraw-tip-sheet'),
            padding: const EdgeInsets.fromLTRB(28, 20, 28, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  app.t(label),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 22),
                Text(
                  app.t('${label}_tip'),
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.6,
                    color: configuredColor(sheet, 'var(--color-text-3)'),
                  ),
                ),
                const SizedBox(height: 32),
                Center(
                  child: SizedBox(
                    width: 120,
                    height: 38,
                    child: TextButton(
                      onPressed: () => Navigator.pop(sheet),
                      style: TextButton.styleFrom(
                        backgroundColor: configuredColor(
                          sheet,
                          'var(--color-bg-card)',
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      child: Text(
                        app.t('i_know'),
                        style: const TextStyle(fontSize: 14),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _withdrawAmountHeader() {
    final app = AppScope.of(context),
        currency = textValue(_from?['currency']).toUpperCase();
    final quoteRate = _financialNumber(_quote['exchange_rate']);
    final rate = quoteRate != null && quoteRate.isFinite && quoteRate > 0
        ? quoteRate
        : _financialNumber(_defaultWithdrawalAmount?['exchange_rate']);
    final available = fundingAvailable(_from ?? {});
    final display = currency.isEmpty || currency == _draw.toUpperCase()
        ? available
        : rate != null && rate.isFinite && rate > 0
        ? available * rate
        : null;
    final amount = display == null || !display.isFinite
        ? ''
        : _draw.toUpperCase() == 'CNY'
        ? display.floor().toString()
        : money(display);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Expanded(
            child: Text(
              app.t('withdraw_custom_amount'),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: configuredColor(context, 'var(--color-text-2)'),
              ),
            ),
          ),
          if (amount.isNotEmpty)
            Flexible(
              child: Text(
                '${app.t('withdraw_withdrawable_label')} $amount $_draw',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 13,
                  color: configuredColor(context, 'var(--color-text-2)'),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _withdrawRateAndHint() {
    final app = AppScope.of(context);
    final rate = _financialNumber(_quote['exchange_rate']);
    final hint = _amount.text.isNotEmpty && !_resolving ? _validation() : null;
    final from = textValue(_from?['currency']).toUpperCase();
    final draw = _draw.toUpperCase();
    final rateText = rate == null || !rate.isFinite || rate <= 0
        ? ''
        : app.t(
            draw == 'CNY' ? 'withdraw_rate_cny_per_usd' : 'withdraw_rate_row',
            args: draw == 'CNY'
                ? {'rate': money(rate), 'currency': from}
                : {'from': from, 'rate': money(rate), 'to': draw},
          );
    if (rateText.isEmpty && hint == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              rateText,
              style: TextStyle(
                fontSize: 12,
                color: configuredColor(context, 'var(--color-text-2)'),
              ),
            ),
          ),
          if (hint != null) ...[
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                hint,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _withdrawConfirmation() {
    final app = AppScope.of(context),
        currency = textValue(_from?['currency']).toUpperCase();
    final draw = _draw.trim().toUpperCase(), raw = _amount.text.trim();
    final target = _financialNumber(raw);
    final accountAmount = _financialNumber(_quote['withdraw_amount']);
    final rate = _financialNumber(_quote['exchange_rate']);
    final feeAmount = _withdrawalFee;
    if (target == null ||
        !target.isFinite ||
        target <= 0 ||
        accountAmount == null ||
        !accountAmount.isFinite ||
        rate == null ||
        !rate.isFinite ||
        rate <= 0 ||
        feeAmount == null) {
      return const SizedBox.shrink();
    }
    final cny = draw == 'CNY';
    // This controls source detail visibility only. Submission still uses _validation.
    // CNY tests the typed string; other currencies use the source integer tolerance.
    final checkedAmount = currency.isNotEmpty && currency == draw
        ? accountAmount
        : target;
    if (cny
        ? !RegExp(r'^\d+$').hasMatch(raw)
        : checkedAmount <= 0 ||
              (checkedAmount - checkedAmount.round()).abs() >= 1e-8) {
      return const SizedBox.shrink();
    }
    final fee = textValue(_quote['fee']);
    final remittance = textValue(_quote['remittance_amount']).trim();
    final fallbackNet = accountAmount - feeAmount;
    final equivalent = remittance.isNotEmpty
        ? '${money(remittance)} $currency'
        : fallbackNet.isFinite && fallbackNet > 0
        ? '${money(fallbackNet)} $currency'
        : '--';
    final arrival = cny ? target.floor().toString() : money(target);
    Widget row(
      String label,
      String value, {
      String? info,
      bool primary = false,
      bool deduction = false,
    }) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            flex: deduction ? 2 : 1,
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    app.t(label),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: deduction ? FontWeight.w700 : FontWeight.w400,
                      color: configuredColor(
                        context,
                        deduction ? 'var(--color-text)' : 'var(--color-text-2)',
                      ),
                    ),
                  ),
                ),
                if (info != null)
                  IconButton(
                    key: ValueKey('withdraw-info-$info'),
                    onPressed: () => _withdrawTip(info),
                    padding: const EdgeInsets.only(left: 4),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(22, 24),
                      maximumSize: const Size(22, 24),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: Icon(
                      Icons.info_outline,
                      size: 14,
                      color: configuredColor(context, 'var(--color-text-3)'),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            flex: deduction ? 3 : 1,
            child: deduction
                ? FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerEnd,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          money(_quote['withdraw_amount']),
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          currency,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                  )
                : Text(
                    value,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: primary
                          ? Theme.of(context).colorScheme.primary
                          : null,
                    ),
                  ),
          ),
        ],
      ),
    );
    return Container(
      key: const ValueKey('withdraw-confirm-details'),
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.only(top: 16, bottom: 12),
      decoration: BoxDecoration(
        color: configuredColor(context, 'var(--color-bg-card-2)'),
        border: Border.all(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: [
          Row(
            children: [
              const S86Image(
                'assets/images/profile/withdraw/confirm_details_icon.svg',
                width: 18,
                height: 18,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  app.t('withdraw_confirm_details'),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: configuredColor(context, 'var(--color-text-2)'),
                  ),
                ),
              ),
            ],
          ),
          row('withdraw_arrival_amount', '$arrival $draw', info: 'arrival'),
          row(
            'withdraw_equivalent_amount',
            equivalent,
            info: 'equivalent',
            primary: true,
          ),
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Divider(height: 1, color: Theme.of(context).dividerColor),
          ),
          row('withdraw_fee_label', fee.isEmpty ? '--' : '$fee $currency'),
          row(
            'withdraw_actual_deduction',
            '${money(_quote['withdraw_amount'])} $currency',
            primary: true,
            deduction: true,
          ),
        ],
      ),
    );
  }

  Widget _withdrawSummaryBanner(bool disabled) {
    final checked = _withdrawConfirmedRevision == _revision;
    final app = AppScope.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    return ColoredBox(
      color: primary.withValues(alpha: .05),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
        child: Semantics(
          checked: checked,
          enabled: !disabled,
          child: InkWell(
            key: const ValueKey('withdraw-summary-confirm'),
            onTap: disabled
                ? null
                : () => setState(
                    () => _withdrawConfirmedRevision = checked ? -1 : _revision,
                  ),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: checked
                    ? primary.withValues(alpha: .08)
                    : configuredColor(context, 'var(--color-bg)'),
                border: Border.all(
                  color: checked ? Colors.transparent : primary,
                ),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(
                    checked ? Icons.check_box : Icons.check_box_outline_blank,
                    color: primary,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          app.t('withdraw_confirm_amount_check'),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            height: 20 / 14,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _withdrawSummary(),
                          style: TextStyle(
                            fontSize: 13,
                            height: 18 / 13,
                            color: configuredColor(
                              context,
                              'var(--color-text-2)',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _depositSummary({required bool footer}) {
    final app = AppScope.of(context);
    final theme = Theme.of(context);
    final quote = _depositQuote;
    final rate = textValue(quote['rate']).replaceFirstMapped(
      RegExp(r'(\.\d*?[1-9])0+$|\.0+$'),
      (match) => match[1] ?? '',
    );
    final rateFrom = textValue(quote['rate_from_currency']);
    final rateTo = textValue(quote['rate_to_currency']);
    final showRate =
        rate.isNotEmpty &&
        rateFrom.isNotEmpty &&
        rateTo.isNotEmpty &&
        _depositPaymentCurrency != quote['credited_currency'];
    final secondary = TextStyle(
      fontSize: footer ? 13 : 12,
      color: configuredColor(context, 'var(--color-text-2)'),
    );
    final received = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          app.t('deposit_estimated_credit'),
          style: TextStyle(
            fontSize: footer ? 13 : 15,
            fontWeight: FontWeight.w700,
            color: footer ? secondary.color : theme.colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          _depositCreditText,
          textDirection: TextDirection.ltr,
          style: TextStyle(
            fontSize: 22,
            height: 1.15,
            fontWeight: FontWeight.w800,
            color: quote.isEmpty ? theme.colorScheme.onSurface : _depositAccent,
          ),
        ),
      ],
    );
    final payment = Wrap(
      spacing: 4,
      children: [
        Text(app.t('deposit_actual_payment'), style: secondary),
        Text(
          '${_amount.text} $_depositPaymentCurrency',
          textDirection: TextDirection.ltr,
          style: footer
              ? secondary
              : secondary.copyWith(
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.onSurface,
                ),
        ),
      ],
    );
    if (footer) {
      return Column(
        key: const ValueKey('deposit-footer-summary'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [received, const SizedBox(height: 2), payment],
      );
    }

    return Container(
      key: const ValueKey('deposit-inline-summary'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xff2d7aff).withValues(alpha: .09),
        borderRadius: BorderRadius.circular(10),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final liveCredit = Semantics(liveRegion: true, child: received);
          final details = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              payment,
              if (showRate) ...[
                const SizedBox(height: 3),
                Wrap(
                  spacing: 4,
                  children: [
                    Text(app.t('reference_exchange_rate'), style: secondary),
                    Text(
                      '1 $rateFrom = $rate $rateTo',
                      textDirection: TextDirection.ltr,
                      style: secondary,
                    ),
                  ],
                ),
              ],
            ],
          );
          if (constraints.maxWidth < 305) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [liveCredit, const SizedBox(height: 10), details],
            );
          }
          return Row(
            children: [
              Expanded(child: liveCredit),
              const SizedBox(width: 10),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: BorderDirectional(
                      start: BorderSide(
                        color: const Color(0xff2d7aff).withValues(alpha: .24),
                      ),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(start: 10),
                    child: details,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _fundingNextButton(bool disabled) {
    final app = AppScope.of(context);
    return SizedBox(
      height: _withdraw ? 50 : 48,
      width: double.infinity,
      child: FilledButton(
        key: const ValueKey('funding-next'),
        style: FilledButton.styleFrom(
          textStyle: _withdraw
              ? const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)
              : null,
          disabledBackgroundColor: _deposit
              ? null
              : Theme.of(context).colorScheme.primary.withValues(alpha: .5),
          disabledForegroundColor: _deposit ? null : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(_transfer ? 9 : 8),
          ),
        ),
        onPressed: disabled || _resolving || _validation() != null
            ? null
            : _submit,
        child: Text(
          _busy
              ? '处理中…'
              : app.t(
                  _transfer
                      ? 'transfer'
                      : _showCnyWithdrawal
                      ? 'withdraw_confirm_submit_and'
                      : 'next',
                ),
        ),
      ),
    );
  }

  Widget _fundingFooter(bool disabled) {
    final hasDepositSummary = _deposit && _depositQuoteInput != null;
    return DecoratedBox(
      key: const ValueKey('funding-footer'),
      decoration: BoxDecoration(
        color: _withdraw
            ? configuredColor(context, 'var(--color-bg-card-2)')
            : _fundingBackground,
        border: _deposit
            ? Border(
                top: BorderSide(
                  color: configuredColor(context, 'var(--color-border)'),
                ),
              )
            : null,
        boxShadow: _withdraw
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: _dark ? .35 : .06),
                  blurRadius: 24,
                  offset: const Offset(0, -4),
                ),
              ]
            : null,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_cnyWithdrawal &&
                !_resolving &&
                _quote.isNotEmpty &&
                _validation() == null)
              _withdrawSummaryBanner(disabled),
            Padding(
              padding: EdgeInsets.fromLTRB(20, 10, 20, _transfer ? 30 : 10),
              child: _uncertain
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('当前请求结果尚待核对，已停止重复提交。'),
                        TextButton(
                          onPressed: () =>
                              openLink(context, '/mine/wallet/list'),
                          child: const Text('查看资金流水'),
                        ),
                      ],
                    )
                  : hasDepositSummary
                  ? Row(
                      children: [
                        Expanded(flex: 3, child: _depositSummary(footer: true)),
                        const SizedBox(width: 12),
                        Expanded(flex: 2, child: _fundingNextButton(disabled)),
                      ],
                    )
                  : _fundingNextButton(disabled),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _quoteStatus() => [
    if (_resolving) const LinearProgressIndicator(minHeight: 2),
    if (_quoteError != null)
      Text(
        _quoteError!,
        style: TextStyle(
          fontSize: 12,
          color: Theme.of(context).colorScheme.error,
        ),
      ),
  ];

  List<Widget> _fundingBody(Map<String, dynamic> from, bool disabled) {
    final t = AppScope.of(context).t;
    final muted = configuredColor(context, 'var(--color-text-3)');
    return [
      if (_transfer) ...[
        _transferAccounts(disabled),
        Padding(
          padding: const EdgeInsets.only(left: 4, top: 22, bottom: 6),
          child: Text(
            t('transfer_sum'),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: _amountField(disabled),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              '${t('reference_exchange_range')}${fundingAvailable(from, transfer: true) > 0 ? '0.01' : '0.00'} - ${_availableTransferText()}(${textValue(from['currency'])})',
              style: TextStyle(fontSize: 12, color: muted),
            ),
          ),
        ),
      ] else ...[
        Text(t('charge_to'), style: TextStyle(fontSize: 12, color: muted)),
        const SizedBox(height: 9),
        _fundingAccountTile(from),
        const SizedBox(height: 18),
        Text(
          t('recharge_method'),
          style: TextStyle(fontSize: 12, color: muted),
        ),
        const SizedBox(height: 16),
        if (_channels.isEmpty)
          const EmptyView(message: '暂无可用入金通道')
        else ...[
          _channelGrid(disabled),
          const SizedBox(height: 32),
          Text(t('charge_sum'), style: TextStyle(fontSize: 12, color: muted)),
          const SizedBox(height: 6),
          _presetGrid(disabled),
          const SizedBox(height: 20),
          _amountField(disabled),
        ],
      ],
      if (_transfer || _channels.isNotEmpty) ...[
        const SizedBox(height: 12),
        ..._quoteStatus(),
        if (_deposit && _depositQuoteInput != null)
          _depositSummary(footer: false),
        if (_deposit && textValue(_depositQuote['fee']).isNotEmpty)
          _detail(
            t('fees'),
            '${_depositQuote['fee']} $_depositPaymentCurrency',
          ),
        if (_deposit)
          KeyedSubtree(
            key: const ValueKey('deposit-amount-limit-range'),
            child: _detail(
              t('min_charge_amount'),
              _fundingAmountLimitRange(
                    _channel,
                    textValue(_channel['currency']),
                  ).isEmpty
                  ? t('amount_limit_unlimited')
                  : _fundingAmountLimitRange(
                      _channel,
                      textValue(_channel['currency']),
                    ),
            ),
          ),
        if (_amount.text.isNotEmpty && _validation() != null && !_resolving)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              _validation()!,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
        if (_deposit)
          Container(
            key: const ValueKey('deposit-notice'),
            margin: const EdgeInsets.only(top: 13, bottom: 30),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
            decoration: BoxDecoration(
              color: configuredColor(context, 'var(--color-bg-2)'),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t('charge_allow'),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  t('charge_bottom_tip_content'),
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: configuredColor(context, 'var(--color-text-2)'),
                  ),
                ),
              ],
            ),
          ),
      ],
    ];
  }

  Widget _withdrawSection(
    String name,
    List<Widget> children, {
    double top = 0,
    double bottom = 16,
  }) => Container(
    key: ValueKey('withdraw-section-$name'),
    color: configuredColor(context, 'var(--color-bg-card-2)'),
    margin: EdgeInsets.only(top: top),
    padding: EdgeInsets.fromLTRB(20, 14, 20, bottom),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  Widget _withdrawEmpty({
    required Key key,
    required String label,
    Widget? action,
  }) => CustomPaint(
    key: key,
    foregroundPainter: _WithdrawalEmptyBorder(
      _dark ? Theme.of(context).dividerColor : const Color(0xffd9d9d9),
    ),
    child: Container(
      constraints: const BoxConstraints(minHeight: 146),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const S86Image(
            'assets/images/profile/no_card.svg',
            width: 80,
            height: 80,
          ),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12),
              ),
              ?action,
            ],
          ),
        ],
      ),
    ),
  );

  Widget _withdrawalHoursNotice() {
    final app = AppScope.of(context);
    final offset = textValue(_serviceHours['utc_offset']);
    final secondary = configuredColor(context, 'var(--color-text-2)');
    final muted = configuredColor(context, 'var(--color-text-3)');
    String periods(Object? raw) => asMaps(
      raw,
    ).map((period) => '${period['start']}–${period['end']}').join(', ');

    String weekday(int day) {
      try {
        return DateFormat.E(app.locale).format(DateTime(2024, 1, day));
      } on ArgumentError {
        return '$day';
      }
    }

    final weekly = {
      for (final day in asMaps(_serviceHours['weekly']))
        int.tryParse(textValue(day['weekday'])): periods(day['periods']),
    };
    final lines = <String>[];
    for (var day = 1; day <= 7; day++) {
      final hours = weekly[day];
      if (hours == null || hours.isEmpty) continue;
      final start = day;
      while (day < 7 && weekly[day + 1] == hours) {
        day++;
      }
      final days = start == day
          ? weekday(day)
          : '${weekday(start)}–${weekday(day)}';
      lines.add('$days $hours');
    }
    return Container(
      key: const ValueKey('withdraw-service-hours'),
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: configuredColor(context, 'var(--color-bg-card)'),
        borderRadius: BorderRadius.circular(9),
      ),
      child: DefaultTextStyle.merge(
        style: const TextStyle(fontSize: 12, height: 1.5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_restrictedHours) ...[
              Text(
                '${app.t('withdraw_hours_title')}${offset.isEmpty ? '' : ' ($offset)'}',
                style: TextStyle(color: secondary),
              ),
              for (final line in lines) Text(line),
              for (final exception in asMaps(
                _serviceHours['exceptions'],
              ).take(3))
                Text(
                  exception['closed'] == true
                      ? app.t(
                          'withdraw_hours_date_closed',
                          args: {'date': textValue(exception['date'])},
                        )
                      : '${exception['date']} ${periods(exception['periods'])}',
                  style: TextStyle(color: muted),
                ),
            ],
            if (_outsideHours)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  _withdrawalClosed,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _withdrawBody(Map<String, dynamic>? from, bool disabled) {
    final t = AppScope.of(context).t;
    final muted = configuredColor(context, 'var(--color-text-3)');
    final secondary = configuredColor(context, 'var(--color-text-2)');
    return [
      _withdrawSection('account', [
        Text(
          t('withdrawal_account'),
          style: TextStyle(fontSize: 14, color: muted),
        ),
        const SizedBox(height: 12),
        if (from == null)
          _fundingUnavailable('no_account_for_withdraw')
        else
          _fundingAccountTile(from),
      ]),
      if (from != null) ...[
        _withdrawSection('method', [
          Text(
            t('withdrawal_method'),
            style: TextStyle(fontSize: 14, color: secondary),
          ),
          const SizedBox(height: 12),
          if (_types.isEmpty) ...[
            const SizedBox(height: 8),
            _withdrawEmpty(
              key: const ValueKey('withdraw-method-empty'),
              label: t('withdraw_no_method'),
            ),
          ] else ...[
            _withdrawalMethods(disabled),
            const SizedBox(height: 20),
            Text(
              t(
                _type == 'BankCard'
                    ? 'receiving_bank'
                    : _type == 'Wallet'
                    ? 'receiving_wallet'
                    : 'alipay.receiving',
              ),
              style: TextStyle(fontSize: 14, color: muted),
            ),
            const SizedBox(height: 12),
            _recipientPanel(disabled),
            if (_restrictedHours || _outsideHours) _withdrawalHoursNotice(),
          ],
        ], top: 8),
        if (_recipient != null)
          _withdrawSection(
            'amount',
            [
              if (_withdrawalAmounts.isNotEmpty) ...[
                Text(
                  t('withdraw_common_amounts'),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: secondary,
                  ),
                ),
                const SizedBox(height: 12),
                _presetGrid(disabled),
                const SizedBox(height: 12),
              ],
              _withdrawAmountHeader(),
              _amountField(disabled),
              const SizedBox(height: 12),
              ..._quoteStatus(),
              _withdrawRateAndHint(),
              if (_quote.isNotEmpty) _withdrawConfirmation(),
            ],
            top: _cnyWithdrawal ? 0 : 8,
            bottom: 20,
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Text(
            '· ${t('withdraw_bottom_tip_content')}',
            style: TextStyle(fontSize: 12, height: 1.5, color: muted),
          ),
        ),
      ],
    ];
  }

  Widget _fundingUnavailable(String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
    decoration: BoxDecoration(
      color: configuredColor(context, 'var(--color-bg-card)'),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      AppScope.of(context).t(label),
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: 14,
        color: configuredColor(context, 'var(--color-text-3)'),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_owner != null && _owner != _financeOwner(context)) {
      return PageFrame(
        title: _title,
        child: ErrorView(message: '账户身份已变化，请重新加载资金资料', onRetry: _load),
      );
    }
    if (_loading) return PageFrame(title: _title, child: const LoadingView());
    if (_error != null) {
      return PageFrame(
        title: _title,
        child: ErrorView(message: _error!, onRetry: _load),
      );
    }

    if (_transferRefreshPending &&
        !_transferBackgrounded &&
        !_busy &&
        !_uncertain &&
        ModalRoute.isCurrentOf(context) != false) {
      _scheduleTransferRefresh();
    }
    final from = _from;
    final disabled = _busy || _uncertain || _refreshingRecipient;
    final withdraw = !_deposit && !_transfer;
    final page = Scaffold(
      appBar: AppBar(
        title: Text(_title),
        backgroundColor: withdraw
            ? configuredColor(context, 'var(--color-bg-card-2)')
            : _fundingBackground,
        leading: IconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          onPressed: () => Navigator.maybePop(context),
          icon: S86Image(
            _dark
                ? 'assets/images/navBar/back_white.png'
                : 'assets/images/navBar/back_black.png',
            width: 24,
            height: 24,
          ),
        ),
      ),
      backgroundColor: _fundingBackground,
      bottomNavigationBar: from == null ? null : _fundingFooter(disabled),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: _transfer && !kIsWeb ? _refreshVisibleTransfer : _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: withdraw
                ? const EdgeInsets.only(bottom: 16)
                : EdgeInsets.fromLTRB(14, _transfer ? 20 : 10, 14, 16),
            children: withdraw
                ? _withdrawBody(from, disabled)
                : from != null
                ? _fundingBody(from, disabled)
                : _transferWalletRefreshFailed
                ? [
                    _fundingUnavailable('network_connection_failed_retry'),
                    TextButton(
                      onPressed: _refreshVisibleTransfer,
                      child: Text(AppScope.of(context).t('retry')),
                    ),
                  ]
                : [
                    _fundingUnavailable(
                      _deposit
                          ? 'no_account_for_deposit'
                          : 'no_account_for_transfer',
                    ),
                  ],
          ),
        ),
      ),
    );
    if (!_deposit) return page;
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) unawaited(_showFirstDepositReminder());
      },
      child: page,
    );
  }

  Widget _fundingDropdownArrow() => S86Image(
    _dark
        ? 'assets/images/common/dropdown_arrow.svg'
        : 'assets/images/market/arrow_down.svg',
    width: 20,
    height: 20,
  );

  Widget _fundingAccountTile(Map<String, dynamic> account) {
    final t = AppScope.of(context).t;
    final wallet = fundingIsWallet(account);
    final currency = textValue(account['currency']).trim();
    final id = textValue(account['id']);
    final suffix = id.isEmpty
        ? ''
        : ' (**${_deposit || id.length <= 2 ? id : id.substring(id.length - 2)})';
    final name = textValue(account['wallet_name']);
    final String title;
    if (wallet) {
      title = _deposit
          ? '${t('my_wallet')}${currency.isEmpty ? '' : '($currency)'}'
          : t('wallet_account_title');
    } else if (['0', '4'].contains(textValue(account['type']))) {
      title = t('real_account_title');
    } else {
      title = name.isNotEmpty ? name : t('real_account_title');
    }
    final muted = configuredColor(context, 'var(--color-text-3)');
    final radius = BorderRadius.circular(_deposit ? 9 : 8);
    return Material(
      color: configuredColor(
        context,
        _deposit && _dark ? 'var(--color-bg-card-2)' : 'var(--color-bg-card)',
      ),
      borderRadius: radius,
      child: InkWell(
        key: const ValueKey('funding-account-card'),
        borderRadius: radius,
        onTap: _busy || _uncertain ? null : () => _selectAccount(),
        child: Container(
          constraints: BoxConstraints(minHeight: _deposit ? 54 : 58),
          padding: _deposit
              ? const EdgeInsets.fromLTRB(13, 13, 15, 16)
              : const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              S86Image(
                wallet
                    ? (_deposit
                          ? 'assets/images/profile/wallet.svg'
                          : 'assets/images/profile/withdraw/wallet_icon.png')
                    : 'assets/images/profile/account_0.svg',
                width: _deposit ? 25 : 24,
                height: _deposit ? 25 : 24,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text.rich(
                      TextSpan(
                        text: title,
                        children: [
                          if (suffix.isNotEmpty)
                            TextSpan(
                              text: suffix,
                              style: TextStyle(
                                color: muted,
                                fontSize: 12,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: _deposit
                            ? FontWeight.w700
                            : FontWeight.w400,
                      ),
                    ),
                    if (!_deposit)
                      Text(
                        '${t('balance')}：${textValue(account['balance'], '0.00')}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: 14 / 12,
                          color: muted,
                        ),
                      ),
                  ],
                ),
              ),
              if (_deposit)
                const Icon(Icons.arrow_drop_down, size: 20)
              else
                _fundingDropdownArrow(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        Expanded(
          child: Text(label, style: Theme.of(context).textTheme.bodySmall),
        ),
        Text(value, style: const TextStyle(fontSize: 13)),
      ],
    ),
  );
}

bool fundingWalletAddressValid(String address, String network) {
  if (address.isEmpty) return false;
  final value = network.toUpperCase();
  if (value.contains('TRC')) {
    return RegExp(r'^T[1-9A-HJ-NP-Za-km-z]{33}$').hasMatch(address);
  }
  if (value.contains('ERC')) {
    return RegExp(r'^0x[0-9a-fA-F]{40}$').hasMatch(address);
  }
  return true;
}

class _FundingReceiptPage extends StatelessWidget {
  const _FundingReceiptPage({
    required this.transfer,
    required this.receipt,
    required this.from,
    required this.to,
    required this.owner,
    required this.time,
  });
  final String time;
  final bool transfer;
  final Map<String, dynamic> receipt, from, to;
  final _FinanceOwner? owner;
  @override
  Widget build(BuildContext context) {
    final t = AppScope.of(context).t;
    void back() => Navigator.pushReplacementNamed(context, '/mine/wallet');
    if (owner != _financeOwner(context)) {
      return PageFrame(
        title: '',
        child: ErrorView(message: '登录身份已变化，请返回重新查看', onRetry: back),
      );
    }
    String accountName(Map<String, dynamic> account) =>
        '${fundingIsWallet(account) ? t('my_wallet') : t('real_account_title')}(${textValue(account['id'])})';
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: back),
        actions: [
          TextButton(
            onPressed: back,
            child: Text(t('complete'), style: const TextStyle(fontSize: 12)),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 22, 14, 30),
          children: [
            Center(
              child: S86Image(
                'assets/images/profile/checked_color_second.svg',
                height: 48,
                width: 48,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              t(
                transfer
                    ? 'transfer_success'
                    : 'withdrawal_application_successful',
              ),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, color: Color(0xff009e4a)),
            ),
            if (transfer) ...[
              const SizedBox(height: 16),
              Text(
                '${t('transfer_sum')}(USD)',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    textValue(receipt['amount'], '--'),
                    style: const TextStyle(fontSize: 32),
                  ),
                  const SizedBox(width: 4),
                  Text('USD', style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
              const SizedBox(height: 42),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: configuredColor(context, 'var(--color-bg-card)'),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  children: [
                    for (final item in [
                      (t('recharge_method'), t('transfer')),
                      (t('charge_sum'), textValue(receipt['amount'], '--')),
                      (
                        t('receive_sum'),
                        textValue(
                          receipt['amount_received'] ?? receipt['amount'],
                          '--',
                        ),
                      ),
                      (t('payment'), accountName(from)),
                      (t('charge_to'), accountName(to)),
                      (t('flow_num'), textValue(receipt['order_id'], '--')),
                      (t('recharge_time'), time),
                    ])
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                item.$1,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Flexible(
                              child: Text(
                                item.$2,
                                textAlign: TextAlign.right,
                                style: const TextStyle(fontSize: 14),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ] else ...[
              const SizedBox(height: 16),
              Text(
                t('withdrawal_request_submitted'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 100),
              Center(
                child: SizedBox(
                  width: 112,
                  height: 45,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: Size.zero,
                      shape: const StadiumBorder(),
                    ),
                    onPressed: back,
                    child: Text(t('back')),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PayoutBankPicker extends StatefulWidget {
  const _PayoutBankPicker({
    required this.banks,
    required this.selected,
    required this.owner,
  });
  final List<Map<String, dynamic>> banks;
  final String selected;
  final _FinanceOwner? owner;
  @override
  State<_PayoutBankPicker> createState() => _PayoutBankPickerState();
}

class _PayoutBankPickerState extends State<_PayoutBankPicker> {
  final query = TextEditingController();
  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppScope.of(context).t;
    final media = MediaQuery.of(context);
    final keyword = query.text.trim();
    final available = widget.banks
        .map((bank) => textValue(bank['bank_name'] ?? bank['name']))
        .where((name) => name.toLowerCase().contains(keyword.toLowerCase()))
        .toSet()
        .toList();
    final current = _financeOwner(context) == widget.owner;
    final noMatch = available.isEmpty && keyword.isNotEmpty;
    final compact = media.size.height <= 700 || media.viewInsets.bottom > 0;
    final secondary = configuredColor(context, 'var(--color-text-2)');
    const closeColor = Color(0xff9aa0a6);
    const emptyColor = Color(0xff969799);
    final image = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const S86Image(
          'assets/images/authentication/svg/bank_empty_bankSelect.svg',
          width: 127,
          height: 86,
        ),
        const SizedBox(height: 20),
        Text(
          t(noMatch ? 'bank_not_found_add_tip' : 'noData'),
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 14,
            height: 20 / 14,
            color: emptyColor,
          ),
        ),
        if (noMatch) ...[
          const SizedBox(height: 22),
          OutlinedButton.icon(
            key: const ValueKey('bank-select-add-search'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(148, 34),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              side: BorderSide(color: Theme.of(context).colorScheme.primary),
              shape: const StadiumBorder(),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              iconSize: 14,
            ),
            onPressed: () => Navigator.pop(context, keyword),
            icon: const Icon(Icons.add),
            label: Text(
              t('add_this_bank'),
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ],
    );

    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SizedBox(
        height: (media.size.height - media.viewInsets.bottom) * .72,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              SizedBox(
                height: 52,
                child: Padding(
                  padding: const EdgeInsets.only(left: 24, right: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          t('choose_bank'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(
                          Icons.close,
                          size: 20,
                          color: closeColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (!current)
                const Expanded(child: Center(child: Text('登录身份已变化，请返回重新查看')))
              else ...[
                SizedBox(
                  height: 36,
                  child: TextField(
                    key: const ValueKey('bank-select-search'),
                    controller: query,
                    style: const TextStyle(
                      fontSize: 14,
                      color: Color(0xff111318),
                    ),
                    textAlignVertical: TextAlignVertical.center,
                    decoration: InputDecoration(
                      hintText: t('bank_name_search_hint'),
                      hintStyle: const TextStyle(
                        fontSize: 14,
                        color: Color(0xff5e6672),
                      ),
                      prefixIcon: const Icon(
                        Icons.search,
                        size: 16,
                        color: closeColor,
                      ),
                      prefixIconConstraints: const BoxConstraints.tightFor(
                        width: 34,
                        height: 36,
                      ),
                      suffixIcon: query.text.isEmpty
                          ? null
                          : IconButton(
                              onPressed: () {
                                query.clear();
                                setState(() {});
                              },
                              padding: EdgeInsets.zero,
                              icon: const Icon(
                                Icons.close,
                                size: 16,
                                color: closeColor,
                              ),
                            ),
                      suffixIconConstraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      isDense: true,
                      filled: true,
                      fillColor: const Color(0xfff7f8fa),
                      contentPadding: const EdgeInsets.only(right: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(18),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(height: 20),
                Expanded(
                  child: available.isNotEmpty
                      ? ListView.builder(
                          padding: const EdgeInsets.fromLTRB(24, 0, 24, 48),
                          itemCount: available.length,
                          itemBuilder: (context, index) {
                            final name = available[index];
                            return InkWell(
                              onTap: () => Navigator.pop(context, name),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 15,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        name,
                                        style: TextStyle(
                                          fontSize: 14,
                                          color: secondary,
                                        ),
                                      ),
                                    ),
                                    if (widget.selected == name)
                                      const Icon(
                                        Icons.check,
                                        size: 12,
                                        color: Color(0xff54c22a),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                        )
                      : noMatch
                      ? ListView(
                          padding: EdgeInsets.fromLTRB(
                            24,
                            media.viewInsets.bottom > 0
                                ? 12
                                : compact
                                ? 64
                                : 92,
                            24,
                            0,
                          ),
                          children: [image],
                        )
                      : Center(child: SingleChildScrollView(child: image)),
                ),
                if (noMatch)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      24,
                      6,
                      24,
                      media.viewInsets.bottom > 0
                          ? 8
                          : compact
                          ? 34
                          : 58,
                    ),
                    child: Text.rich(
                      TextSpan(
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: emptyColor,
                        ),
                        children: [
                          const TextSpan(
                            text: '* ',
                            style: TextStyle(color: Color(0xfff56c6c)),
                          ),
                          TextSpan(text: t('add_bank_name_notice')),
                        ],
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PayoutEditor extends StatefulWidget {
  const _PayoutEditor({
    required this.type,
    this.proofAccount,
    this.proofId,
    this.missingBankDraft = false,
  });
  final bool missingBankDraft;
  final String type;
  final Map<String, dynamic>? proofAccount;
  final String? proofId;
  @override
  State<_PayoutEditor> createState() => _PayoutEditorState();
}

class _PayoutEditorState extends State<_PayoutEditor> {
  final _form = GlobalKey<FormState>();
  final _bankName = TextEditingController(),
      _branch = TextEditingController(),
      _number = TextEditingController(),
      _code = TextEditingController();
  bool _loading = true, _busy = false, _unknown = false, _bankProofStep = false;
  String? _error;
  _FinanceOwner? _owner;
  int _countdown = 0;
  int _addressRevision = 0;
  Timer? _timer;
  String _currency = '', _network = '', _proof = '', _countryLabel = '';
  double? _progress;
  Map<String, dynamic>? _proofAccount;
  List<Map<String, dynamic>> _currencies = [], _banks = [];
  bool get _bank => widget.type == 'BankCard';
  bool get _wallet => widget.type == 'Wallet';
  bool get _supplement => widget.proofAccount != null || widget.proofId != null;
  String get _title => _bank
      ? '添加银行卡'
      : _wallet
      ? '添加钱包地址'
      : _supplement
      ? '支付宝主页证明'
      : '添加支付宝账户';
  List<String> get _networks {
    final selected = _currencies
        .where((c) => c['cryptocurrency_name'] == _currency)
        .firstOrNull;
    return selected?['networks'] is List
        ? (selected!['networks'] as List).map((n) => '$n').toList()
        : [];
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final c in [_bankName, _branch, _number, _code]) {
      c.dispose();
    }
    super.dispose();
  }

  bool _sameOwner(_FinanceOwner? owner) =>
      mounted && _owner == owner && _financeOwner(context) == owner;
  bool _current([_FinanceOwner? owner]) =>
      _sameOwner(owner ?? _owner) &&
      (ModalRoute.of(context)?.isCurrent ?? true);
  Future<void> _load() async {
    final app = AppScope.of(context);
    final owner = _financeOwner(context);
    _addressRevision++;
    if (_owner != null && _owner != owner) {
      for (final controller in [_bankName, _branch, _number, _code]) {
        controller.clear();
      }
      _timer?.cancel();
      _countdown = 0;
      _proof = '';
      _progress = null;
      _proofAccount = null;
      _bankProofStep = false;
      _busy = false;
      _unknown = false;
      _currency = '';
      _network = '';
    }
    _owner = owner;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await app.refreshUser(allowMissingAccount: true);
      if (!mounted || !_current(owner)) return;
      if (_bank) {
        final results = await Future.wait([
          app.api.get(
            '/violet/api/account/countries',
            query: {
              'language':
                  const {'CN': 'zh-CN', 'TW': 'zh-TW', 'HK': 'zh-HK'}[textValue(
                    app.user['country'],
                  )] ??
                  'en',
            },
          ),
          app.api.get('/violet/api/user/get/currency/list'),
          app.api.get('/violet/api/user/get/bank/list'),
        ]);
        if (!mounted || !_current(owner)) return;
        final country =
            [
                  ...asMaps(asMap(results[0])['countries']),
                  ...asMaps(asMap(results[0])['hot_countries']),
                ]
                .where(
                  (c) => textValue(c['key']) == textValue(app.user['country']),
                )
                .firstOrNull;
        _countryLabel = textValue(
          country?['value'],
          textValue(app.user['country']),
        );
        final code = textValue(country?['currency_code']);
        _currencies = asMaps(asMap(results[1])['currencies']);
        _currency = _currencies.any((c) => c['code'] == code) ? code : '';
        _banks = asMaps(asMap(results[2])['banks']);
      } else if (_wallet) {
        final result = asMap(
          await app.api.get('/violet/api/account/cryptocurrency'),
        );
        if (!mounted || !_current(owner)) return;
        _currencies = asMaps(result['crypto_currencies']);
        _currency = textValue(_currencies.firstOrNull?['cryptocurrency_name']);
        _network = _networks.firstOrNull ?? '';
      } else if (_supplement) {
        final data = asMap(
          await app.api.get('/violet/api/user/get/alipay/list'),
        );
        if (!mounted || !_current(owner)) return;
        final id = textValue(widget.proofAccount?['id'] ?? widget.proofId);
        _proofAccount = asMaps(
          data['alipay_accounts'],
        ).where((a) => textValue(a['id']) == id).firstOrNull;
        if (_proofAccount == null ||
            (textValue(_proofAccount!['status']) != '2' &&
                textValue(_proofAccount!['proof_image']).isNotEmpty)) {
          throw const ApiException('该账户当前不允许更换证明，请返回账户列表刷新');
        }
      }
    } catch (e) {
      if (_sameOwner(owner)) _error = '$e';
    } finally {
      if (_sameOwner(owner)) setState(() => _loading = false);
    }
  }

  bool get _bankDetailsComplete =>
      _bankName.text.trim().isNotEmpty &&
      _branch.text.trim().isNotEmpty &&
      RegExp(r'^\d{11,19}$').hasMatch(_number.text) &&
      _currency.isNotEmpty;

  Future<void> _chooseBank() async {
    final owner = _owner;
    if (_busy || _unknown || !_current(owner)) return;
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: configuredColor(context, 'var(--color-popup-bg)'),
      barrierColor: configuredColor(context, 'var(--color-popup-overlay)'),
      showDragHandle: false,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => _PayoutBankPicker(
        banks: _banks,
        selected: _bankName.text,
        owner: owner,
      ),
    );
    if (selected != null && mounted && _current(owner)) {
      setState(() => _bankName.text = selected);
    }
  }

  Future<void> _nextBank() async {
    final owner = _owner;
    if (_busy ||
        !_current(owner) ||
        !_form.currentState!.validate() ||
        !_bankDetailsComplete) {
      return;
    }
    final app = AppScope.of(context);
    setState(() => _busy = true);
    try {
      final data = asMap(
        await app.api.get('/violet/api/user/get/bank_card/list'),
      );
      if (!mounted || !_current(owner)) return;
      final number = _number.text.trim();
      if (asMaps(data['bank_cards']).any(
        (item) =>
            textValue(item['status']) != '2' &&
            textValue(item['card_number']).replaceAll(RegExp(r'\s+'), '') ==
                number,
      )) {
        showMessage(context, app.t('bank_card_exists'));
        return;
      }
      setState(() {
        // H5 rebuilds the bank draft on every entry to the proof page.
        _proof = '';
        _bankProofStep = true;
      });
    } catch (e) {
      if (mounted && _current(owner)) showMessage(context, '$e');
    } finally {
      if (_sameOwner(owner)) setState(() => _busy = false);
    }
  }

  Future<void> _pasteAddress() async {
    final owner = _owner;
    if (_busy || _unknown || !_current(owner)) return;
    final revision = ++_addressRevision;
    try {
      final copied = await Clipboard.getData(Clipboard.kTextPlain);
      final text = copied?.text;
      if (text == null ||
          revision != _addressRevision ||
          _loading ||
          _busy ||
          _unknown ||
          !_current(owner)) {
        return;
      }
      setState(() => _number.text = text);
    } on PlatformException {
      // The platform can deny or fail the read. Leave the field editable.
    } on MissingPluginException {
      // The clipboard may be unavailable on this platform.
    }
  }

  Future<void> _proofExample() => showDialog<void>(
    context: context,
    builder: (dialog) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: SafeArea(
        child: Stack(
          children: [
            Center(
              child: InteractiveViewer(
                child: S86Image(
                  'assets/images/authentication/alipay_proof_example.jpg',
                  fit: BoxFit.contain,
                ),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton(
                key: const ValueKey('payout-example-close'),
                tooltip: AppScope.of(context).t('close'),
                color: Colors.white,
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(dialog),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _fieldCard(String label, Widget child, {String? tip}) => Padding(
    padding: EdgeInsets.only(
      bottom: _bank ? 0 : 20,
      left: _bank ? 16 : 0,
      right: _bank ? 16 : 0,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: _bank
              ? const EdgeInsets.symmetric(vertical: 13)
              : const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: Theme.of(context).brightness == Brightness.dark
                ? Colors.black
                : Colors.white,
            borderRadius: BorderRadius.circular(_bank ? 0 : 10),
            border: _bank
                ? Border(
                    bottom: BorderSide(
                      width: .5,
                      color: Theme.of(context).dividerColor,
                    ),
                  )
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: _bank ? 12 : 14,
                  fontWeight: _bank ? FontWeight.w500 : FontWeight.w400,
                  color: configuredColor(
                    context,
                    _bank ? 'var(--color-text-2)' : 'var(--color-text-3)',
                  ),
                ),
              ),
              SizedBox(height: _bank ? 8 : 12),
              child,
            ],
          ),
        ),
        if (tip != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              tip,
              style: const TextStyle(
                fontSize: 12,
                color: Color(0xffbcbcbc),
                height: 1.5,
              ),
            ),
          ),
      ],
    ),
  );

  Widget _proofField() {
    final app = AppScope.of(context),
        dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: _bank ? EdgeInsets.zero : const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: _bank
            ? null
            : dark
            ? Colors.black
            : Colors.white,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!_bank) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    app.t('alipay.proof'),
                    style: TextStyle(
                      fontSize: 14,
                      color: configuredColor(context, 'var(--color-text-3)'),
                    ),
                  ),
                ),
                TextButton(
                  key: const ValueKey('payout-proof-example'),
                  onPressed: _proofExample,
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    app.t('alipay.proof_example'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              app.t('alipay.proof_tip'),
              style: const TextStyle(
                fontSize: 12,
                color: Color(0xffbcbcbc),
                height: 1.5,
              ),
            ),
            const SizedBox(height: 12),
          ],
          Stack(
            clipBehavior: Clip.none,
            children: [
              InkWell(
                key: const ValueKey('payout-proof-upload'),
                onTap: _busy || _unknown ? null : _upload,
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  height: 171,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: configuredColor(context, 'var(--color-bg-card)'),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: _proof.isEmpty
                      ? Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(
                                color: dark ? Colors.black : Colors.white,
                                shape: BoxShape.circle,
                              ),
                              child: const Center(
                                child: S86Image(
                                  'assets/images/authentication/camera.png',
                                  width: 24,
                                  height: 24,
                                ),
                              ),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              app.t(
                                _bank
                                    ? 'front_bank_card'
                                    : 'alipay.proof_upload',
                              ),
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: configuredColor(
                                  context,
                                  'var(--color-text-3)',
                                ),
                              ),
                            ),
                          ],
                        )
                      : S86Image(_proof, fit: BoxFit.contain),
                ),
              ),
              if (_proof.isNotEmpty)
                Positioned(
                  top: -10,
                  right: -6,
                  child: IconButton(
                    key: const ValueKey('payout-proof-clear'),
                    onPressed: _busy || _unknown
                        ? null
                        : () => setState(() => _proof = ''),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xffea394c),
                      foregroundColor: Colors.white,
                      minimumSize: const Size(24, 24),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.remove, size: 18),
                  ),
                ),
            ],
          ),
          if (_progress != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: LinearProgressIndicator(value: _progress),
            ),
        ],
      ),
    );
  }

  Future<void> _upload() async {
    final owner = _owner;
    if (_busy || _unknown) return;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: const Text('拍摄'),
            leading: const Icon(Icons.camera_alt_outlined),
            onTap: () => Navigator.pop(context, ImageSource.camera),
          ),
          ListTile(
            title: const Text('从相册选择'),
            leading: const Icon(Icons.photo_library_outlined),
            onTap: () => Navigator.pop(context, ImageSource.gallery),
          ),
        ],
      ),
    );
    if (source == null || !_current(owner)) return;
    setState(() => _busy = true);
    XFile? image;
    try {
      image = await ImagePicker().pickImage(
        source: source,
        requestFullMetadata: source != ImageSource.gallery,
        maxWidth: 2400,
        maxHeight: 2400,
        imageQuality: 90,
      );
      if (image == null || !_current(owner)) return;
      setState(() => _progress = 0);
      if (!mounted) return;
      final uploaded = await uploadImage(
        AppScope.of(context),
        image,
        isCancelled: () => !_current(owner),
        onProgress: (value) {
          if (_current(owner)) setState(() => _progress = value);
        },
      );
      if (_current(owner)) setState(() => _proof = uploaded);
    } catch (e) {
      if (mounted && _current(owner)) showMessage(context, '$e');
    } finally {
      releaseOwnedImageFile(image);
      if (_sameOwner(owner)) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _sendCode() async {
    final owner = _owner;
    if (_busy || _unknown || _countdown > 0 || !_current(owner)) return;
    final app = AppScope.of(context);
    if (_wallet && _number.text.trim().isEmpty) {
      showMessage(context, app.t('please_input_wallet_tip'));
      return;
    }
    if (!_bank &&
        !_wallet &&
        ![true, 1, '1'].contains(app.user['tel_bind_status'])) {
      showMessage(context, app.t('alipay.phone_required'));
      await openLink(context, '/mine/phone2');
      return;
    }
    if (![true, 1, '1'].contains(app.user['tel_bind_status']) &&
        ![true, 1, '1'].contains(app.user['email_bind_status'])) {
      showMessage(context, '请先绑定手机或邮箱');
      return;
    }
    final captcha = await showS86Captcha(context);
    if (captcha == null || !_current(owner)) return;
    setState(() => _busy = true);
    try {
      await app.api.post('/violet/api/user/send_vcode', {
        ...captcha,
        'code_type': 5,
      });
      if (!mounted || !_current(owner)) return;
      setState(() => _countdown = 60);
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!_sameOwner(owner) || _countdown <= 1) {
          timer.cancel();
          if (_sameOwner(owner)) setState(() => _countdown = 0);
        } else {
          setState(() => _countdown--);
        }
      });
    } catch (e) {
      if (mounted && _current(owner)) showMessage(context, '$e');
    } finally {
      if (_sameOwner(owner)) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    final owner = _owner;
    if (_busy ||
        _unknown ||
        !_current(owner) ||
        !_form.currentState!.validate()) {
      return;
    }
    final app = AppScope.of(context);
    if (_bank && (!_bankProofStep || !_bankDetailsComplete)) return;
    if (_bank &&
        ![true, 1, '1'].contains(app.user['bank_card_status']) &&
        textValue(app.user['identity_status']) != '2') {
      showMessage(context, '请先完成身份认证');
      return;
    }
    if (_wallet && (_currency.isEmpty || _network.isEmpty)) {
      showMessage(context, '请选择服务端开放的币种和网络');
      return;
    }
    if ((_bank || !_wallet) && _proof.isEmpty) {
      showMessage(context, _bank ? '请上传银行账户凭证' : '请上传支付宝我的主页截图');
      return;
    }
    if (!_bank &&
        !_wallet &&
        !_supplement &&
        (textValue(app.user['identity_status']) != '2' ||
            ![true, 1, '1'].contains(app.user['tel_bind_status']))) {
      showMessage(context, '请先完成实名认证并绑定开户手机号');
      return;
    }
    var wrote = false;
    _addressRevision++;
    setState(() => _busy = true);
    try {
      if (_supplement) {
        wrote = true;
        _unknown = true;
        await app.api.post('/violet/api/user/supplement/alipay/proof', {
          'id': _proofAccount!['id'],
          'proof_image': _proof,
        });
      } else if (_bank || _wallet) {
        final family = _bank ? 'bank_card' : 'e_wallet';
        final listKey = _bank ? 'bank_cards' : 'e_wallets';
        final before = asMaps(
          asMap(
            await app.api.get('/violet/api/user/get/$family/list'),
          )[listKey],
        );
        if (!mounted || !_current(owner)) return;
        String withoutWhitespace(String value) =>
            value.replaceAll(RegExp(r'\s+'), '');
        final cleaned = _bank
            ? withoutWhitespace(_number.text)
            : _number.text.trim();
        final duplicateKey = withoutWhitespace(cleaned);
        if (before.any(
          (r) =>
              textValue(r['status']) != '2' &&
              withoutWhitespace(
                    textValue(r[_bank ? 'card_number' : 'payment_address']),
                  ) ==
                  duplicateKey,
        )) {
          throw const ApiException('该收款账户已存在，请勿重复添加');
        }
        if (_wallet && !fundingWalletAddressValid(cleaned, _network)) {
          throw const ApiException('钱包地址格式不正确');
        }
        final payload = _bank
            ? <String, dynamic>{
                'bank_name': _bankName.text.trim(),
                'card_number': cleaned,
                'branch_name': _branch.text.trim(),
                'currency': _currency,
                'country': app.user['country'],
                'holder_name': app.user['name'],
                'front_picture': _proof,
              }
            : <String, dynamic>{
                'currency': _currency,
                'network': _network,
                'payment_address': cleaned,
                'verify_code': _code.text.trim(),
              };
        wrote = true;
        _unknown = true;
        final result = asMap(
          await app.api.post('/violet/api/user/submit/$family', payload),
        );
        if (!mounted || !_current(owner)) return;
        if (!before.any((r) => textValue(r['status']) == '1')) {
          dynamic id = result['id'];
          if (id == null) {
            final refreshed = asMaps(
              asMap(
                await app.api.get('/violet/api/user/get/$family/list'),
              )[listKey],
            );
            if (!mounted || !_current(owner)) return;
            final matches = refreshed.where(
              (r) =>
                  textValue(r['status']) == '1' &&
                  textValue(
                        r[_bank ? 'card_number' : 'payment_address'],
                      ).trim().toLowerCase() ==
                      cleaned.toLowerCase() &&
                  (_bank ||
                      r['currency'] == _currency && r['network'] == _network),
            );
            if (_bank) {
              id = matches.lastOrNull?['id'];
            } else {
              final ids = matches
                  .map((r) => r['id'])
                  .where((id) => textValue(id).trim().isNotEmpty)
                  .toSet();
              if (ids.length == 1) id = ids.single;
            }
          }
          if (id != null) {
            try {
              await app.api.post('/violet/api/user/set/default/$family', {
                'id': id,
              });
            } catch (e) {
              if (mounted && _current(owner)) {
                showMessage(context, '资料已提交，默认收款账户设置未完成：$e');
              }
            }
          }
        }
      } else {
        wrote = true;
        _unknown = true;
        await app.api.post('/violet/api/user/submit/alipay', {
          'proof_image': _proof,
          'verify_code': _code.text.trim(),
        });
      }
      if (!mounted || !_current(owner)) return;
      showMessage(context, '收款资料已提交，请在列表中核对审核状态');
      if (_bank) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute<void>(
            builder: (_) => const _PayoutSubmissionResult(),
          ),
        );
      } else {
        Navigator.pop(context);
      }
    } catch (e) {
      if (!mounted || !_current(owner)) return;
      if (wrote &&
          (e is! ApiException ||
              e.outcomeUnknown ||
              e.code == null ||
              (e.code! >= 200 && e.code! < 400) ||
              e.code! >= 500 && e.code! < 600)) {
        setState(() => _unknown = true);
        showMessage(context, '暂未确认资料提交结果，请返回收款账户列表核对，避免重复提交');
      } else {
        _unknown = false;
        showMessage(context, '$e');
      }
    } finally {
      if (_sameOwner(owner)) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = AppScope.of(context).user, t = AppScope.of(context).t;
    if (_owner != null && _owner != _financeOwner(context)) {
      return PageFrame(
        title: _title,
        child: ErrorView(message: '登录身份已变化，请重新加载', onRetry: _load),
      );
    }
    if (_loading) return PageFrame(title: _title, child: const LoadingView());
    if (_error != null) {
      return PageFrame(
        title: _title,
        child: ErrorView(message: _error!, onRetry: _load),
      );
    }

    if (widget.missingBankDraft) {
      return PageFrame(
        title: _title,
        child: ErrorView(
          message: '请先填写银行卡资料',
          onRetry: () => openLink(context, '/mine/authentication/bank/add'),
        ),
      );
    }
    final identityVerified = textValue(user['identity_status']) == '2',
        phoneBound = [true, 1, '1'].contains(user['tel_bind_status']);
    final disabled = _busy || _unknown;
    final plain = const InputDecoration(
      isDense: true,
      filled: false,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      contentPadding: EdgeInsets.zero,
    );
    void changed(String value) => setState(() {});
    final title = _bank
        ? t('add_bank_card')
        : _wallet
        ? t('add_wallet')
        : _supplement
        ? t(
            textValue(_proofAccount?['status']) == '2'
                ? 'alipay.proof_replace'
                : 'alipay.proof_supplement',
          )
        : t('alipay.add');
    final form = Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_bank && !_bankProofStep) ...[
            Text(
              t('input_bank_info'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 10),
            Text(
              t('input_bank_more_info'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 17),
            _fieldCard(
              t('country_area'),
              Text(
                _countryLabel.isEmpty
                    ? textValue(user['country'])
                    : _countryLabel,
              ),
            ),
            _fieldCard(
              t('bank_name'),
              _banks.isEmpty
                  ? TextFormField(
                      key: const ValueKey('payout-bank-name'),
                      controller: _bankName,
                      enabled: !disabled,
                      decoration: plain.copyWith(hintText: t('please_input')),
                      onChanged: changed,
                      validator: (v) => v?.trim().isNotEmpty == true
                          ? null
                          : t('please_input'),
                    )
                  : TextFormField(
                      key: const ValueKey('payout-bank-name'),
                      controller: _bankName,
                      readOnly: true,
                      enabled: !disabled,
                      onTap: _chooseBank,
                      decoration: plain.copyWith(
                        hintText: t('select_please'),
                        suffixIcon: const Icon(Icons.arrow_drop_down, size: 16),
                      ),
                      validator: (value) => value?.trim().isNotEmpty == true
                          ? null
                          : t('select_please'),
                    ),
            ),
            _fieldCard(
              t('branch_name'),
              TextFormField(
                key: const ValueKey('payout-bank-branch'),
                controller: _branch,
                enabled: !disabled,
                decoration: plain.copyWith(hintText: t('please_input')),
                onChanged: changed,
                validator: (v) =>
                    v?.trim().isNotEmpty == true ? null : t('please_input'),
              ),
            ),
            _fieldCard(t('card_holder'), Text(textValue(user['name'], '--'))),
            _fieldCard(
              t('bank_card_code'),
              TextFormField(
                key: const ValueKey('payout-bank-number'),
                controller: _number,
                enabled: !disabled,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(19),
                ],
                decoration: plain.copyWith(hintText: t('please_input')),
                onChanged: changed,
                validator: (v) => RegExp(r'^\d{11,19}$').hasMatch(v ?? '')
                    ? null
                    : t('bank_card_format_error'),
              ),
              tip: t('card_numer_tip'),
            ),
            _fieldCard(
              t('bank_currency'),
              Text(_currency.isEmpty ? '当前国家未配置收款币种，请联系客服' : _currency),
            ),
          ],
          if (_bank && _bankProofStep) ...[
            Text(
              t('submit_bank_info'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 5),
            Text(
              t('submit_bank_more_info'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 20),
            Text(
              '* ${t('account_name')}（${textValue(user['name'])}）',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Text(
              '* ${t('account_number')}（${_number.text}）',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 25),
            _proofField(),
          ],
          if (_wallet) ...[
            _walletSelector(t('currency'), network: false, disabled: disabled),
            _walletSelector(t('net'), network: true, disabled: disabled),
            _fieldCard(
              t('wallet_address'),
              TextFormField(
                key: const ValueKey('payout-wallet-address'),
                controller: _number,
                enabled: !disabled,
                onChanged: (_) => _addressRevision++,
                decoration: plain.copyWith(
                  hintText: t('please_input_wallet_tip'),
                  suffixIcon: TextButton(
                    key: const ValueKey('payout-wallet-paste'),
                    onPressed: disabled ? null : _pasteAddress,
                    child: Text(t('paster')),
                  ),
                ),
                validator: (v) =>
                    fundingWalletAddressValid(v?.trim() ?? '', _network)
                    ? null
                    : '请输入正确的钱包地址',
              ),
            ),
          ],
          if (!_bank && !_wallet) ...[
            if (_supplement) ...[
              Container(
                key: const ValueKey('alipay-proof-account'),
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: Theme.of(context).brightness == Brightness.dark
                      ? Colors.black
                      : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    const S86Image(
                      'assets/images/authentication/svg/alipay.svg',
                      width: 32,
                      height: 32,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            textValue(_proofAccount?['account_masked']),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${t('alipay.holder')}：${textValue(_proofAccount?['holder_name'], '-')}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    Text(
                      t(
                        'alipay.status_${textValue(_proofAccount?['status'], '0')}',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
            ] else ...[
              if (!_supplement && !identityVerified)
                _guidance(
                  t('alipay.identity_required'),
                  t('alipay.go_verify'),
                  '/mine/authentication2/user',
                ),
              _fieldCard(
                t('alipay.holder'),
                Text(
                  textValue(_proofAccount?['holder_name'] ?? user['name'], '-'),
                ),
                tip: _supplement ? null : t('alipay.holder_tip'),
              ),
              if (!_supplement && identityVerified && !phoneBound)
                _guidance(
                  t('alipay.phone_required'),
                  t('alipay.go_bind_phone'),
                  '/mine/phone2',
                ),
              _fieldCard(
                t('alipay.account'),
                Text(
                  textValue(
                    _proofAccount?['account_masked'],
                    phoneBound
                        ? '(${textValue(user['tel_area_code'])}) ${textValue(user['tel'])}'
                        : '-',
                  ),
                ),
                tip: _supplement ? null : t('alipay.account_phone_tip'),
              ),
            ],
            _proofField(),
            const SizedBox(height: 20),
          ],
          if (!_bank && !_supplement) ...[
            _fieldCard(
              '',
              TextFormField(
                controller: _code,
                enabled: !disabled,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(6),
                ],
                decoration: plain.copyWith(
                  hintText: t(
                    phoneBound
                        ? 'please_input_phone_verify_code'
                        : 'please_input_email_verify_code',
                  ),
                  suffixIcon: TextButton(
                    onPressed: disabled || _countdown > 0 ? null : _sendCode,
                    child: Text(
                      _countdown > 0
                          ? '$_countdown'
                          : t('get_verification_code'),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
                validator: (v) =>
                    RegExp(r'^\d{6}$').hasMatch(v ?? '') ? null : '请输入 6 位验证码',
              ),
              tip: phoneBound
                  ? '${t('local_phone_num')} (${textValue(user['tel_area_code'])}) ${textValue(user['tel'])}'
                  : [true, 1, '1'].contains(user['email_bind_status'])
                  ? '${t('local_email')} ${textValue(user['email'])}'
                  : t('no_phone_num_and_email'),
            ),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).dividerColor,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                t(_wallet ? 'add_wallet_bottom_tip' : 'alipay.bottom_tip'),
                style: const TextStyle(fontSize: 10, height: 1.5),
              ),
            ),
          ],
        ],
      ),
    );
    return PopScope(
      canPop: !_bankProofStep,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_busy) setState(() => _bankProofStep = false);
      },
      child: Scaffold(
        backgroundColor: _bank
            ? Theme.of(context).brightness == Brightness.dark
                  ? Colors.black
                  : Colors.white
            : configuredColor(context, 'var(--color-bg-card)'),
        appBar: AppBar(
          title: Text(title),
          leading: BackButton(
            onPressed: _busy
                ? null
                : () {
                    if (_bankProofStep) {
                      setState(() => _bankProofStep = false);
                    } else {
                      Navigator.maybePop(context);
                    }
                  },
          ),
        ),
        body: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(15, _bank ? 25 : 20, 15, 20),
            child: form,
          ),
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(15, 10, 15, 20),
            child: _unknown
                ? const Text('提交结果尚待核对，请返回列表查看当前账户状态。')
                : SizedBox(
                    height: 48,
                    child: FilledButton(
                      key: const ValueKey('payout-editor-submit'),
                      style: FilledButton.styleFrom(
                        disabledBackgroundColor: Theme.of(
                          context,
                        ).colorScheme.primary.withValues(alpha: .3),
                        disabledForegroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(15),
                        ),
                      ),
                      onPressed:
                          disabled ||
                              (_bank &&
                                  (!_bankDetailsComplete ||
                                      _bankProofStep && _proof.isEmpty)) ||
                              (!_bank &&
                                  !_wallet &&
                                  !_supplement &&
                                  (!identityVerified || !phoneBound))
                          ? null
                          : _bank && !_bankProofStep
                          ? _nextBank
                          : _submit,
                      child: Text(
                        _busy
                            ? '处理中…'
                            : t(_bank && !_bankProofStep ? 'next' : 'submit'),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _walletSelector(
    String title, {
    required bool network,
    required bool disabled,
  }) {
    final value = network ? _network : _currency;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 15, bottom: 5),
            child: Text(
              title,
              style: TextStyle(
                fontSize: 14,
                color: configuredColor(context, 'var(--color-text-3)'),
              ),
            ),
          ),
          InkWell(
            key: network
                ? ValueKey('payout-wallet-network-$_currency')
                : const ValueKey('payout-wallet-currency'),
            onTap: disabled
                ? null
                : () => _chooseWalletOption(network: network, title: title),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: configuredColor(context, 'var(--color-bg)'),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      value.isEmpty ? '--' : value,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const Icon(Icons.arrow_drop_down, size: 20),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _chooseWalletOption({
    required bool network,
    required String title,
  }) async {
    if (!_current() || _busy || _unknown) return;
    final owner = _owner, currency = _currency;
    final options = network
        ? _networks
        : _currencies.map((c) => textValue(c['cryptocurrency_name'])).toList();
    final active = network ? _network : _currency;
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: configuredColor(context, 'var(--color-bg-2)'),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheet) {
        if (!_sameOwner(owner) || _financeOwner(sheet) != owner) {
          return const SizedBox.shrink();
        }
        return SafeArea(
          top: false,
          child: SizedBox(
            key: const ValueKey('payout-wallet-picker'),
            height: MediaQuery.sizeOf(sheet).height * .6,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: const TextStyle(fontSize: 16),
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('payout-wallet-picker-close'),
                        onPressed: () => Navigator.pop(sheet),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    children: [
                      for (final option in options)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: InkWell(
                            key: ValueKey('payout-wallet-option-$option'),
                            onTap: () => Navigator.pop(sheet, option),
                            child: Container(
                              padding: const EdgeInsets.all(15),
                              decoration: BoxDecoration(
                                color: configuredColor(
                                  sheet,
                                  'var(--color-bg-2)',
                                ),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      option,
                                      style: const TextStyle(fontSize: 14),
                                    ),
                                  ),
                                  Icon(
                                    option == active
                                        ? Icons.check_circle
                                        : Icons.circle_outlined,
                                    size: 16,
                                    color: option == active
                                        ? const Color(0xff59c069)
                                        : Theme.of(sheet).dividerColor,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (choice == null ||
        !_current(owner) ||
        _busy ||
        _unknown ||
        currency != _currency ||
        !options.contains(choice)) {
      return;
    }
    setState(() {
      _addressRevision++;
      if (network) {
        _network = choice;
      } else {
        _currency = choice;
        _network = _networks.firstOrNull ?? '';
      }
    });
  }

  Widget _guidance(String message, String action, String route) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark
            ? Colors.black
            : Colors.white,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(child: Text(message, style: const TextStyle(fontSize: 13))),
          const SizedBox(width: 10),
          TextButton(
            onPressed: () => openLink(context, route),
            child: Text(action, style: const TextStyle(fontSize: 12)),
          ),
        ],
      ),
    ),
  );
}

String assetDetailKind(Map<String, dynamic> args) {
  final raw = textValue(args['kind'] ?? args['type']);
  return ['wallet', 'simulation', 'trial'].contains(raw) ? raw : 'real';
}

/// 明确携带账户ID时严格匹配类别、类型与平台，禁止回落为其他钱包。
Map<String, dynamic>? resolveAssetDetailAccount({
  required Map<String, dynamic> args,
  required List<Map<String, dynamic>> wallets,
  required List<Map<String, dynamic>> tradingAccounts,
  Map<String, dynamic> currentAccount = const {},
  String platform = '',
}) {
  final kind = assetDetailKind(args);
  final id = textValue(args['walletId'] ?? args['wallet_id'] ?? args['id']);
  final type = textValue(args['accountType'] ?? args['account_type']);
  final requestedPlatform = textValue(
    args['platform'] ?? args['account_platform'],
    platform,
  ).toUpperCase();
  if (kind == 'wallet') {
    return id.isEmpty
        ? wallets.firstOrNull
        : wallets.where((a) => textValue(a['id']) == id).firstOrNull;
  }
  bool category(Map<String, dynamic> a) =>
      kind == 'simulation' || kind == 'trial'
      ? textValue(a['type']) == '1'
      : ['0', '4'].contains(textValue(a['type']));
  bool matches(Map<String, dynamic> a) =>
      category(a) &&
      (requestedPlatform.isEmpty ||
          textValue(a['platform']).toUpperCase() == requestedPlatform) &&
      (type.isEmpty || textValue(a['type']) == type) &&
      (id.isEmpty || textValue(a['id']) == id);
  if (id.isNotEmpty) return tradingAccounts.where(matches).firstOrNull;
  return matches(currentAccount)
      ? currentAccount
      : tradingAccounts.where(matches).firstOrNull;
}

Map<String, dynamic> assetFlowQuery(
  Map<String, dynamic> account,
  String kind, {
  int offset = 0,
  int limit = 10,
}) => {
  if (kind == 'wallet')
    'wallet_id': account['id']
  else ...{
    'account_id': account['id'],
    'account_type': account['type'],
  },
  'offset': offset,
  'limit': limit,
};
String assetFlowSignedAmount(Map<String, dynamic> item) {
  final wallet = item['change_type'] != null;
  final amount = _financialNumber(
    wallet ? item['change_amount'] : item['amount'],
  );
  if (amount == null || !amount.isFinite) return '--';
  final negative = wallet ? textValue(item['change_type']) != '0' : amount < 0;
  return '${negative
      ? '-'
      : amount > 0
      ? '+'
      : ''}${money(amount.abs())}';
}

/// 详情沿用H5收支口径：收入无加号，支出恰好一个负号，交易零额归支出。
bool _assetFlowExpenditure(Map<String, dynamic> item) =>
    item['change_type'] != null
    ? num.tryParse(textValue(item['change_type'])) != 0
    : (_financialNumber(item['amount']) ?? 0) <= 0;
String assetFlowDetailAmount(Map<String, dynamic> item) {
  final amount = _financialNumber(
    item[item['change_type'] != null ? 'change_amount' : 'amount'],
  );
  if (amount == null) return '--';
  return _assetFlowExpenditure(item)
      ? '-${amount.abs().toStringAsFixed(2)}'
      : amount.toStringAsFixed(2);
}

Map<String, dynamic> _financeRouteArguments(BuildContext context) {
  final settings = ModalRoute.of(context)?.settings;
  return {
    ...?Uri.tryParse(settings?.name ?? '')?.queryParameters,
    ...asMap(settings?.arguments),
  };
}

class _AssetAccountPage extends StatefulWidget {
  const _AssetAccountPage({
    this.flowOnly = false,
    this.legacy = false,
    this.metricsSessionFactory,
  });
  final bool flowOnly, legacy;
  final Gts2TradeSession Function(AppState)? metricsSessionFactory;
  @override
  State<_AssetAccountPage> createState() => _AssetAccountPageState();
}

typedef _AssetMetrics = ({
  dynamic equity,
  dynamic balance,
  dynamic profit,
  dynamic free,
  dynamic used,
  String level,
  String? notice,
  bool realtime,
});

class _AssetAccountPageState extends State<_AssetAccountPage> with RouteAware {
  Map<String, dynamic> _args = {}, _account = {}, _statistics = {};
  List<Map<String, dynamic>> _flows = [], _orderTypes = [];
  bool _initialized = false,
      _loading = true,
      _more = false,
      _finished = false,
      _switching = false,
      _visible = true;
  String? _error;
  _FinanceOwner? _owner;
  int _requestVersion = 0, _count = 0, _historyMonths = 3, _timezone = 8;
  String _range = 'all', _method = '';
  DateTimeRange? _customRange;
  DateTime? _historyEarliest;
  RouteObserver<PageRoute<dynamic>>? _pageRoutes;
  PageRoute<dynamic>? _pageRoute;
  bool _routeActive = true, _refreshScheduled = false;
  Gts2TradeSession? _metricsSession;
  _FinanceOwner? _metricsOwner;
  String get _kind => assetDetailKind(_args);
  String get _title =>
      widget.flowOnly ? AppScope.of(context).t('flow') : _accountTitle(_kind);

  String _accountTitle(String kind) => AppScope.of(context).t(switch (kind) {
    'wallet' => 'wallet_account_title',
    'simulation' => 'simulation_account',
    'trial' => 'trial_account_title',
    _ => 'real_account_title',
  });
  List<Map<String, dynamic>> get _trading {
    final app = AppScope.of(context);
    final merged = <String, Map<String, dynamic>>{};
    for (final account in [
      ...app.accounts,
      ...asMaps(app.wallet['TransAccount']),
    ]) {
      merged[fundingAccountKey(account)] = {
        ...?merged[fundingAccountKey(account)],
        ...account,
      };
    }
    if (app.account.isNotEmpty &&
        merged.containsKey(fundingAccountKey(app.account))) {
      merged[fundingAccountKey(app.account)] = {
        ...merged[fundingAccountKey(app.account)]!,
        ...app.account,
      };
    }
    return merged.values.toList();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final first = !_initialized;
    if (first) {
      _initialized = true;
      _args = _financeRouteArguments(context);
      if (!widget.legacy && assetDetailKind(_args) == 'trial') {
        _args = {..._args, 'kind': 'real', 'type': 'real'};
      }
    }
    if (!widget.flowOnly) {
      final observer = AppScope.pageRoutesOf(context);
      final route = ModalRoute.of(context);
      final page = route is PageRoute<dynamic> ? route : null;
      if (observer != _pageRoutes || page != _pageRoute) {
        _pageRoutes?.unsubscribe(this);
        _pageRoutes = observer;
        _pageRoute = page;
        _routeActive = observer == null || (page?.isCurrent ?? true);
        if (page != null) observer?.subscribe(this, page);
      }
    }
    final owner = _financeOwner(context);
    if (_metricsOwner != null &&
        (_metricsOwner != owner ||
            !_matchesLoadedMetricsAccount(AppScope.of(context)))) {
      _stopMetrics();
    }
    if (first) _scheduleRefresh();
  }

  void _scheduleRefresh() {
    if (!_routeActive || _refreshScheduled) return;
    _refreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshScheduled = false;
      if (mounted && _routeActive && !_switching) unawaited(_load());
    });
  }

  @override
  void didPushNext() {
    _routeActive = false;
    _requestVersion++;
    _stopMetrics();
  }

  @override
  void didPopNext() {
    _routeActive = true;
    _scheduleRefresh();
  }

  @override
  void dispose() {
    _pageRoutes?.unsubscribe(this);
    _stopMetrics();
    super.dispose();
  }

  bool _isCurrentGts2Account(AppState app) {
    final id = textValue(_account['id']);
    final type = int.tryParse(textValue(_account['type']));
    return !widget.flowOnly &&
        app.loggedIn &&
        app.api.isCustomer &&
        app.platform == 'GTS2' &&
        (_kind == 'real' && (type == 0 || type == 4) ||
            _kind == 'simulation' && type == 1) &&
        id.isNotEmpty &&
        id == textValue(app.session['transaction_account']) &&
        type ==
            int.tryParse(textValue(app.session['transaction_account_type'])) &&
        textValue(_account['platform']).toUpperCase() == 'GTS2';
  }

  bool _matchesLoadedMetricsAccount(AppState app) =>
      textValue(_account['id']) == textValue(app.account['id']) &&
      textValue(_account['type']) == textValue(app.account['type']) &&
      textValue(app.account['platform']).toUpperCase() == 'GTS2';

  bool _isCurrentMt5Account(AppState app) =>
      !widget.flowOnly &&
      _routeActive &&
      !_switching &&
      _owner == _financeOwner(context) &&
      app.loggedIn &&
      app.platform == 'MT5' &&
      !app.api.accountCalibrationPending &&
      (_kind == 'real' || _kind == 'simulation') &&
      textValue(_account['id']).isNotEmpty &&
      textValue(_account['id']) ==
          textValue(app.session['transaction_account']) &&
      textValue(_account['type']) ==
          textValue(app.session['transaction_account_type']) &&
      fundingAccountKey(_account) == fundingAccountKey(app.account);

  void _syncMetrics(AppState app) {
    if (!_routeActive ||
        _switching ||
        !_isCurrentGts2Account(app) ||
        !_matchesLoadedMetricsAccount(app)) {
      _stopMetrics();
      return;
    }
    final owner = _financeOwner(context);
    if (_metricsSession != null && _metricsOwner == owner) return;
    _stopMetrics();
    final session =
        widget.metricsSessionFactory?.call(app) ?? Gts2TradeSession(app);
    _metricsSession = session;
    _metricsOwner = owner;
    session.addListener(_metricsChanged);
    unawaited(session.watchAccountMetrics().catchError((Object _) {}));
  }

  void _metricsChanged() {
    if (mounted) setState(() {});
  }

  void _stopMetrics() {
    final session = _metricsSession;
    _metricsSession = null;
    _metricsOwner = null;
    session?.removeListener(_metricsChanged);
    session?.dispose();
  }

  _AssetMetrics _metricDisplay(AppState app, {Map<String, dynamic>? mt5}) {
    final gts2 = _isCurrentGts2Account(app);
    final liveMt5 = _isCurrentMt5Account(app) ? mt5 : null;
    final realtime = gts2 || liveMt5 != null;
    final session = _metricsOwner == _financeOwner(context)
        ? _metricsSession
        : null;
    final values = gts2 ? session?.metrics ?? const {} : liveMt5 ?? _account;
    final balance = values['balance'];
    final profit = gts2
        ? values['float_profit']
        : values['float_profit'] ?? values['profit'];
    final used = values['margin_used'];
    final free = values['margin_free'];
    final balanceNumber = _financialNumber(balance);
    final profitNumber = _financialNumber(profit);
    final equity =
        values['equity'] ??
        (!gts2 && balanceNumber != null && profitNumber != null
            ? balanceNumber + profitNumber
            : null);
    final usedNumber = _financialNumber(used);
    final equityNumber = _financialNumber(equity);
    final recordedLevel = gts2 ? '' : textValue(values['margin_level']);
    final level = recordedLevel.isNotEmpty
        ? recordedLevel.endsWith('%')
              ? recordedLevel
              : '$recordedLevel%'
        : usedNumber != null && usedNumber > 0 && equityNumber != null
        ? '${(equityNumber / usedNumber * 100).toStringAsFixed(2)}%'
        : '--';
    final notice = gts2
        ? switch (session?.accountMetricsStatus) {
            Gts2AccountMetricsStatus.incomplete => 'gts2_metrics_incomplete',
            Gts2AccountMetricsStatus.unavailable ||
            Gts2AccountMetricsStatus.stale => 'gts2_metrics_unavailable',
            _ => null,
          }
        : null;
    return (
      equity: equity,
      balance: balance,
      profit: profit,
      free: free,
      used: used,
      level: level,
      notice: notice,
      realtime: realtime,
    );
  }

  String _metricAmount(dynamic value, _AssetMetrics metrics) =>
      metrics.realtime && _financialNumber(value) == null ? '--' : money(value);

  Widget _metricNotice(String key) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Semantics(
      liveRegion: true,
      child: Text(
        AppScope.of(context).t(key),
        key: const ValueKey('asset-metrics-status'),
        style: TextStyle(
          fontSize: 12,
          color: configuredColor(context, 'var(--color-text-2)'),
        ),
      ),
    ),
  );

  bool _current(int version, _FinanceOwner? owner) =>
      mounted &&
      _routeActive &&
      version == _requestVersion &&
      owner == _financeOwner(context);
  Map<String, dynamic> _timeQuery() {
    DateTime? start, end;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (_customRange != null) {
      start = _customRange!.start;
      final lastDay = _customRange!.end;
      final nextDay = DateTime(lastDay.year, lastDay.month, lastDay.day + 1);
      end = nextDay.subtract(const Duration(seconds: 1));
    } else if (_range != 'all') {
      start = _range == 'today'
          ? today
          : _range == 'last_7_days'
          ? today.subtract(const Duration(days: 6))
          : DateTime(today.year, today.month - 1, today.day);
      end = now;
    }
    return {
      if (start != null)
        'create_time_start': start.millisecondsSinceEpoch ~/ 1000,
      if (end != null) 'create_time_end': end.millisecondsSinceEpoch ~/ 1000,
    };
  }

  Future<void> _load({bool refreshUser = true, bool more = false}) async {
    if (!mounted || !_routeActive) return;
    if (more && (_more || _finished || _loading)) return;
    final app = AppScope.of(context);
    final owner = _financeOwner(context);
    final version = more ? _requestVersion : ++_requestVersion;
    _owner = owner;
    setState(() {
      _error = null;
      if (more) {
        _more = true;
      } else {
        _loading = true;
        _flows = [];
        _statistics = {};
        _finished = false;
      }
    });
    try {
      if (refreshUser) await app.refreshUser(allowMissingAccount: true);
      _timezone = await SharedPreferences.getInstance()
          .then((p) => p.getInt('s86.timezone') ?? 8)
          .catchError((_) => 8);
      if (!_current(version, owner)) return;
      _owner = owner;
      final selected = resolveAssetDetailAccount(
        args: _args,
        wallets: asMaps(app.wallet['Wallet']),
        tradingAccounts: _trading,
        currentAccount: app.account,
        platform: app.platform,
      );
      if (selected == null) {
        throw const ApiException('指定的账户不存在或平台、类型不匹配，请返回资产页重新选择');
      }
      _account = selected;
      if (!more) _syncMetrics(app);
      final query = {
        ...assetFlowQuery(selected, _kind, offset: more ? _flows.length : 0),
        ..._timeQuery(),
        if (_method.isNotEmpty) _kind == 'wallet' ? 'method' : 'type': _method,
      };
      final results = await Future.wait([
        app.api.get(
          _kind == 'wallet'
              ? '/violet/api/finance/get/wallet_transaction/list'
              : '/violet/api/transaction/accounts/fundflow',
          query: query,
        ),
        if (!more) ...[
          if (!widget.flowOnly)
            app.api
                .get(
                  '/violet/api/transaction/accounts/fundflow/statistics',
                  query: {
                    'account_id': selected['id'],
                    'account_type': _kind == 'wallet' ? 10 : selected['type'],
                    if (_method.isNotEmpty) 'method': _method,
                    if (_customRange == null) 'time_range': _range,
                    if (_customRange != null) ..._timeQuery(),
                  },
                )
                .catchError((_) => <String, dynamic>{}),
          app.api
              .get(
                '/violet/api/finance/order_types',
                query: {'merge_manual_adjustment': 1},
              )
              .catchError((_) => <String, dynamic>{}),
          app.api
              .get('/violet/api/transaction/history/window')
              .catchError((_) => <String, dynamic>{}),
        ],
      ]);
      if (!_current(version, owner)) return;
      if (!more) {
        final orderTypes = widget.flowOnly ? 1 : 2;
        if (!widget.flowOnly) _statistics = asMap(results[1]);
        _orderTypes = asMaps(asMap(results[orderTypes])['order_types']);
        final history = asMap(results[orderTypes + 1]);
        _historyMonths = int.tryParse(textValue(history['months'])) ?? 3;
        final earliest = int.tryParse(textValue(history['earliest_time']));
        final now = DateTime.now();
        _historyEarliest = earliest != null && earliest > 0
            ? DateTime.fromMillisecondsSinceEpoch(earliest * 1000)
            : DateTime(now.year, now.month - _historyMonths, now.day);
      }
      final data = asMap(results[0]);
      final rows = asMaps(
        data[_kind == 'wallet' ? 'wallet_trans' : 'fundflows'],
      );
      setState(() {
        _flows = more ? [..._flows, ...rows] : rows;
        _count = int.tryParse(textValue(data['count'])) ?? _flows.length;
        _finished = rows.length < 10 || _flows.length >= _count;
      });
    } catch (e) {
      if (_current(version, owner)) setState(() => _error = '$e');
    } finally {
      if (mounted && version == _requestVersion) {
        setState(() {
          _loading = false;
          _more = false;
        });
      }
    }
  }

  Future<void> _chooseAccount() async {
    if (_switching || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    final app = AppScope.of(context);
    final owner = _financeOwner(context);
    final accounts = app.accounts
        .where(
          (account) =>
              textValue(account['platform']).toUpperCase() == app.platform &&
              textValue(account['id']).isNotEmpty,
        )
        .toList();
    bool matchesType(Map<String, dynamic> account, String type) =>
        textValue(account['type']) == type;
    bool currentMatches(String type) =>
        textValue(app.account['id']).isNotEmpty &&
        textValue(app.account['platform']).toUpperCase() == app.platform &&
        matchesType(app.account, type);
    final real = !widget.legacy && (currentMatches('0') || currentMatches('4'))
        ? app.account
        : accounts.where((a) => matchesType(a, '0')).firstOrNull ??
              accounts.where((a) => matchesType(a, '4')).firstOrNull;
    final simulation = !widget.legacy && currentMatches('1')
        ? app.account
        : accounts.where((a) => matchesType(a, '1')).firstOrNull;
    if (widget.legacy) {
      final target = _kind == 'real' ? simulation : real;
      if (target != null) await _selectAssetAccount(target, owner);
      return;
    }

    final wallets = asMaps(app.wallet['Wallet']);
    final wallet =
        (_kind == 'wallet'
            ? wallets
                  .where(
                    (item) =>
                        textValue(item['id']) == textValue(_account['id']),
                  )
                  .firstOrNull
            : null) ??
        wallets.firstOrNull;
    final options = [
      if (real != null) ('real', real),
      if (simulation != null) ('simulation', simulation),
      if (wallet != null && textValue(wallet['id']).isNotEmpty)
        ('wallet', wallet),
    ];
    final selected = await showGeneralDialog<Map<String, dynamic>>(
      context: context,
      barrierLabel: app.t('close'),
      barrierDismissible: true,
      barrierColor: configuredColor(context, 'var(--color-popup-overlay)'),
      pageBuilder: (dialog, _, _) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Material(
            key: const ValueKey('asset-account-picker'),
            color: configuredColor(dialog, 'var(--color-bg-card)'),
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(19.23),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppBar(
                  backgroundColor: configuredColor(
                    dialog,
                    'var(--color-bg-card)',
                  ),
                  surfaceTintColor: Colors.transparent,
                  toolbarHeight: 57.69,
                  centerTitle: true,
                  leading: BackButton(onPressed: () => Navigator.pop(dialog)),
                  title: _assetAccountTrigger(
                    dialog,
                    expanded: true,
                    onTap: () => Navigator.pop(dialog),
                  ),
                  actions: [_assetServiceButton(dialog)],
                ),
                if (_financeOwner(dialog) == owner)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      15.38,
                      13.46,
                      15.38,
                      15.38,
                    ),
                    child: Column(
                      spacing: 7.69,
                      children: [
                        for (final (kind, option) in options)
                          _assetAccountOption(dialog, kind, option),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (selected != null && mounted) {
      await _selectAssetAccount(selected, owner);
    }
  }

  Widget _assetAccountOption(
    BuildContext dialog,
    String kind,
    Map<String, dynamic> option,
  ) {
    final active =
        kind == _kind &&
        fundingAccountKey(option) == fundingAccountKey(_account);
    final primary = configuredColor(dialog, 'var(--color-theme)');
    return Semantics(
      selected: active,
      button: true,
      child: InkWell(
        key: ValueKey('asset-account-$kind'),
        borderRadius: BorderRadius.circular(7.69),
        onTap: () => Navigator.pop(dialog, active ? null : option),
        child: Ink(
          width: double.infinity,
          height: 48.08,
          padding: EdgeInsets.symmetric(horizontal: active ? 15.38 : 13.46),
          decoration: BoxDecoration(
            color: configuredColor(
              dialog,
              active ? 'var(--color-bg)' : 'var(--color-bg-card-2)',
            ),
            border: Border.all(color: active ? primary : Colors.transparent),
            borderRadius: BorderRadius.circular(7.69),
          ),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              '${_accountTitle(kind)}(${option['id']})',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: active
                    ? primary
                    : configuredColor(dialog, 'var(--color-text)'),
                fontSize: 13.46,
                letterSpacing: .48,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _assetAccountTrigger(
    BuildContext context, {
    required bool expanded,
    required VoidCallback onTap,
  }) {
    final id = textValue(_account['id']);
    final color = configuredColor(context, 'var(--color-text)');
    return Semantics(
      button: true,
      expanded: expanded,
      child: Material(
        color: configuredColor(context, 'var(--color-bg-card-2)'),
        borderRadius: BorderRadius.circular(95.19),
        child: InkWell(
          key: expanded ? null : const ValueKey('asset-account-trigger'),
          borderRadius: BorderRadius.circular(95.19),
          onTap: onTap,
          child: Container(
            width: 175,
            height: 34.62,
            padding: const EdgeInsets.symmetric(horizontal: 15.38),
            child: Row(
              spacing: 9.62,
              children: [
                Expanded(
                  child: Text(
                    id.isEmpty ? _title : '$_title($id)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: color,
                      fontSize: 13.46,
                      fontWeight: FontWeight.w400,
                      letterSpacing: .48,
                    ),
                  ),
                ),
                Icon(
                  expanded
                      ? Icons.keyboard_arrow_up
                      : Icons.keyboard_arrow_down,
                  color: color,
                  size: 14,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _assetServiceButton(BuildContext context) => IconButton(
    tooltip: AppScope.of(context).t('contact_customer_service'),
    onPressed: () => openLink(context, '/mine/service'),
    icon: S86Image(
      Theme.of(context).brightness == Brightness.dark
          ? 'assets/images/profile/service_dark.svg'
          : 'assets/images/profile/service.svg',
      width: 23.08,
      height: 23.08,
    ),
  );

  Future<void> _selectAssetAccount(
    Map<String, dynamic> option,
    _FinanceOwner owner,
  ) async {
    bool pageActive() => ModalRoute.of(context)?.isCurrent ?? true;
    if (!mounted ||
        !pageActive() ||
        _switching ||
        owner != _financeOwner(context)) {
      return;
    }
    final app = AppScope.of(context), customer = app.api.userId;
    final isWallet = fundingIsWallet(option);
    final key = fundingAccountKey(option);
    final selected = (isWallet ? asMaps(app.wallet['Wallet']) : app.accounts)
        .where((item) => fundingAccountKey(item) == key)
        .firstOrNull;
    if (selected == null) return;
    final kind = isWallet
        ? 'wallet'
        : textValue(selected['type']) == '1'
        ? 'simulation'
        : 'real';
    setState(() => _switching = true);
    _stopMetrics();
    try {
      if (kind != 'wallet' &&
          fundingAccountKey(selected) != fundingAccountKey(app.account)) {
        await app.switchAccount(selected);
      }
      if (!mounted ||
          !pageActive() ||
          !identical(app, AppScope.of(context)) ||
          customer != app.api.userId ||
          !app.loggedIn) {
        return;
      }
      if (kind != 'wallet' &&
          fundingAccountKey(selected) != fundingAccountKey(app.account)) {
        throw const ApiException('账户切换尚未完成，请重新选择');
      }
      _args = {
        'kind': kind,
        'type': kind == 'wallet' ? 'wallet' : 'real',
        'walletId': selected['id'],
        'accountType': kind == 'wallet' ? 10 : selected['type'],
        'platform': selected['platform'],
      };
      _range = 'all';
      _method = '';
      _customRange = null;
      await _load(refreshUser: false);
      if (mounted &&
          kind != 'wallet' &&
          pageActive() &&
          _owner == _financeOwner(context)) {
        showMessage(
          context,
          app.t('switched_account', args: {'account': _title}),
        );
      }
    } catch (e) {
      if (mounted && pageActive() && owner == _financeOwner(context)) {
        showMessage(context, app.t('switching_failed'));
      }
    } finally {
      if (mounted) {
        setState(() => _switching = false);
        if (_owner == _financeOwner(context)) {
          _syncMetrics(AppScope.of(context));
        }
      }
    }
  }

  Future<void> _resetSimulation() async {
    if (_switching || _kind != 'simulation') return;
    final app = AppScope.of(context);
    final owner = _financeOwner(context);
    setState(() => _switching = true);
    try {
      await app.api.post('/violet/api/transaction/accounts/reset', {
        'account_id': _account['id'],
        'account_platform': _account['platform'],
      });
      if (!mounted || owner != _financeOwner(context)) return;
      await _load();
      if (mounted && owner == _financeOwner(context)) {
        showMessage(context, app.t('reset_success'));
      }
    } catch (e) {
      if (mounted && owner == _financeOwner(context)) {
        showMessage(context, '$e');
      }
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  Future<void> _fundingAction(String path) async => openLink(
    context,
    path,
    params: {
      'kind': _kind,
      'type': _kind == 'wallet' ? 'wallet' : 'real',
      'walletId': _account['id'],
      'accountType': _kind == 'wallet' ? 10 : _account['type'],
      'platform': _account['platform'],
    },
  );
  Future<void> _chooseFlowFilter() async {
    final owner = _owner;
    final t = AppScope.of(context).t;
    final appTheme = Theme.of(context);
    final brightness = appTheme.brightness;
    final buttonText = appTheme.textTheme.labelLarge!;
    final classic = widget.legacy;
    final theme = configuredColor(context, 'var(--color-theme)');
    final foreground = configuredColor(context, 'var(--color-text)');
    final secondary = configuredColor(context, 'var(--color-text-2)');
    final muted = configuredColor(context, 'var(--color-text-3)');
    final placeholder = configuredColor(context, 'var(--color-text-4)');
    final border = configuredColor(context, 'var(--color-border)');
    final card = configuredColor(context, 'var(--color-bg-card)');
    final popup = configuredColor(
      context,
      classic ? 'var(--color-popup-bg)' : 'var(--color-bg-card-2)',
    );
    final overlay = configuredColor(context, 'var(--color-popup-overlay)');
    final options = [
      if (classic) ('', t('all')),
      for (final option in _orderTypes)
        if (textValue(option['type']).isNotEmpty)
          (textValue(option['type']), textValue(option['desc'])),
    ];
    var method = _method;
    DateTime? start = _customRange?.start, end = _customRange?.end;
    bool? activeDate;
    final today = DateUtils.dateOnly(DateTime.now());
    final oldest = DateUtils.dateOnly(
      _historyEarliest ??
          DateTime(today.year, today.month - _historyMonths, today.day),
    );
    final earliest = oldest.isAfter(today) ? today : oldest;
    DateTime minimum(bool isStart) => isStart ? earliest : start ?? today;
    DateTime initial(bool isStart) {
      final date = (isStart ? start : end) ?? today;
      final minDate = minimum(isStart);
      if (date.isBefore(minDate)) return minDate;
      return date.isAfter(today) ? today : date;
    }

    Widget dateWheel(
      bool isStart,
      Color surface,
      ValueChanged<DateTime> onChanged,
    ) => SizedBox(
      height: 215,
      child: CupertinoTheme(
        data: CupertinoThemeData(
          brightness: brightness,
          textTheme: CupertinoTextThemeData(
            dateTimePickerTextStyle: TextStyle(
              color: foreground,
              fontSize: classic ? 16 : 18,
              fontFamily: buttonText.fontFamily,
            ),
          ),
        ),
        child: Localizations.override(
          context: context,
          delegates: const [_FlowDateLabelsDelegate()],
          child: CupertinoDatePicker(
            key: ValueKey('flow-date-wheel-$isStart'),
            mode: CupertinoDatePickerMode.date,
            dateOrder: DatePickerDateOrder.ymd,
            minimumYear: minimum(isStart).year,
            maximumYear: today.year,
            minimumDate: minimum(isStart),
            maximumDate: today,
            initialDateTime: initial(isStart),
            backgroundColor: surface,
            itemExtent: 32,
            onDateTimeChanged: onChanged,
          ),
        ),
      ),
    );

    final result =
        await showModalBottomSheet<
          ({bool reset, String method, DateTimeRange? range})
        >(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          showDragHandle: false,
          barrierColor: overlay,
          backgroundColor: popup,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(classic ? 15 : 23),
            ),
          ),
          builder: (sheet) => StatefulBuilder(
            builder: (sheet, update) {
              void setDate(bool isStart, DateTime date) {
                if (isStart) {
                  start = date;
                  if (end != null && end!.isBefore(date)) end = date;
                } else {
                  end = date;
                }
              }

              Future<void> chooseDate(bool isStart) async {
                if (!classic) {
                  update(() {
                    activeDate = isStart;
                    setDate(isStart, initial(isStart));
                  });
                  return;
                }
                var draft = initial(isStart);
                final picked = await showModalBottomSheet<DateTime>(
                  context: sheet,
                  barrierColor: overlay,
                  backgroundColor: popup,
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(15),
                    ),
                  ),
                  builder: (picker) => SafeArea(
                    top: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            TextButton(
                              onPressed: () => Navigator.pop(picker),
                              child: Text(t('cancel')),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(picker, draft),
                              child: Text(t('confirm_other')),
                            ),
                          ],
                        ),
                        dateWheel(isStart, popup, (date) => draft = date),
                      ],
                    ),
                  ),
                );
                if (picked != null && sheet.mounted) {
                  update(() => setDate(isStart, picked));
                }
              }

              Widget dateField(bool isStart) {
                final date = isStart ? start : end;
                final active = activeDate == isStart;
                return Expanded(
                  child: OutlinedButton(
                    key: ValueKey(
                      isStart ? 'flow-start-date' : 'flow-end-date',
                    ),
                    onPressed: () => chooseDate(isStart),
                    style: OutlinedButton.styleFrom(
                      fixedSize: Size.fromHeight(classic ? 42 : 38.46),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      foregroundColor: active
                          ? theme
                          : classic && date == null
                          ? placeholder
                          : foreground,
                      backgroundColor: active ? popup : card,
                      side: active
                          ? BorderSide(color: theme, width: 1.5)
                          : BorderSide.none,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(classic ? 6 : 7.69),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            date == null
                                ? t(isStart ? 'start_date' : 'end_date')
                                : DateFormat('yyyy-MM-dd').format(date),
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: classic ? 14 : 13.46,
                              fontWeight: classic
                                  ? FontWeight.w400
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                        if (classic)
                          Icon(
                            Icons.arrow_drop_down,
                            size: 18,
                            color: foreground,
                          ),
                      ],
                    ),
                  ),
                );
              }

              Widget optionButton((String, String) option) {
                final (value, label) = option;
                final selected = value == method;
                return Semantics(
                  selected: selected,
                  child: TextButton(
                    key: ValueKey('flow-type-$value'),
                    onPressed: () => update(() => method = value),
                    style: TextButton.styleFrom(
                      minimumSize: Size(classic ? 82 : 0, classic ? 32 : 38.46),
                      padding: EdgeInsets.symmetric(
                        horizontal: classic ? 14 : 4,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: selected
                          ? theme
                          : classic
                          ? muted
                          : secondary,
                      backgroundColor: !classic && selected
                          ? theme.withValues(alpha: .12)
                          : card,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(
                          classic ? 100 : 7.69,
                        ),
                      ),
                      textStyle: buttonText.copyWith(
                        fontSize: classic ? 14 : 13.46,
                        fontWeight: !classic && selected
                            ? FontWeight.w500
                            : FontWeight.w400,
                      ),
                    ),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                );
              }

              Widget typeOptions() {
                if (classic) {
                  return Wrap(
                    spacing: 10,
                    runSpacing: 12,
                    children: options.map(optionButton).toList(),
                  );
                }
                return Column(
                  spacing: 15.38,
                  children: [
                    for (var offset = 0; offset < options.length; offset += 4)
                      Row(
                        spacing: 7.69,
                        children: [
                          for (var column = 0; column < 4; column++)
                            Expanded(
                              child: offset + column < options.length
                                  ? optionButton(options[offset + column])
                                  : const SizedBox.shrink(),
                            ),
                        ],
                      ),
                  ],
                );
              }

              final height = MediaQuery.sizeOf(sheet).height;
              final side = classic ? 16.0 : 19.23;
              return SafeArea(
                top: false,
                child: SizedBox(
                  key: const ValueKey('asset-flow-filter-sheet'),
                  height: math.min(classic ? 560 : 665.38, height - 32),
                  child: Column(
                    children: [
                      if (!classic)
                        Container(
                          margin: const EdgeInsets.only(top: 7.69, bottom: 8),
                          width: 38.46,
                          height: 3.85,
                          decoration: BoxDecoration(
                            color: const Color(0xff98a0aa),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      SizedBox(
                        height: classic ? 52 : 57,
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: side),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  t('filtering'),
                                  textAlign: classic
                                      ? TextAlign.center
                                      : TextAlign.start,
                                  style: TextStyle(
                                    color: foreground,
                                    fontSize: classic ? 16 : 19.23,
                                    fontWeight: classic
                                        ? FontWeight.w500
                                        : FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (!classic)
                                IconButton(
                                  tooltip: t('close'),
                                  onPressed: () => Navigator.pop(sheet),
                                  icon: Icon(
                                    Icons.close,
                                    size: 23,
                                    color: secondary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, constraints) =>
                              SingleChildScrollView(
                                padding: EdgeInsets.fromLTRB(side, 12, side, 0),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            t(
                                              classic
                                                  ? 'type'
                                                  : 'filter_options',
                                            ),
                                            style: TextStyle(
                                              color: classic
                                                  ? secondary
                                                  : foreground,
                                              fontSize: classic ? 14 : 15.38,
                                            ),
                                          ),
                                        ),
                                        if (!classic)
                                          TextButton.icon(
                                            onPressed: () =>
                                                update(() => method = ''),
                                            style: TextButton.styleFrom(
                                              minimumSize: const Size(0, 23.08),
                                              padding: EdgeInsets.zero,
                                              tapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                              foregroundColor: secondary,
                                              textStyle: buttonText.copyWith(
                                                fontSize: 12.5,
                                              ),
                                            ),
                                            icon: Icon(
                                              method.isEmpty
                                                  ? Icons.check_circle
                                                  : Icons.circle_outlined,
                                              size: 15.38,
                                              color: method.isEmpty
                                                  ? theme
                                                  : border,
                                            ),
                                            label: Text(t('select_all')),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 16),
                                    SizedBox(
                                      height: classic
                                          ? math.max(
                                              80,
                                              constraints.maxHeight - 154,
                                            )
                                          : 146.15,
                                      child: SingleChildScrollView(
                                        child: typeOptions(),
                                      ),
                                    ),
                                    SizedBox(height: classic ? 28 : 44),
                                    if (classic) ...[
                                      Text(
                                        t('custom_date'),
                                        style: TextStyle(
                                          color: muted,
                                          fontSize: 14,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                    ],
                                    Row(
                                      children: [
                                        dateField(true),
                                        SizedBox(
                                          width: classic ? 18 : 28.85,
                                          child: classic
                                              ? Text(
                                                  '-',
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(
                                                    color: placeholder,
                                                  ),
                                                )
                                              : null,
                                        ),
                                        dateField(false),
                                      ],
                                    ),
                                    if (activeDate case final target?) ...[
                                      const SizedBox(height: 7.69),
                                      dateWheel(
                                        target,
                                        popup,
                                        (date) =>
                                            update(() => setDate(target, date)),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                        ),
                      ),
                      Container(
                        height: classic ? 90 : 85.58,
                        padding: EdgeInsets.fromLTRB(
                          16,
                          classic ? 12 : 15,
                          16,
                          0,
                        ),
                        decoration: BoxDecoration(
                          color: popup,
                          border: classic
                              ? null
                              : Border(
                                  top: BorderSide(color: border, width: .5),
                                ),
                          boxShadow: classic
                              ? const [
                                  BoxShadow(
                                    color: Color(0x10000000),
                                    blurRadius: 20,
                                  ),
                                ]
                              : null,
                        ),
                        child: Row(
                          spacing: 20,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final reset in [true, false])
                              Expanded(
                                child: FilledButton(
                                  style: FilledButton.styleFrom(
                                    fixedSize: Size.fromHeight(
                                      classic ? 48 : 46.15,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                    ),
                                    backgroundColor: reset ? card : theme,
                                    foregroundColor: reset
                                        ? classic
                                              ? foreground
                                              : secondary
                                        : Colors.white,
                                    textStyle: buttonText.copyWith(
                                      fontSize: classic ? 16 : 13.46,
                                      fontWeight: FontWeight.w400,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  onPressed: () => Navigator.pop(sheet, (
                                    reset: reset,
                                    method: method,
                                    range: start == null
                                        ? null
                                        : DateTimeRange(
                                            start: start!,
                                            end: end ?? today,
                                          ),
                                  )),
                                  child: Text(
                                    t(
                                      reset
                                          ? 'reset'
                                          : classic
                                          ? 'confirm_other'
                                          : 'position_manager.pm_confirm_set',
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
    if (result == null || !mounted || owner != _financeOwner(context)) {
      return;
    }
    if (result.reset) {
      _method = '';
      _range = 'all';
      _customRange = null;
    } else {
      _method = result.method;
      if (result.range != null) {
        _customRange = result.range;
        _range = '';
      }
    }
    await _load(refreshUser: false);
  }

  Future<void> _showNetChangeInfo() => showModalBottomSheet<void>(
    context: context,
    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              AppScope.of(context).t('net_change_tip_title'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 16),
            for (final key in ['net_change_tip_1', 'net_change_tip_2'])
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  AppScope.of(context).t(key),
                  style: const TextStyle(fontSize: 14, height: 1.6),
                ),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(sheet),
              child: Text(AppScope.of(context).t('i_know')),
            ),
          ],
        ),
      ),
    ),
  );

  String get _assetProfitKey => AppScope.of(context).locale == 'en-US'
      ? 'position_manager.pm_floating_pnl_short'
      : 'floating_profit_loss';

  String get _assetMarginLevelKey => AppScope.of(context).locale == 'en-US'
      ? 'position_manager.pm_margin_level_short'
      : 'margin_level';

  List<({String label, String icon, VoidCallback onTap})> get _assetActions {
    void trade() => openLink(context, widget.legacy ? '/market' : '/market2');
    return switch (_kind) {
      'trial' => [],
      'simulation' => [
        (label: 'simulation_trade', icon: 'trade', onTap: trade),
        (label: 'reset_funds', icon: 'reset', onTap: _resetSimulation),
      ],
      _ => [
        (
          label: 'deposit',
          icon: 'deposit',
          onTap: () => _fundingAction('/mine/wallet/diposit'),
        ),
        (
          label: 'withdrawal',
          icon: 'withdraw',
          onTap: () => _fundingAction('/mine/wallet/withdraw'),
        ),
        (
          label: 'transfer',
          icon: 'transfer',
          onTap: () => _fundingAction('/mine/wallet/transfer'),
        ),
        if (_kind == 'real') (label: 'trade_now', icon: 'trade', onTap: trade),
      ],
    };
  }

  Widget _legacySummary(_AssetMetrics display) {
    final t = AppScope.of(context).t;
    final profit = display.profit;
    final actions = _assetActions;
    final metrics = _kind == 'wallet'
        ? [('balance', _metricAmount(display.balance, display))]
        : [
            (
              'position_manager.account_net_value',
              _metricAmount(display.equity, display),
            ),
            ('balance', _metricAmount(display.balance, display)),
            (
              _assetProfitKey,
              (_financialNumber(profit) ?? 0) > 0
                  ? '+${_metricAmount(profit, display)}'
                  : _metricAmount(profit, display),
            ),
            ('free_margin', _metricAmount(display.free, display)),
            ('used_margin', _metricAmount(display.used, display)),
            (_assetMarginLevelKey, display.level),
          ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const ValueKey('wallet-legacy-hero'),
          height: 66,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: _kind == 'simulation' || _kind == 'trial'
                ? const Color(0xfff1851b)
                : _kind == 'wallet'
                ? const Color(0xff475569)
                : Theme.of(context).colorScheme.primary,
            borderRadius: BorderRadius.circular(_kind == 'simulation' ? 16 : 8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                _title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${t('account')} ${_account['id']}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (display.notice case final notice?) _metricNotice(notice),
        Container(
          key: const ValueKey('asset-metrics-card'),
          padding: const EdgeInsets.fromLTRB(16, 15, 16, 14),
          decoration: BoxDecoration(
            color: configuredColor(context, 'var(--color-bg-card-2)'),
            border: Border.all(color: Theme.of(context).dividerColor),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Stack(
            children: [
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: metrics.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: _kind == 'wallet' ? 1 : 3,
                  mainAxisExtent: 46,
                  crossAxisSpacing: 28,
                  mainAxisSpacing: 16,
                ),
                itemBuilder: (_, i) =>
                    _metric(metrics[i].$1, metrics[i].$2, size: 15),
              ),
              Positioned(
                top: -3,
                right: -3,
                child: InkWell(
                  onTap: () => setState(() => _visible = !_visible),
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Icon(
                      _visible
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 16,
                      color: Theme.of(context).disabledColor,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (actions.isNotEmpty) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              for (var i = 0; i < actions.length; i++)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      right: i == actions.length - 1 ? 0 : 7,
                    ),
                    child: SizedBox(
                      height: 34,
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          backgroundColor: i == 0
                              ? Theme.of(context).colorScheme.primary
                              : configuredColor(
                                  context,
                                  'var(--color-bg-card-2)',
                                ),
                          foregroundColor: i == 0
                              ? Colors.white
                              : Theme.of(context).colorScheme.primary,
                          side: BorderSide(
                            width: .5,
                            color: i == 0
                                ? Theme.of(context).colorScheme.primary
                                : Theme.of(context).dividerColor,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        onPressed: actions[i].onTap,
                        child: Text(
                          t(actions[i].label),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 24),
        Text(
          t('flow'),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ],
    );
  }

  Future<void> _showMarginRiskInfo(BuildContext metricContext) async {
    final app = AppScope.of(context), owner = _owner;
    Map<String, dynamic> group;
    try {
      group = asMap(
        await app.api.get('/violet/api/transaction/transaction_group/detail'),
      );
    } catch (e) {
      if (mounted && owner == _financeOwner(context)) {
        showMessage(context, '$e');
      }
      return;
    }
    if (!mounted ||
        !metricContext.mounted ||
        owner != _financeOwner(context) ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    final ratio = textValue(
      asMaps(group['margin_ratio_list']).firstOrNull?['margin_stop_out_ratio'],
      '50',
    );
    final account = app.account;
    final display = _metricDisplay(
      app,
      mt5: Mt5AccountMetricsScope.of(metricContext),
    );
    final used = _financialNumber(
      display.realtime ? display.used : account['margin_used'],
    );
    final level = display.realtime
        ? _financialNumber(display.level.replaceAll('%', ''))
        : _financialNumber(
                textValue(account['margin_level']).replaceAll('%', ''),
              ) ??
              (used != null &&
                      used > 0 &&
                      _financialNumber(account['equity']) != null
                  ? _financialNumber(account['equity'])! / used * 100
                  : null);
    final index = used == 0 || level != null && level >= 150
        ? 0
        : level == null
        ? -1
        : level >= 100
        ? 1
        : level >= 50
        ? 2
        : 3;
    final names = ['safe', 'warning', 'dangerous', 'close'];
    final colors = [
      const Color(0xff009e4a),
      const Color(0xfff2793e),
      const Color(0xffea394c),
      const Color(0xffd91a17),
    ];
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: configuredColor(context, 'var(--color-bg-2)'),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheet) {
        final t = AppScope.of(sheet).t;
        if (_financeOwner(sheet) != owner) {
          return const SafeArea(child: EmptyView(message: '登录身份已变化，请返回重新查看'));
        }
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheet).height * .85,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const SizedBox(width: 40),
                      Expanded(
                        child: Text(
                          t('margin_description'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(sheet),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ],
                  ),
                  Text(
                    t('margin_level_tips'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 22),
                  if (index >= 0)
                    Center(
                      child: Stack(
                        alignment: Alignment.bottomCenter,
                        children: [
                          S86Image(
                            'assets/images/common/margin_risk_img_${index + 1}.png',
                            width: 275,
                            height: 137,
                          ),
                          Positioned(
                            bottom: 20,
                            child: Column(
                              children: [
                                Text(
                                  t('margin_level_${names[index]}'),
                                  style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                    color: colors[index],
                                  ),
                                ),
                                Text(
                                  t('margin_level_current_status'),
                                  style: const TextStyle(fontSize: 10),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 10),
                  if (index >= 0)
                    Text(
                      t('margin_level_status_${names[index]}_desc'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  TextButton(
                    key: const ValueKey('margin-risk-details'),
                    onPressed: () => showModalBottomSheet<void>(
                      context: sheet,
                      isScrollControlled: true,
                      backgroundColor: configuredColor(
                        context,
                        'var(--color-bg-2)',
                      ),
                      builder: (detail) => SafeArea(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                t('margin_level_detail_title'),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 20),
                              for (var i = 0; i < names.length; i++)
                                Container(
                                  margin: const EdgeInsets.only(bottom: 12),
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color:
                                        Theme.of(context).brightness ==
                                            Brightness.dark
                                        ? Colors.black
                                        : Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${t('margin_level_${names[i]}')}（${['≥ 150%', '100% – 150%', '50% – 100%', '< 50%'][i]}）',
                                        style: TextStyle(
                                          color: colors[i],
                                          fontSize: 14,
                                        ),
                                      ),
                                      const SizedBox(height: 7),
                                      Text(
                                        t(
                                          'margin_level_detail_${names[i]}_desc',
                                        ),
                                        style: const TextStyle(
                                          fontSize: 12,
                                          height: 1.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              TextButton(
                                onPressed: () => Navigator.pop(detail),
                                child: Text(t('close')),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    child: Text(t('margin_level_status_detail')),
                  ),
                  for (final item in ['first', 'second', 'third'])
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Theme.of(context).brightness == Brightness.dark
                            ? Colors.black
                            : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t('margin_level_question_$item'),
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            t(
                              'margin_level_answer_$item',
                              args: {'ratio': ratio},
                            ),
                            style: const TextStyle(fontSize: 12, height: 1.5),
                          ),
                        ],
                      ),
                    ),
                  FilledButton(
                    onPressed: () => Navigator.pop(sheet),
                    child: Text(t('margin_level_i_understand')),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _metric(
    String labelKey,
    dynamic value, {
    double size = 14,
    Color? color,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              AppScope.of(context).t(labelKey),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (labelKey == _assetMarginLevelKey)
            Builder(
              builder: (metricContext) => InkWell(
                key: const ValueKey('asset-margin-risk-info'),
                onTap: () => _showMarginRiskInfo(metricContext),
                child: Padding(
                  padding: const EdgeInsets.only(left: 3),
                  child: Icon(
                    Icons.info_outline,
                    size: 12,
                    color: Theme.of(context).disabledColor,
                  ),
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 5),
      Text(
        _visible ? textValue(value, '--') : '****',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: size,
          fontWeight: FontWeight.w600,
          color: _visible ? color : null,
        ),
      ),
    ],
  );

  Widget _flowDateTabs() {
    final t = AppScope.of(context).t;
    final pill = widget.flowOnly;
    final activeColor = configuredColor(
      context,
      widget.legacy ? 'var(--color-theme)' : 'var(--color-text)',
    );
    final inactiveColor = configuredColor(context, 'var(--color-text-3)');
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        spacing: pill ? 5 : 6,
        children: [
          for (final (range, label) in [
            ('all', 'all'),
            (
              'today',
              pill ? 'program_today' : 'position_manager.pm_filter_today',
            ),
            ('last_7_days', pill ? 'seven_days' : 'last_7_days'),
            ('last_1_month', 'past_month'),
          ])
            InkWell(
              onTap: () {
                if (_range == range && _customRange == null) return;
                _range = range;
                _customRange = null;
                _load(refreshUser: false);
              },
              borderRadius: pill ? BorderRadius.circular(14) : null,
              child: Container(
                constraints: BoxConstraints(minWidth: pill ? 62 : 48),
                padding: EdgeInsets.symmetric(horizontal: pill ? 6 : 0),
                decoration: pill
                    ? BoxDecoration(
                        color: configuredColor(
                          context,
                          'var(--color-bg-card-2)',
                        ),
                        borderRadius: BorderRadius.circular(14),
                      )
                    : null,
                child: Column(
                  children: [
                    SizedBox(
                      height: pill ? 26 : 20,
                      child: Center(
                        child: Text(
                          t(label),
                          style: TextStyle(
                            fontSize: pill || !widget.legacy ? 13 : 14,
                            fontWeight: _range == range
                                ? FontWeight.w500
                                : FontWeight.w400,
                            color: _range == range
                                ? activeColor
                                : inactiveColor,
                          ),
                        ),
                      ),
                    ),
                    if (!pill) ...[
                      SizedBox(height: widget.legacy ? 2 : 6),
                      Container(
                        width: widget.legacy ? 12 : 14,
                        height: 2,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(2),
                          color: _range == range
                              ? activeColor
                              : Colors.transparent,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Color _flowAmountColor(num value) => configuredColor(
    context,
    value > 0
        ? 'var(--color-up)'
        : value < 0
        ? 'var(--color-down)'
        : 'var(--color-text)',
  );

  Widget _flowSummary() {
    final t = AppScope.of(context).t;
    num finiteAmount(dynamic value) {
      final amount = _financialNumber(value);
      return amount != null && amount.isFinite ? amount : 0;
    }

    var inflow = finiteAmount(_statistics['inflow']).abs();
    var outflow = finiteAmount(_statistics['outflow']).abs();
    if (_statistics.isEmpty) {
      for (final row in _flows) {
        final amount = finiteAmount(assetFlowSignedAmount(row));
        if (amount > 0) inflow += amount;
        if (amount < 0) outflow -= amount;
      }
    }
    final net = _statistics.isEmpty
        ? inflow - outflow
        : finiteAmount(_statistics['net_change']);
    final count = int.tryParse(textValue(_statistics['count'])) ?? 0;
    final secondary = configuredColor(context, 'var(--color-text-3)');
    final classic = widget.legacy;
    final columns = [
      ('net_change', net, 28),
      ('flow_count', count > 0 ? count : math.max(_count, _flows.length), 19),
      ('fund_inflow', inflow, classic && inflow >= 100000 ? 31 : 25),
      ('fund_outflow', -outflow, classic && outflow >= 100000 ? 31 : 22),
    ];
    return Container(
      key: const ValueKey('asset-flow-summary'),
      margin: const EdgeInsets.symmetric(vertical: 12),
      constraints: BoxConstraints(minHeight: classic ? 78 : 61.54),
      padding: classic
          ? const EdgeInsets.fromLTRB(12, 13, 12, 12)
          : const EdgeInsets.all(11.54),
      decoration: BoxDecoration(
        color: configuredColor(
          context,
          classic ? 'var(--color-bg-card-2)' : 'var(--color-bg-card)',
        ),
        border: classic
            ? Border.all(
                color: configuredColor(context, 'var(--color-border)'),
                width: .5,
              )
            : null,
        borderRadius: BorderRadius.circular(classic ? 12 : 7.69),
      ),
      child: Row(
        spacing: classic ? 4 : 7.69,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (key, value, flex) in columns)
            Expanded(
              flex: flex,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: classic ? 7 : 6.73,
                children: [
                  Row(
                    spacing: 4,
                    children: [
                      Flexible(
                        child: Text(
                          t(key),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: classic ? 12 : 11.54,
                            color: secondary,
                          ),
                        ),
                      ),
                      if (key == 'net_change')
                        InkWell(
                          key: const ValueKey('asset-net-change-info'),
                          onTap: _showNetChangeInfo,
                          child: Icon(
                            Icons.info_outline,
                            size: 12,
                            color: secondary,
                          ),
                        ),
                    ],
                  ),
                  Text(
                    key == 'flow_count'
                        ? '$value'
                        : '${value > 0
                              ? '+'
                              : value < 0
                              ? '-'
                              : ''}${money(value.abs())}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _flowAmountColor(key == 'flow_count' ? 0 : value),
                      fontSize: key == 'net_change'
                          ? classic
                                ? 16
                                : 15.38
                          : classic
                          ? 14
                          : 13.46,
                      fontWeight: key == 'net_change'
                          ? FontWeight.w500
                          : FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _flowEmpty() {
    final t = AppScope.of(context).t;
    final classic = widget.legacy;
    final standalone = widget.flowOnly;
    return Container(
      margin: EdgeInsets.only(top: standalone ? 11 : 0),
      constraints: BoxConstraints(minHeight: classic ? 138 : 132.69),
      decoration: BoxDecoration(
        color: configuredColor(
          context,
          standalone ? 'var(--color-bg)' : 'var(--color-bg-card-2)',
        ),
        border: standalone
            ? null
            : Border.all(
                color: configuredColor(context, 'var(--color-border)'),
                width: .5,
              ),
        borderRadius: BorderRadius.circular(12),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: 12,
        vertical: standalone ? 32 : 16,
      ),
      child: Column(
        spacing: 6,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const S86Image(
            'assets/images/profile/no_record_2.svg',
            width: 78,
            height: 78,
          ),
          if (standalone) const SizedBox(height: 18),
          Text(
            t('no_record'),
            style: TextStyle(
              fontSize: 12,
              color: configuredColor(context, 'var(--color-text-2)'),
            ),
          ),
          Text(
            t('history_window_hint', args: {'months': _historyMonths}),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: configuredColor(context, 'var(--color-text-3)'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _flowRangeLabel(DateTimeRange range) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Text(
      '${DateFormat('yyyy-MM-dd').format(range.start)} — ${DateFormat('yyyy-MM-dd').format(range.end)}',
      style: Theme.of(context).textTheme.bodySmall,
    ),
  );

  Widget _pinnedFlowHeader() {
    final classic = widget.legacy;
    final range = _customRange;
    return ColoredBox(
      key: const ValueKey('asset-flow-pinned-header'),
      color: configuredColor(context, 'var(--color-bg-card-2)'),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, classic ? 8 : 15.38, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!classic) ...[
              Text(
                AppScope.of(context).t('flow'),
                style: const TextStyle(
                  fontSize: 15.38,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                Expanded(child: _flowDateTabs()),
                IconButton(
                  tooltip: '资金流水筛选',
                  onPressed: _chooseFlowFilter,
                  icon: Icon(
                    Icons.tune,
                    size: 22,
                    color: _method.isNotEmpty || range != null
                        ? Theme.of(context).colorScheme.primary
                        : null,
                  ),
                ),
              ],
            ),
            const Divider(height: 1),
            if (range != null) _flowRangeLabel(range),
            _flowSummary(),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Mt5AccountMetricsScope(
    enabled: _isCurrentMt5Account(AppScope.of(context)),
    child: Builder(builder: _buildContent),
  );

  Widget _buildContent(BuildContext context) {
    final app = AppScope.of(context), t = app.t;
    if (_owner != null && _owner != _financeOwner(context)) {
      return PageFrame(
        title: _title,
        child: ErrorView(message: '账户身份已变化，请重新载入', onRetry: _load),
      );
    }
    if (_loading || _switching) {
      return PageFrame(title: _title, child: const LoadingView());
    }

    if (_error != null && _flows.isEmpty) {
      return PageFrame(
        title: _title,
        child: ErrorView(message: _error!, onRetry: _load),
      );
    }
    final display = _metricDisplay(
      app,
      mt5: Mt5AccountMetricsScope.of(context),
    );
    final profit = display.profit;
    return Scaffold(
      backgroundColor: widget.flowOnly
          ? configuredColor(context, 'var(--color-bg-2)')
          : null,
      appBar: AppBar(
        backgroundColor: widget.flowOnly
            ? configuredColor(context, 'var(--color-bg-2)')
            : widget.legacy
            ? null
            : configuredColor(context, 'var(--color-bg)'),
        toolbarHeight: widget.legacy ? null : 57.69,
        bottom: widget.flowOnly
            ? PreferredSize(
                preferredSize: const Size.fromHeight(53),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(15, 17, 15, 10),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _flowDateTabs(),
                  ),
                ),
              )
            : null,
        title: widget.flowOnly || widget.legacy
            ? Text(_title)
            : _assetAccountTrigger(
                context,
                expanded: false,
                onTap: _chooseAccount,
              ),
        actions: [
          if (widget.legacy &&
              !widget.flowOnly &&
              ['real', 'simulation'].contains(_kind))
            TextButton(
              onPressed: _chooseAccount,
              child: Text(
                app.t('switch_account_full'),
                style: TextStyle(
                  fontSize: 14,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
            )
          else if (widget.flowOnly)
            IconButton(
              tooltip: '资金流水筛选',
              onPressed: _chooseFlowFilter,
              icon: S86Image(
                Theme.of(context).brightness == Brightness.dark
                    ? 'assets/images/profile/filter_dark.svg'
                    : 'assets/images/profile/filter.svg',
                width: 24,
                height: 24,
              ),
            )
          else if (!widget.legacy)
            _assetServiceButton(context),
        ],
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: _load,
          child: NotificationListener<ScrollNotification>(
            onNotification: (notice) {
              if (notice.depth == 0 &&
                  notice.metrics.axis == Axis.vertical &&
                  notice.metrics.extentAfter < 180 &&
                  !_finished &&
                  !_loading) {
                _load(refreshUser: false, more: true);
              }
              return false;
            },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                if (!widget.flowOnly)
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverList.list(
                      children: [
                        if (widget.legacy) _legacySummary(display),
                        if (!widget.legacy) ...[
                          const SizedBox(height: 12),
                          if (display.notice case final notice?)
                            _metricNotice(notice),
                          Container(
                            key: const ValueKey('asset-metrics-card'),
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Theme.of(
                                context,
                              ).colorScheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  t(
                                                    _kind == 'wallet'
                                                        ? 'balance'
                                                        : 'position_manager.account_net_value',
                                                  ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: Theme.of(
                                                    context,
                                                  ).textTheme.bodySmall,
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                              InkWell(
                                                onTap: () => setState(
                                                  () => _visible = !_visible,
                                                ),
                                                child: Padding(
                                                  padding: const EdgeInsets.all(
                                                    4,
                                                  ),
                                                  child: Icon(
                                                    _visible
                                                        ? Icons
                                                              .visibility_outlined
                                                        : Icons
                                                              .visibility_off_outlined,
                                                    size: 16,
                                                    semanticLabel: t(
                                                      'position_manager.toggle_amount_visibility',
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          Text(
                                            _visible
                                                ? _metricAmount(
                                                    _kind == 'wallet'
                                                        ? display.balance
                                                        : display.equity,
                                                    display,
                                                  )
                                                : '****',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 18,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          if (_kind != 'wallet') ...[
                                            const SizedBox(height: 8.65),
                                            Text.rich(
                                              TextSpan(
                                                text: '${t('balance')} ',
                                                children: [
                                                  TextSpan(
                                                    text: _visible
                                                        ? _metricAmount(
                                                            display.balance,
                                                            display,
                                                          )
                                                        : '****',
                                                    style: TextStyle(
                                                      fontSize: 13.46,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: configuredColor(
                                                        context,
                                                        'var(--color-text-2)',
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11.54,
                                                color: configuredColor(
                                                  context,
                                                  'var(--color-text-3)',
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    if (_kind != 'wallet') ...[
                                      const SizedBox(width: 12),
                                      Flexible(
                                        child: _metric(
                                          _assetProfitKey,
                                          (_financialNumber(profit) ?? 0) > 0
                                              ? '+${_metricAmount(profit, display)}'
                                              : _metricAmount(profit, display),
                                          size: 18,
                                          color:
                                              (_financialNumber(profit) ?? 0) ==
                                                  0
                                              ? null
                                              : ((_financialNumber(profit)! >
                                                            0) ==
                                                        app.greenUp
                                                    ? const Color(0xff009e4a)
                                                    : const Color(0xffea394c)),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                if (_kind != 'wallet') ...[
                                  const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 12),
                                    child: Divider(height: 1),
                                  ),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: _metric(
                                          'free_margin',
                                          _metricAmount(display.free, display),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: _metric(
                                          'used_margin',
                                          _metricAmount(display.used, display),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: _metric(
                                          _assetMarginLevelKey,
                                          display.level,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 24),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final action in _assetActions)
                                Expanded(
                                  child: InkWell(
                                    onTap: action.onTap,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 10,
                                      ),
                                      child: Column(
                                        children: [
                                          Container(
                                            width: 40,
                                            height: 40,
                                            padding: const EdgeInsets.all(9),
                                            decoration: BoxDecoration(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .primary
                                                  .withValues(alpha: .1),
                                              shape: BoxShape.circle,
                                            ),
                                            child: S86Image(
                                              'assets/images/profile/wallet-info2-${action.icon}.svg',
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            t(action.label),
                                            textAlign: TextAlign.center,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 13),
                        ],
                      ],
                    ),
                  ),
                if (!widget.flowOnly)
                  PinnedHeaderSliver(child: _pinnedFlowHeader()),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverList.list(
                    children: [
                      if (widget.flowOnly && _customRange != null)
                        _flowRangeLabel(_customRange!),
                      if (_flows.isEmpty) _flowEmpty(),
                      if (widget.flowOnly && _flows.isNotEmpty)
                        Material(
                          key: const ValueKey('wallet-flow-default-group'),
                          color: configuredColor(context, 'var(--color-bg)'),
                          borderRadius: BorderRadius.circular(12),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: [
                              for (final item in _flows) _flowRow(item),
                            ],
                          ),
                        )
                      else
                        for (final item in _flows) _flowRow(item),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            _error!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      if (_more || (_finished && _flows.isNotEmpty))
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 20),
                          child: Center(
                            child: _more
                                ? const CircularProgressIndicator(
                                    strokeWidth: 2,
                                  )
                                : Text(
                                    '${t('no_more')}${t('history_window_separator')}${t('history_window_hint', args: {'months': _historyMonths})}',
                                    textAlign: TextAlign.center,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _flowRow(Map<String, dynamic> item) {
    final type = item['chang_method'] ?? item['fund_flow_type'];
    final description = textValue(
      item['desc'],
      textValue(
        _orderTypes
            .where((o) => textValue(o['type']) == textValue(type))
            .firstOrNull?['desc'],
        '--',
      ),
    );
    final signed = assetFlowSignedAmount(item);
    final time = _time(
      item['order_time'] ?? item['transaction_time'],
      offsetHours: _timezone,
    );
    final afterBalance = money(item['after_balance'] ?? item['balance_after']);
    final amountColor = _flowAmountColor(_financialNumber(signed) ?? 0);
    void openDetail() => Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => _AssetFlowDetailPage(
          record: {...item, 'methodName': description, 'orderTime': time},
          owner: _owner,
          bordered: widget.legacy || widget.flowOnly,
        ),
      ),
    );

    if (widget.flowOnly) {
      final secondary = configuredColor(context, 'var(--color-text-2)');
      return InkWell(
        onTap: openDetail,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 11, 15, 5),
          child: Container(
            padding: const EdgeInsets.only(bottom: 6),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: configuredColor(context, 'var(--color-border)'),
                  width: .5,
                ),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(description, style: const TextStyle(fontSize: 14)),
                      Text(
                        time,
                        style: TextStyle(fontSize: 12, color: secondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        signed,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: amountColor,
                        ),
                      ),
                      Text(
                        '${AppScope.of(context).t('balance')}：$afterBalance',
                        textAlign: TextAlign.end,
                        style: TextStyle(fontSize: 12, color: secondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 7),
                const Icon(Icons.chevron_right, size: 18),
              ],
            ),
          ),
        ),
      );
    }
    final classic = widget.legacy;
    final subtitle =
        [
          if (!classic) time,
          textValue(item['remark']),
          textValue(item['flow_recode']),
          if (classic) time,
        ].where((value) => value.isNotEmpty).firstOrNull ??
        '--';
    final secondary = configuredColor(context, 'var(--color-text-3)');
    final t = AppScope.of(context).t;
    Widget line(String text, TextStyle style) =>
        Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    final caption = TextStyle(fontSize: classic ? 12 : 11.54, color: secondary);
    final body = TextStyle(fontSize: classic ? 14 : 13.46);
    final radius = BorderRadius.circular(classic ? 8 : 7.69);
    return Padding(
      padding: EdgeInsets.only(bottom: classic ? 12 : 11.54),
      child: Material(
        color: configuredColor(context, 'var(--color-bg-card-2)'),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: configuredColor(context, 'var(--color-border)'),
            width: .5,
          ),
        ),
        child: InkWell(
          onTap: openDetail,
          borderRadius: radius,
          child: Container(
            constraints: BoxConstraints(minHeight: classic ? 58 : 55.77),
            padding: classic
                ? const EdgeInsets.fromLTRB(12, 9, 16, 9)
                : const EdgeInsets.fromLTRB(10.58, 6.73, 14.42, 6.73),
            child: Row(
              spacing: classic ? 8 : 7.69,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 1,
                    children: [
                      line(description, body),
                      line(subtitle, caption),
                    ],
                  ),
                ),
                SizedBox(
                  width: classic ? 104 : 90.38,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    spacing: 1,
                    children: [
                      line(
                        signed,
                        body.copyWith(
                          color: amountColor,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      line(
                        t(
                          'balance_with_amount',
                          args: {'amount': afterBalance},
                        ),
                        caption,
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, size: 16, color: secondary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AssetFlowDetailPage extends StatefulWidget {
  const _AssetFlowDetailPage({this.record, this.owner, this.bordered = false});
  final bool bordered;
  final Map<String, dynamic>? record;
  final _FinanceOwner? owner;
  @override
  State<_AssetFlowDetailPage> createState() => _AssetFlowDetailPageState();
}

class _AssetFlowDetailPageState extends State<_AssetFlowDetailPage> {
  _FinanceOwner? _owner;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    _owner ??= widget.owner ?? _financeOwner(context);
    if (_owner != _financeOwner(context)) {
      return const PageFrame(
        title: '流水详情',
        child: EmptyView(message: '登录身份已变化，请返回重新查看'),
      );
    }
    final record = widget.record ?? _financeRouteArguments(context);
    final signed = assetFlowDetailAmount(record);
    final t = app.t;
    final entries = <(String, dynamic)>[
      (t('project'), record['methodName'] ?? record['desc']),
      (
        t('change_before_balance'),
        record['balance_before'] ?? record['balance'],
      ),
      (t(_assetFlowExpenditure(record) ? 'expenditure' : 'income'), signed),
      (
        t('change_after_balance'),
        record['balance_after'] ?? record['after_balance'],
      ),
      (t('flow_num'), record['serial_no'] ?? record['order_id']),
      (
        t('floe_time'),
        record['orderTime'] ??
            _time(record['order_time'] ?? record['transaction_time']),
      ),
    ];
    final bordered = widget.bordered;
    final border = configuredColor(context, 'var(--color-border)');
    final text = configuredColor(context, 'var(--color-text)');
    final background = configuredColor(
      context,
      bordered ? 'var(--color-bg-2)' : 'var(--color-bg-card-2)',
    );
    final labelColor = configuredColor(
      context,
      bordered ? 'var(--color-text-3)' : 'var(--color-text-2)',
    );
    Widget row((String, dynamic) entry, int index) {
      final label = Text(
        entry.$1,
        style: TextStyle(
          color: labelColor,
          fontSize: 14,
          fontWeight: bordered ? FontWeight.w400 : FontWeight.w500,
          height: (bordered ? 20 : 19) / 14,
        ),
      );
      final value = SelectableText(
        textValue(entry.$2, '--'),
        textAlign: TextAlign.right,
        style: TextStyle(
          color: text,
          fontSize: 14,
          fontWeight: FontWeight.w500,
          height: (bordered ? 20 : 22) / 14,
        ),
      );
      return Stack(
        key: ValueKey('flow-detail-row-$index'),
        children: [
          Container(
            constraints: BoxConstraints(minHeight: bordered ? 48 : 24),
            padding: bordered
                ? const EdgeInsets.symmetric(horizontal: 12, vertical: 13)
                : EdgeInsets.zero,
            alignment: Alignment.center,
            child: LayoutBuilder(
              builder: (context, bounds) => Row(
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: bordered
                          ? bounds.maxWidth * .55
                          : math.min(
                              150,
                              math.max(
                                bounds.maxWidth * .38,
                                bounds.maxWidth - 178,
                              ),
                            ),
                    ),
                    child: bordered
                        ? label
                        : SizedBox(width: 150, child: label),
                  ),
                  SizedBox(width: bordered ? 16 : 24),
                  Expanded(
                    child: bordered
                        ? value
                        : Align(
                            alignment: Alignment.centerRight,
                            child: SizedBox(width: 154, child: value),
                          ),
                  ),
                ],
              ),
            ),
          ),
          if (bordered && index < entries.length - 1)
            Positioned(
              bottom: 0,
              left: 12,
              right: 12,
              child: ColoredBox(
                color: border,
                child: const SizedBox(height: .5),
              ),
            ),
        ],
      );
    }

    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        backgroundColor: background,
        toolbarHeight: bordered ? 44 : 60,
        titleTextStyle: bordered
            ? null
            : Theme.of(context).appBarTheme.titleTextStyle?.copyWith(
                color: text,
                fontSize: 20,
                fontWeight: FontWeight.w500,
              ),
        leadingWidth: bordered ? 54 : 64,
        leading: IconButton(
          key: const ValueKey('flow-detail-back'),
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          onPressed: () => Navigator.maybePop(context),
          icon: S86Image(
            Theme.of(context).brightness == Brightness.dark
                ? 'assets/images/navBar/back_white.png'
                : 'assets/images/navBar/back_black.png',
            width: 24,
            height: 24,
          ),
        ),
        title: Text(t('flow_detail')),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: EdgeInsets.fromLTRB(16, bordered ? 12 : 18, 16, 28),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 568),
                child: Container(
                  key: ValueKey(
                    bordered ? 'flow-detail-bordered' : 'flow-detail-flat',
                  ),
                  decoration: bordered
                      ? BoxDecoration(
                          color: configuredColor(
                            context,
                            'var(--color-bg-card-2)',
                          ),
                          border: Border.all(width: .5, color: border),
                          borderRadius: BorderRadius.circular(8),
                        )
                      : null,
                  child: Column(
                    spacing: bordered ? 0 : 8,
                    children: [
                      for (var i = 0; i < entries.length; i++)
                        row(entries[i], i),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
