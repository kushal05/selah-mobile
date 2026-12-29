import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/sync/providers/sync_providers.dart';

import '../../../../core/providers/reading_preferences.dart';
import '../../domain/models/bible_highlight_entity.dart';
import '../../domain/models/bible_verse_entity.dart';
import '../../domain/services/verse_spans.dart';
import '../providers/bible_chapter_providers.dart';
import '../../../../core/providers/motion_preferences.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../l10n/l10n.dart';

/// Displays all verses of a Bible chapter in a scrollable list.
///
/// Renders highlight backgrounds and supports long-press for highlight creation.
/// In the compare view it shows [passages] instead: verses read together, with
/// every version's wording of them one after another.
class ChapterVerseList extends StatefulWidget {
  final List<BibleVerseEntity> verses;
  final List<BibleHighlightEntity> highlights;
  final ScrollController scrollController;
  final void Function(BibleVerseEntity verse)? onVerseLongPress;
  final void Function(BibleVerseEntity verse)? onVerseTap;
  final int? scrollToVerse;

  /// Verses the user has selected, drawn with a tint.
  final Set<int> selected;

  /// Room under the last verse, for the selection panel.
  final double bottomInset;

  /// Tags your notes have put on these verses, by verse number.
  final Map<int, Set<String>> verseTags;

  /// Opens the notes carrying [tagId].
  final void Function(String tagId)? onTagTap;

  /// Compare view: what to show in place of [verses], one row per passage.
  final List<ComparePassage>? passages;

  /// The chapter shown, for its note markers. Taken from [verses] when not
  /// given; the compare view gives it, as its first version may have no verses
  /// here while the others do.
  final int? bookId;
  final int? chapter;

  /// Shown after the last verse.
  final Widget? footer;

  /// Compare view: a passage was tapped (or long-pressed).
  final void Function(ComparePassage passage)? onPassageTap;

  const ChapterVerseList({
    super.key,
    required this.verses,
    required this.highlights,
    required this.scrollController,
    this.onVerseLongPress,
    this.onVerseTap,
    this.scrollToVerse,
    this.selected = const {},
    this.bottomInset = 12,
    this.verseTags = const {},
    this.onTagTap,
    this.passages,
    this.bookId,
    this.chapter,
    this.onPassageTap,
    this.footer,
  });

  @override
  State<ChapterVerseList> createState() => _ChapterVerseListState();
}

class _ChapterVerseListState extends State<ChapterVerseList> {
  int? _flashingVerse;
  final Map<int, GlobalKey> _verseKeys = {};

  @override
  void initState() {
    super.initState();
    if (widget.scrollToVerse != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToAndFlash(widget.scrollToVerse!);
      });
    }
  }

  @override
  void didUpdateWidget(ChapterVerseList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.scrollToVerse != oldWidget.scrollToVerse &&
        widget.scrollToVerse != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToAndFlash(widget.scrollToVerse!);
      });
    }
  }

  /// The rows to draw: [ChapterVerseList.passages], or each verse on its own.
  List<ComparePassage> get _passages =>
      widget.passages ??
      [
        for (final v in widget.verses)
          ComparePassage([v.verse], [
            PassageVersion(null, [VerseSpan(v.verse, v.verse, v.text)]),
          ]),
      ];

  void _scrollToAndFlash(int verseNumber) {
    // A row is keyed by its first verse; the verse may sit inside one.
    final row = _passages
        .where((p) => p.verses.contains(verseNumber))
        .firstOrNull
        ?.first;
    final key = row == null ? null : _verseKeys[row];
    if (key?.currentContext != null) {
      Scrollable.ensureVisible(
        key!.currentContext!,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
        alignment: 0.3,
      );
    }
    setState(() => _flashingVerse = verseNumber);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _flashingVerse = null);
    });
  }

  /// The highlight covering any of [verses], the earliest verse first.
  BibleHighlightEntity? _findHighlight(List<int> verses) {
    for (final v in verses) {
      for (final h in widget.highlights) {
        if (h.coversVerse(v)) return h;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final passages = _passages;
    if (passages.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n(context).noVersesAvailable,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
            if (widget.footer case final footer?)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: footer,
              ),
          ],
        ),
      );
    }

    return ListView.builder(
      controller: widget.scrollController,
      padding: EdgeInsets.fromLTRB(16, 12, 16, widget.bottomInset),
      itemCount: passages.length + (widget.footer == null ? 0 : 1),
      itemBuilder: (context, index) {
        if (index == passages.length) return widget.footer!;
        final passage = passages[index];
        final first = widget.verses.firstOrNull;

        // Ensure a key exists for scroll-to support
        _verseKeys.putIfAbsent(passage.first, () => GlobalKey());

        // In the plain list a row is one verse and the verse callbacks apply;
        // in the compare view a row is a passage.
        VoidCallback? tap(void Function(BibleVerseEntity)? onVerse) {
          if (widget.passages != null) {
            final onPassage = widget.onPassageTap;
            return onPassage == null ? null : () => onPassage(passage);
          }
          final verse = widget.verses
              .where((v) => v.verse == passage.first)
              .firstOrNull;
          return onVerse == null || verse == null
              ? null
              : () => onVerse(verse);
        }

        return _VerseRow(
          key: _verseKeys[passage.first],
          bookId: widget.bookId ?? first?.bookId,
          chapter: widget.chapter ?? first?.chapter,
          passage: passage,
          highlight: _findHighlight(passage.verses),
          isFlashing: passage.verses.contains(_flashingVerse),
          isSelected: passage.verses.any(widget.selected.contains),
          tagIds: {
            for (final v in passage.verses) ...?widget.verseTags[v],
          },
          onTagTap: widget.onTagTap,
          onTap: tap(widget.onVerseTap),
          onLongPress: tap(widget.onVerseLongPress),
        );
      },
    );
  }
}

