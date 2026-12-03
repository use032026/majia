/// Deployment settings supplied by the host or by S86-specific build inputs.
class RuntimeConfig {
  const RuntimeConfig({
    required this.apiBaseUrl,
    required this.h5BaseUrl,
    required this.staticBaseUrl,
    required this.webSocketUrl,
    required this.packageName,
    required this.passwordSecret,
    this.version = '3.4.0',
    this.clientTimezone = 'Asia/Shanghai',
    this.clientVariant = 'modern',
  });

  final String apiBaseUrl;
  final String h5BaseUrl;
  final String staticBaseUrl;
  final String webSocketUrl;
  final String packageName;
  final String passwordSecret;
  final String version;
  final String clientTimezone;

  /// H5 client-variant.ts 的客户包配置；随构建选择，不出现在产品设置中。
  final String clientVariant;

  String resolveClientEntryRoute(String path) => clientVariant == 'legacy'
      ? path
      : const {
              '/mine/login': '/mine/login_s86',
              '/mine/login/register': '/mine/register_s86',
              '/mine/login/retrieve': '/mine/login_s86/retrieve',
              '/mine/info': '/mine/profile2',
              '/mine/account': '/mine/account2',
              '/mine/setting': '/mine/setting2',
              '/mine/setting/security': '/mine/setting2/security',
              '/mine/phone': '/mine/phone2',
              '/mine/email': '/mine/email2',
              '/mine/authentication/transit': '/mine/authentication2/transit',
              '/mine/authentication/user': '/mine/authentication2/user',
              '/mine/authentication/result': '/mine/authentication2/result',
            }[path] ??
            path;

  String get socketUrl => webSocketUrl;
  String get hmacSecret => passwordSecret;

  factory RuntimeConfig.fromEnvironment() {
    String setting(String value, String fallback) =>
        value.isEmpty ? fallback : value;

    return RuntimeConfig.fromJson({
      'apiBaseUrl': setting(
        const String.fromEnvironment('S86_API_BASE_URL'),
        const String.fromEnvironment('S86_ACCOUNT_API_BASE_URL'),
      ),
      'h5BaseUrl': const String.fromEnvironment('S86_H5_BASE_URL'),
      'staticBaseUrl': const String.fromEnvironment('S86_STATIC_BASE_URL'),
      'webSocketUrl': const String.fromEnvironment('S86_WS_URL'),
      'packageName': setting(
        const String.fromEnvironment('S86_PACKAGE_NAME'),
        const String.fromEnvironment('S86_ACCOUNT_PACKAGE_NAME'),
      ),
      'passwordSecret': setting(
        const String.fromEnvironment('S86_PASSWORD_SECRET'),
        const String.fromEnvironment('S86_ACCOUNT_PASSWORD_SECRET'),
      ),
      'version': const String.fromEnvironment(
        'S86_CLIENT_VERSION',
        defaultValue: '3.4.0',
      ),
      'clientTimezone': const String.fromEnvironment(
        'S86_CLIENT_TIMEZONE',
        defaultValue: 'Asia/Shanghai',
      ),
      'clientVariant': const String.fromEnvironment(
        'S86_CLIENT_VARIANT',
        defaultValue: 'modern',
      ),
    });
  }

  factory RuntimeConfig.fromJson(Map<String, dynamic> json) {
    String setting(String key, [String fallback = '']) =>
        '${json[key] ?? fallback}';
    String base(String value) => value.replaceFirst(RegExp(r'/+$'), '');
    return RuntimeConfig(
      apiBaseUrl: base(setting('apiBaseUrl').trim()),
      h5BaseUrl: base(setting('h5BaseUrl').trim()),
      staticBaseUrl: base(setting('staticBaseUrl').trim()),
      webSocketUrl: setting('webSocketUrl').trim(),
      packageName: setting('packageName').trim(),
      passwordSecret: setting('passwordSecret'),
      version: setting('version', '3.4.0'),
      clientTimezone: setting('clientTimezone', 'Asia/Shanghai'),
      clientVariant: setting('clientVariant', 'modern'),
    ).validated();
  }

  RuntimeConfig validated() {
    bool validOrigin(String value, String scheme) {
      final uri = Uri.tryParse(value);
      return uri != null &&
          uri.scheme == scheme &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty &&
          !uri.hasFragment;
    }

    if (![
      apiBaseUrl,
      h5BaseUrl,
      staticBaseUrl,
    ].every((value) => validOrigin(value, 'https'))) {
      throw const FormatException('环境配置必须使用有效的 HTTPS 地址');
    }
    if (!validOrigin(webSocketUrl, 'wss')) {
      throw const FormatException('行情环境配置必须使用有效的 WSS 地址');
    }
    if (packageName.trim().isEmpty || passwordSecret.trim().isEmpty) {
      throw const FormatException('环境配置缺少包名或密码加密参数');
    }
    if (!['legacy', 'modern'].contains(clientVariant)) {
      throw const FormatException('客户页面版本必须是 legacy 或 modern');
    }
    return this;
  }
}
