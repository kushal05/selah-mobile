// The v42 types share one row-as-payload path (SyncedRowTable). These run two
// devices against a fake server that combines rows as the real one does,
// because the interesting cases are two devices writing the same row.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notify/core/database/services/note_block_fts_service.dart';
import 'package:notify/core/database/sync_database.dart';
import 'package:notify/core/sync/config/sync_config.dart';
import 'package:notify/core/sync/engine/sync_engine.dart';
import 'package:notify/core/sync/engine/sync_state_machine.dart';
import 'package:notify/core/sync/models/oplog_entry.dart';
import 'package:notify/core/sync/repositories/synced_row_repository.dart';
import 'package:notify/core/sync/services/force_push_service.dart';
import 'package:notify/core/sync/services/sync_api_client.dart';
import 'package:notify/core/testing/test_clock.dart';

const _progress = OplogEntityType.readingPlanProgress;
const _config = SyncConfig(
  apiBaseUrl: 'http://localhost',
  wsBaseUrl: 'ws://localhost',
  periodicSyncInterval: Duration(days: 1),
);

class _Repo extends SyncedRowRepository {
  _Repo(super.db, super.deviceId, super.userId);

  Future<void> tick(int? at) => put(_progress, 'p1', {
        'planId': 'plan',
        'dayNumber': 3,
        'readingIndex': 0,
        'completedAt': at,
      });
}

class _Device {
  _Device(String id, _Server server)
      : db = SyncDatabase.forTesting(NativeDatabase.memory()) {
    repo = _Repo(db, id, 'u');
    engine = SyncEngine(
      db: db,
      apiClient: _Client(server, id),
      config: _config,
      ftsService: NoteBlockFtsService(db),
    );
  }

  final SyncDatabase db;
  late final _Repo repo;
  late final SyncEngine engine;

