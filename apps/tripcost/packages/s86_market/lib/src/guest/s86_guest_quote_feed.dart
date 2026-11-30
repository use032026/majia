import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'guest_market_data.dart';

/// Transport seam for testing handshakes and route cancellation without a
/// connection to the quote service.
abstract interface class GuestQuoteSocket {
  Future<void> get ready;
  Stream<Object?> get messages;
  void send(String message);
  Future<void> close();
}

class _ChannelSocket implements GuestQuoteSocket {
  _ChannelSocket(Uri uri) : _channel = WebSocketChannel.connect(uri);

  final WebSocketChannel _channel;

  @override
  Future<void> get ready => _channel.ready;

  @override
  Stream<Object?> get messages => _channel.stream;

  @override
  void send(String message) => _channel.sink.add(message);

  @override
  Future<void> close() async => _channel.sink.close(1000);
}

enum _Phase { opening, hello, subscribing, live }

class _QuoteConnection {
  _QuoteConnection(this.symbols);

  final Set<String> symbols;
  final List<Object?> earlyQuotes = [];
  _Phase phase = _Phase.opening;
  String? requestId;
  Set<String> accepted = const {};
  GuestQuoteSocket? socket;
  StreamSubscription<Object?>? subscription;
  Timer? deadline;
  Timer? heartbeat;
}

/// GTS2 quote-only session. Each connection gets its own short-lived ticket
/// and watches the currently visible symbols.
class S86GuestQuoteFeed implements GuestQuoteFeed {
  S86GuestQuoteFeed({
    required Future<Uri> Function() getTicket,
    GuestQuoteSocket Function(Uri)? connect,
    Duration handshakeTimeout = const Duration(seconds: 10),
    Duration heartbeatInterval = const Duration(seconds: 25),
    Duration silenceTimeout = const Duration(seconds: 60),
    Duration retryDelay = const Duration(seconds: 1),
  }) : _getTicket = getTicket,
       _connect = connect ?? _ChannelSocket.new,
       _handshakeTimeout = handshakeTimeout,
       _heartbeatInterval = heartbeatInterval,
       _silenceTimeout = silenceTimeout,
       _retryDelay = retryDelay;

  static const _topic = 'gts2.quote';
  static const _maxBufferedFrames = 100;
  static const _maxRetries = 10;
  static const _maxRetryDelay = Duration(seconds: 30);

  final Future<Uri> Function() _getTicket;
  final GuestQuoteSocket Function(Uri) _connect;
  final Duration _handshakeTimeout;
  final Duration _heartbeatInterval;
  final Duration _silenceTimeout;
  final Duration _retryDelay;
  final _events =
      StreamController<({int generation, GuestFeedUpdate update})>.broadcast();

  Set<String> _symbols = const {};
  _QuoteConnection? _connection;
  Timer? _retry;
  int _generation = 0;
  int _retries = 0;
  int _requestNumber = 0;
  bool _disposed = false;

  @override
  late final Stream<GuestFeedUpdate> updates = _events.stream
      .where((event) => event.generation == _generation)
      .map((event) => event.update);

  @override
  void watch(List<String> symbols) {
    if (_disposed) return;
    final requested = symbols.map((symbol) => symbol.trim()).toSet()
      ..remove('');
    if (requested.length == _symbols.length &&
        _symbols.containsAll(requested)) {
      return;
    }
    _symbols = requested;
    _retries = 0;
    _stop();
    if (_symbols.isEmpty) {
      _emit(GuestFeedStatus.inactive);
    } else {
      _start(GuestFeedStatus.connecting);
    }
  }

  @override
  void reconnect() {
    if (_disposed || _symbols.isEmpty) return;
    _retries = 0;
    _stop();
    _start(GuestFeedStatus.reconnecting);
  }

