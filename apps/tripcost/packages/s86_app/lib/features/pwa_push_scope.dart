import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../core/native_identity.dart';
import '../core/pwa_push_transport.dart'
    if (dart.library.js_interop) '../core/pwa_push_transport_web.dart';
import '../core/terminal_entry_rules.dart';
import '../widgets/s86_widgets.dart';
import 'webview_launch.dart';

class TrialPushMessage {
  const TrialPushMessage._(this.variant, this.arguments, this.activityUrl);

  final String variant;
  final Map<String, Object> arguments;
  final Uri? activityUrl;

  static TrialPushMessage? parse(Object? raw, {required String userId}) {
    final envelope = asMap(raw);
    final encoded = envelope['business_data'];
    if (encoded is! String || encoded.length > 16384) return null;
    Map<String, dynamic> business;
    try {
      business = asMap(jsonDecode(encoded));
    } catch (_) {
      return null;
    }
    final recipient = textValue(envelope['user_id'] ?? business['user_id']);
    if (business['type'] != 'trial' ||
        (recipient.isNotEmpty && recipient != userId)) {
      return null;
    }
    final variant = switch (business['sub_type']) {
      'credited' => 'credited',
      'max_reward' => 'maxReward',
      'exhausted' => 'exhausted',
      'expiring' => 'expiring',
      _ => null,
    };
    if (variant == null) return null;
    final params = asMap(business['params']);
    final amount = _number(
      params[variant == 'credited' ? 'trial_amount' : 'reward_amount'],
    );
    final reward = _number(params['reward_amount']);
    final days = _number(params['validity_days']);
    final rawUrl = textValue(params['activity_url']);
    final url = Uri.tryParse(rawUrl);
    return TrialPushMessage._(
      variant,
      {
        'amount': amount.isEmpty ? '—' : '\$$amount',
        'reward': reward.isEmpty ? '—' : '\$$reward',
        'days': days.isEmpty ? '—' : days,
      },
      url != null &&
              url.isScheme('https') &&
              url.host.isNotEmpty &&
              url.userInfo.isEmpty
          ? url
          : null,
    );
  }

  static String _number(Object? value) {
    final text = textValue(value);
    final number = double.tryParse(text);
    return number != null && number.isFinite && number >= 0 && text.length <= 32
        ? text
        : '';
  }

  String get prefix => 'trialActivity.$variant';
  bool get generic => variant == 'generic';
  int get icon => switch (variant) {
    'credited' => 1,
    'maxReward' => 2,
    'exhausted' => 3,
    _ => 4,
  };
}

class PwaPushScope extends StatelessWidget {
  const PwaPushScope({
    super.key,
    required this.navigatorKey,
    required this.child,
  });
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  Widget build(BuildContext context) => kIsWeb && kReleaseMode
      ? _WebPushScope(navigatorKey: navigatorKey, child: child)
      : child;
}

class _WebPushScope extends StatefulWidget {
  const _WebPushScope({required this.navigatorKey, required this.child});
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  State<_WebPushScope> createState() => _WebPushScopeState();
}

