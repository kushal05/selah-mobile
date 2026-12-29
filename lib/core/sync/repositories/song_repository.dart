import 'dart:convert';

import 'package:drift/drift.dart';

import '../../database/sync_database.dart';
import '../models/oplog_entry.dart';
import '../models/field_timestamps.dart';
import '../models/song_model.dart';
import 'base_sync_repository.dart';
import 'song_folder_repository.dart';
import 'song_tag_repository.dart';
import '../models/song_tag_model.dart';
import '../../../features/songs/domain/song_search_ranker.dart';
import 'entity_access_repository.dart';

/// Repository for song operations
///
/// Per spec: Every write is transactional with oplog entry
class SongRepository extends BaseSyncRepository<SongModel> {
  final SyncDatabase _db;
  final String _deviceId;
  final EntityAccessRepository _entityAccessRepo;

  SongRepository(this._db, this._deviceId, this._entityAccessRepo);

  @override
  String get deviceId => _deviceId;

  @override
  OplogEntityType get entityType => OplogEntityType.song;

  // ==================== READ OPERATIONS ====================

  /// Get all songs (non-deleted) for a user
  Future<List<SongModel>> getAllSongs(String userId) async {
    final query = _db.select(_db.songs)
      ..where((s) => s.deleted.equals(0) & s.trashedAt.isNull() & s.userId.equals(userId))
      ..orderBy([(s) => OrderingTerm.asc(s.title)]);

    final rows = await query.get();
    return rows.map(_toModel).toList();
  }

  /// Get songs in a folder for a user
  Future<List<SongModel>> getSongsInFolder(String? folderId, String userId) async {
    final query = _db.select(_db.songs)
      ..where((s) => s.deleted.equals(0) & s.trashedAt.isNull() & s.userId.equals(userId))
      ..orderBy([(s) => OrderingTerm.asc(s.title)]);

    if (folderId == null) {
      query.where((s) => s.folderId.isNull());
    } else {
      query.where((s) => s.folderId.equals(folderId));
    }

    final rows = await query.get();
    return rows.map(_toModel).toList();
  }

  /// Get favorite songs for a user
  Future<List<SongModel>> getFavoriteSongs(String userId) async {
    final query = _db.select(_db.songs)
      ..where((s) => s.deleted.equals(0) & s.trashedAt.isNull() & s.userId.equals(userId) & s.isFavorite.equals(1))
      ..orderBy([(s) => OrderingTerm.asc(s.title)]);

    final rows = await query.get();
    return rows.map(_toModel).toList();
  }

  /// Get songs by language for a user
  Future<List<SongModel>> getSongsByLanguage(String language, String userId) async {
    final query = _db.select(_db.songs)
      ..where((s) => s.deleted.equals(0) & s.trashedAt.isNull() & s.userId.equals(userId) & s.language.equals(language))
      ..orderBy([(s) => OrderingTerm.asc(s.title)]);

    final rows = await query.get();
    return rows.map(_toModel).toList();
  }

  /// Get songs with chords for a user
  Future<List<SongModel>> getSongsWithChords(String userId) async {
    final query = _db.select(_db.songs)
      ..where((s) => s.deleted.equals(0) & s.trashedAt.isNull() & s.userId.equals(userId) & s.hasChords.equals(1))
      ..orderBy([(s) => OrderingTerm.asc(s.title)]);

    final rows = await query.get();
    return rows.map(_toModel).toList();
  }

  /// Get song by ID
  Future<SongModel?> getSongById(String id) async {
    final query = _db.select(_db.songs)..where((s) => s.id.equals(id));

    final row = await query.getSingleOrNull();
    return row != null ? _toModel(row) : null;
  }

  /// Global search: the same ranking as the song search screen, with no
  /// filters. It used to match the legacy `songs.tags` text, which the app has
  /// not written since tags moved to sync_song_tags, so real tags were missed.
  Future<List<SongModel>> searchSongs(String query, String userId) async =>
      (await searchSongsRanked(userId: userId, textQuery: query))
          .map((r) => r.song)
          .toList();