/// A verse row — or, comparing, a passage row — with optional highlight
/// background.
class _VerseRow extends ConsumerWidget {
  final int? bookId;
  final int? chapter;
  final ComparePassage passage;
  final Set<String> tagIds;
  final void Function(String tagId)? onTagTap;
  final BibleHighlightEntity? highlight;
  final bool isFlashing;
  final bool isSelected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const _VerseRow({
    super.key,
    required this.bookId,
    required this.chapter,
    required this.passage,
    this.highlight,
    this.isFlashing = false,
    this.isSelected = false,
    this.onTap,
    this.onLongPress,
    this.tagIds = const {},
    this.onTagTap,
  });

  /// Tags on this verse, under it and to the right.
  ///
  /// Each one is its own tap target: the row's GestureDetector opens the
  /// highlight sheet and would otherwise swallow the tap.
  Widget _buildTags(BuildContext context, WidgetRef ref) {
    if (tagIds.isEmpty) return const SizedBox.shrink();

    final names = {
      for (final t in ref.watch(tagsStreamProvider).valueOrNull ?? const [])
        t.id: t.name,
    };
    // A tag whose name has not arrived is skipped rather than shown as an id.
    final shown = tagIds.where((id) => names[id] != null).toList()..sort();
    if (shown.isEmpty) return const SizedBox.shrink();

    // A highlight repaints the row in a pastel that the usual ink would
    // disappear into, so the tag follows the verse text's own colour there.
    final ink = highlight != null
        ? AppTheme.onHighlight
        : AppTheme.inkOnTintFor(
            AppTheme.brandPurple, Theme.of(context).brightness);

    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 2,
        children: [
          for (final id in shown)
            Semantics(
              button: onTagTap != null,
              label: names[id],
              child: GestureDetector(
                onTap: onTagTap == null ? null : () => onTagTap!(id),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.local_offer_outlined, size: 12, color: ink),
                    const SizedBox(width: 2),
                    // Capped and ellipsised. A span gets the line's
                    // remaining width, but its child does not inherit that
                    // bound — a long tag name still ran the row off the
                    // edge. Half the screen is always narrower than the
                    // paragraph, so a tag that needs more simply wraps to
                    // its own line and truncates there.
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width * 0.5,
                    ),
                    child: Text(
                      names[id]!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.tiny.copyWith(
                        color: ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// A version's name (when comparing) and its wording of the passage.
  ///
  /// A passage of several verses numbers each row inline — "1–2" where the
  /// version runs them together — since one number in the gutter cannot say
  /// where each verse begins.
  Widget _versionBlock(
    BuildContext context,
    double bodySize,
    double numberSize,
    PassageVersion version,
  ) {
    final theme = Theme.of(context);
    // A highlight paints a light pastel behind the verse in both themes, so the
    // text must go dark when one is present. Following colorScheme.onSurface
    // here would put near-white text on pale yellow in dark mode — 1.08:1,
    // unreadable.
    final ink = highlight != null
        ? AppTheme.onHighlight
        : theme.colorScheme.onSurface;
    final muted = highlight != null
        ? AppTheme.onHighlight
        : theme.colorScheme.onSurfaceVariant;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (version.label case final label?)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 1),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: muted,
              ),
            ),
          ),
        if (version.spans.isEmpty)
          Text(
            l10n(context).bibleVersionNotAvailable,
            style: TextStyle(
              fontSize: bodySize,
              height: 1.6,
              fontStyle: FontStyle.italic,
              color: muted,
            ),
          )
        else if (passage.verses.length == 1)
          Text(
            version.spans.single.text,
            style: TextStyle(fontSize: bodySize, height: 1.6, color: ink),
          )
        else
          Text.rich(
            TextSpan(children: [
              for (final (i, span) in version.spans.indexed) ...[
                TextSpan(
                  text: '${i == 0 ? '' : ' '}${span.label} ',
                  style: TextStyle(
                    fontSize: numberSize,
                    fontWeight: FontWeight.w600,
                    color: highlight != null
                        ? AppTheme.onHighlight
                        : theme.colorScheme.primary,
                  ),
                ),
                TextSpan(text: span.text),
              ],
            ]),
            style: TextStyle(fontSize: bodySize, height: 1.6, color: ink),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final bodySize = ref.watch(readingFontSizeProvider);
    final numberSize = ref.watch(verseNumberFontSizeProvider);
    final noted = bookId == null || chapter == null
        ? null
        : ref
            .watch(chapterNotedVersesProvider(
                (bookId: bookId!, chapter: chapter!)))
            .valueOrNull;
    final hasVerseNote = noted != null && passage.verses.any(noted.contains);
    // One verse keeps its number in the gutter; a passage numbers its verses
    // inline, in every version.
    final single = passage.verses.length == 1;

    Color? bgColor;
    if (highlight != null) {
      bgColor = highlight!.color.backgroundColor;
    } else if (isSelected) {
      bgColor = theme.colorScheme.primary.withAlpha(48);
    } else if (isFlashing) {
      bgColor = theme.colorScheme.primary.withAlpha(30);
    }

    return Semantics(
      button: true,
      child: GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: context.motion(const Duration(milliseconds: 300)),
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
        margin: const EdgeInsets.only(bottom: 2),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(6),
          // A highlighted verse that is also selected keeps its colour and
          // gets an outline, so the selection still shows.
          border: isSelected && highlight != null
              ? Border.all(color: AppTheme.onHighlight, width: 2)
              : null,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Verse number
            SizedBox(
              // Sized from the text, not a fixed 28px: a 3-digit verse number
              // at the largest reading size overflows a fixed gutter.
              width: numberSize * 2.2,
              child: Text(
                single ? '${passage.first}' : '',
                style: TextStyle(
                  fontSize: numberSize,
                  fontWeight: FontWeight.w600,
                  color: highlight != null
                      ? AppTheme.onHighlight
                      : theme.colorScheme.primary,
                  height: 1.8,
                ),
              ),
            ),
            // Verse text, with any tags under it at the right.
            //
            // Under, not beside: as a sibling in this Row the tags had no
            // width to share with the text, and two ordinary tag names on a
            // 320pt screen ran the row 222px off the edge. Below the verse
            // they are still at its end and still right-aligned, and they
            // wrap instead of overflowing.
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // The passage in each version being compared, one after
                  // another; just the one text when not comparing.
                  for (final (i, version) in passage.versions.indexed) ...[
                    if (i > 0) const SizedBox(height: 10),
                    _versionBlock(context, bodySize, numberSize, version),
                  ],
                  _buildTags(context, ref),
                ],
              ),
            ),
            // Note indicator: a note on the highlight, or any note written on
            // this verse from its sheet.
            if ((highlight != null && highlight!.hasNote) || hasVerseNote)
              Padding(
                padding: const EdgeInsets.only(left: 4, top: 4),
                child: Icon(
                  Icons.sticky_note_2_outlined,
                  size: 14,
                  // The dark ink belongs on a highlight's pastel only; on the
                  // plain page in the dark theme it was dark on dark.
                  color: highlight != null
                      ? AppTheme.onHighlight
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),

          ],
        ),
      ),
    ),
    );
  }
}
