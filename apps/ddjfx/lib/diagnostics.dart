import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'domain.dart';

class ProbeCancelled implements Exception {
  const ProbeCancelled();
}

class EndpointProbe {
  EndpointProbe({
    this.stageTimeout = const Duration(seconds: 8),
    this.totalTimeout = const Duration(seconds: 30),
    SecurityContext? securityContext,
  }) : _securityContext = securityContext;

  final Duration stageTimeout;
  final Duration totalTimeout;
  final SecurityContext? _securityContext;
  _ProbeOperation? _active;

  Future<Snapshot> run(Endpoint endpoint) async {
    if (_active != null) {
      throw StateError('probe_in_progress');
    }

    final operation = _ProbeOperation(stageTimeout, totalTimeout);
    _active = operation;
    try {
      return await _probe(endpoint, operation);
    } finally {
      _active = null;
    }
  }

  void cancel() {
    _active?.cancel();
  }

  Future<Snapshot> _probe(Endpoint endpoint, _ProbeOperation operation) async {
    final started = DateTime.now().toUtc();
    final id = '${started.microsecondsSinceEpoch}-${_random.nextInt(1 << 32)}';
    var dnsObserved = false;
    var ipv4 = const <String>[];
    var ipv6 = const <String>[];
    final hops = <Hop>[];
    final certificates = <String, CertificateInfo>{};

    Snapshot finish({String? error, Hop? response}) {
      operation.checkCancellation();
      final String status;
      if (error == null) {
        status = 'completed';
      } else {
        status = dnsObserved || hops.isNotEmpty ? 'partial' : 'failed';
      }
      return Snapshot(
        id: id,
        key: endpoint.key,
        url: endpoint.url,
        host: endpoint.host,
        hasQuery: endpoint.hasQuery,
        detectedAt: started,
        status: status,
        error: error,
        statusCode: response?.statusCode,
        durationMs: response?.durationMs,
        finalUrl: response?.url,
        ipv4: ipv4,
        ipv6: ipv6,
        dnsObserved: dnsObserved,
        hops: List.unmodifiable(hops),
        certificates: List.unmodifiable(certificates.values),
        headers: response?.headers ?? const {},
      );
    }

    try {
      final literal = InternetAddress.tryParse(endpoint.host);
      final addresses = literal == null
          ? await operation.wait(() => InternetAddress.lookup(endpoint.host))
          : [literal];
      if (addresses.isEmpty) {
        return finish(error: 'dns');
      }
      ipv4 = _addressesOfType(addresses, InternetAddressType.IPv4);
      ipv6 = _addressesOfType(addresses, InternetAddressType.IPv6);
      dnsObserved = true;
    } on TimeoutException {
      return finish(error: 'timeout');
    } on SocketException {
      return finish(error: 'dns');
    }

    var current = endpoint.requestUri;
    final visited = <Uri>{current};
    var followed = 0;

    try {
      while (true) {
        final authority = current.authority;
        final response = await _request(current, operation, (certificate) {
          certificates[authority] = CertificateInfo(
            host: authority,
            issuer: certificate.issuer,
            expiresAt: certificate.endValidity.toUtc(),
          );
        });

        final redirects = _redirectStatuses.contains(response.statusCode);
        final locations = response.locations;
        final target = redirects && locations.length == 1
            ? resolveHttpUri(locations.single.trim(), base: current)
            : null;
        final hop = Hop(
          url: sanitizedUrl(current),
          statusCode: response.statusCode,
          durationMs: response.durationMs,
          location: target == null ? null : sanitizedUrl(target),
          headers: response.headers,
        );
        hops.add(hop);

        if (!redirects) {
          return finish(response: hop);
        }
        if (target == null) {
          return finish(error: 'redirect_invalid');
        }
        if (!visited.add(target)) {
          return finish(error: 'redirect_loop');
        }
        if (followed == _maxRedirects) {
          return finish(error: 'redirect_limit');
        }
        followed += 1;
        current = target;
      }
    } on TimeoutException {
      return finish(error: 'timeout');
    } on TlsException {
      return finish(error: 'tls');
    } on SocketException {
      return finish(error: 'network');
    } on HttpException {
      return finish(error: 'http');
    }
  }

