import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'access_line_transport.dart'
    if (dart.library.js_interop) 'access_line_transport_web.dart';
import 'runtime_config.dart';

const _lineListKey = String.fromEnvironment('S86_ACCESS_LINE_LIST_KEY');
const _lineSigningKey = String.fromEnvironment('S86_ACCESS_LINE_SIGNING_KEY');

class AccessLine {
  const AccessLine._(
    this.id,
    this.api,
    this.h5,
    this.chinese,
    this.english, {
    this.type = '',
    this.weight = 1,
    this.configfile,
  });

  final String id, chinese, english, type;
  final num weight;
  final Uri api, h5;
  final Uri? configfile;

  bool get isDirect => id == '@direct';
  String get webSocketUrl => api
      .replace(scheme: 'wss', path: '${api.path}/violet/marketdata/ws')
      .toString();

  String displayName(String locale, String directName) {
    if (isDirect) return directName;
    return (locale.startsWith('en') ? [english, chinese] : [chinese, english])
        .firstWhere((name) => name.isNotEmpty, orElse: () => api.authority);
  }
}

class AccessLineProfile {
  const AccessLineProfile._(this.id, this.domain, this.segment, this.seeds);

  final String id, domain, segment;
  final List<String> seeds;

  static const _profiles = [
    AccessLineProfile._('futureinvest', 'futureinvest.id', 'futureinvest', [
      '139.196.165.239',
    ]),
    AccessLineProfile._('hqzx', 'globalsmartchoose.com', 'globalsmartchoose', [
      '39.107.190.69',
      '8.153.110.89',
      '47.93.6.45',
      '101.200.141.22',
      '1.15.187.7',
      '43.143.34.155',
    ]),
  ];

  static AccessLineProfile? resolve(String apiBase) {
    final uri = _endpoint(apiBase);
    if (uri == null) return null;
    for (final profile in _profiles) {
      if ((uri.host == 'api-x.${profile.domain}' && uri.path.isEmpty) ||
          uri.path == '/api-x.${profile.segment}') {
        return profile;
      }
    }
    return null;
  }

  AccessLine direct({required bool polymer}) => AccessLine._(
    '@direct',
    Uri.https('api-x.$domain'),
    Uri.https('h5.$domain', polymer ? '/polymer' : ''),
    '',
    '',
  );

  String get configfilePath => '/react-vue.s3/css/$id.css';

  List<Uri> get seedSources => [
    for (final host in seeds) Uri.https(host, configfilePath),
  ];

  Uri get backupSource =>
      Uri.https('react-vue.s3.ap-northeast-1.amazonaws.com', '/css/$id.css');

  AccessLine? _proxy(dynamic value, bool polymer) {
    if (value is! Map || value['list'] is! Map) return null;
    final endpoints = value['list'] as Map;
    final rawId = value['id'];
    if (rawId is! String && rawId is! int) return null;
    final id = '$rawId'.trim();
    final api = _endpoint(endpoints['api_x']);
    final h5 = _endpoint(endpoints['h5']);
    final h5Path = '/h5.$segment';
    // 两个租户复用清单公钥。代理路径必须明确对应当前租户，且 API/H5 使用同一节点。
    if (id.isEmpty ||
        id.startsWith('@') ||
        api == null ||
        h5 == null ||
        api.origin != h5.origin ||
        api.path != '/api-x.$segment' ||
        (h5.path != h5Path && h5.path != '$h5Path/polymer')) {
      return null;
    }
    String name(dynamic raw) => raw is String ? raw.trim() : '';
    return AccessLine._(
      id,
      api,
      h5.replace(
        path: polymer || h5.path.endsWith('/polymer')
            ? '$h5Path/polymer'
            : h5Path,
      ),
      name(value['info']),
      name(value['info_en']),
      type: name(value['type']),
      weight: switch (value['weigh']) {
        num value when value.isFinite => value,
        _ => 1,
      },
      configfile: _endpoint(endpoints['configfile']),
    );
  }
}

Uri? _endpoint(dynamic value) {
  if (value is! String || value.contains(RegExp(r'[\s\\]'))) return null;
  final uri = Uri.tryParse(value.replaceFirst(RegExp(r'/+$'), ''));
  return uri != null &&
          uri.scheme == 'https' &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty &&
          !uri.hasQuery &&
          !uri.hasFragment
      ? uri
      : null;
}

typedef AccessLineList = ({int version, Duration ttl, List<AccessLine> lines});

