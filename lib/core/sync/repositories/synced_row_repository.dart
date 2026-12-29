import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../database/sync_database.dart';
import '../../testing/test_clock.dart';
import '../models/oplog_entry.dart';

/// A synced table whose operation payload is exactly its Drift row as JSON.
///
/// The generated `toJson`/`fromJson` already use the names the server does, so
/// these types need no hand-written entity, apply method or force-push mapping.
/// A new one is a table plus a line in [all].
class SyncedRowTable {
  final OplogEntityType type;
  final TableInfo<Table, DataClass> _table;

  /// A companion, not the row: inserting a row drops its null columns, so an
  /// upsert would keep the old value where null was meant (an unticked reading
  /// would stay ticked).
  final Insertable<DataClass> Function(Map<String, dynamic> json) _decode;

  SyncedRowTable._(this.type, this._table, this._decode);

  static List<SyncedRowTable> all(SyncDatabase db) => [
        SyncedRowTable._(OplogEntityType.highlightPalette, db.highlightPalettes,
            (j) => HighlightPalette.fromJson(j).toCompanion(false)),
        SyncedRowTable._(OplogEntityType.verseList, db.verseLists,
            (j) => VerseList.fromJson(j).toCompanion(false)),
        SyncedRowTable._(OplogEntityType.verseListItem, db.verseListItems,
            (j) => VerseListItem.fromJson(j).toCompanion(false)),
        SyncedRowTable._(OplogEntityType.readingPlan, db.readingPlans,
            (j) => ReadingPlan.fromJson(j).toCompanion(false)),
        SyncedRowTable._(
            OplogEntityType.readingPlanProgress,
            db.readingPlanProgress,
            (j) => ReadingPlanProgressRow.fromJson(j).toCompanion(false)),
      ];

  static SyncedRowTable of(SyncDatabase db, OplogEntityType type) =>
      all(db).firstWhere((t) => t.type == type);

  /// The row as JSON, deleted or not; null when there is none.
  Future<Map<String, dynamic>?> find(SyncDatabase db, String id) async {
    final row = await (db.select(_table)
          ..where((_) => _table.columnsByName['id']!.equals(id)))
        .getSingleOrNull();
    return row?.toJson();
  }

  Future<List<Map<String, dynamic>>> rows(SyncDatabase db) async =>
      [for (final row in await db.select(_table).get()) row.toJson()];

  /// Insert or replace the row [json] describes.
  Future<void> write(SyncDatabase db, Map<String, dynamic> json) =>
      db.into(_table).insertOnConflictUpdate(_decode(json));
}

/// Combines two states of one [SyncedRowTable] row, keeping for each field the
/// value set last (`fieldUpdatedAt`). A delete is final.
///
/// The server combines what it is sent the same way (mergeRows in row_merge.go),
/// so every device ends with the same row whatever order edits arrive in. Both
/// are tested against the same cases: change them together. Only the version
/// differs: the server raises it, here it just never goes back.
Map<String, dynamic> mergeSyncedRows(
    Map<String, dynamic> a, Map<String, dynamic> b) {
  final at = _fieldTimes(a['fieldUpdatedAt']);
  final bt = _fieldTimes(b['fieldUpdatedAt']);
  int later(String key) => max(_int(a[key]), _int(b[key]));
  final created = _int(b['createdAt']);
  return {
    ...a,
    for (final MapEntry(:key, :value) in b.entries)
      if (!_bookkeeping.contains(key))
        if (!a.containsKey(key) ||
            (bt[key] ?? 0) > (at[key] ?? 0) ||
            ((bt[key] ?? 0) == (at[key] ?? 0) &&
                _compareValues(value, a[key]) > 0))
          key: value,
    'version': later('version'),
    'updatedAt': later('updatedAt'),
    'createdAt': created > 0 && created < _int(a['createdAt'])
        ? created
        : a['createdAt'],
    'deleted': _isDeleted(a) || _isDeleted(b) ? 1 : 0,
    'fieldUpdatedAt': jsonEncode({
      for (final key in {...at.keys, ...bt.keys})
        key: max(at[key] ?? 0, bt[key] ?? 0),
    }),
  };
}

const _bookkeeping = {
  'id', 'userId', 'createdAt', 'updatedAt', 'version', 'deleted',
  'fieldUpdatedAt',
};

