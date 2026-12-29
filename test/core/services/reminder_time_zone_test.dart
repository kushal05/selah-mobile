// Reminders must arrive at the phone's own time, not UTC.

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notify/core/database/sync_database.dart';
import 'package:notify/core/domain/enums/prayer_enums.dart';
import 'package:notify/core/services/notification_service.dart';
import 'package:notify/core/services/prayer_reminder_service.dart';
import 'package:notify/core/sync/models/prayer_model.dart';
import 'package:notify/core/sync/repositories/prayer_repository.dart';
import 'package:notify/core/sync/providers/sync_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

class _Prayers implements PrayerRepository {
  final List<PrayerModel> active;
  _Prayers(this.active);
  @override
  Future<List<PrayerModel>> getActivePrayers(String userId) async => active;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized()
      .defaultBinaryMessenger;
  const zone = MethodChannel('flutter_timezone');
  const local = MethodChannel('dexterous.com/flutter/local_notifications');
  late List<MethodCall> calls;
  var pending = <Map<String, Object?>>[];

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    calls = [];
    pending = [];
    messenger.setMockMethodCallHandler(local, (call) async {
      calls.add(call);
      return call.method == 'pendingNotificationRequests' ? pending : null;
    });
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  void phoneIn(String name) =>
      messenger.setMockMethodCallHandler(zone, (_) async => name);

  for (final name in ['Asia/Calcutta', 'Asia/Kolkata', 'America/New_York']) {
    test('an 8:00 reminder is 8:00 in $name', () async {
      phoneIn(name);
      await NotificationService.useDeviceTimeZone();
      expect(tz.local.name, name);
      await NotificationService().scheduleDaily(
          id: 1, title: 't', body: 'b', hour: 8, minute: 0, prayer: false);
      final args = calls.lastWhere((c) => c.method == 'zonedSchedule').arguments
          as Map;
      expect(args['timeZoneName'], name);
      expect(args['scheduledDateTime'], contains('T08:00'));
      expect((args['platformSpecifics'] as Map)['channelId'], 'notify_reminders');
    });
  }

  test('the next day keeps its hour across a clock change', () async {
    phoneIn('America/New_York');
    await NotificationService.useDeviceTimeZone();
    // Clocks go forward on 14 March 2027.
    final next = NotificationService.daysLater(
        tz.TZDateTime(tz.local, 2027, 3, 13, 8), 1);
    expect((next.day, next.hour), (14, 8));
  });

