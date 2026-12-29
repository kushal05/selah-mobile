import '../models/bible_books.dart';

/// Where a written reference points. Verses are null for a whole chapter.
typedef BibleLocation = ({
  int bookId,
  int chapter,
  int? verseStart,
  int? verseEnd,
});

final _reference =
    RegExp(r'^\s*(.+?)\.?\s+(\d{1,3})(?:\s*[:.]\s*(\d.*))?\s*$');

/// "Jude 24", "Philemon 4-6": in a book of one chapter the numbers are verses.
final _versesOnly = RegExp(r'^\s*(.+?)\.?\s+(\d[\d\s,–—-]*)$');

/// Reads "Jeremiah 29:11", "1 Cor 13:4-7" or "John 3:16, 18 (NIV)". Null when
/// it is not a reference to a chapter that exists.
///
/// A run or list of verses becomes first..last: this says where to open, not
/// exactly which verses were meant.
BibleLocation? parseBibleReference(String text) {
  var reference = text.replaceFirst(RegExp(r'\s*\([^)]*\)\s*$'), '').trim();
  if (_versesOnly.firstMatch(reference) case final m?
      // "Jude 1" is the chapter.
      when m[2] != '1' && BibleBooks.findBook(m[1]!)?.chapterCount == 1) {
    reference = '${m[1]} 1:${m[2]}';
  }
  final match = _reference.firstMatch(reference);
  if (match == null) return null;
  final book = BibleBooks.findBook(match[1]!);
  final chapter = int.parse(match[2]!);
  if (book == null || chapter < 1 || chapter > book.chapterCount) return null;

  // "1:26 – 2:3" runs into another chapter: only the first verse is of this
  // one, and the 2 is not a verse at all.
  final rest = match[3] ?? '';
  final numbers = RegExp(r'\d+').allMatches(rest);
  final verses = [
    for (final m
        in rest.contains(RegExp(r'\d\s*[:.]\s*\d')) ? numbers.take(1) : numbers)
      int.tryParse(m[0]!) ?? 0,
  ].where((v) => v >= 1 && v <= book.getVerseCount(chapter)).toList()
    ..sort();
  return (
    bookId: BibleBooks.books.indexOf(book) + 1,
    chapter: chapter,
    verseStart: verses.firstOrNull,
    verseEnd: verses.lastOrNull,
  );
}
