import 'dart:convert';
import 'dart:math';

import 'package:s86_market/s86_market.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _deviceKey = 's86.guest.device_id';
const _favoritesKey = 's86.guest.watchlist.v1';

Future<GuestMarketController> createGuestMarketSession() async {
  const endpoint = String.fromEnvironment(
    'S86_GUEST_API_BASE_URL',
    defaultValue: 'https://api-x.761242.com',
  );
  const packageName = String.fromEnvironment(
    'S86_GUEST_PACKAGE_NAME',
    defaultValue: 'com.s869.lite.test',
  );
  final preferences = SharedPreferencesAsync();
  var deviceId = await preferences.getString(_deviceKey);
  if (deviceId == null || !RegExp(r'^[0-9a-f]{32}$').hasMatch(deviceId)) {
    final random = Random.secure();
    deviceId = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await preferences.setString(_deviceKey, deviceId);
  }
  final api = S86GuestMarketApi(
    baseUri: Uri.parse(endpoint),
    packageName: packageName,
    deviceId: deviceId,
  );
  return GuestMarketController(
    api: api,
    feed: S86GuestQuoteFeed(getTicket: api.createQuoteTicket),
    watchlist: _LocalWatchlist(preferences),
  );
}

class _LocalWatchlist implements GuestWatchlistStore {
  const _LocalWatchlist(this._preferences);

  final SharedPreferencesAsync _preferences;

  @override
  Future<List<GuestInstrument>> load() async {
    final saved = await _preferences.getStringList(_favoritesKey) ?? const [];
    final instruments = <GuestInstrument>[];
    for (final entry in saved) {
      final Object? value;
      try {
        value = jsonDecode(entry);
      } on FormatException {
        continue;
      }
      if (value case {
        'symbol': final String symbol,
        'name': final String name,
        'digits': final int digits,
      } when symbol.isNotEmpty && digits >= 0 && digits <= 20) {
        instruments.add(
          GuestInstrument(symbol: symbol, name: name, priceDigits: digits),
        );
      }
    }
    return instruments;
  }

  @override
  Future<void> save(List<GuestInstrument> instruments) =>
      _preferences.setStringList(_favoritesKey, [
        for (final instrument in instruments)
          jsonEncode({
            'symbol': instrument.symbol,
            'name': instrument.name,
            'digits': instrument.priceDigits,
          }),
      ]);
}
