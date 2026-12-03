/// Source: H5 src/utils/mt5Terminal.ts. Presentation/navigation only; no writes.
enum TerminalHiddenEntry { trading, copyTrading, trialActivity, accountOpening }

const _tradingPaths = {
  '/trade',
  '/trade1',
  '/trade2',
  '/trade3',
  '/transaction',
  '/transaction2',
};
const _entryKeys = [
  'router',
  'link',
  'share_link',
  'router_model',
  'routerModel',
];

String _text(dynamic value) => value is String ? value.trim() : '';
dynamic _field(dynamic value, String key) => value is Map ? value[key] : null;

/// A customer flag or the selected account's explicit terminal channel suffices.
bool isTerminalCustomer(dynamic user, dynamic account) {
  final channel = _field(account, 'trading_channel');
  return _field(user, 'mt5_terminal_customer') == true ||
      channel == 2 ||
      channel is String && num.tryParse(channel.trim()) == 2;
}

String _withoutQuery(String value) => value
    .split(RegExp('[?#]'))
    .first
    .replaceFirst(RegExp(r'/+$'), '')
    .toLowerCase();
Set<String> _copyUrls(Iterable<dynamic> values) => values
    .map(_text)
    .where((value) => value.isNotEmpty)
    .map(_withoutQuery)
    .toSet();

bool _inAppTrading(String value) {
  final path = Uri.tryParse(value)?.path ?? value;
  return _tradingPaths.contains(path.replaceFirst(RegExp(r'/+$'), ''));
}

bool _davmu(String value) {
  final lower = value.toLowerCase();
  final index = lower.indexOf('/davmu');
  if (index < 0) return false;
  final rest = lower.substring(index + '/davmu'.length);
  if (RegExp(r'^/exam/conditions(?:[/?#]|$)').hasMatch(rest)) return false;
  return rest.isEmpty ||
      RegExp(r'^[?#]').hasMatch(rest) ||
      RegExp(r'^/(?:documentary|exam)(?:[/?#]|$)').hasMatch(rest);
}

TerminalHiddenEntry? _hidden(dynamic target, Set<String> copyUrls) {
  if (target is! Map) return null;
  final snake = target['router_model'], camel = target['routerModel'];
  final routers = [
    target['router'],
    _field(snake, 'router'),
    _field(camel, 'router'),
  ].map(_text).where((value) => value.isNotEmpty);
  final links = [
    target['link'],
    _field(snake, 'link'),
    _field(camel, 'link'),
    target['share_link'],
  ].map(_text).where((value) => value.isNotEmpty);
  for (final route in routers) {
    if (route == '/action/accountopen') {
      return TerminalHiddenEntry.accountOpening;
    }
    if (route.startsWith('/') && route != '/web' && _inAppTrading(route)) {
      return TerminalHiddenEntry.trading;
    }
  }
  for (final value in [...routers, ...links]) {
    if (_davmu(value) || copyUrls.contains(_withoutQuery(value))) {
      return TerminalHiddenEntry.copyTrading;
    }
  }
  if ([...routers, ...links].any(
    (value) =>
        RegExp(r'(?:^|[^a-z])trial', caseSensitive: false).hasMatch(value),
  )) {
    return TerminalHiddenEntry.trialActivity;
  }
  return null;
}

/// Classifies the entry itself. Callers separately decide if the user is terminal.
TerminalHiddenEntry? terminalHiddenEntry(
  dynamic target, {
  Iterable<dynamic> copyTradingUrls = const [],
}) => _hidden(target, _copyUrls(copyTradingUrls));

/// Removes hidden entry objects only from arrays, recursively through JSON config.
/// Unchanged containers and siblings retain identity, matching the source filter.
dynamic withoutTerminalEntries(
  dynamic value, {
  Iterable<dynamic> copyTradingUrls = const [],
}) {
  final urls = _copyUrls(copyTradingUrls);
  dynamic visit(dynamic current) {
    if (current is List) {
      var changed = false;
      final next = <dynamic>[];
      for (final item in current) {
        if (item is Map &&
            _entryKeys.any(item.containsKey) &&
            _hidden(item, urls) != null) {
          changed = true;
          continue;
        }
        final filtered = visit(item);
        changed = changed || !identical(filtered, item);
        next.add(filtered);
      }
      return changed ? next : current;
    }
    if (current is Map) {
      Map<String, dynamic>? next;
      for (final entry in current.entries) {
        if (entry.value is! Map && entry.value is! List) continue;
        final filtered = visit(entry.value);
        if (!identical(filtered, entry.value)) {
          next ??= Map<String, dynamic>.from(current);
          next[entry.key] = filtered;
        }
      }
      return next ?? current;
    }
    return current;
  }

  return visit(value);
}
