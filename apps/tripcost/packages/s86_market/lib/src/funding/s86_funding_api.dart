import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../account/s86_account_data.dart';

const _verification = '/violet/api/user/get/verification_status';
const _userInfo = '/violet/api/user/info';
const _identityTypes = '/violet/api/user/identity_document/types';
const _identityList = '/violet/api/user/get/identity_document/list';
const _identityMatch = '/violet/api/user/identity_document/check_match';
const _identitySubmit = '/violet/api/user/submit/identity_document';
const _identityUpdate = '/violet/api/user/update/identity_document';
const _bankList = '/violet/api/user/get/bank_card/list';
const _prepare = '/violet/api/user/kyc/funding/prepare';
const _channels = '/violet/api/finance/get/pay_channel/list';
const _depositQuote = '/violet/api/finance/get/deposit_quote';
const _paymentAddress = '/violet/api/finance/get/payment_address';
const _withdrawalTypes = '/violet/api/finance/get/withdrawal_types';
const _reverseCalc = '/violet/api/finance/get/reverse_calc';
const _withdrawalSubmit = '/violet/api/finance/add/withdrawal';
const _fundFlow = '/violet/api/transaction/accounts/fundflow';

/// Funding transport returning the decoded S86 envelope's data field.
abstract interface class S86FundingRequest {
  Future<Object?> call(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? body,
    required S86Session session,
  });
}

abstract interface class S86FundingUpload {
  Future<String> uploadIdentityImage(
    S86Session session,
    List<int> bytes, {
    required String fileName,
    String? mime,
    bool Function()? isCurrent,
  });
}

final class S86FundingApiException implements Exception {
  const S86FundingApiException(
    this.message, {
    this.code,
    this.outcomeUnknown = false,
  });

  final String message;
  final int? code;
  final bool outcomeUnknown;

  @override
  String toString() => message;
}

String hashS86FundingPassword(String value, String secret) {
  if (value.isEmpty || secret.isEmpty) {
    throw const S86FundingApiException('资金密码或签名配置不可用。');
  }
  return Hmac(
    sha256,
    utf8.encode(secret),
  ).convert(utf8.encode(value)).toString();
}

final class S86FundingApi {
  S86FundingApi(S86FundingRequest request, {S86FundingUpload? upload})
    : _request = request,
      _upload =
          upload ??
          (request is S86FundingUpload ? request as S86FundingUpload : null);

  final S86FundingRequest _request;
  final S86FundingUpload? _upload;

  Future<Object?> verificationStatus(S86Session session) =>
      _request.call('GET', _verification, session: session);

  Future<Object?> userInfo(S86Session session) =>
      _request.call('GET', _userInfo, session: session);

  Future<Object?> identityDocumentTypes(S86Session session) =>
      _request.call('GET', _identityTypes, session: session);

  Future<Object?> identityDocuments(S86Session session) =>
      _request.call('GET', _identityList, session: session);

  Future<Object?> checkIdentityMatch(S86Session session, String idNumber) =>
      _request.call(
        'POST',
        _identityMatch,
        body: {'id_number': idNumber},
        session: session,
      );

  Future<Object?> submitIdentity(
    S86Session session,
    Map<String, Object?> document,
  ) => _request.call(
    'POST',
    document['id'] == null ? _identitySubmit : _identityUpdate,
    body: document,
    session: session,
  );

  Future<String> uploadIdentityImage(
    S86Session session,
    List<int> bytes, {
    required String fileName,
    String? mime,
    bool Function()? isCurrent,
  }) async {
    final upload = _upload;
    if (upload == null) throw const S86FundingApiException('当前环境未启用证件上传。');
    return upload.uploadIdentityImage(
      session,
      bytes,
      fileName: fileName,
      mime: mime,
      isCurrent: isCurrent,
    );
  }

  Future<Object?> prepareFundingKyc(
    S86Session session, {
    required String operation,
    Object? bankCardId,
  }) => _request.call(
    'POST',
    _prepare,
    body: {
      'operation': operation,
      if (bankCardId != null) ...{
        'payout_type': 'BANK_CARD',
        'bank_card_id': bankCardId,
      },
    },
    session: session,
  );

  Future<Object?> depositChannels(S86Session session) =>
      _request.call('GET', _channels, session: session);

  Future<Object?> depositQuote(
    S86Session session, {
    required String channelId,
    required String amount,
  }) => _request.call(
    'GET',
    _depositQuote,
    query: {
      'pay_channel_id': channelId,
      'amount': amount,
      'account': session.accountId,
      'account_platform': session.platform,
    },
    session: session,
  );

  /// The address lookup creates a payment request and must never be retried.
  Future<Object?> createDeposit(
    S86Session session, {
    required String channelId,
    required String amount,
    required String currency,
  }) => _request.call(
    'GET',
    _paymentAddress,
    query: {
      'pay_channel_id': channelId,
      'amount': amount,
      'account': session.accountId,
      'account_platform': session.platform,
      'currency': currency,
    },
    session: session,
  );

