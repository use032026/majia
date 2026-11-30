import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:s86_market/s86_market.dart';

void main() {
  runApp(const MarketExampleApp());
}

class MarketExampleApp extends StatelessWidget {
  const MarketExampleApp({super.key});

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
      home: const _ExampleHome(),
    );
  }
}

class _ExampleHome extends StatefulWidget {
  const _ExampleHome();

  @override
  State<_ExampleHome> createState() => _ExampleHomeState();
}

class _ExampleHomeState extends State<_ExampleHome> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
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
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton(
                      onPressed: _openMarket,
                      child: const Text('离线行情'),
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
}
