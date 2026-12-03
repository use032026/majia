import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';

/// Firebase app registration values supplied for the host application.
class IdentityConfiguration {
  IdentityConfiguration(this.values);
  factory IdentityConfiguration.fromEnvironment() => IdentityConfiguration({
    'android': const {
      'appId': String.fromEnvironment('S86_FIREBASE_ANDROID_APP_ID'),
      'apiKey': String.fromEnvironment('S86_FIREBASE_ANDROID_API_KEY'),
    },
    'ios': const {
      'appId': String.fromEnvironment('S86_FIREBASE_IOS_APP_ID'),
      'apiKey': String.fromEnvironment('S86_FIREBASE_IOS_API_KEY'),
      'bundleId': String.fromEnvironment('S86_FIREBASE_IOS_BUNDLE_ID'),
      'clientId': String.fromEnvironment('S86_GOOGLE_IOS_CLIENT_ID'),
    },
    'web': const {
      'apiKey': String.fromEnvironment('S86_FIREBASE_API_KEY'),
      'appId': String.fromEnvironment('S86_FIREBASE_WEB_APP_ID'),
      'projectId': String.fromEnvironment('S86_FIREBASE_PROJECT_ID'),
      'messagingSenderId': String.fromEnvironment(
        'S86_FIREBASE_MESSAGING_SENDER_ID',
      ),
      'storageBucket': String.fromEnvironment('S86_FIREBASE_STORAGE_BUCKET'),
      'authDomain': String.fromEnvironment('S86_FIREBASE_AUTH_DOMAIN'),
      'vapidKey': String.fromEnvironment('S86_FIREBASE_WEB_VAPID_KEY'),
    },
    'googleWebClientId': const String.fromEnvironment(
      'S86_GOOGLE_WEB_CLIENT_ID',
    ),
  });
  final Map<String, dynamic> values;
  Map<String, dynamic> _map(String key) =>
      Map<String, dynamic>.from(values[key] as Map? ?? {});
  String field(String platform, String key) {
    final overrides = <String, String>{
      'android.appId': const String.fromEnvironment(
        'S86_FIREBASE_ANDROID_APP_ID',
      ),
      'ios.appId': const String.fromEnvironment('S86_FIREBASE_IOS_APP_ID'),
      'ios.clientId': const String.fromEnvironment('S86_GOOGLE_IOS_CLIENT_ID'),
      '.googleWebClientId': const String.fromEnvironment(
        'S86_GOOGLE_WEB_CLIENT_ID',
      ),
    };
    final override = overrides['$platform.$key'] ?? '';
    return override.isNotEmpty
        ? override.trim()
        : '${platform.isEmpty ? values[key] ?? '' : _map(platform)[key] ?? ''}'
              .trim();
  }

  List<String> missing(
    TargetPlatform platform, {
    required bool web,
    bool google = false,
  }) {
    final missing = <String>[];
    if (!web &&
        ![TargetPlatform.android, TargetPlatform.iOS].contains(platform)) {
      return ['当前平台未注册 Firebase 身份验证应用'];
    }
    final section = web
        ? 'web'
        : platform == TargetPlatform.android
        ? 'android'
        : 'ios';
    final id = field(section, 'appId');
    if (web) {
      return id.contains(':web:') ? [] : ['web.appId（Firebase 网页应用注册 ID）'];
    }
    final options = this.options(platform, web: false);
    final appId = RegExp(
      r'^1:(\d+):(android|ios):[A-Za-z0-9]+$',
    ).firstMatch(id);
    if (appId == null ||
        appId.group(2) != section ||
        appId.group(1) != options.messagingSenderId) {
      missing.add('$section.appId（Firebase 原生应用注册 ID）');
    }
    if (options.apiKey.isEmpty) missing.add('$section.apiKey');
    if (options.projectId.isEmpty) missing.add('$section.projectId');
    if (options.messagingSenderId.isEmpty) {
      missing.add('$section.messagingSenderId');
    }
    if (google) {
      final clientId = RegExp(
        r'^\d+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$',
      );
      if (!clientId.hasMatch(field('', 'googleWebClientId'))) {
        missing.add('googleWebClientId（同项目 Web OAuth 客户端 ID）');
      }
      if (platform == TargetPlatform.iOS &&
          !clientId.hasMatch(field('ios', 'clientId'))) {
        missing.add('ios.clientId（iOS OAuth 客户端 ID）');
      }
    }
    return missing;
  }