  void _start(GuestFeedStatus status) {
    final connection = _QuoteConnection(_symbols);
    _connection = connection;
    _emit(status);
    connection.deadline = Timer(_handshakeTimeout, () => _failed(connection));
    unawaited(_open(connection));
  }

  Future<void> _open(_QuoteConnection connection) async {
    try {
      final endpoint = await _getTicket();
      if (!identical(_connection, connection)) return;
      if (!endpoint.isScheme('wss') ||
          endpoint.host.isEmpty ||
          endpoint.userInfo.isNotEmpty ||
          endpoint.hasFragment) {
        _failed(connection);
        return;
      }
      final socket = _connect(endpoint);
      connection.socket = socket;
      connection.subscription = socket.messages.listen(
        (message) => _receive(connection, message),
        onError: (Object _, StackTrace _) => _failed(connection),
        onDone: () => _failed(connection),
      );
      await socket.ready;
      if (!identical(_connection, connection)) return;
      connection.phase = _Phase.hello;
      connection.requestId = _nextId();
      _send(connection, {
        'op': 'hello',
        'reqId': connection.requestId,
        'protocolVersion': 1,
        'schemaVersion': 1,
        'encodings': ['json_debug'],
        'compressions': ['none'],
      });
    } catch (_) {
      _failed(connection);
    }
  }

  void _receive(_QuoteConnection connection, Object? data) {
    if (!identical(_connection, connection)) return;
    final frame = _decode(data);
    if (frame == null) return;

    final operation = frame['op'] ?? frame['type'];
    final isQuote = operation == 'push' && frame['topic'] == _topic;
    final payload = frame['payload'] ?? frame['data'] ?? frame;
    if (connection.phase == _Phase.live) {
      if (operation == 'error') {
        _failed(connection);
      } else if (isQuote || operation == 'pong') {
        _expectActivity(connection);
        if (isQuote) _publishQuotes(connection, payload);
      }
      return;
    }
    if (connection.phase == _Phase.subscribing && isQuote) {
      if (connection.earlyQuotes.length >= _maxBufferedFrames) {
        _failed(connection);
      } else {
        connection.earlyQuotes.add(payload);
      }
      return;
    }

    final requestId = connection.requestId;
    if (requestId == null || frame['reqId'] != requestId) return;
    if (operation == 'error') {
      _failed(connection);
      return;
    }
    if (connection.phase == _Phase.hello && operation == 'ready') {
      final account = frame['currentAccount'];
      final encoding = frame['selectedEncoding'];
      if ((account is Map && account['bound'] == true) ||
          (encoding != null && encoding != 'json_debug')) {
        _failed(connection);
        return;
      }
      connection.phase = _Phase.subscribing;
      connection.requestId = _nextId();
      _send(connection, {
        'op': 'subscribe',
        'reqId': connection.requestId,
        'topic': _topic,
        'scope': 'symbols',
        'symbols': connection.symbols.toList(),
        'mode': 'json_debug',
      });
    } else if (connection.phase == _Phase.subscribing && operation == 'ack') {
      final accepted = _acceptedSymbols(frame, connection.symbols);
      if (accepted == null || accepted.isEmpty) {
        _failed(connection);
        return;
      }
      connection.accepted = accepted;
      connection.phase = _Phase.live;
      _retries = 0;
      _expectActivity(connection);
      connection.heartbeat = Timer.periodic(_heartbeatInterval, (_) {
        _send(connection, {'op': 'ping', 'reqId': _nextId()});
      });
      _emit(GuestFeedStatus.live);
      for (final buffered in connection.earlyQuotes) {
        _publishQuotes(connection, buffered);
      }
      connection.earlyQuotes.clear();
    }
  }

  static Map<String, Object?>? _decode(Object? data) {
    try {
      final encoded = switch (data) {
        final String text => text,
        final List<int> bytes => utf8.decode(bytes),
        _ => null,
      };
      if (encoded == null) return null;
      final value = jsonDecode(encoded);
      return value is Map<String, Object?> ? value : null;
    } on FormatException {
      return null;
    }
  }

