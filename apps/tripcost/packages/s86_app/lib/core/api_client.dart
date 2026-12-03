import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'access_lines.dart' show AccessLine, AccessLineOutcome, AccessLines;
import 'runtime_config.dart';
import 'secure_storage.dart';

const _customerEpochKey = '_s86_customer_session_epoch';
const _calibrationPendingKey = '_s86_account_calibration_pending';
final _customerEpochPattern = RegExp(r'^[0-9a-f]{32}$');

String _newCustomerEpoch() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class ApiException implements Exception {
  const ApiException(this.message, [this.code, this.data])
    : outcomeUnknown = false;
  const ApiException.unknownOutcome(this.message, [this.code, this.data])
    : outcomeUnknown = true;
  final String message;
  final int? code;
  final dynamic data;
  final bool outcomeUnknown;
  bool get sessionExpired =>
      !outcomeUnknown && (code == 401 || code == 402 || code == 110016);
  @override
  String toString() => message;
}

class ApiConnectionException extends ApiException {
  const ApiConnectionException(super.message);
  const ApiConnectionException.unknownOutcome(super.message)
    : super.unknownOutcome();
}

/// 会话仅由此处管理。交易和资金写请求始终只发送一次。
class ApiClient {
  ApiClient(
    this.runtime, {
    http.Client? client,
    Future<bool> Function(String key, String value)? persistSession,
    String? clientTimezone,
  }) : clientTimezone = _validTimezone(clientTimezone)
           ? clientTimezone!
           : runtime.clientTimezone,
       _client = client ?? http.Client(),
       _persistSession = persistSession;
  final RuntimeConfig runtime;
  final String clientTimezone;
  final http.Client _client;
  final Future<bool> Function(String key, String value)? _persistSession;
  final _credentials = s86SecureStorage('session');
  SharedPreferences? _preferences;
  Map<String, dynamic> _session = {};
  int _generation = 0;
  int? _installing;
  Future<void>? _sessionWrites;
  ({int generation, int line, String token, Future<bool> result})? _renewal;
  bool _accountCalibrationPending = false;
  String _customerSessionEpoch = '';
  String _deviceId = '';
  String? _anonymousPlatform;
  String locale = 'zh-CN';
  String captchaApiKey = '';
  FutureOr<void> Function(ApiException error)? onSessionExpired;
  void Function()? onTokenRenewed;
  Future<void> Function(
    Map<String, dynamic> identity, {
    required bool deferCalibration,
  })?
  onAccountSwitched;
  AccessLines? accessLineMonitor;
  bool _closed = false;
  AccessLine? _accessLine;
  int _lineGeneration = 0;

  String get apiBaseUrl => _accessLine?.api.toString() ?? runtime.apiBaseUrl;
  int get accessLineGeneration => _lineGeneration;

  void useAccessLine(AccessLine line) {
    if (apiBaseUrl != line.api.toString()) ++_lineGeneration;
    _accessLine = line;
  }

  Map<String, dynamic> get session => Map.unmodifiable(_session);
  String get token => '${_session['token'] ?? ''}';
  String get userId => '${_session['user_id'] ?? ''}';
  String get deviceId => _deviceId;
  int get sessionGeneration => _generation;
  String get customerSessionEpoch => _customerSessionEpoch;
  String get platform {
    final explicit = _knownPlatform(_session['transaction_platform']);
    if (explicit != null) return explicit;
    return userId == 'anonymous' ? (_anonymousPlatform ?? 'MT5') : '';
  }

  bool get hasSession => token.isNotEmpty && userId.isNotEmpty;
  bool get isCustomer => hasSession && userId != 'anonymous';
  bool get accountCalibrationPending => _accountCalibrationPending;

  static bool _validTimezone(String? value) =>
      value != null && RegExp(r'^[A-Za-z0-9_+./:-]{1,80}$').hasMatch(value);
  String get _storagePrefix =>
      's86.${sha256.convert(utf8.encode('${runtime.apiBaseUrl}|${runtime.packageName}')).toString().substring(0, 16)}';
  String get languageHeader => locale == 'zh-CN'
      ? 'zh-Hans'
      : locale == 'zh-TW'
      ? 'zh-Hant'
      : locale;