  Future<ReadingPlanProgressRow> row() =>
      db.select(db.readingPlanProgress).getSingle();
  Future<List<OplogData>> unsynced() =>
      (db.select(db.oplog)..where((o) => o.synced.equals(0))).get();
}

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  late _Server server;
  late _Device a, b;

  setUp(() async {
    server = _Server();
    a = _Device('a', server);
    b = _Device('b', server);
    await a.engine.initialize();
    await b.engine.initialize();
  });
  tearDown(() async {
    await a.db.close();
    await b.db.close();
  });

  test('a write is one row and one complete operation', () async {
    await a.repo.tick(5);
    await a.repo.tick(null);
    await a.repo.remove(_progress, 'p1');
    await a.repo.remove(_progress, 'p1'); // already gone: no second operation

    final ops = await a.db.select(a.db.oplog).get();
    expect(ops.map((o) => (o.operation, o.entityVersion)),
        [('INSERT', 1), ('UPDATE', 2), ('DELETE', 3)]);
    final cleared = jsonDecode(ops[1].payloadJson) as Map<String, dynamic>;
    expect(cleared.containsKey('completedAt'), isTrue,
        reason: 'an omitted key leaves the old value on the server');
    expect(cleared['completedAt'], isNull);
    expect(cleared['planId'], 'plan', reason: 'fields left out keep their value');
    expect((await a.row()).deleted, 1);
  });

  test('every type reaches the other device unchanged, and so does a delete',
      () async {
    final rows = <OplogEntityType, Map<String, dynamic>>{
      OplogEntityType.highlightPalette: {'colors': '[{"c":"yellow"}]'},
      OplogEntityType.verseList: {'name': 'Peace', 'position': 2},
      OplogEntityType.verseListItem: {
        'listId': 'l', 'reference': 'John 3:16', 'content': 'For God',
        'translation': 'NIV', 'promiseId': null, 'position': 1,
        'bookId': 43, 'chapter': 3, 'verseStart': 16, 'verseEnd': 17,
      },
      OplogEntityType.readingPlan: {
        'templateKey': 'nt', 'title': 'NT', 'schedule': '[[[40,1]]]',
        'startDay': 20260101, 'status': 'active', 'completedAt': null,
      },
      _progress: {
        'planId': 'p', 'dayNumber': 1, 'readingIndex': 0, 'completedAt': 9,
      },
    };
    expect(SyncedRowTable.all(a.db).map((t) => t.type).toSet(),
        rows.keys.toSet());

    for (final e in rows.entries) {
      await a.repo.put(e.key, 'id-${e.key.name}', e.value);
    }
    await a.engine.sync();
    await b.engine.sync();
    for (final e in rows.entries) {
      final id = 'id-${e.key.name}';
      final got = await SyncedRowTable.of(b.db, e.key).find(b.db, id);
      expect(got, await SyncedRowTable.of(a.db, e.key).find(a.db, id));
      expect(got, containsPair(e.value.keys.first, e.value.values.first));
      await b.repo.remove(e.key, id);
    }
    await b.engine.sync();
    await a.engine.sync();
    for (final type in rows.keys) {
      final got =
          await SyncedRowTable.of(a.db, type).find(a.db, 'id-${type.name}');
      expect(got!['deleted'], 1, reason: type.name);
    }
  });

  test('two offline devices ticking one reading end with one ticked row',
      () async {
    await a.repo.tick(100);
    await b.repo.tick(200);
    for (final d in [a, b, a, b]) {
      await d.engine.sync();
    }
    expect((await a.row()).completedAt, isNotNull);
    expect((await b.row()).completedAt, isNotNull);
    expect(await a.unsynced(), isEmpty);
    expect(await b.unsynced(), isEmpty);
  });

  test('an untick made on the other device clears the tick here', () async {
    await a.repo.tick(100);
    await a.engine.sync();
    await b.engine.sync();
    await b.repo.tick(null);
    await b.engine.sync();
    await a.engine.sync();
    expect((await a.row()).completedAt, isNull);
  });

  test('a conflicting first write is merged onto the server row, not lost',
      () async {
    await a.repo.tick(null); // ticked and unticked elsewhere
    await a.engine.sync();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await b.repo.tick(200); // made later, offline
    for (final d in [b, b, a]) {
      await d.engine.sync();
    }
    expect((await b.row()).completedAt, 200);
    expect((await a.row()).completedAt, 200);
    expect(await b.unsynced(), isEmpty);
  });

  test('a server row with a boolean deleted flag applies', () async {
    // Snapshots carry the Postgres row: deleted is a bool, trashedAt absent.
    server.log.add((
      1,
      'server',
      OplogEntry(
        opId: 'snap', entityType: OplogEntityType.verseList, entityId: 'l',
        operation: OplogOperation.insert, timestamp: 1, deviceId: 'server',
        entityVersion: 1,
        payload: const {
          'id': 'l', 'userId': 'u', 'name': 'Peace', 'position': 0,
          'version': 1, 'deleted': false, 'createdAt': 1, 'updatedAt': 1,
        },
      ),
    ));
    await a.engine.sync();
    expect((await a.db.select(a.db.verseLists).getSingle()).name, 'Peace');
  });

  test('force push and logout cover every type', () async {
    await a.repo.tick(1);
    await a.repo.put(OplogEntityType.verseList, 'l', {'name': 'x', 'position': 0});
    await a.db.delete(a.db.oplog).go();
    await ForcePushService(db: a.db, deviceId: 'a').createForcePushOplogs();
    expect((await a.unsynced()).map((o) => o.entityType),
        unorderedEquals(['reading_plan_progress', 'verse_list']));

    await a.db.clearAllUserData();
    for (final t in SyncedRowTable.all(a.db)) {
      expect(await t.rows(a.db), isEmpty, reason: t.type.name);
    }
  });

  Future<VerseList> list(_Device d) => d.db.select(d.db.verseLists).getSingle();
  const verseList = OplogEntityType.verseList;
  Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 5));

  test('edits to different fields of one row on two devices are both kept',
      () async {
    await a.repo.put(verseList, 'l', {'name': 'Peace', 'position': 0});
    await a.engine.sync();
    await b.engine.sync();
    await tick();
    await a.repo.put(verseList, 'l', {'name': 'Hope'}); // the older edit
    await tick();
    await b.repo.put(verseList, 'l', {'position': 4});
    for (final d in [b, a, a, b]) {
      await d.engine.sync();
    }
    for (final d in [a, b]) {
      expect(((await list(d)).name, (await list(d)).position), ('Hope', 4));
      expect(await d.unsynced(), isEmpty);
    }
  });

  /// Both devices, until neither has anything left to say.
  Future<void> syncAll() async {
    for (final d in [a, b, a, b]) {
      await d.engine.sync();
    }
  }

  Future<void> expectSame(String name, int position, {bool deleted = false}) async {
    for (final d in [a, b]) {
      final l = await list(d);
      expect((l.name, l.position, l.deleted == 1), (name, position, deleted));
      expect(await d.unsynced(), isEmpty);
    }
  }

  Future<void> shared() async {
    await a.repo.put(verseList, 'l', {'name': 'Peace', 'position': 0});
    await syncAll();
    await tick();
  }

  test('merging gives the cases the server is tested on', () {
    final cases = jsonDecode(
        File('test/core/sync/repositories/row_merge_cases.json')
            .readAsStringSync()) as List;
    expect(cases, isNotEmpty);
    for (final c in cases.cast<Map<String, dynamic>>()) {
      final (x, y) = (
        c['a'] as Map<String, dynamic>,
        c['b'] as Map<String, dynamic>
      );
      final xy = mergeSyncedRows(x, y);
      for (final got in [
        xy, mergeSyncedRows(y, x), mergeSyncedRows(xy, y), mergeSyncedRows(x, xy),
      ]) {
        final want = {...c['want'] as Map<String, dynamic>};
        expect(jsonDecode(got['fieldUpdatedAt'] as String), want.remove('times'),
            reason: c['name'] as String);
        expect({for (final k in want.keys) k: got[k]}, want,
            reason: c['name'] as String);
      }
    }
  });

  test('the local version never goes back', () {
    int merged(int a, int b) =>
        mergeSyncedRows({'version': a}, {'version': b})['version'] as int;
    expect((merged(4, 1), merged(1, 4)), (4, 4));
  });

  test('two edits of one field: the later wins everywhere', () async {
    await shared();
    await a.repo.put(verseList, 'l', {'name': 'Older'});
    await tick();
    await b.repo.put(verseList, 'l', {'name': 'Newer'});
    await b.engine.sync();
    await syncAll();
    await expectSame('Newer', 0);
  });

  test('several offline edits keep the other phone\'s edit of another field',
      () async {
    await shared();
    await b.repo.put(verseList, 'l', {'position': 7});
    await b.engine.sync();
    for (final name in ['One', 'Two', 'Three']) {
      await tick();
      await a.repo.put(verseList, 'l', {'name': name});
    }
    await syncAll();
    await expectSame('Three', 7);
  });

  test('an earlier edit survives when the last one loses', () async {
    await shared();
    await a.repo.put(verseList, 'l', {'name': 'Mine'});
    await tick();
    await a.repo.put(verseList, 'l', {'position': 3});
    await tick();
    await b.repo.put(verseList, 'l', {'position': 9});
    await b.engine.sync();
    await syncAll();
    await expectSame('Mine', 9);
  });

  test('a delete stands, though the other phone edited later', () async {
    await shared();
    await a.repo.remove(verseList, 'l');
    await tick();
    await b.repo.put(verseList, 'l', {'name': 'Late'});
    await b.engine.sync(); // the edit reaches the server first
    await syncAll();
    expect((await list(a)).deleted, 1);
    expect((await list(b)).deleted, 1);
    expect(await a.unsynced(), isEmpty);
    expect(await b.unsynced(), isEmpty);
  });

  test('an edit made while a pull is running is kept and sent', () async {
    await shared();
    await b.repo.put(verseList, 'l', {'position': 5});
    await b.engine.sync();
    final client = _Client(server, 'a')
      ..duringPull = () => a.repo.put(verseList, 'l', {'name': 'Meanwhile'});
    final engine = SyncEngine(
        db: a.db, apiClient: client, config: _config,
        ftsService: NoteBlockFtsService(a.db));
    await engine.sync();
    expect((await list(a)).name, 'Meanwhile');
    await syncAll();
    await expectSame('Meanwhile', 5);
    expect(await a.db.getQuarantinedOps(), isEmpty);
  });

  test('an edit beats the value it replaces even from a phone with a fast clock',
      () async {
    await shared();
    addTearDown(TestClock.reset);
    TestClock.setFixed(
        DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch);
    await a.repo.put(verseList, 'l', {'name': 'Ahead'});
    TestClock.reset();
    await syncAll();
    await b.repo.put(verseList, 'l', {'name': 'After'});
    await syncAll();
    await expectSame('After', 0);
  });

  test('random edits on two phones always end the same', () async {
    final random = Random(7);
    for (var round = 0; round < 25; round++) {
      final id = 'r$round';
      await a.repo.put(verseList, id, {'name': 'Start', 'position': 0});
      await syncAll();
      for (var step = 0; step < 8; step++) {
        final d = random.nextBool() ? a : b;
        switch (random.nextInt(12)) {
          case < 4:
            await d.repo.put(verseList, id, {'name': 'n$round-$step'});
          case < 8:
            await d.repo.put(verseList, id, {'position': step + 1});
          case < 11:
            await d.engine.sync();
          default:
            await d.repo.remove(verseList, id);
        }
      }
      await syncAll();
      Future<Object?> seen(_Device d) async {
        final row = (await SyncedRowTable.of(d.db, verseList).find(d.db, id))!;
        return (row['name'], row['position'], row['deleted']);
      }

      expect(await seen(a), await seen(b), reason: 'round $round');
      final kept = server.rows[id]!;
      expect(await seen(a), (kept['name'], kept['position'], kept['deleted']));
      expect(await a.unsynced(), isEmpty);
      expect(await b.unsynced(), isEmpty);
    }
  });

  test('renaming a list deleted on another device does not bring it back',
      () async {
    await a.repo.put(verseList, 'l', {'name': 'Peace', 'position': 0});
    await a.engine.sync();
    await b.engine.sync();
    await a.repo.remove(verseList, 'l');
    await a.engine.sync();
    await tick();
    for (final name in ['One', 'Two', 'Three']) {
      await b.repo.put(verseList, 'l', {'name': name}); // past the delete's version
    }
    for (final d in [b, b, a]) {
      await d.engine.sync();
    }
    expect((await list(a)).deleted, 1);
    expect((await list(b)).deleted, 1);
    expect(await b.unsynced(), isEmpty);

    await b.repo.put(verseList, 'l', {'name': 'Late'});
    expect((await list(b)).deleted, 1, reason: 'its screen was still open');
  });

  test('two edits made offline end with the second, on every device', () async {
    const palette = OplogEntityType.highlightPalette;
    Future<String> colors(_Device d) async =>
        (await d.db.select(d.db.highlightPalettes).getSingle()).colors;
    await b.repo.put(palette, 'p', {'colors': 'theirs'});
    await b.engine.sync();
    await tick();
    await a.repo.put(palette, 'p', {'colors': 'first'});
    await tick();
    await a.repo.put(palette, 'p', {'colors': 'second'});
    for (final d in [a, a, b, a]) {
      await d.engine.sync();
    }
    expect(await colors(a), 'second');
    expect(await colors(b), 'second');
    expect(await a.unsynced(), isEmpty);
  });

  test('a page this build cannot read does not stop the pull', () async {
    await a.repo.put(verseList, 'l', {'name': 'Peace', 'position': 0});
    await a.engine.sync();
    final client = _Client(server, 'b')..unreadablePages = 2;
    final engine = SyncEngine(
        db: b.db, apiClient: client, config: _config,
        ftsService: NoteBlockFtsService(b.db));
    await engine.sync();
    expect((await list(b)).name, 'Peace');
  });

  test('types skipped before upgrading are fetched once, the cursor kept',
      () async {
    await a.repo.put(verseList, 'l', {'name': 'Peace', 'position': 0});
    await a.repo.tick(null);
    await a.engine.sync();
    // As upgraded: the cursor is past them.
    await b.db.updateSyncState(const SyncStateCompanion(
        lastRemoteCursor: Value('50'),
        backfillTypes: Value('verse_list,reading_plan_progress')));
    await tick();
    await b.repo.tick(200); // conflicts with a row only the backfill delivers
    await b.engine.sync();
    expect((await list(b)).name, 'Peace');
    final state = await b.db.getSyncState();
    expect(state.backfillTypes, isNull);
    expect(state.lastRemoteCursor, '50');
    await b.engine.sync();
    expect(await b.unsynced(), isEmpty);
    expect((await b.row()).completedAt, 200);
  });

  group('fetching new types over several pages', () {
    late _Client client;
    late SyncEngine engine;
    setUp(() async {
      for (var i = 0; i < 5; i++) {
        await a.repo.put(verseList, 'l$i', {'name': 'n$i', 'position': i});
      }
      await a.engine.sync();
      await b.db.updateSyncState(const SyncStateCompanion(
          lastRemoteCursor: Value('50'), backfillTypes: Value('verse_list')));
      client = _Client(server, 'b')..pageSize = 2;
      engine = SyncEngine(
          db: b.db, apiClient: client, config: _config,
          ftsService: NoteBlockFtsService(b.db));
    });

    test('brings all of them', () async {
      await engine.sync();
      expect(await b.db.select(b.db.verseLists).get(), hasLength(5));
      expect((await b.db.getSyncState()).backfillTypes, isNull);
    });

    test('starts again next time if a page fails, without failing the sync',
        () async {
      client.failBackfill = true;
      expect((await engine.sync()).success, isTrue);
      expect((await b.db.getSyncState()).backfillTypes, 'verse_list');
      client.failBackfill = false;
      await engine.sync();
      expect(await b.db.select(b.db.verseLists).get(), hasLength(5));
    });

    test('is not left over for the next account', () async {
      await b.db.clearAllUserData();
      expect((await b.db.getSyncState()).backfillTypes, isNull);
    });
  });

  group('signing out while a sync is running', () {
    for (final (what, backfill) in [('a pull', false), ('a backfill', true)]) {
      test('$what puts nothing back, and does not hold up the next account',
          () async {
        await a.repo.put(verseList, 'l', {'name': 'Private', 'position': 0});
        await a.engine.sync();
        if (backfill) {
          await b.db.updateSyncState(
              const SyncStateCompanion(backfillTypes: Value('verse_list')));
        }
        final answered = Completer<void>(), wiped = Completer<void>();
        final client = _Client(server, 'b')
          ..duringPull = () {
            answered.complete();
            return wiped.future;
          };
        final engine = SyncEngine(
            db: b.db, apiClient: client, config: _config,
            ftsService: NoteBlockFtsService(b.db));
        final old = engine.sync();
        await answered.future;
        expect(engine.isSyncing, isTrue);
        await b.db.clearAllUserData();
        expect(engine.isSyncing, isFalse);

        // The next account signs in before the old request is answered.
        server.log.clear();
        final next = await engine.sync();
        expect(next.success, isTrue);
        final before = await b.db.getSyncState();
        wiped.complete();
        expect((await old).success, isFalse);
        expect(await b.db.select(b.db.verseLists).get(), isEmpty);
        expect(await b.db.getSyncState(), before);
        expect(engine.state, SyncEngineState.idle);
      });
    }
  });

  test('the purge takes what is left of deleted plans and lists', () async {
    final old = DateTime.now()
        .subtract(const Duration(days: 60))
        .millisecondsSinceEpoch;
    addTearDown(TestClock.reset);
    Future<void> add(String parent, {bool known = true, bool dead = false}) async {
      const plan = OplogEntityType.readingPlan;
      if (known) {
        await a.repo.put(plan, parent, {
          'templateKey': null, 'title': 't', 'schedule': '[]',
          'startDay': 20260101, 'status': 'active', 'completedAt': null});
        await a.repo.put(verseList, parent, {'name': 'n', 'position': 0});
      }
      await a.repo.put(_progress, 'p-$parent', {
        'planId': parent, 'dayNumber': 1, 'readingIndex': 0, 'completedAt': 1});
      await a.repo.put(OplogEntityType.verseListItem, 'i-$parent', {
        'listId': parent, 'reference': 'r', 'content': 'c', 'translation': '',
        'promiseId': null, 'position': 0, 'bookId': null, 'chapter': null,
        'verseStart': null, 'verseEnd': null});
      if (dead) {
        await a.repo.remove(plan, parent);
        await a.repo.remove(verseList, parent);
      }
    }

    TestClock.setFixed(old);
    await add('kept');
    await add('deleted', dead: true);
    await add('unknown', known: false);
    TestClock.reset();
    await add('new', known: false);
    Future<Set<String>> left() async => {
          for (final r in await a.db.select(a.db.readingPlanProgress).get())
            r.id,
          for (final r in await a.db.select(a.db.verseListItems).get()) r.id,
        };

    await a.db.purgeOldData();
    expect(await left(), {
      for (final p in ['kept', 'unknown', 'new']) ...['p-$p', 'i-$p'],
    }, reason: 'nothing pulled yet: the parent may still be on its way');

    await a.db.updateSyncState(const SyncStateCompanion(
        lastPullTimestamp: Value(1), backfillTypes: Value('reading_plan')));
    await a.db.purgeOldData();
    expect(await left(), contains('p-unknown'));

    await a.db.updateSyncState(
        const SyncStateCompanion(backfillTypes: Value(null)));
    await a.db.purgeOldData();
    expect(await left(), {
      for (final p in ['kept', 'new']) ...['p-$p', 'i-$p'],
    });
  });

  test('upgrading from v41 keeps data and unsynced edits, and pulls again',
      () async {
    final dir = Directory.systemTemp.createTempSync('plans_v41');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/db.sqlite');
    var db = SyncDatabase.forTesting(NativeDatabase(file));
    await db.into(db.songs).insert(SongsCompanion.insert(
        id: 's', userId: 'u', title: 'Kept', updatedAt: 1, createdAt: 1));
    await db.into(db.oplog).insert(OplogCompanion.insert(
        opId: 'op', entityType: 'song', entityId: 's', operation: 'INSERT',
        payloadJson: '{}', timestamp: 1, deviceId: 'a', entityVersion: 1));
    await (db.update(db.syncState)..where((s) => s.id.equals(1)))
        .write(const SyncStateCompanion(lastRemoteCursor: Value('99_x')));
    for (final t in const [
      'highlight_palettes', 'verse_lists', 'verse_list_items',
      'reading_plans', 'reading_plan_progress',
    ]) {
      await db.customStatement('DROP TABLE $t');
    }
    await db.customStatement('ALTER TABLE sync_state DROP COLUMN backfill_types');
    await db.customStatement('PRAGMA user_version = 41');
    await db.close();

    db = SyncDatabase.forTesting(NativeDatabase(file));
    addTearDown(db.close);
    expect((await db.select(db.songs).getSingle()).title, 'Kept');
    expect((await db.select(db.oplog).getSingle()).synced, 0);
    // Not a fresh start: that would miss deletes this phone has yet to hear of.
    final state = await db.getSyncState();
    expect(state.lastRemoteCursor, '99_x');
    expect(state.backfillTypes!.split(','),
        unorderedEquals(SyncedRowTable.all(db).map((t) => t.type.toDbValue())));
    for (final t in SyncedRowTable.all(db)) {
      expect(await t.rows(db), isEmpty);
    }
    final indexes = await db
        .customSelect("SELECT name FROM sqlite_master WHERE type = 'index'")
        .get();
    expect(indexes.map((r) => r.read<String>('name')),
        containsAll(['idx_verse_list_items_list', 'idx_reading_plan_progress_plan']));
  });
}

