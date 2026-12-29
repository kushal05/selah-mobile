import 'package:drift/drift.dart';

/// A reading plan the user started.
///
/// [schedule] is stored rather than rebuilt, so a later change to how plans are
/// split never reshuffles one in progress.
class ReadingPlans extends Table {
  TextColumn get id => text()();
  TextColumn get userId => text()();

  /// Which built-in plan it came from; null for a custom one
  TextColumn get templateKey => text().nullable()();
  TextColumn get title => text()();

  /// JSON, see `PlanSchedule.encode`
  TextColumn get schedule => text()();

  /// The calendar date of day 1, as yyyymmdd. A date, not a moment: "today"
  /// is the reader's own date wherever they are.
  IntColumn get startDay => integer()();

  /// 'active', 'paused' or 'completed'
  TextColumn get status => text().withDefault(const Constant('active'))();
  IntColumn get completedAt => integer().nullable()();

  /// Version for optimistic concurrency (starts at 1, increments on each update)
  IntColumn get version => integer().withDefault(const Constant(1))();

  /// When each field last changed (JSON, field to Unix ms), so edits to
  /// different fields on two devices are both kept.
  TextColumn get fieldUpdatedAt => text().withDefault(const Constant('{}'))();

  /// Soft delete flag (0 = active, 1 = deleted)
  IntColumn get deleted => integer().withDefault(const Constant(0))();

  /// When this row was created (Unix ms)
  IntColumn get createdAt => integer()();

  /// When this row was last modified (Unix ms)
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One reading of one day of a plan.
///
/// Keyed by day number, not date, so moving the schedule keeps it. The id is
/// derived from the plan, day and reading (see `readingProgressId`), so two
/// offline devices ticking the same reading write one row. Unticking clears
/// [completedAt]; the row stays.
@DataClassName('ReadingPlanProgressRow')
class ReadingPlanProgress extends Table {
  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get planId => text()();
  IntColumn get dayNumber => integer()();
  IntColumn get readingIndex => integer()();
  IntColumn get completedAt => integer().nullable()();

  /// Version for optimistic concurrency (starts at 1, increments on each update)
  IntColumn get version => integer().withDefault(const Constant(1))();

  /// When each field last changed (JSON, field to Unix ms), so edits to
  /// different fields on two devices are both kept.
  TextColumn get fieldUpdatedAt => text().withDefault(const Constant('{}'))();

  /// Soft delete flag (0 = active, 1 = deleted)
  IntColumn get deleted => integer().withDefault(const Constant(0))();

  /// When this row was created (Unix ms)
  IntColumn get createdAt => integer()();

  /// When this row was last modified (Unix ms)
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}
