import 'dart:io';

class Endpoint {
  const Endpoint._({
    required this.requestUri,
    required this.url,
    required this.host,
  });

  factory Endpoint.parse(String raw) {
    final input = raw.trim();
    if (input.isEmpty || _invalidUriCharacters.hasMatch(input)) {
      throw const FormatException('invalid_url');
    }

    final bareIp = InternetAddress.tryParse(input);
    final String absolute;
    if (bareIp?.type == InternetAddressType.IPv6) {
      absolute = 'https://[$input]';
    } else {
      absolute = _absoluteScheme.hasMatch(input) ? input : 'https://$input';
    }

    final uri = resolveHttpUri(absolute);
    if (uri == null) {
      throw const FormatException('invalid_url');
    }
    return Endpoint._(requestUri: uri, url: sanitizedUrl(uri), host: uri.host);
  }

  final Uri requestUri;
  final String url;
  final String host;

  String get key => url;
  bool get hasQuery => requestUri.hasQuery;
}

final _invalidUriCharacters = RegExp(r'[\s\\\x00-\x1f\x7f]');
final _absoluteScheme = RegExp(r'^[a-z][a-z\d+.-]*://', caseSensitive: false);
final _authorityPrefix = RegExp(
  r'^(?:[a-z][a-z\d+.-]*:)?//',
  caseSensitive: false,
);
final _hostLabel = RegExp(
  r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$',
  caseSensitive: false,
);