/// What the Go server's pushMergedRow does for these types.
class _Server {
  final rows = <String, Map<String, dynamic>>{};
  final log = <(int, String, OplogEntry)>[];
  var _ts = 1;

  PushOpResult push(OplogEntry op, String device) {
    final existing = rows[op.entityId];
    if (existing == null && op.operation != OplogOperation.insert) {
      return PushOpResult(opId: op.opId, errorCode: 'NOT_FOUND');
    }
    final sent = jsonDecode(jsonEncode(op.payload)) as Map<String, dynamic>;
    if (op.operation == OplogOperation.delete) sent['deleted'] = 1;
    final row = existing == null ? sent : mergeSyncedRows(existing, sent);
    final version = existing == null
        ? op.entityVersion
        : max(existing['version'] + 1 as int, op.entityVersion);
    rows[op.entityId] = {...row, 'version': version};
    log.add((
      _ts++,
      device,
      OplogEntry(
        opId: op.opId,
        entityType: op.entityType,
        entityId: op.entityId,
        operation: existing != null && op.operation == OplogOperation.insert
            ? OplogOperation.update
            : op.operation,
        payload: {...row, 'version': version},
        timestamp: op.timestamp,
        deviceId: device,
        entityVersion: version,
      ),
    ));
    return PushOpResult(opId: op.opId, serverTimestamp: _now());
  }

