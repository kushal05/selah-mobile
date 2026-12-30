import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/database/sync_database.dart';
import '../../../../core/sync/providers/sync_providers.dart';
import '../../../../core/testing/test_clock.dart';
import '../../../habits/presentation/providers/habit_analytics_providers.dart';
import '../../../home/presentation/providers/habit_providers.dart';
import '../../data/reading_plan_repository.dart';
import '../../domain/plan_schedule.dart';
import '../../domain/plan_state.dart';

final readingPlanRepositoryProvider = Provider<ReadingPlanRepository>((ref) {
  return ReadingPlanRepository(
    ref.watch(syncDatabaseProvider),
    ref.watch(deviceIdProvider),
    ref.watch(currentUserIdProvider),
  );
});

/// The user's own date, as yyyymmdd. Moves on at midnight; the app also
/// refreshes it on resume, as timers stand still while the phone sleeps.
final todayProvider = Provider<int>((ref) {
  final now = DateTime.fromMillisecondsSinceEpoch(TestClock.now());
  final midnight = DateTime(now.year, now.month, now.day + 1);
  final timer = Timer(midnight.difference(now), ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  return dateKey(now);
});

final _plansProvider = StreamProvider<List<ReadingPlan>>(
    (ref) => ref.watch(readingPlanRepositoryProvider).watchPlans());

final _readProvider = StreamProvider<Map<String, Set<ReadingKey>>>(
    (ref) => ref.watch(readingPlanRepositoryProvider).watchRead());

/// Every plan with where it stands today, newest first.
final planStatesProvider = Provider<AsyncValue<List<PlanState>>>((ref) {
  final plans = ref.watch(_plansProvider);
  final read = ref.watch(_readProvider);
  final today = ref.watch(todayProvider);
  if (read.hasError) return AsyncError(read.error!, read.stackTrace!);
  if (!read.hasValue) return const AsyncLoading();
  return plans.whenData((plans) => [
        for (final plan in plans)
          if (_schedule(plan) case final schedule?)
            PlanState(
              plan: plan,
              schedule: schedule,
              read: read.requireValue[plan.id] ?? const {},
              today: today,
            ),
      ]);
});

/// Null for a schedule this version of the app cannot read: one such plan must
/// not hide the others.
PlanSchedule? _schedule(ReadingPlan plan) {
  try {
    return PlanSchedule.decode(plan.schedule);
  } on FormatException catch (e) {
    debugPrint('Reading plan ${plan.id} skipped: $e');
    return null;
  }
}

/// One plan; null while loading or if it is gone.
final planStateProvider = Provider.family<PlanState?, String>((ref, id) => ref
    .watch(planStatesProvider)
    .valueOrNull
    ?.where((s) => s.plan.id == id)
    .firstOrNull);

/// The plans being followed that have started.
final activePlansProvider = Provider<List<PlanState>>((ref) => [
      for (final s in ref.watch(planStatesProvider).valueOrNull ?? const [])
        if (s.status == PlanStatus.active && s.todayNumber >= 1) s,
    ]);

/// Marks readings, and checks the Bible habit off when that finishes a day.
Future<TickResult> markReadings(
  WidgetRef ref,
  String planId,
  List<ReadingKey> keys, {
  required bool read,
}) async {
  // Read before waiting: the widget may be gone afterwards.
  final habits = ref.read(habitLogRepositoryProvider);
  final container = ProviderScope.containerOf(ref.context, listen: false);
  final result = await ref
      .read(readingPlanRepositoryProvider)
      .setRead(planId, keys, read: read);
  if (read && result.dayDone) {
    await habits.markToday(HabitType.bible);
    container
      ..invalidate(habitStreakProvider(HabitType.bible))
      ..invalidate(habitBestStreakProvider(HabitType.bible))
      ..invalidate(habitHistoryProvider(HabitType.bible))
      ..invalidate(habitWeeklyStatsProvider(HabitType.bible));
  }
  return result;
}

// ── Reminders ────────────────────────────────────────────────────────────

/// Daily reminder times by plan id, kept on this phone.
final planRemindersProvider =
    NotifierProvider<PlanRemindersNotifier, Map<String, TimeOfDay>>(
        PlanRemindersNotifier.new);

class PlanRemindersNotifier extends Notifier<Map<String, TimeOfDay>> {
  static const _prefix = 'plan_reminder_';

  @override
  Map<String, TimeOfDay> build() {
    final prefs = ref.read(sharedPreferencesProvider);
    return {
      for (final key in prefs.getKeys())
        if (key.startsWith(_prefix))
          if (prefs.getInt(key) case final minutes?)
            key.substring(_prefix.length):
                TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
    };
  }

  /// Sets the time for [planId], or turns its reminder off with null.
  Future<void> set(String planId, TimeOfDay? time) async {
    final prefs = ref.read(sharedPreferencesProvider);
    if (time == null) {
      await prefs.remove('$_prefix$planId');
    } else {
      await prefs.setInt('$_prefix$planId', time.hour * 60 + time.minute);
    }
    state = {
      for (final e in state.entries)
        if (e.key != planId) e.key: e.value,
      planId: ?time,
    };
  }

  /// Hands the time of [from], a plan that is over or gone, to [to], unless that
  /// has its own.
  Future<void> move(String from, String to) async {
    final time = state[from];
    if (time == null) return;
    if (!state.containsKey(to)) await set(to, time);
    await set(from, null);
  }
}

@visibleForTesting
int planReminderId(String planId, [int day = 0]) =>
    'plan:$planId${day == 0 ? '' : '+$day'}'.hashCode & 0x7FFFFFFF;

/// How many days a plan that has not started is announced for.
const _announcedDays = 7;

/// Plans that may have a reminder set on this phone.
const _maybeSetKey = 'plans_with_reminders_set';

/// Schedules a reminder for each active plan that has a time, and cancels the
/// rest: paused, finished, deleted (here or on another phone) or signed out,
/// whether by the user or by the server.
/// Times stay stored, so resuming or signing back in brings the reminder back.
///
/// A daily one cannot be told to start later, so a plan that has not started
/// gets one for each day of its first week. Opening the app during the plan
/// makes it daily like the rest.
final planReminderSyncProvider = Provider<void>((ref) {
  if (ref.watch(userIdPendingProvider)) return;
  final signedIn = ref.watch(hasSessionProvider);
  final times = ref.watch(planRemindersProvider);
  // As one string, so that ticking a reading does not reschedule anything.
  final active = ref.watch(planStatesProvider.select((plans) => plans
      .whenData((plans) => [
            for (final s in plans)
              if (s.status == PlanStatus.active)
                '${s.plan.id} ${s.todayNumber < 1 ? s.plan.startDay : 0} '
                    '${s.plan.title}',
          ].join('\n'))
      .valueOrNull));
  if (active == null) return;
  final plans = {
    for (final line in signedIn ? active.split('\n') : const <String>[])
      if (line.split(' ') case [final id, final starts, ...final title])
        id: (starts: int.parse(starts), title: title.join(' ')),
  };
  // Scheduled times are in the phone's zone: in a new one, set them again.
  ref.watch(reminderTimeZoneProvider);
  final notifications = ref.watch(notificationServiceProvider);
  final queue = ref.watch(_reminderQueueProvider);
  final prefs = ref.watch(sharedPreferencesProvider);
  final repo = ref.watch(readingPlanRepositoryProvider);
  final reminders = ref.read(planRemindersProvider.notifier);

  Future<void> apply(String id) async {
    final time = times[id];
    final plan = plans[id];
    final on = time != null && plan != null;
    final starts = on && plan.starts != 0 ? dateFromKey(plan.starts) : null;
    for (var day = 0; day < _announcedDays; day++) {
      if (!on || (day > 0 && starts == null)) {
        await notifications.cancelNotification(planReminderId(id, day));
        continue;
      }
      await notifications.scheduleDaily(
        id: planReminderId(id, day),
        title: 'Time to read',
        body: plan.title,
        hour: time.hour,
        minute: time.minute,
        prayer: false,
        onceOn: starts == null
            ? null
            : DateTime.utc(starts.year, starts.month, starts.day + day),
      );
    }
  }

  queue.last = queue.last.then((_) async {
    // Another phone removed this one's copy of a plan. Moving the time runs all
    // of this again, for the plan that was kept.
    try {
      final gone = times.keys.where((id) => !plans.containsKey(id));
      for (final e in (await repo.keptInsteadOf(gone)).entries) {
        await reminders.move(e.key, e.value);
      }
    } catch (e) {
      debugPrint('Reminders of removed copies not moved: $e');
    }
    // Written down before anything is scheduled, and crossed off only once it
    // is cancelled: a reminder that nobody remembers rings for ever.
    final maybeSet = {...?prefs.getStringList(_maybeSetKey), ...times.keys};
    await prefs.setStringList(_maybeSetKey, [...maybeSet]);
    for (final id in [...maybeSet]) {
      try {
        await apply(id);
        if (times.containsKey(id) && plans.containsKey(id)) continue;
        maybeSet.remove(id);
        await prefs.setStringList(_maybeSetKey, [...maybeSet]);
      } catch (e) {
        // The other plans still get theirs, and this one another try.
        debugPrint('Reminder for plan $id failed: $e');
      }
    }
  });
});

/// Reminder changes run one after another: a cancel still on its way must not
/// land after the next change has set that reminder again.
class _ReminderQueue {
  Future<void> last = Future.value();
}

final _reminderQueueProvider = Provider((ref) => _ReminderQueue());