  /// [searchSongsRanked] without the scores.
  Future<List<SongModel>> searchSongsFiltered({
    required String userId,
    String? textQuery,
    List<String>? tagIds,
    String? scale,
    String? folderId,
    List<String>? folderIds,
    String? language,
  }) async =>
      (await searchSongsRanked(
        userId: userId,
        textQuery: textQuery,
        tagIds: tagIds,
        scale: scale,
        folderId: folderId,
        folderIds: folderIds,
        language: language,
      ))
          .map((r) => r.song)
          .toList();

  /// Song search with combinable filters, ranked by [SongSearchRanker]:
  /// title, then tags by weight, then lyrics.
  ///
  /// SQL applies only the hard filters (key, language, songbook, tags — any
  /// of them, AND-ed together); a typed query decides which songs match and in
  /// what order, in Dart, where Unicode case and word boundaries are right.
  Future<List<RankedSong>> searchSongsRanked({
    required String userId,
    String? textQuery,
    List<String>? tagIds,
    String? scale,
    String? folderId,
    List<String>? folderIds,
    String? language,
  }) async {
    final conditions = <String>["s.deleted = 0", "s.trashed_at IS NULL", "s.user_id = ?"];
    final variables = <Variable>[Variable.withString(userId)];

    if (scale != null && scale.isNotEmpty) {
      conditions.add("s.scale = ?");
      variables.add(Variable.withString(scale));
    }

    // An exact match, so idx_songs_language serves it. The choices offered come
    // from getUniqueLanguages, which lists the values as stored, so the value
    // asked for here is always one that exists.
    if (language != null && language.isNotEmpty) {
      conditions.add("s.language = ?");
      variables.add(Variable.withString(language));
    }

    if (folderId != null) {
      // Subtree filter when folderIds is given: the target folder and all
      // descendants. A song matches by its primary folder or by a songbook
      // link (sync_song_folders), the two ways a song is in a songbook.
      final ids = (folderIds != null && folderIds.isNotEmpty)
          ? folderIds
          : [folderId];
      final placeholders = ids.map((_) => '?').join(', ');
      conditions.add(
        "(s.folder_id IN ($placeholders) OR s.id IN (SELECT song_id FROM "
        "sync_song_folders WHERE folder_id IN ($placeholders) AND deleted = 0 "
        "AND trashed_at IS NULL))",
      );
      for (final id in [...ids, ...ids]) {
        variables.add(Variable.withString(id));
      }
    }

    // Tag filter: any of the chosen tags, through live links to live tags.
    // Trashed links and deleted tags used to count, so a song could match a
    // tag it no longer showed.
    if (tagIds != null && tagIds.isNotEmpty) {
      final placeholders = tagIds.map((_) => '?').join(', ');
      conditions.add(
        "s.id IN (SELECT st.song_id FROM sync_song_tags st "
        "JOIN sync_tags t ON t.id = st.tag_id "
        "WHERE st.tag_id IN ($placeholders) AND st.deleted = 0 "
        "AND st.trashed_at IS NULL AND t.deleted = 0 AND t.trashed_at IS NULL)",
      );
      for (final tagId in tagIds) {
        variables.add(Variable.withString(tagId));
      }
    }

    final rows = await _db
        .customSelect('SELECT s.* FROM songs s WHERE ${conditions.join(' AND ')}',
            variables: variables)
        .get();
    final songs = rows.map(_songFromRow).toList();

    return SongSearchRanker.rank(
      songs: songs,
      tagsBySong: await _liveTagsBySong(userId),
      query: textQuery ?? '',
      selectedTagIds: {...?tagIds},
    );
  }

  /// Every live tag on the user's songs, by song: one query, not one per song.
  ///
  /// Scoped by the song's owner, the same test the song query uses, so a song
  /// that is found always brings its tags with it.
  Future<Map<String, List<SongTagHit>>> _liveTagsBySong(String userId) async {
    final rows = await _db.customSelect(
      'SELECT st.song_id, st.tag_id, st.weight, t.name FROM sync_song_tags st '
      'JOIN songs s ON s.id = st.song_id '
      'JOIN sync_tags t ON t.id = st.tag_id '
      'WHERE s.user_id = ? AND st.deleted = 0 AND st.trashed_at IS NULL '
      'AND t.deleted = 0 AND t.trashed_at IS NULL',
      variables: [Variable.withString(userId)],
      readsFrom: {_db.syncSongTags, _db.songs, _db.syncTags},
    ).get();
    final bySong = <String, List<SongTagHit>>{};
    for (final r in rows) {
      (bySong[r.read<String>('song_id')] ??= []).add(SongTagHit(
        tagId: r.read<String>('tag_id'),
        name: r.read<String>('name'),
        weight: SongTagModel.clampWeight(r.read<int>('weight')),
      ));
    }
    return bySong;
  }