  Future<Object?> withdrawalTypes(
    S86Session session, {
    required String accountCurrency,
  }) => _request.call(
    'GET',
    _withdrawalTypes,
    query: {'account_currency': accountCurrency},
    session: session,
  );

  Future<Object?> withdrawalQuote(
    S86Session session, {
    required String targetCurrencyAmount,
    required String accountCurrency,
    required String drawCurrency,
  }) => _request.call(
    'POST',
    _reverseCalc,
    body: {
      'target_currency_amount': targetCurrencyAmount,
      'account_currency': accountCurrency,
      'draw_currency': drawCurrency,
    },
    session: session,
  );

  Future<Object?> bankRecipients(S86Session session) =>
      _request.call('GET', _bankList, session: session);

  /// [fundsPassword] is the current request's HMAC, never the plaintext.
  Future<Object?> submitWithdrawal(
    S86Session session, {
    required Object recipientId,
    required String recipientAccount,
    required String amount,
    required String targetCurrencyAmount,
    String? fundsPassword,
  }) => _request.call(
    'POST',
    _withdrawalSubmit,
    body: {
      'type': 'BankCard',
      'id': recipientId,
      'account': recipientAccount,
      'amount': amount,
      'target_currency_amount': targetCurrencyAmount,
      'with_account': session.accountId,
      'with_account_platform': session.platform,
      if (fundsPassword != null && fundsPassword.isNotEmpty)
        'funds_password': fundsPassword,
    },
    session: session,
  );

  Future<Object?> fundFlow(
    S86Session session, {
    int offset = 0,
    int limit = 20,
    String? method,
    int? createdAfter,
    int? createdBefore,
  }) async {
    if (offset < 0 ||
        limit < 1 ||
        limit > 100 ||
        (createdAfter != null &&
            createdBefore != null &&
            createdAfter > createdBefore)) {
      throw const S86FundingApiException('资金流水分页条件无效。');
    }
    return _request.call(
      'GET',
      _fundFlow,
      query: {
        'account_id': session.accountId,
        'account_type': '${session.accountType}',
        'offset': '$offset',
        'limit': '$limit',
        if (method != null) 'type': method,
        if (createdAfter != null) 'create_time_start': '$createdAfter',
        if (createdBefore != null) 'create_time_end': '$createdBefore',
      },
      session: session,
    );
  }
}

