import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/sync_database.dart';
import '../../../core/sync/models/oplog_entry.dart';
import '../../../core/sync/repositories/synced_row_repository.dart';
import '../../../core/testing/test_clock.dart';
import '../domain/plan_schedule.dart';
import '../domain/plan_state.dart';

/// The id of one reading's progress row. Derived, so two offline devices ticking
/// the same reading write one row. Changing it orphans everyone's progress.
String readingProgressId(String planId, ReadingKey key) => const Uuid().v5(
    'b3f2a9c4-1d5e-4f6a-8b7c-2e9d0a1c4f58', '$planId:${key.day}:${key.index}');

/// What ticking a reading finished. The plan is done only for the call that
/// finished it, so a double tap does not celebrate twice.
typedef TickResult = ({bool dayDone, bool planDone});

/// Reading plans and their progress.
class ReadingPlanRepository extends SyncedRowRepository {
  ReadingPlanRepository(super.db, super.deviceId, super.userId);

  static const _plan = OplogEntityType.readingPlan;
  static const _progress = OplogEntityType.readingPlanProgress;

  /// Newest first.
  Stream<List<ReadingPlan>> watchPlans() => (db.select(db.readingPlans)
        ..where((p) => p.userId.equals(userId) & p.deleted.equals(0))
        ..orderBy([(p) => OrderingTerm.desc(p.createdAt)]))
      .watch();

  /// What has been read, by plan id.
  Stream<Map<String, Set<ReadingKey>>> watchRead() =>
      _readRows().watch().map((rows) {
        final read = <String, Set<ReadingKey>>{};
        for (final r in rows) {
          read
              .putIfAbsent(r.planId, () => {})
              .add((day: r.dayNumber, index: r.readingIndex));
        }
        return read;
      });

  SimpleSelectStatement<$ReadingPlanProgressTable, ReadingPlanProgressRow>
      _readRows() => db.select(db.readingPlanProgress)
        ..where((p) =>
            p.userId.equals(userId) &
            p.deleted.equals(0) &
            p.completedAt.isNotNull());

  /// Starts a plan. Returns its id.
  Future<String> start({
    required String title,
    required PlanSchedule schedule,
    required int startDay,
    String? templateKey,
  }) async {
    final id = newId();
    await put(_plan, id, {
      'templateKey': templateKey,
      'title': title,
      'schedule': schedule.encode(),
      'startDay': startDay,
      'status': 'active',
      'completedAt': null,
    });
    return id;
  }

  /// Marks [keys] of [planId] read or unread, and the plan finished (or not any
  /// more) to match. [dayDone] in the result is about the first key's day.
  Future<TickResult> setRead(
    String planId,
    List<ReadingKey> keys, {
    required bool read,
  }) =>
      db.transaction(() async {
        final plan = await (db.select(db.readingPlans)
              ..where((p) => p.id.equals(planId)))
            .getSingle();
        final done = {
          for (final r in await (_readRows()
                ..where((p) => p.planId.equals(planId)))
              .get())
            (day: r.dayNumber, index: r.readingIndex),
        };
        for (final key in keys) {
          // Already so: writing again would only make a sync conflict.
          if (done.contains(key) == read) continue;
          await put(_progress, readingProgressId(planId, key), {
            'planId': planId,
            'dayNumber': key.day,
            'readingIndex': key.index,
            'completedAt': read ? TestClock.now() : null,
          });
          read ? done.add(key) : done.remove(key);
        }
        final state = PlanState(
          plan: plan.copyWith(status: 'active'),
          schedule: PlanSchedule.decode(plan.schedule),
          read: done,
          today: plan.startDay,
        );
        final planDone = state.firstUnfinishedDay == null;
        final wasDone = plan.status == 'completed';
        if (planDone != wasDone) {
          await put(_plan, planId, {
            'status': planDone ? 'completed' : 'active',
            'completedAt': planDone ? TestClock.now() : null,
          });
        }
        return (dayDone: state.isDayDone(keys.first.day), planDone: planDone && !wasDone);
      });

  Future<void> moveTo(String planId, int startDay) =>
      put(_plan, planId, {'startDay': startDay});

  Future<void> pause(String planId) => put(_plan, planId, {'status': 'paused'});

  /// Picks the plan up again. The days spent paused do not count as missed;
  /// those missed before still do.
  Future<void> resume(PlanState state) => put(_plan, state.plan.id, {
        'status': 'active',
        'startDay': state.resumedStartDay,
      });

  /// The progress rows stay: nothing reads them without the plan, and removing
  /// them would be over a thousand operations for a year's plan.
  Future<void> delete(String planId) => remove(_plan, planId);
}
