import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/app_scope.dart';
import '../core/pwa_runtime_stub.dart'
    if (dart.library.js_interop) '../core/pwa_runtime_web.dart';
import '../widgets/s86_widgets.dart';
import 'configured_card_support.dart' show configuredWebUrl;

/// 首页 Web 安装引导，固定在底栏上方，关闭只影响当前客户包和设备类型。
class PwaInstallGuide extends StatefulWidget {
  const PwaInstallGuide({super.key, required this.visible});

  final bool visible;

  @override
  State<PwaInstallGuide> createState() => _PwaInstallGuideState();
}

class _PwaInstallGuideState extends State<PwaInstallGuide> {
  String? _packageName, _platform, _brand;
  bool _dismissed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    final brand = app.t('global.appName');
    if (brand != _brand) {
      _brand = brand;
      setPwaInstallIdentity(brand);
    }
    final packageName = app.runtime.packageName;
    if (packageName == _packageName) return;
    _packageName = packageName;
    _platform = pwaInstallPlatform();
    _dismissed =
        _platform == null || pwaInstallDismissed(packageName, _platform!);
  }

  void _dismiss() {
    dismissPwaInstall(_packageName!, _platform!);
    setState(() => _dismissed = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.visible || _dismissed || _platform == null) {
      return const SizedBox.shrink();
    }
    final app = AppScope.of(context);
    final t = app.t;
    final brand = t('global.appName');
    final close = IconButton(
      tooltip: t('close'),
      onPressed: _dismiss,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 28, height: 28),
      style: IconButton.styleFrom(
        foregroundColor: Colors.white,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: const Icon(Icons.close, size: 14),
    );
    final ios = _platform == 'ios';
    final downloadUrl = app.h5BaseUrl.isEmpty || app.runtime.packageName.isEmpty
        ? null
        : configuredWebUrl(
            context,
            '/common/#/download?packageName=${Uri.encodeComponent(app.runtime.packageName)}',
          );

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 62),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 358),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                child: Material(
                  color: const Color(0xe01f2126),
                  child: DefaultTextStyle(
                    style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                      color: Colors.white,
                      fontSize: 12,
                      height: 1.5,
                    ),
                    child: ios
                        ? Padding(
                            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        t(
                                          'pwaInstall.addToHomeTitle',
                                          args: {'brand': brand},
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    close,
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _InstallStep(
                                      label: t('pwaInstall.tapShare'),
                                      icon: 'ios-share',
                                    ),
                                    _nextArrow(),
                                    _InstallStep(
                                      label: t('pwaInstall.addToHome'),
                                      icon: 'ios-add-home',
                                    ),
                                    _nextArrow(),
                                    _InstallStep(
                                      label: t('pwaInstall.addDesktop'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          )
                        : Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: SizedBox(
                              height: 72,
                              child: Row(
                                spacing: 10,
                                children: [
                                  const _InstallLogo(),
                                  Expanded(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          brand,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                        Text(
                                          t('pwaInstall.androidDescription'),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                  FilledButton(
                                    style: FilledButton.styleFrom(
                                      minimumSize: const Size(72, 34),
                                      maximumSize: const Size(150, 34),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                      ),
                                      shape: const StadiumBorder(),
                                    ),
                                    onPressed: downloadUrl == null
                                        ? null
                                        : () {
                                            _dismiss();
                                            openLink(
                                              context,
                                              '/webview',
                                              params: {
                                                'url': downloadUrl,
                                                'presentation': 'h5',
                                              },
                                            );
                                          },
                                    child: Text(
                                      t('pwaInstall.downloadApp'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                                  close,
                                ],
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _nextArrow() => const Padding(
    padding: EdgeInsets.only(top: 12),
    child: S86Image('assets/images/pwa/next.svg', width: 12, height: 16),
  );
}

class _InstallLogo extends StatelessWidget {
  const _InstallLogo();

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: const S86Image(
      'assets/images/logo.png',
      width: 40,
      height: 40,
      fit: BoxFit.cover,
    ),
  );
}

class _InstallStep extends StatelessWidget {
  const _InstallStep({required this.label, this.icon});

  final String label;
  final String? icon;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Column(
      children: [
        if (icon != null)
          Container(
            height: 40,
            width: 40,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
            ),
            alignment: Alignment.center,
            child: S86Image(
              'assets/images/pwa/$icon.svg',
              width: 24,
              height: 24,
            ),
          )
        else
          const Stack(
            children: [
              _InstallLogo(),
              S86Image(
                'assets/images/pwa/h5-badge.svg',
                width: 18.35,
                height: 12,
              ),
              SizedBox(
                width: 13,
                height: 12,
                child: Center(
                  child: Text(
                    'H5',
                    style: TextStyle(fontSize: 4, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        const SizedBox(height: 6),
        Text(label, textAlign: TextAlign.center),
      ],
    ),
  );
}
