import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:s86_market/s86_host.dart' show S86HostHome;
import 'package:s86_market/s86_market.dart';
import 'package:s86_market_example/account_session.dart';
import 'package:s86_market_example/guest_market_session.dart';
import 'package:s86_market_example/funding_session.dart';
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
      home: S86HostHome(
        showTestNote: true,
        showInternalTools: true,
        fundingSandbox: exampleFundingSandbox,
        createGuestMarket: createGuestMarket,
        createAccount: createAccount,
        createSimulation: createSimulation,
      ),
    );
  }
}
