import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/reading_preferences.dart';
import '../../../../core/sync/providers/sync_providers.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../l10n/l10n.dart';
import '../../data/bible_paragraph_data.dart';
import '../../domain/models/bible_highlight_entity.dart';
import '../../domain/services/verse_spans.dart';
import '../providers/bible_chapter_providers.dart';
import '../providers/bible_reader_preferences.dart';

/// A chapter set as a page of text: the verses run on one after another with a
/// small raised number in front of each, instead of one row per verse.
///
/// Tapping a verse selects it (and unselects it again). Highlights are a
/// background on the verse's own words, a note is marked by a small icon after
/// the verse, and a tag by its name, which opens the notes carrying it.
class FlowingChapterText extends ConsumerStatefulWidget {
  final int bookId;
  final int chapter;

  /// The version's rows. One that runs verses together is numbered "1–2", and
  /// is selected and marked as a whole.
  final List<VerseSpan> spans;
  final List<BibleHighlightEntity> highlights;
  final Set<int> selected;
  final ScrollController scrollController;
  final int? scrollToVerse;

  /// Shown after the last verse.
  final Widget? footer;

  /// Room under the text, for the selection panel that may cover it.
  final double bottomInset;

  /// Tags your notes have put on these verses, by verse number.
  final Map<int, Set<String>> verseTags;
  final void Function(String tagId)? onTagTap;
  final void Function(VerseSpan span) onVerseTap;

  const FlowingChapterText({
    super.key,
    required this.bookId,
    required this.chapter,
    required this.spans,
    required this.highlights,
    required this.selected,
    required this.scrollController,
    required this.onVerseTap,
    this.scrollToVerse,
    this.bottomInset = 96,
    this.footer,
    this.verseTags = const {},
    this.onTagTap,
  });

  @override
  ConsumerState<FlowingChapterText> createState() => _FlowingChapterTextState();
}

class _FlowingChapterTextState extends ConsumerState<FlowingChapterText> {
  /// One key per paragraph, by its first verse, for scrolling to a verse in it.
  final _blockKeys = <int, GlobalKey>{};

  /// One recogniser per verse (and per tag on it), kept between builds. They
  /// were disposed and rebuilt on every build, so a rebuild in the middle of a
  /// tap (a stream update, the flash timer) cancelled that tap.
  final _recognizers = <String, TapGestureRecognizer>{};

  TapGestureRecognizer _tap(String key, VoidCallback onTap) =>
      (_recognizers[key] ??= TapGestureRecognizer())..onTap = onTap;

  /// The embedded widgets (verse numbers, note markers), kept between builds.
  /// The text compares them by identity: a new one, however alike, makes it lay
  /// the whole chapter out again. So nothing that changes while reading may be
  /// baked into one; the selection reaches a number through [_Selection].
  final _embedded = <Object, WidgetSpan>{};
  Object? _embeddedStyle;

  void _tapStart(int start) {
    final span = widget.spans.where((s) => s.start == start).firstOrNull;
    if (span != null) widget.onVerseTap(span);
  }

  /// Where each verse starts, for scrolling to it: its paragraph (by first
  /// verse) and the offset in that paragraph's text.
  final _offsets = <int, ({int block, int at})>{};
  int? _flashingVerse;

  /// The verse still to scroll to. Kept until the chapter is laid out for good:
  /// opened from the lock screen, the app may still be opening the Bible or
  /// reading where the paragraphs fall.
  int? _target;

  @override
  void initState() {
    super.initState();
    _target = widget.scrollToVerse;
  }

  @override
  void didUpdateWidget(FlowingChapterText old) {
    super.didUpdateWidget(old);
    if (widget.scrollToVerse != old.scrollToVerse) {
      _target = widget.scrollToVerse;
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers.values) {
      r.dispose();
    }
    _recognizers.clear();
  }

