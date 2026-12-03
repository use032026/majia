import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'application.dart';
import 'core/app_state.dart';
import 'core/h5_attribution.dart';
import 'core/h5_growth_stub.dart'
    if (dart.library.js_interop) 'core/h5_growth_web.dart';
import 'core/platform_preferences.dart';
import 'core/runtime_config.dart';
import 'widgets/s86_widgets.dart';

typedef S86RuntimeConfig = RuntimeConfig;

/// The S86 workspace root. The host selects it before creating its navigator.
final class S86EmbeddedApp extends StatefulWidget {
  const S86EmbeddedApp({super.key, this.config, this.loadConfig});

  final S86RuntimeConfig? config;
  final Future<S86RuntimeConfig> Function()? loadConfig;

  @override
  State<S86EmbeddedApp> createState() => _S86EmbeddedAppState();
}

final class _S86EmbeddedAppState extends State<S86EmbeddedApp> {
  AppState? _app;
  int _generation = 0;
  bool _unavailable = false;

  @override
  void initState() {
    super.initState();
    unawaited(_bootstrap());
  }

  @override
  void didUpdateWidget(covariant S86EmbeddedApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.config != widget.config ||
        oldWidget.loadConfig != widget.loadConfig) {
      _app?.dispose();
      _app = null;
      _unavailable = false;
      unawaited(_bootstrap());
    }
  }

  Future<void> _bootstrap() async {
    final generation = ++_generation;
    try {
      final config =
          (widget.config ??
                  await widget.loadConfig?.call() ??
                  RuntimeConfig.fromEnvironment())
              .validated();
      await loadBundledRemoteAssets();
      final timezone =
          const String.fromEnvironment('S86_CLIENT_TIMEZONE').isNotEmpty ||
              widget.config != null ||
              widget.loadConfig != null
          ? config.clientTimezone
          : await platformTimezone();
      if (!mounted || generation != _generation) return;

      final platform = WidgetsBinding.instance.platformDispatcher;
      final entry = kIsWeb ? Uri.base : Uri(path: '/');
      final invite = entryInviteCode(entry);
      final app =
          AppState(
              config,
              platformDefaultLocale: platformLocale(
                platform.locales,
                s86AppLocales,
              ),
              clientTimezone: timezone,
              attribution: deployedAttribution(
                config,
                entry,
                DateTime.now().millisecondsSinceEpoch,
              ),
            )
            ..registrationInviteCode = invite.isEmpty
                ? rememberedInviteCode(config.packageName)
                : invite;
      if (invite.isNotEmpty) rememberInviteCode(config.packageName, invite);
      setState(() => _app = app);
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _unavailable = true);
      }
    }
  }

  @override
  void dispose() {
    _app?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = _app;
    if (app != null) return S86Application(state: app);

    final chinese =
        WidgetsBinding.instance.platformDispatcher.locale.languageCode == 'zh';
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      initialRoute: '/',
      home: Scaffold(
        body: Center(
          child: _unavailable
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(chinese ? 'S86 暂不可用' : 'S86 is unavailable'),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () {
                          setState(() => _unavailable = false);
                          unawaited(_bootstrap());
                        },
                        child: Text(chinese ? '重试' : 'Retry'),
                      ),
                    ],
                  ),
                )
              : const CircularProgressIndicator(),
        ),
      ),
    );
  }
}
