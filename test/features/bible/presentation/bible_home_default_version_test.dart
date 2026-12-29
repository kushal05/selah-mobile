// A chapter opened right after launch used to come up in NKJV: the version list
// had not been read yet, and the default stands in as NKJV until it has.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:notify/core/sync/providers/sync_providers.dart';
import 'package:notify/core/theme/app_theme.dart';
import 'package:notify/features/bible/data/bible_database_service.dart';
import 'package:notify/features/bible/domain/models/bible_book_entity.dart';
import 'package:notify/features/bible/domain/models/bible_version_info.dart';
import 'package:notify/features/bible/presentation/providers/bible_providers.dart';
import 'package:notify/features/bible/presentation/screens/bible_home_screen.dart';
import 'package:notify/l10n/app_localizations.dart';

class _OpenDb extends BibleDatabaseService {
  @override
  bool get isOpen => true;
}

const _genesis = BibleBookEntity(
    id: 1, name: 'Genesis', shortName: 'Gen', testament: 1, sortOrder: 1);

const _niv = BibleVersionInfo(
  code: 'NIV',
  name: 'New International Version',
  downloadUrl: '',
  approximateSizeMb: 8,
  sortOrder: 1,
  isDefault: true,
  isDownloaded: true,
);

void main() {
  late StreamController<List<BibleVersionInfo>> versions;
  final opened = <String?>[];

  setUp(() {
    versions = StreamController();
    opened.clear();
  });
  tearDown(() => versions.close());

  Future<void> openChapterThree(WidgetTester tester,
      {double width = 402}) async {
    tester.view.physicalSize = Size(width, 874) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        bibleDatabaseServiceProvider.overrideWith((ref) => _OpenDb()),
        bibleOldTestamentBooksProvider.overrideWithValue([_genesis]),
        bibleNewTestamentBooksProvider.overrideWithValue([]),
        bibleTranslationsProvider.overrideWithValue(['NIV', 'NKJV']),
        bibleChaptersProvider.overrideWith((ref, p) => [1, 2, 3]),
        bibleVersionStatesProvider.overrideWith((ref) => versions.stream),
      ],
      child: MaterialApp.router(
        theme: AppTheme.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: GoRouter(initialLocation: '/bible', routes: [
          GoRoute(
            path: '/bible',
            builder: (_, _) => const BibleHomeScreen(),
            routes: [
              GoRoute(
                path: 'chapter',
                builder: (_, state) {
                  opened.add(state.uri.queryParameters['translation']);
                  return const Scaffold();
                },
              ),
            ],
          ),
        ]),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Gen'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('3'));
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('waits for the saved default instead of opening in NKJV',
      (tester) async {
    await openChapterThree(tester);
    expect(opened, isEmpty);

    versions.add([_niv]);
    await tester.pumpAndSettle();
    expect(opened.toSet(), {'NIV'});
  });

  testWidgets('opens in an installed version while the default is not',
      (tester) async {
    await openChapterThree(tester);
    BibleVersionInfo version(String code, {required bool installed}) =>
        BibleVersionInfo(
          code: code,
          name: code,
          downloadUrl: '',
          approximateSizeMb: 8,
          sortOrder: 1,
          isDefault: !installed,
          isDownloaded: installed,
        );
    versions.add([
      version('NIV', installed: false),
      version('KJV', installed: true),
    ]);
    await tester.pumpAndSettle();
    expect(opened.toSet(), {'KJV'});
  });

  testWidgets('the title fits on a narrow phone', (tester) async {
    await openChapterThree(tester, width: 320);
    final title = tester.renderObject<RenderParagraph>(find.descendant(
        of: find.byType(AppBar), matching: find.text('Bible')));
    // What it takes in Roboto; the font here is wider.
    expect(title.constraints.maxWidth, greaterThanOrEqualTo(62));
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    expect(find.text('Reading history'), findsOneWidget);
    versions.add([_niv]);
  });

  testWidgets('still opens when the version list cannot be read',
      (tester) async {
    await openChapterThree(tester);
    versions.addError(StateError('unreadable'));
    await tester.pumpAndSettle();
    expect(opened.toSet(), {'NKJV'});
  });
}
