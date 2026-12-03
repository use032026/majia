import 'package:flutter/material.dart';

import '../core/access_lines.dart';
import '../core/app_scope.dart';
import '../widgets/s86_widgets.dart';
import 'access_line_sheet.dart';
import 'profile_pages.dart';

class AccessLineNetworkScope extends StatefulWidget {
  const AccessLineNetworkScope({
    super.key,
    required this.navigatorKey,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  State<AccessLineNetworkScope> createState() => _AccessLineNetworkScopeState();
}

class _AccessLineNetworkScopeState extends State<AccessLineNetworkScope> {
  AccessLines? _lines;
  bool _blocked = false, _dismissed = false, _retrying = false;
  int? _noticedSwitch;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final lines = AppScope.of(context).accessLines;
    if (identical(lines, _lines)) return;
    _lines?.removeListener(_lineChanged);
    _lines = lines;
    _blocked = lines?.networkBlocked ?? false;
    _noticedSwitch = lines?.automaticSwitchGeneration;
    _dismissed = false;
    _retrying = false;
    lines?.addListener(_lineChanged);
  }

  void _lineChanged() {
    if (!mounted) return;
    final lines = _lines;
    final blocked = lines?.networkBlocked ?? false;
    if (blocked != _blocked) {
      setState(() {
        _blocked = blocked;
        _dismissed = false;
      });
    }
    final revision = lines?.automaticSwitchGeneration;
    if (blocked || revision == null || revision == _noticedSwitch) return;
    _noticedSwitch = revision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          lines == null ||
          !identical(lines, _lines) ||
          lines.networkBlocked ||
          lines.automaticSwitchGeneration != revision ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      final app = AppScope.of(context);
      if (app.initializing) return;
      final line = lines.current.displayName(
        app.locale,
        app.t('change_line_main_station'),
      );
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            "${app.t('change_line_network_timeout_switched')}: $line",
          ),
          duration: const Duration(seconds: 3),
        ),
      );
    });
  }

  Future<void> _retry() async {
    final lines = _lines;
    if (lines == null || _retrying) return;
    final app = AppScope.of(context);
    setState(() => _retrying = true);
    try {
      final recovered = await lines.retryBlockedNetwork();
      if (!mounted ||
          !identical(_lines, lines) ||
          recovered ||
          app.initializing ||
          !lines.currentConfigurationRejected) {
        return;
      }
      // 所有备线仍不可用时，用户可以再读取同一节点的应用配置。
      if (app.startupError != null) {
        await app.initialize(force: true);
      } else {
        await app.refreshConfiguration();
      }
    } catch (_) {
      // 失败仍在网络遮罩展示，不启动业务写请求。
    } finally {
      if (mounted && identical(_lines, lines)) {
        setState(() => _retrying = false);
      }
    }
  }

  void _openSettings() {
    final navigator = widget.navigatorKey.currentState;
    if (navigator == null) return;
    final app = AppScope.of(context);
    final modern = app.runtime.clientVariant != 'legacy';
    setState(() => _dismissed = true);
    navigator.push(
      MaterialPageRoute<void>(
        settings: RouteSettings(
          name: modern ? '/mine/setting2' : '/mine/setting',
        ),
        builder: (_) => _OpenLineSettings(modern: modern),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final show = _blocked && !_dismissed;
    final t = AppScope.of(context).t;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(excluding: show, child: widget.child),
        if (show)
          ModalBarrier(
            color: configuredColor(context, 'var(--color-popup-overlay)'),
            dismissible: false,
          ),
        if (show)
          Center(
            child: SafeArea(
              minimum: const EdgeInsets.all(24),
              child: SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Material(
                    key: const ValueKey('access-line-network-overlay'),
                    color: configuredColor(context, 'var(--color-bg)'),
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 24,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            t('network_error_title'),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            t('change_line_support_after_retries'),
                            style: TextStyle(
                              fontSize: 14,
                              height: 22 / 14,
                              color: configuredColor(
                                context,
                                'var(--color-text-2)',
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),
                          FilledButton(
                            key: const ValueKey('access-line-network-retry'),
                            onPressed: _retrying ? null : _retry,
                            child: _retrying
                                ? const SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text(t('retry')),
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton(
                            key: const ValueKey('access-line-network-settings'),
                            onPressed: _openSettings,
                            child: Text(t('change_line_go_setting')),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _lines?.removeListener(_lineChanged);
    super.dispose();
  }
}

class _OpenLineSettings extends StatefulWidget {
  const _OpenLineSettings({required this.modern});
  final bool modern;

  @override
  State<_OpenLineSettings> createState() => _OpenLineSettingsState();
}

class _OpenLineSettingsState extends State<_OpenLineSettings> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.isCurrentOf(context) != false) {
        showAccessLineSheet(context);
      }
    });
  }

  @override
  Widget build(BuildContext context) => SettingsPage(modern: widget.modern);
}
