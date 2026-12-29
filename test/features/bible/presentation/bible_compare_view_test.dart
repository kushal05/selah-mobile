// The compare view lays a verse's versions one after another instead of in
// side-by-side columns: pick the versions in a bar along the top, and each verse
// shows them stacked, in the order picked.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:notify/core/sync/models/promise_model.dart';
import 'package:notify/core/sync/models/tag_model.dart';
import 'package:notify/core/sync/repositories/promise_repository.dart';
import 'package:notify/core/sync/providers/sync_providers.dart';
import 'package:notify/core/theme/app_theme.dart';
import 'package:notify/features/bible/data/bible_database_service.dart';
import 'package:notify/features/bible/data/bible_repository.dart';
import 'package:notify/features/bible/domain/models/bible_book_entity.dart';
import 'package:notify/features/bible/domain/models/bible_verse_entity.dart';
import 'package:notify/features/bible/domain/services/verse_spans.dart';
import 'package:notify/features/bible/presentation/providers/bible_chapter_providers.dart';
import 'package:notify/features/bible/presentation/providers/bible_providers.dart';
import 'package:notify/features/bible/presentation/providers/verse_tag_providers.dart';
import 'package:notify/features/bible/presentation/screens/bible_chapter_screen.dart';
import 'package:notify/features/bible/presentation/widgets/chapter_verse_list.dart';
import 'package:notify/l10n/app_localizations.dart';
import 'package:notify/shared/widgets/selectable_chip.dart';

class _FakeRepo implements BibleRepository {
  _FakeRepo([this.chapterEnd]);
  final int? chapterEnd;

  @override
  int? getChapterEnd({required int bookId, required int chapter}) => chapterEnd;

