import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/sync/models/catalog_song.dart';
import '../../../../core/sync/providers/sync_providers.dart';
import '../../../../core/theme/theme_colors.dart';
import '../../../../l10n/l10n.dart';
import '../../../../shared/widgets/skeletons/skeletons.dart';
import '../../domain/catalog_song_library.dart';
import '../widgets/catalog_add_flow.dart';

/// The full catalog song, fetched when the screen opens.
final _catalogSongProvider =
    FutureProvider.autoDispose.family<CatalogSong, String>((ref, id) {
  return ref.watch(catalogApiServiceProvider).getSong(id);
});

/// The library song this catalog song was copied into, or null if the user
/// has not added it.
final _libraryCopyProvider =
    FutureProvider.autoDispose.family<String?, String>((ref, catalogSongId) async {
  final ids = await ref
      .watch(songRepositoryProvider)
      .getLibrarySongIdsByCatalogId(ref.watch(currentUserIdProvider), [catalogSongId]);
  return ids[catalogSongId];
});

/// Read-only view of a catalog song, so the user can read the lyrics before
/// deciding to add it to their library.
class CatalogSongPreviewScreen extends ConsumerWidget {
  final String catalogSongId;

  const CatalogSongPreviewScreen({super.key, required this.catalogSongId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final song = ref.watch(_catalogSongProvider(catalogSongId));
    final copyId = ref.watch(_libraryCopyProvider(catalogSongId)).valueOrNull;
    final strings = l10n(context);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        elevation: 0,
        leading: IconButton(
          tooltip: strings.actionBack,
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: Text(
          song.valueOrNull?.title ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: SafeArea(
        child: song.when(
          loading: () => const ListTileSkeletonList(count: 6, hasLeading: false),
          error: (e, _) {
            debugPrint('CatalogSongPreviewScreen: failed to load: $e');
            return Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.cloud_off_outlined,
                        size: 48, color: context.mutedText),
                    const SizedBox(height: 12),
                    Text(
                      strings.couldNotLoadCatalogSong,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 16, color: context.mutedText),
                    ),
                    TextButton(
                      onPressed: () =>
                          ref.invalidate(_catalogSongProvider(catalogSongId)),
                      child: Text(strings.retry),
                    ),
                  ],
                ),
              ),
            );
          },
          data: (s) => _Body(
            song: s,
            libraryCopyId: copyId,
            onAdd: () async {
              await addCatalogSongToLibrary(context, ref,
                  catalogSongId: catalogSongId);
              // The user may have left while the song was being added; a ref
              // used after its widget is gone throws.
              if (context.mounted) {
                ref.invalidate(_libraryCopyProvider(catalogSongId));
              }
            },
          ),
        ),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  final CatalogSong song;
  final String? libraryCopyId;
  final Future<void> Function() onAdd;

  const _Body({
    required this.song,
    required this.libraryCopyId,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context) {
    final strings = l10n(context);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final where = [
      CatalogSongLibrary.languageName(song.language),
      if (song.book.isNotEmpty)
        song.number.isEmpty ? song.book : '${song.book} #${song.number}',
      if (song.artist.isNotEmpty) song.artist,
    ].join(' · ');

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            children: [
              Text(
                song.title,
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
              ),
              if (song.titleEn.isNotEmpty && song.titleEn != song.title) ...[
                const SizedBox(height: 2),
                Text(song.titleEn, style: TextStyle(fontSize: 14, color: muted)),
              ],
              const SizedBox(height: 6),
              Text(where, style: TextStyle(fontSize: 13, color: muted)),
              const SizedBox(height: 20),
              SelectableText(
                song.lyrics,
                style: const TextStyle(fontSize: 16, height: 1.6),
              ),
              const SizedBox(height: 24),
              const Divider(height: 1),
              const SizedBox(height: 12),
              // Attribution travels with the text: where it came from, and any
              // copyright the source stated.
              if (song.source.isNotEmpty)
                Text(
                  strings.catalogSongSource(song.source),
                  style: TextStyle(fontSize: 12, color: context.mutedText),
                ),
              if (song.copyright.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    song.copyright,
                    style: TextStyle(fontSize: 12, color: context.mutedText),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SizedBox(
            width: double.infinity,
            child: libraryCopyId == null
                ? FilledButton.icon(
                    onPressed: onAdd,
                    icon: const Icon(Icons.add),
                    label: Text(strings.addToMyLibrary),
                  )
                : OutlinedButton.icon(
                    onPressed: () => context.push('/songs/$libraryCopyId'),
                    icon: const Icon(Icons.check_circle_outline),
                    label: Text(strings.openSong),
                  ),
          ),
        ),
      ],
    );
  }
}
