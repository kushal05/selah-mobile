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
  Stream<List<ReadingPlan>> watchPlans() => _plans().watch();

  SimpleSelectStatement<$ReadingPlansTable, ReadingPlan> _plans() =>
      db.select(db.readingPlans)
        ..where((p) => p.userId.equals(userId) & p.deleted.equals(0))
        ..orderBy([
          (p) => OrderingTerm.desc(p.createdAt),
          (p) => OrderingTerm.desc(p.id),
        ]);

  /// What has been read, by plan id.
  Stream<Map<String, Set<ReadingKey>>> watchRead() =>
      _readRows().watch().map(_byPlan);

  static Map<String, Set<ReadingKey>> _byPlan(
      List<ReadingPlanProgressRow> rows) {
    final read = <String, Set<ReadingKey>>{};
    for (final r in rows) {
      read
          .putIfAbsent(r.planId, () => {})
          .add((day: r.dayNumber, index: r.readingIndex));
    }
    return read;
  }

  SimpleSelectStatement<$ReadingPlanProgressTable, ReadingPlanProgressRow>
      _readRows() => db.select(db.readingPlanProgress)
        ..where((p) =>
            p.userId.equals(userId) &
            p.deleted.equals(0) &
            p.completedAt.isNotNull());

  /// Starts a plan. Returns its id, or that of the same plan if it is already
  /// being followed: starting it twice only made two to keep up with.
  Future<String> start({
    required String title,
    required PlanSchedule schedule,
    required int startDay,
    String? templateKey,
  }) =>
      db.transaction(() async {
    final encoded = schedule.encode();
    final identity = planIdentity(templateKey, title, encoded);
    final same = [
      for (final s in await _states())
        if (s.identity == identity && s.status != PlanStatus.completed) s,
    ];
    final spare = duplicatePlans(same);
    final going = same.where((s) => !spare.containsKey(s)).firstOrNull;
    if (going != null) return going.plan.id;

    final id = newId();
    await put(_plan, id, {
      'templateKey': templateKey,
      'title': title,
      'schedule': encoded,
      'startDay': startDay,
      'status': 'active',
      'completedAt': null,
    });
    return id;
  });

  /// Every plan as it is stored now. One this version cannot read is left out,
  /// as it is on screen: it can neither be followed nor stand in for another.
  Future<List<PlanState>> _states() async {
    final read = _byPlan(await _readRows().get());
    final states = <PlanState>[];
    for (final p in await _plans().get()) {
      try {
        states.add(PlanState(
          plan: p,
          schedule: PlanSchedule.decode(p.schedule),
          read: read[p.id] ?? const {},
          today: p.startDay,
        ));
      } on FormatException {
        continue;
      }
    }
    return states;
  }

  /// Makes one plan of each set of copies, and returns the id of each copy
  /// deleted with that of the plan kept.
  ///
  /// The oldest is kept, whatever has been read: a delete is final, so two
  /// devices that have not synced must not each delete the one the other keeps.
  /// It takes over what was read in the others, and the dates being followed.
  Future<Map<String, String>> removeDuplicates() => db.transaction(() async {
        final states = await _states();
        final followed = duplicatePlans(states).values.toSet();
        final removed = <String, String>{};
        for (final best in followed) {
          // Newest first, so the last is the oldest.
          final copies = [
            for (final s in states)
              if (s.identity == best.identity &&
                  s.status != PlanStatus.completed)
                s,
          ];
          final kept = copies.removeLast();
          final active = [best, kept, ...copies]
              .where((s) => s.status == PlanStatus.active)
              .firstOrNull;
          // With all of them paused there are no dates to keep to yet.
          if (active != null && active != kept) {
            await put(_plan, kept.plan.id,
                {'status': 'active', 'startDay': active.plan.startDay});
          }
          final read = {
            for (final s in copies)
              for (final key in s.read)
                if (key.day <= kept.schedule.length &&
                    key.index < kept.schedule.days[key.day - 1].length &&
                    !kept.read.contains(key))
                  key,
          };
          if (read.isNotEmpty) {
            await setRead(kept.plan.id, [...read], read: true);
          }
          for (final s in copies) {
            await delete(s.plan.id);
            removed[s.plan.id] = kept.plan.id;
          }
        }
        return removed;
      });

  /// Of [planIds], those deleted as a copy of a plan still there, here or on
  /// another device, each with that plan's id. Only an older plan counts, as in
  /// [removeDuplicates]: one started again later is not what was kept.
  Future<Map<String, String>> keptInsteadOf(Iterable<String> planIds) async {
    final gone = await (db.select(db.readingPlans)
          ..where((p) =>
              p.userId.equals(userId) &
              p.deleted.equals(1) &
              p.id.isIn(planIds)))
        .get();
    if (gone.isEmpty) return const {};
    final open = [
      for (final s in await _states())
        if (s.status != PlanStatus.completed) s,
    ];
    return {
      for (final p in gone)
        if (open
                .where((s) =>
                    s.identity ==
                        planIdentity(p.templateKey, p.title, p.schedule) &&
                    (s.plan.createdAt < p.createdAt ||
                        (s.plan.createdAt == p.createdAt &&
                            s.plan.id.compareTo(p.id) < 0)))
                .lastOrNull
            case final kept?)
          p.id: kept.plan.id,
    };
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