  SongModel _songFromRow(QueryRow row) {
    return SongModel(
      id: row.read<String>('id'),
      userId: row.read<String>('user_id'),
      title: row.read<String>('title'),
      folderId: row.readNullable<String>('folder_id'),
      lyrics: row.read<String>('lyrics'),
      chords: row.read<String>('chords'),
      scale: row.read<String>('scale'),
      chordLinesJson: row.read<String>('chord_lines'),
      language: row.read<String>('language'),
      book: row.readNullable<String>('book'),
      preview: row.read<String>('preview'),
      tags: row.read<String>('tags'),
      notes: row.read<String>('notes'),
      catalogSongId: row.readNullable<String>('catalog_song_id'),
      hasChords: row.read<int>('has_chords') == 1,
      isFavorite: row.read<int>('is_favorite') == 1,
      updatedAt: row.read<int>('updated_at'),
      version: row.read<int>('version'),
      deleted: row.read<int>('deleted'),
      createdAt: row.read<int>('created_at'),
    );
  }

  /// Watch all songs (reactive stream) for a user
  Stream<List<SongModel>> watchAllSongs(String userId) {
    final query = _db.select(_db.songs)
      ..where((s) => s.deleted.equals(0) & s.trashedAt.isNull() & s.userId.equals(userId))
      ..orderBy([(s) => OrderingTerm.asc(s.title)]);

    return query.watch().map((rows) => rows.map(_toDisplayModel).toList());
  }

  /// Watch songs in folder for a user
  Stream<List<SongModel>> watchSongsInFolder(String? folderId, String userId) {
    var query = _db.select(_db.songs)
      ..where((s) => s.deleted.equals(0) & s.trashedAt.isNull() & s.userId.equals(userId))
      ..orderBy([(s) => OrderingTerm.asc(s.title)]);

    if (folderId == null) {
      query = query..where((s) => s.folderId.isNull());
    } else {
      query = query..where((s) => s.folderId.equals(folderId));
    }

    return query.watch().map((rows) => rows.map(_toDisplayModel).toList());
  }

  /// Watch a single song by ID (reactive stream)
  Stream<SongModel?> watchSongById(String id) {
    final query = _db.select(_db.songs)..where((s) => s.id.equals(id));
    return query.watchSingleOrNull().map((row) => row != null ? _toModel(row) : null);
  }

  /// Watch favorite songs for a user
  Stream<List<SongModel>> watchFavoriteSongs(String userId) {
    final query = _db.select(_db.songs)
      ..where((s) => s.deleted.equals(0) & s.trashedAt.isNull() & s.userId.equals(userId) & s.isFavorite.equals(1))
      ..orderBy([(s) => OrderingTerm.asc(s.title)]);

    return query.watch().map((rows) => rows.map(_toDisplayModel).toList());
  }

  /// Get unique languages for a user
  Future<List<String>> getUniqueLanguages(String userId) async {
    // Blank values are left out. The server's column defaults to '' and the
    // app substitutes "English" only when the field is missing, so a song
    // created without a language arrives with an empty one — and would put a
    // blank chip in the language filter. Such songs still show under "Any
    // language"; they just do not get an option of their own.
    //
    // TRIM is given the characters to strip: on its own it removes only
    // spaces, so a value of tabs or newlines would still have made a blank
    // chip. char(9,10,13,32) is tab, line feed, carriage return and space.
    final result = await _db.customSelect(
      "SELECT DISTINCT language FROM songs WHERE user_id = ? AND deleted = 0 AND trashed_at IS NULL AND TRIM(language, char(9, 10, 13, 32)) <> '' ORDER BY language",
      variables: [Variable.withString(userId)],
    ).get();
    return result.map((row) => row.read<String>('language')).toList();
  }

  // getUniqueSongTags removed — song tags now come from the global SyncTags
  // table via the SyncSongTags junction table.