int _int(Object? v) => v is num ? v.toInt() : 0;

/// 0 or 1 here, a boolean in what the server sends.
bool _isDeleted(Map<String, dynamic> row) =>
    row['deleted'] == true || row['deleted'] == 1;

/// Reads `fieldUpdatedAt`: a JSON object, as text or already decoded.
Map<String, int> _fieldTimes(Object? v) {
  var raw = v;
  if (raw is String) {
    try {
      raw = jsonDecode(raw);
    } on FormatException {
      return const {};
    }
  }
  return raw is Map
      ? {for (final e in raw.entries) '${e.key}': _int(e.value)}
      : const {};
}

/// Settles two values set in the same millisecond. Which one wins does not
/// matter, only that everyone picks the same: null, then numbers, then text.
int _compareValues(Object? a, Object? b) {
  int rank(Object? v) => v == null ? 0 : (v is String ? 2 : 1);
  if (rank(a) != rank(b)) return rank(a) - rank(b);
  if (a is! String || b is! String) return _int(a).compareTo(_int(b));
  // By code point, as the server does: compareTo goes by UTF-16 unit, which
  // orders emoji differently.
  final (x, y) = (a.runes.toList(), b.runes.toList());
  for (var i = 0; i < x.length && i < y.length; i++) {
    if (x[i] != y[i]) return x[i] - y[i];
  }
  return x.length - y.length;
}

/// Base for repositories over [SyncedRowTable] types: each write is one
/// transaction holding the row and its oplog entry.
abstract class SyncedRowRepository {
  static const _uuid = Uuid();

  final SyncDatabase db;
  final String deviceId;
  final String userId;

  SyncedRowRepository(this.db, this.deviceId, this.userId);

  String newId() => _uuid.v4();

  /// Create row [id], or change [fields] on it. Fields left out keep their
  /// value; a field given as null is cleared. Creating needs every column that
  /// is not nullable, including those with a default. Does nothing if the row
  /// was deleted, perhaps by another device while this screen was open.
  Future<void> put(
    OplogEntityType type,
    String id,
    Map<String, dynamic> fields,
  ) =>
      _write(type, id, fields, delete: false);

  /// Soft-delete row [id]. Does nothing if it is missing or already deleted.
  Future<void> remove(OplogEntityType type, String id) =>
      _write(type, id, const {}, delete: true);

  Future<void> _write(
    OplogEntityType type,
    String id,
    Map<String, dynamic> fields, {
    required bool delete,
  }) {
    final table = SyncedRowTable.of(db, type);
    // The read is inside the transaction, so two quick taps cannot both build
    // on the same version.
    return db.transaction(() async {
      final before = await table.find(db, id);
      if (before == null ? delete : before['deleted'] == 1) return;

      final now = TestClock.now();
      final version = ((before?['version'] as int?) ?? 0) + 1;
      final times = _fieldTimes(before?['fieldUpdatedAt']);
      // Always later than the value it replaces, even one set by a phone whose
      // clock is ahead: otherwise this edit would lose to what the user changed.
      int setAt(String field) => max(now, (times[field] ?? 0) + 1);
      final row = <String, dynamic>{
        'createdAt': now,
        ...?before,
        ...fields,
        'id': id,
        'userId': userId,
        'version': version,
        'deleted': delete ? 1 : 0,
        'updatedAt': now,
        'fieldUpdatedAt': jsonEncode({
          ...times,
          for (final f in fields.entries)
            if (before == null || before[f.key] != f.value)
              f.key: setAt(f.key),
          if (delete) 'deleted': now,
        }),
      };
      await table.write(db, row);
      // Read back, so the payload is every column and nothing else.
      final payload = (await table.find(db, id))!;
      final build = delete
          ? OplogEntry.delete
          : before == null
              ? OplogEntry.insert
              : OplogEntry.update;
      final op = build(
        opId: _uuid.v4(),
        entityType: type,
        entityId: id,
        payload: payload,
        deviceId: deviceId,
        entityVersion: version,
      );
      await db.into(db.oplog).insert(OplogCompanion.insert(
            opId: op.opId,
            entityType: type.toDbValue(),
            entityId: id,
            operation: op.operation.toDbValue(),
            payloadJson: op.payloadJson,
            timestamp: op.timestamp,
            deviceId: deviceId,
            entityVersion: version,
          ));
    });
  }
}
