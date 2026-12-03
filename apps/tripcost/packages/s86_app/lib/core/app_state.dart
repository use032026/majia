import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'access_lines.dart';
import 'agent_service.dart';
import 'api_client.dart';
import 'gts2_trade_session.dart';
import 'h5_attribution.dart';
import 'mt5_market_session.dart';
import 'runtime_config.dart';

typedef _Mt5AccountOwner = ({
  String base,
  int generation,
  String id,
  String type,
});

typedef _MarketSelectionOwner = ({
  int session,
  int line,
  String platform,
  String userId,
  String accountId,
  String accountType,
});

class AccountLoginRequired extends ApiException {
  const AccountLoginRequired() : super('该登录方式关联多个客户号，请使用客户号登录');
}

class AppState extends ChangeNotifier with WidgetsBindingObserver {
  AppState(
    this.runtime, {
    ApiClient? client,
    this.platformDefaultLocale = 'zh-CN',
    String? clientTimezone,
    Mt5SocketConnect? mt5SocketConnect,
    this.gts2RecoveryTransport,
    AccessLines? accessLineController,
    this.attribution,
  }) : api = client ?? ApiClient(runtime, clientTimezone: clientTimezone),
       accessLines =
           accessLineController ?? AccessLines.forDeployment(runtime) {
    mt5Market = Mt5MarketSession(
      _mt5Identity,
      connect: mt5SocketConnect,
      keepPrivateConnection: () => _ready,
    );
    _mt5PrivateFrames = mt5Market.privateFrames.listen(_onMt5PrivateFrame);
    api.onSessionExpired = _sessionExpired;
    api.onTokenRenewed = _emit;
    api.onAccountSwitched = _recoverServerAccount;
    api.accessLineMonitor = accessLines;
    accessLines?.addListener(_accessLineChanged);
    agent = AgentService(api);
  }
  final RuntimeConfig runtime;
  final String platformDefaultLocale;
  final ApiClient api;
  final Gts2Transport Function(Uri)? gts2RecoveryTransport;
  final AccessLines? accessLines;
  final H5Attribution? attribution;
  late final AgentService agent;
  String registrationInviteCode = '';
  String get h5BaseUrl => api.apiBaseUrl == runtime.apiBaseUrl
      ? runtime.h5BaseUrl
      : accessLines?.current.h5.toString() ?? runtime.h5BaseUrl;
  String get marketWebSocketUrl => api.apiBaseUrl == runtime.apiBaseUrl
      ? runtime.webSocketUrl
      : accessLines?.current.webSocketUrl ?? runtime.webSocketUrl;
  late final Mt5MarketSession mt5Market;
  late final StreamSubscription<Map<String, dynamic>> _mt5PrivateFrames;
  Timer? _mt5AccountRefresh;
  _Mt5AccountOwner? _mt5AccountQueued;
  ({_Mt5AccountOwner owner, num balance, int remaining})? _mt5BalanceTarget;
  bool _mt5AccountRefreshing = false;
  Map<String, dynamic> schema = {}, user = {}, account = {}, wallet = {};
  List<Map<String, dynamic>> tabs = [], accounts = [];
  bool initializing = true;
  bool loggedIn = false;
  String? startupError;
  String? refreshError;
  bool _signedOutElsewhere = false;
  bool get realtimeSuspended => _signedOutElsewhere;
  void Function(ApiException error)? onGuestSessionRestored;
  String locale = 'zh-CN';
  ThemeMode themeMode = ThemeMode.system;
  bool greenUp = true;
  int _marketWatchlistRevision = 0;
  (int, int, String)? _recentMarketDetail;
  ({_MarketSelectionOwner owner, Map<String, dynamic> item})? _marketSelection;
  static const _marketSelectionFields = ['name', 'alias', 'display_name'];
  static const _marketSelectionLimit = 20;
  late final String _marketSelectionPreferencesKey =
      's86.marketSelection.v1.${_marketSelectionDigest([runtime.packageName, runtime.apiBaseUrl])}';
  Future<void>? _marketSelectionWrite;
  int get marketWatchlistRevision => _marketWatchlistRevision;
  String? get recentMarketDetailSymbol => switch (_recentMarketDetail) {
    (final session, final line, final symbol)
        when session == api.sessionGeneration &&
            line == api.accessLineGeneration =>
      symbol,
    _ => null,
  };
  void rememberMarketDetailSymbol(String symbol) {
    _recentMarketDetail = (
      api.sessionGeneration,
      api.accessLineGeneration,
      symbol,
    );
  }

  _MarketSelectionOwner get _marketSelectionOwner => (
    session: api.sessionGeneration,
    line: api.accessLineGeneration,
    platform: platform,
    userId: api.userId,
    accountId: '${account['id'] ?? ''}',
    accountType: '${account['type'] ?? ''}',
  );

  Map<String, dynamic> get currentMarketSelection {
    if (_disposed || api.accountCalibrationPending) return const {};
    final owner = _marketSelectionOwner;
    final selection = _marketSelection;
    if (selection != null && selection.owner == owner) return selection.item;
    final preferences = _preferences;
    final scope = _marketSelectionStorageScope(owner);
    if (preferences == null || scope == null) return const {};
    final restored = _readMarketSelections(preferences)[scope];
    if (restored == null) return const {};
    final item = Map<String, dynamic>.unmodifiable(restored);
    _marketSelection = (owner: owner, item: item);
    return item;
  }

