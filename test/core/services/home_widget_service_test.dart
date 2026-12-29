import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:notify/core/navigation/external_links.dart';
import 'package:notify/core/navigation/routes.dart';
import 'package:notify/core/services/home_widget_service.dart';

void main() {
  String? map(String uri) =>
      HomeWidgetService.widgetUriToAppPath(Uri.parse(uri));

  test('a chapter link is new each time it is followed; others are unchanged',
      () async {
    const link = '/bible/chapter?bookId=1&chapter=1&verse=2';
    final first = Uri.parse(Routes.freshLink(link));
    await Future<void>.delayed(const Duration(milliseconds: 2));
    final second = Uri.parse(Routes.freshLink(link));
    expect(first, isNot(second));
    expect(first.queryParameters['verse'], '2');
    expect(Routes.freshLink('/notes/new'), '/notes/new');
  });

  testWidgets('a tap the system delivers as well as the plugin opens once',
      (tester) async {
    const tap = 'selah://widget/verse?book=1&chapter=1&verse=2';
    final router = GoRouter(
      initialLocation: '/',
      redirect: (_, s) => s.uri.scheme == 'selah'
          ? ExternalLinks.open(s.uri, toRouter: true)
          : null,
      routes: [
        GoRoute(path: '/', builder: (_, _) => const SizedBox()),
        GoRoute(
            path: Routes.bibleChapter, builder: (_, _) => const SizedBox()),
      ],
    );
    addTearDown(router.dispose);
    String at() => router.routerDelegate.currentConfiguration.uri.toString();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('home_widget'),
        (c) async =>
            c.method == 'initiallyLaunchedFromHomeWidget' ? tap : true);
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('home_widget/updates'),
        MockStreamHandler.inline(onListen: (_, _) {}));
    Future<void> pluginDelivers() async {
      final service = HomeWidgetService(router: router);
      final done = service.initialize();
      await tester.pump(const Duration(milliseconds: 600));
      await done;
      await tester.pumpAndSettle();
      service.dispose();
    }

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    router.go(tap);
    await tester.pumpAndSettle();
    final opened = at();
    expect(opened, contains('verse=2'));
    await pluginDelivers();
    expect(at(), opened, reason: 'the same tap, delivered twice');

    // Moved on since: the same tap is a new one.
    router.go('/');
    await tester.pumpAndSettle();
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1100)));
    await pluginDelivers();
    expect(at(), allOf(contains('verse=2'), isNot(opened)));
  });

  group('widgetUriToAppPath', () {
    test('action widgets map to create/list routes', () {
      expect(map('selah://widget/notes/new'), '/notes/new');
      expect(map('selah://widget/prayers/new'), '/prayers/new');
      expect(map('selah://widget/songs'), '/songs');
      expect(map('selah://widget/pray-today'), '/prayers/today');
    });

    test('pinned widgets map to entity detail routes', () {
      expect(map('selah://widget/note?id=abc-123'), '/notes/abc-123');
      expect(map('selah://widget/prayer?id=xyz-789'), '/prayers/xyz-789');
    });

    test('pinned widgets without an id fall back to the list route', () {
      expect(map('selah://widget/note'), '/notes');
      expect(map('selah://widget/prayer'), '/prayers');
      expect(map('selah://widget/notes'), '/notes');
      expect(map('selah://widget/prayers'), '/prayers');
    });

    test('rejects foreign schemes and unknown targets', () {
      expect(map('https://selahapp.in/notes/abc'), isNull);
      expect(map('selah://widget/unknown'), isNull);
      expect(map('selah://widget'), isNull);
    });
  });
}
