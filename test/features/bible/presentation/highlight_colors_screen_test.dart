// The highlight colours screen edits the synced list, and the reader's panel
// offers that list.

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notify/core/database/sync_database.dart';
import 'package:notify/core/sync/providers/sync_providers.dart';
import 'package:notify/core/theme/app_theme.dart';
import 'package:notify/features/bible/domain/models/bible_highlight_entity.dart';
import 'package:notify/features/bible/presentation/providers/bible_chapter_providers.dart';
import 'package:notify/features/bible/presentation/screens/highlight_colors_screen.dart';
import 'package:notify/features/bible/presentation/widgets/verse_selection_panel.dart';
import 'package:notify/l10n/app_localizations.dart';

void main() {
  late SyncDatabase db;
  late ProviderContainer container;

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);
  setUp(() {
    db = SyncDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(overrides: [
      syncDatabaseProvider.overrideWithValue(db),
      currentUserIdProvider.overrideWith((ref) => 'user-1'),
      deviceIdProvider.overrideWith((ref) => 'device-1'),
    ]);
  });
  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  Future<void> pump(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(600, 1000) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: child,
      ),
    ));
    await settle(tester);
  }

  Future<List<HighlightColor>> saved(WidgetTester tester) async =>
      (await tester.runAsync(
          () => container.read(highlightPaletteRepositoryProvider).watch().first))!;

  Future<void> save(WidgetTester tester, List<HighlightColor> colors) =>
      tester.runAsync(() =>
          container.read(highlightPaletteRepositoryProvider).save(colors));

  Future<void> menu(WidgetTester tester, String colour, String item) async {
    await tester.tap(find.descendant(
        of: find.widgetWithText(ListTile, colour),
        matching: find.byTooltip('More options')));
    await settle(tester);
    await tester.tap(find.text(item).last);
    await settle(tester);
  }

  Widget panel({List<BibleHighlightEntity> highlights = const []}) => Scaffold(
        body: VerseSelectionPanel(
          reference: 'John 3:16',
          bookId: 43,
          chapter: 3,
          selected: const {16},
          highlights: highlights,
          onColor: (_) {},
          onRemoveHighlight: () {},
          onClose: () {},
          onSaveAsPromise: () {},
          onAddToNotes: () {},
          onAddToList: () {},
        ),
      );

  Iterable<String> swatches(WidgetTester tester) => tester
      .widgetList<Semantics>(find.byWidgetPredicate((w) =>
          w is Semantics &&
          (w.properties.label ?? '').contains(' highlight')))
      .map((s) => s.properties.label!.replaceAll(' highlight', ''));

  testWidgets('opening the screen writes nothing', (tester) async {
    await pump(tester, const HighlightColorsScreen());
    expect(find.byType(ListTile), findsNWidgets(6));
    expect(await tester.runAsync(() => db.select(db.oplog).get()), isEmpty);
  });

  testWidgets('dragging changes the order the reader uses', (tester) async {
    await pump(tester, const HighlightColorsScreen());
    final handle = find.descendant(
        of: find.widgetWithText(ListTile, 'Yellow'),
        matching: find.byIcon(Icons.drag_handle));
    final row = tester.getSize(find.byType(ListTile).first).height;
    final drag = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 8; i++) {
      await drag.moveBy(Offset(0, row * 2.2 / 8));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await drag.up();
    await settle(tester);

    expect((await saved(tester)).map((c) => c.name),
        ['green', 'blue', 'yellow', 'pink', 'orange', 'purple']);
    await pump(tester, panel());
    expect(swatches(tester),
        ['Green', 'Blue', 'Yellow', 'Pink', 'Orange', 'Purple']);
  });

  testWidgets('a screen reader can tell the sliders apart', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, const HighlightColorsScreen());
    await tester.tap(find.text('Add color'));
    await settle(tester);
    final t = lookupAppLocalizations(const Locale('en'));
    final names = [
      for (var i = 0; i < 2; i++)
        tester.getSemantics(find.byType(Slider).at(i)),
    ];
    expect(names[0], isSemantics(label: t.highlightHue, hasIncreaseAction: true));
    expect(names[1],
        isSemantics(label: t.highlightStrength, hasIncreaseAction: true));
    semantics.dispose();
  });

  testWidgets('a picked colour is added last, with its name', (tester) async {
    await pump(tester, const HighlightColorsScreen());
    await tester.tap(find.text('Add color'));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('highlight-hex')), '7FB3D5');
    await tester.enterText(find.byKey(const Key('highlight-name')), 'Hope');
    await settle(tester);
    await tester.tap(find.text('Add'));
    await settle(tester);

    final colors = await saved(tester);
    expect(colors.length, 7);
    expect((colors.last.name, colors.last.label), ('#7FB3D5', 'Hope'));
    expect(find.text('Hope'), findsOneWidget);
  });

  testWidgets('the picker refuses a duplicate and an unfinished code',
      (tester) async {
    await pump(tester, const HighlightColorsScreen());
    await tester.tap(find.text('Add color'));
    await settle(tester);
    Future<bool> canAdd(String hex) async {
      await tester.enterText(find.byKey(const Key('highlight-hex')), hex);
      await settle(tester);
      await tester.tap(find.text('Add'), warnIfMissed: false);
      await settle(tester);
      return find.byKey(const Key('highlight-hex')).evaluate().isEmpty;
    }

    expect(await canAdd('BBDEFB'), isFalse, reason: 'that is Blue');
    expect(find.text('This color is already in your list'), findsOneWidget);
    expect(await canAdd('7FB'), isFalse);
    expect(await canAdd('#101010'), isTrue, reason: 'lightened, then added');
  });

  testWidgets('remove, rename and restore; the last colour stays',
      (tester) async {
    await save(tester, [HighlightColor.pink, HighlightColor.blue]);
    await pump(tester, const HighlightColorsScreen());

    await menu(tester, 'Pink', 'Remove');
    expect(await saved(tester), [HighlightColor.blue]);
    await menu(tester, 'Blue', 'Remove');
    expect(await saved(tester), [HighlightColor.blue]);
    expect(find.text('Keep at least one color'), findsOneWidget);

    await menu(tester, 'Blue', 'Rename');
    await tester.enterText(find.byType(TextField), 'Prayers');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await settle(tester);
    expect((await saved(tester)).single.label, 'Prayers');

    await tester.tap(find.byTooltip('Restore default colors'));
    await settle(tester);
    await tester.tap(find.text('Reset'));
    await settle(tester);
    expect(await saved(tester), HighlightColor.presets);
    expect((await saved(tester)).any((c) => c.label != null), isFalse);
  });

  testWidgets('a removed colour still shows on a verse that has it',
      (tester) async {
    await save(tester, [HighlightColor.blue, HighlightColor.pink]);
    await pump(tester, panel(highlights: [
      const BibleHighlightEntity(
          id: 'h', bookId: 43, chapter: 3, verseStart: 16, verseEnd: 16,
          color: HighlightColor.green, createdAt: 1, updatedAt: 1),
    ]));
    expect(swatches(tester), ['Green, selected', 'Blue', 'Pink']);
  });

  testWidgets('a long list scrolls instead of overflowing', (tester) async {
    await save(tester, [
      for (var i = 0; i < 24; i++)
        HighlightColor.custom(HSLColor.fromAHSL(1, i * 15, .7, .8).toColor()),
    ]);
    await pump(tester, panel());
    expect(tester.takeException(), isNull);
    expect(swatches(tester).length, 24);
  });
}
