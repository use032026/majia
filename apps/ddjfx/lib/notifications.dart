import 'dart:ui';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

class ReminderService {
  final _notifications = FlutterLocalNotificationsPlugin();
  Future<void>? _initialization;

  Future<void> _initialize() async {
    await _notifications.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_certificate_reminder'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
          defaultPresentBadge: false,
        ),
      ),
    );
  }

  Future<void> _ensureInitialized() async {
    final initialization = _initialization ??= _initialize();
    try {
      await initialization;
    } catch (_) {
      if (identical(_initialization, initialization)) {
        _initialization = null;
      }
      rethrow;
    }
  }

  Future<bool> _requestPermission() async {
    final android = _notifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android != null) {
      return await android.requestNotificationsPermission() == true;
    }
    final ios = _notifications
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    return await ios?.requestPermissions(alert: true, sound: true) == true;
  }

  Future<bool> schedule({
    required int id,
    required DateTime scheduledAt,
    required String title,
    required String body,
  }) async {
    _validateFutureTime(scheduledAt);
    await _ensureInitialized();
    if (!await _requestPermission()) return false;
    _validateFutureTime(scheduledAt);

    final isChinese = PlatformDispatcher.instance.locale.languageCode == 'zh';
    await _notifications.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: tz.TZDateTime.from(scheduledAt, tz.UTC),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'certificate_reminders',
          isChinese ? '证书到期提醒' : 'Certificate reminders',
        ),
        iOS: const DarwinNotificationDetails(presentBadge: false),
      ),
    );
    return true;
  }

  Future<void> cancel(int id) async {
    await _ensureInitialized();
    await _notifications.cancel(id: id);
  }

  void _validateFutureTime(DateTime scheduledAt) {
    if (!scheduledAt.isAfter(DateTime.now())) {
      throw ArgumentError.value(
        scheduledAt,
        'scheduledAt',
        'Must be in the future',
      );
    }
  }
}