  void selectMarketSymbol(
    Map<String, dynamic> item, {
    bool onlyIfUnset = false,
  }) {
    final symbol = _marketSelectionText(item['symbol'], 128);
    final source = '${item['source'] ?? ''}'.trim().toUpperCase();
    final owner = _marketSelectionOwner;
    if (_disposed ||
        symbol.isEmpty ||
        owner.platform.isEmpty ||
        (source.isNotEmpty && source != owner.platform) ||
        api.accountCalibrationPending ||
        (loggedIn && owner.accountId.isEmpty)) {
      return;
    }
    final current = currentMarketSelection;
    if (onlyIfUnset && current.isNotEmpty) return;
    final fields = _marketSelectionData({...item, 'symbol': symbol});
    if (current['symbol'] == symbol) {
      for (final field in _marketSelectionFields) {
        if (current[field] case final String previous) {
          fields.putIfAbsent(field, () => previous);
        }
      }
    }
    if (current.length == fields.length &&
        fields.entries.every((entry) => current[entry.key] == entry.value)) {
      return;
    }
    final selected = Map<String, dynamic>.unmodifiable(fields);
    _marketSelection = (owner: owner, item: selected);
    _saveMarketSelection(owner, selected);
  }

  static String _marketSelectionDigest(List<String> parts) =>
      sha256.convert(utf8.encode(jsonEncode(parts))).toString();

  String? _marketSelectionStorageScope(_MarketSelectionOwner owner) {
    if (!loggedIn ||
        !api.isCustomer ||
        api.accountCalibrationPending ||
        api.customerSessionEpoch.isEmpty ||
        owner.platform.isEmpty ||
        owner.accountId.isEmpty ||
        owner.accountType.isEmpty) {
      return null;
    }
    return _marketSelectionDigest([
      api.apiBaseUrl,
      api.customerSessionEpoch,
      owner.userId,
      owner.accountId,
      owner.accountType,
      owner.platform,
    ]);
  }

  static String _marketSelectionText(Object? value, int maxLength) {
    if (value is! String) return '';
    final text = value.trim();
    return text.length <= maxLength ? text : '';
  }

  static Map<String, String> _marketSelectionData(Map<String, dynamic> data) {
    final symbol = _marketSelectionText(data['symbol'], 128);
    if (symbol.isEmpty) return {};
    return {
      'symbol': symbol,
      for (final field in _marketSelectionFields)
        if (_marketSelectionText(
              data[field] ??
                  (field == 'display_name' ? data['displayName'] : null),
              256,
            )
            case final value when value.isNotEmpty)
          field: value,
    };
  }

  Map<String, Map<String, dynamic>> _readMarketSelections(
    SharedPreferences preferences,
  ) {
    try {
      final raw = preferences.get(_marketSelectionPreferencesKey);
      if (raw is! String || raw.length > 128 * 1024) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return {};
      final entries = decoded.length <= _marketSelectionLimit
          ? decoded.entries
          : decoded.entries.skip(decoded.length - _marketSelectionLimit);
      return {
        for (final entry in entries)
          if (entry.key.length == 64 && entry.value is Map<String, dynamic>)
            if (_marketSelectionData(entry.value) case final item
                when item.isNotEmpty)
              entry.key: item,
      };
    } on FormatException {
      return {};
    }
  }

  void _saveMarketSelection(
    _MarketSelectionOwner owner,
    Map<String, dynamic> item,
  ) {
    final preferences = _preferences;
    final scope = _marketSelectionStorageScope(owner);
    if (preferences == null || scope == null) return;
    final pending = _marketSelectionWrite ?? Future<void>.value();
    final write = pending
        .then((_) async {
          if (_disposed ||
              owner != _marketSelectionOwner ||
              scope != _marketSelectionStorageScope(owner) ||
              !identical(_marketSelection?.item, item)) {
            return;
          }
          final entries = _readMarketSelections(preferences);
          entries.remove(scope);
          entries[scope] = item;
          if (entries.length > _marketSelectionLimit) {
            entries.remove(entries.keys.first);
          }
          await preferences.setString(
            _marketSelectionPreferencesKey,
            jsonEncode(entries),
          );
        })
        .catchError((Object _) {
          // Market selection remains usable without preference storage.
        });
    _marketSelectionWrite = write;
    unawaited(
      write.whenComplete(() {
        if (identical(_marketSelectionWrite, write)) {
          _marketSelectionWrite = null;
        }
      }),
    );
  }

  void marketWatchlistChanged() {
    if (_disposed) return;
    _marketWatchlistRevision++;
    notifyListeners();
  }

  int tabIndex = 0;
  ({int index, Object token})? _requestedPageTab;
  int? get requestedPageTabIndex => _requestedPageTab?.index;
  Object? get requestedPageTabToken => _requestedPageTab?.token;
  int get pageTabIndex => requestedPageTabIndex ?? 0;
  String get platform => api.platform;
  Map<String, dynamic> get session => api.session;
  bool _ready = false;
  bool _disposed = false;
  Future<void>? _initialization;
  Future<void>? _guestRecovery;
  SharedPreferences? _preferences;
  Map<String, dynamic> _messages = {}, _fallback = {};
  int _languageVersion = 0;
  Future<void>? _languageWrite;
  int _configurationVersion = 0;
  int _userVersion = 0;
  final _savedUserFields = <String, ({int version, Object? value})>{};
  int _walletVersion = 0;
  ({int generation, int line, int version, Future<void> result})? _walletRead;
  ({int generation, int line, Future<void> result})? _accountCalibration;
  Timer? _calibrationRetry;
  int _calibrationAttempts = 0;
  bool _observingLifecycle = false;
  bool _returnedFromBackground = false;
  (int, int, int)? _terminalStatusRead;
  int _terminalStatusVersion = 0;
  (Uri, Uri, String)? _lineEndpoints;
  int _lineRecoveryRevision = 0;

  Future<void> initialize({bool force = false}) {
    if (_guestRecovery != null) return _guestRecovery!;
    if (_initialization != null) return _initialization!;
    if (_ready && !force) return Future.value();
    if (!_observingLifecycle) {
      _observingLifecycle = true;
      WidgetsBinding.instance.addObserver(this);
    }
    final future = _initialize();
    _initialization = future;
    return future.whenComplete(() => _initialization = null);
  }