  FirebaseOptions options(TargetPlatform platform, {required bool web}) {
    final section = web
        ? 'web'
        : platform == TargetPlatform.android
        ? 'android'
        : 'ios';
    String effective(String key) {
      final value = field(section, key);
      return value.isEmpty ? field('web', key) : value;
    }

    return FirebaseOptions(
      apiKey: effective('apiKey'),
      appId: field(section, 'appId'),
      messagingSenderId: effective('messagingSenderId'),
      projectId: effective('projectId'),
      storageBucket: effective('storageBucket'),
      authDomain: field('web', 'authDomain'),
      iosBundleId: web ? null : field('ios', 'bundleId'),
      iosClientId: field('ios', 'clientId').isEmpty
          ? null
          : field('ios', 'clientId'),
    );
  }
}

class IdentityException implements Exception {
  const IdentityException(this.message, {this.translationKey});
  final String message;
  final String? translationKey;
  @override
  String toString() => message;
}

IdentityException identityError(Object error) {
  if (error is IdentityException) return error;
  final code = error is FirebaseAuthException ? error.code : '';
  final key = <String, String>{
    'invalid-verification-code': 'firebase.error.invalid_code',
    'session-expired': 'firebase.error.code_expired',
    'code-expired': 'firebase.error.code_expired',
    'too-many-requests': 'firebase.error.too_many_requests',
    'invalid-phone-number': 'phone_number_format_incorrect',
    'network-request-failed': 'firebase.error.network_failed',
    'captcha-check-failed': 'firebase.error.captcha_failed',
    'quota-exceeded': 'firebase.error.quota_exceeded',
  }[code];
  return IdentityException(
    error is FirebaseAuthException ? error.message ?? error.code : '$error',
    translationKey: key,
  );
}

class FirebaseSmsChallenge {
  FirebaseSmsChallenge({
    required this.phoneNumber,
    required Future<String> Function(String) confirm,
    bool automaticallyVerified = false,
  }) : _confirm = confirm,
       _automaticallyVerified = automaticallyVerified;
  final String phoneNumber;
  final Future<String> Function(String) _confirm;
  final bool _automaticallyVerified;
  bool _active = true, _busy = false;
  bool get canVerifyWithoutCode => _active && _automaticallyVerified;
  void cancel() => _active = false;
  Future<String> verify(String code) async {
    if (!_active || _busy) throw const IdentityException('验证码会话已失效，请重新获取验证码。');
    if (!canVerifyWithoutCode && !RegExp(r'^\d{6}$').hasMatch(code)) {
      throw const IdentityException('请输入六位验证码。');
    }
    _busy = true;
    try {
      final token = await _confirm(code);
      if (!_active) throw const IdentityException('验证码会话已失效，请重新获取验证码。');
      if (token.isEmpty) {
        throw const IdentityException('Firebase 未返回身份凭证，请重新验证。');
      }
      _active = false;
      return token;
    } finally {
      _busy = false;
    }
  }
}

/// 把 OTP 挑战绑定到当前号码和业务会话；切户、切区号后不能把旧验证码当普通短信提交。
class IdentityCodeReceipt {
  const IdentityCodeReceipt({
    required this.target,
    required this.generation,
    this.firebase,
    this.lineGeneration,
  });
  final String target;
  final int generation;
  final FirebaseSmsChallenge? firebase;
  final int? lineGeneration;
  bool get canVerifyWithoutCode => firebase?.canVerifyWithoutCode == true;
  Future<({String code, int isGoogleJwt})> verify(
    String code, {
    required String target,
    required int generation,
    int? lineGeneration,
  }) async {
    if (this.target != target ||
        this.generation != generation ||
        (this.lineGeneration != null &&
            this.lineGeneration != lineGeneration)) {
      firebase?.cancel();
      throw const IdentityException('验证对象或登录状态已变化，请重新获取验证码。');
    }
    return (
      code: firebase == null ? code : await firebase!.verify(code),
      isGoogleJwt: firebase == null ? 0 : 1,
    );
  }
}

