import 'package:flutter_test/flutter_test.dart';
import 'package:pjrfx/config/app_links.dart';

void main() {
  test('the default privacy URL follows the app language', () {
    expect(
      AppLinks.privacyPolicyUriFor('zh').toString(),
      'https://pgrfx1.com/privacy.html?lang=zh',
    );
    expect(
      AppLinks.privacyPolicyUriFor('en').toString(),
      'https://pgrfx1.com/privacy.html?lang=en',
    );
  });

  test('privacy URL requires a complete HTTPS link', () {
    expect(AppLinks.privacyPolicyUriFor('zh', configuredUrl: ''), isNull);
    expect(
      AppLinks.privacyPolicyUriFor(
        'zh',
        configuredUrl: 'http://example.com/privacy',
      ),
      isNull,
    );
  });

  test('the privacy URL cannot contain credentials', () {
    expect(
      AppLinks.privacyPolicyUriFor(
        'en',
        configuredUrl: 'https://username:password@example.com/privacy.html',
      ),
      isNull,
    );
  });

  test('the privacy URL rejects malformed UTF-8 in the query', () {
    expect(
      AppLinks.privacyPolicyUriFor(
        'en',
        configuredUrl: 'https://example.com/privacy.html?source=%FF',
      ),
      isNull,
    );
  });

  test('privacy URL preserves repeated query values and replaces lang', () {
    final uri = AppLinks.privacyPolicyUriFor(
      'en',
      configuredUrl:
          'https://example.com/privacy.html?source=app&source=listing&lang=zh',
    );

    expect(uri, isNotNull);
    expect(uri!.queryParametersAll['source'], ['app', 'listing']);
    expect(uri.queryParametersAll['lang'], ['en']);
  });
}
