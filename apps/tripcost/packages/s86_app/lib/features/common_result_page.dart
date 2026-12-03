import 'package:flutter/material.dart';
import '../core/app_scope.dart';
import '../widgets/s86_widgets.dart';
import 'external_page.dart';

/// H5 的两种通用成功页共用结果与返回规则，仅展示样式不同。
class CommonResultPage extends StatelessWidget {
  const CommonResultPage({
    super.key,
    this.modern = false,
    this.arguments = const {},
  });
  final bool modern;
  final Map<String, dynamic> arguments;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final fund = arguments['type'] == 'fund';
    final title = fund
        ? arguments['action'] == 'set'
              ? 'set_sum_password_success'
              : 'fund_password_success'
        : 'password_reset_success';
    void complete() {
      if (ModalRoute.isCurrentOf(context) == false) return;
      if (fund && app.tabs.any((tab) => configuredTabPath(tab) == '/mine')) {
        openLink(context, '/mine');
      } else {
        Navigator.of(context).pushReplacementNamed(
          fund
              ? '/mine'
              : arguments['returnPath'] == '/mine/login2'
              ? '/mine/login2'
              : '/mine/login',
        );
      }
    }

    final scale = modern ? 25 / 26 : 1.0;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) complete();
      },
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: modern ? 60 * scale : 44,
          leadingWidth: 54,
          leading: IconButton(
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            onPressed: complete,
            icon: S86Image(
              'assets/images/navBar/back_${dark ? 'white' : 'black'}.png',
              width: 24,
              height: 24,
            ),
          ),
        ),
        body: SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: SizedBox(
              width: double.infinity,
              child: Column(
                children: [
                  SizedBox(height: (modern ? 40 : 14) * scale),
                  S86Image(
                    'assets/images/profile/success/check.png',
                    width: 64 * scale,
                    height: 64 * scale,
                  ),
                  SizedBox(height: 12 * scale),
                  Text(
                    app.t(title),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 18 * scale,
                      height: modern ? 25 / 18 : 1.5,
                      letterSpacing: 0,
                      fontWeight: modern ? FontWeight.w400 : FontWeight.w700,
                      color: configuredColor(context, 'var(--color-success)'),
                    ),
                  ),
                  SizedBox(height: (modern ? 12 : 11) * scale),
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: modern ? 16 * scale : 15,
                    ),
                    child: Text(
                      app.t(
                        fund
                            ? 'set_sum_password_tip'
                            : 'password_reset_success_tips',
                      ),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12 * scale,
                        height: modern ? 17 / 12 : 1.5,
                        letterSpacing: 0,
                        color: configuredColor(
                          context,
                          modern
                              ? 'var(--color-text-3)'
                              : 'var(--color-text-2)',
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: (modern ? 40 : 146) * scale),
                  SizedBox(
                    width: modern ? 160 * scale : null,
                    height: modern ? 40 * scale : 44,
                    child: FilledButton(
                      key: const ValueKey('common-complete'),
                      onPressed: complete,
                      style: FilledButton.styleFrom(
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        textStyle: TextStyle(
                          fontFamily: 'packages/s86_app/SourceHanSansCN',
                          fontSize: 14 * scale,
                          height: modern ? 20 / 14 : 1.2,
                          letterSpacing: 0,
                          fontWeight: FontWeight.w400,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            modern ? 8 * scale : 24,
                          ),
                        ),
                        padding: EdgeInsets.symmetric(
                          horizontal: modern ? 12 : 46,
                        ),
                      ),
                      child: Text(app.t('complete')),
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

/// 历史投诉地址在 H5 中也是转接页，返回时留在设置页。
class ComplaintBridgePage extends StatefulWidget {
  const ComplaintBridgePage({super.key, this.fromSettings = false});
  final bool fromSettings;

  @override
  State<ComplaintBridgePage> createState() => _ComplaintBridgePageState();
}

class _ComplaintBridgePageState extends State<ComplaintBridgePage> {
  String get _target => textValue(
    asMap(AppScope.of(context).schema['h5_config'])['complaint_url'],
  ).trim();

  @override
  void initState() {
    super.initState();
    if (widget.fromSettings) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
      final hasTarget = _target.isNotEmpty;
      final navigator = Navigator.of(context);
      navigator.pushReplacementNamed('/mine/setting');
      if (hasTarget) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (navigator.mounted) {
            navigator.pushNamed(
              '/mine/complaint',
              arguments: const {'fromSettings': true},
            );
          }
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.fromSettings) return const Scaffold(body: SizedBox.shrink());
    final title = AppScope.of(context).t('complaint.title');
    final target = _target;
    if (target.isEmpty) {
      return PageFrame(title: title, child: const EmptyView());
    }
    return ExternalPage(
      key: ValueKey(target),
      url: target,
      title: title,
      preferWebNavigation: true,
      requireBridgeForWebNavigation: true,
    );
  }
}

/// H5 /text 字体样例页，仅保留源只读内容。
class SourceTypographyPage extends StatelessWidget {
  const SourceTypographyPage({super.key});
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (index, weight) in [
          FontWeight.w300,
          FontWeight.w300,
          FontWeight.w400,
          FontWeight.w500,
          FontWeight.w600,
          FontWeight.w700,
          FontWeight.w900,
        ].indexed)
          Text(
            '123321 - ABCabc -- 中文${index == 0 ? ' 123' : ''}',
            style: TextStyle(fontSize: 30, fontWeight: weight),
          ),
        const Text(
          'change something and see the effect',
          style: TextStyle(fontSize: 30),
        ),
      ],
    ),
  );
}
