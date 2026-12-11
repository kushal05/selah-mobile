// Versions that run verses together (The Message, TLB, GNT, NCV, ICB) keep one
// row per merged passage, numbered by one end of it. The compare view groups a
// chapter into passages so that neither those versions nor the others lose
// text, and so that a selection is compared as a whole.

import 'package:flutter_test/flutter_test.dart';
import 'package:notify/features/bible/domain/models/bible_verse_entity.dart';
import 'package:notify/features/bible/domain/services/verse_spans.dart';

BibleVerseEntity _v(int n, [String? text]) => BibleVerseEntity(
      id: n,
      translation: 'X',
      bookId: 43,
      chapter: 1,
      verse: n,
      text: text ?? 'v$n',
    );

List<BibleVerseEntity> _rows(List<int> numbers) => [for (final n in numbers) _v(n)];

List<(int, int)> _ranges(List<VerseSpan> spans) =>
    [for (final s in spans) (s.start, s.end)];

void main() {
  group('classifyKeying', () {
    VerseKeying classify(int rows, int chapters, int late, int missing) =>
        classifyKeying(VerseKeyingStats(
          rows: rows,
          chapters: chapters,
          chaptersStartingLate: late,
          missingInside: missing,
        ));

    // The figures are the hosted files'.
    test('The Message files merged passages under their last verse', () {
      expect(classify(12823, 1189, 919, 15652), VerseKeying.last);
    });

    test('TLB, GNT, NCV and ICB file them under their first', () {
      expect(classify(28073, 1189, 0, 2815), VerseKeying.first);
      expect(classify(30169, 1189, 1, 849), VerseKeying.first);
      expect(classify(30980, 1189, 0, 118), VerseKeying.first);
      expect(classify(30958, 1189, 0, 139), VerseKeying.first);
    });

    test('versions that only omit a few verses merge nothing', () {
      expect(classify(31087, 1189, 0, 16), VerseKeying.single); // NIV
      expect(classify(31086, 1189, 0, 17), VerseKeying.single); // ESV
      expect(classify(31102, 1189, 0, 0), VerseKeying.single); // NKJV
    });

    test('an empty file merges nothing', () {
      expect(classify(0, 0, 0, 0), VerseKeying.single);
    });
  });

  group('spansFor', () {
    test('last-keyed: a row runs back to the one before it', () {
      // The Message, John 1: rows 2, 5, 8, 13, 14.
      expect(
        _ranges(spansFor(_rows([2, 5, 8, 13, 14]), VerseKeying.last,
            chapterEnd: 51)),
        [(1, 2), (3, 5), (6, 8), (9, 13), (14, 14)],
      );
    });

    test('first-keyed: a row runs on to the one after it', () {
      // TLB, John 1: rows 1, 3, 4, 5, 6, 8.
      expect(
        _ranges(spansFor(_rows([1, 3, 4, 5, 6, 8]), VerseKeying.first,
            chapterEnd: 8)),
        [(1, 2), (3, 3), (4, 4), (5, 5), (6, 7), (8, 8)],
      );
    });

    test('first-keyed: the last row runs to the end of the chapter', () {
      expect(
        _ranges(spansFor(_rows([1, 2, 3]), VerseKeying.first, chapterEnd: 5)),
        [(1, 1), (2, 2), (3, 5)],
      );
    });

    test('single: a missing verse stays missing', () {
      // NIV, Matthew 17: no verse 21.
      expect(
        _ranges(
            spansFor(_rows([20, 22]), VerseKeying.single, chapterEnd: 27)),
        [(20, 20), (22, 22)],
      );
    });

    test('a merged passage is labelled with its range', () {
      final spans =
          spansFor(_rows([2, 3]), VerseKeying.last, chapterEnd: 3);
      expect([for (final s in spans) s.label], ['1–2', '3']);
    });
  });

  group('buildPassages', () {
    final nkjv = spansFor(_rows([1, 2, 3, 4, 5, 6]), VerseKeying.single,
        chapterEnd: 6);

    List<List<int>> groups(List<ComparePassage> passages) =>
        [for (final p in passages) p.verses];

    test('one version, nothing selected: one verse per passage', () {
      expect(groups(buildPassages(versions: [nkjv], labels: [null])),
          [[1], [2], [3], [4], [5], [6]]);
    });

    test('a merged passage in one version groups the others with it', () {
      final msg = spansFor(_rows([2, 5, 6]), VerseKeying.last, chapterEnd: 6);
      final passages =
          buildPassages(versions: [nkjv, msg], labels: ['NKJV', 'MSG']);

      expect(groups(passages), [[1, 2], [3, 4, 5], [6]]);
      // NKJV keeps every verse; The Message keeps every row.
      expect(_ranges(passages[1].versions[0].spans), [(3, 3), (4, 4), (5, 5)]);
      expect(_ranges(passages[1].versions[1].spans), [(3, 5)]);
      expect(passages[0].versions[1].label, 'MSG');
    });

    test('selected verses become one passage', () {
      expect(
        groups(buildPassages(
            versions: [nkjv], labels: [null], selected: {2, 3})),
        [[1], [2, 3], [4], [5], [6]],
      );
    });

    test('a selection with a gap is still one passage, the gap left out', () {
      final passages =
          buildPassages(versions: [nkjv], labels: [null], selected: {2, 3, 5});
      expect(groups(passages), [[1], [2, 3, 5], [4], [6]]);
      expect(passages[1].label, '2–3, 5');
      expect(_ranges(passages[1].versions.single.spans),
          [(2, 2), (3, 3), (5, 5)]);
    });

    test('a selection takes in a merged passage it touches', () {
      final tlb =
          spansFor(_rows([1, 3, 5, 6]), VerseKeying.first, chapterEnd: 6);
      expect(
        groups(buildPassages(
            versions: [nkjv, tlb], labels: ['NKJV', 'TLB'], selected: {2, 3})),
        [[1, 2, 3, 4], [5], [6]],
      );
    });

    test('a verse no version has is never selected into being', () {
      expect(
        groups(buildPassages(
            versions: [nkjv], labels: [null], selected: {6, 40})),
        [[1], [2], [3], [4], [5], [6]],
      );
    });

    test('a version with none of a passage has no spans there', () {
      final niv = spansFor(_rows([1, 2, 4, 5, 6]), VerseKeying.single,
          chapterEnd: 6);
      final passages =
          buildPassages(versions: [nkjv, niv], labels: ['NKJV', 'NIV']);
      expect(passages[2].verses, [3]);
      expect(passages[2].versions[1].spans, isEmpty);
    });
  });
}
