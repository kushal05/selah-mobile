// Verse lists: the repository, the screens, and what the lock screen is given.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;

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
import 'package:notify/features/bible/domain/models/bible_version_info.dart';
import 'package:notify/features/bible/domain/services/verse_spans.dart';
import 'package:notify/features/bible/presentation/providers/bible_providers.dart';
import 'package:notify/features/home/data/services/widget_data_publisher.dart';
import 'package:notify/features/home/presentation/providers/widget_data_provider.dart';
import 'package:notify/features/home/presentation/providers/widget_sync_coordinator.dart';
import 'package:notify/features/prayers/presentation/providers/pray_today_provider.dart';
import 'package:notify/features/verse_lists/data/verse_list_repository.dart';
import 'package:notify/features/verse_lists/domain/verse_widget_style.dart';
import 'package:notify/features/verse_lists/presentation/providers/verse_list_providers.dart';
import 'package:notify/features/verse_lists/presentation/screens/verse_list_screen.dart';
import 'package:notify/features/verse_lists/presentation/screens/verse_lists_screen.dart';
import 'package:notify/features/verse_lists/presentation/screens/verse_widget_appearance_screen.dart';
import 'package:notify/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

NewVerse _verse(String reference, [String content = 'text']) => (
      reference: reference,
      content: content,
      translation: 'NIV',
      promiseId: null,
    );

/// The weight a font file has unless told otherwise (OS/2 usWeightClass, and the
/// default of its weight axis, which must agree).
int _weight(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final tables = {
    for (var i = 0; i < data.getUint16(4); i++)
      String.fromCharCodes(bytes, 12 + i * 16, 16 + i * 16):
          data.getUint32(20 + i * 16),
  };
  final weight = data.getUint16(tables['OS/2']! + 4);
  if (tables['fvar'] case final fvar?) {
    final axis = fvar + data.getUint16(fvar + 4);
    expect(String.fromCharCodes(bytes, axis, axis + 4), 'wght');
    expect(data.getInt32(axis + 8) / 65536, weight);
  }
  return weight;
}

/// The real lists, whose saves can be made to wait.
class _Lists extends VerseListRepository {
  _Lists(super.db, super.deviceId, super.userId);
  Completer<void>? hold;
  Completer<void>? holdItems;

  @override
  Future<List<VerseListItem>> getItems(String listId) async {
    await holdItems?.future;
    return super.getItems(listId);
  }

  @override
  Future<int> addVerses(String listId, List<NewVerse> verses) async {
    await hold?.future;
    return super.addVerses(listId, verses);
  }
}

