import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:timezone/data/latest_all.dart' as tz_data;

import '../theme/app_theme.dart';

/// Service for managing local notifications
class NotificationService {
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;

  /// The notification icon's tint, and that of the app name beside it; the
  /// same brandBlue the manifest gives pushes (`notification_accent`).
  static const _accent = AppTheme.brandBlue;

  /// Initialize the notification plugin with platform-specific settings
  Future<void> initialize() async {
    if (_initialized) return;

    await useDeviceTimeZone();

    // A white silhouette of the logo, not the launcher icon: the status bar
    // keeps only an icon's alpha, so the full-colour square came out as a
    // solid white box. Kept through release shrinking by res/raw/keep.xml.
    const androidSettings =
        AndroidInitializationSettings('@drawable/ic_stat_selah');
    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const settings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    await _plugin.initialize(settings);
    await _createAndroidChannels();
    _initialized = true;
  }

  /// Makes scheduled times the phone's own. Without this they are UTC: an 8:00
  /// reminder arrived at 13:30 in India.
  ///
  /// The full zone list, because the short one lacks the older names some
  /// phones still report ("Asia/Calcutta"). A phone whose zone cannot be named
  /// gets its present offset, which is right until its clocks next change.
  static Future<void> useDeviceTimeZone() async {
    // Once only: loading puts scheduled times on UTC until the zone is set.
    if (timeZone == null) tz_data.initializeTimeZones();
    tz.Location zone;
    try {
      final name = (await FlutterTimezone.getLocalTimezone()).identifier;
      zone = tz.getLocation(name);
    } catch (e) {
      debugPrint('Time zone unknown, using the offset: $e');
      zone = offsetZone(DateTime.now().timeZoneOffset);
    }
    tz.setLocalLocation(zone);
    timeZone = zone.name;
  }

  /// The zone scheduled times are in; null before it has been looked up.
  static String? timeZone;

  /// A zone that is always [offset] from UTC, named as Android understands it.
  @visibleForTesting
  static tz.Location offsetZone(Duration offset) {
    String two(int n) => n.toString().padLeft(2, '0');
    final minutes = offset.inMinutes.abs();
    final name = 'GMT${offset.isNegative ? '-' : '+'}'
        '${two(minutes ~/ 60)}:${two(minutes % 60)}';
    return tz.Location(name, [tz.minTime], [0], [
      tz.TimeZone(offset.inMilliseconds, isDst: false, abbreviation: name),
    ]);
  }

  /// Ids of the notifications scheduled on this phone.
  Future<Set<int>> scheduledIds() async =>
      {for (final r in await _plugin.pendingNotificationRequests()) r.id};

  /// Pre-create all Android notification channels so FCM can use them
  /// immediately — even before the first local notification is shown.
  Future<void> _createAndroidChannels() async {
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return;

    const channels = [
      AndroidNotificationChannel(
        'notify_reminders',
        'Reminders',
        description: 'Daily habit and prayer reminders',
        importance: Importance.high,
      ),
      AndroidNotificationChannel(
        'notify_social',
        'Social',
        description: 'Friend requests, group invites, and more',
        importance: Importance.defaultImportance,
      ),
      AndroidNotificationChannel(
        'notify_general',
        'General',
        description: 'General notifications',
        importance: Importance.defaultImportance,
      ),
      AndroidNotificationChannel(
        'notify_prayer_reminders',
        'Prayer reminders',
        description: 'Reminders for your prayer times',
        importance: Importance.high,
      ),
    ];

    for (final channel in channels) {
      await android.createNotificationChannel(channel);
    }
  }