  Future<void> restore() async {
    final owner = _generation;
    final pending = _sessionWrites;
    if (pending != null) await pending;
    _preferences = await SharedPreferences.getInstance();
    _anonymousPlatform = _knownPlatform(
      _preferences!.getString('$_storagePrefix.anonymousPlatform'),
    );
    _deviceId = _preferences!.getString('$_storagePrefix.deviceId') ?? '';
    if (_deviceId.isEmpty) {
      final random = Random.secure();
      _deviceId = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      await _preferences!.setString('$_storagePrefix.deviceId', _deviceId);
    }
    if (owner != _generation) return;
    final key = '$_storagePrefix.session';
    final raw = await _credentials.read(key: key);
    if (owner != _generation || _closed) return;
    if (raw != null) {
      Map<String, dynamic> value;
      try {
        value = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      } catch (_) {
        await _serializeSessionWrite(() async {
          if (owner == _generation && !_closed) {
            await _credentials.delete(key: key);
          }
        });
        return;
      }
      if (value['token'] is String && value['user_id'] is String) {
        final savedEpoch = value.remove(_customerEpochKey);
        final pending = value.remove(_calibrationPendingKey) == true;
        value.remove('customer_session_epoch');
        final validEpoch =
            savedEpoch is String && _customerEpochPattern.hasMatch(savedEpoch);
        final epoch = validEpoch ? savedEpoch : _newCustomerEpoch();
        _session = value;
        _customerSessionEpoch = epoch;
        _accountCalibrationPending = pending;
        if (!validEpoch) {
          try {
            await _saveSession(value, epoch, owner, pending: pending);
          } catch (_) {
            // 升级存储失败时仍保留已恢复的会话。
          }
        }
      }
    }
  }

  Future<int> installSession(
    Map<String, dynamic> value, {
    bool preserveCustomer = false,
    bool calibrateAccount = false,
  }) async {
    if (value['token'] is! String ||
        '${value['token']}'.isEmpty ||
        '${value['user_id'] ?? ''}'.isEmpty) {
      throw const ApiException('登录响应缺少有效身份');
    }
    // 先撤销旧在途请求，但只有持久化成功才能发布新身份。
    final installation = ++_generation;
    _installing = installation;
    if (calibrateAccount) _accountCalibrationPending = true;
    final next = Map<String, dynamic>.from(value)
      ..remove(_customerEpochKey)
      ..remove(_calibrationPendingKey)
      ..remove('customer_session_epoch');
    final epoch =
        preserveCustomer &&
            isCustomer &&
            '${next['user_id']}' == userId &&
            _customerSessionEpoch.isNotEmpty
        ? _customerSessionEpoch
        : _newCustomerEpoch();
    if ('${next['user_id']}' == 'anonymous') {
      // 与原 H5 一致：接口明确值、匿名专属缓存、MT5；客户不会继承此值。
      final anonymousPlatform =
          _knownPlatform(next['transaction_platform']) ??
          _anonymousPlatform ??
          'MT5';
      next['transaction_platform'] = anonymousPlatform;
    }
    final bool saved;
    try {
      saved = await _saveSession(
        next,
        epoch,
        installation,
        pending: calibrateAccount,
      );
    } catch (_) {
      if (calibrateAccount && installation == _generation) await clearSession();
      rethrow;
    } finally {
      if (_installing == installation) _installing = null;
    }
    if (installation != _generation) {
      throw const ApiException('登录期间账户已改变，迟到身份未安装', -2);
    }
    if (!saved) {
      if (calibrateAccount) {
        await clearSession();
        throw const ApiException('无法保存切换后的账户，请重新登录', -3);
      }
      _generation++;
      throw const ApiException('无法保存登录身份，原会话已保留，请检查设备存储后重试', -3);
    }
    _session = next;
    _customerSessionEpoch = epoch;
    _accountCalibrationPending = calibrateAccount;
    final installedGeneration = ++_generation;
    if ('${next['user_id']}' == 'anonymous') {
      _anonymousPlatform = '${next['transaction_platform']}';
      await _preferences!.setString(
        '$_storagePrefix.anonymousPlatform',
        _anonymousPlatform!,
      );
    }
    return installedGeneration;
  }

  Future<void> clearSession() async {
    ++_generation;
    _installing = null;
    _customerSessionEpoch = _newCustomerEpoch();
    _session = {};
    _accountCalibrationPending = false;
    await _serializeSessionWrite(
      () => _credentials.delete(key: '$_storagePrefix.session'),
    );
  }

