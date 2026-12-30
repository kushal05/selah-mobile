import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/navigation/routes.dart';
import '../../../../core/sync/providers/sync_providers.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/selectable_chip.dart';
import '../../domain/models/bible_version_info.dart';
import '../../domain/models/bible_highlight_entity.dart';
import '../../domain/services/verse_selection.dart';
import '../../domain/services/verse_spans.dart';
import '../../../../core/theme/theme_colors.dart';
import '../providers/bible_chapter_providers.dart';
import '../providers/verse_tag_providers.dart';
import '../providers/bible_providers.dart';
import '../providers/bible_reader_preferences.dart';
import '../widgets/add_verse_to_note_sheet.dart';
import '../widgets/chapter_verse_list.dart';
import '../widgets/chapter_picker_sheet.dart';
import '../widgets/flowing_chapter_text.dart';
import '../widgets/reader_settings_sheet.dart';
import '../widgets/verse_selection_panel.dart';
import '../widgets/translation_selector.dart';
import '../../../notes/domain/models/editor_block.dart';
import '../../../notes/domain/models/editor_document.dart';
import '../../../notes/domain/models/note.dart';
import '../../../notes/domain/services/bible_verse_block.dart';
import '../../../notes/presentation/providers/database_provider.dart';
import '../../../../l10n/l10n.dart';
import '../../../reading_plans/domain/plan_schedule.dart';
import '../../../reading_plans/domain/plan_state.dart';
import '../../../reading_plans/presentation/providers/reading_plan_providers.dart';
import '../../../reading_plans/presentation/widgets/plan_reading_footer.dart';
import '../../../verse_lists/presentation/widgets/add_to_list_sheet.dart';

/// Full chapter reading screen with highlight support and a compare view.
///
/// Features:
/// - Displays all verses of a chapter
/// - Long-press to highlight with color + note
/// - Compare versions: pick versions along the top and each verse shows them
///   one after another
/// - Previous/next chapter navigation
class BibleChapterScreen extends ConsumerStatefulWidget {
  final int bookId;
  final int chapter;
  final String initialTranslation;
  final int? scrollToVerse;

  /// Set when this chapter was opened as a reading of a plan.
  final PlanReadingRef? planReading;

  const BibleChapterScreen({
    super.key,
    required this.bookId,
    required this.chapter,
    required this.initialTranslation,
    this.scrollToVerse,
    this.planReading,
  });

  /// The reader for a chapter link. Keyed by the link: following another one
  /// while a chapter is open must open it, not leave the old chapter there.
  factory BibleChapterScreen.fromLink(Uri link) {
    final query = link.queryParameters;
    return BibleChapterScreen(
      key: ValueKey(link.toString()),
      bookId: int.parse(query['bookId']!),
      chapter: int.parse(query['chapter']!),
      initialTranslation: query['translation'] ?? 'KJV',
      scrollToVerse: int.tryParse(query['verse'] ?? ''),
      planReading: planReadingFromQuery(query),
    );
  }

  @override
  ConsumerState<BibleChapterScreen> createState() =>
      _BibleChapterScreenState();
}

class _BibleChapterScreenState extends ConsumerState<BibleChapterScreen> {
  late int _bookId;
  late int _chapter;
  late String _primaryTranslation;

  /// A verse to scroll to when the reader opens. Used once: moving to another
  /// chapter, or switching views, must not scroll to it again.
  int? _scrollToVerse;

  late PlanReadingRef? _planReading = widget.planReading;

  /// Compare view: several versions of each verse, one after another.
  bool _isComparing = false;

  /// The versions being compared, in the order they are shown.
  List<String> _compared = [];

  /// Verse numbers the user has selected; the panel acts on these.
  final Set<int> _selected = {};

  final _primaryScrollController = ScrollController();

  /// Bible tab accent colour.
  static const _bibleGreen = AppTheme.bibleGreen;

  @override
  void initState() {
    super.initState();
    _bookId = widget.bookId;
    _chapter = widget.chapter;
    _primaryTranslation = widget.initialTranslation;
    _scrollToVerse = widget.scrollToVerse;

    // Versions can be removed while this chapter stays open underneath.
    ref.listenManual(bibleTranslationsProvider,
        (_, installed) => _followInstalledVersions(installed),
        fireImmediately: true);

    // Log initial chapter view to reading history
    _logBibleReference();
  }

