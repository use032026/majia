abstract final class AppLinks {
  static const String _privacyPolicyUrl = String.fromEnvironment(
    'PACEJAR_PRIVACY_POLICY_URL',
    defaultValue: 'https://pgrfx1.com/privacy.html',
  );

  static Uri? privacyPolicyUriFor(
    String languageCode, {
    String? configuredUrl,
  }) {
    final rawUrl = (configuredUrl ?? _privacyPolicyUrl).trim();
    final uri = Uri.tryParse(rawUrl);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }

    try {
      return uri.replace(
        queryParameters: <String, List<String>>{
          ...uri.queryParametersAll,
          'lang': [languageCode == 'zh' ? 'zh' : 'en'],
        },
      );
    } on FormatException {
      return null;
    }
  }
}
