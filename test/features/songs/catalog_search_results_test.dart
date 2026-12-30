// The catalog half of song search, as the user meets it: results, the songbook
// prompt, what each way of leaving that prompt does, and the states a network
// call can leave the screen in.
//
// Real database and repositories; only the HTTP service is faked, because the
// server is the one thing a widget test cannot have.

import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:notify/core/database/sync_database.dart';
import 'package:notify/core/sync/config/sync_config.dart';
import 'package:notify/core/sync/models/catalog_song.dart';
import 'package:notify/core/sync/providers/sync_providers.dart';
import 'package:notify/core/sync/services/api_interceptor.dart';
import 'package:notify/core/sync/services/auth_service.dart';
import 'package:notify/core/sync/services/catalog_api_service.dart';
import 'package:notify/features/songs/presentation/screens/song_search_screen.dart';
import 'package:notify/features/songs/presentation/widgets/catalog_search_results.dart';
import 'package:notify/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _userId = 'test-user';

/// A service whose answers each test supplies.
class _FakeCatalogApi extends CatalogApiService {
  _FakeCatalogApi({required super.config, required super.authService, required super.interceptor});

  Future<CatalogSearchPage> Function(String query, String? language, int offset) onSearch =
      (_, _, _) async => const CatalogSearchPage(songs: [], hasMore: false);
  Future<CatalogSong> Function(String id) onGetSong =
      (id) async => throw StateError('no song stubbed for $id');

  final searches = <String>[];

  @override
  Future<CatalogSearchPage> search(String query,
      {String? language, int limit = 20, int offset = 0}) {
    searches.add(query);
    return onSearch(query, language, offset);
  }

  @override
  Future<CatalogSong> getSong(String id) => onGetSong(id);
}

const _talavanchaku = CatalogSongSummary(
  id: 'cat-1',
  title: 'తలవంచకు నేస్తమా',
  titleEn: 'Talavanchaku nestamaa',
  language: 'te',
  book: 'Telugu Christian Songs',
  number: '12',
  snippet: 'తలవంచకు నేస్తమా నీ తలనెత్తి',
);
const _yehovaa = CatalogSongSummary(
  id: 'cat-2',
  title: 'యెహోవా మహిమ నీ మీద',
  titleEn: 'Yehovaa mahima nee meeda',
  language: 'te',
);

CatalogSong _full(CatalogSongSummary s) => CatalogSong(
      id: s.id,
      title: s.title,
      titleEn: s.titleEn,
      language: s.language,
      book: s.book,
      number: s.number,
      url: 'https://example.test/${s.id}',
      lyrics: 'lyrics of ${s.id}',
    );