  @override
  BibleBookEntity? getBookById(int bookId) => const BibleBookEntity(
        id: 1,
        name: 'Genesis',
        shortName: 'Gen',
        testament: 1,
        sortOrder: 1,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Keeps what "Save as promise" would have saved.
class _FakePromises implements PromiseRepository {
  final saved = <(String, String)>[];

  @override
  Future<PromiseModel> createPromise({
    required String userId,
    required String reference,
    required String content,
    String? preview,
    String notes = '',
    String? category,
    bool isFavorite = false,
  }) async {
    saved.add((reference, content));
    throw UnimplementedError('only the arguments are wanted');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _OpenBible extends BibleDatabaseService {
  @override
  bool get isOpen => true;
}

Future<void> _menuCompareSelect(WidgetTester tester) async {
  await tester.tapAt(
      tester.getTopLeft(_single('In the beginning (KJV)')) + const Offset(40, 14));
  await tester.pumpAndSettle();
}

BibleVerseEntity _v(String version, int n, String text) => BibleVerseEntity(
      id: n,
      translation: version,
      bookId: 1,
      chapter: 1,
      verse: n,
      text: text,
    );

/// NIV is missing verse 2, to show a gap.
List<BibleVerseEntity> _versesFor(String version) => switch (version) {
      'KJV' => [_v('KJV', 1, 'In the beginning (KJV)'), _v('KJV', 2, 'And the earth (KJV)')],
      'NIV' => [_v('NIV', 1, 'In the beginning (NIV)')],
      'ESV' => [_v('ESV', 1, 'In the beginning (ESV)'), _v('ESV', 2, 'The earth was (ESV)')],
      _ => const [],
    };

Future<void> _pump(
  WidgetTester tester, {
  List<String> translations = const ['KJV', 'NIV', 'ESV'],
  ThemeData? theme,
  Size size = const Size(402, 874),
  double textScale = 1.0,
  Map<int, Set<String>> verseTags = const {},
  List<TagModel> tags = const [],
  List<BibleVerseEntity> Function(String version) versesFor = _versesFor,
  Map<String, VerseKeying> keying = const {},
  PromiseRepository? promises,
  Set<int> noted = const {},
  StateProvider<List<String>>? installed,
  int? chapterEnd,
  bool bibleOpen = false,
}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();

  await tester.pumpWidget(ProviderScope(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      bibleRepositoryProvider.overrideWithValue(_FakeRepo(chapterEnd)),
      installed == null
          ? bibleTranslationsProvider.overrideWithValue(translations)
          : bibleTranslationsProvider.overrideWith((ref) => ref.watch(installed)),
      if (installed != null)
        defaultBibleVersionProvider.overrideWithValue('NIV'),
      bibleVersesProvider.overrideWith((ref, p) => versesFor(p.translation)),
      if (bibleOpen)
        bibleDatabaseServiceProvider.overrideWith((ref) => _OpenBible()),
      if (promises != null)
        promiseRepositoryProvider.overrideWithValue(promises),
      bibleVerseKeyingProvider.overrideWith(
          (ref, code) => keying[code] ?? VerseKeying.single),
      bibleChaptersProvider.overrideWith((ref, p) => [1, 2, 3]),
      bibleBooksProvider.overrideWithValue([]),
      chapterHighlightsProvider.overrideWith((ref, p) => Stream.value([])),
      chapterVerseTagsProvider.overrideWith((ref, p) => verseTags),
      tagsStreamProvider.overrideWith((ref) => Stream.value(tags)),
      chapterNotedVersesProvider
          .overrideWith((ref, p) => Stream.value(noted)),
    ],
    child: MaterialApp(
      theme: theme ?? AppTheme.light(),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: const BibleChapterScreen(
          bookId: 1, chapter: 1, initialTranslation: 'KJV'),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _menu(WidgetTester tester, String item) async {
  await tester.tap(find.byTooltip('More options'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item));
  await tester.pumpAndSettle();
}

double _top(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text)).dy;

/// The one-version page sets all verses in a single paragraph of rich text.
Finder _single(String text) => find.textContaining(text, findRichText: true);

/// Four verses in KJV and NIV, one row each. The Message files 1–2 under 2
/// and 3–4 under 4, the way its file does (John 1:1–2 is its row 2).
List<BibleVerseEntity> _passageVersesFor(String version) => switch (version) {
      'KJV' || 'NIV' => [
          for (var n = 1; n <= 4; n++) _v(version, n, 'Verse $n ($version)'),
        ],
      'MSG' => [
          _v('MSG', 2, 'One and two (MSG)'),
          _v('MSG', 4, 'Three and four (MSG)'),
        ],
      _ => const [],
    };

/// Text inside a passage, which sets its verses as one paragraph.
Finder _inPassage(String text) =>
    find.textContaining(text, findRichText: true);

double _richTop(WidgetTester tester, String text) =>
    tester.getTopLeft(_inPassage(text).first).dy;

Finder _chip(String code) => find.descendant(
    of: find.byType(SelectableChip), matching: find.text(code));

void main() {
  testWidgets('single version is the default: no bar, one text per verse',
      (tester) async {
    await _pump(tester);

    expect(find.byType(SelectableChip), findsNothing);
    expect(_single('In the beginning (KJV)'), findsOneWidget);
    expect(_single('In the beginning (NIV)'), findsNothing);
  });

  testWidgets('Compare versions shows a bar to pick from, KJV and NIV chosen',
      (tester) async {
    await _pump(tester);
    await _menu(tester, 'Compare versions');

    for (final code in ['KJV', 'NIV', 'ESV']) {
      expect(_chip(code), findsOneWidget);
    }
    final chips = tester
        .widgetList<SelectableChip>(find.byType(SelectableChip))
        .toList();
    expect(chips.where((c) => c.isSelected).map((c) => c.label),
        ['KJV', 'NIV']);
  });

  testWidgets('each verse shows its versions one after another, not side by side',
      (tester) async {
    await _pump(tester);
    await _menu(tester, 'Compare versions');

    final kjv = tester.getTopLeft(find.text('In the beginning (KJV)'));
    final niv = tester.getTopLeft(find.text('In the beginning (NIV)'));

    expect(niv.dy, greaterThan(kjv.dy), reason: 'NIV sits under KJV');
    expect(niv.dx, kjv.dx, reason: 'same column, not beside it');
    // Verse 1's versions come before verse 2.
    expect(_top(tester, 'And the earth (KJV)'), greaterThan(niv.dy));
  });

  testWidgets('the version of each text is named above it', (tester) async {
    await _pump(tester);
    await _menu(tester, 'Compare versions');

    // One label per version per verse (the bar's chips say KJV/NIV too).
    final labels = find.byWidgetPredicate(
        (w) => w is Text && w.data == 'KJV' && w.style?.fontSize == 11);
    expect(labels, findsNWidgets(2), reason: 'verses 1 and 2');
  });

  testWidgets('a version that lacks a verse says so', (tester) async {
    await _pump(tester);
    await _menu(tester, 'Compare versions');

    expect(find.text('Not available in this version'), findsOneWidget,
        reason: 'NIV has no verse 2');
  });

  testWidgets('adding a version puts it after the others', (tester) async {
    await _pump(tester);
    await _menu(tester, 'Compare versions');

    await tester.tap(_chip('ESV'));
    await tester.pumpAndSettle();

    expect(_top(tester, 'In the beginning (KJV)'),
        lessThan(_top(tester, 'In the beginning (NIV)')));
    expect(_top(tester, 'In the beginning (NIV)'),
        lessThan(_top(tester, 'In the beginning (ESV)')));
  });

  testWidgets('versions are shown in the order they were picked',
      (tester) async {
    await _pump(tester);
    await _menu(tester, 'Compare versions');

    // Take KJV out and put it back: it is now last.
    await tester.tap(_chip('KJV'));
    await tester.pumpAndSettle();
    await tester.tap(_chip('KJV'));
    await tester.pumpAndSettle();

    expect(_top(tester, 'In the beginning (NIV)'),
        lessThan(_top(tester, 'In the beginning (KJV)')));
  });

  testWidgets('taking a version out removes it, but one always stays',
      (tester) async {
    await _pump(tester);
    await _menu(tester, 'Compare versions');

    await tester.tap(_chip('NIV'));
    await tester.pumpAndSettle();
    expect(find.text('In the beginning (NIV)'), findsNothing);
    expect(find.text('In the beginning (KJV)'), findsOneWidget);

    // KJV is the last one: tapping it changes nothing.
    await tester.tap(_chip('KJV'));
    await tester.pumpAndSettle();
    expect(find.text('In the beginning (KJV)'), findsOneWidget);
  });

  testWidgets('the version pill gives way to the bar while comparing',
      (tester) async {
    await _pump(tester);
    expect(
        find.descendant(of: find.byType(AppBar), matching: find.text('KJV')),
        findsOneWidget);

    await _menu(tester, 'Compare versions');

    expect(
        find.descendant(of: find.byType(AppBar), matching: find.text('KJV')),
        findsNothing);
  });

  testWidgets('Single version goes back to one text per verse', (tester) async {
    await _pump(tester);
    await _menu(tester, 'Compare versions');
    await _menu(tester, 'Single version');

    expect(find.byType(SelectableChip), findsNothing);
    expect(_single('In the beginning (NIV)'), findsNothing);
    expect(_single('In the beginning (KJV)'), findsOneWidget);
    expect(
        find.descendant(of: find.byType(AppBar), matching: find.text('KJV')),
        findsOneWidget);
  });

  testWidgets('with only one version installed, there is nothing to compare',
      (tester) async {
    await _pump(tester, translations: const ['KJV']);

    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();

    final item = tester.widget<PopupMenuItem<String>>(
        find.widgetWithText(PopupMenuItem<String>, 'Compare versions'));
    expect(item.enabled, isFalse);
  });

  for (final entry in {
    'light': AppTheme.light(),
    'dark': AppTheme.dark(),
  }.entries) {
    testWidgets(
        'lays out on a narrow phone at 200% text in the ${entry.key} theme',
        (tester) async {
      await _pump(tester,
          theme: entry.value, size: const Size(320, 640), textScale: 2.0);
      await _menu(tester, 'Compare versions');
      await tester.tap(_chip('ESV'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      // Verse 1 in all three versions (verse 2 is below the fold at this size).
      for (final v in ['KJV', 'NIV', 'ESV']) {
        expect(find.text('In the beginning ($v)'), findsOneWidget);
      }
    });
  }

  testWidgets('a verse\'s tags show once, not once per version', (tester) async {
    await _pump(
      tester,
      verseTags: {
        1: {'t1'}
      },
      tags: [TagModel.create(id: 't1', userId: 'u', name: 'faith')],
    );
    await _menu(tester, 'Compare versions');
    await tester.tap(_chip('ESV'));
    await tester.pumpAndSettle();

    expect(find.text('faith'), findsOneWidget,
        reason: 'three versions of verse 1, one set of tags');
  });

  group('a version removed while the chapter is open', () {
    final installed = StateProvider((ref) => ['KJV', 'NIV', 'ESV']);
    void remove(WidgetTester tester, String code) {
      final c = ProviderScope.containerOf(
          tester.element(find.byType(BibleChapterScreen)));
      c.read(installed.notifier).update((v) => [...v]..remove(code));
    }

    testWidgets('its verses are not left selected with no text', (tester) async {
      final promises = _FakePromises();
      // Only KJV has verse 2.
      await _pump(tester,
          installed: installed, promises: promises,
          versesFor: (v) => v == 'ESV' ? _versesFor('NIV') : _versesFor(v));
      await _menu(tester, 'Compare versions');
      await tester.tap(find.text('And the earth (KJV)'));
      await tester.pumpAndSettle();
      expect(find.text('Genesis 1:2'), findsOneWidget);
      remove(tester, 'KJV');
      await tester.pumpAndSettle();
      expect(find.text('Genesis 1:2'), findsNothing);
      expect(find.text('Save as promise'), findsNothing);
    });

    testWidgets('with none left, nothing stays selected', (tester) async {
      await _pump(tester, installed: installed, bibleOpen: true);
      final c = ProviderScope.containerOf(
          tester.element(find.byType(BibleChapterScreen)));
      c.read(installed.notifier).state = ['KJV'];
      await tester.pumpAndSettle();
      await _menuCompareSelect(tester);
      expect(find.text('Save as promise'), findsOneWidget);
      remove(tester, 'KJV');
      await tester.pumpAndSettle();
      expect(find.text('Save as promise'), findsNothing);
    });

    testWidgets('one put back takes the selection with it', (tester) async {
      await _pump(tester, installed: installed,
          versesFor: _passageVersesFor,
          keying: const {'MSG': VerseKeying.last});
      final c = ProviderScope.containerOf(
          tester.element(find.byType(BibleChapterScreen)));
      c.read(installed.notifier).state = ['KJV', 'MSG'];
      await tester.pumpAndSettle();
      await _menu(tester, 'Compare versions');
      // Whatever is chosen always covers whole rows of what is on the page.
      await tester.tap(find.text('Verse 1 (KJV)').evaluate().isEmpty
          ? _inPassage('Verse 1 (KJV)').first
          : find.text('Verse 1 (KJV)'));
      await tester.pumpAndSettle();
      expect(find.text('Genesis 1:1–2'), findsOneWidget);
    });

    testWidgets('the reader moves to one that is installed', (tester) async {
      await _pump(tester, installed: installed);
      remove(tester, 'KJV');
      await tester.pumpAndSettle();
      expect(_single('In the beginning (NIV)'), findsOneWidget);
    });

    testWidgets('compare keeps working with the rest', (tester) async {
      await _pump(tester, installed: installed);
      await _menu(tester, 'Compare versions');
      remove(tester, 'NIV');
      await tester.pumpAndSettle();
      await tester.tap(_chip('KJV')); // the last one: it stays
      await tester.pumpAndSettle();
      expect(_chip('KJV'), findsOneWidget);
      expect(find.text('In the beginning (KJV)'), findsOneWidget);
    });
  });

  testWidgets('a merged last row covers the same verses compared as alone',
      (tester) async {
    // Both file the closing verses 2-4 under 2; another version has all four.
    await _pump(tester,
        translations: const ['TLB', 'GNT'],
        chapterEnd: 4,
        keying: const {'TLB': VerseKeying.first, 'GNT': VerseKeying.first},
        versesFor: (v) => [_v(v, 1, 'One ($v)'), _v(v, 2, 'The rest ($v)')]);
    await _menu(tester, 'Compare versions');
    await tester.tap(find.textContaining('The rest (TLB)', findRichText: true));
    await tester.pumpAndSettle();
    expect(find.text('Genesis 1:2–4'), findsOneWidget);
  });

  testWidgets('with no verses to compare, the footer still shows',
      (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: ProviderScope(
          child: ChapterVerseList(
              verses: const [],
              highlights: const [],
              passages: const [],
              scrollController: controller,
              footer: const Text('Mark')),
        ),
      ),
    ));
    expect(find.text('Mark'), findsOneWidget);
  });

  group('passages', () {
    Future<void> pumpPassages(WidgetTester tester,
            {List<String> translations = const ['KJV', 'NIV']}) =>
        _pump(tester,
            translations: translations,
            versesFor: _passageVersesFor,
            keying: const {'MSG': VerseKeying.last});

    testWidgets('unselected verses are compared one by one', (tester) async {
      await pumpPassages(tester);
      await _menu(tester, 'Compare versions');

      expect(_top(tester, 'Verse 1 (NIV)'), lessThan(_top(tester, 'Verse 2 (KJV)')),
          reason: 'verse 1 in both versions, then verse 2');
    });

    testWidgets('selected verses are read, and compared, as one passage',
        (tester) async {
      await pumpPassages(tester);
      await _menu(tester, 'Compare versions');

      await tester.tap(find.text('Verse 2 (KJV)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Verse 3 (KJV)'));
      await tester.pumpAndSettle();

      // KJV 2–3 together, then NIV 2–3, and only then verse 4.
      expect(_richTop(tester, 'Verse 3 (KJV)'),
          _richTop(tester, 'Verse 2 (KJV)'),
          reason: 'one paragraph');
      expect(_richTop(tester, 'Verse 2 (NIV)'),
          greaterThan(_richTop(tester, 'Verse 3 (KJV)')));
      expect(_richTop(tester, 'Verse 4 (KJV)'),
          greaterThan(_richTop(tester, 'Verse 3 (NIV)')));
      // Each verse is numbered inside the passage.
      expect(_inPassage('2 Verse 2 (KJV) 3 Verse 3 (KJV)'), findsOneWidget);
      expect(find.text('Genesis 1:2–3'), findsOneWidget);
    });

    testWidgets('a selection with a gap is still one passage', (tester) async {
      await pumpPassages(tester);
      await _menu(tester, 'Compare versions');

      await tester.tap(find.text('Verse 1 (KJV)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Verse 3 (KJV)'));
      await tester.pumpAndSettle();

      expect(_inPassage('1 Verse 1 (KJV) 3 Verse 3 (KJV)'), findsOneWidget);
      expect(_richTop(tester, 'Verse 1 (NIV)'),
          greaterThan(_richTop(tester, 'Verse 3 (KJV)')));
      // Verse 2, not selected, follows on its own.
      expect(_top(tester, 'Verse 2 (KJV)'),
          greaterThan(_richTop(tester, 'Verse 3 (NIV)')));
    });

    testWidgets('tapping a selected passage clears all of it', (tester) async {
      await pumpPassages(tester);
      await _menu(tester, 'Compare versions');

      await tester.tap(find.text('Verse 2 (KJV)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Verse 3 (KJV)'));
      await tester.pumpAndSettle();
      await tester.tap(_inPassage('Verse 2 (KJV)').first);
      await tester.pumpAndSettle();

      expect(find.text('Genesis 1:2–3'), findsNothing);
      expect(_top(tester, 'Verse 2 (NIV)'),
          lessThan(_top(tester, 'Verse 3 (KJV)')),
          reason: 'back to one verse at a time');
    });

    testWidgets(
        'a version that runs verses together keeps them, and the others, whole',
        (tester) async {
      await pumpPassages(tester, translations: const ['KJV', 'MSG']);
      await _menu(tester, 'Compare versions');

      // The Message's 1–2 shows once, under KJV's 1 and 2 read together.
      expect(_inPassage('1 Verse 1 (KJV) 2 Verse 2 (KJV)'), findsOneWidget);
      expect(_inPassage('1–2 One and two (MSG)'), findsOneWidget);
      expect(_inPassage('3–4 Three and four (MSG)'), findsOneWidget);
      expect(_richTop(tester, 'One and two (MSG)'),
          greaterThan(_richTop(tester, 'Verse 2 (KJV)')));
      expect(find.text('Not available in this version'), findsNothing);
    });

    testWidgets('with The Message first, every KJV verse still shows',
        (tester) async {
      await pumpPassages(tester, translations: const ['KJV', 'MSG']);
      await _menu(tester, 'Compare versions');
      // Put KJV after The Message.
      await tester.tap(_chip('KJV'));
      await tester.pumpAndSettle();
      await tester.tap(_chip('KJV'));
      await tester.pumpAndSettle();

      for (var n = 1; n <= 4; n++) {
        expect(_inPassage('Verse $n (KJV)'), findsOneWidget);
      }
      expect(_richTop(tester, 'Verse 1 (KJV)'),
          greaterThan(_richTop(tester, 'One and two (MSG)')));
    });

    testWidgets('tapping a merged passage selects all of its verses',
        (tester) async {
      await pumpPassages(tester, translations: const ['KJV', 'MSG']);
      await _menu(tester, 'Compare versions');

      await tester.tap(_inPassage('One and two (MSG)'));
      await tester.pumpAndSettle();

      expect(find.text('Genesis 1:1–2'), findsOneWidget);
    });
  
    testWidgets('a promise from a merged passage keeps its whole text',
        (tester) async {
      final promises = _FakePromises();
      await _pump(tester,
          translations: const ['KJV', 'MSG'],
          versesFor: _passageVersesFor,
          keying: const {'MSG': VerseKeying.last},
          promises: promises);
      await _menu(tester, 'Compare versions');
      // Verse 3 alone is selected while KJV is the only version...
      await tester.tap(_chip('MSG'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Verse 3 (KJV)'));
      await tester.pumpAndSettle();
      // ...then The Message comes back, first, running 3 and 4 together.
      await tester.tap(_chip('MSG'));
      await tester.pumpAndSettle();
      await tester.tap(_chip('KJV'));
      await tester.pumpAndSettle();
      await tester.tap(_chip('KJV'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Save as promise'));
      await tester.pumpAndSettle();

      // The reference grows to what the text covers.
      expect(promises.saved, [('Genesis 1:3–4', 'Three and four (MSG)')]);
    });

    testWidgets('a promise takes the next version when the first lacks the verse',
        (tester) async {
      final promises = _FakePromises();
      await _pump(tester,
          translations: const ['KJV', 'NIV'], promises: promises);
      await _menu(tester, 'Compare versions');
      // Take KJV out and put it back: NIV, which has no verse 2, now leads.
      await tester.tap(_chip('KJV'));
      await tester.pumpAndSettle();
      await tester.tap(_chip('KJV'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('And the earth (KJV)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save as promise'));
      await tester.pumpAndSettle();

      expect(promises.saved, [('Genesis 1:2', 'And the earth (KJV)')]);
    });

    testWidgets('a reference names only the verses in the saved text',
        (tester) async {
      final promises = _FakePromises();
      // KJV has 1 and 2, NIV 2 and 3: neither has all three.
      await _pump(tester,
          translations: const ['KJV', 'NIV'], promises: promises,
          versesFor: (v) => [
                for (final n in v == 'KJV' ? [1, 2] : [2, 3])
                  _v(v, n, 'Verse $n ($v)'),
              ]);
      await _menu(tester, 'Compare versions');
      for (final verse in ['Verse 1 (KJV)', 'Verse 2 (KJV)', 'Verse 3 (NIV)']) {
        await tester.tap(_inPassage(verse).first);
        await tester.pumpAndSettle();
      }
      expect(find.text('Genesis 1:1–3'), findsOneWidget);
      await tester.tap(find.text('Save as promise'));
      await tester.pumpAndSettle();
      expect(promises.saved,
          [('Genesis 1:1–2', 'Verse 1 (KJV) Verse 2 (KJV)')]);
    });

    testWidgets('taking a version out drops a verse only it has',
        (tester) async {
      await _pump(tester, translations: const ['NIV', 'KJV']);
      await _menu(tester, 'Compare versions');
      await tester.tap(find.text('And the earth (KJV)'));
      await tester.pumpAndSettle();
      expect(find.text('Save as promise'), findsOneWidget);
      await tester.tap(_chip('KJV'));
      await tester.pumpAndSettle();
      expect(find.text('Save as promise'), findsNothing);
    });

    testWidgets('note markers show when the first version lacks the chapter',
        (tester) async {
      await _pump(tester,
          translations: const ['NONE', 'KJV'], noted: const {2});
      await _menu(tester, 'Compare versions');
      await tester.tap(_chip('NONE'));
      await tester.pumpAndSettle();
      await tester.tap(_chip('NONE'));
      await tester.pumpAndSettle();
      await tester.tap(_chip('KJV'));
      await tester.pumpAndSettle();
      await tester.tap(_chip('KJV'));
      await tester.pumpAndSettle();

      expect(
          tester
              .widgetList<SelectableChip>(find.byType(SelectableChip))
              .every((c) => c.isSelected),
          isTrue);
      expect(find.byIcon(Icons.sticky_note_2_outlined), findsOneWidget);
    });

    testWidgets('leaving compare drops verses the version being read lacks',
        (tester) async {
      await _pump(tester, translations: const ['KJV', 'NIV'],
          versesFor: (v) => v == 'KJV' ? _versesFor('NIV') : _versesFor('KJV'));
      await _menu(tester, 'Compare versions');
      await tester.tap(find.text('And the earth (KJV)'));
      await tester.pumpAndSettle();
      expect(find.text('Genesis 1:2'), findsOneWidget);
      await _menu(tester, 'Single version');

      expect(find.text('Genesis 1:2'), findsNothing);
    });
  });

  group('one version that runs verses together', () {
    Future<void> pumpMsg(WidgetTester tester,
            {PromiseRepository? promises, Set<int> noted = const {}}) =>
        _pump(tester,
            translations: const ['KJV'],
            versesFor: (_) => _passageVersesFor('MSG'),
            keying: const {'KJV': VerseKeying.last},
            promises: promises,
            noted: noted);

    testWidgets('numbers each row with the verses it covers', (tester) async {
      await pumpMsg(tester);
      expect(find.text('1–2'), findsOneWidget);
      expect(find.text('3–4'), findsOneWidget);
      expect(find.text('2'), findsNothing);
      expect(find.bySemanticsLabel('Verses 1–2'), findsOneWidget);
    });

    testWidgets('selects, saves and clears the row as a whole', (tester) async {
      final promises = _FakePromises();
      await pumpMsg(tester, promises: promises);
      await tester.tap(find.text('1–2'));
      await tester.pumpAndSettle();
      expect(find.text('Genesis 1:1–2'), findsOneWidget);
      await tester.tap(find.text('Save as promise'));
      await tester.pumpAndSettle();
      expect(promises.saved, [('Genesis 1:1–2', 'One and two (MSG)')]);
      await tester.tap(find.text('1–2'));
      await tester.pumpAndSettle();
      expect(find.text('Genesis 1:1–2'), findsNothing);
    });

    testWidgets('marks a note written on its unnumbered verse', (tester) async {
      await pumpMsg(tester, noted: const {1});
      expect(find.byIcon(Icons.sticky_note_2_outlined), findsOneWidget);
    });
  });
}