  Future<void> _initialize() async {
    final firstInitialization = !_ready;
    initializing = true;
    startupError = null;
    _emit();
    try {
      if (!_ready) {
        final languageVersion = _languageVersion;
        _preferences = await SharedPreferences.getInstance();
        await accessLines?.restore(_preferences!);
        await accessLines?.start();
        if (languageVersion == _languageVersion) {
          locale =
              _preferences!.getString('s86.locale') ?? platformDefaultLocale;
        }
        greenUp = _preferences!.getBool('s86.greenUp') ?? true;
        final theme = _preferences!.getString('s86.theme') ?? 'system';
        themeMode = ThemeMode.values.firstWhere(
          (e) => e.name == theme,
          orElse: () => ThemeMode.system,
        );
        final language = locale;
        final messages = await _loadMessages(language);
        if (language == locale) {
          _messages = messages.current;
          _fallback = messages.fallback;
          api.locale = language;
        }
        await api.restore();
        attribution?.start(api.deviceId);
      }
      if (!api.hasSession) await _anonymousLogin();
      loggedIn = api.isCustomer;
      try {
        await refreshConfiguration();
        if (tabs.isEmpty) await refreshConfiguration();
        if (loggedIn) await refreshUser();
      } on ApiException catch (error) {
        if (!error.sessionExpired) rethrow;
        await api.clearSession();
        _clearUser();
        await _anonymousLogin();
        await refreshConfiguration();
      }
      final home = tabs.indexWhere((t) => t['is_home'] == true);
      if (tabIndex >= tabs.length || (firstInitialization && home >= 0)) {
        tabIndex = home < 0 ? 0 : home;
      }
      _ready = true;
      if (firstInitialization) accessLines?.finishStartupSelection();
    } catch (error) {
      startupError = '$error';
    } finally {
      initializing = false;
      _emit();
    }
  }

  Future<int> _anonymousLogin() async {
    final requestOwner = api.sessionGeneration;
    final data = _map(
      await api.post('/violet/api/account/login', {
        'device_id': api.deviceId,
        'app_id': 1,
        'platform': 'h5',
      }),
    );
    _checkSessionOwner(requestOwner);
    if ('${data['user_id'] ?? ''}' != 'anonymous') {
      throw const ApiException('匿名启动返回的身份不正确');
    }
    final owner = await _installSession(data);
    _checkSessionOwner(owner);
    loggedIn = false;
    return owner;
  }

  Future<void> refreshConfiguration() async {
    final version = ++_configurationVersion;
    final language = locale;
    final generation = api.sessionGeneration;
    var base = api.apiBaseUrl;
    bool isCurrent() =>
        !_disposed &&
        version == _configurationVersion &&
        language == locale &&
        generation == api.sessionGeneration;
    bool unavailable(ApiException error) =>
        error.code == 20001 ||
        error.message.toLowerCase().contains('configuration not found');
    Future<Map<String, dynamic>> read() async {
      final data = _map(
        await api.get(
          '/violet/api/appconfiguration/schema',
          query: {'is_h5_app': 0},
        ),
      );
      if (data['tab_bar'] is! List || (data['tab_bar'] as List).isEmpty) {
        throw const ApiException('当前包名未配置应用页面', 20001);
      }
      return data;
    }

    Map<String, dynamic> data;
    try {
      data = await read();
    } on ApiException catch (error) {
      if (!isCurrent()) rethrow;
      if (base == api.apiBaseUrl) {
        if (!unavailable(error) || accessLines == null) rethrow;
        await accessLines!.reportConfigurationUnavailable(base);
      }
      if (!isCurrent() || base == api.apiBaseUrl) rethrow;
      base = api.apiBaseUrl;
      try {
        data = await read();
      } on ApiException catch (lastError) {
        if (isCurrent() && base == api.apiBaseUrl && unavailable(lastError)) {
          await accessLines?.reportConfigurationUnavailable(base);
        }
        rethrow;
      }
    }
    if (!isCurrent() || base != api.apiBaseUrl) return;
    schema = data;
    api.captchaApiKey = '${_map(data['h5_config'])['captcha_api_key'] ?? ''}';
    tabs = _maps(data['tab_bar']);
    if (tabIndex >= tabs.length) tabIndex = 0;
    accessLines?.reportConfigurationAvailable(base);
    _emit();
  }

  Future<void> refreshTabPage(
    int index, {
    required bool Function() isActive,
  }) async {
    if (!isActive() || index < 0 || index >= tabs.length) return;
    final entry = tabs[index];
    final rawPage = entry['page'];
    final page = _map(rawPage);
    String identifier(dynamic value) =>
        value is String || value is num ? '$value'.trim() : '';
    final id = identifier(entry['page_id']);
    final code = identifier(entry['page_code'] ?? entry['pageCode']);
    final router = page['router'];
    if (id.isEmpty && code.isEmpty && identifier(router) != '/tab') return;
    final version = _configurationVersion;
    final session = api.sessionGeneration, language = locale;

    dynamic response;
    try {
      response = await api.get(
        '/violet/api/appconfiguration/page',
        query: {
          'page_id': id.isNotEmpty
              ? id
              : code.isNotEmpty
              ? code
              : index,
        },
      );
    } on Exception {
      // 单页刷新失败时，继续使用当前配置。
      return;
    }
    if (_disposed ||
        version != _configurationVersion ||
        session != api.sessionGeneration ||
        language != locale ||
        index >= tabs.length ||
        !identical(tabs[index], entry) ||
        !identical(entry['page'], rawPage) ||
        identifier(entry['page_id']) != id ||
        identifier(entry['page_code'] ?? entry['pageCode']) != code ||
        !isActive() ||
        response is! Map ||
        (response.isNotEmpty &&
            !const {
              'nav',
              'cards',
              'card_items',
              'router',
              'link',
              'bg_color',
              'bg_image',
              'bg_image_dark',
            }.any(response.containsKey))) {
      return;
    }
    // H5 单页配置替换 pageConfig，底栏入口的路径仍由 schema 决定。
    tabs = [...tabs]
      ..[index] = {
        ...entry,
        'page': {..._map(response), 'router': router},
      };
    _emit();
  }

  Future<dynamic> _readWallet() =>
      api.get('/violet/api/finance/get/wallet/list');

