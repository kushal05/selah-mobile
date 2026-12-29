import 'package:drift/drift.dart';

/// A named list of verses ("Promises", "Peace"), shown on the lock screen.
class VerseLists extends Table {
  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get name => text()();

  /// Order among the user's lists
  IntColumn get position => integer().withDefault(const Constant(0))();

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

/// One verse or passage in a [VerseLists] list.
///
/// [content] is a copy, so the verse still shows after its Bible version is
/// removed. The location is null for a promise whose reference could not be
/// read as a Bible reference; such an item shows but does not open a chapter.
class VerseListItems extends Table {
  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get listId => text()();
  TextColumn get reference => text()();
  TextColumn get content => text()();
  TextColumn get translation => text().withDefault(const Constant(''))();

  /// The saved promise it was added from, if any
  TextColumn get promiseId => text().nullable()();

  /// Order within the list
  IntColumn get position => integer().withDefault(const Constant(0))();
  IntColumn get bookId => integer().nullable()();
  IntColumn get chapter => integer().nullable()();
  IntColumn get verseStart => integer().nullable()();
  IntColumn get verseEnd => integer().nullable()();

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
