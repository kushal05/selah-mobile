import 'package:flutter_test/flutter_test.dart';
import 'package:notify/features/bible/domain/services/reference_parser.dart';

void main() {
  const cases = <String, (int, int, int?, int?)?>{
    'Jeremiah 29:11': (24, 29, 11, 11),
    'John 3:16–18': (43, 3, 16, 18),
    'john 3:16, 18, 20-21 (NIV)': (43, 3, 16, 21),
    '1 Cor 13:4-7': (46, 13, 4, 7),
    'Ps. 23': (19, 23, null, null),
    'Song of Solomon 2:1': (22, 2, 1, 1),
    'Genesis 1:1 - 2:3': (1, 1, 1, 1),
    'Genesis 1:26-2:3': (1, 1, 26, 26),
    'Luke 9:51–10:3': (42, 9, 51, 51),
    'Jude 1:3': (65, 1, 3, 3),
    'Jude 24': (65, 1, 24, 24),
    'Jude 1': (65, 1, null, null),
    'Philemon 4-6 (NIV)': (57, 1, 4, 6),
    '2 John 6': (63, 1, 6, 6),
    'Song of Songs 2:1': (22, 2, 1, 1),
    'John 3:99': (43, 3, null, null), // no such verse: the chapter
    'John 99:1': null,
    'Grandma\'s favourite': null,
    'Hope 3:16': null,
    '': null,
  };
  for (final e in cases.entries) {
    test('"${e.key}"', () {
      final at = parseBibleReference(e.key);
      expect(
          at == null ? null : (at.bookId, at.chapter, at.verseStart, at.verseEnd),
          e.value);
    });
  }
}