  /// Get unique scales/keys for a user
  Future<List<String>> getUniqueScales(String userId) async {
    final result = await _db.customSelect(
      "SELECT DISTINCT scale FROM songs WHERE user_id = ? AND deleted = 0 AND trashed_at IS NULL AND scale != '' ORDER BY scale",
      variables: [Variable.withString(userId)],
    ).get();
    return result.map((row) => row.read<String>('scale')).toList();
  }

  /// Get song count for a user
  Future<int> getSongCount(String userId) async {
    final result = await _db.customSelect(
      'SELECT COUNT(*) as count FROM songs WHERE user_id = ? AND deleted = 0 AND trashed_at IS NULL',
      variables: [Variable.withString(userId)],
    ).getSingle();
    return result.read<int>('count');
  }

  // ==================== WRITE OPERATIONS ====================

  /// Create a new song
  Future<SongModel> createSong({
    required String userId,
    required String title,
    String? folderId,
    String lyrics = '',
    String chords = '',
    String scale = '',
    List<ChordLine> chordLines = const [],
    String language = 'English',
    String? book,
    String tags = '',
    String notes = '',
    String? catalogSongId,
  }) async {
    final song = SongModel.create(
      id: generateId(),
      userId: userId,
      title: title,
      folderId: folderId,
      lyrics: lyrics,
      chords: chords,
      scale: scale,
      chordLines: chordLines,
      language: language,
      book: book,
      tags: tags,
      notes: notes,
      catalogSongId: catalogSongId,
    );

    final oplogEntry = createInsertOp(song);

    await _db.transaction(() async {
      await _db.into(_db.songs).insert(_toCompanion(song));
      await _db.into(_db.oplog).insert(_oplogToCompanion(oplogEntry));
    });

    return song;
  }

  /// Update a song.
  /// Pass [clearBook] = true to explicitly set book to null.
  Future<SongModel> updateSong({
    required String id,
    String? title,
    String? folderId,
    bool clearFolderId = false,
    String? lyrics,
    String? chords,
    String? scale,
    List<ChordLine>? chordLines,
    String? language,
    String? book,
    bool clearBook = false,
    String? tags,
    String? notes,
  }) async {
    final existing = await getSongById(id);
    if (existing == null) {
      throw SongNotFoundException(id);
    }

    final updated = existing.copyWithUpdate(
      title: title,
      folderId: folderId,
      clearFolderId: clearFolderId,
      lyrics: lyrics,
      chords: chords,
      scale: scale,
      chordLines: chordLines,
      language: language,
      book: book,
      clearBook: clearBook,
      tags: tags,
      notes: notes,
    );

    final oplogEntry = createUpdateOp(updated);

    await _db.transaction(() async {
      await (_db.update(_db.songs)..where((s) => s.id.equals(id)))
          .write(_toCompanion(updated));
      await _db.into(_db.oplog).insert(_oplogToCompanion(oplogEntry));
    });

    return updated;
  }

  /// Toggle favorite status
  Future<SongModel> toggleFavorite(String id) async {
    final existing = await getSongById(id);
    if (existing == null) {
      throw SongNotFoundException(id);
    }

    final updated = existing.toggleFavorite();
    final oplogEntry = createUpdateOp(updated);

    await _db.transaction(() async {
      await (_db.update(_db.songs)..where((s) => s.id.equals(id)))
          .write(_toCompanion(updated));
      await _db.into(_db.oplog).insert(_oplogToCompanion(oplogEntry));
    });

    return updated;
  }

  /// For each of [catalogSongIds] the user already has in their library, the
  /// id of that library song. A catalog song counts as present only while its
  /// copy is live: deleted or trashed copies do not, so the user can add it
  /// again. If a song was added twice (two devices offline), the oldest copy
  /// is the one reported.
  Future<Map<String, String>> getLibrarySongIdsByCatalogId(
    String userId,
    Iterable<String> catalogSongIds,
  ) async {
    final ids = catalogSongIds.toSet().toList();
    if (ids.isEmpty) return {};
    final rows = await (_db.select(_db.songs)
          ..where((s) =>
              s.userId.equals(userId) &
              s.deleted.equals(0) &
              s.trashedAt.isNull() &
              s.catalogSongId.isIn(ids))
          ..orderBy([(s) => OrderingTerm.desc(s.createdAt)]))
        .get();
    // Newest first, so the oldest copy is the last write and wins.
    return {for (final r in rows) r.catalogSongId!: r.id};
  }