  Map<String, dynamic> _walletForCurrentPlatform(dynamic data) {
    final value = _map(data);
    return {
      ...value,
      'TransAccount': _maps(value['TransAccount'])
          .where(
            (item) =>
                '${item['platform'] ?? ''}'.trim().toUpperCase() == platform,
          )
          .toList(),
    };
  }

  Future<void> refreshWallet({bool afterWrite = false}) async {
    if (_disposed || !loggedIn || !api.isCustomer) return;
    if (api.accountCalibrationPending) return _calibrateAccount();
    final generation = api.sessionGeneration;
    final line = api.accessLineGeneration;
    final pending = _walletRead;
    if (pending != null &&
        pending.generation == generation &&
        pending.line == line &&
        pending.version == _walletVersion) {
      await pending.result;
      if (afterWrite &&
          generation == api.sessionGeneration &&
          line == api.accessLineGeneration) {
        // The joined read may predate the write. Concurrent callers share one
        // follow-up that starts after it.
        await refreshWallet();
      }
      return;
    }
    final version = ++_walletVersion;
    late final Future<void> result;
    result = _refreshWallet(generation, line, version).whenComplete(() {
      if (identical(_walletRead?.result, result)) _walletRead = null;
    });
    _walletRead = (
      generation: generation,
      line: line,
      version: version,
      result: result,
    );
    await result;
  }

  Future<void> _refreshWallet(int generation, int line, int version) async {
    Map<String, dynamic> next;
    try {
      next = _walletForCurrentPlatform(await _readWallet());
    } on Exception {
      next = {};
    }
    if (_disposed ||
        !loggedIn ||
        generation != api.sessionGeneration ||
        line != api.accessLineGeneration ||
        version != _walletVersion) {
      return;
    }
    wallet = next;
    _emit();
  }

  Future<void> refreshUser({bool allowMissingAccount = false}) =>
      api.accountCalibrationPending
      ? _calibrateAccount()
      : _refreshUser(allowMissingAccount: allowMissingAccount);

  Future<void> _refreshUser({
    bool allowMissingAccount = false,
    int? calibrationLine,
    String? calibrationToken,
  }) async {
    if (!api.isCustomer) {
      _clearUser();
      _emit();
      return;
    }
    final generation = api.sessionGeneration;
    final version = ++_userVersion;
    final walletVersion = ++_walletVersion;
    final terminalVersion = _terminalStatusVersion;
    late final List<dynamic> result;
    try {
      result = await Future.wait([
        api.get('/violet/api/user/info'),
        api.get('/violet/api/transaction/accounts'),
        _readWallet(),
      ]);
    } catch (error) {
      if (version == _userVersion && generation == api.sessionGeneration) {
        // 财务数据查询失败后显示缺失，不能继续把上一帧金额当作当前值。
        account = _withoutFinancialValues(account);
        accounts = accounts.map(_withoutFinancialValues).toList();
        if (walletVersion == _walletVersion) wallet = {};
        refreshError = '$error';
        _emit();
      }
      rethrow;
    }
    if (_disposed ||
        generation != api.sessionGeneration ||
        (calibrationLine == null && version != _userVersion)) {
      return;
    }
    final accountData = _map(result[1]);
    final allAccounts = _maps(accountData['accounts']);
    final visibleAccounts = allAccounts
        .where(
          (item) =>
              '${item['platform'] ?? ''}'.trim().toUpperCase() == platform,
        )
        .toList();
    final current = visibleAccounts
        .where((item) => item['is_current'] == true)
        .toList();
    final expectedId = '${api.session['transaction_account'] ?? ''}';
    final expectedType = '${api.session['transaction_account_type'] ?? ''}';
    if (allowMissingAccount && allAccounts.isEmpty) {
      user = _withLatestTerminalStatus(_map(result[0]), terminalVersion);
      account = {};
      accounts = [];
      if (walletVersion == _walletVersion) {
        wallet = {..._map(result[2]), 'TransAccount': <Map<String, dynamic>>[]};
      }
      loggedIn = true;
      refreshError = null;
      _emit();
      return;
    }
    if (current.length != 1 ||
        (expectedId.isNotEmpty && '${current.single['id']}' != expectedId) ||
        (expectedType.isNotEmpty &&
            '${current.single['type']}' != expectedType)) {
      account = {};
      accounts = [];
      _walletVersion++;
      wallet = {};
      _emit();
      throw const ApiException('当前账户身份尚未同步，请重新登录');
    }
    if (calibrationLine != null) {
      final target = api.session;
      final customer = _map(result[0]);
      if ((customer['user_id'] != null &&
              '${customer['user_id']}' != api.userId) ||
          !_matchesRecoveryAccount(
            current.single,
            target,
            requireCurrent: true,
          ) ||
          _maps(
                _map(result[2])['TransAccount'],
              ).where((item) => _matchesRecoveryAccount(item, target)).length !=
              1 ||
          calibrationToken == null ||
          !await api.completeAccountCalibration(
            generation,
            calibrationLine,
            calibrationToken,
          )) {
        throw const ApiException('账户列表或钱包未能确认切换后的账户身份', -2);
      }
      if (_disposed ||
          generation != api.sessionGeneration ||
          calibrationLine != api.accessLineGeneration) {
        return;
      }
    }
    user = _withLatestTerminalStatus({
      ..._map(result[0]),
      if (calibrationLine != null)
        for (final entry in _savedUserFields.entries)
          if (entry.value.version > version) entry.key: entry.value.value,
    }, terminalVersion);
    accounts = visibleAccounts;
    final brief = _map(accountData['currency_account_brief']);
    account = {
      ...current.single,
      ...brief,
      if (calibrationLine != null)
        for (final key in ['id', 'type', 'platform', 'user_id', 'is_current'])
          if (current.single.containsKey(key)) key: current.single[key],
    };
    if (walletVersion == _walletVersion) {
      wallet = _walletForCurrentPlatform(result[2]);
    }
    loggedIn = true;
    refreshError = null;
    _emit();
  }

