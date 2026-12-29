import 'dart:async';

import 'shared/widgets/keyboard_inset_guard.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/config/app_config.dart';
import 'core/config/remote/remote_config_keys.dart';
import 'core/config/remote/remote_config_providers.dart';
import 'core/navigation/app_router.dart';
import 'core/providers/app_info_providers.dart';
import 'core/services/app_update_service.dart';
import 'core/services/deep_link_service.dart';
import 'core/services/fcm_service.dart';
import 'core/services/home_widget_service.dart';
import 'core/services/notification_service.dart';
import 'features/home/presentation/providers/widget_sync_coordinator.dart';
import 'core/sync/providers/sync_providers.dart';
import 'l10n/app_localizations.dart';
import 'core/providers/theme_preferences.dart';
import 'core/theme/app_theme.dart';
import 'features/bible/data/bible_database_service.dart';
import 'features/bible/presentation/providers/bible_providers.dart';
import 'features/reading_plans/presentation/providers/reading_plan_providers.dart';
import 'features/bible_search/presentation/providers/bible_search_providers.dart';
import 'shared/widgets/dialogs/update_dialog.dart';
import 'shared/widgets/maintenance_screen.dart';
import 'core/navigation/routes.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // debugPrint is not stripped from release builds — it is print() with rate
  // limiting, so every diagnostic in the app was reaching logcat and the iOS
  // device console, where any log reader on the device can see it. Several of
  // those lines carry sync and auth detail.
  //
  // It is a reassignable function pointer precisely so it can be silenced,
  // which is cheaper and less error-prone than guarding 68 call sites and
  // keeping future ones guarded. Diagnostics still reach DevTools through
  // SyncLogger's dart:developer channel.
  if (kReleaseMode) {
    final consolePrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};

    // Framework errors keep their channel. FlutterError's default handler
    // routes through debugPrint, so silencing it alone would send every
    // uncaught framework exception nowhere — and this app has no crash
    // reporter to catch them instead. A stack trace is diagnostic output,
    // not user content, so it is the one thing worth still emitting.
    //
    // Restoring debugPrint around dumpErrorToConsole rather than formatting
    // the error here keeps what that function does for us: it honours
    // details.silent, and it collapses repeats into "Another exception was
    // thrown: …" instead of dumping a full stack every frame for an error
    // that recurs on every build.
    FlutterError.onError = (FlutterErrorDetails details) {
      final silenced = debugPrint;
      debugPrint = consolePrint;
      try {
        FlutterError.dumpErrorToConsole(details);
      } finally {
        debugPrint = silenced;
      }
    };
  }

  // Portrait only. Both platforms allowed rotation and nothing was designed
  // for it: rotated, a Dynamic Island takes ~59pt off a *side* rather than
  // the top, and six layouts here are sized as a fraction of screen height
  // tuned to portrait proportions. Locking is one line and reversible; if
  // landscape is ever wanted — the Bible reader is the screen that would
  // benefit — those height fractions and the root-route insets need real
  // work first.
  // Locale data for DateFormat. Without this, every locale except en_US
  // throws LocaleDataException the first time a date is rendered — so the
  // failure would appear only once a translation shipped, not in testing.
  await initializeDateFormatting();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // Initialize Firebase (and register background FCM handler) before runApp.
  await FcmService.initialize();

  // Run independent initializations in parallel to reduce startup time.
  final notificationService = NotificationService();
  final bibleDbService = BibleDatabaseService();

  final results = await Future.wait([
    SharedPreferences.getInstance(),
    notificationService.initialize(),
  ]);
  final prefs = results[0] as SharedPreferences;

  // Bible DB init runs in the background — it's only needed for the Bible
  // tab and shouldn't block first-frame paint. The Bible tab providers
  // surface their own loading state if the user navigates there before
  // init completes.
  // ignore: discarded_futures
  bibleDbService.init().catchError((Object e, StackTrace st) {
    debugPrint(
      'Bible DB initialization failed – Bible features will be '
      'unavailable: $e\n$st',
    );
  });

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        notificationServiceProvider.overrideWithValue(notificationService),
        // Override with the already-initialized instance so providers
        // don't create a second BibleDatabaseService.
        bibleDatabaseServiceProvider.overrideWith((_) => bibleDbService),
      ],
      child: const SelahApp(),
    ),
  );
}

