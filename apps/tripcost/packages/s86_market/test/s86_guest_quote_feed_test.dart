import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market/src/guest/guest_market_data.dart';
import 'package:s86_market/src/guest/s86_guest_quote_feed.dart';

class _Socket implements GuestQuoteSocket {
  final incoming = StreamController<Object?>();
  final sent = <Map<String, Object?>>[];
  bool closed = false;

  @override
  Future<void> get ready async {}

  @override
  Stream<Object?> get messages => incoming.stream;

  @override
  void send(String message) {
    sent.add(jsonDecode(message) as Map<String, Object?>);
  }

  void frame(Map<String, Object?> message) {
    if (!incoming.isClosed) incoming.add(jsonEncode(message));
  }

  void acknowledgeHello({String? requestId}) {
    frame({
      'op': 'ready',
      'reqId': requestId ?? sent.first['reqId'],
      'selectedEncoding': 'json_debug',
      'currentAccount': {'bound': false},
    });
  }

  void acknowledgeQuotes(
    List<String> subscribed, {
    List<Object> rejected = const [],
    String? requestId,
  }) {
    frame({
      'op': 'ack',
      'reqId': requestId ?? sent.last['reqId'],
      'ackOp': 'subscribe',
      'topic': 'gts2.quote',
      'scope': 'symbols',
      'symbolCount': subscribed.length,
      'subscribed': subscribed,
      'rejected': rejected,
    });
  }

  void quote(String symbol, int version) {
    frame({
      'op': 'push',
      'topic': 'gts2.quote',
      'payload': {
        's': symbol,
        'p': '1.23456',
        't': 1700000000000,
        'v': version,
      },
    });
  }

  @override
  Future<void> close() async {
    closed = true;
    await incoming.close();
  }
}

class _Fixture {
  _Fixture() {
    feed = S86GuestQuoteFeed(
      getTicket: () async {
        ticketCount += 1;
        return Uri.parse('wss://quote.test/ws?ticket=fixture-$ticketCount');
      },
      connect: (uri) {
        endpoints.add(uri);
        final socket = _Socket();
        sockets.add(socket);
        return socket;
      },
      handshakeTimeout: const Duration(seconds: 5),
      heartbeatInterval: const Duration(seconds: 2),
      silenceTimeout: const Duration(seconds: 6),
    );
    feed.updates.listen(updates.add);
  }

  late final S86GuestQuoteFeed feed;
  final updates = <GuestFeedUpdate>[];
  final sockets = <_Socket>[];
  final endpoints = <Uri>[];
  int ticketCount = 0;
}

