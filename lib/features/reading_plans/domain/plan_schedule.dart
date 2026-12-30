import 'dart:convert';

import '../../bible/domain/models/bible_books.dart';

/// One chapter to read, or verses [from] to [to] of a long one. [bookId] is
/// 1..66.
class PlanReading {
  final int bookId;
  final int chapter;
  final int? from;
  final int? to;
  const PlanReading(this.bookId, this.chapter, [this.from, this.to]);

  bool isIn(int bookId, int chapter) =>
      this.bookId == bookId && this.chapter == chapter;

  @override
  bool operator ==(Object other) =>
      other is PlanReading &&
      other.isIn(bookId, chapter) &&
      other.from == from &&
      other.to == to;

  @override
  int get hashCode => Object.hash(bookId, chapter, from, to);

  @override
  String toString() => describeReadings([this]);
}

/// What to read on each day of a plan. Day 1 is `days[0]`.
class PlanSchedule {
  final List<List<PlanReading>> days;
  const PlanSchedule(this.days);

  int get length => days.length;
  int get readingCount => days.fold(0, (n, d) => n + d.length);

  /// `[[[40,1],[40,2]],[[19,119,1,24]]]`: days of [book, chapter], with the
  /// verses for part of one. Apps from before parts read the whole chapter.
  String encode() => jsonEncode([
        for (final day in days)
          [
            for (final r in day) [r.bookId, r.chapter, ?r.from, ?r.to],
          ],
      ]);