  Future<T> _serializeSessionWrite<T>(Future<T> Function() operation) {
    final pending = _sessionWrites;
    final result = pending == null
        ? Future<T>.sync(operation)
        : pending.then((_) => operation());
    late final Future<void> tail;
    tail = result
        .then<void>((_) {}, onError: (Object _, StackTrace _) {})
        .whenComplete(() {
          if (identical(_sessionWrites, tail)) _sessionWrites = null;
        });
    _sessionWrites = tail;
    return result;
  }

  Future<bool> _saveSession(
    Map<String, dynamic> value,
    String epoch,
    int generation, {
    bool pending = false,
  }) {
    return _serializeSessionWrite(() async {
      if (generation != _generation) return false;
      _preferences ??= await SharedPreferences.getInstance();
      if (generation != _generation) return false;
      return _persistSessionData(value, epoch, pending: pending);
    });
  }

  Future<bool> _persistSessionData(
    Map<String, dynamic> value,
    String epoch, {
    required bool pending,
  }) async {
    final key = '$_storagePrefix.session';
    final json = jsonEncode({
      ...value,
      _customerEpochKey: epoch,
      if (pending) _calibrationPendingKey: true,
    });
    final persist = _persistSession;
    if (persist != null) return persist(key, json);
    await _credentials.write(key: key, value: json);
    return true;
  }

  Future<bool> completeAccountCalibration(
    int generation,
    int line,
    String credential,
  ) => _serializeSessionWrite(() async {
    if (!_accountCalibrationPending ||
        generation != _generation ||
        line != _lineGeneration ||
        credential != token) {
      return false;
    }
    final saved = await _persistSessionData(
      _session,
      _customerSessionEpoch,
      pending: false,
    );
    if (!saved || generation != _generation) return false;
    if (line != _lineGeneration) {
      await _persistSessionData(_session, _customerSessionEpoch, pending: true);
      return false;
    }
    _accountCalibrationPending = false;
    return true;
  });

  Future<bool> _renewToken(
    String replacement,
    int generation,
    int line,
    String sent,
  ) async {
    if (generation != _generation || line != _lineGeneration || sent.isEmpty) {
      return false;
    }
    if (sent != token) return token.isNotEmpty;
    if (!_validTokenReplacement(replacement) || replacement == sent) {
      return false;
    }
    final existing = _renewal;
    if (existing != null &&
        existing.generation == generation &&
        existing.line == line &&
        existing.token == sent) {
      return existing.result;
    }
    final result = _serializeSessionWrite(() async {
      if (generation != _generation ||
          line != _lineGeneration ||
          token != sent) {
        return false;
      }
      final next = {..._session, 'token': replacement};
      if (!await _persistSessionData(
            next,
            _customerSessionEpoch,
            pending: _accountCalibrationPending,
          ) ||
          generation != _generation ||
          token != sent) {
        return false;
      }
      if (line != _lineGeneration) {
        await _persistSessionData(
          _session,
          _customerSessionEpoch,
          pending: _accountCalibrationPending,
        );
        return false;
      }
      _session = next;
      onTokenRenewed?.call();
      return true;
    });
    _renewal = (
      generation: generation,
      line: line,
      token: sent,
      result: result,
    );
    try {
      return await result;
    } finally {
      if (_renewal?.result == result) _renewal = null;
    }
  }

