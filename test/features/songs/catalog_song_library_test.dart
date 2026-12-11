// Adding a catalog song to the library: it must be indistinguishable from a
// song the user typed (same row, same oplog entry, same songbook link) apart
// from the catalog id it remembers.

import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notify/core/database/sync_database.dart';
import 'package:notify/core/sync/models/catalog_song.dart';
import 'package:notify/core/sync/models/oplog_entry.dart';
import 'package:notify/core/sync/repositories/entity_access_repository.dart';
import 'package:notify/core/sync/repositories/folder_repository.dart';
import 'package:notify/core/sync/repositories/song_folder_repository.dart';
import 'package:notify/core/sync/repositories/song_repository.dart';
import 'package:notify/features/songs/domain/catalog_song_library.dart';

const _user = 'u1';
const _device = 'd1';

const _song = CatalogSong(
  id: 'cat-1',
  source: 'songsofzion',
  url: 'https://songsofzion.org/songs/talavanchaku-nestamaa-Fg',
  title: 'తలవంచకు నేస్తమా',
  titleEn: 'Talavanchaku nestamaa',
  language: 'te',
  book: 'Telugu Christian Songs',
  number: '12',
  bibleVerse: 'Romans 12:2',
  lyrics: 'తలవంచకు నేస్తమా\nనీ తలనెత్తి చూడు',
);

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  late SyncDatabase db;
  late SongRepository songs;
  late SongFolderRepository links;
  late FolderRepository folders;
  late CatalogSongLibrary library;

  setUp(() {
    db = SyncDatabase.forTesting(NativeDatabase.memory());
    songs = SongRepository(db, _device, EntityAccessRepository(db, _device));
    links = SongFolderRepository(db, _device);
    folders = FolderRepository(db, _device);
    library = CatalogSongLibrary(db: db, songs: songs, songFolders: links);
  });
  tearDown(() => db.close());

  Future<String> songbook(String name) async =>
      (await folders.createFolder(name: name, userId: _user, type: 'song')).id;

  test('copies the song into the chosen songbook', () async {
    final hymns = await songbook('Hymns');

    final result = await library.add(userId: _user, song: _song, folderId: hymns);

    expect(result.alreadyInLibrary, isFalse);
    final saved = (await songs.getSongById(result.songId))!;
    expect(saved.title, 'తలవంచకు నేస్తమా');
    expect(saved.lyrics, 'తలవంచకు నేస్తమా\nనీ తలనెత్తి చూడు');
    expect(saved.language, 'Telugu', reason: 'the app stores names, not codes');
    expect(saved.book, 'Telugu Christian Songs');
    expect(saved.catalogSongId, 'cat-1');
    expect(saved.userId, _user);
    expect(saved.folderId, hymns, reason: 'the primary songbook');
    expect((await links.watchSongbooksForSong(result.songId).first)
        .map((b) => b.name), ['Hymns'],
        reason: 'the junction link, which is how the songbook list finds it');
  });

  test('"No songbook" files it at the root', () async {
    final result = await library.add(userId: _user, song: _song);

    final saved = (await songs.getSongById(result.songId))!;
    expect(saved.folderId, isNull);
    expect(await links.watchSongbooksForSong(result.songId).first, isEmpty);
  });

  test('records an insert operation like any new song', () async {
    final result = await library.add(userId: _user, song: _song);

    final ops = await (db.select(db.oplog)
          ..where((o) => o.entityType.equals('song')))
        .get();
    expect(ops, hasLength(1));
    expect(ops.single.operation, OplogOperation.insert.toDbValue());
    final payload = jsonDecode(ops.single.payloadJson) as Map<String, dynamic>;
    expect(payload['id'], result.songId);
    expect(payload['catalogSongId'], 'cat-1',
        reason: 'what lets another device show "In your library"');
  });

  test('notes carry where the song came from', () async {
    final result = await library.add(userId: _user, song: _song);

    expect(
      (await songs.getSongById(result.songId))!.notes,
      'Source: https://songsofzion.org/songs/talavanchaku-nestamaa-Fg\n'
      'Number: 12 in Telugu Christian Songs\n'
      'Scripture: Romans 12:2',
    );
  });

  test('a song with no attribution gets empty notes and no book', () async {
    const bare = CatalogSong(id: 'cat-2', title: 'Bare', language: 'en', lyrics: 'x');
    final result = await library.add(userId: _user, song: bare);

    final saved = (await songs.getSongById(result.songId))!;
    expect(saved.notes, '');
    expect(saved.book, isNull);
    expect(saved.language, 'English');
  });

  test('adding the same catalog song twice makes one copy', () async {
    final first = await library.add(userId: _user, song: _song);
    final second = await library.add(userId: _user, song: _song);

    expect(second.alreadyInLibrary, isTrue);
    expect(second.songId, first.songId);
    expect(await songs.getAllSongs(_user), hasLength(1));
  });

  test('two taps at once still make one copy', () async {
    final results = await Future.wait([
      library.add(userId: _user, song: _song),
      library.add(userId: _user, song: _song),
    ]);

    expect(await songs.getAllSongs(_user), hasLength(1));
    expect(results.map((r) => r.songId).toSet(), hasLength(1));
    expect(results.where((r) => !r.alreadyInLibrary), hasLength(1));
  });

  test('a trashed copy does not block adding the song again', () async {
    final first = await library.add(userId: _user, song: _song);
    await songs.trashSong(first.songId);

    final again = await library.add(userId: _user, song: _song);

    expect(again.alreadyInLibrary, isFalse);
    expect(again.songId, isNot(first.songId));
  });

  test("one user's copy does not count as another's", () async {
    await library.add(userId: _user, song: _song);

    final other = await library.add(userId: 'u2', song: _song);

    expect(other.alreadyInLibrary, isFalse);
  });

  test('a failure leaves neither the song nor a link behind', () async {
    final failing = CatalogSongLibrary(
      db: db,
      songs: songs,
      songFolders: _ThrowingLinks(db),
    );

    await expectLater(
      failing.add(userId: _user, song: _song, folderId: await songbook('Hymns')),
      throwsA(isA<StateError>()),
    );

    expect(await songs.getAllSongs(_user), isEmpty,
        reason: 'the song must roll back with the failed link');
  });

  group('getLibrarySongIdsByCatalogId', () {
    test('maps only the catalog ids the user has', () async {
      final copy = await library.add(userId: _user, song: _song);

      expect(
        await songs.getLibrarySongIdsByCatalogId(_user, ['cat-1', 'cat-9']),
        {'cat-1': copy.songId},
      );
    });

    test('an empty list asks nothing and returns nothing', () async {
      expect(await songs.getLibrarySongIdsByCatalogId(_user, const []), isEmpty);
    });

    test('ignores songs typed by hand', () async {
      await songs.createSong(userId: _user, title: 'Typed');

      expect(await songs.getLibrarySongIdsByCatalogId(_user, ['cat-1']), isEmpty);
    });
  });

  group('languageName', () {
    test('maps the catalog codes to the names the app stores', () {
      expect(CatalogSongLibrary.languageName('te'), 'Telugu');
      expect(CatalogSongLibrary.languageName('en'), 'English');
      expect(CatalogSongLibrary.languageName('hi'), 'Hindi');
    });

    test('anything else, Urdu included, is Other', () {
      expect(CatalogSongLibrary.languageName('ur'), 'Other');
      expect(CatalogSongLibrary.languageName(''), 'Other');
    });
  });
}

/// A songbook repository whose link write fails, to prove the song write
/// rolls back with it.
class _ThrowingLinks extends SongFolderRepository {
  _ThrowingLinks(SyncDatabase db) : super(db, _device);

  @override
  Future<void> setFoldersForSong(
    String songId,
    List<String> folderIds,
    String userId,
  ) async {
    throw StateError('link write failed');
  }
}
