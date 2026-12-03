import 'package:s86_market/s86_market.dart';
import 'package:shared_preferences/shared_preferences.dart';

final class S86HostSimulationSession {
  S86HostSimulationSession(S86SimStateStore store) {
    transport = S86SimFixtureTransport(store: store);
    controller = S86SimController(api: S86SimProtocol(transport), store: store);
  }

  late final S86SimFixtureTransport transport;
  late final S86SimController controller;
}

S86HostSimulationSession createSimulationSession() =>
    S86HostSimulationSession(_FixturePreferences(SharedPreferencesAsync()));

final class _FixturePreferences implements S86SimStateStore {
  const _FixturePreferences(this._preferences);

  final SharedPreferencesAsync _preferences;

  @override
  Future<String?> read(String key) => _preferences.getString(key);

  @override
  Future<void> write(String key, String value) =>
      _preferences.setString(key, value);
}
