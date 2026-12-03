import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../core/owned_image_file.dart';
import '../widgets/account_safety_sheet.dart';
import '../widgets/s86_widgets.dart';
import 'customer_service_badge.dart';
import 'davmu_order_handoff.dart';
import 'funding_kyc.dart';
import 'native_business_bridge.dart';
import 'online_business_page.dart';
import 'poster_download_stub.dart'
    if (dart.library.js_interop) 'poster_download_web.dart';
import 'webview_launch.dart';
import 'external_frame_stub.dart'
    if (dart.library.js_interop) 'external_frame_web.dart'
    as frame_platform;

bool acceptsBridgeEnvelope(
  Map<String, dynamic> value, {
  required String nonce,
  required String origin,
}) =>
    nonce.isNotEmpty &&
    value['nonce'] == nonce &&
    value['origin'] == origin &&
    value['message'] is Map;

({Uint8List bytes, String mime, String extension})? bridgeImage(Object? raw) {
  if (raw is! String || raw.length > 14 * 1024 * 1024) return null;
  final UriData data;
  final Uint8List bytes;
  try {
    data = UriData.parse(raw);
    bytes = data.contentAsBytes();
  } on FormatException {
    return null;
  }
  if (!data.isBase64) return null;
  bool matches(int offset, List<int> signature) {
    if (bytes.length < offset + signature.length) return false;
    for (var index = 0; index < signature.length; index++) {
      if (bytes[offset + index] != signature[index]) return false;
    }
    return true;
  }

  final extension = switch (data.mimeType) {
    'image/png' when matches(0, const [137, 80, 78, 71, 13, 10, 26, 10]) =>
      'png',
    'image/jpeg' when matches(0, const [255, 216, 255]) => 'jpg',
    'image/webp'
        when matches(0, const [82, 73, 70, 70]) &&
            matches(8, const [87, 69, 66, 80]) =>
      'webp',
    _ => null,
  };
  return extension == null || bytes.length > 10 * 1024 * 1024
      ? null
      : (bytes: bytes, mime: data.mimeType, extension: extension);
}

class OuterWebviewPage extends StatelessWidget {
  const OuterWebviewPage({
    super.key,
    required this.url,
    this.title = '',
    this.source,
    this.retainPresentation = false,
    this.requestedNavigationBar = '',
  });
  final String url, title;
  final H5WebviewSource? source;
  final bool retainPresentation;
  final String requestedNavigationBar;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 44,
        leadingWidth: 54,
        leading: IconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          onPressed: () => Navigator.maybePop(context),
          icon: S86Image(
            'assets/images/navBar/back_${dark ? 'white' : 'black'}.png',
            width: 24,
            height: 24,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: WebviewRouteContent(
          url: url,
          title: title,
          source: source,
          outer: true,
          retainPresentation: retainPresentation,
          requestedNavigationBar: requestedNavigationBar,
        ),
      ),
    );
  }
}

class WebviewRouteContent extends StatefulWidget {
  const WebviewRouteContent({
    super.key,
    required this.url,
    this.title = '',
    this.source,
    this.davmuOrder,
    this.preferWebNavigation = false,
    this.retainPresentation = false,
    this.requestedNavigationBar = '',
    this.onPageReady,
    this.outer = false,
  });
  final String url, title;
  final H5WebviewSource? source;
  final DavmuOrderHandoff? davmuOrder;
  final bool preferWebNavigation;
  final bool retainPresentation, outer;
  final String requestedNavigationBar;
  final VoidCallback? onPageReady;

  @override
  State<WebviewRouteContent> createState() => _WebviewRouteContentState();
}

class _WebviewRouteContentState extends State<WebviewRouteContent> {
  (Uri, AppState, int)? _scheduled, _failed;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final configured = widget.source == H5WebviewSource.configured;
    final target = kIsWeb ? h5WebviewHttpUrl(Uri.base, widget.url) : null;
    final links = asMap(app.schema['h5_config']);
    final destination = target == null || widget.davmuOrder != null
        ? null
        : h5TopLevelWebviewTarget(
            target: target,
            page: Uri.base,
            appBase: frame_platform.externalAppBaseUri(),
            embeddedBases: [app.h5BaseUrl, app.api.apiBaseUrl],
            configured: configured,
            customerService: isConfiguredCustomerService(context, {
              'router': '/web',
              'link': '$target',
            }),
            officialWebsite: textValue(links['official_website_a_url']),
            customerSupport: textValue(links['customer_support_url']),
            loggedIn: app.loggedIn && app.api.isCustomer,
          );
    final attempt = destination == null
        ? null
        : (destination, app, app.api.sessionGeneration);
    if (attempt == null || attempt == _failed) {
      _scheduled = null;
      final native = _isMobileWebview && !widget.retainPresentation;
      final url = native
          ? h5WebviewHttpUrl(Uri.parse(app.h5BaseUrl), widget.url)
          : target;
      final showBar =
          native &&
          !widget.outer &&
          url != null &&
          onlineBusinessPageShowsNavigationBar(
            url: url,
            embeddedBases: [
              Uri.parse(app.h5BaseUrl),
              Uri.parse(app.runtime.h5BaseUrl),
              Uri.parse(app.api.apiBaseUrl),
            ],
            legalLinks: _legalLinks(links),
            requestedBar: widget.requestedNavigationBar,
            customerService: isConfiguredCustomerService(context, {
              'router': '/web',
              'link': '$url',
            }),
          );
      final page = ExternalPage(
        url: (native || configured) && url != null ? '$url' : widget.url,
        title: widget.title,
        embedded: true,
        davmuOrder: widget.davmuOrder,
        preferWebNavigation:
            (widget.preferWebNavigation ||
                native &&
                    !widget.outer &&
                    widget.requestedNavigationBar.isEmpty) &&
            !showBar,
        standalone: native,
        retainPresentation: widget.retainPresentation,
        onPageReady: widget.onPageReady,
      );
      return showBar ? PageFrame(title: widget.title, child: page) : page;
    }
    if (ModalRoute.isCurrentOf(context) != false && _scheduled != attempt) {
      _scheduled = attempt;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _scheduled != attempt) return;
        if (ModalRoute.isCurrentOf(context) == false ||
            !identical(AppScope.of(context), app) ||
            attempt.$3 != app.api.sessionGeneration) {
          _scheduled = null;
          return;
        }
        try {
          frame_platform.replaceWithExternalPage(attempt.$1);
        } catch (_) {
          setState(() => _failed = attempt);
        }
      });
    }
    return const LoadingView();
  }
}

