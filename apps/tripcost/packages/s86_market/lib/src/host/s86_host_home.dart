import 'package:flutter/material.dart';
import 'package:s86_market/s86_market.dart';

import 'account_session.dart';
import 'funding_fixture.dart';
import 'funding_session.dart';
import 'funding_webview.dart';
import 'guest_market_session.dart';
import 'host_configuration.dart';
import 'simulation_session.dart' as simulation;

/// Entry point for the optional S86 workspace in a Material navigation subtree.
class S86HostHome extends StatefulWidget {
  const S86HostHome({
    super.key,
    this.title,
    this.showTestNote = false,
    this.showInternalTools = false,
    this.enableIdentityVerification = false,
    this.onReturnToTripCost,
    this.createGuestMarket,
    this.createAccount,
    this.createSimulation,
    this.fundingSandbox,
    this.androidStorageNamespace,
    this.isWorkspaceActive,
  });

  final String? title;
  final bool showTestNote;
  final bool showInternalTools;
  final bool enableIdentityVerification;
  final VoidCallback? onReturnToTripCost;
  final Future<GuestMarketController> Function()? createGuestMarket;
  final Future<S86AccountController> Function()? createAccount;
  final simulation.S86HostSimulationSession Function()? createSimulation;
  final S86HostFundingSandbox? fundingSandbox;
  final String? androidStorageNamespace;
  final bool Function()? isWorkspaceActive;

  @override
  State<S86HostHome> createState() => _S86HostHomeState();
}

class _S86HostHomeState extends State<S86HostHome> {
  TextEditingController? _note;
  bool _openingGuest = false;
  bool _openingAccount = false;
  S86AccountController? _accountController;
  simulation.S86HostSimulationSession? _simulation;
  S86HostFundingSession? _fundingSession;
  bool _openingFunding = false;

  bool get _openingRoute => _openingGuest || _openingAccount || _openingFunding;

  bool get _routeIsCurrent =>
      (widget.isWorkspaceActive?.call() ?? true) &&
      ModalRoute.of(context)?.isCurrent == true;

  bool get _canOpen => !_openingRoute && _routeIsCurrent;

  Uri? get _guestBaseUri => httpsEndpoint(guestEndpoint);

  Uri? get _accountBaseUri => httpsEndpoint(accountEndpoint);

  bool get _accountConfigured =>
      widget.createAccount != null ||
      (_accountBaseUri != null &&
          accountPackage.trim().isNotEmpty &&
          accountPasswordSecret.trim().isNotEmpty);

  S86HostFundingSession get _funding =>
      _fundingSession ??= S86HostFundingSession(S86HostFundingFixture());

  String _text(String chinese, String english) =>
      Localizations.localeOf(context).languageCode == 'zh' ? chinese : english;

