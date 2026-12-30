import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:notify/features/bible/domain/models/bible_books.dart';
import 'package:notify/features/reading_plans/domain/plan_schedule.dart';

List<PlanReading> _all(Iterable<int> books) => [
      for (final b in books)
        for (var c = 1; c <= BibleBooks.books[b - 1].chapterCount; c++)
          PlanReading(b, c),
    ];
List<int> _range(int a, int b) => [for (var i = a; i <= b; i++) i];
int _verses(List<PlanReading> day) => day.fold(
    0, (n, r) => n + BibleBooks.books[r.bookId - 1].getVerseCount(r.chapter));

void main() {
  test('M\'Cheyne: every day as his calendar has it', () {
    // Two independent copies of the calendar that agree on every day.
    final expected = File(
            'test/features/reading_plans/fixtures/mcheyne.json')
        .readAsStringSync();
    final s = PlanTemplate.mcheyne.build();
    expect(s.length, PlanTemplate.mcheyne.days);
    expect(s.days, PlanSchedule.decode(expected).days);
    expect(describeReadings(s.days[8]),
        'Genesis 9–10, Matthew 9, Ezra 9, Acts 9');

    final times = <(int, int, int), int>{};
    for (final r in s.days.expand((d) => d)) {
      final last = BibleBooks.books[r.bookId - 1].getVerseCount(r.chapter);
      for (var v = r.from ?? 1; v <= (r.to ?? last); v++) {
        times.update((r.bookId, r.chapter, v), (n) => n + 1, ifAbsent: () => 1);
      }
    }
    for (final r in _all(_range(1, 66))) {
      final twice = r.bookId >= 40 || r.bookId == 19;
      for (var v = 1; v <= BibleBooks.books[r.bookId - 1].getVerseCount(r.chapter); v++) {
        expect(times[(r.bookId, r.chapter, v)], twice ? 2 : 1, reason: '$r:$v');
      }
    }
  });

  test('Horner: ten chapters a day, each list starting again at its end', () {
    final s = PlanTemplate.horner.build();
    expect(s.length, PlanTemplate.horner.days);
    expect(s.days.every((d) => d.length == 10), isTrue);
    expect(s.days.expand((d) => d).toSet(), _all(_range(1, 66)).toSet());
    expect(
        describeReadings(s.days.first),
        'Matthew 1, Genesis 1, Romans 1, 1 Thessalonians 1, Job 1, Psalms 1, '
        'Proverbs 1, Joshua 1, Isaiah 1, Acts 1');
    // His own figures for how long each list is.
    const lengths = [89, 187, 78, 65, 62, 150, 31, 249, 250, 28];
    for (final (list, days) in lengths.indexed) {
      final column = [for (final d in s.days) d[list]];
      expect(column.take(days).toSet(), hasLength(days), reason: '$list');
      if (days < s.length) expect(column[days], column.first, reason: '$list');
    }
  });

  test('every built-in plan covers its books once, in its number of days', () {
    final books = {
      PlanTemplate.bibleYear: _range(1, 66),
      PlanTemplate.oldNewYear: _range(1, 66),
      PlanTemplate.newTestament90: _range(40, 66),
      PlanTemplate.gospels30: _range(40, 43),
      PlanTemplate.psalms60: [19],
      PlanTemplate.proverbs31: [20],
    };
    for (final t in books.keys) {
      final s = t.build();
      expect(s.length, t.days, reason: t.key);
      expect(s.days.where((d) => d.isEmpty), isEmpty, reason: t.key);
      final read = s.days.expand((d) => d).toList();
      expect(read.length, read.toSet().length, reason: '${t.key} repeats');
      expect(read.toSet(), _all(books[t]!).toSet(), reason: t.key);
    }
    expect(PlanTemplate.values.map((t) => t.key).toSet().length,
        PlanTemplate.values.length);
  });

  test('any choice of books and days: in order, once each, no empty day', () {
    final random = Random(7);
    for (var n = 0; n < 300; n++) {
      final books = (_range(1, 66)..shuffle(random))
          .take(1 + random.nextInt(20))
          .toList();
      final days = 1 + random.nextInt(400);
      final s = PlanSchedule.split(books, days);
      final chapters = _all(books);
      expect(s.length, min(days, chapters.length));
      expect(s.days.every((d) => d.isNotEmpty), isTrue);
      expect(s.days.expand((d) => d).toList(), chapters);
    }
  });

  test('days are about the same length', () {
    for (final t in [PlanTemplate.bibleYear, PlanTemplate.newTestament90]) {
      final s = t.build();
      final average = s.days.map(_verses).reduce((a, b) => a + b) / s.length;
      for (final day in s.days.where((d) => d.length > 1)) {
        expect(_verses(day), lessThan(average * 2), reason: '$t $day');
      }
    }
  });

  test('old and new side by side: both all year', () {
    final s = PlanTemplate.oldNewYear.build();
    expect(s.days.every((d) => d.any((r) => r.bookId < 40)), isTrue);
    expect(s.days.last.last.bookId, 39);
    expect(s.days[s.length - 2].last, PlanReading(66, 22));
    // The New Testament never pauses for more than a day.
    for (var d = 1; d < s.length; d++) {
      expect([...s.days[d - 1], ...s.days[d]].any((r) => r.bookId >= 40), isTrue);
    }
  });

  test('a schedule survives being stored; nonsense is refused', () {
    for (final t in PlanTemplate.values) {
      final s = t.build();
      expect(PlanSchedule.decode(s.encode()).days, s.days);
    }
    for (final bad in ['', '{}', '[[1]]', '[[["a",1]]]']) {
      expect(() => PlanSchedule.decode(bad), throwsFormatException, reason: bad);
    }
  });

  test('readings are named in runs', () {
    expect(
        describeReadings(const [
          PlanReading(1, 49), PlanReading(1, 50),
          PlanReading(2, 1), PlanReading(40, 1),
        ]),
        'Genesis 49–50, Exodus 1, Matthew 1');
  });
}