  /// Reads a stored schedule. Throws [FormatException] if it is not one.
  factory PlanSchedule.decode(String json) {
    try {
      return PlanSchedule([
        for (final day in jsonDecode(json) as List)
          [
            for (final r in day as List)
              if ((r as List).length >= 4)
                PlanReading(r[0] as int, r[1] as int, r[2] as int, r[3] as int)
              else
                PlanReading(r[0] as int, r[1] as int),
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

  /// One chapter a day from each of [lists]; a list that ends starts again.
  factory PlanSchedule.cycle(List<Iterable<int>> lists, int days) {
    final columns = [for (final l in lists) _chapters(l)];
    return PlanSchedule([
      for (var d = 0; d < days; d++) [for (final c in columns) c[d % c.length]],
    ]);
  }

  /// Fixed readings, one list for each part of the day. A list is books in
  /// order, a chapter a day, apart from what follows the book's number: `9-10`
  /// is two chapters on one day, and `78:39` one chapter over two days, the
  /// first up to verse 39.
  factory PlanSchedule.calendar(List<String> lists) {
    final columns = [for (final l in lists) _calendarList(l)];
    return PlanSchedule([
      for (var d = 0; d < columns.first.length; d++)
        [for (final c in columns) ...c[d]],
    ]);
  }

  static List<List<PlanReading>> _calendarList(String list) {
    final days = <List<PlanReading>>[];
    for (final part in list.split(';')) {
      final [book, ...exceptions] = part.trim().split(' ');
      final id = int.parse(book);
      final joined = <int, int>{};
      final split = <int, List<int>>{};
      for (final e in exceptions) {
        final numbers = [for (final n in e.split(RegExp('[-:]'))) int.parse(n)];
        e.contains('-')
            ? joined[numbers[0]] = numbers[1]
            : split[numbers[0]] = numbers.sublist(1);
      }
      final info = BibleBooks.books[id - 1];
      for (var c = 1; c <= info.chapterCount; c++) {
        if (split[c] case final ends?) {
          var from = 1;
          for (final to in [...ends, info.getVerseCount(c)]) {
            days.add([PlanReading(id, c, from, to)]);
            from = to + 1;
          }
          continue;
        }
        final last = joined[c] ?? c;
        days.add([for (; c < last; c++) PlanReading(id, c), PlanReading(id, last)]);
      }
    }
    return days;
  }

  static List<PlanReading> _chapters(Iterable<int> bookIds) => [
        for (final id in bookIds)
          for (var c = 1; c <= BibleBooks.books[id - 1].chapterCount; c++)
            PlanReading(id, c),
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
  mcheyne('mcheyne', 365),

  /// Goes on for as long as you like; by the last day every list has been read.
  horner('horner_10', 250),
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
        mcheyne => PlanSchedule.calendar(_mcheyneLists),
        horner => PlanSchedule.cycle([
            _books(40, 43),
            _books(1, 5),
            [..._books(45, 51), 58],
            [..._books(52, 57), ..._books(59, 66)],
            const [18, 21, 22],
            const [19],
            const [20],
            _books(6, 17),
            _books(23, 39),
            const [44],
          ], days),
        newTestament90 => PlanSchedule.split(_books(40, 66), days),
        gospels30 => PlanSchedule.split(_books(40, 43), days),
        psalms60 => PlanSchedule.split(const [19], days),
        proverbs31 => PlanSchedule.split(const [20], days),
      };
}

/// Robert Murray M'Cheyne's calendar of 1842: two readings for the family and
/// two in private. The Old Testament once, the New Testament and Psalms twice.
const _mcheyneLists = [
  '1 9-10 35-36;2;3 2-3 11-12;4 12-13 17-18;5 13-14 33-34;6 12-13 14-15 '
      '16-17 18-19 20-21;7;8 3-4;9 5-6 7-8 21-22 29-30;10 4-5 8-9;11 4-5;12 '
      '10-11;13 1-2 3-4 5-6 7-8 9-10 11-12 13-14 19-20 24-25 26-27;14 3-4 '
      '11-12 14-15 19-20 22-23 27-28',
  '40;41;42 1:38;43;19 1-2 3-4 5-6 7-8 11-12 13-14 15-16 20-21 23-24 '
      '26-27 28-29 40-41 42-43 46-47 52-54 56-57 58-59 60-61 62-63 64-65 '
      '66-67 70-71 75-76 78:39 81-82 83-84 86-87 92-93 95-96 97-98 99-101 '
      '108-109 110-111 112-113 114-115 117-118 119:24:48:72:96:120:144 '
      '120-122 123-125 126-128 129-131 132-134 135-136 137-138 140-141 '
      '142-143 146-147 149-150;44;45;46;47;48;49;50;51;52;53;54;55;56;57;58;'
      '59;60;61;62;63;64;65;66',
  '15;16;17 9-10;18 16-17 25-26;20;21;22;23 3-4 11-12 17-18 19-20;24 '
      '30-31 44-45;25;26;27;28 3-4 5-6;29;30;31;32;33;34;35;36;37;38;39',
  '44;45;46;47;48;49;50;51;52;53;54;55;56;57;58;59;60;61;62;63;64;65;66;'
      '40;41;42;43;19 1-2 3-4 5-6 7-8 11-12 13-14 15-16 20-21 23-24 26-27 '
      '28-29 40-41 42-43 46-47 52-54 56-57 58-59 60-61 62-63 64-65 66-67 '
      '70-71 75-76 81-82 83-84 87-88 92-93 95-96 97-98 99-101 108-109 '
      '110-111 112-113 114-115 117-118 119:24:48:72:96:120:144 120-122 '
      '123-125 126-128 129-131 132-134 135-136 137-138 140-141 146-147',
];

/// "Genesis 1–3, Psalms 119:1–24" for a day's readings.
String describeReadings(List<PlanReading> readings) {
  final parts = <String>[];
  for (var i = 0; i < readings.length;) {
    final first = readings[i];
    var last = first;
    while (++i < readings.length &&
        first.from == null &&
        readings[i] == PlanReading(first.bookId, last.chapter + 1)) {
      last = readings[i];
    }
    final book = BibleBooks.books[first.bookId - 1].name;
    parts.add(first.from != null
        ? '$book ${first.chapter}:${first.from}–${first.to}'
        : first == last
            ? '$book ${first.chapter}'
            : '$book ${first.chapter}–${last.chapter}');
  }
  return parts.join(', ');
}
