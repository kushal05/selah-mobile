import 'dart:convert';

import '../../bible/domain/models/bible_books.dart';

/// One chapter to read. [bookId] is 1..66.
typedef PlanReading = ({int bookId, int chapter});

/// What to read on each day of a plan. Day 1 is `days[0]`.
class PlanSchedule {
  final List<List<PlanReading>> days;
  const PlanSchedule(this.days);

  int get length => days.length;
  int get readingCount => days.fold(0, (n, d) => n + d.length);

  /// `[[[40,1],[40,2]],[[40,3]]]`: days of [book, chapter].
  String encode() => jsonEncode([
        for (final day in days)
          [
            for (final r in day) [r.bookId, r.chapter],
          ],
      ]);

  /// Reads a stored schedule. Throws [FormatException] if it is not one.
  factory PlanSchedule.decode(String json) {
    try {
      return PlanSchedule([
        for (final day in jsonDecode(json) as List)
          [
            for (final r in day as List)
              (bookId: (r as List)[0] as int, chapter: r[1] as int),
          ],
      ]);
    } catch (_) {
      throw const FormatException('Not a reading schedule');
    }
  }

  /// Splits every chapter of [bookIds], in that order, over [days] days of
  /// about the same number of verses. No day is empty, so [days] is cut to the
  /// number of chapters.
  factory PlanSchedule.split(Iterable<int> bookIds, int days) {
    final chapters = _chapters(bookIds);
    return PlanSchedule(_balance(chapters, days.clamp(1, chapters.length)));
  }

  /// Reads several groups of books side by side, each over all [days]. A group
  /// with fewer chapters than days skips some days.
  factory PlanSchedule.parallel(List<Iterable<int>> groups, int days) {
    final columns = [
      for (final g in groups.map(_chapters))
        g.length >= days ? _balance(g, days) : _spread(g, days),
    ];
    return PlanSchedule([
      for (var d = 0; d < days; d++) [for (final c in columns) ...c[d]],
    ]);
  }

  static List<PlanReading> _chapters(Iterable<int> bookIds) => [
        for (final id in bookIds)
          for (var c = 1; c <= BibleBooks.books[id - 1].chapterCount; c++)
            (bookId: id, chapter: c),
      ];

  static int _verses(PlanReading r) =>
      BibleBooks.books[r.bookId - 1].getVerseCount(r.chapter);

  /// Each day ends at the chapter that lands closest to its share of the total,
  /// which keeps one long chapter from pushing every later day off.
  static List<List<PlanReading>> _balance(List<PlanReading> chapters, int days) {
    final total = chapters.fold(0, (n, r) => n + _verses(r));
    final result = <List<PlanReading>>[];
    var next = 0;
    var read = 0;
    for (var d = 1; d <= days; d++) {
      final target = total * d / days;
      final day = <PlanReading>[];
      while (next < chapters.length) {
        // One chapter for each day still to come.
        final spare = chapters.length - next > days - d;
        final after = read + _verses(chapters[next]);
        final closer = (after - target).abs() < (read - target).abs();
        if (day.isNotEmpty && (!spare || (d < days && !closer))) break;
        day.add(chapters[next++]);
        read = after;
      }
      result.add(day);
    }
    return result;
  }

  static List<List<PlanReading>> _spread(List<PlanReading> chapters, int days) {
    final result = [for (var d = 0; d < days; d++) <PlanReading>[]];
    for (final (i, r) in chapters.indexed) {
      result[i * days ~/ chapters.length].add(r);
    }
    return result;
  }
}

/// The ready-made plans. [key] is stored with a started plan; never reuse one.
enum PlanTemplate {
  bibleYear('bible_year', 365),
  oldNewYear('old_new_year', 365),
  newTestament90('nt_90', 90),
  gospels30('gospels_30', 30),
  psalms60('psalms_60', 60),
  proverbs31('proverbs_31', 31);

  const PlanTemplate(this.key, this.days);
  final String key;
  final int days;

  static List<int> _books(int from, int to) =>
      [for (var i = from; i <= to; i++) i];

  PlanSchedule build() => switch (this) {
        bibleYear => PlanSchedule.split(_books(1, 66), days),
        oldNewYear =>
          PlanSchedule.parallel([_books(1, 39), _books(40, 66)], days),
        newTestament90 => PlanSchedule.split(_books(40, 66), days),
        gospels30 => PlanSchedule.split(_books(40, 43), days),
        psalms60 => PlanSchedule.split(const [19], days),
        proverbs31 => PlanSchedule.split(const [20], days),
      };
}

/// "Genesis 1–3, Matthew 1" for a day's readings.
String describeReadings(List<PlanReading> readings) {
  final parts = <String>[];
  for (var i = 0; i < readings.length;) {
    final first = readings[i];
    var last = first;
    while (++i < readings.length &&
        readings[i].bookId == first.bookId &&
        readings[i].chapter == last.chapter + 1) {
      last = readings[i];
    }
    final book = BibleBooks.books[first.bookId - 1].name;
    parts.add(first == last
        ? '$book ${first.chapter}'
        : '$book ${first.chapter}–${last.chapter}');
  }
  return parts.join(', ');
}
