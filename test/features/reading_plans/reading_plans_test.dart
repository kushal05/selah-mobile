// Reading plans: progress, missed days, the Bible habit, reminders, screens.

import 'dart:async';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:notify/core/database/sync_database.dart';
import 'package:notify/core/services/notification_service.dart';
import 'package:notify/core/sync/providers/sync_providers.dart';
import 'package:notify/core/sync/services/auth_service.dart';
import 'package:notify/core/testing/test_clock.dart';
import 'package:notify/core/theme/app_theme.dart';
import 'package:notify/features/bible/presentation/providers/bible_providers.dart';
import 'package:notify/features/habits/presentation/providers/habit_analytics_providers.dart';
import 'package:notify/features/home/presentation/providers/habit_providers.dart';
import 'package:notify/features/reading_plans/data/reading_plan_repository.dart';
import 'package:notify/features/reading_plans/domain/plan_schedule.dart';
import 'package:notify/features/reading_plans/domain/plan_state.dart';
import 'package:notify/features/reading_plans/presentation/providers/reading_plan_providers.dart';
import 'package:notify/features/reading_plans/presentation/screens/plan_complete_screen.dart';
import 'package:notify/features/reading_plans/presentation/screens/reading_plan_screen.dart';
import 'package:notify/features/reading_plans/presentation/screens/reading_plans_screen.dart';
import 'package:notify/features/reading_plans/presentation/screens/start_plan_screen.dart';
import 'package:notify/features/reading_plans/presentation/widgets/plan_reading_footer.dart';
import 'package:notify/features/reading_plans/presentation/widgets/todays_reading_card.dart';
import 'package:notify/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What is scheduled, by id. A cancel takes a moment, as on a phone.
final _installed = StateProvider((ref) => ['NIV']);

class _Notifications implements NotificationService {
  final scheduled = <int, String>{};

  /// Every call, and a plan title that cannot be scheduled.
  var calls = 0;
  String? failing;
  var cancelTakes = const Duration(milliseconds: 10);
  var cancelFails = false;
  var allowed = true;

  @override
  Future<bool> requestPermission() async => allowed;

  @override
  Future<void> scheduleDaily({
    required int id,
    required String title,
    required String body,
    required int hour,
    required int minute,
    bool prayer = true,
    DateTime? onceOn,
  }) async {
    calls++;
    if (body == failing) throw ArgumentError('Must be a date in the future');
    scheduled[id] = '$body $hour:$minute ${prayer ? 'prayer' : 'plan'}'
        '${onceOn == null ? '' : ' on ${dateKey(onceOn)}'}';
  }

  @override
  Future<void> cancelNotification(int id) async {
    await Future<void>.delayed(cancelTakes);
    if (cancelFails) throw Exception('lost');
    scheduled.remove(id);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

ReadingKey _k(int day, [int index = 0]) => (day: day, index: index);

void main() {
  late SyncDatabase db;
  late ProviderContainer container;
  late ReadingPlanRepository repo;
  late _Notifications notifications;

  // John 1-6 in three days of two chapters.
  const schedule = PlanSchedule([
    [PlanReading(43, 1), PlanReading(43, 2)],
    [PlanReading(43, 3), PlanReading(43, 4)],
    [PlanReading(43, 5), PlanReading(43, 6)],
  ]);
  void clock(int month, int day) => TestClock.setFixed(
      DateTime(2027, month, day, 9).millisecondsSinceEpoch);

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    clock(3, 1);
    notifications = _Notifications();
    db = SyncDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(overrides: [
      syncDatabaseProvider.overrideWithValue(db),
      currentUserIdProvider.overrideWith((ref) => 'user-1'),
      deviceIdProvider.overrideWith((ref) => 'device-1'),
      defaultBibleVersionProvider.overrideWithValue('NIV'),
      bibleTranslationsProvider.overrideWith((ref) => ref.watch(_installed)),
      notificationServiceProvider.overrideWithValue(notifications),
      // Without its midnight timer, which would outlive a widget test.
      todayProvider.overrideWith((ref) => dateKey(
          DateTime.fromMillisecondsSinceEpoch(TestClock.now()))),
      sharedPreferencesProvider
          .overrideWithValue(await SharedPreferences.getInstance()),
    ]);
    await container.read(authServiceProvider).saveToken(AuthToken(
        accessToken: 'a', expiresAt: DateTime(2100), userId: 'user-1'));
    repo = container.read(readingPlanRepositoryProvider);
  });
  tearDown(() async {
    TestClock.reset();
    container.dispose();
    await db.close();
  });

  Future<String> start({int startDay = 20270301, String title = 'John'}) =>
      repo.start(title: title, schedule: schedule, startDay: startDay);
  Future<PlanState> state(String id, {int today = 20270301}) async {
    final plan = (await repo.watchPlans().first).firstWhere((p) => p.id == id);
    return PlanState(
        plan: plan,
        schedule: PlanSchedule.decode(plan.schedule),
        read: (await repo.watchRead().first)[id] ?? {},
        today: today);
  }

  Future<int> ops() async => (await db.select(db.oplog).get()).length;

