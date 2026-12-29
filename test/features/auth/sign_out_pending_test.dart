// Signing out wipes the local database, oplog included. Anything still queued
// is destroyed with it, which on a single device is the most likely way for a
// user to lose work they actually typed: write something offline, sign out,
// gone — previously with nothing said.
//
// Two things have to hold. The count the warning is built on must be accurate,
// and the clear must not leave one account's state behind for the next.

import 'dart:convert';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:notify/core/database/sync_database.dart';
import 'package:notify/core/services/notification_service.dart';
import 'package:notify/core/sync/config/sync_config.dart';
import 'package:notify/core/sync/providers/sync_providers.dart';
import 'package:notify/core/sync/repositories/folder_repository.dart';
import 'package:notify/core/sync/services/api_interceptor.dart';
import 'package:notify/core/sync/services/auth_service.dart';
import 'package:notify/features/auth/presentation/providers/auth_providers.dart';

void main() {
  late SyncDatabase db;

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() {
    db = SyncDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async => db.close());

  Future<void> queueOp(String opId, {bool synced = false, int? failedAt}) {
    return db.into(db.oplog).insert(
      OplogCompanion.insert(
        opId: opId,
        entityType: 'note',
        entityId: 'note-$opId',
        operation: 'UPDATE',
        payloadJson: '{}',
        timestamp: 1,
        deviceId: 'd1',
        entityVersion: 1,
        synced: Value(synced ? 1 : 0),
        failedAt: Value(failedAt),
      ),
    );
  }

  group('what sign-out is about to destroy', () {
    test('counts only work that has not reached the server', () async {
      await queueOp('unsynced-1');
      await queueOp('unsynced-2');
      await queueOp('already-sent', synced: true);

      expect(
        await db.getPendingOpsCount(),
        2,
        reason: 'the warning must count what would actually be lost',
      );
    });

    test('a quarantined change is not counted as pending', () async {
      await queueOp('unsynced-1');
      await queueOp('given-up', failedAt: 5000);

      expect(
        await db.getPendingOpsCount(),
        1,
        reason: 'a quarantined change is already surfaced separately; counting '
            'it here would imply a sync could still send it',
      );
    });

    test('nothing queued means no warning is needed', () async {
      await queueOp('already-sent', synced: true);
      expect(await db.getPendingOpsCount(), 0);
    });
  });

  group('signing out leaves nothing behind for the next account', () {
    test('the oplog is cleared', () async {
      await queueOp('unsynced-1');
      await db.clearAllUserData();

      expect(await db.getPendingOpsCount(), 0);
    });

    test('inbound give-up records are cleared too', () async {
      await db.recordRemoteOpFailure(
        opId: 'remote-1',
        entityType: 'prayer',
        entityId: 'p1',
        error: 'disk full',
        now: 1000,
      );
      await db.deadLetterRemoteOp('remote-1');
      expect(await db.getDeadLetteredOps(), hasLength(1));

      await db.clearAllUserData();

      expect(
        await db.getDeadLetteredOps(),
        isEmpty,
        reason: 'dead-letters are keyed by the server opId, not by user — '
            'leaving them would carry one account\'s skips into the next '
            'login and grow the table for the life of the install',
      );
    });

    test('the cursor is reset so the next login pulls everything', () async {
      await db.updateSyncState(
        const SyncStateCompanion(lastRemoteCursor: Value('12345')),
      );

      await db.clearAllUserData();

      expect((await db.getSyncState()).lastRemoteCursor, isNull);
    });
  });

  _signInTests(() => db);

  group('whose data is here, when that was never written down', () {
    Future<void> row(String table, String user) => db.customStatement(
        'INSERT INTO $table ${switch (table) {
          'habit_logs' => '(id, user_id, habit_type, date_day, created_at)',
          'bible_reference_history' =>
            '(id, user_id, book, chapter, translation, opened_at, created_at, updated_at)',
          _ => '(id, user_id, name, created_at, updated_at)',
        }} VALUES ${switch (table) {
          'habit_logs' => "('$table$user', '$user', 'bible', 1, 1)",
          'bible_reference_history' =>
            "('$table$user', '$user', 'John', 3, 'KJV', 1, 1, 1)",
          _ => "('$table$user', '$user', 'n', 1, 1)",
        }}');
    late final tags = db.syncTags.actualTableName;

    test('nothing, or theirs: kept', () async {
      expect(await db.holdsOnlyOthersData('b'), isFalse);
      await row(tags, 'b');
      expect(await db.holdsOnlyOthersData('b'), isFalse);
      await row(tags, 'a'); // shared with them
      expect(await db.holdsOnlyOthersData('b'), isFalse);
    });

    test('only a tag of someone else', () async {
      await row(tags, 'a');
      expect(await db.holdsOnlyOthersData('b'), isTrue);
    });

    test('what signing out used to leave behind does not make it theirs',
        () async {
      await row('bible_reference_history', 'b');
      await row('habit_logs', 'b');
      expect(await db.holdsOnlyOthersData('b'), isFalse);
      await row(tags, 'a');
      expect(await db.holdsOnlyOthersData('b'), isTrue);
    });
  });

  test('the next user does not get the profile of the last one', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var asked = 0;
    final container = ProviderContainer(overrides: [
      syncDatabaseProvider.overrideWithValue(db),
      sharedPreferencesProvider.overrideWithValue(prefs),
      apiInterceptorProvider.overrideWith((ref) => ApiInterceptor(
            config: ref.watch(syncConfigProvider),
            authService: ref.watch(authServiceProvider),
            httpClient: MockClient((r) async {
              asked++;
              final user = r.headers['Authorization']!.split(' ').last;
              return http.Response(
                  jsonEncode({
                    'profile': {
                      'id': user, 'userId': user, 'username': user,
                      'displayName': user, 'createdAt': 1, 'updatedAt': 1,
                    },
                  }),
                  200);
            }),
          )),
    ]);
    addTearDown(container.dispose);
    final auth = container.read(authServiceProvider);
    Future<void> signIn(String user) => auth.saveToken(AuthToken(
        accessToken: user, expiresAt: DateTime(2100), userId: user));
    container.listen(profileCompletenessWatcherProvider, (_, _) {});
    await signIn('user-1');
    await pumpEventQueue();
    Future<String?> profile() async =>
        (await container.read(currentUserProfileProvider.future))?.userId;
    expect(await profile(), 'user-1');
    container.read(profileCompleteProvider.notifier).state = null;
    await auth.clearToken();
    await pumpEventQueue();
    expect(await profile(), isNull);
    expect(asked, 1, reason: 'nothing to ask while signed out');
    expect(container.read(profileCompleteProvider), isNull);
    await signIn('user-2');
    await pumpEventQueue();
    expect(await profile(), 'user-2');
    expect(container.read(profileCompleteProvider), isTrue);
  });

  test('prayer reminders go with the prayers', () async {
    final reminders = _Reminders();
    int id(String prayer) => prayer.hashCode & 0x7FFFFFFF;
    reminders.set.addAll({id('p1'), id('p1') + 3, 7});
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [
      syncDatabaseProvider.overrideWithValue(db),
      sharedPreferencesProvider.overrideWithValue(prefs),
      notificationServiceProvider.overrideWithValue(reminders),
    ]);
    addTearDown(container.dispose);
    Future<void> prayer() => db.into(db.prayers).insert(
        PrayersCompanion.insert(
            id: 'p1', userId: 'user-1', title: 't', createdAt: 1, updatedAt: 1));
    await prayer();
    final auth = container.read(authNotifierProvider.notifier);
    await container.read(authServiceProvider).saveToken(AuthToken(
        accessToken: 'a', expiresAt: DateTime(2100), userId: 'user-1'));
    await auth.prepareFor('user-1');
    expect(reminders.set, hasLength(3), reason: 'the same user');
    await auth.prepareFor('user-2');
    expect(reminders.set, {7}, reason: 'only those of prayers');

    await prayer();
    reminders.set.add(id('p1'));
    await auth.logout();
    expect(reminders.set, {7});
  });

  test('signing out ends the session and wipes the phone, also of what a sync '
      'fetched while it was ending',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final auth = _SlowToEnd(prefs);
    await auth.saveToken(AuthToken(
        accessToken: 'a', refreshToken: 'r',
        expiresAt: DateTime(2100), userId: 'user-1'));
    final container = ProviderContainer(overrides: [
      syncDatabaseProvider.overrideWithValue(db),
      sharedPreferencesProvider.overrideWithValue(prefs),
      authServiceProvider.overrideWithValue(auth),
      currentUserIdProvider.overrideWith((ref) => 'user-1'),
      deviceIdProvider.overrideWith((ref) => 'd'),
      apiInterceptorProvider.overrideWithValue(ApiInterceptor(
        config: SyncConfig.fromEnvironment(apiBaseUrl: 'https://example.test'),
        authService: auth,
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      )),
    ]);
    addTearDown(container.dispose);
    Future<void> fetched() => db.updateSyncState(
        const SyncStateCompanion(lastRemoteCursor: Value('99')));
    await fetched();
    auth.whileEnding = fetched;

    await container.read(authNotifierProvider.notifier).logout();

    expect(auth.currentToken, isNull);
    expect(container.read(currentUserIdProvider), 'default-user-id');
    expect((await db.getSyncState()).lastRemoteCursor, isNull);
  });
}