  @override
  void dispose() {
    _primaryScrollController.dispose();
    super.dispose();
  }

  // ── History logging ──────────────────────────────────────────────────

  void _logBibleReference() {
    try {
      final book = ref.read(bibleRepositoryProvider).getBookById(_bookId);
      final bookName = book?.name ?? 'Book $_bookId';
      final userId = ref.read(currentUserIdProvider);
      if (userId == 'default-user-id') return; // Not yet authenticated
      ref.read(bibleReferenceHistoryRepositoryProvider).logReference(
            userId: userId,
            book: bookName,
            chapter: _chapter,
            verseStart: _scrollToVerse,
            translation: _primaryTranslation,
          ).then((_) {}, onError: (_) {}); // Best-effort — never block UI
    } catch (_) {
      // Best-effort logging — never propagate errors
    }
  }

  // ── Chapter navigation ───────────────────────────────────────────────

  void _navigateToChapter(int bookId, int chapter, {int? verse}) {
    setState(() {
      _bookId = bookId;
      _chapter = chapter;
      _selected.clear();
      _scrollToVerse = verse;
      _followPlan();
    });
    // Reset scroll positions
    if (_primaryScrollController.hasClients) {
      _primaryScrollController.jumpTo(0);
    }
    // Log navigated chapter to reading history
    _logBibleReference();
  }

  /// On another chapter of the same plan day, that reading is the one to mark:
  /// the arrows are as good a way through the day as the button.
  void _followPlan() {
    final reading = _planReading;
    if (reading == null) return;
    final state = ref.read(planStateProvider(reading.planId));
    final day = reading.key.day;
    if (state == null || day < 1 || day > state.schedule.length) return;
    bool isHere(PlanReading? r) => r?.isIn(_bookId, _chapter) ?? false;
    if (isHere(
        state.schedule.days[day - 1].elementAtOrNull(reading.key.index))) {
      return;
    }
    for (final key in state.readingsOf(day)) {
      if (isHere(state.reading(key))) {
        _planReading = (planId: reading.planId, key: key);
        return;
      }
    }
  }

  /// Opens the chapter picker from the title; on a result, jumps there.
  Future<void> _openChapterPicker(ThemeData theme) async {
    final choice = await showChapterPicker(
      context,
      theme: theme,
      bookId: _bookId,
      chapter: _chapter,
    );
    if (choice == null || !mounted) return;
    _navigateToChapter(choice.bookId, choice.chapter);
  }

  void _goToPreviousChapter() {
    final chapters = ref.read(bibleChaptersProvider(
      (bookId: _bookId, translation: _primaryTranslation),
    ));
    final currentIndex = chapters.indexOf(_chapter);
    if (currentIndex > 0) {
      _navigateToChapter(_bookId, chapters[currentIndex - 1]);
    } else {
      // Go to previous book's last chapter
      final books = ref.read(bibleBooksProvider);
      final bookIndex = books.indexWhere((b) => b.id == _bookId);
      if (bookIndex > 0) {
        final prevBook = books[bookIndex - 1];
        final prevChapters = ref.read(bibleChaptersProvider(
          (bookId: prevBook.id, translation: _primaryTranslation),
        ));
        if (prevChapters.isNotEmpty) {
          _navigateToChapter(prevBook.id, prevChapters.last);
        }
      }
    }
  }

  void _goToNextChapter() {
    final chapters = ref.read(bibleChaptersProvider(
      (bookId: _bookId, translation: _primaryTranslation),
    ));
    final currentIndex = chapters.indexOf(_chapter);
    if (currentIndex < chapters.length - 1) {
      _navigateToChapter(_bookId, chapters[currentIndex + 1]);
    } else {
      // Go to next book's first chapter
      final books = ref.read(bibleBooksProvider);
      final bookIndex = books.indexWhere((b) => b.id == _bookId);
      if (bookIndex < books.length - 1) {
        final nextBook = books[bookIndex + 1];
        final nextChapters = ref.read(bibleChaptersProvider(
          (bookId: nextBook.id, translation: _primaryTranslation),
        ));
        if (nextChapters.isNotEmpty) {
          _navigateToChapter(nextBook.id, nextChapters.first);
        }
      }
    }
  }

