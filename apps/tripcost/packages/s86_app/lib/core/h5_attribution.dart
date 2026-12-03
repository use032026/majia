import 'dart:async';
import 'dart:convert';
import 'dart:math';

typedef AttributionResponse = ({int status, Object? data});
typedef AttributionPost =
    Future<AttributionResponse> Function(Uri endpoint, String body);

String normalizeInviteCode(Object? value) =>
    '${value ?? ''}'.replaceAll(RegExp(r'\s+'), '');

String entryInviteCode(Uri entry) {
  try {
    final hash = Uri.tryParse(entry.fragment);
    return normalizeInviteCode(
      hash?.queryParameters['invite_code'] ??
          entry.queryParameters['invite_code'],
    );
  } catch (_) {
    return '';
  }
}

/// One page's LinkForty context. Retried events reuse the original payload and
/// deduplication key. This client never uses the application's session headers.
class H5Attribution {
  H5Attribution({
    required String origin,
    required this.entry,
    required this.openedAt,
    required this.packageName,
    required this.version,
    required this.platform,
    required AttributionPost post,
    Future<void> Function(Duration)? delay,
  }) : _origin = Uri.tryParse(origin.trim()),
       _post = post,
       _delay = delay ?? Future<void>.delayed;

  final Uri? _origin;
  final Uri entry;
  final int openedAt;
  final String packageName;
  final String version;
  final String platform;
  final AttributionPost _post;
  final Future<void> Function(Duration) _delay;
  final _registrations = <String, String>{};
  final _inProgress = <String>{};
  final _reported = <String>{};
  String? _deviceId;

  static final _eventId = RegExp(
    r'^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$',
    caseSensitive: false,
  );

  void start(String deviceId) {
    final origin = _origin;
    if (_deviceId != null ||
        deviceId.isEmpty ||
        packageName.isEmpty ||
        origin == null ||
        !origin.isScheme('https') ||
        origin.host.isEmpty ||
        origin.userInfo.isNotEmpty ||
        (origin.path.isNotEmpty && origin.path != '/') ||
        origin.hasQuery ||
        origin.hasFragment ||
        !entry.isScheme('https') ||
        entry.host.isEmpty ||
        entry.userInfo.isNotEmpty) {
      return;
    }
    try {
      final hash = entry.fragment;
      final split = hash.indexOf('?');
      final path = split < 0 ? hash : hash.substring(0, split);
      final hashParams = split < 0
          ? const <String, List<String>>{}
          : Uri(query: hash.substring(split + 1)).queryParametersAll;
      final tickets = [
        ...?entry.queryParametersAll['lf_journey'],
        ...?hashParams['lf_journey'],
      ];
      final proof =
          tickets.isNotEmpty && tickets.every((value) => value == tickets.first)
          ? tickets.first
          : null;
      final pageUrl =
          '${entry.origin}${entry.path}${path.startsWith('/') ? '#$path' : ''}';
      final event = _event('app_open', deviceId, openedAt, {});
      _deviceId = deviceId;
      unawaited(
        _deliver(
          'journey/bind',
          jsonEncode({
            'deviceId': deviceId,
            'packageName': packageName,
            'platform': platform,
            'pageUrl': pageUrl,
            'journey_proof': ?proof,
          }),
        ),
      );
      unawaited(_deliver('event', event));
    } catch (_) {
      // Attribution does not participate in startup.
    }
  }

  void registrationSucceeded(Map<String, dynamic> data, String inviteCode) {
    final id = _deviceId;
    final value = data['user_id'];
    if (id == null ||
        data['result'] != 'SUCCESS' ||
        data['next_step'] == 'IDENTITY' ||
        !(value is String ||
            value is num &&
                value.isFinite &&
                value == value.truncateToDouble() &&
                value.abs() <= 9007199254740991)) {
      return;
    }
    final uid = (value is num ? value.toInt().toString() : '$value').trim();
    if (uid.isEmpty ||
        uid == 'anonymous' ||
        uid == '0' ||
        _reported.contains(uid) ||
        _inProgress.contains(uid)) {
      return;
    }
    try {
      final body = _registrations.putIfAbsent(
        uid,
        () => _event('register', id, DateTime.now().millisecondsSinceEpoch, {
          'user_id': uid,
          'outcome': 'success',
          if (inviteCode.isNotEmpty) 'invite_code': inviteCode,
        }),
      );
      _inProgress.add(uid);
      unawaited(
        _deliver('event', body).then((terminal) {
          _inProgress.remove(uid);
          if (terminal) {
            _reported.add(uid);
            _registrations.remove(uid);
          }
        }),
      );
    } catch (_) {
      // Attribution does not participate in registration.
    }
  }

  String _event(
    String name,
    String deviceId,
    int occurredAt,
    Map<String, Object?> data,
  ) {
    final random = Random.secure();
    final action = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return jsonEncode({
      'clientType': 'h5',
      'packageName': packageName,
      'deviceId': deviceId,
      if (platform == 'ios')
        'device_snapshot': {
          'version': 1,
          'platform': platform,
          'device_brand': 'apple',
        },
      'eventName': name,
      'occurredAt': occurredAt,
      'dedupKey': '$name|$action',
      'eventData': data,
      if (version.isNotEmpty) 'appVersion': version,
    });
  }

  Future<bool> _deliver(String path, String body) async {
    final endpoint = _origin!.replace(path: '/api/sdk/v1/$path');
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final response = await _post(endpoint, body);
        final data = response.data;
        if (response.status >= 400 && response.status < 500) return true;
        if (response.status == 200 && data is Map) {
          final confirmed = path == 'journey/bind'
              ? data['bound'] is bool && data['reason'] is String
              : data['acknowledged'] == true &&
                    data['eventId'] is String &&
                    _eventId.hasMatch(data['eventId'] as String);
          if (confirmed) return true;
        }
      } catch (_) {
        // Unconfirmed network results may be retried within this page.
      }
      if (attempt < 2) {
        await _delay(Duration(milliseconds: 500 * (attempt + 1)));
      }
    }
    return false;
  }
}