  int _now() => DateTime.now().millisecondsSinceEpoch;
}

class _Client implements SyncApiClient {
  _Client(this.server, this.device);
  final _Server server;
  final String device;
  var unreadablePages = 0;

  /// Runs once, after the server has answered a pull.
  Future<void> Function()? duringPull;

  /// Operations a page, and pages of a [types] pull that fail after the first.
  var pageSize = 100;
  var failBackfill = false;

  @override
  Future<bool> isConnected() async => true;
  @override
  Future<int> pushOperation(OplogEntry op) async =>
      server.push(op, device).serverTimestamp!;
  @override
  Future<List<PushOpResult>> pushOperations(List<OplogEntry> ops) async =>
      [for (final op in ops) server.push(op, device)];

  @override
  Future<PullResponse> pullOperations(
      {String? cursor, String? types}) async {
    if (unreadablePages > 0) {
      // What a page of unknown types looks like once parsed.
      return PullResponse(
          cursor: '-${unreadablePages--}', operations: const [],
          batchSize: 100, hasMore: true);
    }
    if (failBackfill && types != null && cursor != null) {
      throw const SocketException('lost');
    }
    final after = int.tryParse(cursor ?? '0') ?? 0;
    final all = [
      for (final (ts, from, op) in server.log)
        if (ts > after &&
            from != device &&
            (types?.split(',').contains(op.entityType.toDbValue()) ?? true))
          (ts, op),
    ];
    final fresh = all.take(pageSize).toList();
    final during = duringPull;
    duringPull = null;
    await during?.call();
    return PullResponse(
      cursor: fresh.isEmpty ? (cursor ?? '0') : '${fresh.last.$1}',
      operations: [for (final (_, op) in fresh) op],
      batchSize: pageSize,
      hasMore: all.length > fresh.length,
    );
  }

  @override
  Stream<void> get realTimeUpdates => const Stream.empty();
  @override
  Future<void> connectRealTime() async {}
  @override
  Future<void> disconnectRealTime() async {}
}
