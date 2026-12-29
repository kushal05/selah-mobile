import 'package:drift/drift.dart';

import '../../../core/database/sync_database.dart';
import '../../../core/sync/models/oplog_entry.dart';
import '../../../core/sync/repositories/synced_row_repository.dart';
import '../../bible/domain/services/reference_parser.dart';

/// A verse to add to a list.
typedef NewVerse = ({
  String reference,
  String content,
  String translation,
  String? promiseId,
});

/// Named lists of verses and what is in them.
class VerseListRepository extends SyncedRowRepository {
  VerseListRepository(super.db, super.deviceId, super.userId);

  static const _list = OplogEntityType.verseList;
  static const _item = OplogEntityType.verseListItem;

  Stream<List<VerseList>> watchLists() => (db.select(db.verseLists)
        ..where((l) => l.userId.equals(userId) & l.deleted.equals(0))
        ..orderBy([(l) => OrderingTerm(expression: l.position), (l) => OrderingTerm(expression: l.id)]))
      .watch();

  Stream<List<VerseListItem>> watchItems(String listId) =>
      _items(listId).watch();

  Future<List<VerseListItem>> getItems(String listId) => _items(listId).get();

  /// How many verses each list has, by list id.
  Stream<Map<String, int>> watchCounts() {
    final items = db.verseListItems;
    final count = items.id.count();
    final query = db.selectOnly(items)
      ..addColumns([items.listId, count])
      ..where(items.userId.equals(userId) & items.deleted.equals(0))
      ..groupBy([items.listId]);
    return query.watch().map((rows) =>
        {for (final r in rows) r.read(items.listId)!: r.read(count)!});
  }

  // Ties (two devices adding offline) are broken by id, so every device shows
  // the same order.
  SimpleSelectStatement<$VerseListItemsTable, VerseListItem> _items(
          String listId) =>
      db.select(db.verseListItems)
        ..where((i) =>
            i.userId.equals(userId) &
            i.listId.equals(listId) &
            i.deleted.equals(0))
        ..orderBy([
          (i) => OrderingTerm(expression: i.position),
          (i) => OrderingTerm(expression: i.id),
        ]);

  /// Creates a list, last in order. Returns its id.
  Future<String> createList(String name) => db.transaction(() async {
        final id = newId();
        await put(_list, id, {
          'name': name,
          'position': await _next('verse_lists', 'user_id', userId),
        });
        return id;
      });

  Future<void> renameList(String id, String name) =>
      put(_list, id, {'name': name});

  Future<void> deleteList(String id) => db.transaction(() async {
        for (final item in await getItems(id)) {
          await remove(_item, item.id);
        }
        await remove(_list, id);
      });

  /// Adds [verses] at the end of a list, leaving out any it already has.
  /// Returns how many were added. Fails if the list is gone, which another
  /// device can do while it is open here.
  Future<int> addVerses(String listId, List<NewVerse> verses) =>
      db.transaction(() async {
        final list = await (db.select(db.verseLists)
              ..where((l) => l.id.equals(listId) & l.deleted.equals(0)))
            .getSingleOrNull();
        if (list == null) throw StateError('Verse list $listId is gone');
        final present = {
          for (final i in await getItems(listId)) (i.reference, i.content),
        };
        var position = await _next('verse_list_items', 'list_id', listId);
        var added = 0;
        for (final v in verses) {
          if (!present.add((v.reference, v.content))) continue;
          final at = parseBibleReference(v.reference);
          await put(_item, newId(), {
            'listId': listId,
            'reference': v.reference,
            'content': v.content,
            'translation': v.translation,
            'promiseId': v.promiseId,
            'position': position++,
            'bookId': at?.bookId,
            'chapter': at?.chapter,
            'verseStart': at?.verseStart,
            'verseEnd': at?.verseEnd,
          });
          added++;
        }
        return added;
      });

  Future<void> removeItem(String id) => remove(_item, id);

  /// Puts the list's verses in the order of [ids]. Writes only what moved.
  Future<void> reorder(String listId, List<String> ids) =>
      db.transaction(() async {
        final now = {for (final i in await getItems(listId)) i.id: i.position};
        for (final (position, id) in ids.indexed) {
          if (now.containsKey(id) && now[id] != position) {
            await put(_item, id, {'position': position});
          }
        }
      });

  Future<int> _next(String table, String column, String value) async {
    final row = await db.customSelect(
      'SELECT COALESCE(MAX(position) + 1, 0) AS n FROM $table '
      'WHERE $column = ? AND deleted = 0',
      variables: [Variable.withString(value)],
    ).getSingle();
    return row.read<int>('n');
  }
}
