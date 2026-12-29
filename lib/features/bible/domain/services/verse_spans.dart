import '../models/bible_verse_entity.dart';
import 'verse_selection.dart';

/// Where a version files a passage that runs several verses together.
///
/// The version files hold no ranges: the build drops the empty verses of a
/// merged passage and keeps one row, numbered by one end of it. Which end
/// differs by version, so it is read from the shape of the whole file.
enum VerseKeying {
  /// Every verse is its own row. A missing number is a verse this version
  /// leaves out (NIV has no Matthew 17:21), not part of a neighbour.
  single,

  /// A merged passage is filed under its first verse: GNT, NCV, ICB and TLB.
  first,

  /// A merged passage is filed under its last verse: The Message, whose
  /// John 1:1–2 is the row numbered 2.
  last,
}

/// How one version's file is shaped, for [classifyKeying].
class VerseKeyingStats {
  /// Verse rows in the file.
  final int rows;

  /// Chapters in the file.
  final int chapters;

  /// Chapters whose first row is numbered above 1.
  final int chaptersStartingLate;

  /// Numbers missing between a chapter's first and last row, over all
  /// chapters.
  final int missingInside;

  const VerseKeyingStats({
    required this.rows,
    required this.chapters,
    required this.chaptersStartingLate,
    required this.missingInside,
  });
}

/// Reads a version's [VerseKeying] from the shape of its file.
///
/// Measured on the hosted files: The Message starts 919 of 1189 chapters after
/// verse 1, and nothing else starts more than one. TLB, GNT, ICB and NCV are
/// missing 0.38% to 10% of the numbers inside chapters; NIV, ESV, NASB, CSB
/// and NLT, which merge nothing, at most 0.06% — the verses they omit.
VerseKeying classifyKeying(VerseKeyingStats stats) {
  if (stats.chapters == 0 || stats.rows == 0) return VerseKeying.single;
  if (stats.chaptersStartingLate / stats.chapters > 0.1) {
    return VerseKeying.last;
  }
  if (stats.missingInside / stats.rows > 0.002) return VerseKeying.first;
  return VerseKeying.single;
}

/// One row of a version, with the verses it covers.
class VerseSpan {
  final int start;
  final int end;
  final String text;

  const VerseSpan(this.start, this.end, this.text);

  bool covers(int verse) => verse >= start && verse <= end;

  /// Every verse in the row, in order.
  List<int> get verses => [for (var v = start; v <= end; v++) v];

  /// "4", or "4–6" for a merged passage.
  String get label => formatVerseRange(start, end);

  @override
  bool operator ==(Object other) =>
      other is VerseSpan &&
      other.start == start &&
      other.end == end &&
      other.text == text;

  @override
  int get hashCode => Object.hash(start, end, text);

  @override
  String toString() => 'VerseSpan($start–$end)';
}

/// The verses each of [rows] covers, given how the version files merged
/// passages. [rows] are one chapter of one version, in verse order.
///
/// [chapterEnd] is the chapter's last verse as the other versions number it: a
/// first-keyed version that merges the chapter's closing verses stops early
/// (TLB ends 94 chapters short), and its last row runs on to here.
List<VerseSpan> spansFor(
  List<BibleVerseEntity> rows,
  VerseKeying keying, {
  required int chapterEnd,
}) {
  final spans = <VerseSpan>[];
  for (var i = 0; i < rows.length; i++) {
    final v = rows[i].verse;
    final (start, end) = switch (keying) {
      VerseKeying.single => (v, v),
      VerseKeying.first => (
          v,
          i + 1 < rows.length
              ? rows[i + 1].verse - 1
              : (chapterEnd > v ? chapterEnd : v),
        ),
      VerseKeying.last => (i == 0 ? 1 : rows[i - 1].verse + 1, v),
    };
    spans.add(VerseSpan(start, end, rows[i].text));
  }
  return spans;
}

/// One version's wording of a [ComparePassage].
class PassageVersion {
  /// The version's name, shown above its text. Null where only one version is
  /// shown and the text stands alone.
  final String? label;

  /// The rows of this version inside the passage, in order. Empty where the
  /// version has none of these verses.
  final List<VerseSpan> spans;

  const PassageVersion(this.label, this.spans);
}

/// Verses that are read together in the compare view, with each version's
/// wording of them.
class ComparePassage {
  /// The verse numbers, ascending. Usually one; several where a version merges
  /// them or the reader selected them.
  final List<int> verses;

  /// One entry per version shown, in the order shown.
  final List<PassageVersion> versions;

  const ComparePassage(this.verses, this.versions);

  int get first => verses.first;

  /// "4", "4–6" or "2, 4–6".
  String get label => formatVerses(verses);
}

/// Groups a chapter into the passages the compare view shows.
///
/// Verses go together when any version covers them with one row — The
/// Message's John 1:1–2 brings NKJV's 1 and 2 with it, so neither side loses
/// text to the other — and every verse in [selected] goes into one passage,
/// gaps and all, so a selection is compared as a whole.
///
/// [versions] are each version's spans, in the order they are shown; [labels]
/// names them (null to leave the text unlabelled).
List<ComparePassage> buildPassages({
  required List<List<VerseSpan>> versions,
  required List<String?> labels,
  Set<int> selected = const {},
}) {
  assert(versions.length == labels.length);

  final parent = <int, int>{};
  int find(int v) {
    var root = v;
    while (parent[root] != root) {
      root = parent[root]!;
    }
    // Path compression keeps the long merges of The Message cheap.
    while (parent[v] != root) {
      final next = parent[v]!;
      parent[v] = root;
      v = next;
    }
    return root;
  }

  void union(int a, int b) {
    final ra = find(a), rb = find(b);
    if (ra != rb) parent[ra < rb ? rb : ra] = ra < rb ? ra : rb;
  }

  for (final spans in versions) {
    for (final s in spans) {
      for (var v = s.start; v <= s.end; v++) {
        parent.putIfAbsent(v, () => v);
        if (v > s.start) union(s.start, v);
      }
    }
  }

  // Only verses some version has: a selection never invents a verse.
  final chosen = selected.where(parent.containsKey).toList()..sort();
  for (final v in chosen.skip(1)) {
    union(chosen.first, v);
  }

  final groups = <int, List<int>>{};
  for (final v in parent.keys) {
    (groups[find(v)] ??= []).add(v);
  }

  final passages = [
    for (final verses in groups.values) verses..sort(),
  ]..sort((a, b) => a.first.compareTo(b.first));

  return [
    for (final verses in passages)
      ComparePassage(verses, [
        for (var i = 0; i < versions.length; i++)
          PassageVersion(labels[i], [
            for (final s in versions[i])
              if (verses.any(s.covers)) s,
          ]),
      ]),
  ];
}
