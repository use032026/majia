import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';

const defaultPhoneCountry = <String, dynamic>{
  'key': 'CN',
  'name': '中国',
  'code': '+86',
  'flag_url': 'assets/images/cn.png',
};

typedef PhoneCountryDirectory = ({
  List<Map<String, dynamic>> hot,
  List<Map<String, dynamic>> countries,
});

String phoneCountryDialCode(Object? value) {
  final code = value?.toString().trim() ?? '';
  return code.isEmpty || code.startsWith('+') ? code : '+$code';
}

class PhoneCountryPreferences {
  PhoneCountryPreferences._(this._api)
    : _storageKey =
          's86.phoneCountry.${sha256.convert(utf8.encode(jsonEncode([_api.runtime.apiBaseUrl, _api.runtime.packageName])))}';

  static final _instances = Expando<PhoneCountryPreferences>();
  factory PhoneCountryPreferences(ApiClient api) =>
      _instances[api] ??= PhoneCountryPreferences._(api);

  final ApiClient _api;
  final String _storageKey;
  ({int session, String language})? _directoryScope;
  Future<PhoneCountryDirectory>? _directory;
  int? _ipSession;
  Future<String>? _ip;
  ({String language, Map<String, dynamic> country})? _selection;
  ({int session, String language, Map<String, dynamic>? country})? _derived;

  Future<PhoneCountryDirectory> directory() {
    final scope = (session: _api.sessionGeneration, language: _api.locale);
    if (_directoryScope == scope && _directory != null) return _directory!;
    _directoryScope = scope;
    late final Future<PhoneCountryDirectory> pending;
    pending = _loadDirectory(scope.language).onError<Object>((error, stack) {
      if (identical(_directory, pending)) _directory = null;
      Error.throwWithStackTrace(error, stack);
    });
    return _directory = pending;
  }

  Future<PhoneCountryDirectory> _loadDirectory(String language) async {
    final response = await _api.get(
      '/violet/api/account/countries',
      query: {'language': language},
    );
    return (
      hot: _countries(response is Map ? response['hot_countries'] : null),
      countries: _countries(response is Map ? response['countries'] : response),
    );
  }

  Future<void> remember(Map<String, dynamic> country) async {
    final row = _country(country);
    if (row == null) return;
    final selection = (language: _api.locale, country: row);
    _selection = selection;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!identical(_selection?.country, row)) return;
      await prefs.setString(
        _storageKey,
        jsonEncode({
          'language': selection.language,
          'country': selection.country,
        }),
      );
    } catch (_) {
      // The active selection remains available in this app session.
    }
  }

  Future<({String language, Map<String, dynamic> country})?> _saved() async {
    if (_selection != null) return _selection;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_selection != null) return _selection;
      final raw = prefs.getString(_storageKey);
      if (raw == null) return null;
      final value = jsonDecode(raw);
      if (value is Map && value['language'] is String) {
        final row = _country(value['country']);
        if (row != null) {
          return _selection = (
            language: value['language'] as String,
            country: row,
          );
        }
      }
    } catch (_) {
      // A stored preference is optional.
    }
    return null;
  }

  Future<Map<String, dynamic>?> preferred({bool useIp = true}) async {
    final selection = await _saved();
    if (selection != null && selection.language == _api.locale) {
      return selection.country;
    }
    final generation = _api.sessionGeneration;
    final language = _api.locale;
    if (!useIp || !_api.hasSession) {
      final derived = _derived;
      return selection?.country ??
          (derived?.session == generation && derived?.language == language
              ? derived?.country
              : null);
    }
    try {
      final data = await directory();
      if (generation != _api.sessionGeneration || language != _api.locale) {
        return null;
      }
      final countries = [...data.hot, ...data.countries];
      final selected = _selection?.country;
      if (selected != null) return _localized(selected, countries);
      if (countries.isEmpty) return null;
      if (_ipSession != generation) {
        _ipSession = generation;
        _ip = _loadIpDialCode();
      }
      final dial = await _ip!;
      if (generation != _api.sessionGeneration || language != _api.locale) {
        return null;
      }
      final confirmed = _selection?.country;
      if (confirmed != null) return _localized(confirmed, countries);
      final country =
          countries
              .where((country) => dial.isNotEmpty && country['code'] == dial)
              .firstOrNull ??
          countries.where((country) => country['key'] == 'CN').firstOrNull;
      _derived = (session: generation, language: language, country: country);
      return country;
    } catch (_) {
      return _selection?.country;
    }
  }

  Future<String> _loadIpDialCode() async {
    try {
      final raw = await _api.get('/violet/api/account/get/ip_location');
      return phoneCountryDialCode(raw is Map ? raw['area_code'] : null);
    } catch (_) {
      return '';
    }
  }

  static Map<String, dynamic> _localized(
    Map<String, dynamic> selected,
    List<Map<String, dynamic>> countries,
  ) =>
      countries.where((row) => row['key'] == selected['key']).firstOrNull ??
      selected;

  static List<Map<String, dynamic>> _countries(Object? rows) => rows is List
      ? rows.map(_country).whereType<Map<String, dynamic>>().toList()
      : [];

  static Map<String, dynamic>? _country(Object? raw) {
    if (raw is! Map) return null;
    final key = '${raw['key'] ?? ''}'.trim().toUpperCase();
    if (key.isEmpty) return null;
    final flag = '${raw['flag_url'] ?? raw['flag'] ?? ''}';
    return {
      'key': key,
      'name': '${raw['name'] ?? raw['value'] ?? raw['country_name'] ?? key}',
      'code': phoneCountryDialCode(raw['code'] ?? raw['tel_area_code']),
      if (flag.isNotEmpty) 'flag_url': flag,
    };
  }
}