  void _scrollToAndFlash(int verse) {
    if (!mounted) return;
    final offset = _offsets[verse];
    final block = _blockKeys[offset?.block]?.currentContext;
    final render = block?.findRenderObject();
    if (offset != null && render is RenderParagraph && mounted) {
      final caret =
          render.getOffsetForCaret(TextPosition(offset: offset.at), Rect.zero);
      final scrollable = Scrollable.maybeOf(block!);
      final viewport = scrollable?.context.findRenderObject();
      if (viewport is RenderBox) {
        final top = render.localToGlobal(Offset.zero, ancestor: viewport).dy;
        final target = widget.scrollController.offset +
            top +
            caret.dy -
            viewport.size.height * 0.3;
        widget.scrollController.animateTo(
          target.clamp(0.0, widget.scrollController.position.maxScrollExtent),
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        );
      }
    }
    setState(() => _flashingVerse = verse);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _flashingVerse = null);
    });
  }

  /// The highlight on any verse of [span], the earliest verse first.
  BibleHighlightEntity? _highlightFor(VerseSpan span) {
    for (var v = span.start; v <= span.end; v++) {
      for (final h in widget.highlights) {
        if (h.coversVerse(v)) return h;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bodySize = ref.watch(readingFontSizeProvider);
    final numberSize = ref.watch(verseNumberFontSizeProvider) * 0.78;
    final typeface = ref.watch(readerTypefaceProvider);
    final spacing = ref.watch(readerLineSpacingProvider);
    final showNumbers = ref.watch(readerShowVerseNumbersProvider);
    final noted = ref
            .watch(chapterNotedVersesProvider(
                (bookId: widget.bookId, chapter: widget.chapter)))
            .valueOrNull ??
        const <int>{};
    final tagNames = {
      for (final t in ref.watch(tagsStreamProvider).valueOrNull ?? const [])
        t.id: t.name,
    };

    _offsets.clear();

    // Where paragraphs open; one block until the data is read, and when it is missing.
    final paragraphs = ref.watch(bibleParagraphDataProvider);
    final target = _target;
    if (target != null && widget.spans.isNotEmpty && !paragraphs.isLoading) {
      _target = null;
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _scrollToAndFlash(target));
    }
    final paragraphStarts = (paragraphs.valueOrNull ?? BibleParagraphData.empty)
        .startsFor(widget.bookId, widget.chapter);

    final base = TextStyle(
      fontSize: bodySize,
      height: spacing.height,
      fontFamily: typeface.family,
      fontFamilyFallback: typeface.fallback,
      color: theme.colorScheme.onSurface,
    );

    // The number, the note marker and the tags sit between the verses, off
    // the highlight's pastel, so they keep the page's own colours. Only the
    // verse's words are painted on the highlight and go dark.
    final accent = theme.colorScheme.primary;
    final markerColor = theme.colorScheme.onSurfaceVariant;
    final embeddedStyle = (numberSize, accent, markerColor);
    if (_embeddedStyle != embeddedStyle) {
      _embedded.clear();
      _embeddedStyle = embeddedStyle;
    }

    // Each paragraph is a text of its own. Any change to a text, even one
    // verse's colour, makes the engine build all of it again, which for a whole
    // chapter was slow enough to feel when selecting a verse.
    final blocks = <({int first, List<InlineSpan> spans})>[];
    var spans = <InlineSpan>[];
    var at = 0; // plain-text offset: a WidgetSpan counts as one character

    for (final verse in widget.spans) {
      final n = verse.start;
      // A row of several verses belongs where its first verse does, but opens a
      // paragraph if one starts anywhere in it.
      if (blocks.isEmpty || verse.verses.any(paragraphStarts.contains)) {
        spans = [];
        at = 0;
        blocks.add((first: n, spans: spans));
      }
      final highlight = _highlightFor(verse);
      final isSelected = widget.selected.any(verse.covers);
      final flashing = _flashingVerse;
      final isFlashing = flashing != null && verse.covers(flashing);
      for (final v in verse.verses) {
        _offsets[v] = (block: blocks.last.first, at: at);
      }

      final tap = _tap('v$n', () => widget.onVerseTap(verse));
      // On a highlight the words are dark on a pastel, so the underline that
      // marks a selection (or a jump to the verse) is dark too: the accent
      // colour is a pale green on the dark pages and vanishes on the pastel.
      final marked = isSelected || (isFlashing && highlight != null);

      Color? background;
      if (highlight != null) {
        background = highlight.color.backgroundColor;
      } else if (isSelected || isFlashing) {
        background = theme.colorScheme.primary.withAlpha(isSelected ? 48 : 30);
      }
      // A highlight is a pastel in both themes, so its text goes dark.
      final ink = highlight != null ? AppTheme.onHighlight : null;

      if (showNumbers) {
        spans.add(_embedded[(n, verse.end)] ??= WidgetSpan(
          alignment: PlaceholderAlignment.top,
          child: _VerseNumber(
            start: n,
            end: verse.end,
            size: numberSize,
            color: accent,
            onTap: () => _tapStart(n),
          ),
        ));
        at += 1;
      }

      final text = '${verse.text} ';
      spans.add(TextSpan(
        text: text,
        recognizer: tap,
        style: TextStyle(
          color: ink,
          backgroundColor: background,
          decoration: marked ? TextDecoration.underline : null,
          decorationColor:
              highlight != null ? AppTheme.onHighlight : theme.colorScheme.primary,
          decorationThickness: 2,
        ),
      ));
      at += text.length;

      if (noted.any(verse.covers)) {
        spans.add(_embedded['note'] ??= WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Icon(
              Icons.sticky_note_2_outlined,
              size: 14,
              color: markerColor,
            ),
          ),
        ));
        at += 1;
      }

      final tags = {
        for (final v in verse.verses) ...?widget.verseTags[v],
      }
          .where((id) => tagNames[id] != null)
          .toList()
        ..sort();
      for (final id in tags) {
        final recognizer = _tap('t$n:$id', () => widget.onTagTap?.call(id));
        final label = '#${tagNames[id]} ';
        spans.add(TextSpan(
          text: label,
          recognizer: recognizer,
          semanticsLabel: tagNames[id],
          style: TextStyle(
            fontSize: bodySize * 0.72,
            fontWeight: FontWeight.w600,
            fontFamily: null,
            color: AppTheme.inkOnTintFor(
                AppTheme.brandPurple, theme.brightness),
          ),
        ));
        at += label.length;
      }
    }

    // Half a line of text, growing with the system text size as the text does.
    final paragraphGap =
        MediaQuery.textScalerOf(context).scale(bodySize * 0.5);

    return SingleChildScrollView(
      controller: widget.scrollController,
      padding: EdgeInsets.fromLTRB(22, 8, 22, widget.bottomInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 8),
          if (widget.spans.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 24),
              child: Text(
                l10n(context).noVersesAvailable,
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
            )
          else
            _Selection(
              verses: {...widget.selected},
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (i, block) in blocks.indexed) ...[
                    if (i > 0) SizedBox(height: paragraphGap),
                    // Its own layer, so scrolling moves the drawn text instead
                    // of drawing the chapter again on every frame.
                    RepaintBoundary(
                      child: Text.rich(
                        TextSpan(children: block.spans),
                        key: _blockKeys[block.first] ??= GlobalKey(),
                        style: base,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ?widget.footer,
        ],
      ),
    );
  }
}