Uri? resolveHttpUri(String raw, {Uri? base}) {
  if (raw.isEmpty || _invalidUriCharacters.hasMatch(raw)) {
    return null;
  }
  final prefix = _authorityPrefix.firstMatch(raw);
  if (prefix != null) {
    final authority = raw.substring(prefix.end).split(RegExp(r'[/#?]')).first;
    if (authority.isEmpty || authority.contains('@')) {
      return null;
    }
  }

  final reference = Uri.tryParse(raw);
  if (reference == null) {
    return null;
  }
  final uri = (base?.resolveUri(reference) ?? reference).removeFragment();
  if ((uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.port < 1 ||
      uri.port > 65535) {
    return null;
  }
  final hostname = uri.host.endsWith('.')
      ? uri.host.substring(0, uri.host.length - 1)
      : uri.host;
  if (InternetAddress.tryParse(hostname) == null &&
      (hostname.length > 253 ||
          !hostname.split('.').every(_hostLabel.hasMatch))) {
    return null;
  }
  return uri.path.isEmpty ? uri.replace(path: '/') : uri;
}

String sanitizedUrl(Uri uri) => uri.toString().split(RegExp(r'[?#]')).first;

class Hop {
  const Hop({
    required this.url,
    required this.statusCode,
    required this.durationMs,
    required this.location,
    required this.headers,
  });

  factory Hop.fromJson(Map<String, dynamic> json) {
    return Hop(
      url: json['url'] as String,
      statusCode: json['statusCode'] as int,
      durationMs: json['durationMs'] as int,
      location: json['location'] as String?,
      headers: _readHeaders(json['headers'] as Map<String, dynamic>),
    );
  }

  final String url;
  final int statusCode;
  final int durationMs;
  final String? location;
  final Map<String, List<String>> headers;

  Map<String, dynamic> toJson() => {
    'url': url,
    'statusCode': statusCode,
    'durationMs': durationMs,
    'location': location,
    'headers': headers,
  };
}

class CertificateInfo {
  const CertificateInfo({
    required this.host,
    required this.issuer,
    required this.expiresAt,
  });

  factory CertificateInfo.fromJson(Map<String, dynamic> json) {
    return CertificateInfo(
      host: json['host'] as String,
      issuer: json['issuer'] as String,
      expiresAt: DateTime.parse(json['expiresAt'] as String),
    );
  }

  final String host;
  final String issuer;
  final DateTime expiresAt;

  Map<String, dynamic> toJson() => {
    'host': host,
    'issuer': issuer,
    'expiresAt': expiresAt.toUtc().toIso8601String(),
  };
}

class Snapshot {
  const Snapshot({
    required this.id,
    required this.key,
    required this.url,
    required this.host,
    required this.hasQuery,
    required this.detectedAt,
    required this.status,
    required this.error,
    required this.statusCode,
    required this.durationMs,
    required this.finalUrl,
    required this.ipv4,
    required this.ipv6,
    required this.dnsObserved,
    required this.hops,
    required this.certificates,
    required this.headers,
  });

  factory Snapshot.fromJson(Map<String, dynamic> json) {
    return Snapshot(
      id: json['id'] as String,
      key: json['key'] as String,
      url: json['url'] as String,
      host: json['host'] as String,
      hasQuery: json['hasQuery'] as bool,
      detectedAt: DateTime.parse(json['detectedAt'] as String),
      status: json['status'] as String,
      error: json['error'] as String?,
      statusCode: json['statusCode'] as int?,
      durationMs: json['durationMs'] as int?,
      finalUrl: json['finalUrl'] as String?,
      ipv4: List<String>.from(json['ipv4'] as List),
      ipv6: List<String>.from(json['ipv6'] as List),
      dnsObserved: json['dnsObserved'] as bool,
      hops: (json['hops'] as List)
          .cast<Map<String, dynamic>>()
          .map(Hop.fromJson)
          .toList(growable: false),
      certificates: (json['certificates'] as List)
          .cast<Map<String, dynamic>>()
          .map(CertificateInfo.fromJson)
          .toList(growable: false),
      headers: _readHeaders(json['headers'] as Map<String, dynamic>),
    );
  }

  final String id;
  final String key;
  final String url;
  final String host;
  final bool hasQuery;
  final DateTime detectedAt;
  final String status;
  final String? error;
  final int? statusCode;
  final int? durationMs;
  final String? finalUrl;
  final List<String> ipv4;
  final List<String> ipv6;
  final bool dnsObserved;
  final List<Hop> hops;
  final List<CertificateInfo> certificates;
  final Map<String, List<String>> headers;

  Map<String, dynamic> toJson() => {
    'id': id,
    'key': key,
    'url': url,
    'host': host,
    'hasQuery': hasQuery,
    'detectedAt': detectedAt.toUtc().toIso8601String(),
    'status': status,
    'error': error,
    'statusCode': statusCode,
    'durationMs': durationMs,
    'finalUrl': finalUrl,
    'ipv4': ipv4,
    'ipv6': ipv6,
    'dnsObserved': dnsObserved,
    'hops': hops.map((hop) => hop.toJson()).toList(growable: false),
    'certificates': certificates
        .map((certificate) => certificate.toJson())
        .toList(growable: false),
    'headers': headers,
  };
}

Map<String, List<String>> _readHeaders(Map<String, dynamic> values) {
  return values.map(
    (name, value) => MapEntry(name, List<String>.from(value as List)),
  );
}

class SnapshotChange {
  const SnapshotChange({
    required this.group,
    required this.field,
    required this.kind,
    required this.before,
    required this.after,
  });

  final String group;
  final String field;
  final String kind;
  final String? before;
  final String? after;
}

List<SnapshotChange> compareSnapshots(Snapshot older, Snapshot newer) {
  final changes = <SnapshotChange>[];
  void add(
    String group,
    String field,
    String? before,
    String? after,
    bool observed,
  ) {
    final String kind;
    if (!observed) {
      kind = 'unavailable';
    } else if (before == after) {
      kind = 'same';
    } else if (before == null) {
      kind = 'added';
    } else if (after == null) {
      kind = 'removed';
    } else {
      kind = 'changed';
    }
    changes.add(
      SnapshotChange(
        group: group,
        field: field,
        kind: kind,
        before: before,
        after: after,
      ),
    );
  }

  void compareHeaders(
    Map<String, List<String>> before,
    Map<String, List<String>> after, {
    String prefix = '',
    required bool observed,
  }) {
    final names = {...before.keys, ...after.keys}.toList()..sort();
    for (final name in names) {
      add(
        'headers',
        '$prefix$name',
        before[name]?.join('\n'),
        after[name]?.join('\n'),
        observed,
      );
    }
  }

  final bothResponses = older.statusCode != null && newer.statusCode != null;
  add(
    'http',
    'statusCode',
    older.statusCode?.toString(),
    newer.statusCode?.toString(),
    bothResponses,
  );
  add(
    'http',
    'durationMs',
    older.durationMs?.toString(),
    newer.durationMs?.toString(),
    bothResponses,
  );
  add('http', 'finalUrl', older.finalUrl, newer.finalUrl, bothResponses);

  final bothDns = older.dnsObserved && newer.dnsObserved;
  add(
    'dns',
    'ipv4',
    _addressText(older.ipv4),
    _addressText(newer.ipv4),
    bothDns,
  );
  add(
    'dns',
    'ipv6',
    _addressText(older.ipv6),
    _addressText(newer.ipv6),
    bothDns,
  );

  final beforeCertificates = {
    for (final cert in older.certificates) cert.host: cert,
  };
  final afterCertificates = {
    for (final cert in newer.certificates) cert.host: cert,
  };
  final certificateHosts = {
    ...beforeCertificates.keys,
    ...afterCertificates.keys,
  }.toList()..sort();
  if (certificateHosts.isEmpty) {
    add(
      'tls',
      'issuer',
      null,
      null,
      bothResponses && !older.url.startsWith('https:'),
    );
    add(
      'tls',
      'expiresAt',
      null,
      null,
      bothResponses && !older.url.startsWith('https:'),
    );
  }
  for (final host in certificateHosts) {
    final before = beforeCertificates[host];
    final after = afterCertificates[host];
    final observed =
        (older.error == null || before != null) &&
        (newer.error == null || after != null);
    final suffix = certificateHosts.length > 1 ? ':$host' : '';
    add('tls', 'issuer$suffix', before?.issuer, after?.issuer, observed);
    add(
      'tls',
      'expiresAt$suffix',
      before?.expiresAt.toUtc().toIso8601String(),
      after?.expiresAt.toUtc().toIso8601String(),
      observed,
    );
  }

  add(
    'redirects',
    'chain',
    _hopText(older.hops),
    _hopText(newer.hops),
    bothResponses,
  );

  compareHeaders(older.headers, newer.headers, observed: bothResponses);
  for (
    var index = 0;
    index < older.hops.length && index < newer.hops.length;
    index++
  ) {
    final before = older.hops[index];
    final after = newer.hops[index];
    final bothTerminal =
        bothResponses &&
        index == older.hops.length - 1 &&
        index == newer.hops.length - 1;
    if (before.url == after.url && !bothTerminal) {
      compareHeaders(
        before.headers,
        after.headers,
        prefix: 'hop:${index + 1}:',
        observed: true,
      );
    }
  }

  return changes;
}

String? _addressText(List<String> values) {
  final sorted = values.toSet().toList()..sort();
  return sorted.isEmpty ? null : sorted.join('\n');
}

String? _hopText(List<Hop> hops) {
  if (hops.isEmpty) {
    return null;
  }
  return hops
      .map((hop) {
        final location = hop.location;
        final destination = location == null ? '' : ' → $location';
        return '${hop.statusCode} ${hop.url}$destination';
      })
      .join('\n');
}
