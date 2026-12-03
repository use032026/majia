import 'dart:async';

import 'package:flutter/material.dart';

import '../core/access_lines.dart';
import '../core/app_scope.dart';
import '../widgets/s86_widgets.dart';

Future<bool> showAccessLineSheet(BuildContext context) async {
  final app = AppScope.of(context);
  final controller = app.accessLines;
  if (controller == null) return false;
  final selected = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: configuredColor(context, 'var(--color-popup-overlay)'),
    builder: (_) => _AccessLineSheet(controller: controller),
  );
  if (!context.mounted || !identical(AppScope.of(context), app)) return false;
  if (selected == false) {
    final url = textValue(
      asMap(app.schema['h5_config'])['customer_support_url'],
    );
    if (url.isNotEmpty) {
      await openLink(context, '/webview', params: {'url': url});
    }
    return false;
  }
  if (selected == true) {
    final name = controller.current.displayName(
      app.locale,
      app.t('change_line_main_station'),
    );
    showMessage(context, '${app.t('change_line')}: $name');
  }
  return selected == true;
}

class _AccessLineSheet extends StatefulWidget {
  const _AccessLineSheet({required this.controller});
  final AccessLines controller;

  @override
  State<_AccessLineSheet> createState() => _AccessLineSheetState();
}

class _AccessLineSheetState extends State<_AccessLineSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rotation = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  );
  AccessLines get lines => widget.controller;

  @override
  void initState() {
    super.initState();
    lines.addListener(_updateRotation);
    _updateRotation();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refresh());
    });
  }

  void _updateRotation() {
    if (lines.busy && !_rotation.isAnimating) {
      _rotation.repeat();
    } else if (!lines.busy && _rotation.isAnimating) {
      _rotation.reset();
    }
  }

  Future<void> _refresh() async {
    if (lines.busy || lines.switching) return;
    final success = await lines.refresh();
    if (!success && mounted && ModalRoute.isCurrentOf(context) != false) {
      showMessage(
        context,
        AppScope.of(context).t('change_line_support_after_retries'),
      );
    }
  }

  Future<void> _select(AccessLine line) async {
    final success = await lines.select(line);
    if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
    if (success) {
      Navigator.pop(context, true);
    } else {
      showMessage(
        context,
        AppScope.of(context).t('change_line_support_after_retries'),
      );
    }
  }

  @override
  void dispose() {
    lines.removeListener(_updateRotation);
    _rotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final t = app.t;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final secondary = configuredColor(context, 'var(--color-text-2)');
    final muted = configuredColor(context, 'var(--color-text-3)');
    const blue = Color(0xff2d7aff);
    return Material(
      key: const ValueKey('access-line-sheet'),
      color: configuredColor(context, 'var(--color-bg)'),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .6,
          ),
          child: ListenableBuilder(
            listenable: lines,
            builder: (context, _) => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 28,
                          vertical: 16,
                        ),
                        child: Text(
                          t('change_line'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      PositionedDirectional(
                        end: 0,
                        child: InkWell(
                          onTap: lines.switching
                              ? null
                              : () => Navigator.pop(context),
                          child: SizedBox.square(
                            dimension: 22,
                            child: Icon(Icons.close, color: muted, size: 18),
                          ),
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          t('change_line_select_tip'),
                          style: TextStyle(fontSize: 14, color: secondary),
                        ),
                      ),
                      Semantics(
                        button: true,
                        label: t('retry'),
                        child: InkWell(
                          key: const ValueKey('access-line-refresh'),
                          onTap: lines.busy || lines.switching
                              ? null
                              : _refresh,
                          child: RotationTransition(
                            turns: _rotation,
                            child: S86Image(
                              'assets/images/market/refresh_outline${dark ? '_dark' : ''}.native.svg',
                              width: 20,
                              height: 20,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  for (final line in lines.candidates) ...[
                    if (line != lines.candidates.first)
                      const SizedBox(height: 8),
                    _lineRow(context, line, secondary, muted),
                  ],
                  const SizedBox(height: 20),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: '${t('change_line_footer_line1')}\n'),
                        TextSpan(text: '${t('change_line_footer_line2')}\n'),
                        TextSpan(text: t('change_line_footer_line3_prefix')),
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: InkWell(
                            onTap: lines.switching
                                ? null
                                : () => Navigator.pop(context, false),
                            child: Text(
                              t('change_line_contact_service'),
                              style: const TextStyle(
                                fontSize: 12,
                                height: 20 / 12,
                                color: blue,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      height: 20 / 12,
                      color: muted,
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

  Widget _lineRow(
    BuildContext context,
    AccessLine line,
    Color secondary,
    Color muted,
  ) {
    final app = AppScope.of(context);
    final current = line.api == lines.current.api;
    final probe = lines.measurements[line.id];
    const blue = Color(0xff2d7aff);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            width: .5,
            color: configuredColor(context, 'var(--color-border)'),
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          spacing: 12,
          children: [
            Expanded(
              child: Text(
                line.displayName(app.locale, app.t('change_line_main_station')),
                style: TextStyle(fontSize: 16, color: secondary),
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 40),
              child: Text(
                probe?.latencyMs == null ? '-' : '${probe!.latencyMs}ms',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  color: probe == null || probe.ok
                      ? const Color(0xff1bcc83)
                      : const Color(0xfff95959),
                ),
              ),
            ),
            Material(
              color: current ? blue : blue.withValues(alpha: .1),
              borderRadius: BorderRadius.circular(4),
              child: InkWell(
                key: ValueKey('access-line-${line.id}'),
                borderRadius: BorderRadius.circular(4),
                onTap: current || lines.busy || lines.switching
                    ? null
                    : () => _select(line),
                child: Container(
                  constraints: const BoxConstraints(
                    minHeight: 28,
                    minWidth: 53,
                    maxWidth: 124,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text(
                      app.t(
                        current
                            ? 'change_line_pill_current'
                            : 'change_line_switch',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        color: current ? Colors.white : muted,
                      ),
                    ),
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