  /// Duplicate an existing song with a new ID/title.
  Future<SongModel> duplicateSong(
    String id, {
    String? newTitle,
    String? targetFolderId,
  }) async {
    final existing = await getSongById(id);
    if (existing == null) {
      throw SongNotFoundException(id);
    }

    return createSong(
      userId: existing.userId,
      title: newTitle ?? '${existing.title} (Copy)',
      folderId: targetFolderId ?? existing.folderId,
      lyrics: existing.lyrics,
      chords: existing.chords,
      scale: existing.scale,
      chordLines: existing.chordLinesList,
      language: existing.language,
      book: existing.book,
      tags: existing.tags,
      notes: existing.notes,
    );
  }

  /// Move song to folder
  Future<SongModel> moveSong(String id, String? targetFolderId) async {
    final existing = await getSongById(id);
    if (existing == null) {
      throw SongNotFoundException(id);
    }

    final updated = targetFolderId == null
        ? existing.copyWithUpdate(clearFolderId: true)
        : existing.copyWithUpdate(folderId: targetFolderId);
    final oplogEntry = createUpdateOp(updated);

    await _db.transaction(() async {
      await (_db.update(_db.songs)..where((s) => s.id.equals(id)))
          .write(_toCompanion(updated));
      await _db.into(_db.oplog).insert(_oplogToCompanion(oplogEntry));
    });

    return updated;
  }

  /// Move a song so it is in exactly [targetFolderId] (or no songbook): the
  /// primary folder changes and every other songbook link goes, or the song
  /// would still be listed in the songbook it was just moved out of.
  ///
  /// One transaction, so a failure part-way cannot leave the new primary with
  /// the old links while the move is reported as failed.
  Future<SongModel> moveSongToSongbook(
    String id,
    String? targetFolderId, {
    required String userId,
  }) {
    return _db.transaction(() async {
      final moved = await moveSong(id, targetFolderId);
      await SongFolderRepository(_db, deviceId).setFoldersForSong(
        id,
        [if (targetFolderId != null) targetFolderId],
        userId,
      );
      return moved;
    });
  }

  /// Move a song to the trash
  Future<SongModel> trashSong(String id) async {
    final existing = await getSongById(id);
    if (existing == null) throw SongNotFoundException(id);
    final trashed = existing.moveToTrash();
    final oplogEntry = createUpdateOp(trashed);
    await _db.transaction(() async {
      await (_db.update(_db.songs)..where((s) => s.id.equals(id)))
          .write(_toCompanion(trashed));
      await _db.into(_db.oplog).insert(_oplogToCompanion(oplogEntry));
    });
    return trashed;
  }

  /// Restore a song from the trash
  Future<SongModel> restoreSong(String id) async {
    final existing = await getSongById(id);
    if (existing == null) throw SongNotFoundException(id);
    final restored = existing.restoreFromTrash();
    final oplogEntry = createUpdateOp(restored);
    await _db.transaction(() async {
      await (_db.update(_db.songs)..where((s) => s.id.equals(id)))
          .write(_toCompanion(restored));
      await _db.into(_db.oplog).insert(_oplogToCompanion(oplogEntry));
    });
    return restored;
  }

  /// Get all trashed songs for a user
  Future<List<SongModel>> getTrashedSongs(String userId) async {
    final query = _db.select(_db.songs)
      ..where((s) => s.userId.equals(userId) & s.deleted.equals(0) & s.trashedAt.isNotNull())
      ..orderBy([(s) => OrderingTerm.desc(s.trashedAt)]);
    final rows = await query.get();
    return rows.map(_toModel).toList();
  }

  /// Watch all trashed songs for a user
  Stream<List<SongModel>> watchTrashedSongs(String userId) {
    final query = _db.select(_db.songs)
      ..where((s) => s.userId.equals(userId) & s.deleted.equals(0) & s.trashedAt.isNotNull())
      ..orderBy([(s) => OrderingTerm.desc(s.trashedAt)]);
    return query.watch().map((rows) => rows.map(_toDisplayModel).toList());
  }

