import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:notify/features/bible/domain/models/bible_books.dart';
import 'package:notify/features/reading_plans/domain/plan_schedule.dart';

List<PlanReading> _all(Iterable<int> books) => [
      for (final b in books)
        for (var c = 1; c <= BibleBooks.books[b - 1].chapterCount; c++)
          (bookId: b, chapter: c),
    ];
List<int> _range(int a, int b) => [for (var i = a; i <= b; i++) i];
int _verses(List<PlanReading> day) => day.fold(
    0, (n, r) => n + BibleBooks.books[r.bookId - 1].getVerseCount(r.chapter));

void main() {
  test('every built-in plan covers its books once, in its number of days', () {
    final books = {
      PlanTemplate.bibleYear: _range(1, 66),
      PlanTemplate.oldNewYear: _range(1, 66),
      PlanTemplate.newTestament90: _range(40, 66),
      PlanTemplate.gospels30: _range(40, 43),
      PlanTemplate.psalms60: [19],
      PlanTemplate.proverbs31: [20],
    };
    for (final t in PlanTemplate.values) {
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
    expect(s.days[s.length - 2].last, (bookId: 66, chapter: 22));
    // The New Testament never pauses for more than a day.
    for (var d = 1; d < s.length; d++) {
      expect([...s.days[d - 1], ...s.days[d]].any((r) => r.bookId >= 40), isTrue);
    }
  });

  test('a schedule survives being stored; nonsense is refused', () {
    final s = PlanTemplate.gospels30.build();
    expect(PlanSchedule.decode(s.encode()).days, s.days);
    for (final bad in ['', '{}', '[[1]]', '[[["a",1]]]']) {
      expect(() => PlanSchedule.decode(bad), throwsFormatException, reason: bad);
    }
  });

  test('readings are named in runs', () {
    expect(
        describeReadings(const [
          (bookId: 1, chapter: 49), (bookId: 1, chapter: 50),
          (bookId: 2, chapter: 1), (bookId: 40, chapter: 1),
        ]),
        'Genesis 49–50, Exodus 1, Matthew 1');
  });
}
