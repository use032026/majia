import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market/s86_market.dart';
import 'package:s86_market_example/account_session.dart';

void main() {
  const packageName = 'com.internal.s86.example';
  final endpoint = Uri.parse('https://account.example.test/api');

  test('secure keys are scoped by normalized endpoint and package', () {
    final namespace = s86AccountStorageNamespace(endpoint, packageName);
    expect(
      s86AccountStorageNamespace(Uri.parse('$endpoint/'), packageName),
      namespace,
    );
    expect(
      s86AccountStorageNamespace(endpoint, '$packageName.other'),
      isNot(namespace),
    );
    expect(
      s86AccountStorageNamespace(
        Uri.parse('https://second.example.test/api'),
        packageName,
      ),
      isNot(namespace),
    );
  });

  test(
    'concurrent device ID reads finish and clear the pending read',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final namespace = s86AccountStorageNamespace(endpoint, packageName);
      final store = SecureS86CredentialStore(namespace);
      final pendingRead = readS86AccountDeviceId(namespace, store);

      expect(readS86AccountDeviceId(namespace, store), same(pendingRead));
      final installationId = await pendingRead.timeout(
        const Duration(seconds: 2),
      );
      expect(installationId, matches(RegExp(r'^[0-9a-f]{32}$')));

      final nextRead = readS86AccountDeviceId(namespace, store);
      expect(nextRead, isNot(same(pendingRead)));
      expect(
        await nextRead.timeout(const Duration(seconds: 2)),
        installationId,
      );
    },
  );

  test(
    'clearing a remembered session preserves the private installation ID',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final namespace = s86AccountStorageNamespace(endpoint, packageName);
      final store = SecureS86CredentialStore(namespace);
      final installationId = await store.readOrCreateDeviceId();
      await store.write(
        const S86Session(
          token: 'synthetic-session-token',
          userId: 'synthetic-user',
          accountId: 'synthetic-account',
          accountType: 1,
          platform: 'GTS2',
        ),
      );

      final reopened = SecureS86CredentialStore(namespace);
      final session = await reopened.read();
      expect(session?.token, 'synthetic-session-token');
      expect(session?.userId, 'synthetic-user');
      expect(session?.accountId, 'synthetic-account');
      expect(session?.accountType, 1);
      expect(session?.platform, 'GTS2');
      expect(await reopened.readOrCreateDeviceId(), installationId);

      final isolated = SecureS86CredentialStore(
        s86AccountStorageNamespace(endpoint, '$packageName.other'),
      );
      expect(await isolated.read(), isNull);
      expect(await isolated.readOrCreateDeviceId(), isNot(installationId));
      await isolated.clear();
      expect(await reopened.read(), isNotNull);

      await reopened.clear();
      expect(await store.read(), isNull);
      expect(await store.readOrCreateDeviceId(), installationId);
    },
  );
}
