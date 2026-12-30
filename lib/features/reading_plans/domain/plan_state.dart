import 'dart:convert';
import 'dart:math';

import '../../../core/database/sync_database.dart' show ReadingPlan;
import 'plan_schedule.dart';

/// A calendar date as yyyymmdd.
int dateKey(DateTime d) => d.year * 10000 + d.month * 100 + d.day;

/// UTC midnight, so counting days is never off by one across a clock change.
DateTime dateFromKey(int key) =>
    DateTime.utc(key ~/ 10000, key ~/ 100 % 100, key % 100);

enum PlanStatus { active, paused, completed }

/// One reading of a plan: day number (from 1) and place in that day (from 0).
typedef ReadingKey = ({int day, int index});

/// A reading of a plan, as the reader is told about it.
typedef PlanReadingRef = ({String planId, ReadingKey key});

/// The plan reading a chapter link carries, or null for an ordinary link.
PlanReadingRef? planReadingFromQuery(Map<String, String> query) {
  final day = int.tryParse(query['planDay'] ?? '');
  final index = int.tryParse(query['planReading'] ?? '');
  final id = query['plan'];
  return id == null || day == null || index == null
      ? null
      : (planId: id, key: (day: day, index: index));
}

/// What makes two plans the same one: the ready-made plan, or for one of your
/// own its name and readings.
String planIdentity(String? templateKey, String title, String schedule) =>
    templateKey ?? '$title\n$schedule';

/// Unfinished plans that are the same as another, each with the one being
/// followed: that with the most read, else one not paused, else the oldest.
/// [plans] are newest first. For what to show and open; which copy survives
/// [ReadingPlanRepository.removeDuplicates] must not depend on progress.
Map<PlanState, PlanState> duplicatePlans(Iterable<PlanState> plans) {
  final best = <String, PlanState>{};
  final open = [for (final s in plans) if (s.status != PlanStatus.completed) s];
  for (final s in open) {
    final kept = best[s.identity];
    if (kept == null ||
        s.readCount > kept.readCount ||
        (s.readCount == kept.readCount &&
            (s.status == PlanStatus.active ||
                kept.status == PlanStatus.paused))) {
      best[s.identity] = s;
    }
  }
  return {
    for (final s in open)
      if (best[s.identity] case final kept? when kept != s) s: kept,
  };
}

/// A plan, what has been read, and what that means today.
class PlanState {
  final ReadingPlan plan;
  final PlanSchedule schedule;
  final Set<ReadingKey> read;

  /// The user's own date, as yyyymmdd.
  final int today;

  PlanState({
    required this.plan,
    required this.schedule,
    required this.read,
    required this.today,
  });

  late final identity =
      planIdentity(plan.templateKey, plan.title, plan.schedule);

  bool isRead(int day, int index) => read.contains((day: day, index: index));

  bool isDayDone(int day) {
    for (var i = 0; i < schedule.days[day - 1].length; i++) {
      if (!isRead(day, i)) return false;
    }
    return true;
  }

  /// Which day today is. Below 1 before the plan starts, above the last day
  /// once its dates have passed.
  int get todayNumber =>
      dateFromKey(today).difference(dateFromKey(plan.startDay)).inDays + 1;

  /// The first day with something unread, or null when all is read.
  late final int? firstUnfinishedDay = () {
    for (var d = 1; d <= schedule.length; d++) {
      if (!isDayDone(d)) return d;
    }
    return null;
  }();

  /// Everything read counts as finished even if no device marked it: two that
  /// each read half offline only add up once they have synced.
  PlanStatus get status {
    if (firstUnfinishedDay == null || plan.status == 'completed') {
      return PlanStatus.completed;
    }
    return plan.status == 'paused' ? PlanStatus.paused : PlanStatus.active;
  }

  late final int readCount = () {
    var n = 0;
    for (var d = 1; d <= schedule.length; d++) {
      for (var i = 0; i < schedule.days[d - 1].length; i++) {
        if (isRead(d, i)) n++;
      }
    }
    return n;
  }();

  double get progress =>
      schedule.readingCount == 0 ? 0 : readCount / schedule.readingCount;

  /// Unread readings from days before today, oldest first.
  late final List<ReadingKey> missed = [
    if (status == PlanStatus.active)
      for (var d = 1; d < todayNumber && d <= schedule.length; d++)
        for (var i = 0; i < schedule.days[d - 1].length; i++)
          if (!isRead(d, i)) (day: d, index: i),
  ];

  /// What to read next: the oldest missed, then today, then ahead.
  ReadingKey? get next {
    final day = firstUnfinishedDay;
    return day == null ? null : nextUnread(day);
  }

  /// The first unread reading in [day], or null.
  ReadingKey? nextUnread(int day) {
    for (var i = 0; i < schedule.days[day - 1].length; i++) {
      if (!isRead(day, i)) return (day: day, index: i);
    }
    return null;
  }

  PlanReading reading(ReadingKey key) => schedule.days[key.day - 1][key.index];

  /// Every reading of [day].
  List<ReadingKey> readingsOf(int day) => [
        for (var i = 0; i < schedule.days[day - 1].length; i++)
          (day: day, index: i),
      ];

  DateTime dateOf(int day) =>
      dateFromKey(plan.startDay).add(Duration(days: day - 1));

  /// The start date that puts the first unfinished day on today.
  int get movedStartDay => dateKey(dateFromKey(today)
      .subtract(Duration(days: (firstUnfinishedDay ?? 1) - 1)));

  /// The start date after a pause: later by the days it lasted, so today is the
  /// day it was paused on, or the next one if that had been read.
  int get resumedStartDay {
    final start = dateFromKey(plan.startDay);
    final paused = dateFromKey(dateKey(
        DateTime.fromMillisecondsSinceEpoch(_statusSetAt ?? plan.updatedAt)));
    // Days before the plan starts are not days of it.
    final from = paused.isAfter(start) ? paused : start;
    final day = from.difference(start).inDays + 1;
    final read = day <= schedule.length && isDayDone(day);
    final days = dateFromKey(today).difference(from).inDays - (read ? 1 : 0);
    return dateKey(start.add(Duration(days: max(0, days))));
  }

  int? get _statusSetAt {
    try {
      return switch (jsonDecode(plan.fieldUpdatedAt)) {
        {'status': final int at} => at,
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }
}