  Future<_ObservedResponse> _request(
    Uri uri,
    _ProbeOperation operation,
    void Function(X509Certificate) onCertificate,
  ) async {
    operation.checkCancellation();
    final watch = Stopwatch()..start();
    final client = HttpClient()..autoUncompress = false;
    var closed = false;
    if (uri.scheme == 'https') {
      client.findProxy = (_) => 'DIRECT';
      client.connectionFactory = (target, _, _) async {
        final task = await SecureSocket.startConnect(
          target.host,
          target.port,
          context: _securityContext,
        );
        final socket = task.socket.then((socket) {
          if (closed) {
            socket.destroy();
            throw const SocketException('connection_closed');
          }
          try {
            // A server can close the socket as soon as its response finishes.
            final certificate = socket.peerCertificate;
            if (certificate != null) {
              onCertificate(certificate);
            }
            return socket;
          } on StateError {
            socket.destroy();
            throw const SocketException('connection_closed');
          }
        });
        if (closed) {
          task.cancel();
        }
        return ConnectionTask.fromSocket(socket, task.cancel);
      };
    }
    operation.client = client;
    try {
      return await operation.wait(() async {
        final request = await client.getUrl(uri);
        request.followRedirects = false;
        request.persistentConnection = false;
        final response = await request.close();
        final durationMs = watch.elapsedMilliseconds;
        return (
          statusCode: response.statusCode,
          durationMs: durationMs,
          locations:
              response.headers[HttpHeaders.locationHeader] ?? const <String>[],
          headers: _selectedHeaders(response.headers),
        );
      });
    } finally {
      // End the connection after the headers arrive without consuming its body.
      closed = true;
      client.close(force: true);
      operation.client = null;
    }
  }
}

typedef _ObservedResponse = ({
  int statusCode,
  int durationMs,
  List<String> locations,
  Map<String, List<String>> headers,
});

class _ProbeOperation {
  _ProbeOperation(this.stageTimeout, this.totalTimeout);

  final Duration stageTimeout;
  final Duration totalTimeout;
  final _watch = Stopwatch()..start();
  final _cancelled = Completer<void>();
  HttpClient? client;

  void checkCancellation() {
    if (_cancelled.isCompleted) {
      throw const ProbeCancelled();
    }
  }

  Future<T> wait<T>(Future<T> Function() work) async {
    checkCancellation();
    final remaining = totalTimeout - _watch.elapsed;
    final limit = remaining < stageTimeout ? remaining : stageTimeout;
    if (limit <= Duration.zero) {
      throw TimeoutException('probe_timeout');
    }
    return Future.any([
      work(),
      _cancelled.future.then<T>((_) => throw const ProbeCancelled()),
    ]).timeout(limit);
  }

  void cancel() {
    if (!_cancelled.isCompleted) {
      _cancelled.complete();
      client?.close(force: true);
    }
  }
}

final _random = Random.secure();
const _maxRedirects = 10;
const _redirectStatuses = {301, 302, 303, 307, 308};

List<String> _addressesOfType(
  List<InternetAddress> addresses,
  InternetAddressType type,
) {
  final values = {
    for (final address in addresses)
      if (address.type == type) address.address,
  }.toList()..sort();
  return List.unmodifiable(values);
}

const _diagnosticHeaderNames = {
  'age',
  'cache-control',
  'cdn-cache-control',
  'cf-cache-status',
  'etag',
  'expires',
  'last-modified',
  'pragma',
  'surrogate-control',
  'vary',
  'via',
  'x-cache',
  'x-cache-hits',
  'access-control-allow-origin',
  'access-control-allow-credentials',
  'content-security-policy',
  'content-security-policy-report-only',
  'cross-origin-embedder-policy',
  'cross-origin-opener-policy',
  'cross-origin-resource-policy',
  'permissions-policy',
  'referrer-policy',
  'strict-transport-security',
  'x-content-type-options',
  'x-frame-options',
};

final _queryInHeader = RegExp(r'''\?[^\s'"<>]*''');
final _userinfoInHeader = RegExp(
  r'''(https?://|//)[^\s'"<>/?#]*@''',
  caseSensitive: false,
);

Map<String, List<String>> _selectedHeaders(HttpHeaders headers) {
  final result = <String, List<String>>{};
  headers.forEach((name, values) {
    final key = name.toLowerCase();
    if (_diagnosticHeaderNames.contains(key)) {
      result[key] = List.unmodifiable(
        values.map(
          (value) => value
              .replaceAllMapped(_userinfoInHeader, (match) => match[1]!)
              .replaceAll(_queryInHeader, '?[redacted]'),
        ),
      );
    }
  });
  return Map.unmodifiable(result);
}