  static bool _validTokenReplacement(String value) =>
      value.trim().isNotEmpty && !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value);

  Future<bool> renewTokenFromTrustedChild(
    String replacement, {
    required String sentToken,
    required String expectedUserId,
    required String expectedCustomerEpoch,
    required String expectedDeviceId,
    required String expectedPackageName,
    required int expectedGeneration,
    required int expectedLineGeneration,
  }) async {
    bool expectedIdentity() =>
        !_closed &&
        _installing == null &&
        isCustomer &&
        expectedUserId == userId &&
        expectedCustomerEpoch == customerSessionEpoch &&
        expectedDeviceId == deviceId &&
        expectedPackageName == runtime.packageName &&
        expectedGeneration == _generation &&
        expectedLineGeneration == _lineGeneration;
    if (!expectedIdentity() ||
        token != sentToken ||
        !_validTokenReplacement(replacement)) {
      return false;
    }
    if (replacement == sentToken) return true;
    return await _renewToken(
          replacement,
          expectedGeneration,
          expectedLineGeneration,
          sentToken,
        ) &&
        expectedIdentity() &&
        token == replacement;
  }

  String hashPassword(String password) => Hmac(
    sha256,
    utf8.encode(runtime.passwordSecret),
  ).convert(utf8.encode(password)).toString();

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) =>
      _request('GET', path, query: query);

  /// 首页未读是可选读取。鉴权失败只影响该功能的显示状态。
  Future<dynamic> getInboxNavigation() => _request(
    'GET',
    '/violet/api/notification/inbox/navigation',
    inboxNavigation: true,
  );
  Future<dynamic> post(String path, Map<String, dynamic> body) =>
      _request('POST', path, body: body);
  Future<dynamic> postRegistration(
    String path,
    Map<String, dynamic> body, {
    required String registerToken,
  }) {
    if (![
          '/violet/api/register/materials',
          '/violet/api/register/step',
        ].contains(path) ||
        registerToken.trim().isEmpty) {
      throw const ApiException('注册材料请求缺少有效的专用凭证或路径');
    }
    return _request('POST', path, body: body, registerToken: registerToken);
  }

  Future<dynamic> put(String path, Map<String, dynamic> body) =>
      _request('PUT', path, body: body);
  Future<dynamic> delete(String path, {Map<String, dynamic>? body}) =>
      _request('DELETE', path, body: body);

  Future<dynamic> _request(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? body,
    String? registerToken,
    bool inboxNavigation = false,
    bool authRetried = false,
    String? replayBody,
  }) async {
    if (_closed) throw const ApiException('网络连接已关闭');
    final owner = _generation;
    final lineGeneration = _lineGeneration;
    final sentToken = token,
        sentUser = userId,
        sentEpoch = customerSessionEpoch;
    final base = apiBaseUrl;
    final baseUri = Uri.parse(base);
    final parsed = Uri.parse(path);
    final isPublicCaptcha = parsed.path.startsWith('/captcha/api/v1/public/');
    const loginPath = '/violet/api/account/login';
    final isLogin = parsed.path == loginPath;
    final isLogout = parsed.path == '/violet/api/user/logout';
    final userScoped = const [
      '/violet/api/user/',
      '/violet/api/register/',
      '/violet/api/account/',
      '/violet/api/taskcenter/agent/',
    ].any(parsed.path.startsWith);
    bool sameCustomer() =>
        sentUser.isNotEmpty &&
        sentUser == userId &&
        sentEpoch == customerSessionEpoch &&
        _installing == null &&
        !_closed;
    if (!isPublicCaptcha && _installing != null) {
      throw const ApiException('账户正在切换，请稍后重试', -2);
    }
    if (_accountCalibrationPending &&
        method != 'GET' &&
        !userScoped &&
        !isPublicCaptcha &&
        !(method == 'POST' &&
            isCustomer &&
            platform == 'GTS2' &&
            parsed.path == '/violet/api/transaction/orders/delete') &&
        parsed.path != '/violet/quotepush/ws-ticket' &&
        parsed.path != '/violet/api/transaction/accounts/switch') {
      throw const ApiException('账户正在同步，请稍后重试', -2);
    }
    if (isPublicCaptcha && captchaApiKey.isEmpty) {
      throw const ApiException('图形验证配置尚未加载，请刷新页面后重试');
    }
    final uri = (parsed.hasAuthority
        ? parsed
        : Uri.parse('$base${path.startsWith('/') ? '' : '/'}$path'));
    if (uri.scheme != 'https' ||
        uri.origin != baseUri.origin ||
        uri.userInfo.isNotEmpty ||
        (baseUri.path.isNotEmpty && !uri.path.startsWith('${baseUri.path}/'))) {
      throw const ApiException('请求地址不属于当前服务环境');
    }
    final resolved = query == null
        ? uri
        : uri.replace(
            queryParameters: {
              ...uri.queryParameters,
              for (final entry in query.entries)
                if (entry.value != null)
                  entry.key: entry.value is List
                      ? (entry.value as List).map((e) => '$e').toList()
                      : '${entry.value}',
            },
          );
    final abort = Completer<void>();
    final request =
        http.AbortableRequest(method, resolved, abortTrigger: abort.future)
          ..followRedirects = false
          ..headers.addAll({
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'x-request-id': _deviceId,
            'x-language': languageHeader,
            'x-platform': 'h5',
            'x-pkg-name': runtime.packageName,
            'X-Client-Timezone': clientTimezone,
            if (sentToken.isNotEmpty && !isPublicCaptcha)
              'Authorization': sentToken,
            if (isPublicCaptcha) 'X-API-Key': captchaApiKey,
            'RegisterToken': ?registerToken,
          });
    final encoded = replayBody ?? (body == null ? null : jsonEncode(body));
    if (encoded != null) request.body = encoded;
    Future<dynamic> replay() => _request(
      method,
      path,
      query: resolved.queryParametersAll,
      authRetried: true,
      replayBody: encoded,
    );
    final finishLine = accessLineMonitor?.trackRequest(base);
    try {
      final timeout = Duration(
        seconds:
            parsed.path == '/violet/api/register/start' ||
                parsed.path == '/violet/api/register/step'
            ? 120
            : 60,
      );
      final response =
          await (() async {
            return http.Response.fromStream(await _client.send(request));
          })().timeout(
            timeout,
            onTimeout: () {
              abort.complete();
              throw TimeoutException('网络请求超时，请稍后重试', timeout);
            },
          );
      final status = response.statusCode;
      finishLine?.call(
        status == 502 ||
                status == 503 ||
                status == 504 ||
                (status >= 520 && status <= 526)
            ? AccessLineOutcome.failure
            : AccessLineOutcome.ok,
      );
      if (owner != _generation) throw const ApiException('账户已切换，旧请求结果已失效', -2);
      if (method == 'GET' && lineGeneration != _lineGeneration) {
        throw const ApiException('线路已切换，旧请求结果已失效', -2);
      }
      if (inboxNavigation && response.statusCode == 401) {
        throw const ApiException('站内信身份已失效', 401);
      }
      ApiException invalidResponse(String message, [int? code]) =>
          method == 'GET'
          ? ApiException(message, code)
          : ApiException.unknownOutcome(message, code);
      dynamic decoded;
      try {
        decoded = jsonDecode(utf8.decode(response.bodyBytes));
      } catch (_) {
        throw invalidResponse(
          '服务返回了无法识别的数据（HTTP ${response.statusCode}）',
          response.statusCode,
        );
      }
      if (decoded is! Map) throw invalidResponse('服务返回格式不正确');
      final envelope = Map<String, dynamic>.from(decoded);
      final rawCode = envelope['code'];
      final code = inboxNavigation
          ? rawCode is num && rawCode.isFinite && rawCode == rawCode.truncate()
                ? rawCode.toInt()
                : null
          : int.tryParse('${rawCode ?? response.statusCode}');
      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          (code != 0 && !(isPublicCaptcha && code == 200))) {
        final message =
            '${envelope['message'] ?? envelope['msg'] ?? envelope['errorMessage'] ?? '请求失败（${code ?? response.statusCode}）'}';
        if (!isPublicCaptcha &&
            !isLogin &&
            !inboxNavigation &&
            registerToken == null &&
            lineGeneration == _lineGeneration &&
            (status == 401 || status >= 200 && status < 300 && code == 401) &&
            sentToken.isNotEmpty) {
          final payload = envelope['data'];
          final credentials = <String, dynamic>{
            ...envelope,
            if (payload is Map) ...Map<String, dynamic>.from(payload),
          };
          final explicitSwitch =
              envelope['account_switched'] == true ||
              (payload is Map && payload['account_switched'] == true);
          final safeUserRetry = userScoped && !authRetried;
          if (explicitSwitch) {
            final recover = onAccountSwitched;
            if (sentToken != token || recover == null || !isCustomer) {
              throw ApiException(message, 401, payload);
            }
            if (_accountCalibrationPending &&
                _matchesAccountIdentity(credentials)) {
              final replacement = credentials['token'];
              await _renewToken(
                replacement is String ? replacement.trim() : '',
                owner,
                lineGeneration,
                sentToken,
              );
              // 校准请求消耗本次尝试。下一次使用已安装的新凭据。
              throw ApiException(message, -2, payload);
            }
            final internalCalibration =
                _accountCalibrationPending &&
                const {
                  '/violet/api/transaction/accounts/current',
                  '/violet/api/transaction/accounts',
                  '/violet/api/finance/get/wallet/list',
                  '/violet/api/user/info',
                  '/violet/quotepush/ws-ticket',
                }.contains(parsed.path);
            try {
              await recover(credentials, deferCalibration: internalCalibration);
            } catch (_) {
              if (!safeUserRetry ||
                  internalCalibration ||
                  !sameCustomer() ||
                  lineGeneration != _lineGeneration ||
                  !_matchesAccountIdentity(credentials)) {
                rethrow;
              }
              // 用户级请求与交易账号无关。交易上下文仍由校准门禁保护。
            }
            final accountBoundQuery = const [
              'account',
              'account_id',
              'accountId',
              'transaction_account',
              'user_id',
              'order_id',
              'position_id',
            ].any(resolved.queryParameters.containsKey);
            if (!authRetried &&
                !internalCalibration &&
                sameCustomer() &&
                lineGeneration == _lineGeneration &&
                _matchesAccountIdentity(credentials) &&
                (safeUserRetry ||
                    method == 'GET' &&
                        !accountBoundQuery &&
                        !_accountCalibrationPending)) {
              return replay();
            }
            throw const ApiException('账户已切换，请在新账户下重试', -2);
          }
          final replacement = credentials['token'];
          final sameIdentity =
              (credentials['user_id'] == null ||
                  '${credentials['user_id']}' == sentUser) &&
              const ['transaction_account', 'transaction_account_type'].every(
                (key) =>
                    credentials[key] == null ||
                    '${credentials[key]}' == '${_session[key]}',
              ) &&
              (credentials['transaction_platform'] == null ||
                  _knownPlatform(credentials['transaction_platform']) ==
                      platform);
          final renewed =
              !authRetried &&
              await _renewToken(
                sameIdentity && replacement is String ? replacement.trim() : '',
                owner,
                lineGeneration,
                sentToken,
              );
          if (owner != _generation || lineGeneration != _lineGeneration) {
            throw const ApiException('账户或线路已切换，旧请求结果已失效', -2);
          }
          if (renewed) {
            if (method == 'GET' ||
                safeUserRetry && sameIdentity && sameCustomer()) {
              return replay();
            }
            throw ApiException(message, 401, payload);
          }
        }
        final uncertain =
            method != 'GET' &&
            (response.statusCode >= 500 ||
                response.statusCode == 408 ||
                response.statusCode == 429 ||
                int.tryParse('$rawCode') == null);
        final error = uncertain
            ? ApiException.unknownOutcome(message, code, envelope['data'])
            : ApiException(message, code, envelope['data']);
        if (!inboxNavigation &&
            !isPublicCaptcha &&
            !isLogin &&
            !isLogout &&
            lineGeneration == _lineGeneration &&
            sentToken == token &&
            error.sessionExpired) {
          await onSessionExpired?.call(error);
        }
        throw error;
      }
      return envelope['data'];
    } on TimeoutException {
      finishLine?.call(AccessLineOutcome.failure);
      throw method == 'GET'
          ? const ApiConnectionException('网络请求超时，请稍后重试')
          : const ApiConnectionException.unknownOutcome('网络请求超时，请稍后重试');
    } on http.ClientException {
      finishLine?.call(AccessLineOutcome.failure);
      throw method == 'GET'
          ? const ApiConnectionException('无法连接服务，请检查网络后重试')
          : const ApiConnectionException.unknownOutcome('无法连接服务，请检查网络后重试');
    } finally {
      finishLine?.call(AccessLineOutcome.neutral);
    }
  }

  void close() {
    _closed = true;
    _client.close();
  }

  bool _matchesAccountIdentity(Map<String, dynamic> credentials) =>
      '${credentials['user_id']}'.trim() == userId &&
      '${credentials['transaction_account']}'.trim() ==
          '${_session['transaction_account']}' &&
      int.tryParse('${credentials['transaction_account_type']}'.trim()) ==
          int.tryParse('${_session['transaction_account_type']}') &&
      _knownPlatform(credentials['transaction_platform']) == platform;

  static String? _knownPlatform(dynamic value) {
    final normalized = '$value'.trim().toUpperCase();
    return normalized == 'GTS2' || normalized == 'MT5' ? normalized : null;
  }
}
