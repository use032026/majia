import 'dart:convert';
import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';

enum StartupSide { travel, s86 }

const _responseByteLimit = 64 * 1024;
final _startupSideEndpoint = Uri.https('tripcost.fit', '/_zt/check-update');
final _installedVersionPattern = RegExp(
  r'^v?([0-9]+(?:\.[0-9]+){0,3})(?:[-+][0-9A-Za-z.+-]+)?$',
);

Future<StartupSide> checkInstalledStartupSide({
  Uri? endpoint,
  Duration timeout = const Duration(seconds: 8),
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    return await _requestStartupSide(
      client,
      endpoint ?? _startupSideEndpoint,
    ).timeout(timeout);
  } finally {
    client.close(force: true);
  }
}

Future<StartupSide> _requestStartupSide(HttpClient client, Uri endpoint) async {
  final package = await PackageInfo.fromPlatform();
  final version = _installedVersionPattern
      .firstMatch(package.version)
      ?.group(1);
  if (version == null ||
      version
          .split('.')
          .any((part) => (int.tryParse(part) ?? 2147483648) > 2147483647)) {
    throw const FormatException('Invalid installed app version');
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
    if (bytes.length + chunk.length > _responseByteLimit) {
      throw const FormatException('Startup check response is too large');
    }
    bytes.addAll(chunk);
  }
  return switch (jsonDecode(utf8.decode(bytes))) {
    {'side': 'A'} => StartupSide.s86,
    {'side': 'B'} => StartupSide.travel,
    _ => throw const FormatException('Invalid startup side'),
  };
}
