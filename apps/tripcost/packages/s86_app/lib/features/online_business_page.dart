const _documentary = '/davmu/documentary';
const _exam = '/davmu/exam';
const _configuredBusinessScopes = {
  'activity_center_url': '/polymer/activity',
  'vip_center_url': '/polymer/level',
  'taskcenter_url': '/polymer/center',
  'partner_url': '/polymer/partner',
  'complaint_url': '/polymer/common#/complaint',
  'alipay_management_url': '/polymer/common#/alipay',
  'trader_center_url': _documentary,
  'copy_trading_explanation_url': _documentary,
  'trader_exam_url': _exam,
};

final _polymerSuffix = RegExp(r'/polymer$', caseSensitive: false);
final _commonPath = RegExp(r'/common/?$');
final _urlSuffix = RegExp(r'[?#]');
final _fragmentSuffix = RegExp(r'[/?]');
final _complaint = RegExp(r'^/complaint(?:[/?]|$)');
final _alipay = RegExp(r'^/alipay/?(?:\?|$)');
final _legalPath = RegExp(
  r'/davmu/exam/conditions/(?:userAgreement|privacyPolicy)/?$',
  caseSensitive: false,
);
final _serviceWidget = RegExp(
  r'/(?:chat-widget|zt-widget)(?:/|\?|$)',
  caseSensitive: false,
);

bool _httpPage(Uri url) =>
    (url.isScheme('https') || url.isScheme('http')) &&
    url.host.isNotEmpty &&
    url.userInfo.isEmpty;

bool _businessUrl(Uri url) =>
    _httpPage(url) && url.isScheme('https') && !url.path.contains('%');

String _withoutLastSlash(String path) =>
    path.endsWith('/') ? path.substring(0, path.length - 1) : path;

/// Reject encoded path characters before Dart canonicalizes unreserved escapes.
Uri? parseOnlineBusinessPageContextUrl(String raw) {
  final value = raw.trim();
  final schemeEnd = value.indexOf('://');
  if (schemeEnd < 0) return null;
  final suffixStart = value.indexOf(_urlSuffix, schemeEnd + 3);
  final pathStart = value.indexOf('/', schemeEnd + 3);
  if (pathStart >= 0 && (suffixStart < 0 || pathStart < suffixStart)) {
    final path = value.substring(
      pathStart,
      suffixStart < 0 ? null : suffixStart,
    );
    if (path.contains('%')) return null;
    final hash = value.indexOf('#');
    // The common app's hash selects the protected route; normalize only its query.
    if (_commonPath.hasMatch(path) &&
        hash >= 0 &&
        value.startsWith('/', hash + 1)) {
      final suffix = value.indexOf(_fragmentSuffix, hash + 2);
      if (value.substring(hash + 2, suffix < 0 ? null : suffix).contains('%')) {
        return null;
      }
    }
  }
  final url = Uri.tryParse(value);
  return url != null && _businessUrl(url) ? url : null;
}

String? _scopeOnDeployment(Uri url, String apps, String site) {
  final path = '${url.origin}${_withoutLastSlash(url.path)}';
  for (final app in ['activity', 'level', 'center', 'partner']) {
    if (path == '$apps/$app') return path;
  }
  if (path == '$apps/common') {
    if (_complaint.hasMatch(url.fragment)) return '$path#/complaint';
    if (_alipay.hasMatch(url.fragment)) return '$path#/alipay';
  }
  if (path == '$site$_exam/conditions' ||
      path.startsWith('$site$_exam/conditions/')) {
    return null;
  }
  for (final app in [_documentary, _exam]) {
    if (path == '$site$app' || path.startsWith('$site$app/')) {
      return '$site$app';
    }
  }
  return null;
}

