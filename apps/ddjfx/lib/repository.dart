import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'domain.dart';

class ReminderRecord {
  const ReminderRecord({
    required this.id,
    required this.host,
    required this.expiresAt,
    required this.scheduledAt,
    required this.leadDays,
  });

  final int id;
  final String host;
  final DateTime expiresAt;
  final DateTime scheduledAt;
  final int leadDays;
}

class LocalRepository {
  LocalRepository({String databaseName = 'ddjfx.db'})
    : _databaseName = databaseName;

  final String _databaseName;
  Future<Database>? _connection;

  Future<Database> _database() async {
    final pending = _connection ??= _open();
    try {
      return await pending;
    } catch (_) {
      if (identical(_connection, pending)) _connection = null;
      rethrow;
    }
  }

  Future<Database> _open() async {
    final directory = await getDatabasesPath();
    return openDatabase(
      '$directory/$_databaseName',
      version: 1,
      onCreate: (database, _) async {
        await database.execute('''
          CREATE TABLE snapshots (
            id TEXT PRIMARY KEY NOT NULL,
            detected_at INTEGER NOT NULL,
            payload TEXT NOT NULL
          )
        ''');
        await database.execute('''
          CREATE TABLE preferences (
            key TEXT PRIMARY KEY NOT NULL,
            value TEXT NOT NULL
          )
        ''');
        await database.execute('''
          CREATE TABLE reminders (
            host TEXT PRIMARY KEY NOT NULL,
            notification_id INTEGER NOT NULL UNIQUE,
            expires_at INTEGER NOT NULL,
            scheduled_at INTEGER NOT NULL,
            lead_days INTEGER NOT NULL
          )
        ''');
      },
    );
  }

  Future<List<Snapshot>> snapshots() async {
    final database = await _database();
    final rows = await database.query(
      'snapshots',
      columns: ['payload'],
      orderBy: 'detected_at DESC, id DESC',
    );
    return [
      for (final row in rows)
        Snapshot.fromJson(
          jsonDecode(row['payload']! as String) as Map<String, dynamic>,
        ),
    ];
  }

  Future<void> saveSnapshot(Snapshot snapshot) async {
    final database = await _database();
    await database.insert('snapshots', {
      'id': snapshot.id,
      'detected_at': snapshot.detectedAt.millisecondsSinceEpoch,
      'payload': jsonEncode(snapshot.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteSnapshot(String id) async {
    final database = await _database();
    await database.delete('snapshots', where: 'id = ?', whereArgs: [id]);
  }

  Future<String?> preference(String key) async {
    final database = await _database();
    final rows = await database.query(
      'preferences',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.single['value'] as String;
  }

  Future<void> setPreference(String key, String? value) async {
    final database = await _database();
    if (value == null) {
      await database.delete('preferences', where: 'key = ?', whereArgs: [key]);
      return;
    }
    await database.insert('preferences', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<ReminderRecord>> reminders() async {
    final database = await _database();
    final rows = await database.query(
      'reminders',
      orderBy: 'scheduled_at, host',
    );
    return [
      for (final row in rows)
        ReminderRecord(
          id: row['notification_id']! as int,
          host: row['host']! as String,
          expiresAt: DateTime.fromMillisecondsSinceEpoch(
            row['expires_at']! as int,
            isUtc: true,
          ),
          scheduledAt: DateTime.fromMillisecondsSinceEpoch(
            row['scheduled_at']! as int,
            isUtc: true,
          ),
          leadDays: row['lead_days']! as int,
        ),
    ];
  }

  Future<void> saveReminder(ReminderRecord reminder) async {
    final database = await _database();
    await database.transaction((transaction) async {
      final values = {
        'host': reminder.host,
        'notification_id': reminder.id,
        'expires_at': reminder.expiresAt.millisecondsSinceEpoch,
        'scheduled_at': reminder.scheduledAt.millisecondsSinceEpoch,
        'lead_days': reminder.leadDays,
      };
      final updated = await transaction.update(
        'reminders',
        values,
        where: 'host = ?',
        whereArgs: [reminder.host],
      );
      if (updated == 0) await transaction.insert('reminders', values);
    });
  }

  Future<void> deleteReminder(String host) async {
    final database = await _database();
    await database.delete('reminders', where: 'host = ?', whereArgs: [host]);
  }
}