/// 按 H5 的原文字节验签，只接受完整的 v2 清单。
AccessLineList? decodeAccessLineList(
  String ciphertext,
  AccessLineProfile profile, {
  required bool polymer,
  String signingKey = _lineSigningKey,
  String listKey = _lineListKey,
}) {
  if (signingKey.isEmpty || listKey.isEmpty || ciphertext.length > 262144) {
    return null;
  }
  try {
    final raw = base64Decode(ciphertext.replaceAll(RegExp(r'\s+'), ''));
    if (raw.isEmpty || raw.length % 16 != 0) return null;
    final cipher = PaddedBlockCipher('AES/ECB/PKCS7')
      ..init(
        false,
        PaddedBlockCipherParameters<KeyParameter, Null>(
          KeyParameter(Uint8List.fromList(utf8.encode(listKey))),
          null,
        ),
      );
    final plain = utf8
        .decode(cipher.process(raw))
        .replaceFirst(RegExp(r'^\uFEFF'), '');
    final envelope = jsonDecode(plain);
    if (envelope is! Map ||
        envelope['ret'] != 200 ||
        envelope['data'] is! List ||
        envelope['ext'] is! String) {
      return null;
    }
    final meta = jsonDecode(envelope['ext'] as String);
    if (meta is! Map ||
        meta['alg2'] != 'ECDSA-P256-SHA256-DER-V2' ||
        meta['version'] is! int ||
        (meta['version'] as int) <= 0 ||
        (meta['version'] as int) > 9007199254740991 ||
        meta['sig2'] is! String) {
      return null;
    }
    const marker = r'\"sig2\":\"';
    const suffix = r'\"}"}';
    final index = plain.lastIndexOf(marker);
    final encodedSignature = meta['sig2'] as String;
    if (index < 0 ||
        !plain.endsWith(suffix) ||
        encodedSignature.isEmpty ||
        plain.substring(index + marker.length, plain.length - suffix.length) !=
            encodedSignature) {
      return null;
    }
    final publicKey =
        ASN1Parser(base64Decode(signingKey)).nextObject() as ASN1Sequence;
    final bits = publicKey.elements![1] as ASN1BitString;
    final domain = ECDomainParameters('prime256v1');
    final point = domain.curve.decodePoint(
      Uint8List.fromList(bits.stringValues!),
    );
    if (point == null || point.isInfinity) return null;
    final der = ASN1Parser(base64Decode(encodedSignature));
    final signature = der.nextObject() as ASN1Sequence;
    if (der.hasNext() || signature.elements?.length != 2) return null;
    final r = (signature.elements![0] as ASN1Integer).integer!;
    final s = (signature.elements![1] as ASN1Integer).integer!;
    final verifier = Signer(
      'SHA-256/ECDSA',
    )..init(false, PublicKeyParameter<ECPublicKey>(ECPublicKey(point, domain)));
    final signed = '${plain.substring(0, index + marker.length)}$suffix';
    if (!verifier.verifySignature(
      Uint8List.fromList(utf8.encode(signed)),
      ECSignature(r, s),
    )) {
      return null;
    }
    final ids = <String>{};
    final urls = <Uri>{};
    final lines = <AccessLine>[];
    for (final item in envelope['data'] as List) {
      final line = profile._proxy(item, polymer);
      if (line == null || ids.contains(line.id) || urls.contains(line.api)) {
        continue;
      }
      ids.add(line.id);
      urls.add(line.api);
      lines.add(line);
      if (lines.length == 16) break;
    }
    if (lines.isEmpty && (envelope['data'] as List).isNotEmpty) return null;
    return (
      version: meta['version'] as int,
      ttl: Duration(
        seconds: switch (meta['ttl']) {
          int value when value > 0 => value.clamp(30, 86400),
          _ => 1800,
        },
      ),
      lines: List.unmodifiable(lines),
    );
  } catch (_) {
    return null;
  }
}

typedef AccessLineFetch = Future<String?> Function(Uri);
typedef _LineManifest = ({String ciphertext, AccessLineList data});
typedef _LineProbe = ({int? latency, double score, int failures});

enum AccessLineOutcome { ok, failure, neutral }

const _healthTick = Duration(seconds: 30);
const _keepaliveIdle = Duration(minutes: 2);
const _resumeReselect = Duration(minutes: 5);
const _standbyInterval = Duration(minutes: 10);
const _failureBackoff = Duration(minutes: 5);
const _minDwell = Duration(minutes: 1);
const _confirmCooldown = Duration(seconds: 15);
const _slowLatency = 800;
const _manifestStagger = [0, 1500, 4000, 6000];
const _manifestPerSource = Duration(seconds: 8);
const _manifestDeadline = Duration(seconds: 10);