bool get _isMobileWebview =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android);

Iterable<String> _legalLinks(Map<String, dynamic> links) => [
  textValue(links['user_agreement_url']),
  textValue(links['privacy_policy_url']),
];

class ExternalPage extends StatefulWidget {
  const ExternalPage({
    super.key,
    required this.url,
    this.title = '',
    this.embedded = false,
    this.isChild = false,
    this.davmuOrder,
    this.preferWebNavigation = false,
    this.requireBridgeForWebNavigation = false,
    this.standalone = false,
    this.retainPresentation = false,
    this.onPageReady,
  });
  final String url, title;
  final bool embedded,
      isChild,
      preferWebNavigation,
      requireBridgeForWebNavigation,
      standalone,
      retainPresentation;
  final DavmuOrderHandoff? davmuOrder;
  final VoidCallback? onPageReady;
  @override
  State<ExternalPage> createState() => _ExternalPageState();
}

typedef _NativePageRequest = ({
  String documentId,
  String current,
  bool accountAllowed,
  bool orderAllowed,
  String packageName,
});

class _ExternalPageState extends State<ExternalPage>
    with RouteAware, WidgetsBindingObserver {
  WebViewController? controller;
  bool loading = true;
  String? error;
  int? generation;
  String _bridgeNonce = '';
  bool bridgeInitialized = false;
  Object? _bridgeOwner;
  Object _webFrameKey = Object();
  void Function(Map<String, dynamic>)? _webBridgeSender;
  bool _webNavigationReady = false;
  ({String nonce, String methodId})? _fundRequest;
  bool _fundPromptVisible = false;
  Timer? _loadingTimer;
  String? _bridgeLoading;
  bool _bridgeBlocksTouches = false;
  NativeBusinessBridge? _nativeBridge;
  Future<void> _nativeLoad = Future.value();
  int _nativeRevision = 0;
  bool _legacyChannel = false;
  bool _nativePageLoaded = false;
  String? _nativeDocumentId,
      _nativeDocumentUrl,
      _nativeCurrentUrl,
      _platformUrl;
  RouteObserver<PageRoute<dynamic>>? _routes;
  PageRoute<dynamic>? _route;

  static const _legacyBusinessKeys = [
    'partner_url',
    'taskcenter_url',
    'vip_center_url',
    'activity_center_url',
    'trader_center_url',
    'trader_exam_url',
    'copy_trading_explanation_url',
    'message_center_url',
    'complaint_url',
    'bank_card_management_url',
    'alipay_management_url',
  ];

  Iterable<String> _deploymentBases(AppState state, [Uri? initial]) => {
    state.h5BaseUrl,
    state.runtime.h5BaseUrl,
    for (final line in state.accessLines?.candidates ?? []) '${line.h5}',
    if (initial != null)
      ?configuredOnlineBusinessBase(initial, asMap(state.schema['h5_config'])),
  };

  String? _businessScope(AppState state, Uri url) =>
      onlineBusinessPageScope(url, _deploymentBases(state, url));

  bool get trusted {
    final state = AppScope.of(context);
    final target = Uri.tryParse(widget.url);
    if (target == null ||
        target.scheme != 'https' ||
        target.host.isEmpty ||
        target.userInfo.isNotEmpty ||
        state.accessLines?.isSharedWebOrigin(target) == true) {
      return false;
    }
    if (widget.davmuOrder?.matches(state, widget.url) == true) return true;
    final origins = <String>{
      Uri.parse(state.runtime.h5BaseUrl).origin,
      Uri.parse(state.h5BaseUrl).origin,
    };
    final links = asMap(state.schema['h5_config']);
    for (final key in _legacyBusinessKeys) {
      final uri = Uri.tryParse(textValue(links[key]));
      if (uri?.scheme == 'https') origins.add(uri!.origin);
    }
    return origins.contains(target.origin);
  }

  String _newNonce() => List.generate(
    32,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  @override
  void didUpdateWidget(covariant ExternalPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (kIsWeb && oldWidget.url != widget.url) {
      final uri = Uri.tryParse(widget.url);
      error =
          uri == null ||
              !uri.hasAuthority ||
              !['http', 'https'].contains(uri.scheme)
          ? '链接不可用'
          : null;
      _bridgeNonce = _newNonce();
      _webFrameKey = Object();
      _resetBridgeUi();
    }
    if (controller != null && oldWidget.url != widget.url) {
      _queueNativePage(AppScope.of(context));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context),
        next = AppScope.of(context).api.sessionGeneration;
    if (kIsWeb) {
      if (!identical(_bridgeOwner, state) || generation != next) {
        _bridgeOwner = state;
        generation = next;
        _bridgeNonce = _newNonce();
        _webFrameKey = Object();
        _resetBridgeUi();
      }
      return;
    }
    if (controller == null) return;
    final observer = AppScope.pageRoutesOf(context);
    final route = ModalRoute.of(context);
    final page = route is PageRoute<dynamic> ? route : null;
    if (_routes != observer || _route != page) {
      _routes?.unsubscribe(this);
      _routes = observer;
      _route = page;
      if (page != null) observer?.subscribe(this, page);
    }
    if (!identical(_bridgeOwner, state) || generation != next) {
      _queueNativePage(state);
    }
  }

  void _queueNativePage(AppState state) {
    final revision = ++_nativeRevision;
    final browser = controller!;
    final raw = widget.url;
    final initial = h5WebviewHttpUrl(Uri.parse(state.h5BaseUrl), raw);
    generation = state.api.sessionGeneration;
    _bridgeOwner = state;
    bridgeInitialized = false;
    _bridgeNonce = '';
    _nativeDocumentId = null;
    _nativeDocumentUrl = null;
    _nativeCurrentUrl = null;
    _platformUrl = null;
    _nativePageLoaded = false;
    loading = initial != null;
    error = initial == null ? '链接不可用' : null;
    _resetBridgeUi();
    bool current() => mounted && revision == _nativeRevision;
    _nativeLoad = _nativeLoad
        .then((_) async {
          if (!current()) return;
          final previous = _nativeBridge;
          _nativeBridge = null;
          if (previous != null) await previous.detach();
          if (initial == null || !current()) return;
          await browser.setJavaScriptMode(JavaScriptMode.unrestricted);
          await browser.setNavigationDelegate(
            _nativeNavigation(initial, current),
          );
          if (!current()) return;
          final links = asMap(state.schema['h5_config']);
          final eligible = parseOnlineBusinessPageContextUrl(raw);
          final business =
              eligible != null && _businessScope(state, eligible) != null;
          final legal = onlineBusinessPageIsLegal(
            initial,
            legalLinks: _legalLinks(links),
          );
          final configuredLegacy = _legacyBusinessKeys.any(
            (key) => Uri.tryParse(textValue(links[key]).trim()) == initial,
          );
          final standalone =
              !widget.retainPresentation &&
              (widget.standalone ||
                  !widget.embedded ||
                  widget.preferWebNavigation ||
                  widget.requireBridgeForWebNavigation);
          final isFullH5App = _deploymentBases(state).any((base) {
            final deployment = Uri.tryParse(base);
            return deployment?.origin == initial.origin &&
                deployment?.path.replaceFirst(RegExp(r'/+$'), '') ==
                    initial.path.replaceFirst(RegExp(r'/+$'), '');
          });
          final nativeCandidate =
              standalone &&
              initial.isScheme('https') &&
              !isFullH5App &&
              (business || !configuredLegacy || legal);
          if (nativeCandidate) {
            if (_legacyChannel) {
              await browser.removeJavaScriptChannel('S86Bridge');
              _legacyChannel = false;
            }
            final bridge = await NativeBusinessBridge.attach(
              browser,
              initial,
              (arguments) => _onNativeMessage(initial, raw, arguments, current),
              waitForDocument: business,
            );
            if (!current()) {
              if (bridge != null) await bridge.detach();
              return;
            }
            _nativeBridge = bridge;
          }
          bridgeInitialized =
              _nativeBridge == null &&
              !legal &&
              trusted &&
              (!standalone || configuredLegacy && !business);
          _bridgeNonce = _newNonce();
          if (bridgeInitialized) {
            if (!_legacyChannel) {
              await browser.addJavaScriptChannel(
                'S86Bridge',
                onMessageReceived: _message,
              );
              _legacyChannel = true;
            }
            if (current()) await _loadBridgePage();
          } else {
            if (_legacyChannel) {
              await browser.removeJavaScriptChannel('S86Bridge');
              _legacyChannel = false;
            }
            if (current()) await browser.loadRequest(initial);
          }
        })
        .catchError((Object _) {
          if (current()) _nativeError();
        });
  }

  NavigationDelegate _nativeNavigation(Uri initial, bool Function() current) =>
      NavigationDelegate(
        onPageStarted: (url) {
          if (!current()) return;
          setState(() {
            _nativeDocumentId = null;
            _nativeDocumentUrl = url;
            _nativeCurrentUrl = url;
            _platformUrl = url;
            _nativePageLoaded = false;
            _webNavigationReady = false;
            error = null;
            loading = true;
          });
        },
        onUrlChange: (change) {
          if (current() && change.url != null) {
            _platformUrl = change.url;
            _nativeCurrentUrl = change.url;
          }
        },
        onPageFinished: (url) {
          if (!current() || error != null) return;
          setState(() {
            _nativeCurrentUrl = url;
            _platformUrl = url;
            _nativePageLoaded = true;
            loading = false;
          });
          widget.onPageReady?.call();
          _notifyNativePage('pageWillAppear');
        },
        onWebResourceError: (failure) {
          if (current() && failure.isForMainFrame == true) _nativeError();
        },
        onNavigationRequest: (request) {
          final target = Uri.tryParse(request.url);
          if (!current() ||
              target == null ||
              target.userInfo.isNotEmpty ||
              !const {'http', 'https', 'about'}.contains(target.scheme) ||
              (bridgeInitialized &&
                  request.isMainFrame &&
                  target.scheme != 'about' &&
                  target.origin != initial.origin)) {
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
      );

  void _nativeError() => setState(() {
    error = '网页加载失败，请重试';
    loading = false;
    _webNavigationReady = false;
    _nativePageLoaded = false;
    _nativeDocumentId = null;
  });

  void _notifyNativePage(String method) {
    final url = _nativeCurrentUrl;
    if (_nativeBridge == null ||
        !_nativePageLoaded ||
        url == null ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    unawaited(
      controller!
          .runJavaScript(NativeBusinessBridge.eventScript(method, url))
          .catchError((Object _) {}),
    );
  }

  @override
  void didPopNext() => _notifyNativePage('pageWillAppear');

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _notifyNativePage('appShow');
    } else if (state == AppLifecycleState.hidden) {
      _notifyNativePage('appHide');
    }
  }

  Future<void> _loadBridgePage() async {
    _bridgeNonce = _newNonce();
    final nonce = jsonEncode(_bridgeNonce);
    final url = jsonEncode(widget.url).replaceAll('<', r'\u003c');
    final origin = jsonEncode(Uri.parse(widget.url).origin);
    final language = jsonEncode(AppScope.of(context).api.languageHeader);
    await controller!.loadHtmlString(
      '''<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>html,body,iframe{margin:0;padding:0;width:100%;height:100%;border:0;overflow:hidden}</style></head><body><iframe id="content"></iframe><script>
      const frame=document.getElementById('content');const origin=$origin;const nonce=$nonce;
      window.addEventListener('message',event=>{if(event.source===frame.contentWindow&&event.origin===origin&&event.data&&typeof event.data.method==='string'){S86Bridge.postMessage(JSON.stringify({nonce,origin:event.origin,message:event.data}));}});
      window.__s86Reply=(replyNonce,value)=>{if(replyNonce===nonce)frame.contentWindow.postMessage(value,origin);};
      frame.onload=()=>{frame.contentWindow.postMessage({type:'web-bridge-ready',language:$language},origin);frame.contentWindow.postMessage({method:'pageWillAppear'},origin);};frame.src=$url;
    </script></body></html>''',
      baseUrl: widget.url,
    );
  }

  Future<void> _message(JavaScriptMessage message) async {
    try {
      final envelope = asMap(jsonDecode(message.message));
      final reply = await _bridgeReply(envelope);
      if (reply != null) await _sendBridgeEvent(envelope, reply);
    } catch (_) {}
  }

  Future<String?> _onNativeMessage(
    Uri initial,
    String initialUrl,
    Object? arguments,
    bool Function() currentLoad,
  ) async {
    if (!currentLoad() || _nativeBridge == null || error != null) return null;
    final host = asMap(arguments);
    final packed = host['envelope'];
    if (packed is! String || packed.length > 15 * 1024 * 1024) return null;
    final state = AppScope.of(context);
    try {
      final request = asMap(jsonDecode(packed));
      final currentRaw = textValue(request['current']);
      final docId = textValue(request['documentId']);
      final current = Uri.tryParse(currentRaw);
      final webViewUrl = Uri.tryParse(textValue(host['webViewUrl']));
      final platformUrl = Uri.tryParse(textValue(_platformUrl));
      if (current == null ||
          webViewUrl == null ||
          !RegExp(r'^[0-9a-f]{32}$').hasMatch(docId) ||
          request['message'] is! Map ||
          host['origin'] != initial.origin ||
          current.origin != initial.origin ||
          current.userInfo.isNotEmpty ||
          webViewUrl.userInfo.isNotEmpty ||
          !_currentAddressMatches(webViewUrl, current)) {
        return null;
      }
      if (_nativeDocumentId != null && _nativeDocumentId != docId) return null;
      _nativeDocumentId = docId;
      _nativeCurrentUrl = currentRaw;

      final businessInitial = parseOnlineBusinessPageContextUrl(initialUrl);
      final businessCurrent = parseOnlineBusinessPageContextUrl(currentRaw);
      final claimedDocument = parseOnlineBusinessPageContextUrl(
        textValue(request['document']),
      );
      final document = parseOnlineBusinessPageContextUrl(
        textValue(
          host['documentUrl'] ??
              (host['hasDocumentTracking'] == true ? null : _nativeDocumentUrl),
        ),
      );
      final documentMatches =
          document != null &&
          claimedDocument != null &&
          document.removeFragment() == claimedDocument.removeFragment();
      final bases = _deploymentBases(state, businessInitial);
      final accountAllowed =
          documentMatches &&
          businessInitial != null &&
          businessCurrent != null &&
          state.accessLines?.isSharedWebOrigin(initial) != true &&
          (webViewUrl == current ||
              !webViewUrl.hasFragment && platformUrl == current) &&
          onlineBusinessPageCanReadAccount(
            initial: businessInitial,
            document: document,
            current: businessCurrent,
            deploymentBases: bases,
          );
      final orderAllowed =
          accountAllowed &&
          onlineBusinessPageCanReadProfitOrder(
            initial: businessInitial,
            document: document,
            current: businessCurrent,
            deploymentBases: bases,
          );
      final delivery = (
        documentId: docId,
        current: currentRaw,
        accountAllowed: accountAllowed,
        orderAllowed: orderAllowed,
        packageName: textValue(host['packageName'], state.runtime.packageName),
      );
      final response = await _bridgeReply({
        '_native': delivery,
        'nonce': _bridgeNonce,
        'message': request['message'],
      });
      return response == null
          ? null
          : NativeBusinessBridge.encodeReply(docId, currentRaw, response);
    } catch (_) {
      return null;
    }
  }

  static bool _currentAddressMatches(Uri actual, Uri requested) =>
      actual.removeFragment() == requested.removeFragment() &&
      (!actual.hasFragment || actual.fragment == requested.fragment);

  Future<void> _sendBridgeEvent(
    Map<String, dynamic> envelope,
    Map<String, dynamic> reply,
  ) async {
    if (!_acceptsCurrentEnvelope(envelope)) return;
    if (kIsWeb) {
      _webBridgeSender?.call(reply);
      return;
    }
    if (envelope['_native'] case final _NativePageRequest delivery) {
      final encoded = NativeBusinessBridge.encodeReply(
        delivery.documentId,
        delivery.current,
        reply,
      );
      await controller?.runJavaScript(
        NativeBusinessBridge.dispatchScript(encoded),
      );
      return;
    }
    final nonce = jsonEncode(_bridgeNonce);
    final result = jsonEncode(reply).replaceAll('<', r'\u003c');
    await controller?.runJavaScript(
      'window.__s86Reply&&window.__s86Reply($nonce,$result);',
    );
  }

  void _resetBridgeUi() {
    _webBridgeSender = null;
    _webNavigationReady = false;
    _fundRequest = null;
    _fundPromptVisible = false;
    _loadingTimer?.cancel();
    _bridgeLoading = null;
    _bridgeBlocksTouches = false;
  }

  bool _acceptsCurrentEnvelope(Map<String, dynamic> envelope) {
    if (!mounted) return false;
    final state = AppScope.of(context);
    if (!identical(_bridgeOwner, state) ||
        generation != state.api.sessionGeneration) {
      return false;
    }
    if (envelope['_native'] case final _NativePageRequest delivery) {
      return _nativeBridge != null &&
          envelope['nonce'] == _bridgeNonce &&
          delivery.documentId == _nativeDocumentId &&
          delivery.current == _nativeCurrentUrl;
    }
    return trusted &&
        (kIsWeb || bridgeInitialized) &&
        acceptsBridgeEnvelope(
          envelope,
          nonce: _bridgeNonce,
          origin: Uri.parse(widget.url).origin,
        );
  }

  Future<Map<String, dynamic>?> _bridgeReply(
    Map<String, dynamic> envelope,
  ) async {
    try {
      if (!_acceptsCurrentEnvelope(envelope)) return null;
      final state = AppScope.of(context);
      final request = asMap(envelope['message']);
      final method = textValue(request['method']);
      final params = asMap(request['params']);
      final native = envelope['_native'] as _NativePageRequest?;
      var code = '1';
      dynamic data;
      Map<String, dynamic> response() => {
        'code': code,
        'method': method,
        'methodId': params['methodId'],
        'data': data,
      };
      if (native != null &&
          ((!native.accountAllowed &&
                  !const {
                    'getUserInfo',
                    'getToken',
                    'getPackageName',
                    'close',
                  }.contains(method)) ||
              (method == 'getStorage' &&
                  (!native.orderAllowed || params['key'] != 'shareOrder')) ||
              (method == 'setStorage' &&
                  params['key'] == 'shareOrder' &&
                  !native.orderAllowed))) {
        code = '0';
        data = {'msg': '当前页面无权读取该数据'};
        return response();
      }
      if (native != null &&
          native.accountAllowed &&
          !_webNavigationReady &&
          const {
            'getUserInfo',
            'getToken',
            'getPackageName',
          }.contains(method)) {
        setState(() => _webNavigationReady = true);
      }
      switch (method) {
        case 'getUserInfo':
          // The trusted child has mounted its own navigation and can close this route.
          if (widget.requireBridgeForWebNavigation && !_webNavigationReady) {
            setState(() => _webNavigationReady = true);
          }
          final showAccount = native == null || native.accountAllowed;
          final timezone =
              (await SharedPreferences.getInstance()).getInt('s86.timezone') ??
              8;
          if (!mounted || !_acceptsCurrentEnvelope(envelope)) return null;
          final platform = state.platform;
          final accountId = textValue(state.account['id']);
          data = {
            if (showAccount) ...{
              if (native == null ||
                  (state.api.isCustomer &&
                      textValue(state.user['id']) == state.api.userId))
                ...state.user,
              'device_id': state.api.deviceId,
              'token': state.api.token,
              'user_id': state.api.userId,
              'customer_session_epoch': state.api.customerSessionEpoch,
              if (native == null ||
                  (accountId.isNotEmpty &&
                      const {'MT5', 'GTS2'}.contains(platform))) ...{
                'transaction_platform': platform,
                'transaction_account_id': accountId,
                'transaction_account_type': native == null
                    ? state.account['type']
                    : int.tryParse(textValue(state.account['type'])),
              },
            },
            'device_type': native == null
                ? 'h5'
                : defaultTargetPlatform == TargetPlatform.iOS
                ? 'ios'
                : 'android',
            'dark_mode': Theme.of(context).brightness == Brightness.dark
                ? '1'
                : '0',
            'language_code': state.api.languageHeader,
            'timeZone': timezone,
          };
        case 'getToken' when native != null:
          data = native.accountAllowed ? state.api.token : '';
        case 'getConfig':
          data = {
            'isChild': widget.isChild ? '1' : '0',
            'captchaApiKey':
                asMap(state.schema['h5_config'])['captcha_api_key'] ?? '',
          };
        case 'getRiseColor':
          data = {'type': state.greenUp ? '0' : '1'};
        case 'getPackageName':
          data = {
            'packageName': native != null && !native.accountAllowed
                ? native.packageName
                : state.runtime.packageName,
          };
        case 'getStorage':
          data = switch (params['key']) {
            'access_token' => state.api.token,
            'device_id' => state.api.deviceId,
            'user_id' => state.api.userId,
            'shareOrder' when ModalRoute.isCurrentOf(context) != false =>
              widget.davmuOrder?.read(state, widget.url),
            _ => null,
          };
          if (native != null && data == null) {
            code = '0';
            data = {'msg': '当前页面无权读取该数据'};
          }
        case 'setStorage'
            when params['key'] == 'shareOrder' &&
                params['data'] == '""' &&
                ModalRoute.isCurrentOf(context) != false:
          final order = widget.davmuOrder;
          if (order == null || !order.matches(state, widget.url)) return null;
          order.clear(state, widget.url);
          data = {};
        case 'setStorage' when params['key'] == 'access_token':
          final next = params['data'];
          final expected = asMap(params['expectedSession']);
          final api = state.api;
          final renewed =
              next is String &&
              mounted &&
              state.loggedIn &&
              api.isCustomer &&
              ModalRoute.isCurrentOf(context) != false &&
              await api.renewTokenFromTrustedChild(
                next,
                sentToken: textValue(expected['token']),
                expectedUserId: textValue(expected['userId']),
                expectedCustomerEpoch: textValue(expected['customerEpoch']),
                expectedDeviceId: textValue(expected['deviceId']),
                expectedPackageName: textValue(expected['packageName']),
                expectedGeneration: api.sessionGeneration,
                expectedLineGeneration: api.accessLineGeneration,
              );
          code = renewed ? '1' : '0';
          data = renewed ? {} : {'msg': '登录会话已变化，请重新获取用户信息'};
        case 'close':
          if (ModalRoute.isCurrentOf(context) != false) {
            Navigator.maybePop(context);
          }
          return null;
        case 'open':
          if (native != null) {
            if (ModalRoute.isCurrentOf(context) == false) return null;
            final route = textValue(params['router']);
            final link = textValue(params['link']);
            if (route.isEmpty || (route == '/web' && link.isEmpty)) {
              code = '0';
              data = {'msg': '网页地址无效'};
              break;
            }
            unawaited(
              openLink(
                context,
                route == '/web' ? '/webview' : route,
                params: {...params, if (route == '/web') 'url': link},
              ).catchError((Object _) {}),
            );
            data = 1;
            break;
          }
          await openLink(
            context,
            textValue(params['router']) == '/web'
                ? textValue(params['link'])
                : textValue(params['router']),
            params: params,
          );
          return null;
        case 'jumpWeb':
          await openLink(context, textValue(params['url'] ?? params['link']));
          return null;
        case 'goService':
          await openLink(context, '/mine/service');
          return null;
        case 'setClipBoardData':
          await Clipboard.setData(
            ClipboardData(text: textValue(params['text'])),
          );
          data = {};
        case 'fundPwdVerif':
          await _requestFundingPassword(envelope, state, params);
          return null;
        case 'fundPwdVerifComplete':
          final request = _fundRequest;
          if (request == null ||
              request.nonce != _bridgeNonce ||
              params['methodId'] != request.methodId ||
              ModalRoute.isCurrentOf(context) == false) {
            return null;
          }
          _fundRequest = null;
          final message = textValue(params['msg']);
          if (message.isNotEmpty) showMessage(context, message);
          return null;
        case 'saveImageToPhotosAlbum':
        case 'systemShareImage':
          if (ModalRoute.isCurrentOf(context) == false) return null;
          try {
            await _exportBridgeImage(
              params['imgFileStr'],
              share: method == 'systemShareImage',
            );
          } catch (_) {
            code = '0';
          }
          data = {};
        case 'showLoading':
          if (ModalRoute.isCurrentOf(context) == false) return null;
          _setBridgeLoading(
            textValue(params['message']),
            blocksTouches: params['forbidClick'] != false,
            milliseconds: int.tryParse(textValue(params['duration'])),
          );
          data = {};
        case 'hideLoading':
          _setBridgeLoading(null);
          data = {};
        default:
          return null;
      }
      if (!_acceptsCurrentEnvelope(envelope)) return null;
      return response();
    } catch (_) {
      // 页面消息无效时忽略，不把会话或页面内容写入日志。
      return null;
    }
  }

  Future<void> _requestFundingPassword(
    Map<String, dynamic> envelope,
    AppState app,
    Map<String, dynamic> params,
  ) async {
    final methodId = textValue(params['methodId']);
    if (methodId.isEmpty ||
        methodId.length > 128 ||
        _fundPromptVisible ||
        !app.loggedIn ||
        !app.api.isCustomer ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    final request = (nonce: _bridgeNonce, methodId: methodId);
    _fundRequest = request;
    _fundPromptVisible = true;
    final configured = [
      true,
      1,
      '1',
    ].contains(app.user['funds_password_status']);
    try {
      await _sendBridgeEvent(envelope, {'status': configured ? '1' : '0'});
      if (!mounted ||
          !_acceptsCurrentEnvelope(envelope) ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      if (!configured) {
        _fundRequest = null;
        final modern = app.runtime.clientVariant != 'legacy';
        final path = await showAccountSafetySheet(
          context,
          title: 'info_un',
          subtitle: 'info_un_tip',
          options: [
            (
              icon: 'infoNu_assestpwd',
              label: 'set_sum_password',
              action: 'fundingKyc.goSet',
              destination: modern ? '/mine/fundPassword2' : '/mine/assestpwd',
            ),
          ],
        );
        if (mounted &&
            path != null &&
            _acceptsCurrentEnvelope(envelope) &&
            ModalRoute.isCurrentOf(context) != false) {
          await openLink(context, path);
        }
        return;
      }
      final password = await promptFundingPassword(context);
      if (!mounted ||
          password == null ||
          !_acceptsCurrentEnvelope(envelope) ||
          _fundRequest != request ||
          ModalRoute.isCurrentOf(context) == false) {
        if (_fundRequest == request) _fundRequest = null;
        return;
      }
      await _sendBridgeEvent(envelope, {
        'code': '1',
        'method': 'fundPwdInputComplete',
        'methodId': methodId,
        'data': {'pwd': password},
        'params': {'pwd': password},
      });
    } finally {
      if (_bridgeNonce == request.nonce) _fundPromptVisible = false;
    }
  }

  Future<void> _exportBridgeImage(Object? raw, {required bool share}) async {
    final image = bridgeImage(raw);
    if (image == null) throw const FormatException('Invalid bridge image');
    final basename = 'S86-${DateTime.now().millisecondsSinceEpoch}';
    final name = '$basename.${image.extension}';
    if (kIsWeb && !share) {
      downloadPosterPng(image.bytes, name, mimeType: image.mime);
    } else if (!share &&
        [
          TargetPlatform.iOS,
          TargetPlatform.android,
        ].contains(defaultTargetPlatform)) {
      await Gal.putImageBytes(
        image.bytes,
        name: defaultTargetPlatform == TargetPlatform.android ? basename : name,
      );
    } else {
      final box = context.findRenderObject() as RenderBox?;
      final result = await shareOwnedImage(
        bytes: image.bytes,
        mimeType: image.mime,
        name: name,
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
        downloadFallbackEnabled: !share,
      );
      if (result.status != ShareResultStatus.success) {
        throw const FormatException('Bridge image share incomplete');
      }
    }
  }

  void _setBridgeLoading(
    String? text, {
    bool blocksTouches = false,
    int? milliseconds,
  }) {
    _loadingTimer?.cancel();
    setState(() {
      _bridgeLoading = text;
      _bridgeBlocksTouches = blocksTouches;
    });
    if (text != null && milliseconds != null && milliseconds > 0) {
      _loadingTimer = Timer(Duration(milliseconds: milliseconds), () {
        if (mounted) _setBridgeLoading(null);
      });
    }
  }

  @override
  void dispose() {
    _nativeRevision++;
    _routes?.unsubscribe(this);
    if (controller != null) WidgetsBinding.instance.removeObserver(this);
    final bridge = _nativeBridge;
    if (bridge != null) unawaited(bridge.detach());
    _resetBridgeUi();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    final uri = Uri.tryParse(widget.url);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.userInfo.isNotEmpty ||
        !['https', 'http'].contains(uri.scheme)) {
      error = '链接不可用';
      loading = false;
      return;
    }
    if (_isMobileWebview) {
      controller = WebViewController();
      WidgetsBinding.instance.addObserver(this);
    } else {
      loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bridgeLoading = _bridgeLoading;
    final content = Stack(
      fit: StackFit.passthrough,
      children: [
        _buildContent(context),
        if (bridgeLoading != null) ...[
          if (_bridgeBlocksTouches)
            const Positioned.fill(child: ModalBarrier(dismissible: false)),
          Positioned.fill(
            child: IgnorePointer(
              child: Center(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox.square(
                          dimension: 24,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        if (bridgeLoading.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(bridgeLoading),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
    if (widget.preferWebNavigation) {
      final webNavigationReady = widget.requireBridgeForWebNavigation
          ? _webNavigationReady
          : !loading &&
                controller != null &&
                (bridgeInitialized ||
                    _nativeBridge != null && _webNavigationReady);
      final showNativeBar = error != null || !webNavigationReady;
      return Scaffold(
        backgroundColor: showNativeBar
            ? null
            : configuredColor(context, 'var(--color-bg-card)'),
        appBar: showNativeBar ? AppBar(title: Text(widget.title)) : null,
        body: SafeArea(top: !showNativeBar, child: content),
      );
    }
    if (widget.embedded) return content;
    return PageFrame(
      title: widget.title,
      actions: [
        IconButton(
          icon: const Icon(Icons.open_in_browser, size: 21),
          onPressed: () async {
            final uri = Uri.tryParse(widget.url);
            if (uri != null) {
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            }
          },
        ),
      ],
      child: content,
    );
  }

  Widget _buildContent(BuildContext context) => error != null
      ? ErrorView(
          message: error!,
          onRetry: () {
            setState(() {
              error = null;
              loading = true;
            });
            controller?.reload();
          },
        )
      : kIsWeb
      ? KeyedSubtree(
          key: ObjectKey(_webFrameKey),
          child: frame_platform.externalFrame(
            url: widget.url,
            title: widget.title,
            language: AppScope.of(context).api.languageHeader,
            bridgeAllowed: trusted,
            nonce: _bridgeNonce,
            onMessage: _bridgeReply,
            onBridgeSender: (send) => _webBridgeSender = send,
          ),
        )
      : controller == null
      ? Center(
          child: OutlinedButton(
            onPressed: () async {
              await launchUrl(
                Uri.parse(widget.url),
                mode: LaunchMode.externalApplication,
              );
            },
            child: const Text('打开网页'),
          ),
        )
      : Stack(
          children: [
            WebViewWidget(controller: controller!),
            if (loading) const LinearProgressIndicator(minHeight: 2),
          ],
        );
}

String _customerServiceFallback(String raw, String configured) {
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      !uri.hasAuthority) {
    return raw;
  }
  final split = uri.fragment.indexOf('?');
  final path = (split < 0 ? uri.fragment : uri.fragment.substring(0, split))
      .replaceFirst(RegExp(r'/+$'), '');
  if (path != '/customer-service') return raw;
  final query = split < 0 ? '' : uri.fragment.substring(split + 1);
  try {
    final target = Uri.splitQueryString(query)['url']?.trim() ?? '';
    return target.isEmpty ? configured : target;
  } on FormatException {
    return raw;
  }
}

String? _enabledCustomerServiceUrl(String raw) {
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      !uri.hasAuthority) {
    return null;
  }
  if (uri.queryParameters.containsKey('resumeRecentSession')) return raw;
  return uri
      .replace(
        queryParameters: {
          ...uri.queryParametersAll,
          'resumeRecentSession': ['true'],
        },
      )
      .toString();
}

class CustomerServicePage extends StatefulWidget {
  const CustomerServicePage({super.key, this.fallbackUrl});
  final String? fallbackUrl;
  @override
  State<CustomerServicePage> createState() => _CustomerServicePageState();
}

class _CustomerServicePageState extends State<CustomerServicePage> {
  Future<String>? future;
  int? _owner;
  AppState? _stateOwner;
  Object _requestKey = Object();
  Future<String> _startLoad() {
    _requestKey = Object();
    return load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    final generation = state.api.sessionGeneration;
    if (future == null ||
        _owner != generation ||
        !identical(_stateOwner, state)) {
      _owner = generation;
      _stateOwner = state;
      future = _startLoad();
    }
  }

  @override
  void didUpdateWidget(covariant CustomerServicePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fallbackUrl != widget.fallbackUrl) future = _startLoad();
  }

  Future<String> load() async {
    final state = AppScope.of(context);
    final owner = state.api.sessionGeneration;
    bool current() =>
        mounted &&
        identical(AppScope.of(context), state) &&
        owner == state.api.sessionGeneration;
    final explicit = textValue(widget.fallbackUrl).trim();
    final configured = textValue(
      asMap(state.schema['h5_config'])['customer_support_url'],
    );
    final fallback = _customerServiceFallback(
      explicit.isNotEmpty ? explicit : configured,
      configured,
    );
    if (state.loggedIn) {
      try {
        final data = asMap(
          await state.api.get('/violet/api/user/customer_service/entry'),
        );
        if (!current()) throw StateError('登录身份已变化');
        if (data['enabled'] == true && textValue(data['url']).isNotEmpty) {
          final enabledUrl = _enabledCustomerServiceUrl(textValue(data['url']));
          if (enabledUrl != null) return enabledUrl;
        }
      } catch (_) {
        if (!current()) rethrow;
        // H5 falls back to the configured customer-support URL when entry loading fails.
      }
    }
    if (!current()) throw StateError('登录身份已变化');
    return fallback;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    key: ObjectKey(_requestKey),
    future: future,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return PageFrame(
          title: '联系客服',
          child: ErrorView(
            message: '${snapshot.error}',
            onRetry: () => setState(() => future = load()),
          ),
        );
      }
      if (snapshot.connectionState != ConnectionState.done ||
          !snapshot.hasData) {
        return const PageFrame(title: '联系客服', child: LoadingView());
      }
      if (textValue(snapshot.data).isEmpty) {
        return const PageFrame(title: '联系客服', child: EmptyView());
      }
      return ExternalPage(
        key: ObjectKey(_requestKey),
        url: snapshot.data!,
        title: '联系客服',
      );
    },
  );
}

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});
  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final links = asMap(state.schema['h5_config']);
    final brand = state.locale == 'zh-CN' || state.locale == 'zh-TW'
        ? state.t('global.appName')
        : 'RhinoSmart';
    final background = configuredColor(context, 'var(--color-bg-card)');
    final secondary = configuredColor(context, 'var(--color-text-2)');
    final muted = configuredColor(context, 'var(--color-text-3)');
    final dark = Theme.of(context).brightness == Brightness.dark;
    const entries = {
      'official_net': 'official_website_a_url',
      'connect_us': 'service',
      'agreement_label': 'user_agreement_url',
      'privacy_label': 'privacy_policy_url',
    };
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        backgroundColor: background,
        leading: IconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          onPressed: () => Navigator.maybePop(context),
          icon: S86Image(
            'assets/images/navBar/back_${dark ? 'white' : 'black'}.png',
            width: 24,
            height: 24,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(30, 28, 30, 0),
          children: [
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: const S86Image(
                  'assets/images/logo.svg',
                  width: 64,
                  height: 64,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              brand,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: secondary,
                height: 1.5,
              ),
            ),
            Text(
              '${state.t('version')}:1.0.0',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, height: 1.5, color: muted),
            ),
            const SizedBox(height: 82),
            for (final entry in entries.entries) ...[
              if (entry.key != entries.keys.first)
                Divider(
                  height: .5,
                  thickness: .5,
                  color: configuredColor(context, 'var(--color-border)'),
                ),
              InkWell(
                onTap: () {
                  if (entry.value == 'service') {
                    openLink(context, '/mine/service');
                  } else {
                    final url = textValue(links[entry.value]);
                    if (kIsWeb && url.trim().isNotEmpty) {
                      openLink(
                        context,
                        '/webview',
                        params: {
                          'url': url,
                          'webviewSource': H5WebviewSource.configured,
                          if (entry.value == 'official_website_a_url')
                            'presentation': 'h5',
                        },
                      );
                      return;
                    }
                    final target = Uri.tryParse(url);
                    if (target == null ||
                        !target.hasAuthority ||
                        !(target.isScheme('https') ||
                            target.isScheme('http'))) {
                      openLink(context, url);
                      return;
                    }
                    final sameSite =
                        target.origin == Uri.parse(state.h5BaseUrl).origin ||
                        target.origin ==
                            Uri.parse(state.runtime.apiBaseUrl).origin;
                    openLink(
                      context,
                      sameSite ? '/webview' : '/external',
                      params: {
                        'url': url,
                        if (entry.value == 'official_website_a_url')
                          'presentation': 'h5',
                      },
                    );
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          state.t(entry.key),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            height: 1.5,
                          ),
                        ),
                      ),
                      Icon(Icons.chevron_right, size: 14, color: muted),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