  test('iPhone asks for permission, and a refusal is reported', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    IOSFlutterLocalNotificationsPlugin.registerWith();
    messenger.setMockMethodCallHandler(local, (call) async {
      calls.add(call);
      return call.method == 'requestPermissions' ? false : null;
    });
    expect(await NotificationService().requestPermission(), isFalse);
    expect(calls.map((c) => c.method), contains('requestPermissions'));
  });

  test('a zone that cannot be named becomes the phone\'s present offset',
      () async {
    phoneIn('Mars/Olympus');
    await NotificationService.useDeviceTimeZone();
    expect(tz.TZDateTime.now(tz.local).timeZoneOffset,
        DateTime.now().timeZoneOffset);

    final india =
        NotificationService.offsetZone(const Duration(hours: 5, minutes: 30));
    expect(india.name, 'GMT+05:30');
    expect(tz.TZDateTime(india, 2027, 1, 1, 7).toUtc().toIso8601String(),
        contains('T01:30'));
    expect(NotificationService.offsetZone(const Duration(hours: -3)).name,
        'GMT-03:00');
  });

  test('looking the zone up again never passes through UTC', () async {
    phoneIn('Asia/Kolkata');
    await NotificationService.useDeviceTimeZone();
    phoneIn('Europe/London');
    final lookup = NotificationService.useDeviceTimeZone();
    expect(tz.local.name, 'Asia/Kolkata');
    await lookup;
    expect(tz.local.name, 'Europe/London');
    expect(NotificationService.timeZone, 'Europe/London');
  });

  test('existing reminders move to their stored time; no new ones appear',
      () async {
    phoneIn('Asia/Kolkata');
    await NotificationService.useDeviceTimeZone();
    PrayerModel prayer(String id, PrayerFrequency f) => PrayerModel.create(
          id: id,
          userId: 'u',
          title: id,
          content: '',
          frequency: f,
          category: '',
          reminderAt: DateTime(2027, 1, 1, 18, 30).millisecondsSinceEpoch,
        );
    int idOf(String s) => s.hashCode & 0x7FFFFFFF;
    pending = [
      {'id': idOf('daily'), 'title': '', 'body': '', 'payload': ''},
      {'id': idOf('week') + 1, 'title': '', 'body': '', 'payload': ''},
      {'id': 99, 'title': 'something else', 'body': '', 'payload': ''},
    ];
    await PrayerReminderService(
      notificationService: NotificationService(),
      prayerRepo: _Prayers([
        prayer('daily', PrayerFrequency.daily),
        prayer('week', PrayerFrequency.weekdays),
        prayer('none', PrayerFrequency.daily),
      ]),
      userId: 'u',
    ).rescheduleExisting();
    final set = [
      for (final c in calls)
        if (c.method == 'zonedSchedule') c.arguments as Map,
    ];
    expect(set.map((a) => a['id']),
        [idOf('daily'), for (var d = 1; d <= 5; d++) idOf('week') + d]);
    expect(set.every((a) => '${a['scheduledDateTime']}'.contains('T18:30')),
        isTrue);
    expect(calls.map((c) => c.method), isNot(contains('cancelAll')));
  });

  test('a prayer no longer on weekdays loses its weekday reminders', () async {
    phoneIn('Asia/Kolkata');
    await NotificationService.useDeviceTimeZone();
    final id = 'p'.hashCode & 0x7FFFFFFF;
    pending = [
      for (var d = 1; d <= 5; d++)
        {'id': id + d, 'title': '', 'body': '', 'payload': ''},
    ];
    await PrayerReminderService(
      notificationService: NotificationService(),
      prayerRepo: _Prayers([
        PrayerModel.create(
            id: 'p', userId: 'u', title: 'p', content: '',
            frequency: PrayerFrequency.daily, category: ''),
      ]),
      userId: 'u',
    ).rescheduleExisting();
    expect([
      for (final c in calls)
        if (c.method == 'cancel') (c.arguments as Map)['id'],
    ], containsAll([for (var d = 1; d <= 5; d++) id + d]));
  });

  test('a reminder for a later date comes on that date, not from tomorrow',
      () async {
    phoneIn('Asia/Kolkata');
    await NotificationService.useDeviceTimeZone();
    await NotificationService().scheduleDaily(
        id: 1, title: 't', body: 'b', hour: 7, minute: 0,
        onceOn: DateTime.utc(2100, 5, 9));
    final args =
        calls.lastWhere((c) => c.method == 'zonedSchedule').arguments as Map;
    expect(args['scheduledDateTime'], contains('2100-05-09T07:00'));
    // The plugin moves a repeating one to the next 7:00, whatever its date.
    expect(args['matchDateTimeComponents'], isNull);
  });

  test('the one-time fix waits for the zone and the first sync', () async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = SyncDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    Future<bool> doneAfterRun() async {
      final container = ProviderContainer(overrides: [
        syncDatabaseProvider.overrideWithValue(db),
        sharedPreferencesProvider.overrideWithValue(prefs),
        currentUserIdProvider.overrideWith((ref) => 'u'),
        prayerReminderServiceProvider.overrideWithValue(PrayerReminderService(
            notificationService: NotificationService(),
            prayerRepo: _Prayers([]),
            userId: 'u')),
      ]);
      addTearDown(container.dispose);
      await container.read(reminderTimeZoneFixProvider.future);
      return prefs.getBool('prayer_reminders_local_time') ?? false;
    }

    phoneIn('Asia/Kolkata');
    await NotificationService.useDeviceTimeZone();
    expect(await doneAfterRun(), isFalse, reason: 'nothing pulled yet');
    await db.updateSyncState(
        const SyncStateCompanion(lastPullTimestamp: Value(1)));
    NotificationService.timeZone = null;
    expect(await doneAfterRun(), isFalse, reason: 'zone not looked up yet');
    await NotificationService.useDeviceTimeZone();
    expect(await doneAfterRun(), isTrue);
  });
}