  group('progress', () {
    test('a day, then the plan, finishes; unticking opens it again', () async {
      final id = await start();
      expect(await repo.setRead(id, [_k(1)], read: true),
          (dayDone: false, planDone: false));
      expect(await repo.setRead(id, [_k(1, 1)], read: true),
          (dayDone: true, planDone: false));
      final before = await ops();
      await repo.setRead(id, [_k(1, 1)], read: true);
      expect(await ops(), before, reason: 'already read: nothing to sync');

      await repo.setRead(id, [_k(2), _k(2, 1), _k(3)], read: true);
      expect((await repo.setRead(id, [_k(3, 1)], read: true)).planDone, isTrue);
      var s = await state(id);
      expect((s.status, s.plan.status, s.progress),
          (PlanStatus.completed, 'completed', 1.0));
      expect(s.plan.completedAt, isNotNull);

      await repo.setRead(id, [_k(2)], read: false);
      s = await state(id);
      expect((s.status, s.plan.completedAt, s.readCount),
          (PlanStatus.active, null, 5));
      expect(await db.select(db.readingPlanProgress).get(), hasLength(6),
          reason: 'unticking keeps the row');
    });

    test('only the call that finishes the plan says so', () async {
      final id = await start();
      final all = [
        for (var d = 1; d <= 3; d++) ...[_k(d), _k(d, 1)],
      ];
      expect((await repo.setRead(id, all, read: true)).planDone, isTrue);
      expect((await repo.setRead(id, all, read: true)).planDone, isFalse);
    });

    test('ids are the same on every device', () {
      expect(readingProgressId('p', _k(1)), readingProgressId('p', _k(1)));
      final ids = {
        for (final p in ['p', 'q'])
          for (var d = 1; d < 13; d++)
            for (var i = 0; i < 12; i++) readingProgressId(p, _k(d, i)),
      };
      expect(ids, hasLength(2 * 12 * 12));
      // Pinned: another value would orphan the progress already stored.
      expect(readingProgressId('p', _k(1)),
          '0903593b-55b6-5ddc-a499-388e6c97d9c9');
    });

    test('missed days, and moving the schedule', () async {
      final id = await start();
      await repo.setRead(id, [_k(1), _k(1, 1), _k(2)], read: true);
      var s = await state(id, today: 20270303);
      expect(s.todayNumber, 3);
      expect(s.missed, [_k(2, 1)]);
      expect(s.next, _k(2, 1));

      await repo.moveTo(id, s.movedStartDay);
      s = await state(id, today: 20270303);
      expect((s.todayNumber, s.missed.length, s.readCount), (2, 0, 3));
    });

    test('dates across a month, a leap day and a clock change', () {
      expect(dateFromKey(20280301).difference(dateFromKey(20280228)).inDays, 2);
      expect(dateKey(dateFromKey(20270328).add(const Duration(days: 1))),
          20270329);
    });

    test('a pause does not count as missed days', () async {
      final id = await start();
      await repo.setRead(id, [_k(1), _k(1, 1)], read: true);
      await repo.pause(id);
      var s = await state(id, today: 20270420);
      expect((s.status, s.missed.length), (PlanStatus.paused, 0));
      await repo.resume(s);
      s = await state(id, today: 20270420);
      expect((s.status, s.todayNumber, s.missed.length),
          (PlanStatus.active, 2, 0));
    });

    test('days missed before a pause are still missed after it', () async {
      final id = await start();
      await repo.setRead(id, [_k(1), _k(1, 1)], read: true);
      clock(3, 3); // day 2 was missed
      await repo.pause(id);
      await repo.resume(await state(id, today: 20270420));
      var s = await state(id, today: 20270420);
      expect((s.plan.startDay, s.todayNumber), (20270418, 3));
      expect(s.missed, [_k(2), _k(2, 1)]);

      // Again: only the days of this pause.
      clock(4, 20);
      await repo.pause(id);
      await repo.resume(await state(id, today: 20270422));
      s = await state(id, today: 20270422);
      expect((s.todayNumber, s.missed.length), (3, 2));
    });

    test('a pause before the plan starts, or after its last day', () async {
      final later = await start(startDay: 20270310);
      await repo.pause(later);
      await repo.resume(await state(later, today: 20270305));
      expect((await state(later)).plan.startDay, 20270310);
      await repo.pause(later);
      await repo.resume(await state(later, today: 20270315));
      expect((await state(later, today: 20270315)).todayNumber, 1);

      final over = await start(title: 'Over');
      clock(3, 20);
      await repo.pause(over);
      await repo.resume(await state(over, today: 20270325));
      final s = await state(over, today: 20270325);
      expect((s.todayNumber, s.missed.length), (20, 6));
    });

    test('resuming a plan read ahead keeps its dates', () async {
      final id = await start();
      await repo.setRead(id, [_k(1), _k(1, 1), _k(2), _k(2, 1)], read: true);
      await repo.pause(id);
      await repo.resume(await state(id));
      expect((await state(id)).plan.startDay, 20270301);
    });
  });