class _FakeVersion extends Fake implements BibleVersionInfo {}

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
      verseListRepositoryProvider.overrideWith((ref) => _Lists(
          ref.watch(syncDatabaseProvider),
          ref.watch(deviceIdProvider),
          ref.watch(currentUserIdProvider))),
      defaultBibleVersionProvider.overrideWithValue('NIV'),
      bibleTranslationsProvider.overrideWithValue(['NIV']),
      installedBibleVersionsProvider.overrideWithValue([_FakeVersion()]),
      // John 3 in a version that runs verses 16 and 17 together and lacks 19.
      bibleVerseSpansProvider.overrideWith((ref, at) =>
          at == (bookId: 43, chapter: 3, translation: 'NIV')
              ? const [
                  VerseSpan(15, 15, 'fifteen'),
                  VerseSpan(16, 17, 'sixteen and seventeen'),
                  VerseSpan(18, 18, 'eighteen'),
                ]
              : const []),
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
        'style': {
          'transparency': 0, 'colors': 'auto', 'verseSize': 0,
          'verseFont': '', 'referenceSize': 13, 'referenceFont': '',
          'centered': false, 'buttons': true,
        },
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

    test('the chosen look is kept, published, and each user\'s own', () async {
      const style = VerseWidgetStyle(
        transparency: 60,
        colors: WidgetColors.dark,
        verseSize: WidgetTextSize.large,
        verseFont: WidgetFont.serif,
        referenceSize: WidgetTextSize.small,
        referenceFont: WidgetFont.typewriter,
        centered: true,
        buttons: false,
      );
      await container
          .read(lockScreenVersesProvider.notifier)
          .update(style: style);
      await container
          .read(lockScreenVersesProvider.notifier)
          .update(intervalHours: 6);
      container.invalidate(lockScreenVersesProvider);
      expect(container.read(lockScreenVersesProvider).style, style);

      const sent = {
        'transparency': 60, 'colors': 'dark', 'verseSize': 22,
        'verseFont': 'serif', 'referenceSize': 11,
        'referenceFont': 'monospace', 'centered': true, 'buttons': false,
      };
      await publish('user-1');
      expect(shown()['style'], sent, reason: 'also with no list yet');
      await repo.createList('L');
      await publish('user-1');
      expect(shown()['style'], sent);

      container.read(currentUserIdProvider.notifier).state = 'user-2';
      expect(container.read(lockScreenVersesProvider).style,
          const VerseWidgetStyle());
    });

    test('every look survives being stored; nonsense is the default', () {
      const base = VerseWidgetStyle();
      for (final s in [
        for (final v in WidgetFont.values)
          base.copyWith(verseFont: v, referenceFont: v),
        for (final v in WidgetTextSize.values) base.copyWith(verseSize: v),
        for (final v in WidgetTextSize.values.skip(1))
          base.copyWith(referenceSize: v),
        for (final v in WidgetColors.values) base.copyWith(colors: v),
      ]) {
        final back = VerseWidgetStyle.decode(s.encode());
        expect(back, s);
        expect(back.referenceSize, s.referenceSize);
      }
      final pubspec = File('pubspec.yaml').readAsStringSync();
      for (final f in WidgetFont.values.where((f) =>
          f.family.startsWith(RegExp('[A-Z]')))) {
        final font = File('assets/fonts/${f.family}.ttf');
        expect(font.existsSync(), isTrue,
            reason: 'the widget looks for it there');
        // It draws a font at its default weight: 200 is too thin to read.
        expect(_weight(font.readAsBytesSync()), 400, reason: f.family);
        expect(pubspec, contains('- asset: assets/fonts/${f.family}.ttf'));
      }
      for (final bad in [null, '', '[]', '{', '{"transparency":"x","verseSize":7}']) {
        expect(VerseWidgetStyle.decode(bad), base);
      }
      expect(VerseWidgetStyle.decode('{"transparency":900}').transparency, 100);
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
      expect(path('selah://widget/verse-appearance'),
          '/home/settings/lock-screen-verses/appearance');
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
            path: '/appearance',
            builder: (_, _) => const VerseWidgetAppearanceScreen()),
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
      await tester.tap(find.byTooltip('Add verses'));
      await settle(tester);
      await tester.tap(find.text('Add from promises').last);
      await settle(tester);
      await tester.tap(find.text('Isaiah 41:10'));
      await tester.tap(find.text('John 14:27'));
      await tester.pump();
      await tester.tap(find.text('Add 2'));
      await settle(tester);
      expect(find.byType(ListTile), findsNWidgets(2));

      // Both are in the list now, so there is nothing left to offer.
      await tester.tap(find.byTooltip('Add verses'));
      await settle(tester);
      await tester.tap(find.text('Add from promises').last);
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

    Future<void> pick(WidgetTester tester, List<int> verses) async {
      final book = find.widgetWithText(FilterChip, 'Joh');
      await tester.ensureVisible(book);
      await tester.pump();
      await tester.tap(book);
      await settle(tester);
      await tester.tap(find.text('3'));
      await settle(tester);
      for (final v in verses) {
        await tester.tap(find.text('$v'));
        await tester.pump();
      }
      await tester.tap(find.text('OK'));
      await settle(tester);
    }

    testWidgets('add from the Bible: from the empty list, then from +',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      late String id;
      await tester.runAsync(() async => id = await repo.createList('Mine'));
      await pump(tester, '/bible/lists/$id');

      await tester.tap(find.text('Choose from the Bible'));
      await settle(tester);
      await pick(tester, [17, 18]);
      expect(find.text('Added to Mine'), findsOneWidget);
      final item =
          (await tester.runAsync(() => repo.getItems(id)))!.single;
      expect(
          (item.reference, item.content, item.translation, item.bookId,
              item.chapter, item.verseStart, item.verseEnd),
          ('John 3:16–18', 'sixteen and seventeen eighteen', 'NIV', 43, 3, 16, 18));

      Future<void> again(List<int> verses) async {
        await tester.pump(const Duration(seconds: 5));
        await settle(tester);
        await tester.tap(find.byTooltip('Add verses'));
        await settle(tester);
        await tester.tap(find.text('Choose from the Bible'));
        await settle(tester);
        await pick(tester, verses);
      }

      await again([16, 18]);
      expect(find.text('Already in Mine'), findsOneWidget);
      await again([19]);
      expect(find.textContaining('NIV does not have that verse'), findsOneWidget);
      expect(await tester.runAsync(() => repo.getItems(id)), hasLength(1));
    });

    testWidgets('leaving while a verse is being added is not a failure',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final id = (await tester.runAsync(() => repo.createList('Mine')))!;
      final gate = (repo as _Lists).hold = Completer<void>();
      await pump(tester, '/bible/lists/$id');
      await tester.tap(find.text('Choose from the Bible'));
      await settle(tester);
      await pick(tester, [18]);
      GoRouter.of(tester.element(find.byType(VerseListScreen)))
          .go('/bible/lists');
      await settle(tester);
      expect(find.byType(VerseListScreen), findsNothing);
      gate.complete();
      await settle(tester);
      expect(find.text('Added to Mine'), findsOneWidget);
      expect(await tester.runAsync(() => repo.getItems(id)), hasLength(1));
    });

    testWidgets('leaving while promises are looked up is not a failure',
        (tester) async {
      final id = (await tester.runAsync(() => repo.createList('Mine')))!;
      await pump(tester, '/bible/lists/$id');
      final gate = (repo as _Lists).holdItems = Completer<void>();
      await tester.tap(find.text('Add from promises'));
      await settle(tester);
      GoRouter.of(tester.element(find.byType(VerseListScreen)))
          .go('/bible/lists');
      await settle(tester);
      gate.complete();
      await settle(tester);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('widget appearance: changes show, save and reset',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pump(tester, '/appearance');
      VerseWidgetStyle saved() => container.read(lockScreenVersesProvider).style;
      Text sample() => tester.widget(find.textContaining('my shepherd'));
      Future<void> choose(String setting, String value) async {
        await tester.tap(find.text(setting));
        await settle(tester);
        await tester.tap(find.text(value).last);
        await settle(tester);
      }

      expect(find.text('Reset to default look'), findsNothing);
      await tester.drag(find.byType(Slider), const Offset(600, 0));
      await settle(tester);
      expect(saved().transparency, 100);
      expect(find.text('100%'), findsOneWidget);
      await choose('Colors', 'Light text');
      await choose('Verse size', 'Extra large');
      await choose('Verse font', 'Serif');
      await choose('Reference size', 'Large');
      await choose('Reference font', 'Typewriter');
      await tester.tap(find.text('Center the text'));
      await tester.tap(find.text('Next and previous buttons'));
      await settle(tester);
      expect(
          saved(),
          const VerseWidgetStyle(
            transparency: 100,
            colors: WidgetColors.dark,
            verseSize: WidgetTextSize.extraLarge,
            verseFont: WidgetFont.serif,
            referenceSize: WidgetTextSize.large,
            referenceFont: WidgetFont.typewriter,
            centered: true,
            buttons: false,
          ));
      expect(sample().style!.fontSize, 28);
      expect(sample().style!.fontFamily, 'serif');
      expect(sample().textAlign, TextAlign.center);

      await tester.tap(find.text('Reset to default look'));
      await settle(tester);
      expect(saved(), const VerseWidgetStyle());
      expect(tester.takeException(), isNull);
    });
  });
}