/// Provider for the deep link service. Initialization is deferred to the
/// first frame callback in SelahApp to avoid racing with the router.
final deepLinkServiceProvider = Provider<DeepLinkService>((ref) {
  final router = ref.watch(appRouterProvider);
  final service = DeepLinkService(router: router);
  ref.onDispose(() => service.dispose());
  return service;
});

/// Provider for the home-screen widget service (routes widget taps). Like
/// [deepLinkServiceProvider], it is initialized from the first-frame callback
/// in SelahApp so the router is settled before any navigation.
final homeWidgetServiceProvider = Provider<HomeWidgetService>((ref) {
  final router = ref.watch(appRouterProvider);
  final service = HomeWidgetService(router: router);
  ref.onDispose(() => service.dispose());
  return service;
});

/// Root application widget
class SelahApp extends ConsumerStatefulWidget {
  const SelahApp({super.key});

  @override
  ConsumerState<SelahApp> createState() => _SelahAppState();
}

class _SelahAppState extends ConsumerState<SelahApp>
    with WidgetsBindingObserver {
  bool _deepLinksInitialized = false;
  bool _updateDialogShown = false;

  // Minimum interval between update checks on app resume (1 hour)
  static const _updateCheckInterval = Duration(hours: 1);

  // Minimum interval between remote-config refreshes on app resume. Matches the
  // server's 5-minute cache TTL so we never poll faster than the data changes.
  static const _remoteConfigRefreshInterval = Duration(minutes: 5);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // Pre-warm the Bible search isolate (and its sqlite3 connection) after the
    // first frame is painted. The first user search would otherwise pay
    // ~150-300ms of isolate spawn + DB open + page-cache cold-read overhead;
    // doing it here moves that cost off the search-typed-and-pressed-enter
    // critical path. No-ops if the bible.db is not yet downloaded.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!ref.read(bibleDatabaseServiceProvider).isOpen) return;
      // ignore: discarded_futures
      ref.read(bibleSearchServiceProvider).getVerseCount();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    final syncService = ref.read(syncServiceProvider).valueOrNull;

    switch (state) {
      case AppLifecycleState.resumed:
        syncService?.onAppResumed();
        // The date may have changed while the app was away.
        ref.invalidate(todayProvider);
        // So may the time zone, which plan reminders go by.
        unawaited(NotificationService.useDeviceTimeZone().then((_) {
          if (mounted) ref.invalidate(reminderTimeZoneProvider);
        }));
        _maybeReCheckUpdate();
        _maybeRefreshRemoteConfig();
        // Refresh widget data when the user returns to the app.
        try {
          ref.read(widgetSyncCoordinatorProvider).publishNow();
        } catch (e) {
          // Home-screen widgets are a mirror of data the app already holds.
          // A failed refresh leaves the last good payload on the widget, so
          // it is stale rather than wrong — not worth interrupting resume.
          debugPrint('Widget refresh on resume failed: $e');
        }
        break;
      case AppLifecycleState.paused:
        syncService?.onAppPaused();
        // Push the freshest widget payload before the OS samples the widgets.
        try {
          ref.read(widgetSyncCoordinatorProvider).publishNow();
        } catch (e) {
          // As on resume: the widget keeps its previous payload, and the app
          // is being backgrounded — there is no one to tell.
          debugPrint('Widget refresh on pause failed: $e');
        }
        break;
      default:
        break;
    }
  }

  /// Invalidates the update provider on resume if at least [_updateCheckInterval]
  /// has passed since the last check. This ensures forced updates are detected
  /// promptly without hammering the backend on every resume.
  void _maybeReCheckUpdate() {
    final prefs = ref.read(sharedPreferencesProvider);
    final lastCheckMs = prefs.getInt('last_update_check_ms') ?? 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - lastCheckMs >= _updateCheckInterval.inMilliseconds) {
      ref.invalidate(appUpdateProvider);
      _updateDialogShown = false;
    }
  }

  /// Refreshes remote config on resume, throttled so we don't refetch on every
  /// foreground. Best-effort: failures are swallowed by the service and the app
  /// keeps its last good (or default) config.
  void _maybeRefreshRemoteConfig() {
    final prefs = ref.read(sharedPreferencesProvider);
    final lastMs = prefs.getInt('last_remote_config_refresh_ms') ?? 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - lastMs >= _remoteConfigRefreshInterval.inMilliseconds) {
      prefs.setInt('last_remote_config_refresh_ms', nowMs);
      // ignore: discarded_futures
      ref.read(remoteConfigProvider.notifier).refresh();
    }
  }

  void _onUpdateResult(AppUpdateResult? result) {
    if (result == null || _updateDialogShown) return;
    _updateDialogShown = true;

    // Record the check time so resume throttling works
    final prefs = ref.read(sharedPreferencesProvider);
    prefs.setInt('last_update_check_ms', DateTime.now().millisecondsSinceEpoch);

    _showUpdateWhenSettled(result);
  }

  /// Routes the app passes through on its way somewhere else.
  ///
  /// Splash calls `context.go(Routes.home)` once it has decided where to send
  /// the user, and a `go` replaces the root stack — taking any dialog above it
  /// with it. Showing the update prompt while one of these is on screen is why
  /// it flashed for under a second and vanished before anyone could read it.
  static const _transientRoutes = {
    Routes.splash,
    Routes.onboarding,
    Routes.login,
    Routes.register,
  };

  /// Shows the update prompt once the app has stopped navigating.
  ///
  /// Waits for a destination that will not be replaced out from under it, then
  /// shows the dialog and leaves it there until the reader picks Install or
  /// Later — which is the whole point of asking.
  void _showUpdateWhenSettled(AppUpdateResult result) {
    final ctx = rootNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    final router = GoRouter.of(ctx);

    void attempt() {
      final current = rootNavigatorKey.currentContext;
      if (current == null || !current.mounted) return;
      final path = router.state.uri.path;
      // Still on the way somewhere: wait for the next route change.
      if (_transientRoutes.contains(path)) return;

      router.routerDelegate.removeListener(attempt);
      UpdateDialog.show(
        current,
        result,
        ref.read(appUpdateServiceProvider),
      );
    }

    router.routerDelegate.addListener(attempt);
    // The app may already be settled — a resume rather than a cold start.
    WidgetsBinding.instance.addPostFrameCallback((_) => attempt());
  }

  @override
  Widget build(BuildContext context) {
    // Trigger one-time migration from AppDatabase → SyncDatabase
    final migration = ref.watch(notesMigrationProvider);
    if (migration is AsyncError) {
      debugPrint(
        'Notes migration failed: ${migration.error}\n'
        '${migration.stackTrace}',
      );
    }

    // Trigger one-time migration of inline promise tags/conditions → junction tables
    final promiseMigration = ref.watch(promiseInlineMigrationProvider);
    if (promiseMigration is AsyncError) {
      debugPrint(
        'Promise inline migration failed: ${promiseMigration.error}\n'
        '${promiseMigration.stackTrace}',
      );
    }

    // Purge trash items older than 30 days on each app startup
    final trashPurge = ref.watch(trashPurgeOnStartupProvider);
    if (trashPurge is AsyncError) {
      debugPrint(
        'Trash purge failed: ${trashPurge.error}\n'
        '${trashPurge.stackTrace}',
      );
    }

    final reminderFix = ref.watch(reminderTimeZoneFixProvider);
    if (reminderFix is AsyncError) {
      debugPrint('Moving reminders to local time failed: ${reminderFix.error}');
    }
    // Keeps this phone's plan reminders in step with the plans.
    ref.watch(planReminderSyncProvider);

    // Listen for app update results and show dialog when an update is available.
    ref.listen<AsyncValue<AppUpdateResult?>>(appUpdateProvider, (prev, next) {
      // Reset flag when provider is refreshed (goes back to loading)
      if (next.isLoading) {
        _updateDialogShown = false;
        return;
      }
      next.whenData(_onUpdateResult);
    });

    // Initialize deep link handling after the first frame, so the router
    // and auth state are fully settled before processing any incoming link.
    if (!_deepLinksInitialized) {
      _deepLinksInitialized = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(deepLinkServiceProvider).initialize();
        // Home-screen widgets: start routing taps and push an initial payload.
        // ignore: discarded_futures
        ref.read(homeWidgetServiceProvider).initialize();
        ref.read(widgetSyncCoordinatorProvider).publishNow();
      });
    }

    // Kick the one-shot remote-config refresh after first paint (fire-and-forget;
    // failures are swallowed by the service and never block the UI).
    ref.watch(remoteConfigRefreshProvider);

    // Backend kill switch: when the server enables maintenance mode, overlay a
    // blocking screen above the app. Defaults to false, so an empty/failed
    // config can never trigger it. `.select` rebuilds only on the flag changing.
    // The maintenance screen is overlaid via `builder` (rather than replacing
    // the whole app) so the router stays mounted — deep links and navigation
    // are not torn down and re-init, and the app is intact underneath when the
    // flag clears.
    final maintenance = ref.watch(
      remoteConfigProvider.select((s) => s.getBool(RcKeys.maintenanceMode)),
    );

    final router = ref.watch(appRouterProvider);
    return MaterialApp.router(
      title: AppConfig.appName,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ref.watch(themeModeProvider),
      // Localisation is wired up even though only English ships today: adding
      // a language is now a translation task (copy lib/l10n/app_en.arb and
      // translate it; supportedLocales is generated from the .arb files
      // present, so there is nothing to add here) rather than a refactor of
      // 144k lines of hardcoded strings. See l10n.yaml for what translation
      // alone does not cover.
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      routerConfig: router,
      debugShowCheckedModeBanner: false,
      builder: (context, child) {
        // Date formatting reads the resolved locale from here rather than
        // threading a BuildContext through every caller. Set on each build so
        // it follows a locale change instead of latching the first one.
        Intl.defaultLocale = Localizations.localeOf(context).toString();

        // Reduce Motion also removes the sliding page transition between
        // screens, which is the largest single movement in the app. Reading
        // MediaQuery here (inside builder) puts it below MaterialApp, where
        // the platform value is available.
        final reduceMotion = MediaQuery.of(context).disableAnimations;
        final content = Stack(
          children: [
            child ?? const SizedBox.shrink(),
            if (maintenance) const Positioned.fill(child: MaintenanceScreen()),
          ],
        );
        final themed = !reduceMotion
            ? content
            : Theme(
                data: Theme.of(context).copyWith(
                  pageTransitionsTheme: const PageTransitionsTheme(
                    builders: {
                      TargetPlatform.android: _NoPageTransition(),
                      TargetPlatform.iOS: _NoPageTransition(),
                    },
                  ),
                ),
                child: content,
              );

        // WCAG 1.4.4 requires text to reach 200% without loss of content, so
        // that is the floor for this ceiling — an earlier 1.6 clamp was below
        // the threshold and failed the criterion outright.
        //
        // iOS Larger Accessibility Sizes go to roughly 3.1x and Android to 2x;
        // this honours the Android maximum in full and caps the iOS tail.
        // That tail is capped rather than passed through because a good deal
        // of this app is laid out against fixed pixel heights — rows, tiles,
        // the bottom bar — which do not grow with the type, and past 2x those
        // clip rather than reflow. Removing the cap entirely is the goal;
        // it needs those fixed heights replaced with minHeight constraints
        // first, and clipped text is a worse failure than capped text.
        return MediaQuery.withClampedTextScaling(
          maxScaleFactor: 2.0,
          // A keyboard inset left over after the app was backgrounded would
          // otherwise leave every screen half height.
          child: KeyboardInsetGuard(child: themed),
        );
      },
    );
  }
}

/// Page transition that performs no movement, used under Reduce Motion.
class _NoPageTransition extends PageTransitionsBuilder {
  const _NoPageTransition();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}
