import 'package:s86_market/s86_host.dart';
import 'package:s86_market/s86_market.dart';

export 'package:s86_market/s86_host.dart'
    show
        readS86AccountDeviceId,
        s86AccountStorageNamespace,
        SecureS86CredentialStore,
        supportsS86AccountSessions;

const s86GuestApiEndpoint = String.fromEnvironment(
  'S86_GUEST_API_BASE_URL',
  defaultValue: 'https://api-x.761242.com',
);
const s86GuestPackageName = String.fromEnvironment(
  'S86_GUEST_PACKAGE_NAME',
  defaultValue: 'com.s869.lite.test',
);
const s86AccountApiEndpoint = String.fromEnvironment(
  'S86_ACCOUNT_API_BASE_URL',
  defaultValue: s86GuestApiEndpoint,
);
const s86AccountPackageName = String.fromEnvironment(
  'S86_ACCOUNT_PACKAGE_NAME',
  defaultValue: s86GuestPackageName,
);
const s86AccountPasswordSecret = String.fromEnvironment(
  'S86_ACCOUNT_PASSWORD_SECRET',
);

Future<S86AccountController> createAccountSession() =>
    createConfiguredAccountSession(
      baseUri: Uri.parse(s86AccountApiEndpoint),
      packageName: s86AccountPackageName,
      passwordSecret: s86AccountPasswordSecret,
    );
