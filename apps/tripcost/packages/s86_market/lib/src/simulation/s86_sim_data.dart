/// Identities in the independent local simulation. They cannot represent a
/// customer session from the S86 account feature.
enum S86SimAccount {
  gts2('GTS2', '530001'),
  mt5('MT5', '530002');

  const S86SimAccount(this.platform, this.id);

  final String platform;
  final String id;

  int get type => 1;
}

enum S86SimAction {
  placeMarket,
  placePending,
  amendPending,
  amendProtection,
  cancelPending,
  closePosition,
}

enum S86SimSide { buy, sell }

enum S86SimPendingKind { limit, stop }

final class S86SimCommand {
  const S86SimCommand({
    required this.action,
    this.symbol = 'EURUSD',
    this.side = S86SimSide.buy,
    this.lots = '0.01',
    this.price = '0',
    this.targetId,
    this.takeProfit = '0',
    this.stopLoss = '0',
    this.expireTime = 0,
    this.pendingKind = S86SimPendingKind.limit,
  });

  factory S86SimCommand.fromJson(Map<String, Object?> json) => S86SimCommand(
    action: S86SimAction.values.byName(json['action'] as String),
    symbol: json['symbol'] as String,
    side: S86SimSide.values.byName(json['side'] as String),
    lots: json['lots'] as String,
    price: json['price'] as String,
    targetId: json['targetId'] as String?,
    takeProfit: json['takeProfit'] as String,
    stopLoss: json['stopLoss'] as String,
    expireTime: json['expireTime'] as int,
    pendingKind: S86SimPendingKind.values.byName(json['pendingKind'] as String),
  );

  final S86SimAction action;
  final String symbol;
  final S86SimSide side;
  final String lots;
  final String price;
  final String? targetId;
  final String takeProfit;
  final String stopLoss;
  final int expireTime;
  final S86SimPendingKind pendingKind;

  String? validate() {
    if (!RegExp(r'^[A-Za-z0-9._-]{1,32}$').hasMatch(symbol)) {
      return '品种格式无效';
    }
    final needsTarget =
        action != S86SimAction.placeMarket &&
        action != S86SimAction.placePending;
    if (needsTarget && !RegExp(r'^[1-9]\d{0,23}$').hasMatch(targetId ?? '')) {
      return '请选择当前模拟账户的有效订单或持仓';
    }
    switch (action) {
      case S86SimAction.placeMarket:
      case S86SimAction.placePending:
      case S86SimAction.closePosition:
        if (!_decimal(lots, positive: true)) return '请输入大于零的手数';
      case S86SimAction.amendPending:
      case S86SimAction.amendProtection:
      case S86SimAction.cancelPending:
        break;
    }
    if (action != S86SimAction.cancelPending &&
        action != S86SimAction.amendProtection &&
        !_decimal(price, positive: true)) {
      return '请输入大于零的价格';
    }
    if (!_decimal(takeProfit) || !_decimal(stopLoss) || expireTime < 0) {
      return '止盈、止损或到期时间格式无效';
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'action': action.name,
    'symbol': symbol,
    'side': side.name,
    'lots': lots,
    'price': price,
    'targetId': targetId,
    'takeProfit': takeProfit,
    'stopLoss': stopLoss,
    'expireTime': expireTime,
    'pendingKind': pendingKind.name,
  };
}

bool _decimal(String value, {bool positive = false}) =>
    RegExp(r'^\d{1,12}(\.\d{1,12})?$').hasMatch(value) &&
    (!positive || double.parse(value) > 0);

final class S86SimTrade {
  const S86SimTrade({
    required this.id,
    required this.symbol,
    required this.side,
    required this.lots,
    required this.price,
    this.takeProfit = '0',
    this.stopLoss = '0',
    this.expireTime = 0,
    this.pendingKind = S86SimPendingKind.limit,
    this.status = '',
  });

  final String id;
  final String symbol;
  final S86SimSide side;
  final String lots;
  final String price;
  final String takeProfit;
  final String stopLoss;
  final int expireTime;
  final S86SimPendingKind pendingKind;
  final String status;
}

final class S86SimPortfolio {
  const S86SimPortfolio({
    this.positions = const [],
    this.pending = const [],
    this.history = const [],
  });

  final List<S86SimTrade> positions;
  final List<S86SimTrade> pending;
  final List<S86SimTrade> history;
}

enum S86SimOutcome { pending, confirmed, rejected, unknown }

final class S86SimResult {
  const S86SimResult({
    required this.outcome,
    this.receipt = const {},
    this.message = '',
  });

  factory S86SimResult.fromJson(Map<String, Object?> json) => S86SimResult(
    outcome: S86SimOutcome.values.byName(json['outcome'] as String),
    receipt: Map.unmodifiable(json['receipt'] as Map<String, Object?>),
    message: json['message'] as String,
  );

  final S86SimOutcome outcome;
  final Map<String, Object?> receipt;
  final String message;

  bool get unresolved =>
      outcome == S86SimOutcome.pending || outcome == S86SimOutcome.unknown;

  Map<String, Object?> toJson() => {
    'outcome': outcome.name,
    'receipt': receipt,
    'message': message,
  };
}

final class S86SimOperation {
  const S86SimOperation({
    required this.id,
    required this.command,
    required this.result,
  });

  factory S86SimOperation.fromJson(Map<String, Object?> json) =>
      S86SimOperation(
        id: json['id'] as String,
        command: S86SimCommand.fromJson(
          json['command'] as Map<String, Object?>,
        ),
        result: S86SimResult.fromJson(json['result'] as Map<String, Object?>),
      );

  final String id;
  final S86SimCommand command;
  final S86SimResult result;

  Map<String, Object?> toJson() => {
    'id': id,
    'command': command.toJson(),
    'result': result.toJson(),
  };
}

abstract interface class S86SimApi {
  Future<S86SimResult> submit(S86SimAccount account, S86SimCommand command);
  Future<S86SimResult> reconcile(
    S86SimAccount account,
    S86SimOperation operation,
  );
  Future<S86SimPortfolio> portfolio(S86SimAccount account);
}

/// Wire-shaped seam for the local simulation. Requests are dispatched to an
/// in-process endpoint and do not carry customer credentials or an API URL.
abstract interface class S86SimTransport {
  Future<Map<String, Object?>> request(
    S86SimAccount account,
    String method,
    String path, {
    Map<String, Object?> parameters = const {},
  });
}

abstract interface class S86SimStateStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}