class AccessLines extends ChangeNotifier with WidgetsBindingObserver {
  AccessLines._(
    this.profile,
    this.deployment,
    this._fetchOverride,
    this._signingKey,
    this._listKey,
  ) {
    final main = profile.direct(polymer: _polymer);
    _direct = deployment.apiBaseUrl == main.api.toString()
        ? AccessLine._(
            main.id,
            main.api,
            Uri.parse(deployment.h5BaseUrl),
            '',
            '',
          )
        : main;
    _current = deployment.apiBaseUrl == main.api.toString()
        ? _direct
        : AccessLine._(
            '@entry',
            Uri.parse(deployment.apiBaseUrl),
            Uri.parse(deployment.h5BaseUrl),
            '',
            '',
          );
    _initial = _current;
  }

  static AccessLines? forDeployment(
    RuntimeConfig config, {
    AccessLineFetch? fetch,
    String signingKey = _lineSigningKey,
    String listKey = _lineListKey,
  }) {
    if (signingKey.isEmpty || listKey.isEmpty) return null;
    final profile = AccessLineProfile.resolve(config.apiBaseUrl);
    return profile == null
        ? null
        : AccessLines._(profile, config, fetch, signingKey, listKey);
  }

  final AccessLineProfile profile;
  final RuntimeConfig deployment;
  final AccessLineFetch? _fetchOverride;
  final String _signingKey;
  final String _listKey;
  late final AccessLine _direct, _initial;
  late AccessLine _current;
  AccessLine get current => _current;
  String get directH5Base => _direct.h5.toString();
  bool isSharedWebOrigin(Uri url) =>
      (url.pathSegments.firstOrNull?.startsWith('h5.') ?? false) ||
      [
        _initial,
        _current,
        ...?_manifest?.data.lines,
      ].any((line) => !line.isDirect && line.h5.origin == url.origin);
  bool get _polymer =>
      Uri.parse(deployment.h5BaseUrl).path.endsWith('/polymer');
  String get _key {
    final tenant = sha256.convert(
      utf8.encode('${profile.id}|${deployment.packageName}'),
    );
    return 's86.accessLines.$tenant';
  }

  _LineManifest? _manifest;
  DateTime? _fetchedAt,
      _hiddenAt,
      _lastHealthy,
      _lastStandby,
      _lastSwitch,
      _lastConfirm;
  DateTime? _retryListAt;
  Duration _listBackoff = _healthTick;
  String? _manualLineId;
  String? _preferredConfigfileLineId;
  Future<bool>? _listRefresh, _health;
  VoidCallback? _cancelManifestRace;
  Future<void>? _startup;
  Timer? _healthTimer, _retryTimer;
  VoidCallback? _stopOnline;
  final _stalledRequests = <Timer>{};
  final _failedUntil = <String, DateTime>{};
  final _configurationRejected = <Uri, DateTime>{};
  final _scores = <String, double>{};
  int _lineGeneration = 0,
      _manualRevision = 0,
      _requestFailures = 0,
      _retryIndex = 0;
  int? _automaticSwitchGeneration;
  int? get automaticSwitchGeneration =>
      _automaticSwitchGeneration == _lineGeneration
      ? _automaticSwitchGeneration
      : null;
  bool _active = true, _startupSelectionScheduled = false;
  bool networkBlocked = false;
  int recoveryRevision = 0;
  SharedPreferences? _preferences;
  bool _closed = false;
  bool busy = false;
  bool switching = false;
  int _probeSequence = 0;
  final Map<String, ({int? latencyMs, bool ok})> measurements = {};

  List<AccessLine> get candidates {
    final result = [_direct, ...?_manifest?.data.lines];
    if (!result.any((line) => line.api == _current.api)) result.add(_current);
    return result;
  }

  AccessLineList? _decode(String raw) => decodeAccessLineList(
    raw,
    profile,
    polymer: _polymer,
    signingKey: _signingKey,
    listKey: _listKey,
  );

