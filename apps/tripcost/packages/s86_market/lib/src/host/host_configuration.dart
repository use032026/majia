const guestEndpoint = String.fromEnvironment('S86_GUEST_API_BASE_URL');
const guestPackage = String.fromEnvironment('S86_GUEST_PACKAGE_NAME');
const accountEndpoint = String.fromEnvironment('S86_ACCOUNT_API_BASE_URL');
const accountPackage = String.fromEnvironment('S86_ACCOUNT_PACKAGE_NAME');
const accountPasswordSecret = String.fromEnvironment(
  'S86_ACCOUNT_PASSWORD_SECRET',
);

Uri? httpsEndpoint(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  return uri;
}
