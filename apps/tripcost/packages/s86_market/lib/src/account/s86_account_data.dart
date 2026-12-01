enum S86LoginKind { email, phone, customerNumber }

final class S86Login {
  const S86Login({
    required this.kind,
    required this.identifier,
    required this.password,
    this.dialingCode = '',
  });

  final S86LoginKind kind;
  final String identifier;
  final String password;
  final String dialingCode;
}

final class S86Account {
  const S86Account({
    required this.id,
    required this.type,
    required this.platform,
    this.name = '',
    this.isCurrent = false,
    this.selection = const {},
  });

  final String id;
  final int type;
  final String platform;
  final String name;
  final bool isCurrent;

  /// Original account row used by the account-switch endpoint.
  final Map<String, Object?> selection;
}

final class S86Session {
  const S86Session({
    required this.token,
    required this.userId,
    required this.accountId,
    required this.accountType,
    required this.platform,
  });

  final String token;
  final String userId;
  final String accountId;
  final int accountType;
  final String platform;

  bool matches(S86Account account) =>
      accountId == account.id &&
      accountType == account.type &&
      platform.toUpperCase() == account.platform.toUpperCase();
}

final class S86Order {
  const S86Order({
    required this.id,
    required this.symbol,
    this.direction,
    this.lots,
    this.openPrice,
    this.currentPrice,
    this.closePrice,
    this.profit,
    this.openedAt,
    this.closedAt,
  });

  final String id;
  final String symbol;
  final int? direction;
  final String? lots;
  final String? openPrice;
  final String? currentPrice;
  final String? closePrice;
  final String? profit;
  final DateTime? openedAt;
  final DateTime? closedAt;
}

final class S86OrderPage {
  const S86OrderPage({required this.orders, required this.count});

  final List<S86Order> orders;
  final int count;
}

final class S86AccountException implements Exception {
  const S86AccountException(this.message);

  final String message;

  @override
  String toString() => message;
}

final class S86SessionExpired implements Exception {
  const S86SessionExpired();
}

abstract interface class S86AccountApi {
  Future<S86Session> login(S86Login login);
  Future<List<S86Account>> listAccounts(S86Session session);
  Future<S86Account> currentAccount(S86Session session);
  Future<S86Session> switchAccount(S86Session session, S86Account account);
  Future<void> logout(S86Session session);
  Future<S86OrderPage> positions(
    S86Session session, {
    required int offset,
    int limit = 20,
  });
  Future<S86OrderPage> history(
    S86Session session, {
    required int offset,
    int limit = 20,
  });
  void close();
}

abstract interface class S86CredentialStore {
  Future<S86Session?> read();
  Future<void> write(S86Session session);
  Future<void> clear();
}

abstract interface class S86AccountPreferences {
  Future<bool> readRememberSession();
  Future<void> writeRememberSession(bool value);
}
