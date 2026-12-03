/// 只有应用内的配置入口能传入枚举。URL 查询参数不能赋予网页整页跳转能力。
enum H5WebviewSource { configured }

Uri? h5WebviewHttpUrl(Uri base, String value) {
  final parsed = Uri.tryParse(value.trim());
  final uri = parsed == null || value.trim().isEmpty
      ? null
      : base.resolveUri(parsed);
  return uri != null &&
          (uri.isScheme('https') || uri.isScheme('http')) &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty
      ? uri
      : null;
}

Uri? h5TopLevelWebviewTarget({
  required Uri target,
  required Uri page,
  required Uri appBase,
  required Iterable<String> embeddedBases,
  required bool configured,
  required bool customerService,
  required String officialWebsite,
  required String customerSupport,
  required bool loggedIn,
}) {
  final official = h5WebviewHttpUrl(page, officialWebsite);
  final isOfficial = official == target;
  if ((!configured && !isOfficial) ||
      customerService ||
      !target.isScheme('https') ||
      target.host.isEmpty ||
      target.userInfo.isNotEmpty ||
      target.origin == page.origin ||
      embeddedBases.any(
        (base) => h5WebviewHttpUrl(page, base)?.origin == target.origin,
      )) {
    return null;
  }
  final directory = h5WebviewHttpUrl(page, '$appBase')?.origin == page.origin
      ? appBase
      : page.resolve('.');
  final login = '${directory.origin}${directory.path}#/mine/login';
  final support = h5WebviewHttpUrl(page, customerSupport);
  final query = Map<String, dynamic>.from(target.queryParametersAll)
    ..['h5_logged_in'] = loggedIn ? '1' : '0'
    ..['h5_login_url'] = login
    ..remove('h5_cs_url');
  if (support != null && support.isScheme('https')) {
    query['h5_cs_url'] = support.toString();
  }
  return target.replace(queryParameters: query);
}
