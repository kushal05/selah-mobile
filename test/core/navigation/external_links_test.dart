// Android gives a link to a plugin and to the router. Whichever comes first, one
// tap opens one page, in the app's own router.

import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notify/core/database/sync_database.dart';
import 'package:notify/core/navigation/app_router.dart';
import 'package:notify/core/navigation/external_links.dart';
import 'package:notify/core/services/deep_link_service.dart';
import 'package:notify/core/services/home_widget_service.dart';
import 'package:notify/core/sync/providers/notification_handler_provider.dart';
import 'package:notify/core/sync/providers/push_notification_providers.dart';
import 'package:notify/core/sync/providers/sync_providers.dart';
import 'package:notify/core/sync/services/auth_service.dart';
import 'package:notify/core/theme/app_theme.dart';
import 'package:notify/features/feedback/presentation/providers/feedback_notification_provider.dart';
import 'package:notify/features/home/presentation/providers/widget_sync_coordinator.dart';
import 'package:notify/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  test('something that is not ours opens nothing', () {
    for (final uri in ['selah://widget/unknown', 'https://example.com/notes/1']) {
      expect(ExternalLinks.open(Uri.parse(uri), toRouter: true), isNull);
    }
  });

  testWidgets('a link while the app is open, in either order', (tester) async {
    SharedPreferences.setMockInitialValues({'has_seen_onboarding': true});
    final db = SyncDatabase.forTesting(NativeDatabase.memory());
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [
      syncDatabaseProvider.overrideWithValue(db),
      currentUserIdProvider.overrideWith((ref) => 'user-1'),
      deviceIdProvider.overrideWith((ref) => 'd'),
      sharedPreferencesProvider.overrideWithValue(prefs),
      profileCompletenessWatcherProvider.overrideWith((ref) {}),
      feedbackNotificationWatcherProvider.overrideWith((ref) {}),
      fcmTokenRegistrationProvider.overrideWith((ref) {}),
      notificationHandlerProvider.overrideWith((ref) {}),
      widgetSyncCoordinatorProvider
          .overrideWith((ref) => WidgetSyncCoordinator(ref)),
    ]);
    await container.read(authServiceProvider).saveToken(AuthToken(
        accessToken: 'a', expiresAt: DateTime(2100), userId: 'user-1'));
    final router = container.read(appRouterProvider);
    late MockStreamHandlerEventSink links, taps;
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(
          const MethodChannel('com.llfbandit.app_links/messages'),
          (_) async => null)
      ..setMockStreamHandler(
          const EventChannel('com.llfbandit.app_links/events'),
          MockStreamHandler.inline(onListen: (_, s) { links = s; }))
      ..setMockMethodCallHandler(const MethodChannel('home_widget'),
          (c) async => c.method == 'initiallyLaunchedFromHomeWidget' ? null : true)
      ..setMockStreamHandler(const EventChannel('home_widget/updates'),
          MockStreamHandler.inline(onListen: (_, s) { taps = s; }));
    // The first frame asks Firebase, which is not here, for a notification that
    // launched the app. Nothing else may fail unseen.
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
    final service = DeepLinkService(router: router);
    final widgets = HomeWidgetService(router: router);
    await service.initialize();
    await widgets.initialize();
    // Screens here have no server or Bible; only where they are matters.
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      while (tester.takeException() != null) {}
    }

    final seen = <String>[];
    router.routerDelegate.addListener(() {
      final at = router.routerDelegate.currentConfiguration.uri.toString();
      if (seen.lastOrNull != at) seen.add(at);
    });
    Future<void> toRouter(String link) => messenger.handlePlatformMessage(
        'flutter/navigation',
        const JSONMethodCodec().encodeMethodCall(MethodCall(
            'pushRouteInformation', {'location': link, 'state': null})),
        (_) {});

    var verse = 1; // every link another one, or it would be a repeat
    for (final pluginFirst in [true, false]) {
      verse++;
      for (final (link, path) in [
        ('https://selahapp.in/bible/1/1?t=KJV&v=$verse', '/bible/chapter'),
        ('selah://selahapp.in/bible/1/1?t=KJV&v=$verse', '/bible/chapter'),
        ('selah://selahapp.in/social/share/ABC$verse', '/social/share/ABC$verse'),
        ('https://selahapp.in/notes/abc$verse', '/notes/abc$verse'),
        ('selah://widget/verse?book=1&chapter=1&verse=$verse', '/bible/chapter'),
      ]) {
        router.go('/bible/history');
        await settle();
        seen.clear();
        void toPlugin() =>
            (link.startsWith('selah://widget') ? taps : links).success(link);
        if (pluginFirst) {
          toPlugin();
          await tester.idle();
          await toRouter(link);
        } else {
          await toRouter(link);
          await tester.idle();
          toPlugin();
        }
        await settle();
        final reason = '$link, plugin first: $pluginFirst';
        expect(router.routerDelegate.currentConfiguration.isError, isFalse,
            reason: reason);
        expect(seen, hasLength(1), reason: reason);
        expect(Uri.parse(seen.single).path, path, reason: reason);
      }
    }
    service.dispose();
    widgets.dispose();
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.pump(const Duration(seconds: 5));
    await tester.runAsync(db.close);
  });
}
