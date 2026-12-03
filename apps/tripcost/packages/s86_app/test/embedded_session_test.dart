import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:s86_app/core/api_client.dart';
import 'package:s86_app/s86_app.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the embedded S86 session restores only from secure storage', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    const config = S86RuntimeConfig(
      apiBaseUrl: 'https://api.s86.example',
      h5BaseUrl: 'https://h5.s86.example',
      staticBaseUrl: 'https://static.s86.example',
      webSocketUrl: 'wss://quote.s86.example',
      packageName: 'example.s86',
      passwordSecret: 'unit-test-only',
    );
    final app = ApiClient(config);
    final reopened = ApiClient(config);
    final afterLogout = ApiClient(config);
    addTearDown(app.close);
    addTearDown(reopened.close);
    addTearDown(afterLogout.close);

    await app.restore();
    await app.installSession({
      'token': 'unit-test-token',
      'user_id': 'test-user',
      'transaction_platform': 'GTS2',
    });
    final preferences = await SharedPreferences.getInstance();
    expect(
      preferences.getKeys().where((key) => key.endsWith('.session')),
      isEmpty,
    );

    await reopened.restore();
    expect(reopened.token, 'unit-test-token');
    await reopened.clearSession();
    await afterLogout.restore();
    expect(afterLogout.hasSession, isFalse);
  });
}
