import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/sync/models/catalog_song.dart';
import '../../../../core/sync/providers/sync_providers.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/theme_colors.dart';
import '../../../../l10n/l10n.dart';
import '../../../../shared/widgets/skeletons/skeletons.dart';
import '../../domain/catalog_song_library.dart';
import 'catalog_add_flow.dart';

/// The shortest query the catalog server accepts.
const int kCatalogMinQueryLength = 2;

/// Results of searching the hosted song catalog, for the search screen's
/// "Catalog" scope.
///
/// [query] is already trimmed and debounced by the screen that owns the text
/// field. Searching is online only, so this shows loading, empty and error
/// states of its own rather than falling back to the device.
class CatalogSearchResults extends ConsumerStatefulWidget {
  final String query;

  const CatalogSearchResults({super.key, required this.query});

  @override
  ConsumerState<CatalogSearchResults> createState() =>
      _CatalogSearchResultsState();
}

/// Languages offered as filters: catalog code, then the name shown.
const _languageFilters = <(String, String)>[
  ('te', 'Telugu'),
  ('en', 'English'),
  ('hi', 'Hindi'),
];

class _CatalogSearchResultsState extends ConsumerState<CatalogSearchResults> {
  String? _language;
  List<CatalogSongSummary> _songs = const [];

  /// Library song id by catalog song id, for the songs the user already has.
  Map<String, String> _inLibrary = const {};
  bool _hasMore = false;
  bool _loading = false;
  bool _loadingMore = false;
  Object? _error;

  /// Bumped by every search; only the newest may write results. Typing, the
  /// language chips and Retry all start searches, and responses arrive in any
  /// order.
  int _generation = 0;

  /// Catalog ids with an add in flight, so a second tap cannot start another.
  final Set<String> _adding = {};

  bool get _canSearch => widget.query.length >= kCatalogMinQueryLength;

  @override
  void initState() {
    super.initState();
    // After the first frame: _search starts with setState, which is not allowed
    // while initState is still running.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _canSearch) _search();
    });
  }

  @override
  void didUpdateWidget(CatalogSearchResults oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.query != widget.query) {
      if (_canSearch) {
        _search();
      } else {
        // Too short to search: drop the old results rather than leave them
        // under a query they no longer answer.
        _generation++;
        setState(() {
          _songs = const [];
          _inLibrary = const {};
          _hasMore = false;
          _loading = false;
          _error = null;
        });
      }
    }
  }

  Future<void> _search() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await ref
          .read(catalogApiServiceProvider)
          .search(widget.query, language: _language);
      final inLibrary = await _libraryIds(page.songs);
      if (!mounted || generation != _generation) return;
      setState(() {
        _songs = page.songs;
        _inLibrary = inLibrary;
        _hasMore = page.hasMore;
        _loading = false;
      });
    } catch (e) {
      debugPrint('CatalogSearchResults: search failed: $e');
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore) return;
    final generation = _generation;
    setState(() => _loadingMore = true);
    try {
      final page = await ref.read(catalogApiServiceProvider).search(
            widget.query,
            language: _language,
            offset: _songs.length,
          );
      final inLibrary = await _libraryIds(page.songs);
      if (!mounted || generation != _generation) return;
      setState(() {
        _songs = [..._songs, ...page.songs];
        _inLibrary = {..._inLibrary, ...inLibrary};
        _hasMore = page.hasMore;
        _loadingMore = false;
      });
    } catch (e) {
      debugPrint('CatalogSearchResults: load more failed: $e');
      if (!mounted || generation != _generation) return;
      setState(() => _loadingMore = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n(context).couldNotSearchCatalog),
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppTheme.errorSurface,
        ),
      );
    }
  }

  Future<Map<String, String>> _libraryIds(List<CatalogSongSummary> songs) {
    return ref.read(songRepositoryProvider).getLibrarySongIdsByCatalogId(
          ref.read(currentUserIdProvider),
          songs.map((s) => s.id),
        );
  }

  /// Re-reads which of the shown songs are in the library, after something
  /// that may have added or removed one.
  Future<void> _refreshLibrary() async {
    final generation = _generation;
    final inLibrary = await _libraryIds(_songs);
    if (!mounted || generation != _generation) return;
    setState(() => _inLibrary = inLibrary);
  }

  Future<void> _add(CatalogSongSummary song) async {
    if (!_adding.add(song.id)) return;
    _leaveSearchField();
    try {
      await addCatalogSongToLibrary(context, ref, catalogSongId: song.id);
      if (mounted) await _refreshLibrary();
    } finally {
      _adding.remove(song.id);
    }
  }

  /// Closes the keyboard before something opens over the results. Else the
  /// search field gets the focus back on return, and the keyboard with it.
  void _leaveSearchField() => FocusManager.instance.primaryFocus?.unfocus();

  Future<void> _openPreview(CatalogSongSummary song) async {
    _leaveSearchField();
    await context.push('/songs/catalog/${song.id}');
    if (mounted) await _refreshLibrary();
  }

  void _setLanguage(String? code) {
    if (code == _language) return;
    setState(() => _language = code);
    if (_canSearch) _search();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _buildLanguageChips(context),
        Expanded(child: _buildBody(context)),
      ],
    );
  }

  Widget _buildLanguageChips(BuildContext context) {
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        children: [
          _languageChip(l10n(context).all, null),
          for (final (code, name) in _languageFilters) ...[
            const SizedBox(width: 8),
            _languageChip(name, code),
          ],
        ],
      ),
    );
  }

  Widget _languageChip(String name, String? code) {
    final selected = _language == code;
    return ChoiceChip(
      label: Text(name),
      selected: selected,
      // In the songs colour: the theme's is the app's blue.
      selectedColor: AppTheme.orange,
      labelStyle: selected
          ? TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppTheme.onAccent(AppTheme.orange))
          : null,
      onSelected: (_) => _setLanguage(code),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (!_canSearch) {
      return _Message(
        icon: Icons.library_music_outlined,
        text: l10n(context).catalogSearchPrompt,
      );
    }
    if (_loading) {
      return const ListTileSkeletonList(count: 6, hasLeading: false);
    }
    if (_error != null) {
      return _Message(
        icon: Icons.cloud_off_outlined,
        text: l10n(context).couldNotSearchCatalog,
        action: TextButton(
          style: TextButton.styleFrom(
              foregroundColor: context.accentInk(AppTheme.orange)),
          onPressed: _search,
          child: Text(l10n(context).retry),
        ),
      );
    }
    if (_songs.isEmpty) {
      return _Message(
        icon: Icons.search_off,
        text: l10n(context).noSongsFound,
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      itemCount: _songs.length + (_hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == _songs.length) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Center(
              child: _loadingMore
                  ? CircularProgressIndicator(
                      color: context.accentInk(AppTheme.orange))
                  : TextButton(
                      style: TextButton.styleFrom(
                          foregroundColor: context.accentInk(AppTheme.orange)),
                      onPressed: _loadMore,
                      child: Text(l10n(context).showMoreResults),
                    ),
            ),
          );
        }
        final song = _songs[index];
        final libraryId = _inLibrary[song.id];
        return _CatalogResultCard(
          song: song,
          inLibrary: libraryId != null,
          onTap: () => _openPreview(song),
          onAdd: () => _add(song),
          onOpenInLibrary: libraryId == null
              ? null
              : () {
                  _leaveSearchField();
                  context.push('/songs/$libraryId');
                },
        );
      },
    );
  }
}