  Future<void> restore(SharedPreferences preferences) async {
    _preferences = preferences;
    final raw = preferences.getString(_key);
    if (raw == null) return;
    try {
      final saved = jsonDecode(raw);
      if (saved is! Map) return;
      final ciphertext = saved['ciphertext'];
      final data = ciphertext is String ? _decode(ciphertext) : null;
      if (_closed) return;
      if (data != null && ciphertext is String) {
        _manifest = (ciphertext: ciphertext, data: data);
        final fetchedAt = saved['fetchedAt'];
        if (fetchedAt is int) {
          _fetchedAt = DateTime.fromMillisecondsSinceEpoch(fetchedAt);
        }
        final preferred = saved['preferredConfigfileLineId'];
        if (preferred is String &&
            data.lines.any((line) => line.id == preferred)) {
          _preferredConfigfileLineId = preferred;
        }
      }
      _current =
          [_direct, _initial, ...?_manifest?.data.lines]
              .where(
                (line) =>
                    line.id == saved['id'] &&
                    line.api.toString() == saved['api'],
              )
              .firstOrNull ??
          _initial;
      // 旧版只有手动选择和撤销，旧记录里的线路仍视为用户手动选择。
      _manualLineId = saved.containsKey('manual')
          ? (saved['manual'] == _current.id ? _current.id : null)
          : _current.api == _initial.api
          ? null
          : _current.id;
      _emit();
    } catch (_) {
      // 偏好损坏时使用部署原始线路。
    }
  }

  Future<bool> select(AccessLine line) async {
    if (_closed ||
        busy ||
        switching ||
        _current.api == line.api ||
        !candidates.contains(line)) {
      return false;
    }
    switching = true;
    _manualRevision++;
    _lineGeneration++;
    _emit();
    try {
      final saved = await _save(line, manualLineId: line.id);
      if (!saved || _closed) return false;
      _manualLineId = line.id;
      _commitLine(line);
      _clearNetworkBlocked();
      return true;
    } catch (_) {
      return false;
    } finally {
      switching = false;
      _emit();
    }
  }

  Future<bool> _save(AccessLine line, {required String? manualLineId}) async {
    final preferences = _preferences ?? await SharedPreferences.getInstance();
    if (_closed) return false;
    return preferences.setString(
      _key,
      jsonEncode({
        'id': line.id,
        'api': line.api.toString(),
        'ciphertext': _manifest?.ciphertext,
        'fetchedAt': _fetchedAt?.millisecondsSinceEpoch,
        'manual': manualLineId,
        'preferredConfigfileLineId': _preferredConfigfileLineId,
      }),
    );
  }

  Future<bool> refresh() async {
    if (_closed || busy || switching) return false;
    busy = true;
    _emit();
    try {
      await _refreshList();
      if (_closed) return false;
      measurements.clear();
      await Future.wait(candidates.map(_probe));
      return !_closed &&
          measurements.values.any((probe) => probe.latencyMs != null);
    } finally {
      busy = false;
      _emit();
    }
  }

  Future<void> start() {
    if (_closed) return Future.value();
    return _startup ??= _start();
  }

  Future<void> _start() async {
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    final lifecycle = binding.lifecycleState;
    _active =
        lifecycle == null ||
        lifecycle == AppLifecycleState.resumed ||
        lifecycle == AppLifecycleState.inactive;
    _stopOnline = listenAccessLineOnline(
      () => unawaited(_checkHealth(force: true)),
    );
    _healthTimer = Timer.periodic(_healthTick, (_) => _tick());
    await _checkHealth(force: true, startup: true);
  }

  void finishStartupSelection() {
    if (_closed || _startupSelectionScheduled) return;
    _startupSelectionScheduled = true;
    unawaited(_checkHealth(force: true, full: true, startup: true));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (active == _active) return;
    _active = active;
    if (!active) {
      _hiddenAt = DateTime.now();
      _retryTimer?.cancel();
      _retryTimer = null;
      return;
    }
    final hiddenAt = _hiddenAt;
    _hiddenAt = null;
    final away = hiddenAt == null
        ? Duration.zero
        : DateTime.now().difference(hiddenAt);
    if (networkBlocked || away >= _keepaliveIdle) {
      unawaited(_checkHealth(force: true, full: away >= _resumeReselect));
    }
  }

  /// 只记录当前线路的传输结果，旧线路的迟到响应不触发选线。
  void Function(AccessLineOutcome)? trackRequest(String apiBase) {
    if (_closed || _startup == null || _current.api.toString() != apiBase) {
      return null;
    }
    final generation = _lineGeneration;
    late final Timer stall;
    stall = Timer(const Duration(seconds: 6), () {
      _stalledRequests.remove(stall);
      if (generation == _lineGeneration) unawaited(_checkHealth());
    });
    _stalledRequests.add(stall);
    var settled = false;
    return (outcome) {
      if (settled) return;
      settled = true;
      stall.cancel();
      _stalledRequests.remove(stall);
      if (_closed || generation != _lineGeneration) return;
      switch (outcome) {
        case AccessLineOutcome.ok:
          _markHealthy();
        case AccessLineOutcome.failure:
          if (++_requestFailures >= 2) unawaited(_checkHealth());
        case AccessLineOutcome.neutral:
          break;
      }
    };
  }