  bool _matchesRecoveryAccount(
    Map<String, dynamic> account,
    Map<String, dynamic> session, {
    bool requireCurrent = false,
  }) =>
      '${account['id']}' == '${session['transaction_account']}' &&
      '${account['type']}' == '${session['transaction_account_type']}' &&
      '${account['platform']}'.trim().toUpperCase() ==
          session['transaction_platform'] &&
      (!requireCurrent || account['is_current'] == true) &&
      (account['user_id'] == null ||
          '${account['user_id']}' == '${session['user_id']}');

  Future<void> _recoverServerAccount(
    Map<String, dynamic> response, {
    required bool deferCalibration,
  }) async {
    final token = response['token'];
    final userId = response['user_id'];
    final accountId = response['transaction_account'];
    final platform = '${response['transaction_platform'] ?? ''}'
        .trim()
        .toUpperCase();
    final type = int.tryParse(
      '${response['transaction_account_type'] ?? ''}'.trim(),
    );
    if (token is! String ||
        token.trim().isEmpty ||
        (userId is! String && userId is! int) ||
        '$userId'.trim().isEmpty ||
        userId == 'anonymous' ||
        (accountId is! String && accountId is! int) ||
        '$accountId'.trim().isEmpty ||
        !const ['GTS2', 'MT5'].contains(platform) ||
        (!const [0, 1, 3, 4].contains(type) &&
            (platform != 'MT5' || type != 2))) {
      const error = ApiException('服务未返回完整的切换账户身份，请重新登录', 401);
      await _sessionExpired(error);
      throw error;
    }
    final sameCustomer = '$userId'.trim() == api.userId;
    final installation = _installSession(
      {
        'token': token.trim(),
        'user_id': '$userId'.trim(),
        'transaction_account': '$accountId'.trim(),
        'transaction_account_type': type,
        'transaction_platform': platform,
      },
      preserveCustomer: true,
      calibrateAccount: true,
    );
    _clearUser();
    if (!sameCustomer) {
      schema = {};
      tabs = [];
    }
    loggedIn = api.isCustomer;
    _emit();
    try {
      await installation;
    } catch (error) {
      if (!api.hasSession) {
        _clearUser();
        startupError = '$error';
        _emit();
      }
      rethrow;
    }
    _emit();
    if (deferCalibration) {
      _scheduleAccountCalibration();
      if (!sameCustomer) await refreshConfiguration();
      return;
    }
    await _calibrateAccount();
    if (!sameCustomer) await refreshConfiguration();
  }

  Future<void> _calibrateAccount() {
    final generation = api.sessionGeneration, line = api.accessLineGeneration;
    final current = _accountCalibration;
    if (current != null &&
        current.generation == generation &&
        current.line == line) {
      return current.result;
    }
    _calibrationRetry?.cancel();
    _calibrationRetry = null;
    final task = _runAccountCalibration(generation, line);
    _accountCalibration = (generation: generation, line: line, result: task);
    return task.whenComplete(() {
      if (_accountCalibration?.result == task) _accountCalibration = null;
    });
  }

  void _scheduleAccountCalibration({bool immediate = false}) {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (_disposed ||
        !loggedIn ||
        !api.accountCalibrationPending ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed)) {
      return;
    }
    if (_calibrationRetry != null && !immediate) return;
    const delays = [2, 5, 15, 30, 60];
    if (!immediate && _calibrationAttempts >= delays.length) return;
    _calibrationRetry?.cancel();
    final generation = api.sessionGeneration, line = api.accessLineGeneration;
    final delay = immediate
        ? Duration.zero
        : Duration(seconds: delays[_calibrationAttempts++]);
    _calibrationRetry = Timer(delay, () {
      _calibrationRetry = null;
      if (generation == api.sessionGeneration &&
          line == api.accessLineGeneration &&
          api.accountCalibrationPending) {
        unawaited(_calibrateAccount().catchError((Object _) {}));
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _scheduleAccountCalibration(immediate: true);
      if (_returnedFromBackground) {
        _returnedFromBackground = false;
        unawaited(_refreshMt5TerminalStatus());
      }
    } else {
      if (state == AppLifecycleState.hidden ||
          state == AppLifecycleState.paused) {
        _returnedFromBackground = true;
      }
      _calibrationRetry?.cancel();
      _calibrationRetry = null;
    }
  }

  Future<void> _refreshMt5TerminalStatus() async {
    if (_disposed ||
        initializing ||
        !loggedIn ||
        platform != 'MT5' ||
        api.accountCalibrationPending) {
      return;
    }
    final owner = (
      api.sessionGeneration,
      api.accessLineGeneration,
      _userVersion,
    );
    if (_terminalStatusRead == owner) return;
    _terminalStatusRead = owner;
    try {
      final profile = _map(await api.get('/violet/api/user/info'));
      if (_disposed ||
          !loggedIn ||
          owner !=
              (api.sessionGeneration, api.accessLineGeneration, _userVersion) ||
          (profile['user_id'] != null &&
              '${profile['user_id']}' != api.userId)) {
        return;
      }
      final terminal = profile['mt5_terminal_customer'];
      if (terminal is! bool) return;
      _terminalStatusVersion++;
      if (terminal == user['mt5_terminal_customer']) return;
      user = {...user, 'mt5_terminal_customer': terminal};
      _emit();
    } catch (_) {
      // 回前台只校准入口标记，暂时读取失败时沿用现有资料。
    } finally {
      if (_terminalStatusRead == owner) _terminalStatusRead = null;
    }
  }

  Map<String, dynamic> _withLatestTerminalStatus(
    Map<String, dynamic> profile,
    int version,
  ) => version == _terminalStatusVersion
      ? profile
      : {...profile, 'mt5_terminal_customer': user['mt5_terminal_customer']};

  Future<void> _runAccountCalibration(int generation, int line) async {
    bool isCurrent() =>
        !_disposed &&
        generation == api.sessionGeneration &&
        line == api.accessLineGeneration;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (!isCurrent()) throw const ApiException('账户或线路已再次切换', -2);
      if (!api.accountCalibrationPending) return;
      final target = api.session;
      final credential = api.token;
      Gts2TradeSession? recovery;
      try {
        if (platform == 'GTS2') {
          // 复用正式行情的 current、Ticket 和 auth.refresh 确认，避免信任旧连接。
          recovery = Gts2TradeSession(
            this,
            connectTransport: gts2RecoveryTransport,
          );
          await recovery.watchAccountMetrics();
        } else if (platform == 'MT5') {
          await mt5Market.verifyAccountConnection();
          final current = _map(
            await api.get('/violet/api/transaction/accounts/current'),
          );
          if (!_matchesRecoveryAccount(current, target, requireCurrent: true)) {
            throw const ApiException('当前交易账户与切换响应不一致', -2);
          }
        } else {
          throw const ApiException('无法确认切换后的交易平台', -2);
        }
        if (!isCurrent()) throw const ApiException('账户或线路已再次切换', -2);
        await _refreshUser(calibrationLine: line, calibrationToken: credential);
        if (!isCurrent() || api.accountCalibrationPending) {
          throw const ApiException('账户同步结果已失效，请稍后重试', -2);
        }
        _calibrationAttempts = 0;
        return;
      } catch (error) {
        if (!isCurrent()) rethrow;
        if (attempt == 1) {
          refreshError = '$error';
          _emit();
          _scheduleAccountCalibration();
          rethrow;
        }
      } finally {
        recovery?.dispose();
      }
    }
  }