class GoogleIdentity {
  const GoogleIdentity({required this.firebaseIdToken, required this.email});
  final String firebaseIdToken, email;
}

class NativeIdentity {
  NativeIdentity._();
  @visibleForTesting
  NativeIdentity.forTesting();

  static final instance = NativeIdentity._();
  static const _native = MethodChannel('s86/identity_configuration');
  static const _firebaseAppName = 'TripCostS86';
  IdentityConfiguration? _configuration;
  Future<FirebaseAuth>? _initialization;
  Future<void>? _googleInitialization;
  Future<void> _nativeSignIn = Future<void>.value();
  Future<IdentityConfiguration> configuration() async =>
      _configuration ??= IdentityConfiguration.fromEnvironment();

  /// 在展示入口或选择短信渠道前验证本机配置，不初始化 SDK。
  Future<bool> isNativeConfigured({bool google = false}) async {
    if (kIsWeb) return false;
    try {
      await _checkedConfiguration(google: google);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<IdentityConfiguration> _checkedConfiguration({
    required bool google,
  }) async {
    final config = await configuration();
    final missing = config.missing(
      defaultTargetPlatform,
      web: kIsWeb,
      google: google,
    );
    if (missing.isNotEmpty) {
      throw IdentityException(
        '原生身份验证尚缺配置：${missing.join('、')}。请在 Firebase 项目中注册当前应用后配置。',
      );
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      final schemes =
          await _native.invokeListMethod<String>('urlSchemes') ?? [];
      final options = config.options(defaultTargetPlatform, web: false);
      // Firebase 的 reCAPTCHA 回跳使用编码后的 app ID；Google 采用 REVERSED_CLIENT_ID。
      final encoded = 'app-${options.appId.replaceAll(':', '-')}';
      if (!google && !schemes.contains(encoded)) {
        throw IdentityException(
          'iOS 未配置 Firebase reCAPTCHA 回调：$encoded（S86_FIREBASE_ENCODED_APP_ID）。',
        );
      }
      if (google) {
        final reversed = config
            .field('ios', 'clientId')
            .split('.')
            .reversed
            .join('.');
        if (!schemes.contains(reversed)) {
          throw IdentityException(
            'iOS 未配置 Google 回调：$reversed（S86_GOOGLE_REVERSED_CLIENT_ID）。',
          );
        }
      }
    }
    return config;
  }

  Future<FirebaseAuth> _auth({bool google = false}) async {
    final config = await _checkedConfiguration(google: google);
    return _initialization ??=
        (() async {
          final app =
              Firebase.apps
                  .where((app) => app.name == _firebaseAppName)
                  .firstOrNull ??
              await Firebase.initializeApp(
                name: _firebaseAppName,
                options: config.options(defaultTargetPlatform, web: kIsWeb),
              );
          final auth = FirebaseAuth.instanceFor(app: app);
          // Firebase 身份只用于换取后端验证令牌，不让其持久会话替代业务登录。
          if (kIsWeb) await auth.setPersistence(Persistence.NONE);
          return auth;
        })().catchError((Object error) {
          _initialization = null;
          throw identityError(error);
        });
  }

  Future<String> _firebaseToken(
    FirebaseAuth auth,
    UserCredential credential,
  ) async {
    try {
      final token = await credential.user?.getIdToken(true);
      if (token == null || token.isEmpty) {
        throw const IdentityException('Firebase 未返回身份凭证。');
      }
      return token;
    } finally {
      await auth.signOut();
    }
  }

  Future<({String token, String email})> _nativeFirebaseIdentity(
    FirebaseAuth auth,
    AuthCredential credential,
    VoidCallback? guard,
  ) {
    // The native auth plugin resolves tokens through the Firebase app's current
    // user. Keep sign-in, token retrieval and sign-out in a single transaction.
    final exchange = _nativeSignIn.then((_) async {
      guard?.call();
      final user = await auth.signInWithCredential(credential);
      final email = user.user?.email ?? '';
      return (token: await _firebaseToken(auth, user), email: email);
    });
    _nativeSignIn = exchange.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return exchange;
  }

  Future<FirebaseSmsChallenge> sendSms(
    String phoneNumber, {
    required String language,
    VoidCallback? guard,
  }) async {
    try {
      final auth = await _auth();
      await auth.setLanguageCode(language);
      guard?.call();
      if (kIsWeb) {
        final result = await auth.signInWithPhoneNumber(phoneNumber);
        return FirebaseSmsChallenge(
          phoneNumber: phoneNumber,
          confirm: (code) async =>
              _firebaseToken(auth, await result.confirm(code)),
        );
      }
      final completer = Completer<FirebaseSmsChallenge>();
      void complete(String verificationId, {PhoneAuthCredential? automatic}) {
        if (completer.isCompleted) return;
        completer.complete(
          FirebaseSmsChallenge(
            phoneNumber: phoneNumber,
            automaticallyVerified: automatic != null,
            confirm: (code) async {
              final credential =
                  automatic ??
                  PhoneAuthProvider.credential(
                    verificationId: verificationId,
                    smsCode: code,
                  );
              final identity = await _nativeFirebaseIdentity(
                auth,
                credential,
                guard,
              );
              return identity.token;
            },
          ),
        );
      }

      await auth.verifyPhoneNumber(
        phoneNumber: phoneNumber,
        timeout: const Duration(seconds: 60),
        verificationCompleted: (credential) =>
            complete(credential.verificationId ?? '', automatic: credential),
        verificationFailed: (error) {
          if (!completer.isCompleted) {
            completer.completeError(identityError(error));
          }
        },
        codeSent: (verificationId, resendToken) => complete(verificationId),
        codeAutoRetrievalTimeout: (verificationId) => complete(verificationId),
      );
      return await completer.future.timeout(
        const Duration(seconds: 75),
        onTimeout: () => throw const IdentityException('短信验证未返回结果，请稍后重新获取。'),
      );
    } catch (error) {
      throw identityError(error);
    }
  }

  Future<GoogleIdentity?> google({
    required String language,
    VoidCallback? guard,
  }) async {
    try {
      final auth = await _auth(google: true);
      await auth.setLanguageCode(language);
      if (kIsWeb) {
        final credential = await auth.signInWithPopup(GoogleAuthProvider());
        final email = credential.user?.email ?? '';
        return GoogleIdentity(
          firebaseIdToken: await _firebaseToken(auth, credential),
          email: email,
        );
      }
      final config = await configuration();
      final google = GoogleSignIn.instance;
      await (_googleInitialization ??= google.initialize(
        clientId: defaultTargetPlatform == TargetPlatform.iOS
            ? config.field('ios', 'clientId')
            : null,
        serverClientId: config.field('', 'googleWebClientId'),
      ));
      guard?.call();
      final account = await google.authenticate();
      guard?.call();
      final idToken = account.authentication.idToken;
      if (idToken == null || idToken.isEmpty) {
        throw const IdentityException('Google 未返回可验证的身份凭证。');
      }
      final identity = await _nativeFirebaseIdentity(
        auth,
        GoogleAuthProvider.credential(idToken: idToken),
        guard,
      );
      return GoogleIdentity(
        firebaseIdToken: identity.token,
        email: identity.email,
      );
    } on GoogleSignInException catch (error) {
      if (error.code == GoogleSignInExceptionCode.canceled) return null;
      throw identityError(error);
    } on FirebaseAuthException catch (error) {
      if (error.code == 'popup-closed-by-user' ||
          error.code == 'cancelled-popup-request') {
        return null;
      }
      throw identityError(error);
    } catch (error) {
      throw identityError(error);
    }
  }
}