class _Message extends StatelessWidget {
  final IconData icon;
  final String text;
  final Widget? action;

  const _Message({required this.icon, required this.text, this.action});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: context.mutedText),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, color: context.mutedText),
            ),
            if (action != null) ...[const SizedBox(height: 8), action!],
          ],
        ),
      ),
    );
  }
}

class _CatalogResultCard extends StatelessWidget {
  final CatalogSongSummary song;
  final bool inLibrary;
  final VoidCallback onTap;
  final VoidCallback onAdd;

  /// Opens the user's copy; null when there is none.
  final VoidCallback? onOpenInLibrary;

  const _CatalogResultCard({
    required this.song,
    required this.inLibrary,
    required this.onTap,
    required this.onAdd,
    required this.onOpenInLibrary,
  });

  @override
  Widget build(BuildContext context) {
    final strings = l10n(context);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final ink = context.accentInk(AppTheme.orange);

    // "Telugu · Telugu Christian Songs #12": what the song is and where it
    // sits in its songbook, for telling apart songs with the same title.
    final where = [
      CatalogSongLibrary.languageName(song.language),
      if (song.book.isNotEmpty)
        song.number.isEmpty ? song.book : '${song.book} #${song.number}',
    ].join(' · ');

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: context.cardSurface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (song.titleEn.isNotEmpty &&
                        song.titleEn != song.title) ...[
                      const SizedBox(height: 2),
                      Text(
                        song.titleEn,
                        style: TextStyle(fontSize: 13, color: muted),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      where,
                      style: TextStyle(fontSize: 13, color: muted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (song.snippet.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        song.snippet,
                        style: TextStyle(
                          fontSize: 13,
                          color: context.mutedText,
                          fontStyle: FontStyle.italic,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              if (inLibrary)
                TextButton.icon(
                  onPressed: onOpenInLibrary,
                  icon: Icon(Icons.check_circle_outline, size: 18, color: ink),
                  label: Text(
                    strings.inYourLibrary,
                    style: TextStyle(fontSize: 12, color: ink),
                  ),
                )
              else
                IconButton(
                  tooltip: strings.addToMyLibrary,
                  onPressed: onAdd,
                  icon: Icon(Icons.add_circle_outline, color: ink),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