  /// Request notification permissions (primarily for iOS/Android 13+)
  Future<bool> requestPermission() async {
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) {
      final granted = await android.requestNotificationsPermission();
      return granted ?? false;
    }
    final ios = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    if (ios != null) {
      return await ios.requestPermissions(
              alert: true, badge: true, sound: true) ??
          false;
    }
    return true;
  }

  /// Show an immediate notification
  Future<void> showNotification({
    required int id,
    required String title,
    required String body,
  }) async {
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'notify_general',
        'General',
        color: _accent,
        channelDescription: 'General notifications',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      ),
      iOS: DarwinNotificationDetails(),
    );
    await _plugin.show(id, title, body, details);
  }

  /// Schedule a daily notification at a specific time. A [prayer] one uses the
  /// prayer reminders channel, any other the general reminders channel.
  ///
  /// With [onceOn], a later date, it comes that day only: a repeating one
  /// starts the next day whatever date it is given.
  Future<void> scheduleDaily({
    required int id,
    required String title,
    required String body,
    required int hour,
    required int minute,
    bool prayer = true,
    DateTime? onceOn,
  }) async {
    final now = tz.TZDateTime.now(tz.local);
    var scheduled = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );
    if (scheduled.isBefore(now)) {
      // By date, not 24 hours: across a clock change those differ, and the
      // reminder would keep the wrong hour from then on.
      scheduled = daysLater(scheduled, 1);
    }
    if (onceOn != null) {
      scheduled = tz.TZDateTime(
          tz.local, onceOn.year, onceOn.month, onceOn.day, hour, minute);
    }

    await _plugin.zonedSchedule(
      id,
      title,
      body,
      scheduled,
      prayer ? _prayerNotificationDetails : _detailsForType('habit_'),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      matchDateTimeComponents: onceOn == null ? DateTimeComponents.time : null,
    );
  }

  @visibleForTesting
  static tz.TZDateTime daysLater(tz.TZDateTime t, int days) => tz.TZDateTime(
      tz.local, t.year, t.month, t.day + days, t.hour, t.minute);

  /// Schedule a weekly notification on a specific day and time
  Future<void> scheduleWeekly({
    required int id,
    required String title,
    required String body,
    required int weekday,
    required int hour,
    required int minute,
  }) async {
    final now = tz.TZDateTime.now(tz.local);
    var scheduled = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );
    // Advance to the target weekday
    while (scheduled.weekday != weekday) {
      scheduled = daysLater(scheduled, 1);
    }
    if (scheduled.isBefore(now)) {
      scheduled = daysLater(scheduled, 7);
    }

    await _plugin.zonedSchedule(
      id,
      title,
      body,
      scheduled,
      _prayerNotificationDetails,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
    );
  }

  /// Schedule a monthly notification on the 1st of each month at a specific time
  Future<void> scheduleMonthly({
    required int id,
    required String title,
    required String body,
    required int hour,
    required int minute,
  }) async {
    final now = tz.TZDateTime.now(tz.local);
    // Schedule for the 1st of the current or next month
    var scheduled = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      1,
      hour,
      minute,
    );
    if (scheduled.isBefore(now)) {
      // Move to 1st of next month
      final nextMonth = now.month == 12 ? 1 : now.month + 1;
      final nextYear = now.month == 12 ? now.year + 1 : now.year;
      scheduled = tz.TZDateTime(tz.local, nextYear, nextMonth, 1, hour, minute);
    }

    await _plugin.zonedSchedule(
      id,
      title,
      body,
      scheduled,
      _prayerNotificationDetails,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      matchDateTimeComponents: DateTimeComponents.dayOfMonthAndTime,
    );
  }

  /// Cancel a specific notification
  Future<void> cancelNotification(int id) async {
    await _plugin.cancel(id);
  }

  /// Display a foreground notification for an incoming FCM [RemoteMessage].
  ///
  /// Uses the `notify_social` channel for social/collaboration messages and
  /// `notify_reminders` for habit/prayer reminders; falls back to
  /// `notify_general` for unknown types.
  Future<void> showFcmNotification(RemoteMessage message) async {
    final notification = message.notification;
    if (notification == null) return;

    final title = notification.title ?? '';
    final body = notification.body ?? '';
    final type = message.data['type'] as String? ?? '';

    final details = _detailsForType(type);
    await _plugin.show(
      message.hashCode,
      title,
      body,
      details,
      payload: type,
    );
  }

  NotificationDetails _detailsForType(String type) {
    if (type.startsWith('social_') || type == 'prayer_collaborator') {
      return const NotificationDetails(
        android: AndroidNotificationDetails(
          'notify_social',
          'Social',
          color: _accent,
          channelDescription: 'Friend requests, group invites, and more',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
        ),
        iOS: DarwinNotificationDetails(),
      );
    }
    if (type.startsWith('habit_')) {
      return const NotificationDetails(
        android: AndroidNotificationDetails(
          'notify_reminders',
          'Reminders',
          color: _accent,
          channelDescription: 'Daily habit and prayer reminders',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(),
      );
    }
    return const NotificationDetails(
      android: AndroidNotificationDetails(
        'notify_general',
        'General',
        color: _accent,
        channelDescription: 'General notifications',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      ),
      iOS: DarwinNotificationDetails(),
    );
  }

  NotificationDetails get _prayerNotificationDetails {
    return const NotificationDetails(
      android: AndroidNotificationDetails(
        'notify_prayer_reminders',
        'Prayer reminders',
        color: _accent,
        channelDescription: 'Reminders for your prayer times',
        importance: Importance.high,
        priority: Priority.high,
      ),
      iOS: DarwinNotificationDetails(),
    );
  }
}