  void _showMessage(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  @override
  void dispose() {
    _note?.dispose();
    _accountController?.dispose();
    _simulation?.controller.dispose();
    _fundingSession?.dispose();
    super.dispose();
  }

  void _openMarket() {
    if (!_canOpen) return;
    FocusScope.of(context).unfocus();
    const dataSource = OfflineMarketDataSource();
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => MarketScreen(dataSource: dataSource),
      ),
    );
  }

  Future<void> _openGuestMarket() async {
    if (!_canOpen) return;
    final factory = widget.createGuestMarket;
    final endpoint = _guestBaseUri;
    if (factory == null && (endpoint == null || guestPackage.trim().isEmpty)) {
      _showMessage(_text('尚未配置游客行情。', 'Guest market is not configured.'));
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => _openingGuest = true);
    final GuestMarketController controller;
    try {
      controller =
          await (factory?.call() ??
              createConfiguredGuestMarketSession(
                baseUri: endpoint!,
                packageName: guestPackage.trim(),
              ));
    } catch (_) {
      if (!mounted) return;
      setState(() => _openingGuest = false);
      if (_routeIsCurrent) {
        _showMessage(
          _text('游客行情初始化失败，请重试', 'Unable to open Guest Market. Try again.'),
        );
      }
      return;
    }
    if (!mounted) {
      controller.dispose();
      return;
    }
    setState(() => _openingGuest = false);
    if (!_routeIsCurrent) {
      controller.dispose();
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => GuestMarketScreen(controller: controller),
      ),
    );
  }

  Future<void> _openAccount() async {
    if (!_canOpen || !supportsS86AccountSessions || !_accountConfigured) return;
    FocusScope.of(context).unfocus();
    setState(() => _openingAccount = true);
    final S86AccountController controller;
    try {
      controller =
          _accountController ??
          await (widget.createAccount?.call() ??
              createConfiguredAccountSession(
                baseUri: _accountBaseUri!,
                packageName: accountPackage.trim(),
                passwordSecret: accountPasswordSecret,
                androidStorageNamespace: widget.androidStorageNamespace,
              ));
    } catch (_) {
      if (!mounted) return;
      setState(() => _openingAccount = false);
      if (_routeIsCurrent) {
        _showMessage(
          _text('S86 账户初始化失败，请重试', 'Unable to open S86 Account. Try again.'),
        );
      }
      return;
    }
    if (!mounted) {
      controller.dispose();
      return;
    }
    setState(() => _openingAccount = false);
    if (!_routeIsCurrent) {
      if (!identical(_accountController, controller)) controller.dispose();
      return;
    }
    _accountController = controller;
    final sandbox = widget.showInternalTools ? widget.fundingSandbox : null;
    final identityEnabled =
        widget.enableIdentityVerification &&
        s86AccountServiceOf(controller) != null;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (accountContext) => S86AccountScreen(
          controller: controller,
          openIdentityVerification: identityEnabled
              ? () => _openFunding(
                  () => _funding.openIdentity(
                    accountContext,
                    controller,
                    isWorkspaceActive: widget.isWorkspaceActive,
                  ),
                )
              : null,
          openFunding: sandbox != null && supportsS86RemoteFundingWebView
              ? () => _openFunding(
                  () =>
                      _funding.openSandbox(accountContext, controller, sandbox),
                )
              : null,
        ),
      ),
    );
  }

  Future<void> _openFunding(Future<void> Function() show) async {
    if (_openingRoute) return;
    setState(() => _openingFunding = true);
    try {
      await show();
    } finally {
      if (mounted) setState(() => _openingFunding = false);
    }
  }

  void _openSimulation() {
    if (!_canOpen) return;
    FocusScope.of(context).unfocus();
    final session = _simulation ??=
        widget.createSimulation?.call() ?? simulation.createSimulationSession();
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => S86SimScreen(
          controller: session.controller,
          delayNextConfirmation: session.transport.delayNextConfirmation,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      key: const Key('s86-host-home'),
      appBar: widget.title == null && widget.onReturnToTripCost == null
          ? null
          : AppBar(
              automaticallyImplyLeading: false,
              leading: widget.onReturnToTripCost == null
                  ? null
                  : IconButton(
                      key: const Key('s86-host-return-tripcost'),
                      icon: const BackButtonIcon(),
                      onPressed: widget.onReturnToTripCost,
                      tooltip: _text('返回 TripCost', 'Back to TripCost'),
                    ),
              title: Text(widget.title ?? 'S86'),
            ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.showTestNote) ...[
                    Text('RhinoSmart', style: textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Text('行情联调', style: textTheme.headlineLarge),
                    const SizedBox(height: 24),
                    TextField(
                      controller: _note ??= TextEditingController(),
                      decoration: const InputDecoration(
                        labelText: '测试备注',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        key: const Key('s86-host-guest-market'),
                        onPressed: _openingRoute ? null : _openGuestMarket,
                        child: Text(
                          _openingGuest
                              ? _text('正在打开…', 'Opening…')
                              : _text('游客行情', 'Guest Market'),
                        ),
                      ),
                      OutlinedButton(
                        key: const Key('s86-offline-market'),
                        onPressed: _openingRoute ? null : _openMarket,
                        child: Text(_text('离线行情', 'Offline Market')),
                      ),
                      if (supportsS86AccountSessions && _accountConfigured)
                        OutlinedButton(
                          onPressed: _openingRoute ? null : _openAccount,
                          child: Text(
                            _openingAccount
                                ? _text('正在打开…', 'Opening…')
                                : _text('S86 账户', 'S86 Account'),
                          ),
                        ),
                      if (widget.showInternalTools)
                        OutlinedButton(
                          onPressed: _openingRoute ? null : _openSimulation,
                          child: Text(_text('模拟交易', 'Simulated Trading')),
                        ),
                      if (widget.showInternalTools && supportsS86FundingWebView)
                        OutlinedButton(
                          onPressed: _openingRoute
                              ? null
                              : () {
                                  if (!_canOpen) return;
                                  _openFunding(
                                    () => _funding.openFixture(context),
                                  );
                                },
                          child: Text(
                            _text('实名与资金演练', 'Identity and Funding Demo'),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