  // A partial read-only ACK is valid only when every requested symbol has an
  // explicit, unique outcome. Only symbols confirmed by the server can update.
  static Set<String>? _acceptedSymbols(
    Map<String, Object?> frame,
    Set<String> requested,
  ) {
    final subscribed = frame['subscribed'];
    final rejected = frame['rejected'];
    if (frame['topic'] != _topic ||
        frame['scope'] != 'symbols' ||
        (frame['ackOp'] != null && frame['ackOp'] != 'subscribe') ||
        subscribed is! List ||
        rejected is! List ||
        frame['symbolCount'] != subscribed.length) {
      return null;
    }
    final accepted = <String>{};
    final accounted = <String>{};
    for (final entries in [subscribed, rejected]) {
      for (final entry in entries) {
        final symbol = switch (entry) {
          final String text => text.trim(),
          {'symbol': final String text} => text.trim(),
          _ => '',
        };
        if (!requested.contains(symbol) || !accounted.add(symbol)) return null;
        if (identical(entries, subscribed)) accepted.add(symbol);
      }
    }
    return accounted.length == requested.length ? accepted : null;
  }

  void _publishQuotes(_QuoteConnection connection, Object? payload) {
    final items = payload is Map ? payload['items'] ?? payload : payload;
    final quotes = <String, GuestQuote>{};
    for (final row in items is List ? items : [items]) {
      if (row is! Map<String, Object?>) continue;
      final quote = GuestQuote.fromJson(row);
      if (!connection.accepted.contains(quote.symbol)) continue;
      if (quotes.containsKey(quote.symbol)) {
        _emit(GuestFeedStatus.live, quotes);
        quotes.clear();
      }
      quotes[quote.symbol] = quote;
    }
    if (quotes.isNotEmpty) _emit(GuestFeedStatus.live, quotes);
  }

  void _expectActivity(_QuoteConnection connection) {
    connection.deadline?.cancel();
    connection.deadline = Timer(_silenceTimeout, () => _failed(connection));
  }

  String _nextId() => 'tripcost-guest-${++_requestNumber}';

  void _send(_QuoteConnection connection, Map<String, Object?> frame) {
    if (!identical(_connection, connection)) return;
    try {
      connection.socket!.send(jsonEncode(frame));
    } catch (_) {
      _failed(connection);
    }
  }

  void _failed(_QuoteConnection connection) {
    if (!identical(_connection, connection)) return;
    _stop();
    _emit(GuestFeedStatus.reconnecting);
    if (_retries >= _maxRetries) return;
    final delay = _retryDelay * (1 << _retries++);
    _retry = Timer(delay < _maxRetryDelay ? delay : _maxRetryDelay, () {
      _retry = null;
      _start(GuestFeedStatus.reconnecting);
    });
  }

  void _emit(
    GuestFeedStatus status, [
    Map<String, GuestQuote> quotes = const {},
  ]) {
    _events.add((
      generation: _generation,
      update: GuestFeedUpdate(status: status, quotes: Map.unmodifiable(quotes)),
    ));
  }

  void _stop() {
    _generation++;
    _retry?.cancel();
    _retry = null;
    final connection = _connection;
    _connection = null;
    if (connection == null) return;
    connection.deadline?.cancel();
    connection.heartbeat?.cancel();
    connection.earlyQuotes.clear();
    final subscription = connection.subscription;
    final socket = connection.socket;
    if (subscription != null) {
      unawaited(subscription.cancel().catchError((Object _) {}));
    }
    if (socket != null) unawaited(_close(socket));
  }

  static Future<void> _close(GuestQuoteSocket socket) async {
    try {
      await socket.close();
    } catch (_) {
      // The owner is already detached, even if the peer closed first.
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _symbols = const {};
    _stop();
    unawaited(_events.close());
  }
}