  /// 资料保存成功后更新当前客户，避免保存前发起的读取覆盖已确认的文案。
  void applySavedProfileText(String field, String value) =>
      applySavedUserFields({field: value});

  /// Apply fields confirmed by a successful write for the current customer.
  void applySavedUserFields(Map<String, dynamic> fields) {
    if (_disposed || !loggedIn) return;
    final version = ++_userVersion;
    for (final entry in fields.entries) {
      _savedUserFields[entry.key] = (version: version, value: entry.value);
    }
    user = {...user, ...fields};
    _emit();
  }

  /// 页面传入的密码已按 api.hashPassword 加密，此处不进行二次加密。
  Future<void> login(Map<String, dynamic> payload) async {
    final owner = api.sessionGeneration, line = api.accessLineGeneration;
    final data = _map(
      await api.post('/violet/api/account/login', {
        ...payload,
        'device_id': api.deviceId,
        'app_id': 1,
        'platform': 'h5',
      }),
    );
    if (_disposed ||
        api.sessionGeneration != owner ||
        api.accessLineGeneration != line) {
      throw const ApiException('账户或线路已切换，旧登录结果已失效', -2);
    }
    await _establishCustomerSession(data, loginLine: line);
  }

  Future<void> adoptRegistrationSession(Map<String, dynamic> data) =>
      _establishCustomerSession(data, registration: true);

  Future<void> _establishCustomerSession(
    Map<String, dynamic> data, {
    bool registration = false,
    int? loginLine,
  }) async {
    if (data['need_select_account'] == true) {
      throw const AccountLoginRequired();
    }
    if (!registration) {
      final status = switch (data['user_status']) {
        final num value => value,
        final String value => int.tryParse(value.trim()),
        _ => null,
      };
      if (status == 4) throw ApiException(t('account_reviewing'));
      if (const {1, 2, 3, 5}.contains(status)) {
        throw ApiException(t('account_not_exist'));
      }
    }
    if ('${data['user_id'] ?? ''}' == 'anonymous') {
      throw const ApiException('登录未建立客户身份');
    }
    final loginGeneration = await _installSession(data);
    bool ownsLogin() =>
        !_disposed &&
        api.sessionGeneration == loginGeneration &&
        api.userId == '${data['user_id']}';
    void checkOwner() {
      if (!ownsLogin() ||
          (loginLine != null && api.accessLineGeneration != loginLine)) {
        throw const ApiException('账户或线路已切换，旧登录结果已失效', -2);
      }
    }

    try {
      checkOwner();
      _clearUser();
      loggedIn = registration && api.isCustomer;
      _emit();
      await refreshConfiguration();
      checkOwner();
      await refreshUser(allowMissingAccount: registration);
      checkOwner();
      if (!loggedIn) throw const ApiException('登录资料尚未确认，请重试', -2);
      startupError = null;
      _emit();
    } catch (_) {
      if (!registration && ownsLogin()) {
        final cleared = api.clearSession();
        final guestGeneration = api.sessionGeneration;
        _clearUser();
        schema = {};
        tabs = [];
        initializing = true;
        startupError = null;
        final recovery = _restoreGuest(
          cleared,
          guestGeneration,
        ).then<void>((_) {});
        _guestRecovery = recovery;
        _emit();
        try {
          await recovery;
        } finally {
          if (identical(_guestRecovery, recovery)) _guestRecovery = null;
        }
      }
      rethrow;
    }
  }

  Future<void> switchAccount(Map<String, dynamic> selected) async {
    if (!loggedIn) throw const ApiException('请先登录');
    final owner = api.sessionGeneration;
    final result = _map(
      await api.post('/violet/api/transaction/accounts/switch', {
        'account': selected,
        'app_id': 1,
        'platform': 'h5',
        'login_type': 0,
      }),
    );
    _checkSessionOwner(owner);
    final switched = await _installSession({
      ...result,
      'user_id': result['user_id'] ?? api.userId,
      'transaction_account': result['transaction_account'] ?? selected['id'],
      'transaction_account_type':
          result['transaction_account_type'] ?? selected['type'],
      'transaction_platform':
          result['transaction_platform'] ?? selected['platform'],
    }, preserveCustomer: true);
    _checkSessionOwner(switched);
    _clearUser();
    loggedIn = true;
    _emit();
    _checkSessionOwner(switched);
    await refreshUser();
    _checkSessionOwner(switched);
    await refreshConfiguration();
    _checkSessionOwner(switched);
  }

