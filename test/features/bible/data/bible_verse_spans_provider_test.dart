// A version that files merged verses under the first one can stop short of the
// chapter's end; its last row runs on to where the other versions end.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:notify/features/bible/data/bible_database_service.dart';
import 'package:notify/features/bible/data/bible_repository.dart';
import 'package:notify/features/bible/domain/services/verse_spans.dart';
import 'package:notify/features/bible/presentation/providers/bible_providers.dart';

class _MemoryDb extends BibleDatabaseService {
  final Database _memory;
  _MemoryDb(this._memory);

  @override
  bool get isOpen => true;

  @override
  Database get db => _memory;
}

void main() {
  test('the last merged row runs to the end the other versions have', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    db.execute('CREATE TABLE bible_verses (id INTEGER PRIMARY KEY, '
        'translation TEXT, book_id INTEGER, chapter INTEGER, verse INTEGER, '
        'text TEXT)');
    void add(String version, List<int> verses, {int chapter = 1}) {
      for (final v in verses) {
        db.execute(
            'INSERT INTO bible_verses(translation, book_id, chapter, verse, text) '
            'VALUES (?, 43, ?, ?, ?)',
            [version, chapter, v, '$version $v']);
      }
    }

    add('TLB', [1, 3, 4]);
    add('NKJV', [1, 2, 3, 4, 5, 6]);
    add('NKJV', [1, 2, 3, 4, 5, 6, 7, 8], chapter: 2);

    final service = _MemoryDb(db);
    final container = ProviderContainer(overrides: [
      bibleDatabaseServiceProvider.overrideWith((ref) => service),
    ]);
    addTearDown(container.dispose);

    expect(BibleRepository(service).getChapterEnd(bookId: 43, chapter: 1), 6);
    expect(BibleRepository(service).getChapterEnd(bookId: 1, chapter: 1), isNull);

    List<String> labels(String version) => [
          for (final s in container.read(bibleVerseSpansProvider(
              (bookId: 43, chapter: 1, translation: version))))
            s.label,
        ];
    expect(container.read(bibleVerseKeyingProvider('TLB')), VerseKeying.first);
    expect(labels('TLB'), ['1–2', '3', '4–6']);
    expect(labels('NKJV'), ['1', '2', '3', '4', '5', '6']);
  });
}
