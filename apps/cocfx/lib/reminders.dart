import 'store.dart';

// iOS keeps only a limited queue of scheduled local notifications. Refill it
// with the nearest events on foreground, day change and each data change.
// Do not materialize future tasks: their range is frozen by the ledger.
List<J> reminderQueue(Store store, DateTime now, {int capacity = 64}) {
  if (store.settings['reminders'] == false || capacity < 1) return [];
  final active = store.sites
      .where((s) => s['enabled'] != false)
      .map((s) => s['id'])
      .toSet();
  final time = now.millisecondsSinceEpoch;
  final queue = <J>[];

  void insert(String id, String name, int at, int start) {
    final wall = localTime(start);
    String pad(int n) => n.toString().padLeft(2, '0');
    final item = <String, dynamic>{
      'id': id,
      'title': name,
      'at': at,
      'body': '${pad(wall.hour)}:${pad(wall.minute)}',
    };
    final index = queue.indexWhere((m) => m['at'] > at);
    queue.insert(index < 0 ? queue.length : index, item);
    if (queue.length > capacity) queue.removeLast();
  }

  for (final r in store.pending(allSites: true)) {
    final int? at = r['followUp'];
    if (at != null && at > time && active.contains(r['siteId'])) {
      insert("follow:${r['id']}", r['point']['name'], at, at);
    }
  }
  for (final p in store.allPoints) {
    if (p['enabled'] == false || !active.contains(p['siteId'])) continue;
    for (final J rule in p['rules']) {
      final int? offset = rule['offset'];
      if (offset == null ||
          rule['enabled'] == false ||
          (rule['days'] as List).isEmpty) {
        continue;
      }
      final first = ruleDate(rule, 'from');
      final last = rule['to'] == null ? null : ruleDate(rule, 'to');
      // A saved occurrence can still be in the future after crossing the date
      // line. Allow two calendar days for the shift between UTC−12 and UTC+14.
      final earliest = midnight(now, -2);
      var day = first.isAfter(earliest) ? first : earliest;
      final lead = offset * Duration.millisecondsPerMinute;
      // A nonempty weekly rule yields at least one event each seven days.
      for (var i = 0; i < (capacity + 2) * 7; i++, day = midnight(day, 1)) {
        if (last != null && day.isAfter(last)) break;
        if (queue.length == capacity &&
            midnight(day, -2).millisecondsSinceEpoch - lead >=
                queue.last['at']) {
          break;
        }
        final planned = occurrence(p, rule, day);
        if (planned == null) continue;
        final String id = planned['id'];
        final saved = store.get('task', id);
        final task = saved != null && saved['cancelled'] != true
            ? saved
            : planned;
        final int start = task['start'];
        final at = start - lead;
        if (task['end'] < time ||
            at <= time ||
            task['unavailable'] != null ||
            (queue.length == capacity && at >= queue.last['at']) ||
            store.forTask(id) != null) {
          continue;
        }
        insert("check:$id", p['name'], at, start);
      }
    }
  }
  return queue;
}