/// Returns the tenant's business-page namespace, including the common-app route.
String? onlineBusinessPageScope(Uri url, Iterable<String> deploymentBases) {
  if (!_businessUrl(url)) return null;
  for (final raw in deploymentBases) {
    final base = parseOnlineBusinessPageContextUrl(raw);
    if (base == null || base.hasQuery || base.hasFragment) continue;
    final apps = '${base.origin}${_withoutLastSlash(base.path)}';
    final site = apps.replaceFirst(_polymerSuffix, '');
    final scope = _scopeOnDeployment(url, apps, site);
    if (scope != null) return scope;
  }
  return null;
}

/// Some Flutter deployments configure a separate host for a single business
/// app. Its exact configured entry must belong to the corresponding namespace.
String? configuredOnlineBusinessBase(Uri entry, Map<String, dynamic> links) {
  for (final app in _configuredBusinessScopes.entries) {
    final raw = links[app.key];
    if (raw is! String || parseOnlineBusinessPageContextUrl(raw) != entry) {
      continue;
    }
    final path = app.value.split('#').first;
    final start = entry.path.lastIndexOf(path);
    if (start < 0) continue;
    final site = '${entry.origin}${entry.path.substring(0, start)}';
    final base = '$site/polymer';
    if (_scopeOnDeployment(entry, base, site) == '$site${app.value}') {
      return base;
    }
  }
  return null;
}

/// Authorizes account context only if all three addresses share one business scope.
bool onlineBusinessPageCanReadAccount({
  required Uri initial,
  required Uri document,
  required Uri current,
  required Iterable<String> deploymentBases,
}) => _sharedBusinessScope(initial, document, current, deploymentBases) != null;

String? _sharedBusinessScope(
  Uri initial,
  Uri document,
  Uri current,
  Iterable<String> deploymentBases,
) {
  final scope = onlineBusinessPageScope(initial, deploymentBases);
  if (scope == null ||
      onlineBusinessPageScope(current, deploymentBases) != scope) {
    return null;
  }
  final documentScope = onlineBusinessPageScope(
    document.replace(fragment: current.fragment),
    deploymentBases,
  );
  return documentScope == scope ? scope : null;
}

/// Validates the order URL. The caller also checks the live order handoff owner.
bool onlineBusinessPageCanReadProfitOrder({
  required Uri initial,
  required Uri document,
  required Uri current,
  required Iterable<String> deploymentBases,
}) {
  final scope = _sharedBusinessScope(
    initial,
    document,
    current,
    deploymentBases,
  );
  if (scope == null || !scope.endsWith(_documentary)) return false;
  final orderPath = '$scope/detail/profitOrder';
  if ([
    initial,
    document,
    current,
  ].any((url) => '${url.origin}${url.path}' != orderPath)) {
    return false;
  }
  try {
    final currentId = current.queryParametersAll['position_id']?.firstOrNull;
    return currentId != null &&
        currentId.isNotEmpty &&
        initial.queryParametersAll['position_id']?.firstOrNull == currentId;
  } on FormatException {
    return false;
  }
}

bool onlineBusinessPageIsLegal(
  Uri url, {
  Iterable<String> legalLinks = const [],
}) =>
    _legalPath.hasMatch(url.path) ||
    legalLinks.any((link) => Uri.tryParse(link.trim()) == url);

bool onlineBusinessPageShowsNavigationBar({
  required Uri url,
  required Iterable<Uri> embeddedBases,
  Iterable<String> legalLinks = const [],
  bool outer = false,
  String requestedBar = '',
  bool customerService = false,
}) {
  if (outer || onlineBusinessPageIsLegal(url, legalLinks: legalLinks)) {
    return true;
  }
  if (requestedBar.isNotEmpty) {
    return const {'1', 'true', 'yes'}.contains(requestedBar.toLowerCase());
  }
  return !customerService &&
      !_serviceWidget.hasMatch(url.toString()) &&
      _httpPage(url) &&
      !embeddedBases.any(
        (base) => _httpPage(base) && base.origin == url.origin,
      );
}