  Future<void> logout() async {
    final owner = api.sessionGeneration;
    try {
      if (loggedIn) await api.post('/violet/api/user/logout', {});
      _checkSessionOwner(owner);
    } finally {
      if (!_disposed && api.sessionGeneration == owner) {
        final clearing = api.clearSession();
        final guestOwner = api.sessionGeneration;
        await clearing;
        _checkSessionOwner(guestOwner);
        _clearUser();
        _emit();
        _checkSessionOwner(guestOwner);
        final restored = await _anonymousLogin();
        _checkSessionOwner(restored);
        await refreshConfiguration();
        _checkSessionOwner(restored);
      }
    }
  }

  void _checkSessionOwner(int owner) {
    if (_disposed || api.sessionGeneration != owner) {
      throw const ApiException('账户已切换，旧请求结果已失效', -2);
    }
  }

  Future<void> changeLanguage(String value) async {
    // Selecting the current language also supersedes an in-flight selection.
    final version = ++_languageVersion;
    if (value == locale) return;
    final messages = await _loadMessages(value);
    if (_disposed || version != _languageVersion) return;
    _messages = messages.current;
    _fallback = messages.fallback;
    locale = value;
    api.locale = value;
    Future<void> persist() async {
      if (!_disposed && locale == value) {
        await _preferences?.setString('s86.locale', value);
      }
    }

    final pending = _languageWrite;
    final write = pending == null
        ? persist()
        : pending.catchError((Object _) {}).then((_) => persist());
    _languageWrite = write;
    _emit();
    try {
      await write;
    } finally {
      if (identical(_languageWrite, write)) _languageWrite = null;
    }
    if (!_disposed && locale == value) await refreshConfiguration();
  }

  Future<void> setTheme(ThemeMode value) async {
    themeMode = value;
    _emit();
    await _preferences?.setString('s86.theme', value.name);
  }

  Future<void> setGreenUp(bool value) async {
    greenUp = value;
    _emit();
    await _preferences?.setBool('s86.greenUp', value);
  }

  void selectTab(int value, {int? pageTab}) {
    if (value < 0 || value >= tabs.length) return;
    tabIndex = value;
    _requestedPageTab = pageTab == null
        ? null
        : (index: pageTab, token: Object());
    _emit();
  }

  Future<({Map<String, dynamic> current, Map<String, dynamic> fallback})>
  _loadMessages(String value) async {
    final fallback = _map(
      jsonDecode(
        await rootBundle.loadString(
          'packages/s86_app/assets/locales/zh-CN.json',
        ),
      ),
    );
    Map<String, dynamic> messages;
    try {
      messages = _map(
        jsonDecode(
          await rootBundle.loadString(
            'packages/s86_app/assets/locales/$value.json',
          ),
        ),
      );
    } catch (_) {
      messages = fallback;
    }
    if (!messages.containsKey('agentRebate')) {
      final english = _map(
        jsonDecode(
          await rootBundle.loadString(
            'packages/s86_app/assets/locales/en-US.json',
          ),
        ),
      );
      messages = {...messages, 'agentRebate': english['agentRebate']};
    }
    return (current: messages, fallback: fallback);
  }

  dynamic _translation(Map<String, dynamic> messages, String key) {
    if (messages.containsKey(key)) return messages[key];
    dynamic value = messages;
    for (final segment in key.split('.')) {
      if (value is! Map || !value.containsKey(segment)) return null;
      value = value[segment];
    }
    return value;
  }

  /// 优先用当前语言已有的同义文案，再沿用通常的翻译回退。
  String tPreferLocale(String key, String alternative) =>
      _messages.isEmpty || _translation(_messages, key) != null
      ? t(key)
      : t(alternative);

  String t(String key, {Map<String, Object>? args}) {
    var result =
        '${_translation(_messages, key) ?? _translation(_fallback, key) ?? key}';
    args?.forEach((key, value) {
      result = result.replaceAll('{$key}', '$value');
    });
    return result.replaceAll("{'@'}", '@');
  }

  Future<void> _sessionExpired(ApiException error) {
    if (_disposed || !api.isCustomer) return Future.value();
    if (error.code == 110016 && !_signedOutElsewhere) {
      _signedOutElsewhere = true;
      _emit();
    }
    final recovering = _guestRecovery;
    if (recovering != null) return recovering;
    refreshError = error.message;
    if (initializing || _disposed) return Future.value();
    final cleared = api.clearSession();
    final owner = api.sessionGeneration;
    _clearUser();
    schema = {};
    tabs = [];
    initializing = true;
    startupError = null;
    final task = _restoreGuest(cleared, owner).then((restored) {
      if (restored && !_disposed) onGuestSessionRestored?.call(error);
    });
    _guestRecovery = task;
    _emit();
    return task.whenComplete(() {
      if (identical(_guestRecovery, task)) _guestRecovery = null;
    });
  }

  Future<bool> acknowledgeSignedOutElsewhere() async {
    if (!_signedOutElsewhere) return false;
    await (_guestRecovery ?? _initialization);
    if (_disposed || !_signedOutElsewhere) return false;
    _signedOutElsewhere = false;
    _emit();
    return !loggedIn;
  }

  Future<bool> _restoreGuest(Future<void> cleared, int owner) async {
    try {
      await cleared;
      if (_disposed || owner != api.sessionGeneration) return false;
      await _anonymousLogin();
      if (_disposed || api.isCustomer) return false;
      await refreshConfiguration();
      if (_disposed || api.isCustomer) return false;
      _ready = true;
      return tabs.isNotEmpty;
    } catch (error) {
      if (!_disposed && !api.isCustomer) startupError = '$error';
      return false;
    } finally {
      if (!_disposed) {
        initializing = false;
        _emit();
      }
    }
  }

