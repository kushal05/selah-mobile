// A deep link is untrusted input that turns into a route.
//
// bookId and chapter go through int.tryParse; the translation did not, and was
// interpolated straight into the path — so `?t=KJV%26verse=999` arrived as
// `…&translation=KJV&verse=999`, a parameter the link's author never wrote.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:notify/core/navigation/routes.dart';
import 'package:notify/core/services/deep_link_service.dart';

String? path(String url) => DeepLinkService.uriToAppPath(Uri.parse(url));

Map<String, String> paramsOf(String route) =>
    Uri.parse(route).queryParameters;

void main() {
  testWidgets('the launch link opens once; following it again later reopens it',
      (tester) async {
    const link = 'https://selahapp.in/bible/1/1?v=2';
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, _) => const SizedBox()),
      GoRoute(path: Routes.bibleChapter, builder: (_, _) => const SizedBox()),
    ]);
    addTearDown(router.dispose);
    final opened = <String>{};
    router.routerDelegate.addListener(() => opened
        .add(router.routerDelegate.currentConfiguration.uri.toString()));
    late MockStreamHandlerEventSink sink;
    tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(
          const MethodChannel('com.llfbandit.app_links/messages'),
          (_) async => link)
      ..setMockStreamHandler(
          const EventChannel('com.llfbandit.app_links/events'),
          MockStreamHandler.inline(onListen: (_, s) => (sink = s).success(link)));
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    final service = DeepLinkService(router: router);
    addTearDown(service.dispose);
    final done = service.initialize();
    await tester.pump(const Duration(milliseconds: 600));
    await done;
    await tester.pumpAndSettle();
    Iterable<String> chapters() =>
        opened.where((u) => u.startsWith(Routes.bibleChapter));
    expect(chapters(), hasLength(1));

    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1100)));
    sink.success(link);
    await tester.pumpAndSettle();
    expect(chapters(), hasLength(2));
  });

  group('what it refuses', () {
    test('another scheme', () {
      expect(path('http://selahapp.in/notes/abc'), isNull);
      expect(path('selah://notes/abc'), isNull);
    });

    test('another host', () {
      expect(path('https://example.com/notes/abc'), isNull);
      expect(path('https://selahapp.in.example.com/notes/abc'), isNull);
    });

    test('a bible link whose numbers are not numbers', () {
      expect(path('https://selahapp.in/bible/xx/3'), isNull);
      expect(path('https://selahapp.in/bible/1/yy'), isNull);
    });
  });

  group('bible links', () {
    test('map to the internal query form', () {
      final p = path('https://selahapp.in/bible/43/3?t=NKJV&v=16')!;
      expect(Uri.parse(p).path, '/bible/chapter');
      expect(paramsOf(p), {
        'bookId': '43',
        'chapter': '3',
        'translation': 'NKJV',
        'verse': '16',
      });
    });

    test('default the translation and omit an absent verse', () {
      final p = path('https://selahapp.in/bible/43/3')!;
      expect(paramsOf(p)['translation'], 'KJV');
      expect(paramsOf(p).containsKey('verse'), isFalse);
    });

    test('a verse of zero is dropped rather than passed on', () {
      expect(paramsOf(path('https://selahapp.in/bible/43/3?v=0')!)
          .containsKey('verse'), isFalse);
    });

    test('a crafted translation cannot add a parameter', () {
      final p = path(
          'https://selahapp.in/bible/1/3?t=KJV%26verse=999%26bookId=66')!;
      final params = paramsOf(p);

      expect(params['bookId'], '1', reason: 'bookId was overwritten');
      expect(params.containsKey('verse'), isFalse,
          reason: 'a verse parameter was injected');
      expect(params['translation'], 'KJV&verse=999&bookId=66',
          reason: 'the whole thing should stay one encoded value');
    });

    test('a translation with a hash or space survives intact', () {
      final p = path('https://selahapp.in/bible/1/3?t=New%20KJV%23x')!;
      expect(paramsOf(p)['translation'], 'New KJV#x');
    });
  });

  group('the pass-through branch', () {
    test('keeps a path and its query', () {
      expect(path('https://selahapp.in/notes/abc-123'), '/notes/abc-123');
      expect(path('https://selahapp.in/social/groups/g1?tab=members'),
          '/social/groups/g1?tab=members');
    });

    test('cannot be made to split one parameter into two', () {
      // The bible branch was fixed because it decoded a value and then
      // re-interpolated it. This branch forwards uri.query, which is still
      // encoded, so the same attack has to fail here for a different reason —
      // asserted rather than argued, because "the other branch is fine" is how
      // half a fix gets shipped.
      final p = path('https://selahapp.in/notes/abc?tab=one%26admin=true')!;
      final params = paramsOf(p);
      expect(params['tab'], 'one&admin=true');
      expect(params.containsKey('admin'), isFalse);
    });
  });

  group('the selah:// scheme used by the web "Open in Selah app" button', () {
    test('maps a share link to the in-app share route', () {
      expect(path('selah://selahapp.in/social/share/ABCDEF123456'),
          '/social/share/ABCDEF123456');
    });

    test('still ignores other schemes and other https hosts', () {
      expect(path('http://selahapp.in/social/share/X'), isNull);
      expect(path('https://evil.example/social/share/X'), isNull);
      expect(path('otherscheme://selahapp.in/social/share/X'), isNull);
    });
  });
}