  void _tick() {
    if (!_active || _closed) return;
    if (_listStale && _elapsed(_retryListAt)) unawaited(_refreshList());
    if (networkBlocked) {
      _scheduleRetry();
    } else if (_age(_lastStandby) >= _standbyInterval) {
      unawaited(_checkHealth(force: true, standby: true));
    } else if (_age(_lastHealthy) >= _keepaliveIdle) {
      unawaited(_checkHealth(force: true, keepalive: true));
    }
  }

  Duration _age(DateTime? time) =>
      time == null ? const Duration(days: 1) : DateTime.now().difference(time);

  bool _elapsed(DateTime? time) =>
      time == null || !time.isAfter(DateTime.now());
  bool get _listStale =>
      _age(_fetchedAt) >= (_manifest?.data.ttl ?? Duration.zero);

  bool get currentConfigurationRejected => _schemaRejected(_current);

  bool _schemaRejected(AccessLine line) =>
      !_elapsed(_configurationRejected[line.api]);

  /// 配置接口已明确否决本线路时，探活响应不能将其标记为业务可用。
  Future<bool> reportConfigurationUnavailable(String apiBase) async {
    if (_closed) return false;
    if (_current.api.toString() != apiBase) return true;
    final line = _current;
    _configurationRejected[line.api] = DateTime.now().add(_failureBackoff);
    final health = _health;
    if (health != null) await health;
    if (_closed) return false;
    if (_current.api != line.api) return true;
    await _checkHealth(force: true);
    return !_closed && _current.api != line.api;
  }

  void reportConfigurationAvailable(String apiBase) {
    if (_closed || _current.api.toString() != apiBase) return;
    _configurationRejected.remove(_current.api);
    _markHealthy();
  }

  Future<bool> retryBlockedNetwork() {
    _retryIndex = 0;
    return _checkHealth(force: true, full: true, ignoreBackoff: true);
  }

  Uri? _configfileFor(AccessLine line) => line.isDirect
      ? null
      : line.configfile ?? line.api.replace(path: profile.configfilePath);

  List<List<Uri>> _manifestSources() {
    final known = [...?_manifest?.data.lines]
      ..sort(
        (a, b) => (_scores[a.id] ?? double.infinity).compareTo(
          _scores[b.id] ?? double.infinity,
        ),
      );
    final preferred = known
        .where((line) => line.id == _preferredConfigfileLineId)
        .firstOrNull;
    final current =
        _configfileFor(_current) ??
        (preferred == null ? null : _configfileFor(preferred));
    final others = known
        .map(_configfileFor)
        .whereType<Uri>()
        .where((source) => source != current)
        .toList();
    final seeds = profile.seedSources;
    final seen = <Uri>{};
    return [
          [?current],
          others.take(2),
          [...seeds.take(2), profile.backupSource],
          [...others.skip(2), ...seeds.skip(2)],
        ]
        .map((tier) => tier.where(seen.add).toList())
        .where((tier) => tier.isNotEmpty)
        .toList();
  }

  Future<String?> _fetch(
    Uri uri, {
    required Duration timeout,
    Future<void>? cancelled,
  }) {
    final override = _fetchOverride;
    return override == null
        ? fetchAccessLineText(uri, timeout: timeout, cancelled: cancelled)
        : Future<String?>.sync(() => override(uri)).timeout(timeout);
  }

