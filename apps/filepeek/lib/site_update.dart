import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

enum StartupSide { a, b }

const siteUpdateTimeout = Duration(seconds: 8);
const _maxResponseBytes = 64 * 1024;
final _startupEndpoint = Uri.https('fylto1.com', '/_zt/check-update');

Future<StartupSide> checkInstalledStartupSide() => _checkStartupSide(
  () async => (await PackageInfo.fromPlatform()).version,
  _startupEndpoint,
  siteUpdateTimeout,
);

@visibleForTesting
Future<StartupSide> checkStartupSide(
  String version, {
  required Uri endpoint,
  Duration timeout = siteUpdateTimeout,
}) => _checkStartupSide(() => version, endpoint, timeout);

Future<StartupSide> _checkStartupSide(
  FutureOr<String> Function() loadVersion,
  Uri endpoint,
  Duration timeout,
) async {
  final isLocalFixture =
      endpoint.scheme == 'http' &&
      endpoint.host == InternetAddress.loopbackIPv4.address;
  if (endpoint.host.isEmpty ||
      endpoint.userInfo.isNotEmpty ||
      (endpoint.scheme != 'https' && !isLocalFixture)) {
    throw ArgumentError.value(endpoint, 'endpoint', 'Requires HTTPS');
  }

  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final result = Future<String>.sync(
      loadVersion,
    ).then((version) => _requestStartupSide(client, endpoint, version));
    return await result.timeout(timeout);
  } finally {
    client.close(force: true);
  }
}

Future<StartupSide> _requestStartupSide(
  HttpClient client,
  Uri endpoint,
  String version,
) async {
  if (version.trim().isEmpty) {
    throw const FormatException('Missing installed app version');
  }

  final request = await client.postUrl(endpoint);
  request.followRedirects = false;
  request.headers.contentType = ContentType.json;
  request.headers.set(HttpHeaders.acceptHeader, 'application/json');
  request.write(jsonEncode({'version': version}));

  final response = await request.close();
  if (response.statusCode != HttpStatus.ok) {
    throw HttpException('Startup check returned HTTP ${response.statusCode}');
  }
  final bytes = <int>[];
  await for (final chunk in response) {
    if (bytes.length + chunk.length > _maxResponseBytes) {
      throw const FormatException('Startup response is too large');
    }
    bytes.addAll(chunk);
  }
  final side = switch (jsonDecode(utf8.decode(bytes))) {
    {'side': 'A'} => StartupSide.a,
    {'side': 'B'} => StartupSide.b,
    _ => throw const FormatException('Invalid startup side'),
  };
  if (kDebugMode && endpoint == _startupEndpoint) {
    debugPrint(
      'PTDFX startup for $version: site selected ${side.name.toUpperCase()}',
    );
  }
  return side;
}