  // ── Versions ─────────────────────────────────────────────────────────

  /// The versions installed when last looked at, while there were any.
  List<String> _installed = const [];

  /// Stops using versions that were removed, and fits the selection to those
  /// left: otherwise a verse only the removed one had stays selected, and would
  /// be saved with no text. A version added can matter too, by showing that a
  /// merged last row covers more verses than was known.
  void _followInstalledVersions(List<String> installed) {
    if (installed.isEmpty) {
      // While the Bible database is closed this says nothing.
      if (ref.read(bibleDatabaseServiceProvider).isOpen) _clearSelection();
      return;
    }
    final removed = {..._installed}.difference({...installed});
    _installed = installed;
    if (_selected.isEmpty &&
        !removed.contains(_primaryTranslation) &&
        !_compared.any(removed.contains)) {
      return;
    }
    setState(() {
      if (removed.contains(_primaryTranslation)) {
        final preferred = ref.read(defaultBibleVersionProvider).toLowerCase();
        _primaryTranslation = installed.firstWhere(
          (c) => c.toLowerCase() == preferred,
          orElse: () => installed.first,
        );
      }
      _compared = [
        for (final c in _compared)
          if (!removed.contains(c)) c,
      ];
      if (_compared.isEmpty) _isComparing = false;
      _fitSelection();
    });
  }

  /// Opens the versions screen. If the user picks a different default there,
  /// the reader switches to it on the way back. Only a change made on that
  /// screen counts, so a chapter opened in another version (from a note's
  /// verse, say) is not switched just because the default finished loading.
  Future<void> _openVersions() async {
    final before = ref.read(defaultBibleVersionProvider);
    await context.push(Routes.bibleVersions);
    if (!mounted) return;
    final chosen = ref.read(defaultBibleVersionProvider);
    if (chosen == before) return;
    final translations = ref.read(bibleTranslationsProvider);
    final match = translations
        .where((t) => t.toLowerCase() == chosen.toLowerCase())
        .firstOrNull;
    if (match == null) return; // chosen but not downloaded
    setState(() {
      _primaryTranslation = match;
      _selected.clear();
      // Comparing: the chosen version leads, the rest follow.
      if (_isComparing) {
        _compared = [
          match,
          ..._compared.where((c) => c != match && translations.contains(c)),
        ];
      }
    });
  }

  // ── Compare ──────────────────────────────────────────────────────────

  /// Turns the compare view on or off. Turning it on starts with the version
  /// being read and one other.
  void _toggleCompare(List<String> translations) {
    setState(() {
      _isComparing = !_isComparing;
      _scrollToVerse = null;
      if (_isComparing) {
        final other = translations.firstWhere(
          (t) => t != _primaryTranslation,
          orElse: () => _primaryTranslation,
        );
        _compared = [
          _primaryTranslation,
          if (other != _primaryTranslation) other,
        ];
      }
      _fitSelection();
    });
  }

  /// Adds a version to the comparison (at the end), or takes it out. One always
  /// stays.
  void _toggleComparedVersion(String code) {
    setState(() {
      if (_compared.contains(code)) {
        if (_compared.length > 1) _compared = [..._compared]..remove(code);
      } else {
        _compared = [..._compared, code];
      }
      _fitSelection();
    });
  }

  /// The chapter as passages, each with every version's wording. Verses are
  /// compared one by one, except where a version runs several together (The
  /// Message, TLB, GNT...) or the reader selected several: those are read, and
  /// compared, as one.
  List<ComparePassage> _passages(
    List<String> versions,
    Set<int> selected,
    T Function<T>(ProviderListenable<T> provider) read,
  ) {
    return buildPassages(
      versions: [
        for (final code in versions)
          read(bibleVerseSpansProvider(
              (bookId: _bookId, chapter: _chapter, translation: code))),
      ],
      // A lone version needs no name over its text.
      labels: [
        for (final code in versions)
          versions.length > 1 ? bibleVersionDisplayName(code) : null,
      ],
      selected: selected,
    );
  }