  Future<_LineManifest?> _raceManifest() {
    final tiers = _manifestSources();
    final winner = Completer<_LineManifest?>();
    final abort = Completer<void>();
    final elapsed = Stopwatch()..start();
    var next = 0, running = 0;
    Timer? wave;
    late final Timer deadline;

    void finish(_LineManifest? result) {
      if (winner.isCompleted) return;
      wave?.cancel();
      deadline.cancel();
      _cancelManifestRace = null;
      winner.complete(result);
      abort.complete();
    }

    void launch() {
      wave?.cancel();
      if (winner.isCompleted) return;
      if (next == tiers.length) {
        if (running == 0) finish(null);
        return;
      }
      final remaining = _manifestDeadline - elapsed.elapsed;
      if (remaining <= Duration.zero) {
        finish(null);
        return;
      }
      final budget = remaining < _manifestPerSource
          ? remaining
          : _manifestPerSource;
      final sources = tiers[next++];
      running += sources.length;
      for (final source in sources) {
        unawaited(() async {
          try {
            final raw = await _fetch(
              source,
              timeout: budget,
              cancelled: abort.future,
            );
            if (raw == null || winner.isCompleted) return;
            final data = _decode(raw);
            if (data != null &&
                data.version >= (_manifest?.data.version ?? 0)) {
              finish((ciphertext: raw, data: data));
            }
          } catch (_) {
            // 当前来源未返回有效清单，继续使用这一轮的其他来源。
          } finally {
            if (--running == 0) launch();
          }
        }());
      }
      if (next < tiers.length) {
        wave = Timer(
          Duration(
            milliseconds: max(
              0,
              _manifestStagger[next] - elapsed.elapsedMilliseconds,
            ),
          ),
          launch,
        );
      }
    }

    deadline = Timer(_manifestDeadline, () => finish(null));
    _cancelManifestRace = () => finish(null);
    launch();
    return winner.future;
  }

  Future<bool> _refreshList() {
    if (_closed || switching) return Future.value(false);
    return _listRefresh ??= _loadList().whenComplete(() => _listRefresh = null);
  }

  Future<bool> _loadList() async {
    final accepted = await _raceManifest();
    if (_closed || switching) return false;
    if (accepted == null) {
      _retryListAt = DateTime.now().add(_listBackoff);
      _listBackoff = Duration(seconds: min(_listBackoff.inSeconds * 2, 600));
      return false;
    }
    _listBackoff = _healthTick;
    _retryListAt = null;
    _fetchedAt = DateTime.now();
    _manifest = accepted;
    if (!accepted.data.lines.any(
      (line) => line.id == _preferredConfigfileLineId,
    )) {
      _preferredConfigfileLineId = null;
    }
    if (!_current.isDirect) {
      final replacement = accepted.data.lines
          .where((line) => line.api == _current.api)
          .firstOrNull;
      if (_current.id != '@entry' || replacement != null) {
        if (_manualLineId == _current.id) _manualLineId = replacement?.id;
        _commitLine(replacement ?? _direct);
      }
    }
    await _persistCurrent();
    _emit();
    return true;
  }

  Future<bool> _checkHealth({
    bool force = false,
    bool full = false,
    bool startup = false,
    bool standby = false,
    bool keepalive = false,
    bool ignoreBackoff = false,
  }) {
    if (_closed || (!_active && !startup) || busy || switching) {
      return Future.value(false);
    }
    if (_health != null) return _health!;
    if (!force &&
        _requestFailures < 3 &&
        _age(_lastConfirm) < _confirmCooldown) {
      return Future.value(false);
    }
    _lastConfirm = DateTime.now();
    return _health = _runHealth(
      full: full,
      startup: startup,
      standby: standby,
      keepalive: keepalive,
      ignoreBackoff: ignoreBackoff,
    ).whenComplete(() => _health = null);
  }

