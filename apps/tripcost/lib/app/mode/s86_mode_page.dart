import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:s86_market/s86_host.dart';

final class S86ModePage extends StatefulWidget {
  const S86ModePage({super.key});

  @override
  State<S86ModePage> createState() => _S86ModePageState();
}

final class _S86ModePageState extends State<S86ModePage> {
  static const _internalTools = bool.fromEnvironment(
    'S86_INTERNAL_TOOLS',
    defaultValue: kDebugMode,
  );

  // Must match the SharedPreferences filenames in the Android backup rules.
  static const _androidStorageNamespace = 'TripCostS86Credentials';

  final _navigator = GlobalKey<NavigatorState>();

  bool _workspaceIsCurrent() =>
      mounted && ModalRoute.of(context)?.isCurrent == true;

  @override
  Widget build(BuildContext context) {
    final theme = ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF235BC7)),
    );

    return Theme(
      data: theme,
      child: ScaffoldMessenger(
        child: Semantics(
          container: true,
          child: NavigatorPopHandler<Object?>(
            onPopWithResult: (_) {
              unawaited(_navigator.currentState?.maybePop());
            },
            child: Navigator(
              key: _navigator,
              onGenerateRoute: (settings) => MaterialPageRoute<void>(
                settings: settings,
                builder: (_) => S86HostHome(
                  title: 'S86',
                  showInternalTools: _internalTools,
                  enableIdentityVerification: true,
                  androidStorageNamespace: _androidStorageNamespace,
                  isWorkspaceActive: _workspaceIsCurrent,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
