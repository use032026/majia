import 'package:s86_market/s86_host.dart';

import 'account_session.dart';

const _sandboxEndpoint = String.fromEnvironment('S86_FUNDING_SANDBOX_URL');
const _sandboxPackage = String.fromEnvironment('S86_FUNDING_SANDBOX_PACKAGE');
const _checkoutOrigin = String.fromEnvironment('S86_FUNDING_CHECKOUT_ORIGIN');
const _returnAddress = String.fromEnvironment('S86_FUNDING_RETURN_URL');

S86HostFundingSandbox? get exampleFundingSandbox {
  if (!supportsS86RemoteFundingWebView ||
      _sandboxEndpoint.isEmpty ||
      _sandboxPackage.isEmpty ||
      _checkoutOrigin.isEmpty ||
      _returnAddress.isEmpty ||
      _sandboxEndpoint != s86AccountApiEndpoint ||
      _sandboxPackage != s86AccountPackageName ||
      _sandboxEndpoint == s86GuestApiEndpoint ||
      _sandboxPackage == s86GuestPackageName ||
      s86AccountPasswordSecret.isEmpty) {
    return null;
  }
  return const S86HostFundingSandbox(
    endpoint: _sandboxEndpoint,
    packageName: _sandboxPackage,
    checkoutOrigin: _checkoutOrigin,
    returnAddress: _returnAddress,
    passwordSecret: s86AccountPasswordSecret,
  );
}