/// Real-shaped transport requires an explicitly provided HTTPS service origin.
/// One call is one request, including payment address creation and TUS writes.
final class S86RestFundingRequest
    implements S86FundingRequest, S86FundingUpload {
  S86RestFundingRequest({
    required Uri baseUri,
    required String packageName,
    required String deviceId,
    String locale = 'zh-CN',
    String timezone = 'Asia/Shanghai',
    http.Client? client,
    Duration timeout = const Duration(seconds: 12),
  }) : _base = _checkedBase(baseUri),
       _packageName = _checkedHeader(packageName),
       _deviceId = _checkedHeader(deviceId),
       _language = _checkedHeader(switch (locale) {
         'zh-CN' => 'zh-Hans',
         'zh-TW' => 'zh-Hant',
         _ => locale,
       }),
       _timezone = _checkedHeader(timezone),
       _timeout = _checkedTimeout(timeout),
       _client = client ?? http.Client(),
       _ownsClient = client == null;

  static const _routes = {
    _verification: 'GET',
    _userInfo: 'GET',
    _identityTypes: 'GET',
    _identityList: 'GET',
    _identityMatch: 'POST',
    _identitySubmit: 'POST',
    _identityUpdate: 'POST',
    _bankList: 'GET',
    _prepare: 'POST',
    _channels: 'GET',
    _depositQuote: 'GET',
    _paymentAddress: 'GET',
    _withdrawalTypes: 'GET',
    _reverseCalc: 'POST',
    _withdrawalSubmit: 'POST',
    _fundFlow: 'GET',
  };
  static const _financialWrites = {_paymentAddress, _withdrawalSubmit};
  static const _writes = {
    ..._financialWrites,
    _identitySubmit,
    _identityUpdate,
    _prepare,
  };
  static const _uploadPath = '/cape/v1/upload/';
  static const _chunkSize = 5 * 1024 * 1024;
  static const _maxImageBytes = 10 * 1024 * 1024;

  final Uri _base;
  final String _packageName, _deviceId, _language, _timezone;
  final Duration _timeout;
  final http.Client _client;
  final bool _ownsClient;
  final _active = <Completer<void>>{};
  bool _closed = false;

  @override
  Future<Object?> call(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? body,
    required S86Session session,
  }) async {
    _checkSession(session);
    if (_routes[path] != method || method == 'GET' && body != null) {
      throw const S86FundingApiException('未知的资金服务请求。');
    }
    if (_financialWrites.contains(path)) {
      if (!const {0, 4}.contains(session.accountType)) {
        throw const S86FundingApiException('当前账户不能提交资金请求。');
      }
      final account = path == _paymentAddress
          ? (query?['account'])
          : (body?['with_account']);
      final platform = path == _paymentAddress
          ? (query?['account_platform'])
          : (body?['with_account_platform']);
      if ('$account' != session.accountId || platform != session.platform) {
        throw const S86FundingApiException('资金请求账户与当前会话不一致。');
      }
      if (path == _withdrawalSubmit) {
        final password = body?['funds_password'];
        if (body?['type'] != 'BankCard' ||
            (password != null &&
                (password is! String || !_passwordDigest.hasMatch(password)))) {
          throw const S86FundingApiException('出金收款方式或凭据格式无效。');
        }
      }
    }
    final write = _writes.contains(path);
    final response = await _send(
      method,
      _endpoint(path, query),
      headers: {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        if (write) 'Cache-Control': 'no-cache, no-store',
        'x-request-id': _deviceId,
        'x-language': _language,
        'x-platform': 'h5',
        'x-pkg-name': _packageName,
        'X-Client-Timezone': _timezone,
        'Authorization': session.token,
      },
      bytes: body == null ? null : utf8.encode(jsonEncode(body)),
      possibleWrite: write,
    );
    final status = response.statusCode;
    if (status == 401 || status == 402) throw const S86SessionExpired();
    if (status < 200 || status >= 300) {
      throw S86FundingApiException(
        '资金服务请求失败。',
        code: status,
        outcomeUnknown: write,
      );
    }
    final Map<String, Object?> envelope;
    try {
      envelope =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, Object?>;
    } catch (_) {
      throw S86FundingApiException('资金服务回执无法读取。', outcomeUnknown: write);
    }
    final rawCode = envelope['code'];
    final code = rawCode is int
        ? rawCode
        : rawCode is String
        ? int.tryParse(rawCode)
        : null;
    if (const {401, 402, 110016}.contains(code)) {
      throw const S86SessionExpired();
    }
    if (code != 0) {
      final ambiguous =
          code == null ||
          const {408, 429, 499, 140020, 140027}.contains(code) ||
          (code >= 500 && code < 600);
      throw S86FundingApiException(
        '资金服务暂未确认或拒绝了请求。',
        code: code,
        outcomeUnknown: write && ambiguous,
      );
    }
    final data = envelope['data'];
    if (_financialWrites.contains(path)) {
      final receipt = data is Map<String, Object?>
          ? data
          : const <String, Object?>{};
      final reference =
          receipt[path == _paymentAddress ? 'pay_url' : 'order_id'];
      final valid =
          reference is String && reference.trim().isNotEmpty ||
          path == _withdrawalSubmit && reference is int && reference > 0;
      if (!valid) {
        throw const S86FundingApiException('资金服务回执不完整。', outcomeUnknown: true);
      }
    }
    return data;
  }

  @override
  Future<String> uploadIdentityImage(
    S86Session session,
    List<int> bytes, {
    required String fileName,
    String? mime,
    bool Function()? isCurrent,
  }) async {
    void guard() {
      _checkSession(session);
      if (isCurrent?.call() == false) {
        throw const S86FundingApiException('当前证件上传已取消。');
      }
    }

    guard();
    if (bytes.isEmpty ||
        bytes.length > _maxImageBytes ||
        bytes.any((byte) => byte < 0 || byte > 255) ||
        fileName.isEmpty ||
        fileName.length > 128 ||
        RegExp(r'[/\\\x00-\x1f\x7f]').hasMatch(fileName)) {
      throw const S86FundingApiException('证件文件格式或大小无效。');
    }
    final contentType =
        mime ??
        switch (fileName.split('.').last.toLowerCase()) {
          'jpg' || 'jpeg' => 'image/jpeg',
          'png' => 'image/png',
          'webp' => 'image/webp',
          'heic' => 'image/heic',
          'heif' => 'image/heif',
          _ => '',
        };
    if (!const {
      'image/jpeg',
      'image/png',
      'image/webp',
      'image/heic',
      'image/heif',
    }.contains(contentType)) {
      throw const S86FundingApiException('当前证件图片格式不受支持。');
    }
    final origin = _endpoint(_uploadPath, null);
    final headers = {'Tus-Resumable': '1.0.0', 'Authorization': session.token};
    final metadata = {
      'filename': fileName,
      'filetype': contentType,
      'platform': 'h5app',
    };
    final created = await _send(
      'POST',
      origin,
      headers: {
        ...headers,
        'Upload-Length': '${bytes.length}',
        'Upload-Metadata': metadata.entries
            .map(
              (entry) =>
                  '${entry.key} ${base64Encode(utf8.encode(entry.value))}',
            )
            .join(','),
      },
    );
    guard();
    if (created.statusCode == 401 || created.statusCode == 402) {
      throw const S86SessionExpired();
    }
    final location = created.headers['location'];
    if (created.statusCode != 201 ||
        location == null ||
        location.trim().isEmpty) {
      throw const S86FundingApiException('无法创建证件上传任务。');
    }
    final parsed = Uri.tryParse(location);
    final target = parsed == null ? null : origin.resolveUri(parsed);
    if (target == null ||
        target.scheme != 'https' ||
        target.origin != origin.origin ||
        target.userInfo.isNotEmpty ||
        target.hasFragment ||
        target.hasQuery ||
        !_safePath(target) ||
        !target.path.startsWith(origin.path) ||
        target.path == origin.path) {
      throw const S86FundingApiException('证件上传地址不属于授权服务路径。');
    }

    for (var offset = 0; offset < bytes.length;) {
      guard();
      final next = min(offset + _chunkSize, bytes.length);
      final uploaded = await _send(
        'POST',
        target,
        headers: {
          ...headers,
          'X-HTTP-Method-Override': 'PATCH',
          'Upload-Offset': '$offset',
          'Content-Type': 'application/offset+octet-stream',
        },
        bytes: bytes.sublist(offset, next),
      );
      guard();
      if (uploaded.statusCode == 401 || uploaded.statusCode == 402) {
        throw const S86SessionExpired();
      }
      if (uploaded.statusCode != 204 ||
          uploaded.headers['upload-offset'] != '$next') {
        throw const S86FundingApiException('无法确认本次证件上传进度。');
      }
      offset = next;
    }
    return target.toString();
  }

  Uri _endpoint(String path, Map<String, String>? query) => _base.replace(
    path: '${_base.path.replaceFirst(RegExp(r'/+$'), '')}$path',
    queryParameters: query,
  );

  void _checkSession(S86Session session) {
    if (_closed) throw const S86FundingApiException('资金服务连接已关闭。');
    if (session.token.trim().isEmpty ||
        _control.hasMatch(session.token) ||
        session.userId.trim().isEmpty ||
        session.userId.toLowerCase() == 'anonymous' ||
        session.accountId.trim().isEmpty ||
        _control.hasMatch(session.accountId) ||
        session.accountType < 0 ||
        !const {'GTS2', 'MT5'}.contains(session.platform)) {
      throw const S86SessionExpired();
    }
  }

  Future<http.Response> _send(
    String method,
    Uri url, {
    required Map<String, String> headers,
    List<int>? bytes,
    bool possibleWrite = false,
  }) async {
    final abort = Completer<void>();
    final request =
        http.AbortableRequest(method, url, abortTrigger: abort.future)
          ..followRedirects = false
          ..headers.addAll(headers);
    if (bytes != null) request.bodyBytes = bytes;
    _active.add(abort);
    try {
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(
            _timeout,
            onTimeout: () {
              if (!abort.isCompleted) abort.complete();
              throw const S86FundingApiException('资金服务请求超时。');
            },
          );
      if (_closed) throw const S86FundingApiException('资金服务连接已关闭。');
      return response;
    } catch (_) {
      throw S86FundingApiException(
        '资金服务网络请求未完成。',
        outcomeUnknown: possibleWrite,
      );
    } finally {
      _active.remove(abort);
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    for (final abort in _active) {
      if (!abort.isCompleted) abort.complete();
    }
    if (_ownsClient) _client.close();
  }

  static final _control = RegExp(r'[\x00-\x1f\x7f]');
  static final _passwordDigest = RegExp(r'^[a-f0-9]{64}$');

  static bool _safePath(Uri uri) => uri.pathSegments.every(
    (segment) =>
        segment != '.' &&
        segment != '..' &&
        !segment.contains('/') &&
        !segment.contains('\\') &&
        !_control.hasMatch(segment),
  );

  static Uri _checkedBase(Uri value) {
    if (value.scheme != 'https' ||
        value.host.isEmpty ||
        value.userInfo.isNotEmpty ||
        value.hasQuery ||
        value.hasFragment ||
        !_safePath(value)) {
      throw ArgumentError(
        'Funding service must be configured with an HTTPS base URI',
      );
    }
    return value;
  }

  static String _checkedHeader(String value) {
    if (value.trim().isEmpty || _control.hasMatch(value)) {
      throw ArgumentError('Invalid funding HTTP configuration');
    }
    return value.trim();
  }

  static Duration _checkedTimeout(Duration value) {
    if (value <= Duration.zero || value > const Duration(seconds: 30)) {
      throw ArgumentError('Invalid funding request timeout');
    }
    return value;
  }
}