  /// Soft delete a song
  Future<void> deleteSong(String id) async {
    final existing = await getSongById(id);
    if (existing == null) {
      throw SongNotFoundException(id);
    }

    final deletedSong = existing.softDelete();
    final oplogEntry = createDeleteOp(deletedSong);

    await _db.transaction(() async {
      await (_db.update(_db.songs)..where((s) => s.id.equals(id)))
          .write(_toCompanion(deletedSong));
      await _db.into(_db.oplog).insert(_oplogToCompanion(oplogEntry));
      // Its songbook and tag links go with it (Trash keeps them; only this
      // is final).
      await SongFolderRepository(_db, deviceId).deleteLinksForSong(id);
      await SongTagRepository(_db, deviceId).deleteTagsForSong(id);
    });

    // Cascade: revoke entity_access grants for this song so recipients'
    // local DBs drop their stale access rows on next sync.
    await _entityAccessRepo.deleteAllAccessForEntity('song', id);
  }

  // ==================== HELPER METHODS ====================

  /// Convert database row to domain model
  SongModel _toModel(Song row, {bool withFieldTimestamps = true}) {
    return SongModel(
      id: row.id,
      userId: row.userId,
      title: row.title,
      folderId: row.folderId,
      lyrics: row.lyrics,
      chords: row.chords,
      scale: row.scale,
      chordLinesJson: row.chordLines,
      language: row.language,
      book: row.book,
      preview: row.preview,
      tags: row.tags,
      notes: row.notes,
      catalogSongId: row.catalogSongId,
      hasChords: row.hasChords == 1,
      isFavorite: row.isFavorite == 1,
      updatedAt: row.updatedAt,
      version: row.version,
      deleted: row.deleted,
      trashedAt: row.trashedAt,
      createdAt: row.createdAt,
      fieldUpdatedAt:
          withFieldTimestamps ? parseFieldTimestamps(row.fieldUpdatedAt) : const {},
    );
  }

  /// The same row, for a list the user is only looking at.
  ///
  /// [_toModel] decodes `field_updated_at` from JSON on every row. Drift
  /// re-emits a watched query on any write to the table, so editing one song
  /// re-delivers and re-decodes every song the user owns — measured at 8.3ms
  /// of pure decode per five autosaves with a thousand rows, and it scales
  /// linearly.
  ///
  /// Nothing outside the sync layer reads those timestamps, and no write path
  /// takes a model from a list stream: every update re-reads the row by id
  /// first. So the list can carry an empty map, and the single-row reads that
  /// feed merges keep the real one.
  SongModel _toDisplayModel(Song row) =>
      _toModel(row, withFieldTimestamps: false);


  /// Convert domain model to database companion
  SongsCompanion _toCompanion(SongModel model) {
    return SongsCompanion(
      id: Value(model.id),
      userId: Value(model.userId),
      title: Value(model.title),
      folderId: Value(model.folderId),
      lyrics: Value(model.lyrics),
      chords: Value(model.chords),
      scale: Value(model.scale),
      chordLines: Value(model.chordLinesJson),
      language: Value(model.language),
      book: Value(model.book),
      preview: Value(model.preview),
      tags: Value(model.tags),
      notes: Value(model.notes),
      catalogSongId: Value(model.catalogSongId),
      hasChords: Value(model.hasChords ? 1 : 0),
      isFavorite: Value(model.isFavorite ? 1 : 0),
      updatedAt: Value(model.updatedAt),
      version: Value(model.version),
      deleted: Value(model.deleted),
      trashedAt: Value(model.trashedAt),
      createdAt: Value(model.createdAt),
      fieldUpdatedAt: Value(jsonEncode(model.fieldUpdatedAt)),
    );
  }

  /// Convert oplog entry to database companion
  OplogCompanion _oplogToCompanion(OplogEntry entry) {
    return OplogCompanion(
      opId: Value(entry.opId),
      entityType: Value(entry.entityType.toDbValue()),
      entityId: Value(entry.entityId),
      operation: Value(entry.operation.toDbValue()),
      payloadJson: Value(entry.payloadJson),
      timestamp: Value(entry.timestamp),
      deviceId: Value(entry.deviceId),
      synced: Value(entry.synced ? 1 : 0),
      entityVersion: Value(entry.entityVersion),
      serverTimestamp: Value(entry.serverTimestamp),
    );
  }
}

// ==================== EXCEPTIONS ====================

class SongNotFoundException implements Exception {
  final String songId;
  SongNotFoundException(this.songId);

  @override
  String toString() => 'Song not found: $songId';
}