/// Who is signing in after the server ended user-1's session.
void _signInTests(SyncDatabase Function() database) {
  Future<ProviderContainer> signedOutByServer({bool upgraded = false}) async {
    final db = database();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final auth = AuthService(prefs);
    await auth.saveToken(AuthToken(
        accessToken: 'a', refreshToken: 'r',
        expiresAt: DateTime(2100), userId: 'user-1'));
    await auth.clearToken();
    // As left by a version that did not write down who had signed in.
    if (upgraded) await prefs.remove('last_user_id');
    await FolderRepository(db, 'd').createFolder(
        name: 'Mine', userId: 'user-1');
    expect(await db.getPendingOpsCount(), 1);
    final container = ProviderContainer(overrides: [
      syncDatabaseProvider.overrideWithValue(db),
      sharedPreferencesProvider.overrideWithValue(prefs),
      authServiceProvider.overrideWithValue(auth),
      deviceIdProvider.overrideWith((ref) => 'd'),
      syncServiceProvider.overrideWith((ref) => throw StateError('no sync')),
      apiInterceptorProvider.overrideWithValue(ApiInterceptor(
        config: SyncConfig.fromEnvironment(apiBaseUrl: 'https://example.test'),
        authService: auth,
        httpClient: MockClient((r) async => http.Response(
            jsonEncode({
              'tokens': {'accessToken': 'n', 'refreshToken': 'r', 'expiresAt': 4102444800000},
              'user': {
                'id': (jsonDecode(r.body) as Map)['email'],
                'username': 'u',
                'displayName': 'U',
              },
            }),
            200)),
      )),
    ]);
    addTearDown(container.dispose);
    return container;
  }

  for (final upgraded in [false, true]) {
    for (final (user, kept) in [('user-1', 1), ('user-2', 0)]) {
      test('$user signs in after the server ended the session of user-1, '
          'upgraded: $upgraded', () async {
        final db = database();
        final container = await signedOutByServer(upgraded: upgraded);
        final auth = container.read(authNotifierProvider.notifier);
        // What is waiting must be gone before there is a token to send it with.
        final waiting = <Future<int>>[];
        final sub = container
            .read(authServiceProvider)
            .authStateChanges
            .listen((_) => waiting.add(db.getPendingOpsCount()));
        expect(
            user == 'user-1'
                ? await auth.login(LoginRequest(email: user, password: 'p'))
                : await auth.register(
                    RegisterRequest(name: 'n', email: user, password: 'p')),
            isTrue);
        await pumpEventQueue();
        await sub.cancel();
        expect(await Future.wait(waiting), [kept]);
        expect(await db.select(db.folders).get(), hasLength(kept));
        expect(container.read(currentUserIdProvider), user);
      });
    }
  }
}

class _Reminders implements NotificationService {
  final set = <int>{};
  @override
  Future<Set<int>> scheduledIds() async => {...set};
  @override
  Future<void> cancelNotification(int id) async => set.remove(id);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _SlowToEnd extends AuthService {
  _SlowToEnd(super.prefs);
  Future<void> Function()? whileEnding;

  @override
  Future<void> clearToken() async {
    await whileEnding?.call();
    await super.clearToken();
  }
}
