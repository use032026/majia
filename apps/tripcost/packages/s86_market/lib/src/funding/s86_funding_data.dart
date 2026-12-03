import 'dart:typed_data';

enum S86FundingOperation { identity, deposit, withdrawal }

enum S86IdentityStatus {
  unsubmitted,
  reviewing,
  verified,
  rejected,
  unavailable,
}

enum S86FundingResult { checking, pending, completed, rejected, unknown }

final class S86FundingPending {
  const S86FundingPending(this.operation, {this.reference});

  final S86FundingOperation operation;
  final String? reference;
}

/// A record contains the operation and service reference only. Reservations must
/// be atomic within the host even if a previous route is still finishing.
abstract interface class S86FundingJournal {
  Future<S86FundingPending?> read();
  Future<bool> reserve(S86FundingPending pending);
  Future<void> attachReference(String reference);
  Future<void> clear();
}

typedef S86FundingImage = ({Uint8List bytes, String name, String? mime});
typedef S86FundingImagePicker = Future<S86FundingImage?> Function();

typedef S86DepositChannel = ({
  String id,
  String label,
  String currency,
  String minimum,
  String maximum,
  bool custom,
  List<String> fixedAmounts,
});

typedef S86BankRecipient = ({String id, String label});

final class S86FundingQuote {
  const S86FundingQuote({
    required this.operation,
    required this.methodId,
    required this.input,
    required this.inputCurrency,
    required this.accountAmount,
    required this.accountCurrency,
  });

  final S86FundingOperation operation;
  final String methodId;
  final String input;
  final String inputCurrency;
  final String accountAmount;
  final String accountCurrency;
}

/// Only a service-returned checkout from an explicitly configured origin may
/// open. A matching return URI is a signal to read the fund-flow result.
final class S86FundingCheckoutPolicy {
  S86FundingCheckoutPolicy({
    required Uri checkoutOrigin,
    required Uri returnAddress,
  }) : _origin = _checkedOrigin(checkoutOrigin),
       _returnAddress = _checkedReturn(returnAddress);

  final String _origin;
  final Uri _returnAddress;

  Uri get returnAddress => _returnAddress;

  static bool _https(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      !uri.authority.contains('@') &&
      !uri.hasFragment;

  static String _checkedOrigin(Uri uri) {
    if (!_https(uri) ||
        uri.hasQuery ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      throw ArgumentError('Invalid payment checkout origin');
    }
    return uri.origin;
  }

  static Uri _checkedReturn(Uri uri) {
    if (!_https(uri) || uri.hasQuery || uri.path.isEmpty || uri.path == '/') {
      throw ArgumentError('Invalid payment return address');
    }
    return uri;
  }

  Uri? checkout(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null || !_https(uri) || uri.origin != _origin) return null;
    if (uri.origin == _returnAddress.origin &&
        uri.path == _returnAddress.path) {
      return null;
    }
    return uri;
  }

  bool matchesReturn(Uri checkout, Uri candidate) {
    if (!_https(candidate) ||
        candidate.origin != _returnAddress.origin ||
        candidate.path != _returnAddress.path ||
        candidate.queryParametersAll.length != 1) {
      return false;
    }
    final launch = checkout.queryParametersAll['state'];
    final returned = candidate.queryParametersAll['state'];
    return launch?.length == 1 &&
        returned?.length == 1 &&
        RegExp(r'^[A-Za-z0-9_-]{16,160}$').hasMatch(launch!.single) &&
        launch.single == returned!.single;
  }
}