  /// Fits the selection to the versions now shown. A verse none of them has is
  /// no longer on the page; one that a version runs together with others brings
  /// those along, as tapping it would, so that the reference saved is always
  /// the reference of the text saved.
  void _fitSelection() {
    if (_selected.isEmpty) return;
    final Iterable<List<int>> rows = _isComparing
        ? _passages(_compared, const {}, ref.read).map((p) => p.verses)
        : ref
            .read(bibleVerseSpansProvider((
              bookId: _bookId,
              chapter: _chapter,
              translation: _primaryTranslation,
            )))
            .map((s) => s.verses);
    final fitted = {
      for (final verses in rows)
        if (verses.any(_selected.contains)) ...verses,
    };
    _selected
      ..clear()
      ..addAll(fitted);
  }

  // ── Selection and highlights ─────────────────────────────────────────

  /// Selects all of [verses], or clears them if they are all selected already.
  /// Usually one verse; several where a version runs them together or the
  /// compare view shows them as one passage — read as one, so chosen as one.
  void _toggleVerses(List<int> verses) {
    setState(() {
      if (verses.every(_selected.contains)) {
        _selected.removeAll(verses);
      } else {
        _selected.addAll(verses);
      }
    });
  }

  void _clearSelection() {
    if (_selected.isEmpty) return;
    setState(_selected.clear);
  }

  /// "Genesis 1:4–6".
  String _reference(String bookName, Iterable<int> verses) =>
      '$bookName $_chapter:${formatVerses(verses)}';

  /// The selected verses' text, in order, as one passage, the version it is from
  /// and the verses it holds: not all that are selected, if that version lacks
  /// some.
  ///
  /// Comparing, that is the version that has most of them, the first shown if
  /// several do: NIV has no Matthew 17:21, and saving that verse with NIV first
  /// saved no text at all.
  ({String text, String version, Set<int> verses}) _selectionSource(
    List<VerseSpan> spans,
    List<ComparePassage>? passages,
    List<String> compared,
  ) {
    ({String text, String version, Set<int> verses}) from(
        List<VerseSpan> spans, String code) {
      final chosen = [
        for (final s in spans)
          if (_selected.any(s.covers)) s,
      ];
      return (
        text: chosen.map((s) => s.text).join(' '),
        version: code,
        verses: {for (final s in chosen) ...s.verses},
      );
    }

    // The selection is always one passage: see buildPassages.
    final passage =
        passages?.where((p) => p.verses.any(_selected.contains)).firstOrNull;
    if (passage == null) return from(spans, _primaryTranslation);
    var best = 0;
    var most = -1;
    for (final (i, v) in passage.versions.indexed) {
      final has = _selected.where((n) => v.spans.any((s) => s.covers(n))).length;
      if (has > most) (best, most) = (i, has);
    }
    return from(passage.versions[best].spans, compared[best]);
  }

  /// Highlight writes run one after another. A second tap while one is still
  /// saving would otherwise be planned from the same stale list and write two
  /// updates at the same version.
  Future<void> _highlightQueue = Future.value();

  /// Makes every selected verse [color] (or clears them when it is null),
  /// leaving every other verse as it was. The selection stays, so a colour can
  /// be changed again.
  Future<void> _applyHighlight(HighlightColor? color) {
    final verses = {..._selected};
    final messenger = ScaffoldMessenger.of(context);
    final t = l10n(context);
    final repo = ref.read(bibleHighlightRepositoryProvider);
    final notes = ref.read(bibleVerseNoteRepositoryProvider);
    final bookId = _bookId;
    final chapter = _chapter;

    return _highlightQueue = _highlightQueue.then((_) async {
      try {
        // Read what is stored now, not what the screen last drew.
        final stored = await repo.getHighlightsForChapter(
            bookId: bookId, chapter: chapter);
        final plan =
            planHighlight(existing: stored, selected: verses, color: color);
        if (plan.isEmpty) return;
        await repo.applyPlan(plan,
            bookId: bookId, chapter: chapter, notes: notes);
      } catch (_) {
        messenger.showSnackBar(SnackBar(
          content: Text(color == null
              ? t.couldNotRemoveHighlight
              : t.couldNotSaveHighlight),
          behavior: SnackBarBehavior.floating,
        ));
      }
    });
  }