class _WebPushScopeState extends State<_WebPushScope>
    with WidgetsBindingObserver {
  late final PwaPushTransport _transport;
  AppState? _app;
  String? _owner, _registeredOwner;
  Future<void> _work = Future.value();
  DialogRoute<TrialPushMessage>? _dialog;
  final _visibleMessage = ValueNotifier<TrialPushMessage?>(null);
  final _shown = <String>{};
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground =
        state == null ||
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    _transport = PwaPushTransport(_message);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    final owner =
        app.loggedIn &&
            app.api.isCustomer &&
            app.api.customerSessionEpoch.isNotEmpty
        ? sha256
              .convert(
                utf8.encode(
                  jsonEncode([
                    app.runtime.packageName,
                    app.api.userId,
                    app.api.customerSessionEpoch,
                  ]),
                ),
              )
              .toString()
        : null;
    _app = app;
    if (owner == _owner) return;
    final previous = _owner;
    _owner = owner;
    _registeredOwner = null;
    _shown.clear();
    _dismissDialog();
    if (previous != null) {
      // 撤销消息通道与注册异步串行，旧请求返回后不能给新会话安装绑定。
      unawaited(_transport.clear(previous));
      _work = _work.then((_) => _transport.clear(previous));
    }
    _register();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (active && !_foreground) _register();
    _foreground = active;
  }

  bool _isCurrent(AppState app, String owner) =>
      mounted &&
      identical(_app, app) &&
      _owner == owner &&
      app.loggedIn &&
      app.api.isCustomer &&
      owner ==
          sha256
              .convert(
                utf8.encode(
                  jsonEncode([
                    app.runtime.packageName,
                    app.api.userId,
                    app.api.customerSessionEpoch,
                  ]),
                ),
              )
              .toString();

  void _register() {
    final app = _app, owner = _owner;
    if (app == null || owner == null || _registeredOwner == owner) return;
    _work = _work.then((_) async {
      if (!_isCurrent(app, owner) || _registeredOwner == owner) return;
      try {
        final config = IdentityConfiguration.fromEnvironment().values;
        final webConfig = asMap(config['web']);
        const override = String.fromEnvironment('S86_FIREBASE_WEB_VAPID_KEY');
        final vapid = override.isEmpty
            ? textValue(webConfig['vapidKey'])
            : override;
        final firebaseOptions = Map<String, dynamic>.of(webConfig)
          ..remove('vapidKey');
        if (!_isCurrent(app, owner)) return;
        final recipient = sha256
            .convert(utf8.encode(app.api.userId))
            .toString();
        final prepared = await _transport.prepare(
          owner,
          recipient,
          firebaseOptions,
          vapid,
        );
        if (prepared == null) return;
        if (!_isCurrent(app, owner)) {
          await _transport.clear(owner);
          return;
        }
        await app.api.post('/violet/api/user/register_device', {
          'fcm_token': prepared.token,
        });
        if (!_isCurrent(app, owner)) {
          await _transport.clear(owner);
          return;
        }
        _registeredOwner = owner;
        if (!await _transport.bind(owner, prepared.ticket) &&
            _registeredOwner == owner) {
          _registeredOwner = null;
        }
      } catch (_) {
        // 推送失败独立于登录结果，用户仍可继续使用应用。
      }
    });
  }

  void _dismissDialog() {
    final dialog = _dialog;
    _dialog = null;
    _visibleMessage.value = null;
    if (dialog == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (dialog.isActive) dialog.navigator?.removeRoute(dialog);
    });
  }

  bool _message(Map<String, dynamic> value) {
    final app = _app, owner = _registeredOwner;
    if (app == null ||
        owner == null ||
        value['owner'] != owner ||
        !_isCurrent(app, owner) ||
        isTerminalCustomer(app.user, app.account) ||
        widget.navigatorKey.currentState?.mounted != true) {
      return false;
    }
    final message = value['generic'] == true
        ? const TrialPushMessage._('generic', {}, null)
        : TrialPushMessage.parse(value['data'], userId: app.api.userId);
    final id = textValue(value['id']);
    if (message == null || id.isEmpty) return false;
    if (!_shown.add(id)) return true;
    if (_shown.length > 100) _shown.remove(_shown.first);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isCurrent(app, owner)) return;
      _visibleMessage.value = message;
      if (_dialog == null) unawaited(_show(app, owner));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
    return true;
  }

  Future<void> _show(AppState app, String owner) async {
    final navigator = widget.navigatorKey.currentState;
    if (navigator == null || _dialog != null || _visibleMessage.value == null) {
      return;
    }
    final dialog = DialogRoute<TrialPushMessage>(
      context: navigator.context,
      barrierDismissible: false,
      builder: (dialogContext) => ValueListenableBuilder(
        valueListenable: _visibleMessage,
        builder: (_, message, child) {
          if (message == null || !_isCurrent(app, owner)) {
            return const SizedBox.shrink();
          }
          return TrialPushDialog(
            message: message,
            onDismiss: () {
              if (ModalRoute.isCurrentOf(dialogContext) != true) return;
              _visibleMessage.value = null;
              Navigator.pop(dialogContext);
            },
            onAction: () {
              if (ModalRoute.isCurrentOf(dialogContext) != true) return;
              _visibleMessage.value = null;
              Navigator.pop(dialogContext, message);
            },
          );
        },
      ),
    );
    _dialog = dialog;
    final message = await navigator.push(dialog);
    if (_dialog == dialog) {
      _dialog = null;
      if (_isCurrent(app, owner) && _visibleMessage.value != null) {
        if (message == null) {
          _visibleMessage.value = null;
        } else {
          unawaited(_show(app, owner));
        }
      }
    }
    if (message == null || !_isCurrent(app, owner) || !navigator.mounted) {
      return;
    }
    if (message.variant == 'credited') {
      final fallback = Uri.tryParse(
        textValue(asMap(app.schema['h5_config'])['activity_center_url']),
      );
      final url =
          message.activityUrl ??
          (fallback?.isScheme('https') == true &&
                  fallback!.host.isNotEmpty &&
                  fallback.userInfo.isEmpty
              ? fallback
              : null);
      if (url != null) {
        await openLink(
          navigator.context,
          '/webview',
          params: {
            'url': url.toString(),
            if (url == fallback) 'webviewSource': H5WebviewSource.configured,
          },
        );
      }
      return;
    }
    await openLink(navigator.context, '/mine/wallet/diposit');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // 页面刷新保留浏览器订阅，真正登出或切客户通过 didChangeDependencies 撤销。
    _transport.dispose();
    _visibleMessage.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class TrialPushDialog extends StatelessWidget {
  const TrialPushDialog({
    super.key,
    required this.message,
    required this.onDismiss,
    required this.onAction,
  });

  final TrialPushMessage message;
  final VoidCallback onDismiss, onAction;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final t = app.t;
    if (message.generic) {
      return AlertDialog(
        title: Text(t('global.appName'), textAlign: TextAlign.center),
        content: Text(
          app.locale == 'zh-CN' || app.locale == 'zh-TW'
              ? '您有一条新消息'
              : 'You have a new message.',
          textAlign: TextAlign.center,
        ),
        actions: [TextButton(onPressed: onDismiss, child: Text(t('close')))],
      );
    }
    final title = t('${message.prefix}.title', args: message.arguments);
    final reward = message.arguments['reward']?.toString() ?? '';
    final amount = message.arguments['amount']?.toString() ?? '';
    final description = t(
      '${message.prefix}.description',
      args: {
        ...message.arguments,
        if (message.variant == 'credited') 'amount': reward,
      },
    );
    final special =
        message.variant == 'maxReward' || message.variant == 'expiring';

    return Dialog(
      key: const ValueKey('trial-push-dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 84),
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      child: SizedBox(
        width: 280,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.topCenter,
          children: [
            DecoratedBox(
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.all(Radius.circular(16)),
                image: DecorationImage(
                  image: AssetImage(
                    'packages/s86_app/assets/images/home/trial_popup_bg.png',
                  ),
                  fit: BoxFit.cover,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 52, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _pushText(title, amount, size: 16, weight: FontWeight.w700),
                    SizedBox(height: special ? 22 : 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: _pushText(description, reward, size: 14),
                    ),
                    SizedBox(
                      height: switch (message.variant) {
                        'maxReward' => 33,
                        'expiring' => 54,
                        _ => 43,
                      },
                    ),
                    DecoratedBox(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0xffff482c), Color(0xffffb41e)],
                        ),
                        borderRadius: BorderRadius.all(Radius.circular(24)),
                      ),
                      child: TextButton(
                        key: const ValueKey('trial-push-action'),
                        onPressed: onAction,
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 42),
                          textStyle: const TextStyle(
                            fontSize: 16,
                            height: 1.2,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                t('${message.prefix}.button'),
                                textAlign: TextAlign.center,
                              ),
                            ),
                            const SizedBox(width: 7),
                            const S86Image(
                              'assets/images/home/btn_arrow_right_icon.png',
                              width: 16,
                              height: 16,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              top: -65,
              child: S86Image(
                'assets/images/home/trial_type_icon_0${message.icon}.png',
                width: 110,
                height: 110,
              ),
            ),
            Positioned(
              top: 0,
              right: 0,
              child: IconButton(
                tooltip: t('close'),
                iconSize: 18,
                color: const Color(0xff4b4b4b),
                onPressed: onDismiss,
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pushText(
    String value,
    String highlight, {
    required double size,
    FontWeight weight = FontWeight.w400,
  }) {
    final words = highlight.startsWith('\$') ? value.split(highlight) : [value];
    return Text.rich(
      TextSpan(
        children: [
          for (var i = 0; i < words.length; i++) ...[
            if (i > 0)
              TextSpan(
                text: highlight,
                style: const TextStyle(
                  color: Color(0xffff3a12),
                  fontWeight: FontWeight.w700,
                ),
              ),
            TextSpan(text: words[i]),
          ],
        ],
      ),
      style: TextStyle(
        color: const Color(0xff333333),
        fontSize: size,
        height: 1.2,
        fontWeight: weight,
      ),
      textAlign: TextAlign.center,
    );
  }
}