/// The selected verses, for the numbers inside the text. A number depends on its
/// own row only, so selecting a verse rebuilds that number and not all of them.
class _Selection extends InheritedModel<VerseSpan> {
  final Set<int> verses;

  const _Selection({required this.verses, required super.child});

  static bool selects(BuildContext context, VerseSpan span) =>
      InheritedModel.inheritFrom<_Selection>(context, aspect: span)!
          .verses
          .any(span.covers);

  @override
  bool updateShouldNotify(_Selection old) => !setEquals(verses, old.verses);

  @override
  bool updateShouldNotifyDependent(_Selection old, Set<VerseSpan> spans) =>
      spans.any((s) => verses.any(s.covers) != old.verses.any(s.covers));
}

/// The small raised number in front of a verse, "1–2" for verses run together.
class _VerseNumber extends StatelessWidget {
  final int start;
  final int end;
  final double size;
  final Color color;
  final VoidCallback onTap;

  const _VerseNumber({
    required this.start,
    required this.end,
    required this.size,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final span = VerseSpan(start, end, '');
    return Semantics(
      button: true,
      selected: _Selection.selects(context, span),
      label: start == end
          ? l10n(context).noteOnVerse(span.label)
          : l10n(context).noteOnVerses(span.label),
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 4, end: 3),
          child: Text(
            span.label,
            style: TextStyle(
              fontSize: size,
              fontWeight: FontWeight.w700,
              color: color,
              height: 1.1,
              fontFamily: null,
            ),
          ),
        ),
      ),
    );
  }
}
