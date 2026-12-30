import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/sync/providers/sync_providers.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../l10n/l10n.dart';
import '../../../../shared/widgets/dialogs/folder_selection_dialog.dart';
import '../../domain/catalog_song_library.dart';

final catalogSongLibraryProvider = Provider<CatalogSongLibrary>((ref) {
  return CatalogSongLibrary(
    db: ref.watch(syncDatabaseProvider),
    songs: ref.watch(songRepositoryProvider),
    songFolders: ref.watch(songFolderRepositoryProvider),
  );
});

/// Adds a catalog song to the user's library, asking which songbook it goes in.
///
/// The prompt comes first, so the user decides before anything is fetched. The
/// dialog returns null when it is dismissed and a result with a null
/// `folderId` when the user picks "No songbook"; only the first cancels.
///
/// Returns the library song's id, whether newly created or already there, or
/// null when the user cancelled or the add failed. A failure is reported here,
/// so callers only decide what to do with a success.
Future<String?> addCatalogSongToLibrary(
  BuildContext context,
  WidgetRef ref, {
  required String catalogSongId,
}) async {
  final picked = await FolderSelectionDialog.show(context, folderType: 'song');
  if (picked == null || !context.mounted) return null;

  // Everything is read before the first network await. Nothing stops the user
  // leaving the screen while the song loads, and a WidgetRef used after its
  // widget is gone throws; the messenger and router outlive the screen.
  final messenger = ScaffoldMessenger.of(context);
  final router = GoRouter.of(context);
  final strings = l10n(context);
  final api = ref.read(catalogApiServiceProvider);
  final library = ref.read(catalogSongLibraryProvider);
  final userId = ref.read(currentUserIdProvider);

  try {
    final song = await api.getSong(catalogSongId);
    final result = await library.add(
      userId: userId,
      song: song,
      folderId: picked.folderId,
    );

    final message = result.alreadyInLibrary
        ? strings.inYourLibrary
        : picked.folderName == null
            ? strings.songAddedToLibrary
            : strings.songAddedToSongbook(picked.folderName!);
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: strings.openSong,
          onPressed: () {
            // As in the results: coming back must not open the keyboard.
            FocusManager.instance.primaryFocus?.unfocus();
            router.push('/songs/${result.songId}');
          },
        ),
      ),
    );
    return result.songId;
  } catch (e) {
    debugPrint('addCatalogSongToLibrary: $e');
    messenger.showSnackBar(
      SnackBar(
        content: Text(strings.couldNotAddCatalogSong),
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppTheme.errorSurface,
      ),
    );
    return null;
  }
}