  Future<bool> _runHealth({
    required bool full,
    required bool startup,
    required bool standby,
    required bool keepalive,
    required bool ignoreBackoff,
  }) async {
    final list = _listStale && (startup || _elapsed(_retryListAt))
        ? _refreshList()
        : null;
    final oldLine = _current;
    final revision = _manualRevision;
    bool sameLine() => oldLine.api == _current.api && oldLine.id == _current.id;
    _LineProbe currentProbe = _schemaRejected(oldLine)
        ? (latency: null, score: double.infinity, failures: 1)
        : await _probe(
            oldLine,
            samples: keepalive ? 1 : 2,
            deadline: const Duration(milliseconds: 2500),
            confirm: true,
          );
    if (_closed || switching || revision != _manualRevision) return false;
    if (keepalive &&
        currentProbe.latency == null &&
        sameLine() &&
        !_schemaRejected(oldLine)) {
      currentProbe = await _probe(
        oldLine,
        samples: 2,
        deadline: const Duration(milliseconds: 2500),
        confirm: true,
      );
    }
    if (_closed ||
        switching ||
        revision != _manualRevision ||
        (!_active && !startup)) {
      return false;
    }

    final oldUsable = currentProbe.latency != null && !_schemaRejected(oldLine);
    if (sameLine() && !oldUsable) {
      _failedUntil[oldLine.id] = DateTime.now().add(_failureBackoff);
      if (_manualLineId == oldLine.id) {
        _manualLineId = null;
        await _persistCurrent();
      }
    } else if (sameLine()) {
      _markHealthy();
    }
    if (_closed || switching || revision != _manualRevision) return false;

    if (!full &&
        !standby &&
        sameLine() &&
        oldUsable &&
        (currentProbe.latency! <= _slowLatency ||
            _age(_lastSwitch) < _minDwell)) {
      return true;
    }

    if (full || standby) _lastStandby = DateTime.now();
    final known = candidates;
    final failedCurrent = sameLine() && !oldUsable;
    var pool = known
        .where((line) => !failedCurrent || line.id != oldLine.id)
        .toList();
    if (!full && !failedCurrent && pool.length > 4) {
      final current = _current;
      pool = [
        current,
        ...pool.where((line) => line.id != current.id).toList()..sort(
          (a, b) => (_scores[a.id] ?? double.infinity).compareTo(
            _scores[b.id] ?? double.infinity,
          ),
        ),
      ];
      pool = pool.take(standby ? 3 : 4).toList();
    }
    final probes = <(String, Uri), _LineProbe>{};
    Future<void> measure(List<AccessLine> lines) async {
      await Future.wait(
        lines.map((line) async {
          if (line.id == oldLine.id &&
              line.api == oldLine.api &&
              oldUsable &&
              !full &&
              !standby) {
            probes[(line.id, line.api)] = currentProbe;
            return;
          }
          probes[(line.id, line.api)] = await _probe(
            line,
            samples: full || standby ? 3 : 2,
            deadline: full || standby ? null : const Duration(seconds: 5),
          );
        }),
      );
    }

    await measure(pool);
    if (list != null) {
      await list;
      final knownIds = known.map((line) => (line.id, line.api)).toSet();
      final fresh = candidates
          .where((line) => !knownIds.contains((line.id, line.api)))
          .toList();
      if (full ||
          _choose(
                pool,
                probes,
                startup: startup || failedCurrent,
                ignoreBackoff: ignoreBackoff,
              ) ==
              null) {
        pool = [...pool, ...fresh];
        await measure(fresh);
      }
    }
    if (_closed ||
        switching ||
        revision != _manualRevision ||
        (!_active && !startup)) {
      return false;
    }
    final valid = candidates.map((line) => (line.id, line.api)).toSet();
    final chosen = _choose(
      pool.where((line) => valid.contains((line.id, line.api))).toList(),
      probes,
      startup: startup || failedCurrent,
      ignoreBackoff: ignoreBackoff,
    );
    if (chosen == null) {
      if (failedCurrent || !oldUsable) {
        networkBlocked = true;
        _emit();
        _scheduleRetry();
        return false;
      }
      return true;
    }
    if (chosen.api != _current.api) {
      _commitLine(chosen, automatic: !startup);
      await _persistCurrent();
    }
    _markHealthy();
    if (_current.isDirect) await _rememberPreferredSource();
    return true;
  }

  Future<void> _rememberPreferredSource() async {
    final proxies =
        candidates
            .where(
              (line) =>
                  !line.isDirect &&
                  !_schemaRejected(line) &&
                  _scores[line.id]?.isFinite == true,
            )
            .toList()
          ..sort((a, b) => _scores[a.id]!.compareTo(_scores[b.id]!));
    final preferred = proxies.firstOrNull?.id;
    if (preferred != null && preferred != _preferredConfigfileLineId) {
      _preferredConfigfileLineId = preferred;
      await _persistCurrent();
    }
  }

  AccessLine? _choose(
    List<AccessLine> pool,
    Map<(String, Uri), _LineProbe> probes, {
    required bool startup,
    required bool ignoreBackoff,
  }) {
    final usable = pool
        .where(
          (line) =>
              probes[(line.id, line.api)]?.latency != null &&
              !_schemaRejected(line),
        )
        .toList();
    final available = ignoreBackoff
        ? usable
        : usable.where((line) => _elapsed(_failedUntil[line.id])).toList();
    final ranked = available.isEmpty ? usable : available;
    if (ranked.isEmpty) return null;
    final manual = ranked.where((line) => line.id == _manualLineId).firstOrNull;
    if (manual != null) return manual;
    double score(AccessLine line) => probes[(line.id, line.api)]!.score;
    final fastest = ranked.map(score).reduce(min);
    final near = ranked.where((line) => score(line) <= fastest * 1.3).toList();
    int typeMatch(AccessLine line) =>
        !_current.isDirect && line.type == _current.type ? 1 : 0;
    near.sort((a, b) {
      if (a.isDirect != b.isDirect) return a.isDirect ? -1 : 1;
      final weight = b.weight.compareTo(a.weight);
      if (weight != 0) return weight;
      final type = typeMatch(b).compareTo(typeMatch(a));
      return type != 0 ? type : score(a).compareTo(score(b));
    });
    final best = near.first;
    final current = ranked.where((line) => line.id == _current.id).firstOrNull;
    if (current != null &&
        !(startup && best.isDirect) &&
        score(current) <= score(best) * 1.5 + 50) {
      return current;
    }
    return best;
  }