  group('the same plan twice', () {
    /// As another phone would have started it while offline.
    Future<String> copy(String id, {String status = 'active'}) async {
      final plan = await (db.select(db.readingPlans)
            ..where((p) => p.id.equals(id)))
          .getSingle();
      final other = '$id-copy$status';
      await db.into(db.readingPlans).insert(plan.copyWith(
          id: other, status: status, createdAt: plan.createdAt + 1));
      return other;
    }

    test('starting one being followed, or paused, gives that one', () async {
      final id = await start();
      expect(await start(startDay: 20270401), id);
      expect((await state(id)).plan.startDay, 20270301);
      await repo.pause(id);
      expect(await start(), id);
      expect(await start(title: 'Another'), isNot(id));

      final ready = await repo.start(
          title: 'A', schedule: schedule, startDay: 20270301, templateKey: 'k');
      expect(
          await repo.start(
              title: 'In another language', schedule: schedule,
              startDay: 20270301, templateKey: 'k'),
          ready);
    });

    test('one finished or deleted can be started again', () async {
      final id = await start();
      await repo.setRead(id, [
        for (var d = 1; d <= 3; d++) ...[_k(d), _k(d, 1)],
      ], read: true);
      final again = await start();
      expect(again, isNot(id));
      await repo.delete(again);
      expect(await start(), isNot(again));
    });

    test('of duplicates, the one with the most read is kept, else the oldest',
        () async {
      final id = await start();
      final other = await copy(id);
      final done = await copy(id, status: 'completed');
      Future<Map<String, String>> spare() async => {
            for (final e in duplicatePlans([
              for (final p in await repo.watchPlans().first) await state(p.id),
            ]).entries)
              e.key.plan.id: e.value.plan.id,
          };
      expect(await spare(), {other: id});
      expect(await start(), id);
      await repo.setRead(other, [_k(1)], read: true);
      expect(await spare(), {id: other});
      expect(await start(), other);
      // The finished one is neither a duplicate nor in the way.
      // Removing them keeps the oldest, with what was read in the other.
      expect(await repo.removeDuplicates(), {other: id});
      expect({for (final p in await repo.watchPlans().first) p.id}, {id, done});
      expect((await state(id)).read, {_k(1)});
      final before = await ops();
      expect(await repo.removeDuplicates(), isEmpty);
      expect(await ops(), before);
    });

    test('two devices removing them before they sync keep the same one',
        () async {
      // Which is read furthest differs between the two.
      Future<Set<String>> left(String furthest) async {
        final id = await start();
        final other = await copy(id);
        await repo.setRead(furthest == 'old' ? id : other,
            [_k(1), _k(1, 1)], read: true);
        await repo.removeDuplicates();
        final plans = await db.select(db.readingPlans).get();
        final kept = plans.singleWhere((p) => p.deleted == 0);
        expect((await state(kept.id)).read, {_k(1), _k(1, 1)});
        final result = {kept.id == id ? 'old' : 'new'};
        await repo.delete(id);
        return result;
      }

      expect(await left('old'), {'old'});
      expect(await left('new'), {'old'});
    });

    test('the one kept goes on as the one being followed did', () async {
      final id = await start();
      final other = await copy(id);
      await repo.pause(id);
      await repo.moveTo(other, 20270315);
      // Nothing read in either: the one not paused is the one followed.
      expect(await start(), other);
      await repo.removeDuplicates();
      final kept = await state(id);
      expect((kept.status, kept.plan.startDay), (PlanStatus.active, 20270315));
    });

    test('read half in each, it is finished', () async {
      final id = await start();
      final other = await copy(id);
      await repo.setRead(id, [_k(1), _k(1, 1), _k(2)], read: true);
      await repo.setRead(other, [_k(2, 1), _k(3), _k(3, 1)], read: true);
      await repo.removeDuplicates();
      final plan = (await repo.watchPlans().first).single;
      expect((plan.id, plan.status), (id, 'completed'));
    });

    test('a reminder follows when another phone removes its copy', () async {
      container.listen(planReminderSyncProvider, (_, _) {});
      final id = await start();
      final other = await copy(id);
      const seven = TimeOfDay(hour: 7, minute: 0);
      await container.read(planRemindersProvider.notifier).set(other, seven);
      Future<void> settle() =>
          Future<void>.delayed(const Duration(milliseconds: 300));
      await settle();
      expect(notifications.scheduled.keys, [planReminderId(other)]);
      await repo.delete(other);
      await settle();
      expect(container.read(planRemindersProvider), {id: seven});
      expect(notifications.scheduled.keys, [planReminderId(id)]);
      // One started again after a delete is not the one that was kept.
      await repo.delete(id);
      await settle();
      clock(3, 2);
      await start();
      await settle();
      expect(container.read(planRemindersProvider), {id: seven});
      expect(notifications.scheduled, isEmpty);
    });

    test('one this version cannot read neither blocks a start nor is removed',
        () async {
      final id = await repo.start(
          title: 'A', schedule: schedule, startDay: 20270301, templateKey: 'k');
      final other = await copy(id);
      await (db.update(db.readingPlans)..where((p) => p.id.equals(id)))
          .write(const ReadingPlansCompanion(schedule: Value('{"v":2}')));
      expect(await repo.removeDuplicates(), isEmpty);
      await repo.delete(other);
      expect(
          await repo.start(
              title: 'A', schedule: schedule, startDay: 20270301,
              templateKey: 'k'),
          isNot(anyOf(id, other)));
    });
  });

  testWidgets('today moves on at midnight by itself', (tester) async {
    TestClock.setFixed(DateTime(2027, 3, 31, 23, 59).millisecondsSinceEpoch);
    final c = ProviderContainer();
    final seen = <int>[];
    c.listen(todayProvider, (_, day) => seen.add(day), fireImmediately: true);
    TestClock.advance(60000);
    await tester.pump(const Duration(minutes: 1));
    expect(seen, [20270331, 20270401]);
    c.dispose();
  });

  test('marking the habit twice keeps it done', () async {
    final habits = container.read(habitLogRepositoryProvider);
    await habits.markToday(HabitType.bible);
    await habits.markToday(HabitType.bible);
    expect(await habits.watchTodayCompletedKeys().first, {'bible'});
    expect(await ops(), 1);
  });

  test('reminders follow the plan', () async {
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 250));
    container.listen(planReminderSyncProvider, (_, _) {});
    final id = await start();
    final other = await start(title: 'Other');
    final reminders = container.read(planRemindersProvider.notifier);
    await reminders.set(id, const TimeOfDay(hour: 7, minute: 5));
    await reminders.set(other, const TimeOfDay(hour: 8, minute: 0));
    await settle();
    final key = planReminderId(id);
    expect(notifications.scheduled[key], 'John 7:5 plan');

