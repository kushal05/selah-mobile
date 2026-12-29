import 'package:drift/drift.dart';

/// The highlight colours the user chose, in the order the reader offers them.
///
/// One row per user, with an id derived from the user id (see
/// `highlightPaletteId`), so two devices edit the same row. No row means the
/// user never changed the list and the presets apply.
class HighlightPalettes extends Table {
  TextColumn get id => text()();
  TextColumn get userId => text()();

  /// JSON list, see `HighlightPalette.encode`.
  TextColumn get colors => text()();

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
