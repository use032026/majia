import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:s86_market/s86_market.dart';
import 'package:s86_market_example/account_session.dart';
import 'package:s86_market_example/guest_market_session.dart';
import 'package:s86_market_example/simulation_session.dart';

void main() {
  runApp(const MarketExampleApp());
}

class MarketExampleApp extends StatelessWidget {
  const MarketExampleApp({
    super.key,
    this.createGuestMarket = createGuestMarketSession,
    this.createAccount = createAccountSession,
    this.createSimulation = createSimulationSession,
  });

  final Future<GuestMarketController> Function() createGuestMarket;
  final Future<S86AccountController> Function() createAccount;
  final SimulationExampleSession Function() createSimulation;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'RhinoSmart 行情联调',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF235BC7)),
        fontFamily: 'RhinoMarketSans',
        fontFamilyFallback: const ['RhinoMarketSans'],
      ),
      home: _ExampleHome(
        createGuestMarket: createGuestMarket,
        createAccount: createAccount,
        createSimulation: createSimulation,
      ),
    );
  }
}

class _ExampleHome extends StatefulWidget {
  const _ExampleHome({
    required this.createGuestMarket,
    required this.createAccount,
    required this.createSimulation,
  });

  final Future<GuestMarketController> Function() createGuestMarket;
  final Future<S86AccountController> Function() createAccount;
  final SimulationExampleSession Function() createSimulation;

  @override
  State<_ExampleHome> createState() => _ExampleHomeState();
}

class _ExampleHomeState extends State<_ExampleHome> {
  final _note = TextEditingController();
  bool _openingGuest = false;
  bool _openingAccount = false;
  S86AccountController? _accountController;
  SimulationExampleSession? _simulation;

  bool get _openingRoute => _openingGuest || _openingAccount;

  @override
  void dispose() {
    _note.dispose();
    _accountController?.dispose();
    _simulation?.controller.dispose();
    super.dispose();
  }

  void _openMarket() {
    FocusScope.of(context).unfocus();
    const dataSource = OfflineMarketDataSource();
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => MarketScreen(dataSource: dataSource),
      ),
    );
  }

  Future<void> _openGuestMarket() async {
    if (_openingRoute) return;
    FocusScope.of(context).unfocus();
    setState(() => _openingGuest = true);
    final GuestMarketController controller;
    try {
      controller = await widget.createGuestMarket();
    } catch (_) {
      if (!mounted) return;
      setState(() => _openingGuest = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('游客行情初始化失败，请重试')));
      return;
    }
    if (!mounted) {
      controller.dispose();
      return;
    }
    setState(() => _openingGuest = false);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => GuestMarketScreen(controller: controller),
      ),
    );
  }

  Future<void> _openAccount() async {
    if (_openingRoute) return;
    FocusScope.of(context).unfocus();
    setState(() => _openingAccount = true);
    final S86AccountController controller;
    try {
      controller = _accountController ?? await widget.createAccount();
    } catch (_) {
      if (!mounted) return;
      setState(() => _openingAccount = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('S86 账户初始化失败，请重试')));
      return;
    }
    if (!mounted) {
      controller.dispose();
      return;
    }
    _accountController = controller;
    setState(() => _openingAccount = false);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => S86AccountScreen(controller: controller),
      ),
    );
  }

  void _openSimulation() {
    if (_openingRoute) return;
    FocusScope.of(context).unfocus();
    final simulation = _simulation ??= widget.createSimulation();
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => S86SimScreen(
          controller: simulation.controller,
          delayNextConfirmation: simulation.transport.delayNextConfirmation,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('RhinoSmart', style: textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text('行情联调', style: textTheme.headlineLarge),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _note,
                    decoration: const InputDecoration(
                      labelText: '测试备注',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        onPressed: _openingRoute ? null : _openGuestMarket,
                        child: Text(_openingGuest ? '正在打开…' : '游客行情'),
                      ),
                      OutlinedButton(
                        onPressed: _openingRoute ? null : _openMarket,
                        child: const Text('离线行情'),
                      ),
                      if (supportsS86AccountSessions)
                        OutlinedButton(
                          onPressed: _openingRoute ? null : _openAccount,
                          child: Text(_openingAccount ? '正在打开…' : 'S86 账户'),
                        ),
                      OutlinedButton(
                        onPressed: _openingRoute ? null : _openSimulation,
                        child: const Text('模拟交易'),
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
