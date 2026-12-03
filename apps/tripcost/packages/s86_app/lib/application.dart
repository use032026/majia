import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'core/api_client.dart';
import 'core/app_state.dart';
import 'core/h5_attribution.dart';
import 'core/h5_growth_stub.dart'
    if (dart.library.js_interop) 'core/h5_growth_web.dart';
import 'core/remembered_login.dart' show LoginIdentity;
import 'core/app_scope.dart';
import 'core/terminal_entry_rules.dart';
import 'core/app_theme.dart';
import 'widgets/s86_widgets.dart';
import 'features/configured_page.dart';
import 'features/configured_card_support.dart' show configuredImage;
import 'features/market_pages.dart';
import 'features/market_tick_history.dart';
import 'features/trade_pages.dart';
import 'features/auth_pages.dart';
import 'features/profile_pages.dart';
import 'features/access_line_sheet.dart';
import 'features/agent_pages.dart';
import 'features/access_line_network_scope.dart';
import 'features/discovery_page.dart';
import 'features/finance_pages.dart';
import 'features/funding_kyc.dart';
import 'features/identity_page.dart';
import 'features/external_page.dart';
import 'features/webview_launch.dart';
import 'features/davmu_order_handoff.dart';
import 'features/common_result_page.dart';
import 'features/home_activity_host.dart';
import 'features/customer_service_badge.dart';
import 'features/inbox_badge.dart';
import 'features/pwa_install_guide.dart';
import 'features/manual_follow.dart';
import 'features/pwa_push_scope.dart';
import 'features/level_change_notice.dart';

const s86AppLocales = [
  Locale('ar', 'SA'),
  Locale('bg', 'BG'),
  Locale('cs', 'CZ'),
  Locale('da', 'DK'),
  Locale('de', 'DE'),
  Locale('el', 'GR'),
  Locale('en', 'US'),
  Locale('es', 'ES'),
  Locale('fi', 'FI'),
  Locale('fil', 'PH'),
  Locale('fr', 'FR'),
  Locale('hi', 'IN'),
  Locale('hr', 'HR'),
  Locale('hu', 'HU'),
  Locale('id', 'ID'),
  Locale('it', 'IT'),
  Locale('ja', 'JP'),
  Locale('ko', 'KR'),
  Locale('ms', 'MY'),
  Locale('nb', 'NO'),
  Locale('nl', 'NL'),
  Locale('pl', 'PL'),
  Locale('pt', 'BR'),
  Locale('pt', 'PT'),
  Locale('ro', 'RO'),
  Locale('ru', 'RU'),
  Locale('si', 'LK'),
  Locale('sk', 'SK'),
  Locale('sv', 'SE'),
  Locale('th', 'TH'),
  Locale('tr', 'TR'),
  Locale('uk', 'UA'),
  Locale('vi', 'VN'),
  Locale('zh', 'CN'),
  Locale('zh', 'TW'),
];

class S86Application extends StatefulWidget {
  const S86Application({
    super.key,
    required this.state,
    this.initialize = true,
  });
  final AppState state;
  final bool initialize;
  @override
  State<S86Application> createState() => _S86ApplicationState();
}

class _S86PageRoutes extends RouteObserver<PageRoute<dynamic>> {
  final topRoute = ValueNotifier<Route<dynamic>?>(null);
  Route<dynamic>? get top => topRoute.value;
  final _stack = <Route<dynamic>>[];

  Route<dynamic>? previousPage(Route<dynamic> route) {
    final index = _stack.indexOf(route);
    return index <= 0
        ? null
        : _stack.take(index).whereType<PageRoute<dynamic>>().lastOrNull;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.add(route);
    super.didPush(route, previousRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    super.didPop(route, previousRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    super.didRemove(route, previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = oldRoute == null ? -1 : _stack.indexOf(oldRoute);
    if (index >= 0) {
      if (newRoute == null) {
        _stack.removeAt(index);
      } else {
        _stack[index] = newRoute;
      }
    }
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
  }

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    this.topRoute.value = topRoute;
  }
}

class _S86ApplicationState extends State<S86Application> {
  final _pageRoutes = _S86PageRoutes();
  final _navigatorKey = GlobalKey<NavigatorState>();
  bool _signedOutNoticeOpen = false;

  @override
  void initState() {
    super.initState();
    widget.state.onGuestSessionRestored = _showGuestAfterExpiry;
    widget.state.addListener(_scheduleSignedOutNotice);
    _scheduleSignedOutNotice();
    if (widget.initialize) widget.state.initialize();
  }

  @override
  void didUpdateWidget(covariant S86Application oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.state, widget.state)) {
      oldWidget.state.onGuestSessionRestored = null;
      oldWidget.state.removeListener(_scheduleSignedOutNotice);
      widget.state.onGuestSessionRestored = _showGuestAfterExpiry;
      widget.state.addListener(_scheduleSignedOutNotice);
      _scheduleSignedOutNotice();
    }
  }

  @override
  void dispose() {
    widget.state.onGuestSessionRestored = null;
    widget.state.removeListener(_scheduleSignedOutNotice);
    _pageRoutes.topRoute.dispose();
    super.dispose();
  }

  bool _isFeaturedHome(AppState app, Route<dynamic> route) {
    final context = _navigatorKey.currentContext;
    if (context == null || !route.isFirst || route.settings.name != '/') {
      return false;
    }
    final entries = _visibleRootTabs(context, app);
    return entries.isNotEmpty &&
        _isHomeTab(entries[_selectedRootTab(entries, app.tabIndex)].value);
  }

