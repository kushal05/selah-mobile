// Verse lists: the repository, the screens, and what the lock screen is given.

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:notify/core/database/sync_database.dart';
import 'package:notify/core/services/home_widget_service.dart';
import 'package:notify/core/sync/providers/sync_providers.dart';
import 'package:notify/core/sync/services/auth_service.dart';
import 'package:notify/core/theme/app_theme.dart';
import 'package:notify/features/bible/presentation/providers/bible_providers.dart';
import 'package:notify/features/home/data/services/widget_data_publisher.dart';
import 'package:notify/features/home/presentation/providers/widget_data_provider.dart';
import 'package:notify/features/home/presentation/providers/widget_sync_coordinator.dart';
import 'package:notify/features/prayers/presentation/providers/pray_today_provider.dart';
import 'package:notify/features/verse_lists/data/verse_list_repository.dart';
import 'package:notify/features/verse_lists/presentation/providers/verse_list_providers.dart';
import 'package:notify/features/verse_lists/presentation/screens/verse_list_screen.dart';
import 'package:notify/features/verse_lists/presentation/screens/verse_lists_screen.dart';
import 'package:notify/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

NewVerse _verse(String reference, [String content = 'text']) => (
      reference: reference,
      content: content,
      translation: 'NIV',
      promiseId: null,
    );