  void _scheduleRetry() {
    if (!_active || _closed || _retryTimer?.isActive == true) return;
    const delays = [5, 10, 20, 40, 60];
    final delay = delays[min(_retryIndex++, delays.length - 1)];
    _retryTimer = Timer(Duration(seconds: delay), () {
      _retryTimer = null;
      unawaited(_checkHealth(force: true, full: true));
    });
  }

  void _markHealthy() {
    if (_schemaRejected(_current)) return;
    _lastHealthy = DateTime.now();
    _requestFailures = 0;
    _failedUntil.remove(_current.id);
    _clearNetworkBlocked();
  }

  void _clearNetworkBlocked() {
    if (!networkBlocked) return;
    networkBlocked = false;
    recoveryRevision++;
    _retryIndex = 0;
    _retryTimer?.cancel();
    _retryTimer = null;
    _emit();
  }

  void _commitLine(AccessLine line, {bool automatic = false}) {
    if (_current.api != line.api || _current.h5 != line.h5) {
      _lineGeneration++;
      if (automatic) _automaticSwitchGeneration = _lineGeneration;
      _lastSwitch = DateTime.now();
      _requestFailures = 0;
      _lastHealthy = null;
    }
    _current = line;
    _emit();
  }

  Future<void> _persistCurrent() async {
    try {
      await _save(_current, manualLineId: _manualLineId);
    } catch (_) {
      // 自动换线与签名清单撤销无需依赖本地存储。
    }
  }

  Future<_LineProbe> _probe(
    AccessLine line, {
    int samples = 3,
    Duration? deadline,
    bool confirm = false,
  }) async {
    final times = <int>[], warm = <int>[];
    int? cold;
    var failures = 0;
    final round = Stopwatch()..start();
    for (var i = 0; i < samples && failures < 2 && !_closed; i++) {
      final remaining = deadline == null
          ? 3000
          : deadline.inMilliseconds - round.elapsedMilliseconds;
      if (remaining <= 0) {
        failures++;
        break;
      }
      final uri = line.api.replace(
        path: '${line.api.path}/violet/refresh/token',
        queryParameters: {
          '_lp': '${DateTime.now().microsecondsSinceEpoch}-${_probeSequence++}',
        },
      );
      final watch = Stopwatch()..start();
      String? text;
      try {
        text = await _fetch(
          uri,
          timeout: Duration(milliseconds: min(3000, remaining)),
        );
      } catch (_) {
        // 该采样不可达。
      }
      if (text?.trim() == 'pong') {
        final milliseconds = watch.elapsedMilliseconds.clamp(1, 3000);
        times.add(milliseconds);
        if (i == 0) {
          cold = milliseconds;
        } else {
          warm.add(milliseconds);
        }
      } else {
        failures++;
        if (confirm) break;
      }
    }
    final comparable = warm.isEmpty ? times : warm;
    comparable.sort();
    final middle = comparable.length ~/ 2;
    final latency = comparable.isEmpty || confirm && failures > 0
        ? null
        : comparable.length.isOdd
        ? comparable[middle]
        : ((comparable[middle - 1] + comparable[middle]) / 2).round();
    final score = latency == null
        ? double.infinity
        : latency +
              (warm.length > 1 ? (warm.last - warm.first) * .5 : 0) +
              (cold != null && warm.isNotEmpty
                  ? max(0, cold - latency) * .25
                  : 0) +
              1500.0 * failures;
    final result = (latency: latency, score: score, failures: failures);
    if (_closed) return result;
    _scores[line.id] = score;
    measurements[line.id] = (
      latencyMs: latency,
      ok: latency != null && latency <= _slowLatency && failures == 0,
    );
    _emit();
    return result;
  }

  void _emit() {
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    _cancelManifestRace?.call();
    if (_startup != null) WidgetsBinding.instance.removeObserver(this);
    _stopOnline?.call();
    _healthTimer?.cancel();
    _retryTimer?.cancel();
    for (final timer in _stalledRequests) {
      timer.cancel();
    }
    _stalledRequests.clear();
    super.dispose();
  }
}