  void _scheduleSignedOutNotice() {
    final app = widget.state;
    if (!app.realtimeSuspended || _signedOutNoticeOpen) return;
    _signedOutNoticeOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final navigator = _navigatorKey.currentState;
        if (!mounted ||
            !identical(app, widget.state) ||
            navigator == null ||
            !app.realtimeSuspended) {
          return;
        }
        final confirmed = await showDialog<bool>(
          context: navigator.context,
          barrierDismissible: false,
          builder: (dialog) => PopScope(
            canPop: false,
            child: AlertDialog(
              title: Text(app.t('signed_out_elsewhere_title')),
              content: Text(app.t('signed_out_elsewhere_message')),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.pop(dialog, true),
                  child: Text(app.t('signed_out_elsewhere_login')),
                ),
              ],
            ),
          ),
        );
        if (confirmed != true || !mounted || !identical(app, widget.state)) {
          return;
        }
        final guest = await app.acknowledgeSignedOutElsewhere();
        if (guest &&
            mounted &&
            navigator.mounted &&
            identical(app, widget.state)) {
          unawaited(
            navigator.pushNamedAndRemoveUntil(
              app.runtime.resolveClientEntryRoute('/mine/login'),
              (route) => route.isFirst,
              arguments: const {'afterSignedOutElsewhere': true},
            ),
          );
        }
      } finally {
        _signedOutNoticeOpen = false;
        if (mounted) _scheduleSignedOutNotice();
      }
    });
  }

  void _showGuestAfterExpiry(ApiException error) {
    if (error.code == 110016) return;
    final app = widget.state, generation = widget.state.api.sessionGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !identical(widget.state, app) ||
          app.loggedIn ||
          app.api.sessionGeneration != generation) {
        return;
      }
      final navigator = _navigatorKey.currentState, top = _pageRoutes.top;
      if (navigator == null) return;
      final page = top is PageRoute<dynamic>
          ? top
          : top == null
          ? null
          : _pageRoutes.previousPage(top);
      final path = page?.settings.name ?? '';
      if (error.code == 402 &&
          const ['/mine/login', '/mine/register'].any(path.startsWith)) {
        return;
      }
      final profile = app.tabs.indexWhere(
        (tab) => configuredTabPath(tab) == '/mine',
      );
      if (profile >= 0) {
        app.selectTab(profile);
        navigator.popUntil((route) => route.isFirst);
      } else {
        unawaited(
          navigator.pushNamedAndRemoveUntil('/mine', (route) => route.isFirst),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) => AppScope(
    state: widget.state,
    pageRoutes: _pageRoutes,
    child: ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final language = widget.state.locale.split('-');
        return MaterialApp(
          navigatorKey: _navigatorKey,
          title: 'S86',
          debugShowCheckedModeBanner: false,
          theme: S86Theme.theme(Brightness.light),
          darkTheme: S86Theme.theme(Brightness.dark),
          themeMode: widget.state.themeMode,
          locale: Locale(
            language.first,
            language.length > 1 ? language.last : null,
          ),
          supportedLocales: s86AppLocales,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => ColoredBox(
            color: Theme.of(context).colorScheme.surfaceContainerLowest,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: TradeResultScope(
                  navigatorKey: _navigatorKey,
                  currentRoute: () => _pageRoutes.top,
                  previousRoute: _pageRoutes.previousPage,
                  restorePending: widget.initialize,
                  child: HomeActivityHost(
                    navigatorKey: _navigatorKey,
                    topRoute: _pageRoutes.topRoute,
                    isFeaturedHome: _isFeaturedHome,
                    loadAppWideUnlock: widget.initialize,
                    child: widget.initialize
                        ? AccessLineNetworkScope(
                            navigatorKey: _navigatorKey,
                            child: PwaPushScope(
                              navigatorKey: _navigatorKey,
                              child: ManualFollowPromptScope(
                                navigatorKey: _navigatorKey,
                                currentRoute: () => _pageRoutes.top,
                                child: InboxBadgeScope(child: child!),
                              ),
                            ),
                          )
                        : InboxBadgeScope(child: child!),
                  ),
                ),
              ),
            ),
          ),
          home: const RootPage(),
          initialRoute: '/',
          navigatorObservers: [_pageRoutes],
          onGenerateRoute: (settings) {
            final parsed = Uri.tryParse(settings.name ?? '/');
            final path = parsed?.path ?? '/';
            final args = <String, dynamic>{
              ...?parsed?.queryParameters,
              ...asMap(settings.arguments),
            };
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) {
                final state = AppScope.of(context);
                final invite = normalizeInviteCode(args['invite_code']);
                if (invite.isNotEmpty) {
                  state.registrationInviteCode = invite;
                  rememberInviteCode(state.runtime.packageName, invite);
                }
                final recoveringLogin =
                    args['afterSignedOutElsewhere'] == true &&
                    path ==
                        state.runtime.resolveClientEntryRoute('/mine/login');
                if (state.initializing ||
                    (state.startupError != null && !recoveringLogin)) {
                  return const RootPage();
                }
                const aliases = {
                  '/login': '/mine/login',
                  '/register': '/mine/login/register',
                  '/mine/accountmanager': '/mine/account',
                  '/mine/set': '/mine/setting',
                  '/mine/auth': '/mine/authentication/user',
                  '/mine/bank': '/mine/authentication/bank',
                  '/mine/ewallet': '/mine/authentication/wallet',
                  '/mine/transfer': '/mine/wallet/transfer',
                  '/mine/deposit': '/mine/wallet/diposit',
                  '/mine/draw': '/mine/wallet/withdraw',
                  '/mine/asset': '/mine/wallet',
                  '/mine/alipay': '/mine/authentication/alipay',
                  '/mine/accountsafe': '/mine/setting/security',
                  '/mine/personalinfo': '/mine/info',
                  '/action/accountopen': '/mine/login/register',
                  '/trade/orderdetail': '/trade/orderDetails',
                  '/trade/accountprofile': '/trade/accountDetails',
                };
                final route = state.runtime.resolveClientEntryRoute(
                  aliases[path] ?? path,
                );
                final hiddenEntry = terminalEntryForCurrentCustomer(context, {
                  'router': path,
                  'link':
                      [
                        '/webview',
                        '/webview/outer',
                        '/external',
                        '/web',
                      ].contains(route)
                      ? args['url'] ?? args['link']
                      : null,
                });
                if (hiddenEntry != null) {
                  return _TerminalTradeNotice(kind: hiddenEntry);
                }
                final public =
                    route.contains('/login') ||
                    route.contains('/register') ||
                    route == '/mine' ||
                    route == '/mine/about' ||
                    route == '/mine/service' ||
                    route == '/mine/fail' ||
                    route == '/mine/success' ||
                    route.startsWith('/external') ||
                    route.startsWith('/market') ||
                    route.startsWith('/news') ||
                    route == '/tab' ||
                    route == '/mine/setting2' ||
                    route == '/mine/setting2/system' ||
                    route == '/mine/setting2/trade' ||
                    route == '/mine/setting/notice' ||
                    route.startsWith('/mine/complaint') ||
                    route == '/mine/setting' ||
                    route == '/common' ||
                    route == '/common2' ||
                    (route.startsWith('/mine/vcode') &&
                        textValue(args['type']) == '1') ||
                    route.startsWith('/mine/setting/preference');
                if (!state.loggedIn &&
                    ((!public && route.startsWith('/mine/')) ||
                        route == '/agent' ||
                        route.startsWith('/agent/') ||
                        (route.startsWith('/positionmanager') &&
                            route.endsWith('/detail')) ||
                        route == '/trade/accountDetails')) {
                  return LoginPage(
                    inviteCode: textValue(args['invite_code']),
                    variant: state.runtime.clientVariant == 'legacy'
                        ? LoginPageVariant.classic
                        : LoginPageVariant.s86,
                  );
                }
                final authVariant = route.contains('_s86')
                    ? LoginPageVariant.s86
                    : route.contains('login2') || route.contains('register2')
                    ? LoginPageVariant.modern
                    : LoginPageVariant.classic;
                if (route == '/mine/login' ||
                    route == '/mine/login2' ||
                    route == '/mine/login_s86' ||
                    route == '/mine/login/loginbycode') {
                  return LoginPage(
                    variant: authVariant,
                    inviteCode: textValue(args['invite_code']),
                    initialCodeMode: route.endsWith('/loginbycode'),
                    initialIdentity: args['recoveryIdentity'] is LoginIdentity
                        ? args['recoveryIdentity'] as LoginIdentity
                        : null,
                    onAuthenticated: args['onAuthenticated'] is VoidCallback
                        ? args['onAuthenticated'] as VoidCallback
                        : null,
                  );
                }
                if (route == '/mine/register_s86' ||
                    route == '/mine/register2' ||
                    route == '/mine/login/register') {
                  return RegisterPage(
                    variant: authVariant,
                    inviteCode: textValue(args['invite_code']),
                  );
                }
                if (route == '/mine/login/country') {
                  return const CountryPage(rememberSelection: true);
                }
                if (route == '/mine/bind-success2') {
                  return BindingSuccessPage(
                    contactType: textValue(args['contactType'], 'tel'),
                  );
                }
                if (route == '/mine/login/register/result' ||
                    route == '/mine/register2/result' ||
                    route == '/mine/register_s86/result') {
                  return RegistrationResultEntryPage(
                    variant: authVariant,
                    inviteCode: textValue(args['invite_code']),
                  );
                }
                if (route == '/mine/login/register/identityVerification' ||
                    route == '/mine/register2/identity') {
                  return RegisterPage(
                    variant: authVariant,
                    inviteCode: textValue(args['invite_code']),
                  );
                }
                if (route == '/mine/fail') {
                  return RegistrationFailurePage(
                    message: textValue(args['message']),
                  );
                }
                if (route == '/mine/success') {
                  return RegistrationResultEntryPage(
                    inviteCode: textValue(args['invite_code']),
                    variant: state.runtime.clientVariant == 'legacy'
                        ? LoginPageVariant.classic
                        : LoginPageVariant.s86,
                    legacySuccess: true,
                  );
                }
                if (route.contains('/retrieve')) {
                  return PasswordRecoveryPage(variant: authVariant);
                }
                if (route == '/common' || route == '/common2') {
                  return CommonResultPage(
                    modern: route == '/common2',
                    arguments: args,
                  );
                }
                if (route.startsWith('/mine/complaint')) {
                  return ComplaintBridgePage(
                    fromSettings: args['fromSettings'] == true,
                  );
                }
                if (route == '/mine/vcode' || route == '/mine/vcode2') {
                  final modern = route == '/mine/vcode2';
                  final codeType = textValue(args['type']);
                  if (codeType == '1') {
                    return PasswordRecoveryPage(
                      variant: modern
                          ? LoginPageVariant.modern
                          : LoginPageVariant.classic,
                      initialPhone: args['contactType'] == 'tel'
                          ? textValue(args['tel'])
                          : null,
                      initialEmail: args['contactType'] == 'email'
                          ? textValue(args['email'])
                          : null,
                      initialDialCode: textValue(args['areaCode'], '+86'),
                    );
                  }
                  if (codeType == '7') {
                    return SecurityActionPage(
                      path: modern ? '/mine/fundPassword2' : '/mine/assestpwd',
                      recoverFund: true,
                    );
                  }
                  final email =
                      args['contactType'] == 'email' || codeType == '9';
                  return SecurityActionPage(
                    path: email
                        ? modern
                              ? '/mine/email2'
                              : '/mine/email'
                        : modern
                        ? '/mine/phone2'
                        : '/mine/phone',
                    initialContact: textValue(args[email ? 'email' : 'tel']),
                    initialDialCode: textValue(args['areaCode'], '+86'),
                    initialVerification: true,
                  );
                }
                if (route == '/mine/setting' || route == '/mine/setting2') {
                  return SettingsPage(modern: route == '/mine/setting2');
                }
                if (route == '/mine/setting/preference') {
                  return const ClassicPreferencePage();
                }
                if (route == '/mine/setting/preference/timezone') {
                  return const TimezonePage();
                }
                if (route == '/mine/setting/notice') return const NoticePage();
                if (route.startsWith('/mine/phone') ||
                    route.startsWith('/mine/email') ||
                    route.startsWith('/mine/verifyPassword') ||
                    route.startsWith('/mine/fundPassword2') ||
                    route == '/mine/assestpwd') {
                  return SecurityActionPage(
                    path: route,
                    passwordType: textValue(args['type']),
                  );
                }
                if (route == '/mine/setting2/security' ||
                    route == '/mine/setting/security') {
                  return SecurityPage(
                    modern: route == '/mine/setting2/security',
                  );
                }
                if (route == '/mine/setting2/system') {
                  return const SystemSettingsPage();
                }
                if (route == '/mine/setting2/trade') {
                  return const TradeSettingsPage();
                }
                if (route.contains('/lang')) return const LanguagePage();
                if (route == '/mine/profile2' || route == '/mine/info') {
                  return ProfilePage(modern: route == '/mine/profile2');
                }
                if (route == '/mine/text') {
                  return ProfileTextPage(name: textValue(args['name']));
                }
                if (route == '/mine/account2' || route == '/mine/account') {
                  return AccountPage(modern: route == '/mine/account2');
                }
                if (route == '/mine/mt5-terminal-password') {
                  return Mt5TerminalPasswordPage(
                    accountId: textValue(args['account_id']),
                    passwordType: textValue(args['type'], 'main'),
                  );
                }
                if (route == '/mine/about') return const AboutPage();
                if (const {
                  '/agent',
                  '/agent/clients',
                  '/agent/client',
                  '/agent/rebate',
                  '/agent/referrals',
                  '/agent/rules',
                }.contains(route)) {
                  return AgentPage(
                    path: route,
                    clientKey: textValue(args['key']),
                    selectedMonth: int.tryParse(textValue(args['month'])),
                    rebateTab: textValue(args['tab']),
                  );
                }
                if (route == '/mine/service') {
                  return CustomerServicePage(
                    fallbackUrl: textValue(args['fallbackUrl']),
                  );
                }
                if (route == '/mine/authentication2/user' ||
                    route == '/mine/authentication/user' ||
                    route == '/mine/authentication/transit' ||
                    route == '/mine/authentication2/transit' ||
                    (route.endsWith('/result') &&
                        route.startsWith('/mine/authentication') &&
                        (textValue(args['type']).isEmpty ||
                            args['type'] == 'user'))) {
                  return IdentityPage(path: route);
                }
                if (route.startsWith('/mine/authentication')) {
                  return AuthenticationPage(path: route);
                }
                if (route.startsWith('/mine/wallet') ||
                    route == '/mine/transfer') {
                  if (route == '/mine/wallet/diposit' ||
                      route == '/mine/wallet/withdraw') {
                    return FundingEntryPage(
                      operation: route.endsWith('/withdraw')
                          ? 'WITHDRAWAL'
                          : 'DEPOSIT',
                      child: FinancePage(path: route),
                    );
                  }
                  return FinancePage(path: route);
                }
                if (route == '/text') {
                  return const Scaffold(
                    body: SafeArea(child: SourceTypographyPage()),
                  );
                }
                final webviewSource = args['webviewSource'];
                final retainWebviewPresentation =
                    textValue(args['presentation']).trim().toLowerCase() ==
                    'h5';
                final requestedWebviewNavigationBar = textValue(
                  args['isNeedNavigationBar'],
                );
                if (route == '/webview' || route == '/web') {
                  final davmuOrder = args['davmuOrder'];
                  return Scaffold(
                    body: WebviewRouteContent(
                      url: textValue(args['url'] ?? args['link']),
                      title: textValue(args['title']),
                      source: webviewSource is H5WebviewSource
                          ? webviewSource
                          : null,
                      davmuOrder: davmuOrder is DavmuOrderHandoff
                          ? davmuOrder
                          : null,
                      retainPresentation: retainWebviewPresentation,
                      requestedNavigationBar: requestedWebviewNavigationBar,
                    ),
                  );
                }
                if (route == '/webview/outer') {
                  return OuterWebviewPage(
                    url: textValue(args['url'] ?? args['link']),
                    title: textValue(args['title']),
                    source: webviewSource is H5WebviewSource
                        ? webviewSource
                        : null,
                    retainPresentation: retainWebviewPresentation,
                    requestedNavigationBar: requestedWebviewNavigationBar,
                  );
                }
                if (route == '/webview/test') {
                  return PageFrame(
                    title: textValue(args['title']),
                    child: ExternalPage(
                      url: textValue(args['url'] ?? args['link']),
                      embedded: true,
                    ),
                  );
                }
                if (route == '/external') {
                  final url = textValue(args['url'] ?? args['link']);
                  final title = textValue(args['title']);
                  final target = Uri.tryParse(url);
                  if (!retainWebviewPresentation &&
                      target != null &&
                      isNativeLegalWebview(target, state.schema)) {
                    return Scaffold(
                      body: WebviewRouteContent(url: url, title: title),
                    );
                  }
                  return ExternalPage(
                    url: url,
                    title: title,
                    retainPresentation: retainWebviewPresentation,
                  );
                }
                if (route == marketTickHistoryPath) {
                  return MarketTickHistoryPage(
                    initialSymbol: textValue(args['symbol']),
                    symbolInfo: asMap(args['symbolInfo']),
                  );
                }
                if (route == '/market/detail' || route == '/market2/detail') {
                  final modern = route.startsWith('/market2');
                  final symbol = textValue(args['symbol']).trim();
                  final target = symbol.isEmpty
                      ? state.recentMarketDetailSymbol
                      : symbol;
                  if (target == null) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (context.mounted &&
                          ModalRoute.isCurrentOf(context) == true) {
                        Navigator.of(
                          context,
                        ).pushReplacementNamed(modern ? '/market2' : '/market');
                      }
                    });
                    return const Scaffold(body: LoadingView());
                  }
                  return MarketDetailPage(symbol: target, modern: modern);
                }
                if ((route.endsWith('/search') ||
                        route.endsWith('/add-watchlist')) &&
                    route.startsWith('/market')) {
                  return MarketSearchPage(
                    addWatchlist: route.endsWith('/add-watchlist'),
                    modern: route.startsWith('/market2'),
                  );
                }
                if (route.endsWith('/edit') && route.startsWith('/market')) {
                  return MarketWatchlistEditor(
                    modern: route.startsWith('/market2'),
                  );
                }
                if (route.startsWith('/market')) {
                  return Scaffold(
                    body: MarketPage(
                      modern: route.startsWith('/market2'),
                      initialTabIndex: int.tryParse(
                        textValue(args['tabIndex']),
                      ),
                    ),
                  );
                }
                if ([
                  '/trade/orderDetails',
                  '/trade/accountDetails',
                  '/trade/openResult',
                  '/trade/closeOut',
                ].contains(route)) {
                  return Scaffold(
                    body: TradeContinuationPage(path: route, arguments: args),
                  );
                }
                if (route.startsWith('/transaction') ||
                    route.startsWith('/trade')) {
                  if (state.loggedIn &&
                      (state.user['mt5_terminal_customer'] == true ||
                          textValue(state.account['trading_channel']) == '2') &&
                      [
                        '/trade',
                        '/trade1',
                        '/trade2',
                        '/trade3',
                        '/transaction',
                        '/transaction2',
                      ].contains(route)) {
                    return const _TerminalTradeNotice();
                  }
                  final manualFollow = args['manualFollow'];
                  final gts2Standalone =
                      state.platform == 'GTS2' &&
                      (route == '/transaction' || route == '/transaction2');
                  return Scaffold(
                    body: LevelChangeNotice(
                      child: Mt5AccountMetricsScope(
                        child: TradePage(
                          style: route.substring(1),
                          symbol: args['symbol']?.toString(),
                          initialDirection: switch (args['direction']) {
                            0 || 'buy' => 0,
                            1 || 'sell' => 1,
                            '0' when !gts2Standalone => 0,
                            '1' when !gts2Standalone => 1,
                            _ => null,
                          },
                          manualFollow:
                              manualFollow is ManualFollowDraft &&
                                  manualFollow.targetPath == route
                              ? manualFollow
                              : null,
                        ),
                      ),
                    ),
                  );
                }
                if (route.startsWith('/positionmanager')) {
                  final suffix = route.replaceFirst(
                    RegExp(r'^/positionmanager2?'),
                    '',
                  );
                  const kindByDetail = {
                    '/detail': 'handleStash',
                    '/pending/detail': 'pendingOrder',
                    '/today/detail': 'todayDeal',
                    '/history/detail': 'history',
                    '/history/pending/detail': 'historyPending',
                  };
                  final tab = args['tab'];
                  final kind =
                      kindByDetail[suffix] ??
                      (tab is String && positionManagerTabs.contains(tab)
                          ? tab
                          : 'handleStash');
                  final order = asMap(args['order'] ?? args['detail']);
                  return Scaffold(
                    body: PositionsPage(
                      modern: route.startsWith('/positionmanager2'),
                      initialKind: kind,
                      detailOrder: order.isEmpty ? null : order,
                    ),
                  );
                }
                if (route == '/news/detail') {
                  return NewsDetailPage(id: textValue(args['id']));
                }
                if (route == '/tab') {
                  final index = state.tabs.indexWhere(
                    (tab) => configuredTabPath(tab) == route,
                  );
                  if (index < 0) {
                    return const Scaffold(
                      body: SafeArea(child: DiscoveryPage()),
                    );
                  }
                  return RootPage(
                    discoveryEntry: (
                      tabIndex: index,
                      subpageIndex: int.tryParse(textValue(args['tabIndex'])),
                    ),
                  );
                }
                if (route == '/news' ||
                    route == '/flash' ||
                    route == '/flash2' ||
                    route == '/calendar') {
                  final title = route == '/news'
                      ? state.t('NewsList.information')
                      : route == '/calendar'
                      ? state.t('menus.calendar')
                      : state.tabs
                                .expand(
                                  (tab) => asMaps(
                                    asMap(asMap(tab['page'])['nav'])['tabs'],
                                  ),
                                )
                                .where(
                                  (tab) => textValue(
                                    tab['router'] ??
                                        asMap(tab['page'])['router'],
                                  ).startsWith('/flash'),
                                )
                                .map((tab) => textValue(tab['title']))
                                .firstOrNull ??
                            '快讯';
                  return PageFrame(
                    title: title,
                    child: DiscoveryPage(
                      showNavigation: false,
                      page: {
                        'nav': {
                          'tabs': [
                            {'router': route, 'title': title},
                          ],
                        },
                      },
                    ),
                  );
                }

                final tab = state.tabs
                    .where((tab) => asMap(tab['page'])['router'] == route)
                    .firstOrNull;
                if (tab != null) {
                  return Scaffold(
                    body: SafeArea(
                      child: tabPage(
                        tab,
                        initialTabIndex:
                            int.tryParse(textValue(args['tabIndex'])) ?? 0,
                      ),
                    ),
                  );
                }
                return Scaffold(
                  body: SafeArea(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.error_outline,
                            size: 42,
                            color: Color(0xff9ca3af),
                          ),
                          const Text('Not found'),
                          const SizedBox(height: 40),
                          FilledButton(
                            onPressed: () {
                              if (Navigator.of(context).canPop()) {
                                Navigator.of(context).pop();
                              } else {
                                openLink(context, '/');
                              }
                            },
                            child: const Text('Back'),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    ),
  );
}

