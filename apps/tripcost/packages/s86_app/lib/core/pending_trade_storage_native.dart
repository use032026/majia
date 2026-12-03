import 'package:shared_preferences/shared_preferences.dart';

final _tails = <String, Future<void>>{};

Future<String?> transactPendingTrade(
  String key,
  String? Function(String? current) change,
) {
  Future<String?> update() async {
    final preferences = await SharedPreferences.getInstance();
    final before = preferences.getString(key);
    final after = change(before);
    if (before == after) return before;
    try {
      final saved = after == null
          ? await preferences.remove(key)
          : await preferences.setString(key, after);
      if (!saved) throw StateError('无法保存交易保护状态，请核对后重试');
      return after;
    } catch (_) {
      // Legacy preferences update their in-memory cache before persisting.
      await preferences.reload();
      rethrow;
    }
  }

  final previous = _tails[key];
  final result = previous == null ? update() : previous.then((_) => update());
  late final Future<void> tail;
  tail = result
      .then<void>((_) {}, onError: (Object _, StackTrace _) {})
      .whenComplete(() {
        if (identical(_tails[key], tail)) _tails.remove(key);
      });
  _tails[key] = tail;
  return result;
}