void main() {
  testWidgets('a correlated partial ACK releases only approved symbols', (
    tester,
  ) async {
    final fixture = _Fixture();
    addTearDown(fixture.feed.dispose);
    fixture.feed.watch(['EURUSD', 'XAUUSD', 'EURUSD']);
    await tester.pump();

    final socket = fixture.sockets.single;
    expect(socket.sent.single, {
      'op': 'hello',
      'reqId': isA<String>(),
      'protocolVersion': 1,
      'schemaVersion': 1,
      'encodings': ['json_debug'],
      'compressions': ['none'],
    });
    socket.acknowledgeHello(requestId: 'old-hello');
    await tester.pump();
    expect(socket.sent, hasLength(1));

    socket.acknowledgeHello();
    await tester.pump();
    expect(socket.sent.last, {
      'op': 'subscribe',
      'reqId': isA<String>(),
      'topic': 'gts2.quote',
      'scope': 'symbols',
      'symbols': ['EURUSD', 'XAUUSD'],
      'mode': 'json_debug',
    });
    socket.quote('EURUSD', 1);
    socket.quote('XAUUSD', 2);
    socket.acknowledgeQuotes(
      ['EURUSD'],
      rejected: ['XAUUSD'],
      requestId: 'old-ack',
    );
    await tester.pump();
    expect(fixture.updates.map((update) => update.status), [
      GuestFeedStatus.connecting,
    ]);

    socket.acknowledgeQuotes(
      ['EURUSD'],
      rejected: [
        {'symbol': 'XAUUSD', 'code': 'SYMBOL_NOT_VISIBLE'},
      ],
    );
    await tester.pump();
    expect(fixture.updates.last.quotes.keys, ['EURUSD']);
    expect(fixture.updates.last.quotes['EURUSD']?.version, BigInt.one);
    expect(fixture.updates.last.status, GuestFeedStatus.live);

    socket.quote('XAUUSD', 3);
    socket.quote('USDJPY', 4);
    fixture.feed.watch(['XAUUSD', 'EURUSD']);
    await tester.pump();
    expect(fixture.sockets, hasLength(1));
    expect(fixture.updates.last.quotes['EURUSD']?.version, BigInt.one);
    fixture.feed.dispose();
  });

  testWidgets('incomplete subscriptions fail closed and obtain a new ticket', (
    tester,
  ) async {
    final fixture = _Fixture();
    addTearDown(fixture.feed.dispose);
    fixture.feed.watch(['EURUSD', 'XAUUSD']);
    await tester.pump();

    final previous = fixture.sockets.single;
    previous.acknowledgeHello();
    await tester.pump();
    previous.quote('EURUSD', 1);
    previous.acknowledgeQuotes(['EURUSD']);
    await tester.pump();
    expect(previous.closed, isTrue);
    expect(fixture.updates.any((update) => update.quotes.isNotEmpty), isFalse);
    expect(fixture.updates.last.status, GuestFeedStatus.reconnecting);
    await tester.pump(const Duration(seconds: 1));
    expect(fixture.ticketCount, 2);
    expect(fixture.endpoints.first, isNot(fixture.endpoints.last));
    expect(fixture.sockets.last.sent.single['op'], 'hello');

    fixture.feed.watch([]);
    await tester.pump();
    expect(fixture.sockets.last.closed, isTrue);
    expect(fixture.updates.last.status, GuestFeedStatus.inactive);
    await tester.pump(const Duration(minutes: 1));
    expect(fixture.ticketCount, 2);
    fixture.feed.dispose();
  });

  testWidgets(
    'changed demand invalidates old socket updates and late tickets',
    (tester) async {
      final firstTicket = Completer<Uri>();
      final endpoints = <Uri>[];
      final sockets = <_Socket>[];
      final updates = <GuestFeedUpdate>[];
      var requests = 0;
      final endpoint = Uri.parse('wss://quote.test/ws?ticket=current');
      final feed = S86GuestQuoteFeed(
        getTicket: () =>
            ++requests == 1 ? firstTicket.future : Future.value(endpoint),
        connect: (uri) {
          endpoints.add(uri);
          final socket = _Socket();
          sockets.add(socket);
          return socket;
        },
      );
      addTearDown(feed.dispose);
      feed.updates.listen(updates.add);

      feed.watch(['EURUSD']);
      feed.watch(['XAUUSD']);
      firstTicket.complete(Uri.parse('wss://quote.test/ws?ticket=expired'));
      await tester.pump();
      expect(endpoints, [endpoint]);

      final previous = sockets.single;
      previous.acknowledgeHello();
      await tester.pump();
      previous.acknowledgeQuotes(['XAUUSD']);
      await tester.pump();
      previous.quote('XAUUSD', 100);
      feed.watch(['XAUUSD', 'EURUSD']);
      await tester.pump();
      expect(previous.closed, isTrue);
      expect(sockets, hasLength(2));

      final current = sockets.last;
      current.acknowledgeHello();
      await tester.pump();
      current.acknowledgeQuotes(['XAUUSD', 'EURUSD']);
      current.quote('XAUUSD', 1);
      await tester.pump();
      expect(
        updates
            .expand((update) => update.quotes.values)
            .map((quote) => quote.version),
        [BigInt.one],
      );
      feed.dispose();
      expect(current.closed, isTrue);
    },
  );

  testWidgets('heartbeat expiry reconnects only while a route is watching', (
    tester,
  ) async {
    final fixture = _Fixture();
    addTearDown(fixture.feed.dispose);
    fixture.feed.watch(['EURUSD']);
    await tester.pump();
    final socket = fixture.sockets.single;
    socket.acknowledgeHello();
    await tester.pump();
    socket.acknowledgeQuotes(['EURUSD']);
    await tester.pump();

    await tester.pump(const Duration(seconds: 4));
    expect(socket.sent.where((frame) => frame['op'] == 'ping'), hasLength(2));
    socket.frame({'op': 'pong', 'reqId': socket.sent.last['reqId']});
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(socket.closed, isFalse);
    await tester.pump(const Duration(seconds: 3));
    expect(socket.closed, isTrue);
    expect(fixture.updates.last.status, GuestFeedStatus.reconnecting);
    await tester.pump(const Duration(seconds: 1));
    expect(fixture.ticketCount, 2);

    // The replacement never sends READY. It times out but a visible route can
    // still initiate an immediate fresh connection.
    await tester.pump(const Duration(seconds: 5));
    expect(fixture.sockets.last.closed, isTrue);
    fixture.feed.reconnect();
    await tester.pump();
    expect(fixture.ticketCount, 3);
    fixture.feed.watch([]);
    await tester.pump();
    await tester.pump(const Duration(minutes: 1));
    expect(fixture.ticketCount, 3);
    expect(fixture.sockets.every((candidate) => candidate.closed), isTrue);
    fixture.feed.dispose();
  });
}