class RootPage extends StatefulWidget {
  const RootPage({super.key, this.discoveryEntry});
  final ({int tabIndex, int? subpageIndex})? discoveryEntry;

  @override
  State<RootPage> createState() => _RootPageState();
}

class _RootPageState extends State<RootPage> {
  Object? _batchPage;
  Object? _visiblePage;

  @override
  Widget build(BuildContext context) {
    final discoveryEntry = widget.discoveryEntry;
    final state = AppScope.of(context);
    if (state.initializing) {
      return const Scaffold(
        body: SafeArea(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                S86Image('assets/images/logo.svg', width: 70, height: 70),
                SizedBox(height: 30),
                SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (state.startupError != null || state.tabs.isEmpty) {
      return Scaffold(
        body: SafeArea(
          child: ErrorView(
            message: state.startupError ?? '应用配置为空',
            onRetry: () => state.initialize(force: true),
            secondaryAction: state.accessLines == null
                ? null
                : TextButton(
                    onPressed: () async {
                      if (await showAccessLineSheet(context) &&
                          context.mounted) {
                        await state.initialize(force: true);
                      }
                    },
                    child: Text(state.t('change_line_go_setting')),
                  ),
          ),
        ),
      );
    }
    final visibleEntries = _visibleRootTabs(context, state);
    if (visibleEntries.isEmpty) {
      return const Scaffold(body: SafeArea(child: EmptyView()));
    }
    final visibleTabs = [
      for (final entry in visibleEntries)
        asMap(configurationForCurrentCustomer(context, entry.value)),
    ];
    final index = _selectedRootTab(
      visibleEntries,
      discoveryEntry?.tabIndex ?? state.tabIndex,
    );
    final protrudingIndex =
        state.schema['tab_bar_style'] == 'middleprotrusion' &&
            visibleTabs.length.isOdd
        ? visibleTabs.length ~/ 2
        : -1;
    final protrudingLink = protrudingIndex < 0 ? null : LayerLink();
    void selectVisibleTab(int i) {
      final path = textValue(asMap(visibleTabs[i]['page'])['router']);
      if (state.loggedIn &&
          (state.user['mt5_terminal_customer'] == true ||
              textValue(state.account['trading_channel']) == '2') &&
          [
            '/trade',
            '/trade1',
            '/trade2',
            '/trade3',
            '/transaction',
            '/transaction2',
          ].contains(path)) {
        _showTerminalTradeNotice(context);
      } else if (discoveryEntry == null || i != index) {
        state.selectTab(visibleEntries[i].key);
        if (discoveryEntry != null) {
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
      }
    }

    final selectedTab = visibleTabs[index];
    final configurationIndex = visibleEntries[index].key;
    final selectedPath = configuredTabPath(selectedTab);
    final pageKey =
        '${selectedTab['page_id']}-${state.locale}-${state.loggedIn}-${state.api.sessionGeneration}';
    final page = (configurationIndex, selectedPath, pageKey);
    if (page != _visiblePage) {
      _visiblePage = page;
      _batchPage = null;
    }
    final isHome = _isHomeTab(selectedTab);
    final isProfile = selectedPath == '/mine';
    Widget buildPage({RefreshCallback? onRefresh}) => tabPage(
      selectedTab,
      initialTabIndex: discoveryEntry == null
          ? state.requestedPageTabIndex
          : discoveryEntry.subpageIndex,
      pageTabToken: discoveryEntry == null ? state.requestedPageTabToken : null,
      discoveryConfigurationIndex: configurationIndex,
      onRefresh: onRefresh,
      onPositionBatchModeChanged: (enabled) {
        if (!mounted || _visiblePage != page) return;
        final batchPage = enabled ? page : null;
        if (_batchPage != batchPage) setState(() => _batchPage = batchPage);
      },
      key: ValueKey(pageKey),
    );
    final refreshOnActivation =
        isHome ||
        isProfile ||
        const {'/market', '/market2', '/tab'}.contains(selectedPath);
    Future<void> refreshProfile(RefreshCallback refreshPage) async {
      try {
        await Future.wait([
          refreshPage(),
          if (state.loggedIn) state.refreshUser(),
        ]);
      } on Exception {
        // 用户数据读取自行公布错误，单页配置仍可单独更新。
      }
    }

    final scaffold = Scaffold(
      backgroundColor:
          selectedPath.startsWith('/positionmanager2') && state.loggedIn
          ? configuredColor(context, 'var(--color-bg-2)')
          : null,
      body: SafeArea(
        bottom: false,
        child: refreshOnActivation
            ? _ConfiguredTabActivation(
                index: configurationIndex,
                standalone: discoveryEntry != null,
                builder: (refreshPage) => buildPage(
                  onRefresh: isProfile
                      ? () => refreshProfile(refreshPage)
                      : isHome
                      ? refreshPage
                      : null,
                ),
              )
            : buildPage(),
      ),
      bottomNavigationBar: _batchPage == page
          ? null
          : DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).scaffoldBackgroundColor,
                border: Border(
                  top: BorderSide(
                    color: Theme.of(context).dividerColor,
                    width: .5,
                  ),
                ),
              ),
              child: SafeArea(
                top: false,
                child: SizedBox(
                  height: 50,
                  child: Row(
                    children: [
                      for (var i = 0; i < visibleTabs.length; i++)
                        Expanded(
                          child: InkWell(
                            onTap: () => selectVisibleTab(i),
                            child: Semantics(
                              selected: i == index,
                              button: true,
                              label: textValue(visibleTabs[i]['title']),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  _BottomTabIcon(
                                    source: configuredImage(
                                      context,
                                      visibleTabs[i],
                                      i == index ? 'sel_icon' : 'icon',
                                    ),
                                    protrusionLink: i == protrudingIndex
                                        ? protrudingLink
                                        : null,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    textValue(visibleTabs[i]['title']),
                                    style: TextStyle(
                                      fontSize:
                                          double.tryParse(
                                            textValue(
                                              i == index
                                                  ? visibleTabs[i]['title_sel_font']
                                                  : visibleTabs[i]['title_font'],
                                            ),
                                          ) ??
                                          12,
                                      color: configuredRawColor(
                                        context,
                                        i == index
                                            ? visibleTabs[i]['title_sel_color']
                                            : visibleTabs[i]['title_color'],
                                        configuredRawColor(
                                          context,
                                          i == index
                                              ? 'var(--color-theme)'
                                              : 'var(--color-text-3)',
                                        ),
                                      ),
                                      fontWeight: configuredFontWeight(
                                        i == index
                                            ? visibleTabs[i]['title_sel_weight']
                                            : visibleTabs[i]['title_weight'],
                                        i == index
                                            ? FontWeight.w700
                                            : FontWeight.w400,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        scaffold,
        if (kIsWeb && discoveryEntry == null) PwaInstallGuide(visible: isHome),
        if (protrudingLink != null && _batchPage != page)
          Positioned.fill(
            child: Align(
              alignment: Alignment.topLeft,
              child: CompositedTransformFollower(
                link: protrudingLink,
                showWhenUnlinked: false,
                child: GestureDetector(
                  onTap: () => selectVisibleTab(protrudingIndex),
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  child: const SizedBox.square(
                    dimension: _BottomTabIcon.protrudingSize,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ConfiguredTabActivation extends StatefulWidget {
  const _ConfiguredTabActivation({
    required this.index,
    required this.standalone,
    required this.builder,
  });
  final int index;
  final bool standalone;
  final Widget Function(RefreshCallback refreshPage) builder;

  @override
  State<_ConfiguredTabActivation> createState() =>
      _ConfiguredTabActivationState();
}

class _ConfiguredTabActivationState extends State<_ConfiguredTabActivation>
    with RouteAware, WidgetsBindingObserver {
  PageRoute<dynamic>? _route;
  RouteObserver<PageRoute<dynamic>>? _routes;
  bool _active = false;
  bool _backgrounded = false;
  bool _refreshQueued = false;
  int _request = 0;
  (AppState, int, String, int, Object?, Object?, String)? _scope;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    _backgrounded =
        binding.lifecycleState == AppLifecycleState.hidden ||
        binding.lifecycleState == AppLifecycleState.paused;
    binding.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final routes = AppScope.pageRoutesOf(context);
    if (route is! PageRoute<dynamic> || routes == null) return;
    if (!identical(routes, _routes) || !identical(route, _route)) {
      _routes?.unsubscribe(this);
      didPushNext();
      _routes = routes;
      _route = route;
      routes.subscribe(this, route);
    }
    if (route.isCurrent) _active = true;
    _queueRefresh();
  }

  @override
  void didUpdateWidget(covariant _ConfiguredTabActivation oldWidget) {
    super.didUpdateWidget(oldWidget);
    _queueRefresh();
  }

  @override
  void didPush() {
    if (_route?.isCurrent == true) didPopNext();
  }

  @override
  void didPopNext() {
    _active = true;
    _queueRefresh();
  }

  @override
  void didPushNext() {
    _active = false;
    _scope = null;
    _request++;
  }

  @override
  void didPop() => didPushNext();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      if (_backgrounded) return;
      _backgrounded = true;
      _scope = null;
      _request++;
    } else if (state == AppLifecycleState.resumed && _backgrounded) {
      _backgrounded = false;
      _queueRefresh();
    }
  }

  void _queueRefresh() {
    if (_refreshQueued || _backgrounded || _route?.isCurrent != true) return;
    _refreshQueued = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _refreshQueued = false;
      if (mounted) unawaited(_refresh());
    });
    binding.ensureVisualUpdate();
  }

  Future<void> _refresh({bool manual = false}) async {
    if (!_active || _backgrounded || _route?.isCurrent != true) return;
    final app = AppScope.of(context);
    final index = widget.index;
    final entry = app.tabs.elementAtOrNull(index);
    if (entry == null) return;
    final generation = app.api.sessionGeneration, locale = app.locale;
    final standalone = widget.standalone, selectedTab = app.tabIndex;
    final scope = (
      app,
      generation,
      locale,
      index,
      entry['page_id'],
      entry['page_code'] ?? entry['pageCode'],
      configuredTabPath(entry),
    );
    if (!manual && _scope == scope) return;
    _scope = scope;
    final request = ++_request;
    bool isActive() =>
        mounted &&
        _active &&
        !_backgrounded &&
        request == _request &&
        widget.index == index &&
        widget.standalone == standalone &&
        (standalone || app.tabIndex == selectedTab) &&
        identical(AppScope.of(context), app) &&
        app.api.sessionGeneration == generation &&
        app.locale == locale;
    await app.refreshTabPage(index, isActive: isActive);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _routes?.unsubscribe(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(() => _refresh(manual: true));
}

class _BottomTabIcon extends StatelessWidget {
  const _BottomTabIcon({required this.source, this.protrusionLink});
  static const protrudingSize = 34.0;
  final String source;
  final LayerLink? protrusionLink;

  @override
  Widget build(BuildContext context) {
    final link = protrusionLink;
    if (link == null) return S86Image(source, width: 22, height: 22);
    return SizedBox(
      width: protrudingSize,
      height: 22,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          Positioned(
            top: -16,
            child: CompositedTransformTarget(
              link: link,
              child: S86Image(
                source,
                width: protrudingSize,
                height: protrudingSize,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

List<MapEntry<int, Map<String, dynamic>>> _visibleRootTabs(
  BuildContext context,
  AppState app,
) => [
  for (final entry in app.tabs.asMap().entries)
    if (terminalEntryForCurrentCustomer(context, {
          'router': configuredTabPath(entry.value),
          'link': asMap(entry.value['page'])['link'],
        }) ==
        null)
      entry,
];

int _selectedRootTab(
  List<MapEntry<int, Map<String, dynamic>>> entries,
  int requested,
) {
  final matching = entries.indexWhere((entry) => entry.key == requested);
  if (matching >= 0) return matching;
  final home = entries.indexWhere((entry) => entry.value['is_home'] == true);
  return home >= 0 ? home : 0;
}

bool _isHomeTab(Map<String, dynamic> tab) =>
    tab['is_home'] == true ||
    const {'/', '/home'}.contains(configuredTabPath(tab));

Widget tabPage(
  Map<String, dynamic> tab, {
  Key? key,
  int? initialTabIndex,
  Object? pageTabToken,
  int? discoveryConfigurationIndex,
  RefreshCallback? onRefresh,
  ValueChanged<bool>? onPositionBatchModeChanged,
}) {
  final page = asMap(tab['page']);
  final path = configuredTabPath(tab);
  if (path.startsWith('/market')) {
    return MarketPage(
      key: key,
      page: page,
      modern: path.startsWith('/market2'),
      initialTabIndex: initialTabIndex,
    );
  }
  if (path.startsWith('/positionmanager')) {
    final requested = initialTabIndex ?? 0;
    return PositionsPage(
      key: key,
      modern: path.startsWith('/positionmanager2'),
      onBatchModeChanged: onPositionBatchModeChanged,
      pageTabToken: pageTabToken,
      initialKind: requested >= 0 && requested < positionManagerTabs.length
          ? positionManagerTabs[requested]
          : 'handleStash',
    );
  }
  if (path.startsWith('/trade') || path.startsWith('/transaction')) {
    return LevelChangeNotice(
      key: key,
      child: Mt5AccountMetricsScope(child: TradePage(style: path.substring(1))),
    );
  }
  if (path == '/tab') {
    return DiscoveryPage(
      key: key,
      page: page,
      initialTabIndex: initialTabIndex,
      pageTabToken: pageTabToken,
      configurationIndex: discoveryConfigurationIndex,
    );
  }
  final home = _isHomeTab(tab);
  final profile = path == '/mine';
  final configured = CustomerServiceBadgeScope(
    poll: home,
    child: ConfiguredPage(
      page: page,
      initialTabIndex: initialTabIndex ?? 0,
      pageTabToken: pageTabToken,
      preferRootCards: home || profile,
      fallbackTitle: (path == '/mine' ? '' : textValue(tab['title'])),
      showNavigation: asMap(page['nav'])['nav_style'] != 'none',
      onRefresh: onRefresh,
      scrollKey: home || profile ? PageStorageKey((path, key)) : null,
      backgroundHeightFactor: profile ? .9 : null,
      homeInbox: home,
    ),
  );
  if (profile) return LevelChangeNotice(key: key, child: configured);
  return KeyedSubtree(key: key, child: configured);
}

class _TerminalTradeNotice extends StatefulWidget {
  const _TerminalTradeNotice({this.kind = TerminalHiddenEntry.trading});
  final TerminalHiddenEntry kind;
  @override
  State<_TerminalTradeNotice> createState() => _TerminalTradeNoticeState();
}

class _TerminalTradeNoticeState extends State<_TerminalTradeNotice> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final navigator = Navigator.of(context);
      final target = navigator.context;
      if (navigator.canPop()) {
        navigator.pop();
      } else {
        openLink(context, '/');
      }
      showTerminalEntryNotice(target, widget.kind);
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox.shrink());
}

void _showTerminalTradeNotice(BuildContext context) =>
    showTerminalEntryNotice(context, TerminalHiddenEntry.trading);