  void _clearUser() {
    _calibrationRetry?.cancel();
    _calibrationRetry = null;
    _calibrationAttempts = 0;
    _userVersion++;
    _savedUserFields.clear();
    _walletVersion++;
    _configurationVersion++;
    user = {};
    account = {};
    wallet = {};
    accounts = [];
    loggedIn = false;
  }

  Future<int> _installSession(
    Map<String, dynamic> data, {
    bool preserveCustomer = false,
    bool calibrateAccount = false,
  }) async {
    try {
      return await api.installSession(
        data,
        preserveCustomer: preserveCustomer,
        calibrateAccount: calibrateAccount,
      );
    } catch (_) {
      // 保存失败仍保留原身份；通知页面重建该身份已失效的在途连接。
      _emit();
      rethrow;
    }
  }

  void _emit() {
    if (_disposed) return;
    mt5Market.identityChanged();
    notifyListeners();
  }

  void _accessLineChanged() {
    final lines = accessLines!, current = lines.current;
    final endpoints = (current.api, current.h5, current.webSocketUrl);
    final recovered = lines.recoveryRevision != _lineRecoveryRevision;
    _lineRecoveryRevision = lines.recoveryRevision;
    if (_lineEndpoints == endpoints && !recovered) return;
    _lineEndpoints = endpoints;
    api.useAccessLine(current);
    _emit();
    _scheduleAccountCalibration(immediate: true);
    if (_initialization == null && startupError != null) {
      unawaited(initialize(force: true));
    }
  }

  Mt5MarketIdentity? _mt5Identity() {
    if (realtimeSuspended || platform != 'MT5' || !api.hasSession) return null;
    final uri = Uri.tryParse(marketWebSocketUrl);
    if (uri == null ||
        !uri.isScheme('wss') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment) {
      return null;
    }
    return (
      uri: uri.replace(
        queryParameters: {
          ...uri.queryParametersAll,
          'token': api.token,
          'X-Request-Id': api.deviceId,
          'Content-Type': 'application/x-www-form-urlencoded',
          'x-pkg-name': runtime.packageName,
          'x-language': api.languageHeader,
        },
      ),
      generation: api.sessionGeneration,
      customer: api.isCustomer,
    );
  }

  bool matchesMt5PrivateFrame(Map<String, dynamic> frame) {
    if (_disposed || platform != 'MT5' || !api.isCustomer) return false;
    final data = _map(frame['data']);
    final userId = data['user_id'] ?? data['userId'];
    final accountId = data['account_id'] ?? data['accountId'];
    final accountType = data['account_type'] ?? data['accountType'];
    return (userId == null || '$userId' == api.userId) &&
        (accountId == null ||
            '$accountId' == '${session['transaction_account']}') &&
        (accountType == null ||
            '$accountType' == '${session['transaction_account_type']}');
  }

  _Mt5AccountOwner get _mt5AccountOwner => (
    base: api.apiBaseUrl,
    generation: api.sessionGeneration,
    id: '${session['transaction_account']}',
    type: '${session['transaction_account_type']}',
  );

  void _onMt5PrivateFrame(Map<String, dynamic> frame) {
    if (!_ready ||
        !matchesMt5PrivateFrame(frame) ||
        api.accountCalibrationPending) {
      return;
    }
    final owner = _mt5AccountOwner;
    if (frame['type'] == 'ACCOUNT_CHANGE') {
      final data = _map(frame['data']);
      final balance = num.tryParse('${data['balance']}');
      if (balance == null ||
          !balance.isFinite ||
          balance == num.tryParse('${account['balance']}')) {
        return;
      }
      _mt5BalanceTarget = (owner: owner, balance: balance, remaining: 3);
    }
    _mt5AccountQueued = owner;
    if (_mt5AccountRefreshing) return;
    _mt5AccountRefresh?.cancel();
    _mt5AccountRefresh = Timer(
      const Duration(milliseconds: 300),
      _refreshMt5Account,
    );
  }

  Future<void> _refreshMt5Account() async {
    _mt5AccountRefreshing = true;
    try {
      while (_mt5AccountQueued != null) {
        final owner = _mt5AccountQueued;
        _mt5AccountQueued = null;
        if (!matchesMt5PrivateFrame(const {}) ||
            api.accountCalibrationPending ||
            owner != _mt5AccountOwner) {
          continue;
        }
        try {
          await refreshUser();
        } catch (_) {
          // 下一条私有推送、重连或用户主动刷新可重新建立基线。
        }
      }
    } finally {
      _mt5AccountRefreshing = false;
    }
    final target = _mt5BalanceTarget;
    if (target == null) return;
    if (_disposed ||
        target.owner != _mt5AccountOwner ||
        target.balance == num.tryParse('${account['balance']}') ||
        target.remaining == 0 ||
        api.accountCalibrationPending) {
      _mt5BalanceTarget = null;
      return;
    }
    _mt5BalanceTarget = (
      owner: target.owner,
      balance: target.balance,
      remaining: target.remaining - 1,
    );
    _mt5AccountQueued = target.owner;
    _mt5AccountRefresh = Timer(const Duration(seconds: 1), _refreshMt5Account);
  }

  static Map<String, dynamic> _map(dynamic value) =>
      value is Map ? Map<String, dynamic>.from(value) : {};
  static Map<String, dynamic> _withoutFinancialValues(
    Map<String, dynamic> value,
  ) => {
    ...value,
    for (final key in [
      'balance',
      'equity',
      'float_profit',
      'profit',
      'margin_used',
      'margin_free',
      'margin_level',
    ])
      key: null,
  };
  static List<Map<String, dynamic>> _maps(dynamic value) => value is List
      ? value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
      : [];
  @override
  void dispose() {
    _disposed = true;
    if (_observingLifecycle) WidgetsBinding.instance.removeObserver(this);
    _calibrationRetry?.cancel();
    _mt5AccountRefresh?.cancel();
    _mt5AccountQueued = null;
    _mt5BalanceTarget = null;
    unawaited(_mt5PrivateFrames.cancel());
    accessLines?.dispose();
    mt5Market.dispose();
    api.close();
    super.dispose();
  }
}
