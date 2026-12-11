// v40 adds songs.catalog_song_id. A device upgrading from v39 must keep its
// songs, gain the column, and pull from the start once: the id travels inside
// song payloads, and a build without the column applied those songs and threw
// it away, with its cursor already past them.

import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notify/core/database/sync_database.dart';

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  test('upgrading from v39 adds the column, keeps songs and resets the cursor',
      () async {
    final dir = Directory.systemTemp.createTempSync('catalog_song_id_v39');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/db.sqlite');

    // A v39 database: today's schema with the v40 column taken back out. If the
    // upgrade below did not put it back, reading catalogSongId would throw.
    var db = SyncDatabase.forTesting(NativeDatabase(file));
    await db.customSelect('SELECT 1').get();
    expect(await _hasColumn(db), isTrue, reason: 'a fresh database is v40');
    await db.into(db.songs).insert(SongsCompanion.insert(
          id: 'song-1',
          userId: 'u1',
          title: 'Kept across the upgrade',
          updatedAt: 1,
          createdAt: 1,
        ));
    await (db.update(db.syncState)..where((s) => s.id.equals(1)))
        .write(const SyncStateCompanion(lastRemoteCursor: Value('1234_op')));
    await db.customStatement('ALTER TABLE songs DROP COLUMN catalog_song_id');
    await db.customStatement('PRAGMA user_version = 39');
    await db.close();

    // Reopening runs onUpgrade(39 -> 40).
    db = SyncDatabase.forTesting(NativeDatabase(file));
    addTearDown(db.close);

    final song = await (db.select(db.songs)..where((s) => s.id.equals('song-1')))
        .getSingle();
    expect(song.title, 'Kept across the upgrade');
    expect(song.catalogSongId, isNull, reason: 'existing songs have no catalog id');
    expect(await _hasColumn(db), isTrue);

    final state = await (db.select(db.syncState)..where((s) => s.id.equals(1)))
        .getSingle();
    expect(state.lastRemoteCursor, isNull,
        reason: 'pull from the start once so songs arrive with the column');

    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), db.schemaVersion);
    expect(db.schemaVersion, greaterThanOrEqualTo(40));
  });

  test('a song can be written with and without a catalog id', () async {
    final db = SyncDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    await db.into(db.songs).insert(SongsCompanion.insert(
          id: 'a', userId: 'u', title: 'Typed', updatedAt: 1, createdAt: 1));
    await db.into(db.songs).insert(SongsCompanion.insert(
          id: 'b',
          userId: 'u',
          title: 'From catalog',
          updatedAt: 1,
          createdAt: 1,
          catalogSongId: const Value('cat-1'),
        ));

    final rows = {for (final r in await db.select(db.songs).get()) r.id: r};
    expect(rows['a']!.catalogSongId, isNull);
    expect(rows['b']!.catalogSongId, 'cat-1');
  });
}

Future<bool> _hasColumn(SyncDatabase db) async {
  final cols = await db.customSelect('PRAGMA table_info(songs)').get();
  return cols.any((r) => r.read<String>('name') == 'catalog_song_id');
}
