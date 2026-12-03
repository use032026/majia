import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const _namespace = 'TripCostS86AppCredentials';

FlutterSecureStorage s86SecureStorage(String service) => FlutterSecureStorage(
  aOptions: const AndroidOptions(
    resetOnError: false,
    storageNamespace: _namespace,
  ),
  iOptions: IOSOptions(
    accountName: '$_namespace.$service',
    accessibility: KeychainAccessibility.unlocked_this_device,
    synchronizable: false,
  ),
  webOptions: const WebOptions(dbName: _namespace, publicKey: _namespace),
);
