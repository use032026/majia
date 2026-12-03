typedef PwaPushListener = bool Function(Map<String, dynamic> message);

class PwaPushTransport {
  PwaPushTransport(PwaPushListener onMessage);

  Future<({String ticket, String token})?> prepare(
    String owner,
    String recipient,
    Map<String, dynamic> config,
    String vapid,
  ) async => null;

  Future<bool> bind(String owner, String ticket) async => false;
  Future<void> clear(String owner) async {}
  void dispose() {}
}
