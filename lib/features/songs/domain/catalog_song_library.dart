import '../../../core/database/sync_database.dart';
import '../../../core/sync/models/catalog_song.dart';
import '../../../core/sync/repositories/song_folder_repository.dart';
import '../../../core/sync/repositories/song_repository.dart';

/// What [CatalogSongLibrary.add] did.
class CatalogAddResult {
  /// The library song: the new copy, or the one already there.
  final String songId;

  /// True when the user already had this catalog song, so nothing was created.
  final bool alreadyInLibrary;

  const CatalogAddResult({required this.songId, required this.alreadyInLibrary});
}

/// Copies a catalog song into the user's own library, as if they had typed it.
///
/// The copy is an ordinary song, so it syncs, edits and trashes like any
/// other, and the catalog row is never touched. It records the catalog id as
/// `catalogSongId` so search can say "In your library" and a second tap does
/// not make a duplicate.
class CatalogSongLibrary {
  final SyncDatabase _db;
  final SongRepository _songs;
  final SongFolderRepository _songFolders;

  CatalogSongLibrary({
    required SyncDatabase db,
    required SongRepository songs,
    required SongFolderRepository songFolders,
  })  : _db = db,
        _songs = songs,
        _songFolders = songFolders;

  /// Adds [song] to [userId]'s library in songbook [folderId] (null for no
  /// songbook).
  ///
  /// The song and its songbook link are written in one transaction, the same
  /// as the add-song screen does, so a failure cannot leave a song the user
  /// meant to file sitting outside every songbook. The "already added" check
  /// is inside it too, so two quick taps, or two devices, cannot both pass it.
  Future<CatalogAddResult> add({
    required String userId,
    required CatalogSong song,
    String? folderId,
  }) async {
    late CatalogAddResult result;
    await _db.transaction(() async {
      final existing =
          (await _songs.getLibrarySongIdsByCatalogId(userId, [song.id]))[song.id];
      if (existing != null) {
        result = CatalogAddResult(songId: existing, alreadyInLibrary: true);
        return;
      }

      final created = await _songs.createSong(
        userId: userId,
        title: song.title,
        folderId: folderId,
        lyrics: song.lyrics,
        language: languageName(song.language),
        book: song.book.isEmpty ? null : song.book,
        notes: notesFor(song),
        catalogSongId: song.id,
      );
      // One link per songbook, the primary included. `songs.folder_id` was set
      // by createSong; this writes the junction row alongside it.
      await _songFolders.setFoldersForSong(
        created.id,
        folderId == null ? const [] : [folderId],
        userId,
      );
      result = CatalogAddResult(songId: created.id, alreadyInLibrary: false);
    });
    return result;
  }

  /// The language name the app stores (`'Telugu'`, not `'te'`). The app has no
  /// Urdu entry in its language list, so Urdu, like any other code, is
  /// `'Other'`.
  static String languageName(String code) => switch (code) {
        'te' => 'Telugu',
        'en' => 'English',
        'hi' => 'Hindi',
        _ => 'Other',
      };

  /// Where the song came from, in the song's notes field, which the app
  /// describes as "author, source URL, performance notes". Lines for empty
  /// fields are left out, so a song with no attribution gets empty notes.
  static String notesFor(CatalogSong song) {
    final lines = <String>[
      if (song.url.isNotEmpty) 'Source: ${song.url}',
      if (song.artist.isNotEmpty) 'Artist: ${song.artist}',
      if (song.number.isNotEmpty)
        'Number: ${song.number}${song.book.isEmpty ? '' : ' in ${song.book}'}',
      if (song.bibleVerse.isNotEmpty) 'Scripture: ${song.bibleVerse}',
      if (song.youtube.isNotEmpty) 'Video: ${song.youtube}',
      if (song.copyright.isNotEmpty) 'Copyright: ${song.copyright}',
    ];
    return lines.join('\n');
  }
}