void main() {
  late SyncDatabase db;
  late ProviderContainer container;
  late _FakeCatalogApi api;

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    WidgetController.hitTestWarningShouldBeFatal = true;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    db = SyncDatabase.forTesting(NativeDatabase.memory());
    final config = SyncConfig.fromEnvironment(apiBaseUrl: 'https://example.test');
    final auth = AuthService(prefs);
    api = _FakeCatalogApi(
      config: config,
      authService: auth,
      interceptor: ApiInterceptor(config: config, authService: auth),
    )..onGetSong = (id) async => _full([_talavanchaku, _yehovaa].firstWhere((s) => s.id == id));
    container = ProviderContainer(overrides: [
      syncDatabaseProvider.overrideWithValue(db),
      currentUserIdProvider.overrideWith((ref) => _userId),
      deviceIdProvider.overrideWith((ref) => 'test-device'),
      sharedPreferencesProvider.overrideWithValue(prefs),
      catalogApiServiceProvider.overrideWithValue(api),
    ]);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<T> run<T>(WidgetTester tester, Future<T> Function() body) async =>
      (await tester.runAsync(body)) as T;

  final query = ValueNotifier<String>('');

  Future<void> pump(WidgetTester tester, {String initialQuery = 'grace'}) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    query.value = initialQuery;
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: ValueListenableBuilder<String>(
              valueListenable: query,
              builder: (_, q, _) => CatalogSearchResults(query: q),
            ),
          ),
        ),
      ],
    );
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    ));
    await settle(tester);
  }

  void answerWith(List<CatalogSongSummary> songs, {bool hasMore = false}) {
    api.onSearch = (_, _, _) async => CatalogSearchPage(songs: songs, hasMore: hasMore);
  }

  Future<List<String>> libraryTitles(WidgetTester tester) => run(
      tester,
      () async => [
            for (final s in await container.read(songRepositoryProvider).getAllSongs(_userId)) s.title
          ]);

  testWidgets('shows what the catalog returned, with each song\'s book and number',
      (tester) async {
    answerWith([_talavanchaku, _yehovaa]);
    await pump(tester);

    expect(find.text('తలవంచకు నేస్తమా'), findsOneWidget);
    expect(find.text('Talavanchaku nestamaa'), findsOneWidget);
    expect(find.text('Telugu · Telugu Christian Songs #12'), findsOneWidget);
    expect(find.text('యెహోవా మహిమ నీ మీద'), findsOneWidget);
    expect(find.byTooltip('Add to my library'), findsNWidgets(2));
  });

  group('coming back to the results does not bring the keyboard up', () {
    Future<void> search(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final router = GoRouter(routes: [
        GoRoute(path: '/', builder: (_, _) => const SongSearchScreen()),
        for (final path in ['/songs/:id', '/songs/catalog/:id'])
          GoRoute(path: path, builder: (_, _) => const Scaffold(body: Text('a song'))),
      ]);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ));
      await settle(tester);
      expect(tester.testTextInput.isVisible, isTrue,
          reason: 'opening search is still for typing');
      await tester.enterText(find.byType(TextField), 'grace');
      await tester.pump(const Duration(milliseconds: 500));
      await settle(tester);
    }

    Future<void> openAndComeBack(WidgetTester tester, Finder song) async {
      await tester.tap(song);
      await tester.pumpAndSettle();
      expect(find.text('a song'), findsOneWidget);
      GoRouter.of(tester.element(find.text('a song'))).pop();
      await tester.pumpAndSettle();
      await settle(tester);
      expect(find.text('a song'), findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.text('grace'), findsOneWidget, reason: 'the search is kept');
      // Tapping the field still brings it up.
      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
    }

    testWidgets('from a song of your own', (tester) async {
      await run(tester, () => container
          .read(songRepositoryProvider)
          .createSong(userId: _userId, title: 'Amazing Grace'));
      await search(tester);
      await openAndComeBack(tester, find.text('Amazing Grace'));
    });

    testWidgets('from a catalog song', (tester) async {
      answerWith([_talavanchaku]);
      await search(tester);
      await tester.tap(find.text('Catalog'));
      await settle(tester);
      await openAndComeBack(tester, find.text('Talavanchaku nestamaa'));
    });

    testWidgets('from the songbook prompt, then from the song added',
        (tester) async {
      answerWith([_talavanchaku]);
      await search(tester);
      await tester.tap(find.text('Catalog'));
      await settle(tester);
      await tester.tap(find.byTooltip('Add to my library'));
      await settle(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create Song'));
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Select Songbook'), findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      await openAndComeBack(tester, find.text('Open song'));
      await openAndComeBack(tester, find.text('In your library'));
    });
  });

  testWidgets('a query under two characters shows the prompt and asks nothing',
      (tester) async {
    await pump(tester, initialQuery: 'a');

    expect(find.text('Type at least two letters to search the song catalog.'), findsOneWidget);
    expect(api.searches, isEmpty);
  });

  testWidgets('no results says so', (tester) async {
    answerWith([]);
    await pump(tester);

    expect(find.text('No songs found'), findsOneWidget);
  });

  testWidgets('a failed search offers Retry, and Retry works', (tester) async {
    api.onSearch = (_, _, _) async => throw Exception('Failed host lookup');
    await pump(tester);

    expect(find.text("Couldn't search the song catalog. Check your connection and try again."),
        findsOneWidget);

    answerWith([_talavanchaku]);
    await tester.tap(find.text('Retry'));
    await settle(tester);

    expect(find.text('తలవంచకు నేస్తమా'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('picking a language searches again with it', (tester) async {
    final languages = <String?>[];
    api.onSearch = (_, lang, _) async {
      languages.add(lang);
      return const CatalogSearchPage(songs: [], hasMore: false);
    };
    await pump(tester);

    await tester.tap(find.text('Telugu'));
    await settle(tester);
    await tester.tap(find.text('All'));
    await settle(tester);

    expect(languages, [null, 'te', null]);
  });

  testWidgets('a slow answer to an old query never replaces the newer one',
      (tester) async {
    final slow = Completer<CatalogSearchPage>();
    final fast = Completer<CatalogSearchPage>();
    api.onSearch = (q, _, _) => q == 'gra' ? slow.future : fast.future;
    await pump(tester, initialQuery: 'gra');

    query.value = 'grace';
    await tester.pump();
    await settle(tester);
    fast.complete(const CatalogSearchPage(songs: [_yehovaa], hasMore: false));
    await settle(tester);
    // The older search finishes last, with different results.
    slow.complete(const CatalogSearchPage(songs: [_talavanchaku], hasMore: false));
    await settle(tester);

    expect(find.text('యెహోవా మహిమ నీ మీద'), findsOneWidget);
    expect(find.text('తలవంచకు నేస్తమా'), findsNothing,
        reason: 'the stale response must be dropped');
  });

  testWidgets('Show more appends the next page from the right offset', (tester) async {
    final offsets = <int>[];
    api.onSearch = (_, _, offset) async {
      offsets.add(offset);
      return offset == 0
          ? const CatalogSearchPage(songs: [_talavanchaku], hasMore: true)
          : const CatalogSearchPage(songs: [_yehovaa], hasMore: false);
    };
    await pump(tester);

    await tester.tap(find.text('Show more'));
    await settle(tester);

    expect(offsets, [0, 1], reason: 'the second page starts after the first');
    expect(find.text('తలవంచకు నేస్తమా'), findsOneWidget);
    expect(find.text('యెహోవా మహిమ నీ మీద'), findsOneWidget);
    expect(find.text('Show more'), findsNothing, reason: 'no further page');
  });

  group('adding to the library', () {
    testWidgets('asks which songbook before adding anything', (tester) async {
      answerWith([_talavanchaku]);
      await pump(tester);

      await tester.tap(find.byTooltip('Add to my library'));
      await settle(tester);

      expect(find.text('Select Songbook'), findsOneWidget);
      expect(await libraryTitles(tester), isEmpty, reason: 'nothing is added until confirmed');
    });

    testWidgets('closing the prompt cancels: nothing is added', (tester) async {
      answerWith([_talavanchaku]);
      await pump(tester);
      await tester.tap(find.byTooltip('Add to my library'));
      await settle(tester);

      await tester.tap(find.text('Cancel'));
      await settle(tester);
      // The dialog route's exit transition outlasts a short settle.
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Select Songbook'), findsNothing);
      expect(await libraryTitles(tester), isEmpty);
      expect(find.text('Added to your library'), findsNothing);
      expect(find.byTooltip('Add to my library'), findsOneWidget, reason: 'still addable');
    });

    testWidgets('"No Songbook" adds the song at the root', (tester) async {
      answerWith([_talavanchaku]);
      await pump(tester);
      await tester.tap(find.byTooltip('Add to my library'));
      await settle(tester);

      await tester.tap(find.text('Create Song'));
      await settle(tester);

      expect(await libraryTitles(tester), ['తలవంచకు నేస్తమా']);
      final saved = (await run(tester,
              () => container.read(songRepositoryProvider).getAllSongs(_userId)))
          .single;
      expect(saved.folderId, isNull);
      expect(saved.catalogSongId, 'cat-1');
      expect(find.text('Added to your library'), findsOneWidget);
      expect(find.text('In your library'), findsOneWidget,
          reason: 'the row flips from Add to In your library');
      expect(find.byTooltip('Add to my library'), findsNothing);
    });

    testWidgets('choosing a songbook files the song there and says where',
        (tester) async {
      final hymns = await run(
          tester,
          () async => (await container
                  .read(folderRepositoryProvider)
                  .createFolder(name: 'Hymns', userId: _userId, type: 'song'))
              .id);
      answerWith([_talavanchaku]);
      await pump(tester);
      await tester.tap(find.byTooltip('Add to my library'));
      await settle(tester);

      await tester.tap(find.text('Hymns'));
      await tester.pump();
      await tester.tap(find.text('Create Song'));
      await settle(tester);

      final saved = (await run(tester,
              () => container.read(songRepositoryProvider).getAllSongs(_userId)))
          .single;
      expect(saved.folderId, hymns);
      final linked = await run(
          tester,
          () => container
              .read(songFolderRepositoryProvider)
              .getLinkedFolderIds(saved.id));
      expect(linked, [hymns]);
      expect(find.text('Added to Hymns'), findsOneWidget);
    });

    testWidgets('a song already in the library shows In your library, not Add',
        (tester) async {
      await run(
          tester,
          () => container.read(songRepositoryProvider).createSong(
                userId: _userId,
                title: 'తలవంచకు నేస్తమా',
                catalogSongId: 'cat-1',
              ));
      answerWith([_talavanchaku, _yehovaa]);
      await pump(tester);

      expect(find.text('In your library'), findsOneWidget);
      expect(find.byTooltip('Add to my library'), findsOneWidget,
          reason: 'only the other song can still be added');
    });

    testWidgets('a failed add says so and adds nothing', (tester) async {
      api.onGetSong = (_) async => throw Exception('Failed host lookup');
      answerWith([_talavanchaku]);
      await pump(tester);
      await tester.tap(find.byTooltip('Add to my library'));
      await settle(tester);

      await tester.tap(find.text('Create Song'));
      await settle(tester);

      expect(find.text("Couldn't add this song. Check your connection and try again."),
          findsOneWidget);
      expect(await libraryTitles(tester), isEmpty);
      expect(find.byTooltip('Add to my library'), findsOneWidget, reason: 'can try again');
    });
  });
}