  Future<void> _saveAsPromise(String reference, String verseText) async {
    try {
      final userId = ref.read(currentUserIdProvider);
      await ref.read(promiseRepositoryProvider).createPromise(
            userId: userId,
            reference: reference,
            content: verseText,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n(context).savedReferenceAsPromise(reference)),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n(context).couldNotSavePromise),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  /// "Add to notes": asks where, then puts the verse in the body of a new note
  /// or at the end of an existing one. Not in the title.
  Future<void> _addVerseToNote(String bookName, String version,
      Set<int> verses, ThemeData theme) async {
    final target = await AddVerseToNoteSheet.show(context, theme: theme);
    if (target == null || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    final t = l10n(context);
    final repo = ref.read(notesRepositoryProvider);
    final block = buildBibleVerseBlock(
      book: bookName,
      chapter: _chapter,
      verses: ([...verses]..sort()),
      version: version,
    );

    try {
      final chosen = target.note;
      if (chosen == null) {
        final note = Note.create(
          id: const Uuid().v4(),
          document: EditorDocument(
            blocks: [block, EditorBlock.paragraph()],
          ),
        );
        await repo.createNote(note);
        router.push(Routes.noteEditFor(note.id));
      } else {
        // Re-read: the list the user picked from may be a moment old.
        final current = await repo.getNoteById(chosen.id);
        if (current == null) throw StateError('note ${chosen.id} is gone');
        await repo.updateNote(current.copyWith(
          document: appendBlockAtEnd(current.document, block),
        ));
        messenger.showSnackBar(SnackBar(
          content: Text(t.addedVerseToNote(current.displayTitle)),
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (_) {
      messenger.showSnackBar(SnackBar(
        content: Text(t.couldNotAddVerseToNote),
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  // ── Tags ─────────────────────────────────────────────────────────────

  /// Opens the notes carrying [tagId].
  void _openNotesWithTag(String tagId) {
    context.push('${Routes.notesHome}?tagId=$tagId');
  }

  // ── Build ────────────────────────────────────────────────────────────

  /// "Mark as read" under a plan's reading. It hides itself on any chapter but
  /// that one.
  Widget? _planFooter() {
    final reading = _planReading;
    if (reading == null) return null;
    return PlanReadingFooter(
      reading: reading,
      bookId: _bookId,
      chapter: _chapter,
      onNext: (next, at) {
        _planReading = next;
        _navigateToChapter(at.bookId, at.chapter, verse: at.from);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final parentTheme = Theme.of(context);
    final book = ref.watch(bibleRepositoryProvider).getBookById(_bookId);
    final bookName = book?.name ?? 'Book $_bookId';
    final translations = ref.watch(bibleTranslationsProvider);
    final verseTags = ref.watch(
      chapterVerseTagsProvider((bookId: _bookId, chapter: _chapter)),
    );
    final highlightsAsync = ref.watch(
      chapterHighlightsProvider((bookId: _bookId, chapter: _chapter)),
    );
    // A failed read renders every verse unhighlighted, which does not look
    // like a failure — it looks like the highlights are gone. Say so instead.
    final highlightsFailed = highlightsAsync.hasError;
    final highlights = highlightsAsync.valueOrNull ?? [];

    // Comparing: the versions chosen, in order, that are still installed. The
    // first drives the list; the others are laid under each verse.
    final compared = [
      for (final c in _compared)
        if (translations.contains(c)) c,
    ];
    final comparing = _isComparing && compared.isNotEmpty;
    final listVersion = comparing ? compared.first : _primaryTranslation;
    final verses = ref.watch(bibleVersesProvider(
      (bookId: _bookId, chapter: _chapter, translation: listVersion),
    ));
    final spans = ref.watch(bibleVerseSpansProvider(
      (bookId: _bookId, chapter: _chapter, translation: listVersion),
    ));
    final passages =
        comparing ? _passages(compared, _selected, ref.watch) : null;

    final autoTheme = parentTheme.copyWith(
      colorScheme: parentTheme.colorScheme.copyWith(
        primary: _bibleGreen,
        onPrimary: AppTheme.onAccent(_bibleGreen),
        // Brightness-aware: the light pair was applied in both themes, so the
        // translation pill came out a light green chip on a near-black bar.
        secondaryContainer: AppTheme.bibleSurfaceFor(parentTheme.brightness),
        onSecondaryContainer: AppTheme.bibleInkFor(parentTheme.brightness),
      ),
    );

    // The reader's own page colours (sepia, night...), or the app's theme.
    final theme = ref.watch(readerThemeProvider).apply(autoTheme);

    final canCompare = translations.length > 1;
    final selecting = _selected.isNotEmpty;
    // The panel can grow to 60% of the screen; keep the text scrollable above it.
    final panelRoom = MediaQuery.sizeOf(context).height * 0.6 + 24;

    return Theme(
      data: theme,
      child: PopScope(
        // Back clears a selection before it leaves the chapter.
        canPop: !selecting,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _clearSelection();
        },
        child: Scaffold(
          appBar: AppBar(
            backgroundColor: theme.scaffoldBackgroundColor,
            elevation: 0,
            titleSpacing: 12,
            // The chapter as a pill: tap to choose another. One line, the book
            // name shrinking before the chapter number does, so the chapter is
            // never the part that gets cut off.
            title: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Material(
                color: theme.colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(20),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => _openChapterPicker(theme),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 7, 6, 7),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            bookName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            softWrap: false,
                            style: AppTheme.bodyBase.copyWith(
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.onSecondaryContainer,
                            ),
                          ),
                        ),
                        Text(
                          ' $_chapter',
                          maxLines: 1,
                          style: AppTheme.bodyBase.copyWith(
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onSecondaryContainer,
                          ),
                        ),
                        Icon(Icons.expand_more,
                            size: 18,
                            color: theme.colorScheme.onSecondaryContainer),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            actions: [
              // Version pill: tap opens the downloader, long-press switches.
              if (!comparing)
                TranslationSelector(
                  currentTranslation: _primaryTranslation,
                  availableTranslations: translations,
                  onChanged: (t) => setState(() {
                    _primaryTranslation = t;
                    _selected.clear();
                  }),
                  onManage: _openVersions,
                ),
              IconButton(
                tooltip: l10n(context).readingSettings,
                icon: const Icon(Icons.text_fields_rounded),
                visualDensity: VisualDensity.compact,
                onPressed: () => showReaderSettingsSheet(context),
              ),
              // Compare and version management share one menu, to leave the
              // chapter pill the width it needs at 360dp.
              PopupMenuButton<String>(
                tooltip: l10n(context).moreOptions,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                onSelected: (v) {
                  switch (v) {
                    case 'compare':
                      _toggleCompare(translations);
                    case 'versions':
                      _openVersions();
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'compare',
                    enabled: canCompare,
                    child: Text(comparing
                        ? l10n(context).singleVersion
                        : l10n(context).compareVersions),
                  ),
                  PopupMenuItem(
                    value: 'versions',
                    child: Text(l10n(context).bibleVersions),
                  ),
                ],
              ),
            ],
          ),
          body: Stack(
            children: [
              Positioned.fill(
                child: Column(
                  children: [
                    if (highlightsFailed)
                      Material(
                        color: AppTheme.warning.withValues(alpha: 0.12),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: AppTheme.spacing16,
                              vertical: AppTheme.spacing8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  l10n(context).highlightsCouldntBeLoaded,
                                  style: AppTheme.caption
                                      .copyWith(color: context.warningText),
                                ),
                              ),
                              TextButton(
                                onPressed: () => ref.invalidate(
                                  chapterHighlightsProvider(
                                      (bookId: _bookId, chapter: _chapter)),
                                ),
                                style: TextButton.styleFrom(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 8),
                                  minimumSize: const Size(0, 32),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: Text(l10n(context).retry),
                              ),
                            ],
                          ),
                        ),
                      ),
                    // Compare view: pick the versions here, and they are laid
                    // out one after another under each verse.
                    if (comparing)
                      _CompareVersionsBar(
                        available: translations,
                        selected: compared,
                        onToggle: _toggleComparedVersion,
                      ),
                    Expanded(
                      child: comparing
                          ? ChapterVerseList(
                              verses: verses,
                              highlights: highlights,
                              selected: _selected,
                              verseTags: verseTags,
                              onTagTap: _openNotesWithTag,
                              scrollController: _primaryScrollController,
                              scrollToVerse: _scrollToVerse,
                              passages: passages,
                              bookId: _bookId,
                              chapter: _chapter,
                              bottomInset: selecting
                                  ? panelRoom
                                  : _planReading == null
                                      ? 12
                                      : 96,
                              footer: _planFooter(),
                              onPassageTap: (p) => _toggleVerses(p.verses),
                            )
                          : FlowingChapterText(
                              bookId: _bookId,
                              chapter: _chapter,
                              spans: spans,
                              highlights: highlights,
                              selected: _selected,
                              verseTags: verseTags,
                              onTagTap: _openNotesWithTag,
                              scrollController: _primaryScrollController,
                              scrollToVerse: _scrollToVerse,
                              bottomInset: selecting ? panelRoom : 96,
                              footer: _planFooter(),
                              onVerseTap: (s) => _toggleVerses(s.verses),
                            ),
                    ),
                  ],
                ),
              ),
              if (!selecting) ...[
                // Floating prev/next navigation
                Positioned(
                  left: AppTheme.spacing16,
                  bottom: AppTheme.spacing24,
                  child: _NavButton(
                    heroTag: 'prev_chapter',
                    icon: Icons.chevron_left,
                    onPressed: _goToPreviousChapter,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                Positioned(
                  right: AppTheme.spacing16,
                  bottom: AppTheme.spacing24,
                  child: _NavButton(
                    heroTag: 'next_chapter',
                    icon: Icons.chevron_right,
                    onPressed: _goToNextChapter,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ],
              if (selecting)
                // With a top, so that the panel knows how much room there is
                // above the keyboard and scrolls within it.
                Positioned(
                  top: 0,
                  left: 10,
                  right: 10,
                  bottom: 10 + MediaQuery.paddingOf(context).bottom,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: VerseSelectionPanel(
                    reference: _reference(bookName, _selected),
                    bookId: _bookId,
                    chapter: _chapter,
                    selected: {..._selected},
                    highlights: highlights,
                    onColor: _applyHighlight,
                    onRemoveHighlight: () => _applyHighlight(null),
                    onClose: _clearSelection,
                    onSaveAsPromise: () {
                      final from = _selectionSource(spans, passages, compared);
                      _saveAsPromise(
                          _reference(bookName, from.verses), from.text);
                    },
                    onAddToNotes: () {
                      final from = _selectionSource(spans, passages, compared);
                      _addVerseToNote(
                          bookName, from.version, from.verses, theme);
                    },
                    onAddToList: () {
                      final from = _selectionSource(spans, passages, compared);
                      addVerseToList(context, ref, (
                        reference: _reference(bookName, from.verses),
                        content: from.text,
                        translation: from.version,
                        promiseId: null,
                      ));
                    },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  final String heroTag;
  final IconData icon;
  final VoidCallback onPressed;
  final Color color;

  const _NavButton({
    required this.heroTag,
    required this.icon,
    required this.onPressed,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color.withValues(alpha: 0.15)),
          ),
          child: Icon(icon, size: 20, color: color.withValues(alpha: 0.5)),
        ),
      ),
    );
  }
}

/// The versions to compare, as chips along the top: tap to add one to the
/// comparison (it goes at the end) or to take it out. One always stays.
class _CompareVersionsBar extends StatelessWidget {
  final List<String> available;
  final List<String> selected;
  final ValueChanged<String> onToggle;

  const _CompareVersionsBar({
    required this.available,
    required this.selected,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: l10n(context).versionsToCompare,
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: theme.scaffoldBackgroundColor,
          border: Border(
            bottom: BorderSide(
              color: theme.colorScheme.outlineVariant,
              width: 0.5,
            ),
          ),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(
              horizontal: AppTheme.spacing16, vertical: AppTheme.spacing8),
          child: Row(
            children: [
              for (final code in available)
                Padding(
                  padding: const EdgeInsets.only(right: AppTheme.spacing8),
                  child: SelectableChip(
                    label: bibleVersionDisplayName(code),
                    accent: AppTheme.emerald,
                    isSelected: selected.contains(code),
                    onTap: () => onToggle(code),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