void main() {
  late SyncDatabase db;
  late ProviderContainer container;
  late VerseListRepository repo;

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    db = SyncDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(overrides: [
      syncDatabaseProvider.overrideWithValue(db),
      currentUserIdProvider.overrideWith((ref) => 'user-1'),
      deviceIdProvider.overrideWith((ref) => 'device-1'),
      defaultBibleVersionProvider.overrideWithValue('NIV'),
      bibleTranslationsProvider.overrideWithValue(['NIV']),
      sharedPreferencesProvider
          .overrideWithValue(await SharedPreferences.getInstance()),
    ]);
    await container.read(authServiceProvider).saveToken(AuthToken(
        accessToken: 'a', expiresAt: DateTime(2100), userId: 'user-1'));
    repo = container.read(verseListRepositoryProvider);
  });
  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<List<String>> references(String list) async =>
      [for (final i in await repo.getItems(list)) i.reference];

  group('repository', () {
    test('adds in order, skips what is there, and knows where verses are',
        () async {
      final id = await repo.createList('Peace');
      expect(await repo.addVerses(id, [_verse('John 14:27'), _verse('Psalm 4')]),
          2);
      expect(
          await repo.addVerses(
              id, [_verse('John 14:27'), _verse('My note'), _verse('My note')]),
          1);
      final items = await repo.getItems(id);
      expect(items.map((i) => (i.reference, i.position, i.bookId, i.verseStart)),
          [('John 14:27', 0, 43, 27), ('Psalm 4', 1, 19, null), ('My note', 2, null, null)]);
    });

    test('reordering writes only what moved', () async {
      final id = await repo.createList('A');
      await repo.addVerses(id, [for (final r in 'abcd'.split('')) _verse(r)]);
      final ids = [for (final i in await repo.getItems(id)) i.id];
      await db.delete(db.oplog).go();
      await repo.reorder(id, [ids[1], ids[0], ids[2], ids[3]]);
      expect(await references(id), ['b', 'a', 'c', 'd']);
      expect(await db.select(db.oplog).get(), hasLength(2));
    });

    test('deleting a list deletes its verses, on every device', () async {
      final keep = await repo.createList('Keep');
      final gone = await repo.createList('Gone');
      await repo.addVerses(keep, [_verse('a')]);
      await repo.addVerses(gone, [_verse('b'), _verse('c')]);
      await db.delete(db.oplog).go();
      await repo.deleteList(gone);
      expect((await repo.watchLists().first).map((l) => l.name), ['Keep']);
      await expectLater(repo.addVerses(gone, [_verse('d')]), throwsStateError,
          reason: 'not the same as having the verse already');
      expect(await repo.watchCounts().first, {keep: 1});
      final ops = await db.select(db.oplog).get();
      expect(ops.map((o) => '${o.operation} ${o.entityType}'), [
        'DELETE verse_list_item', 'DELETE verse_list_item', 'DELETE verse_list',
      ]);
    });
  });

  group('lock screen', () {
    late Map<String, Object?> published;
    late List<String> updated;

    setUp(() {
      published = {};
      updated = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('home_widget'),
              (call) async {
        final args = (call.arguments as Map?) ?? {};
        if (call.method == 'saveWidgetData') {
          published[args['id'] as String] = args['data'];
        }
        if (call.method == 'updateWidget') {
          updated.add('${args['qualifiedAndroidName']}');
        }
        return true;
      });
    });

    Map<String, dynamic> shown() =>
        jsonDecode(published['lock_verses']! as String) as Map<String, dynamic>;
    Future<void> publish(String user) =>
        container.read(widgetDataPublisherProvider).publishAll(userId: user);

    test('shows the chosen list, else the first, and nothing after logout',
        () async {
      await publish('user-1');
      expect(shown()['verses'], isEmpty);

      final first = await repo.createList('First');
      final second = await repo.createList('Second');
      await repo.addVerses(first, [_verse('a')]);
      await repo.addVerses(second, [_verse('John 3:16', 'For God'), _verse('x')]);
      await publish('user-1');
      expect(shown()['list'], 'First');

      await container.read(lockScreenVersesProvider.notifier).update(
          listId: second, intervalHours: 6, notification: true);
      await publish('user-1');
      final ids = [
        for (final v in shown()['verses'] as List) (v as Map).remove('id'),
      ];
      expect(ids.toSet(), hasLength(2), reason: 'the widget tells them apart by id');
      expect({...shown(), 'verses': [
        for (final v in shown()['verses'] as List) {...v as Map}..remove('id'),
      ]}, {
        'list': 'Second', 'intervalHours': 6, 'notification': true,
        'version': 'NIV',
        'verses': [
          {'text': 'For God', 'reference': 'John 3:16 (NIV)', 'book': 43,
            'chapter': 3, 'verse': 16},
          {'text': 'text', 'reference': 'x (NIV)', 'book': null,
            'chapter': null, 'verse': null},
        ],
      });
      expect(updated, contains(
          'com.example.notify.widgets.VerseListWidgetProvider'));

      await repo.deleteList(second);
      await publish('user-1');
      expect(shown()['list'], 'First', reason: 'the chosen list is gone');

      await publish('default-user-id');
      expect(shown()['verses'], isEmpty);
      expect(shown()['notification'], isFalse);
    });

    test('a publish still under way at sign-out writes nothing after it',
        () async {
      final gate = Completer<void>();
      final late = WidgetDataPublisher(
        noteRepo: container.read(noteRepositoryProvider),
        noteBlockRepo: container.read(noteBlockRepositoryProvider),
        prayerRepo: container.read(prayerRepositoryProvider),
        prayTodayService: container.read(prayTodayServiceProvider),
        lockVerses: () async {
          await gate.future;
          return const LockVerses(
              listName: 'Private', intervalHours: 24, notification: true,
              verses: []);
        },
      );
      final under = late.publishAll(userId: 'user-1');
      await publish('');
      final cleared = {...published};
      gate.complete();
      await under;
      expect(published, cleared);
      expect(shown()['list'], isNot('Private'));
    });

    test('editing the shown list publishes it by itself', () async {
      final id = await repo.createList('L');
      container.read(widgetSyncCoordinatorProvider);
      await Future<void>.delayed(const Duration(milliseconds: 900));
      published.clear();
      await repo.addVerses(id, [_verse('a')]);
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(shown()['verses'], hasLength(1));
    });

    test('a session the server ends takes the verses down; launch does not',
        () async {
      final auth = container.read(authServiceProvider);
      final id = await repo.createList('L');
      await repo.addVerses(id, [_verse('a')]);
      container.read(widgetSyncCoordinatorProvider);
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(shown()['verses'], hasLength(1));

      // Launch: signed in, the id not known yet.
      final user = container.read(currentUserIdProvider.notifier);
      user.state = 'default-user-id';
      container.read(widgetSyncCoordinatorProvider).publishNow();
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(shown()['verses'], hasLength(1));
      user.state = 'user-1';

      await auth.clearToken(); // the user id stays as it was
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(shown()['verses'], isEmpty);
    });

    test('the next account has not asked for its verses to be shown', () async {
      await container
          .read(lockScreenVersesProvider.notifier)
          .update(notification: true);
      container.read(currentUserIdProvider.notifier).state = 'user-2';
      expect(container.read(lockScreenVersesProvider).notification, isFalse);
      container.read(currentUserIdProvider.notifier).state = 'user-1';
      expect(container.read(lockScreenVersesProvider).notification, isTrue);
    });

    test('a tapped verse opens its chapter in the reader\'s version', () {
      String? path(String uri) =>
          HomeWidgetService.widgetUriToAppPath(Uri.parse(uri));
      expect(
          path('selah://widget/verse?book=43&chapter=3&verse=16&version=NIV'),
          '/bible/chapter?bookId=43&chapter=3&translation=NIV&verse=16');
      expect(path('selah://widget/verse?book=19&chapter=4'),
          '/bible/chapter?bookId=19&chapter=4');
      expect(path('selah://widget/verse?book=x'), '/bible/lists');
      expect(path('selah://widget/verse-lists'), '/bible/lists');
    });
  });

  group('screens', () {
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 60)));
        await tester.pump(const Duration(milliseconds: 400));
      }
    }

    Future<void> pump(WidgetTester tester, String at) async {
      final router = GoRouter(initialLocation: at, routes: [
        GoRoute(
          path: '/bible/lists',
          builder: (_, _) => const VerseListsScreen(),
          routes: [
            GoRoute(
                path: ':id',
                builder: (_, s) =>
                    VerseListScreen(listId: s.pathParameters['id']!)),
          ],
        ),
        GoRoute(
            path: '/bible/chapter',
            builder: (_, s) => Text('chapter ${s.uri.query}')),
      ]);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: AppTheme.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      ));
      await settle(tester);
    }

    testWidgets('make a list from the empty screen and land in it',
        (tester) async {
      await pump(tester, '/bible/lists');
      expect(find.text('No verse lists yet'), findsOneWidget);
      await tester.tap(find.text('New list'));
      await settle(tester);
      await tester.enterText(find.byType(TextField), 'Peace');
      await tester.pump();
      await tester.tap(find.text('Create'));
      await settle(tester);
      expect(find.text('This list is empty'), findsOneWidget);
      expect(find.text('Peace'), findsWidgets);
    });

    testWidgets('add promises, then remove one and open another',
        (tester) async {
      late String id;
      await tester.runAsync(() async {
        id = await repo.createList('Mine');
        for (final r in ['Isaiah 41:10', 'John 14:27']) {
          await container.read(promiseRepositoryProvider).createPromise(
              userId: 'user-1', reference: r, content: 'content of $r');
        }
      });
      await pump(tester, '/bible/lists/$id');
      await tester.tap(find.byTooltip('Add from promises'));
      await settle(tester);
      await tester.tap(find.text('Isaiah 41:10'));
      await tester.tap(find.text('John 14:27'));
      await tester.pump();
      await tester.tap(find.text('Add 2'));
      await settle(tester);
      expect(find.byType(ListTile), findsNWidgets(2));

      // Both are in the list now, so there is nothing left to offer.
      await tester.tap(find.byTooltip('Add from promises'));
      await settle(tester);
      expect(find.text('No other saved promises to add'), findsOneWidget);

      await tester.tap(find.descendant(
          of: find.widgetWithText(ListTile, 'Isaiah 41:10'),
          matching: find.byTooltip('Remove')));
      await settle(tester);
      expect(find.text('Isaiah 41:10'), findsNothing);
      await tester.tap(find.text('John 14:27'));
      await settle(tester);
      expect(
          find.text('chapter bookId=43&chapter=14&translation=NIV&verse=27'),
          findsOneWidget);
    });
  });
}
