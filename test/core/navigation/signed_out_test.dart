// A link followed while signed out, or with the profile still incomplete, waits:
// the page opens after signing in, not before, and home does not replace it.

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notify/core/database/sync_database.dart';
import 'package:notify/core/navigation/app_router.dart';
import 'package:notify/core/services/deep_link_service.dart';
import 'package:notify/core/services/home_widget_service.dart';
import 'package:notify/core/sync/providers/notification_handler_provider.dart';
import 'package:notify/core/sync/providers/push_notification_providers.dart';
import 'package:notify/core/sync/providers/sync_providers.dart';
import 'package:notify/core/sync/services/api_interceptor.dart';
import 'package:notify/core/sync/services/auth_service.dart';
import 'package:notify/core/theme/app_theme.dart';
import 'package:notify/features/feedback/presentation/providers/feedback_notification_provider.dart';
import 'package:notify/features/home/presentation/providers/widget_sync_coordinator.dart';
import 'package:notify/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  late SyncDatabase db;
  late ProviderContainer container;
  late GoRouter router;
  late DeepLinkService links;
  late HomeWidgetService widgets;
  late MockStreamHandlerEventSink linkSink, tapSink;
  final seen = <String>[];
  var user = 'user-1';

  /// Screens here have no server or Bible; only where they are matters.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 300));
    }
    while (tester.takeException() != null) {}
  }

  Future<void> open(WidgetTester tester, {bool profileComplete = true}) async {
    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'has_seen_onboarding': true});
    db = SyncDatabase.forTesting(NativeDatabase.memory());
    final prefs = await SharedPreferences.getInstance();
    final name = profileComplete ? 'someone' : '';
    final server = MockClient((r) async => http.Response(
        jsonEncode({
          'tokens': {
            'accessToken': 'a',
            'refreshToken': 'r',
            'expiresAt': DateTime(2100).millisecondsSinceEpoch,
          },
          'user': {'id': user, 'username': name, 'displayName': name},
        }),
        r.url.path.endsWith('/auth/login') ? 200 : 500));
    container = ProviderContainer(overrides: [
      syncDatabaseProvider.overrideWithValue(db),
      deviceIdProvider.overrideWith((ref) => 'd'),
      sharedPreferencesProvider.overrideWithValue(prefs),
      apiInterceptorProvider.overrideWith((ref) => ApiInterceptor(
          config: ref.watch(syncConfigProvider),
          authService: ref.watch(authServiceProvider),
          httpClient: server)),
      syncServiceProvider.overrideWith((ref) => throw StateError('no sync')),
      profileCompletenessWatcherProvider.overrideWith((ref) {}),
      feedbackNotificationWatcherProvider.overrideWith((ref) {}),
      fcmTokenRegistrationProvider.overrideWith((ref) {}),
      notificationHandlerProvider.overrideWith((ref) {}),
      widgetSyncCoordinatorProvider
          .overrideWith((ref) => WidgetSyncCoordinator(ref)),
    ]);
    user = 'user-1';
    router = container.read(appRouterProvider);
    tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(
          const MethodChannel('com.llfbandit.app_links/messages'),
          (_) async => null)
      ..setMockStreamHandler(
          const EventChannel('com.llfbandit.app_links/events'),
          MockStreamHandler.inline(onListen: (_, s) { linkSink = s; }))
      ..setMockMethodCallHandler(const MethodChannel('home_widget'),
          (c) async => c.method == 'initiallyLaunchedFromHomeWidget' ? null : true)
      ..setMockStreamHandler(const EventChannel('home_widget/updates'),
          MockStreamHandler.inline(onListen: (_, s) { tapSink = s; }));
    await runZoned(
      () => tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: AppTheme.light(),
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      )),
      zoneSpecification: ZoneSpecification(
        handleUncaughtError: (_, parent, zone, error, stack) {
          if ('$error'.contains('No Firebase App')) return;
          parent.handleUncaughtError(zone, error, stack);
        },
      ),
    );
    links = DeepLinkService(router: router);
    widgets = HomeWidgetService(router: router);
    await links.initialize();
    await widgets.initialize();
    seen.clear();
    router.routerDelegate.addListener(() {
      final at = router.routerDelegate.currentConfiguration.uri.path;
      if (seen.lastOrNull != at) seen.add(at);
    });
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    links.dispose();
    widgets.dispose();
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    // Requests still being retried, then what closing the database leaves.
    await tester.pump(const Duration(minutes: 1));
    await tester.runAsync(db.close);
    await tester.pump(const Duration(seconds: 1));
  }

  /// As Android delivers it: to a plugin and to the router.
  Future<void> follow(WidgetTester tester, String link,
      {required bool pluginFirst}) async {
    void toPlugin() =>
        (link.startsWith('selah://widget') ? tapSink : linkSink).success(link);
    Future<void> toRouter() =>
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            'flutter/navigation',
            const JSONMethodCodec().encodeMethodCall(MethodCall(
                'pushRouteInformation', {'location': link, 'state': null})),
            (_) {});
    if (pluginFirst) toPlugin();
    await tester.idle();
    await toRouter();
    await tester.idle();
    if (!pluginFirst) toPlugin();
    // Coming back to the app changes what the router depends on, so it asks
    // again where to go, this time while building.
    tester.platformDispatcher.platformBrightnessTestValue =
        tester.platformDispatcher.platformBrightness == Brightness.dark
            ? Brightness.light
            : Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await settle(tester);
    expect(router.routerDelegate.currentConfiguration.isError, isFalse);
  }

  Future<void> signIn(WidgetTester tester) async {
    await tester.enterText(find.byType(TextFormField).at(0), 'a@b.co');
    await tester.enterText(find.byType(TextFormField).at(1), 'Password1!');
    await tester.pump();
    final button = find.text('Sign in').last;
    await tester.ensureVisible(button);
    await tester.tap(button);
    await settle(tester);
  }

  var verse = 0; // every link another one, or it would be a repeat
  for (final pluginFirst in [true, false]) {
    for (final (link, page) in [
      ('https://selahapp.in/notes/n#', '/notes/n#'),
      ('selah://selahapp.in/notes/m#', '/notes/m#'),
      ('selah://widget/verse?book=43&chapter=3&verse=#', '/bible/chapter'),
    ]) {
      testWidgets('$link signed out, plugin first: $pluginFirst',
          (tester) async {
        verse++;
        await open(tester);
        expect(seen.last, '/auth/login');
        seen.clear();
        await follow(tester, link.replaceAll('#', '$verse'),
            pluginFirst: pluginFirst);
        expect(seen.where((at) => at != '/auth/login'), isEmpty,
            reason: 'not shown before signing in');
        await signIn(tester);
        expect(seen.where((at) => at != '/auth/login'),
            [page.replaceAll('#', '$verse')]);
        await close(tester);
      });
    }
  }

  testWidgets('a link that starts the app signed out waits too',
      (tester) async {
    tester.platformDispatcher.defaultRouteNameTestValue =
        'https://selahapp.in/notes/cold';
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    await open(tester);
    expect(router.routerDelegate.currentConfiguration.isError, isFalse);
    expect(router.state.uri.path, '/auth/login');
    seen.clear();
    await signIn(tester);
    expect(seen.last, '/notes/cold');
    await close(tester);
  });

  Future<void> sessionEnds(WidgetTester tester) async {
    await container.read(authServiceProvider).clearToken();
    await settle(tester);
    expect(seen.last, '/auth/login');
  }

  for (final complete in [true, false]) {
    testWidgets('a session ending on the profile screen is not a trap, '
        'profile complete since: $complete', (tester) async {
      await open(tester, profileComplete: false);
      await signIn(tester);
      expect(seen.last, '/complete-profile');
      await sessionEnds(tester);
      if (complete) {
        await container.read(authServiceProvider).saveToken(AuthToken(
            accessToken: 'b', expiresAt: DateTime(2100), userId: 'user-1'));
      } else {
        await signIn(tester);
      }
      container.read(profileCompleteProvider.notifier).state = true;
      await settle(tester);
      expect(seen.last, '/home');
      await close(tester);
    });
  }

  for (final (next, page) in [('user-1', '/notes/open'), ('user-2', '/home')]) {
    testWidgets('$next signs in after a session ended on a note of user-1',
        (tester) async {
      await open(tester);
      await signIn(tester);
      router.go('/notes/open');
      await settle(tester);
      await sessionEnds(tester);
      user = next;
      await signIn(tester);
      expect(seen.last, page);
      await close(tester);
    });
  }

  testWidgets('a link followed after that is for whoever signs in',
      (tester) async {
    await open(tester);
    await signIn(tester);
    await sessionEnds(tester);
    await follow(tester, 'https://selahapp.in/notes/theirs', pluginFirst: true);
    user = 'user-2';
    await signIn(tester);
    expect(seen.last, '/notes/theirs');
    await close(tester);
  });

  testWidgets('a widget that opens a tab waits too', (tester) async {
    await open(tester);
    await follow(tester, 'selah://widget/songs', pluginFirst: true);
    await signIn(tester);
    expect(seen.last, '/songs');
    await close(tester);
  });

  testWidgets('a shared note opened from a link can be closed',
      (tester) async {
    await open(tester);
    await follow(tester, 'https://selahapp.in/share/tok123', pluginFirst: true);
    expect(seen.last, '/share/tok123');
    await tester.tap(find.byIcon(Icons.close));
    await settle(tester);
    expect(seen.last, isNot('/share/tok123'));
    await close(tester);
  });

  testWidgets('a shared prayer opens without an account', (tester) async {
    await open(tester);
    await follow(tester, 'https://selahapp.in/social/share/ABC123',
        pluginFirst: true);
    expect(seen.last, '/social/share/ABC123');
    // An address the router does not know has the same path.
    final shown = router.routerDelegate.currentConfiguration;
    expect((shown.isError, shown.uri.hasScheme), (false, false));
    await close(tester);
  });

  testWidgets('with no link waiting, signing in opens home', (tester) async {
    await open(tester);
    await signIn(tester);
    expect(seen.last, '/home');
    await close(tester);
  });

  testWidgets('the link waits for the profile too', (tester) async {
    await open(tester, profileComplete: false);
    await follow(tester, 'https://selahapp.in/notes/first', pluginFirst: true);
    await signIn(tester);
    expect(seen.last, '/complete-profile');
    expect(seen, isNot(contains('/notes/first')));
    container.read(profileCompleteProvider.notifier).state = true;
    await settle(tester);
    expect(seen.last, '/notes/first');
    await close(tester);
  });

  testWidgets('a link while completing the profile does not skip it',
      (tester) async {
    await open(tester, profileComplete: false);
    await signIn(tester);
    seen.clear();
    await follow(tester, 'https://selahapp.in/notes/second', pluginFirst: true);
    expect(seen.where((at) => at != '/complete-profile'), isEmpty);
    container.read(profileCompleteProvider.notifier).state = true;
    await settle(tester);
    expect(seen.last, '/notes/second');
    await close(tester);
  });
}