    await repo.pause(id);
    await settle();
    expect(notifications.scheduled.keys, [planReminderId(other)]);
    await repo.pause(other);
    // Long enough for the cancel to start, not to finish.
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await repo.resume(await state(other));
    await repo.resume(await state(id));
    await settle();
    expect(notifications.scheduled, hasLength(2),
        reason: 'a late cancel must not undo the reminder set after it');

    await reminders.set(id, null);
    await settle();
    expect(notifications.scheduled.keys, [planReminderId(other)]);
    await container.read(authServiceProvider).clearToken();
    container.read(currentUserIdProvider.notifier).state = 'default-user-id';
    await settle();
    expect(notifications.scheduled, isEmpty, reason: 'signed out');
  });

  Future<void> pause([int ms = 250]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  test('a session the server ends stops the reminders; signing in again '
      'brings them back',
      () async {
    container.listen(planReminderSyncProvider, (_, _) {});
    final id = await start();
    await container
        .read(planRemindersProvider.notifier)
        .set(id, const TimeOfDay(hour: 7, minute: 0));
    await pause();
    expect(notifications.scheduled, hasLength(1));
    final auth = container.read(authServiceProvider);
    final token = auth.currentToken!;
    await auth.clearToken(); // the user id stays as it was
    await pause();
    expect(notifications.scheduled, isEmpty);
    await auth.saveToken(token);
    await pause();
    expect(notifications.scheduled, hasLength(1));
  });

  test('a cancel lost when the app closes is made at the next start', () async {
    final first = container.listen(planReminderSyncProvider, (_, _) {});
    final id = await start();
    final reminders = container.read(planRemindersProvider.notifier);
    await reminders.set(id, const TimeOfDay(hour: 7, minute: 0));
    await pause();
    notifications.cancelFails = true;
    await reminders.set(id, null);
    await pause();
    expect(notifications.scheduled, hasLength(1));
    first.close();

    notifications.cancelFails = false;
    final next = ProviderContainer(overrides: [
      syncDatabaseProvider.overrideWithValue(db),
      currentUserIdProvider.overrideWith((ref) => 'user-1'),
      deviceIdProvider.overrideWith((ref) => 'device-1'),
      notificationServiceProvider.overrideWithValue(notifications),
      todayProvider.overrideWithValue(20270301),
      sharedPreferencesProvider
          .overrideWithValue(container.read(sharedPreferencesProvider)),
    ]);
    addTearDown(next.dispose);
    next.listen(planReminderSyncProvider, (_, _) {});
    await pause();
    expect(notifications.scheduled, isEmpty);
  });

  test('a slow cancel does not undo the reminder set after it', () async {
    container.listen(planReminderSyncProvider, (_, _) {});
    final id = await start();
    final reminders = container.read(planRemindersProvider.notifier);
    await reminders.set(id, const TimeOfDay(hour: 7, minute: 0));
    await pause();
    notifications.cancelTakes = const Duration(milliseconds: 100);
    await reminders.set(id, null);
    await pause(30);
    await reminders.set(id, const TimeOfDay(hour: 8, minute: 0));
    await pause(2000);
    expect(notifications.scheduled.values, ['John 8:0 plan']);
  });

  test('one plan that cannot be scheduled does not stop the others', () async {
    notifications.failing = 'Bad';
    container.listen(planReminderSyncProvider, (_, _) {});
    final bad =
        await repo.start(title: 'Bad', schedule: schedule, startDay: 20270301);
    final good = await start();
    final reminders = container.read(planRemindersProvider.notifier);
    await reminders.set(bad, const TimeOfDay(hour: 7, minute: 0));
    await reminders.set(good, const TimeOfDay(hour: 7, minute: 0));
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(notifications.scheduled.keys, [planReminderId(good)]);
  });

  test('reminders are set again in a new time zone, and only then', () async {
    addTearDown(() => NotificationService.timeZone = null);
    NotificationService.timeZone = 'Asia/Kolkata';
    container.listen(planReminderSyncProvider, (_, _) {});
    await container
        .read(planRemindersProvider.notifier)
        .set(await start(), const TimeOfDay(hour: 7, minute: 0));
    Future<int> callsAfterResume() async {
      container.invalidate(reminderTimeZoneProvider);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      return notifications.calls;
    }

    final before = await callsAfterResume();
    expect(before, greaterThan(0));
    expect(await callsAfterResume(), before);
    NotificationService.timeZone = 'Europe/London';
    expect(await callsAfterResume(), greaterThan(before));
  });

  test('a plan starting later is announced each day of its first week, '
      'then daily',
      () async {
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 250));
    container.listen(planReminderSyncProvider, (_, _) {});
    final id = await start(startDay: 20270320);
    await container
        .read(planRemindersProvider.notifier)
        .set(id, const TimeOfDay(hour: 7, minute: 0));
    await settle();
    expect(notifications.scheduled.values, [
      for (var d = 20; d <= 26; d++) 'John 7:0 plan on 202703$d',
    ]);
    clock(3, 20);
    container.invalidate(todayProvider);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(notifications.scheduled.values, ['John 7:0 plan']);
  });

  test('reminders are left alone until the signed-in user is known', () async {
    await container.read(authServiceProvider).saveToken(AuthToken(
        accessToken: 'a',
        expiresAt: DateTime(2100),
        userId: 'user-1'));
    container.read(currentUserIdProvider.notifier).state = 'default-user-id';
    await container
        .read(planRemindersProvider.notifier)
        .set('p', const TimeOfDay(hour: 7, minute: 0));
    notifications.scheduled[planReminderId('p')] = 'from last launch';
    container.listen(planReminderSyncProvider, (_, _) {});
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(notifications.scheduled, hasLength(1));
  });

  test('one plan that cannot be read does not hide the others', () async {
    final id = await start();
    final bad = await start(title: 'Bad');
    await (db.update(db.readingPlans)..where((p) => p.id.equals(bad)))
        .write(const ReadingPlansCompanion(schedule: Value('{"v":2}')));
    container.listen(planStatesProvider, (_, _) {});
    await pause();
    expect(container.read(planStatesProvider).requireValue.map((s) => s.plan.id),
        [id]);
  });

  group('screens', () {
    late GoRouter router;
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 60)));
        await tester.pump(const Duration(milliseconds: 400));
      }
    }

    Future<void> pump(WidgetTester tester, String at) async {
      // The app's own shape: tabs, with the plans and reader inside one.
      router = GoRouter(initialLocation: at, routes: [
        StatefulShellRoute.indexedStack(
          builder: (_, _, shell) => shell,
          branches: [
            StatefulShellBranch(routes: [
              GoRoute(
                  path: '/home',
                  builder: (_, _) => const Scaffold(body: TodaysReadingCard())),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(
                path: '/bible',
                builder: (_, _) => const SizedBox(),
                routes: [
                  GoRoute(
                      path: 'versions',
                      builder: (_, _) => const SizedBox()),
                  GoRoute(
                    path: 'plans',
                    builder: (_, _) => const ReadingPlansScreen(),
                    routes: [
                      GoRoute(
                          path: 'new',
                          builder: (_, s) => StartPlanScreen(
                              templateKey: s.uri.queryParameters['template'])),
                      GoRoute(
                          path: ':id',
                          builder: (_, s) => ReadingPlanScreen(
                              planId: s.pathParameters['id']!),
                          routes: [
                            GoRoute(
                                path: 'complete',
                                builder: (_, s) => PlanCompleteScreen(
                                    planId: s.pathParameters['id']!)),
                          ]),
                    ],
                  ),
                  GoRoute(
                      path: 'chapter',
                      builder: (_, s) {
                        final q = s.uri.queryParameters;
                        return Scaffold(
                          body: _Reader(
                            planReadingFromQuery(q)!,
                            PlanReading(int.parse(q['bookId']!), int.parse(q['chapter']!)),
                          ),
                        );
                      }),
                ],
              ),
            ]),
          ],
        ),
      ]);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: AppTheme.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      ));
      await settle(tester);
    }

    testWidgets('home, read both chapters, day done, habit done',
        (tester) async {
      final id = (await tester.runAsync(start))!;
      // The Habits screen has been open: what it shows is cached.
      final week = habitWeeklyStatsProvider(HabitType.bible);
      container.listen(week, (_, _) {});
      final before = await tester.runAsync(() => container.read(week.future));
      await pump(tester, '/home');
      expect(find.text('John 1–2'), findsOneWidget);
      await tester.tap(find.text('Read'));
      await settle(tester);
      expect(find.text('at 43 1'), findsOneWidget);
      await tester.tap(find.text('Mark as read'));
      await settle(tester);
      await tester.tap(find.text('Next: John 2'));
      await settle(tester);
      expect(find.text('at 43 2'), findsOneWidget);
      await tester.tap(find.text('Mark as read'));
      await settle(tester);
      expect(find.text('Day 1 is done'), findsOneWidget);
      expect(
          await tester.runAsync(() => container
              .read(habitLogRepositoryProvider)
              .watchTodayCompletedKeys()
              .first),
          {'bible'});
      expect(await tester.runAsync(() => container.read(week.future)),
          isNot(before));
      await tester.tap(find.text('Done'));
      await settle(tester);
      expect(router.state.uri.path, '/home');
      expect(find.text('Done for today'), findsOneWidget);
      // From home into the plan, and back.
      await tester.tap(find.text('Done for today'));
      await settle(tester);
      expect(router.state.uri.path, '/bible/plans/$id');
      expect(find.text('Day 1 of 3'), findsOneWidget);
      router.pop();
      await settle(tester);
      expect(router.state.uri.path, '/home');
    });

    testWidgets('back from the plan after reading does not show it twice',
        (tester) async {
      final id = (await tester.runAsync(start))!;
      await pump(tester, '/bible/plans');
      await tester.tap(find.text('John'));
      await settle(tester);
      await tester.tap(find.text('John 1'));
      await settle(tester);
      await tester.tap(find.text('Mark as read'));
      await settle(tester);
      await tester.tap(find.text('Next: John 2'));
      await settle(tester);
      await tester.tap(find.text('Mark as read'));
      await settle(tester);
      await tester.tap(find.text('Done'));
      await settle(tester);
      expect(router.state.uri.path, '/bible/plans/$id');
      router.pop();
      await settle(tester);
      expect(router.state.uri.path, '/bible/plans');
    });

    testWidgets('finishing in the reader: back shows the plan, then the plans',
        (tester) async {
      final id = (await tester.runAsync(() async {
        final id = await start();
        await repo.setRead(id, [_k(1), _k(1, 1), _k(2), _k(2, 1), _k(3)],
            read: true);
        return id;
      }))!;
      await pump(tester, '/bible/plans/$id');
      await tester.scrollUntilVisible(find.text('John 5–6'), 100);
      await tester.tap(find.text('John 5–6'));
      await settle(tester);
      await tester.tap(find.text('Mark as read'));
      await settle(tester);
      expect(find.text('You finished the plan'), findsOneWidget);
      await tester.tap(find.text('Choose another plan'));
      await settle(tester);
      expect(router.state.uri.path, '/bible/plans');
      expect(find.text('You finished the plan'), findsNothing);
      router.pop();
      await settle(tester);
      expect(router.state.uri.path, '/bible');
    });

    testWidgets('going back while a plan is being saved keeps that screen',
        (tester) async {
      await pump(tester, '/bible/plans');
      router.push('/bible/plans/new?template=nt_90');
      await settle(tester);
      await tester.tap(find.text('Start plan'));
      router.pop();
      await settle(tester);
      await settle(tester);
      expect(router.state.uri.path, '/bible/plans');
      expect(await tester.runAsync(() => repo.watchPlans().first), hasLength(1));
      router.pop();
      await settle(tester);
      expect(router.state.uri.path, '/bible');
    });

    testWidgets('going back while the last reading is marked keeps that screen',
        (tester) async {
      final id = (await tester.runAsync(() async {
        final id = await start();
        await repo.setRead(
            id, [_k(1), _k(1, 1), _k(2), _k(2, 1), _k(3)], read: true);
        return id;
      }))!;
      await pump(tester, '/bible/plans/$id');
      await tester.scrollUntilVisible(find.text('John 5–6'), 100);
      await tester.tap(find.text('John 5–6'));
      await settle(tester);
      await tester.tap(find.text('Mark as read'));
      router.pop();
      await settle(tester);
      expect(router.state.uri.path, '/bible/plans/$id');
    });

    Future<String> atLastReading(WidgetTester tester) async =>
        (await tester.runAsync(() async {
          final id = await start();
          await repo.setRead(
              id, [_k(1), _k(1, 1), _k(2), _k(2, 1), _k(3)], read: true);
          return id;
        }))!;

    testWidgets('changing tabs while the last reading is marked stays there',
        (tester) async {
      final id = await atLastReading(tester);
      await pump(tester, '/bible/plans/$id');
      await tester.scrollUntilVisible(find.text('John 5–6'), 100);
      await tester.tap(find.text('John 5–6'));
      await settle(tester);
      await tester.tap(find.text('Mark as read'));
      router.go('/home');
      await settle(tester);
      expect(router.state.uri.path, '/home');
      expect((await tester.runAsync(() => state(id)))!.status,
          PlanStatus.completed);
    });

    testWidgets('changing tabs while the last day is ticked stays there',
        (tester) async {
      final id = await atLastReading(tester);
      await pump(tester, '/bible/plans/$id');
      await tester.scrollUntilVisible(find.text('John 5–6'), 100);
      await tester.tap(find.descendant(
          of: find.widgetWithText(ListTile, 'John 5–6'),
          matching: find.byType(Checkbox)));
      router.go('/home');
      await settle(tester);
      expect(router.state.uri.path, '/home');
    });

    testWidgets('changing tabs while a plan is started stays there',
        (tester) async {
      await pump(tester, '/bible/plans/new?template=nt_90');
      await tester.tap(find.text('Start plan'));
      router.go('/home');
      await settle(tester);
      expect(router.state.uri.path, '/home');
      expect(await tester.runAsync(() => repo.watchPlans().first), hasLength(1));
    });

    testWidgets('a double tap on Mark as read does not leave the page',
        (tester) async {
      final id = (await tester.runAsync(start))!;
      await tester.runAsync(() => repo.setRead(id, [_k(1)], read: true));
      await pump(tester, '/home');
      await tester.tap(find.text('Read'));
      await settle(tester);
      final button = tester.getCenter(find.byType(FilledButton).last);
      await tester.tapAt(button);
      for (var i = 0; i < 20 && find.text('Done').evaluate().isEmpty; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 5));
      }
      expect(find.text('Done'), findsOneWidget);
      await tester.tapAt(button);
      await settle(tester);
      expect(router.state.uri.path, '/bible/chapter');
      await tester.tap(find.text('Done'));
      await settle(tester);
      expect(router.state.uri.path, '/home');
    });

    testWidgets('with no Bible installed, Read leads to getting one',
        (tester) async {
      await tester.runAsync(start);
      container.read(_installed.notifier).state = [];
      await pump(tester, '/home');
      await tester.tap(find.text('Read'));
      await settle(tester);
      expect(router.state.uri.path, '/bible');
    });

    testWidgets('plans that cannot be loaded are not called deleted',
        (tester) async {
      final failing = ProviderContainer(parent: container, overrides: [
        planStatesProvider
            .overrideWithValue(AsyncError(StateError('x'), StackTrace.empty)),
        planStateProvider.overrideWith((ref, id) => null),
      ]);
      addTearDown(failing.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: failing,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ReadingPlanScreen(planId: 'p'),
        ),
      ));
      await tester.pump();
      expect(find.text('This plan was deleted'), findsNothing);
      expect(find.textContaining('load'), findsOneWidget);
    });

    testWidgets('pause, resume and a failed change', (tester) async {
      final id = (await tester.runAsync(start))!;
      await pump(tester, '/bible/plans/$id');
      await tester.tap(find.byTooltip('More options'));
      await settle(tester);
      await tester.tap(find.text('Pause plan'));
      await settle(tester);
      expect((await tester.runAsync(() => state(id)))!.status,
          PlanStatus.paused);
      await tester.tap(find.text('Resume plan'));
      await settle(tester);
      expect((await tester.runAsync(() => state(id)))!.status,
          PlanStatus.active);

      await tester.runAsync(() => db.customStatement(
          'CREATE TRIGGER no BEFORE UPDATE ON reading_plans '
          "BEGIN SELECT RAISE(ABORT, 'no'); END"));
      await tester.tap(find.byTooltip('More options'));
      await settle(tester);
      await tester.tap(find.text('Delete'));
      await settle(tester);
      await tester.tap(find.text('Delete').last);
      await settle(tester);
      expect(find.text(lookupAppLocalizations(const Locale('en'))
          .couldNotUpdatePlan), findsOneWidget);
      expect(router.state.uri.path, '/bible/plans/$id',
          reason: 'it is still there, so its page stays');
    });

    testWidgets('a reminder needs permission', (tester) async {
      final id = (await tester.runAsync(start))!;
      await pump(tester, '/bible/plans/$id');
      Future<void> remind() async {
        await tester.tap(find.byTooltip('More options'));
        await settle(tester);
        await tester.tap(find.text('Remind me every day'));
        await settle(tester);
        await tester.tap(find.text('OK'));
        await settle(tester);
      }

      notifications.allowed = false;
      await remind();
      expect(container.read(planRemindersProvider), isEmpty);
      expect(find.byType(SnackBar), findsOneWidget);
      notifications.allowed = true;
      await remind();
      expect(container.read(planRemindersProvider),
          {id: const TimeOfDay(hour: 7, minute: 0)});
    });

    testWidgets('a double tap on Read opens the reader once', (tester) async {
      await tester.runAsync(start);
      await pump(tester, '/home');
      await tester.tap(find.text('Read'));
      await tester.tap(find.text('Read'));
      await settle(tester);
      expect(router.state.uri.path, '/bible/chapter');
      router.pop();
      await settle(tester);
      expect(router.state.uri.path, '/home');
      await tester.tap(find.text('Read'));
      await settle(tester);
      expect(router.state.uri.path, '/bible/chapter', reason: 'and again later');
    });

    testWidgets('leaving while the last day is ticked keeps the other screen',
        (tester) async {
      final id = (await tester.runAsync(() async {
        final id = await start();
        await repo.setRead(id, [_k(1), _k(1, 1), _k(2), _k(2, 1)], read: true);
        return id;
      }))!;
      await pump(tester, '/bible/plans');
      router.push('/bible/plans/$id');
      await settle(tester);
      await tester.scrollUntilVisible(find.text('John 5–6'), 100);
      await tester.tap(find.descendant(
          of: find.widgetWithText(ListTile, 'John 5–6'),
          matching: find.byType(Checkbox)));
      router.pop();
      await settle(tester);
      expect(router.state.uri.path, '/bible/plans');
      expect((await tester.runAsync(() => state(id)))!.status,
          PlanStatus.completed);
    });

    testWidgets('leaving while a plan is started again keeps the other screen',
        (tester) async {
      final id = (await tester.runAsync(() async {
        final id = await start();
        await repo.setRead(id, [
          for (var d = 1; d <= 3; d++) ...[_k(d), _k(d, 1)],
        ], read: true);
        return id;
      }))!;
      await pump(tester, '/bible/plans');
      router.push('/bible/plans/$id/complete');
      await settle(tester);
      await tester.tap(find.text('Read it again'));
      router.pop();
      await settle(tester);
      expect(router.state.uri.path, isNot(startsWith('/bible/plans/')));
      expect(await tester.runAsync(() => repo.watchPlans().first), hasLength(2));
    });

    testWidgets('missed days: catch up, or move the schedule', (tester) async {
      final id = (await tester.runAsync(start))!;
      clock(3, 3);
      await pump(tester, '/bible/plans/$id');
      expect(find.text('4 missed readings'), findsOneWidget);
      await tester.tap(find.text('Move schedule'));
      await settle(tester);
      expect(find.text('4 missed readings'), findsNothing);
      expect(find.text('Day 1 of 3'), findsOneWidget);
    });

    testWidgets('ticking the last day finishes; read it again starts afresh',
        (tester) async {
      final id = (await tester.runAsync(() async {
        final id = await start();
        await repo.setRead(id, [_k(1), _k(1, 1), _k(2), _k(2, 1)], read: true);
        return id;
      }))!;
      await pump(tester, '/bible/plans/$id');
      await tester.scrollUntilVisible(find.text('John 5–6'), 100);
      await tester.tap(find.descendant(
          of: find.widgetWithText(ListTile, 'John 5–6'),
          matching: find.byType(Checkbox)));
      await settle(tester);
      expect(find.text('You finished the plan'), findsOneWidget);
      expect(find.text('6 chapters read in John.'), findsOneWidget);
      final reminders = container.read(planRemindersProvider.notifier);
      const seven = TimeOfDay(hour: 7, minute: 0);
      await tester.runAsync(() => reminders.set(id, seven));
      await tester.tap(find.text('Read it again'));
      await tester.tap(find.text('Read it again')); // a double tap: one plan
      await settle(tester);
      expect(container.read(planRemindersProvider),
          {router.state.pathParameters['id']: seven});
      expect(router.state.uri.path, isNot(contains(id)));
      expect(find.text('Day 1 of 3'), findsOneWidget);
      expect(await tester.runAsync(() => repo.watchPlans().first), hasLength(2));
    });

    testWidgets('a plan in progress says so and opens; duplicates can go',
        (tester) async {
      Future<int> count() async =>
          (await tester.runAsync(() => repo.watchPlans().first))!.length;
      await pump(tester, '/bible/plans');
      await tester.scrollUntilVisible(find.text('Psalms in 60 days'), 100);
      await tester.tap(find.text('Psalms in 60 days'));
      await settle(tester);
      await tester.tap(find.text('Start plan'));
      await settle(tester);
      final id = router.state.pathParameters['id']!;
      router.go('/bible/plans');
      await settle(tester);
      expect(find.text('Remove duplicate plans'), findsNothing);
      final started = find.text('In progress · Day 1 of 60');
      await tester.scrollUntilVisible(started, 100);
      await tester.tap(started);
      await settle(tester);
      expect(router.state.pathParameters['id'], id);

      router.go('/bible/plans');
      await settle(tester);
      // One write at a time: the screen's reads wait for the test's clock.
      final plan = (await tester
          .runAsync(() => db.select(db.readingPlans).getSingle()))!;
      unawaited(repo.setRead(id, [_k(1)], read: true));
      await settle(tester);
      unawaited(db.into(db.readingPlans).insert(plan.copyWith(id: 'copy')));
      await settle(tester);
      await tester.scrollUntilVisible(find.text('Remove duplicate plans'), -100);
      expect(find.text('1 extra copy of a plan you are following'),
          findsOneWidget);
      await tester.tap(find.text('Remove duplicate plans'));
      await settle(tester);
      expect(await count(), 2);
      await tester.tap(find.text('Remove'));
      await settle(tester);
      expect((await tester.runAsync(() => repo.watchPlans().first))!.single.id, id);
      expect(find.text('Remove duplicate plans'), findsNothing);
    });

    testWidgets('which duplicates go is decided once the user has agreed',
        (tester) async {
      final id = (await tester.runAsync(start))!;
      final plan = (await tester
          .runAsync(() => db.select(db.readingPlans).getSingle()))!;
      await tester.runAsync(
          () => db.into(db.readingPlans).insert(plan.copyWith(
              id: 'copy', createdAt: plan.createdAt + 1)));
      const seven = TimeOfDay(hour: 7, minute: 0);
      await tester.runAsync(() =>
          container.read(planRemindersProvider.notifier).set('copy', seven));
      await pump(tester, '/bible/plans');
      // A sync brings a reading in the spare one while the user is asked.
      await tester.tap(find.text('Remove duplicate plans'));
      await settle(tester);
      unawaited(repo.setRead('copy', [_k(1)], read: true));
      await settle(tester);
      await tester.tap(find.text('Remove'));
      await settle(tester);
      expect((await tester.runAsync(() => repo.watchPlans().first))!.single.id,
          id);
      expect((await tester.runAsync(() => repo.watchRead().first))![id],
          {_k(1)});
      // The reminder was on the one that went.
      expect(container.read(planRemindersProvider), {id: seven});
    });

    testWidgets('a kept plan deleted elsewhere meanwhile leaves the other',
        (tester) async {
      final id = (await tester.runAsync(start))!;
      final plan = (await tester
          .runAsync(() => db.select(db.readingPlans).getSingle()))!;
      await tester.runAsync(
          () => db.into(db.readingPlans).insert(plan.copyWith(id: 'copy')));
      await tester.runAsync(() => repo.setRead(id, [_k(1)], read: true));
      await pump(tester, '/bible/plans');
      await tester.tap(find.text('Remove duplicate plans'));
      await settle(tester);
      unawaited(repo.delete(id));
      await settle(tester);
      await tester.tap(find.text('Remove'));
      await settle(tester);
      expect((await tester.runAsync(() => repo.watchPlans().first))!.single.id,
          'copy');
    });

    testWidgets('one that has not started is not called in progress',
        (tester) async {
      await tester.runAsync(() => repo.start(
          title: 'P', schedule: schedule, startDay: 20270310,
          templateKey: 'psalms_60'));
      await pump(tester, '/bible/plans');
      final starts = find.textContaining('Starts', skipOffstage: false);
      await tester.scrollUntilVisible(
          find.widgetWithText(ListTile, 'Psalms in 60 days'), 100);
      expect(starts, findsNWidgets(2));
      expect(find.textContaining('In progress', skipOffstage: false),
          findsNothing);
    });

    testWidgets('make your own: books, days, then it is there', (tester) async {
      await pump(tester, '/bible/plans');
      await tester.scrollUntilVisible(find.text('Make your own plan'), 100);
      await tester.tap(find.text('Make your own plan'));
      await settle(tester);
      FilledButton startButton() => tester
          .widget(find.widgetWithText(FilledButton, 'Start plan'));
      expect(startButton().onPressed, isNull);
      await tester.tap(find.text('Ruth'));
      await tester.enterText(find.byType(TextField).last, '');
      await tester.pump();
      await tester.scrollUntilVisible(find.text('ENTER HOW MANY DAYS'), 300,
          scrollable: find.byType(Scrollable).first);
      final days = find.widgetWithText(TextField, 'Number of days');
      await tester.scrollUntilVisible(days, -300,
          scrollable: find.byType(Scrollable).first);
      await tester.enterText(days, '2');
      await tester.pump();
      await tester.tap(find.text('Start plan'));
      await settle(tester);
      expect(find.text('Ruth'), findsOneWidget);
      expect(find.text('Day 1 of 2'), findsOneWidget);
    });

    testWidgets('delete asks first, then leaves', (tester) async {
      final id = (await tester.runAsync(start))!;
      await pump(tester, '/bible/plans');
      await tester.tap(find.text('John'));
      await settle(tester);
      await tester.tap(find.byTooltip('More options'));
      await settle(tester);
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(find.text('Delete this plan?'), findsOneWidget);
      await tester.tap(find.text('Delete').last);
      await settle(tester);
      expect(router.state.uri.path, '/bible/plans');
      expect(find.text('John'), findsNothing);
      expect(container.read(planStateProvider(id)), isNull);
    });
  });
}

/// Stands in for the chapter screen, which moves on without a new route.
class _Reader extends StatefulWidget {
  final PlanReadingRef reading;
  final PlanReading at;
  const _Reader(this.reading, this.at);
  @override
  State<_Reader> createState() => _ReaderState();
}

class _ReaderState extends State<_Reader> {
  late var reading = widget.reading;
  late var at = widget.at;
  @override
  Widget build(BuildContext context) => Column(children: [
        Text('at ${at.bookId} ${at.chapter}'),
        PlanReadingFooter(
          reading: reading,
          bookId: at.bookId,
          chapter: at.chapter,
          onNext: (next, to) => setState(() {
            reading = next;
            at = to;
          }),
        ),
      ]);
}
