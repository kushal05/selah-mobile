// Every token refresh names the device it is for.
//
// Most callers — the splash screen's profile check, the social and settings
// APIs, the retry after a 401 — refreshed without a device id, and the server
// filed the new refresh token under no device. A refresh token presented twice
// (its response lost when the app was backgrounded or timed out) is forgiven
// only when the server knows the device, so each such retry was treated as a
// stolen token: every session revoked, every device back at sign-in.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:notify/core/database/sync_database.dart';
import 'package:notify/core/sync/config/sync_config.dart';
import 'package:notify/core/sync/providers/sync_providers.dart';
import 'package:notify/core/sync/services/api_interceptor.dart';
import 'package:notify/core/sync/services/auth_service.dart';
import 'package:notify/core/sync/services/http_sync_client.dart';

/// Answers a refresh with a fresh pair and remembers each request body.
class _RefreshServer extends http.BaseClient {
  final bodies = <Map<String, dynamic>>[];
  final pulls = <Uri>[];
  var status = 200;
  Future<void> Function()? beforeAnswer;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request is http.Request && request.url.path.endsWith('/auth/refresh')) {
      bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
      final tokens = {
        'tokens': {
          'accessToken': 'new-access',
          'refreshToken': 'new-refresh',
          'expiresAt': DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
        },
      };
      await beforeAnswer?.call();
      return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode(tokens))), status,
          request: request);
    }
    if (request.url.path.endsWith('/pull')) {
      pulls.add(request.url);
      return http.StreamedResponse(
          Stream.value(utf8.encode(
              '{"cursor":"5_x","operations":[],"batchSize":1,"hasMore":false}')),
          200,
          request: request);
    }
    return http.StreamedResponse(Stream.value(utf8.encode('{}')), 200,
        request: request);
  }
}

void main() {
  late AuthService auth;
  late _RefreshServer server;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    auth = AuthService(await SharedPreferences.getInstance());
    // Expired, so the next call refreshes first.
    await auth.saveToken(AuthToken(
      accessToken: 'old-access',
      refreshToken: 'old-refresh',
      expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
      userId: 'user-1',
    ));
    server = _RefreshServer();
  });

  ApiInterceptor interceptor({String? Function()? deviceId}) => ApiInterceptor(
        config: SyncConfig.fromEnvironment(apiBaseUrl: 'https://example.test'),
        authService: auth,
        deviceIdResolver: deviceId,
        httpClient: server,
      );

  test('a caller with no device id still sends this device\'s', () async {
    await interceptor(deviceId: () => 'device-abc').ensureValidToken();

    expect(server.bodies.single['deviceId'], 'device-abc');
    expect(auth.currentToken!.refreshToken, 'new-refresh');
  });

  test('the refresh before a request sends it too', () async {
    await interceptor(deviceId: () => 'device-abc')
        .get(Uri.parse('https://example.test/v1/profile'));

    expect(server.bodies.single['deviceId'], 'device-abc');
  });

  test('a device id passed by the caller is used as given', () async {
    await interceptor(deviceId: () => 'device-abc')
        .ensureValidToken(deviceId: 'device-sync');

    expect(server.bodies.single['deviceId'], 'device-sync');
  });

  test('before any id exists, the refresh goes without one', () async {
    await interceptor(deviceId: () => null).ensureValidToken();

    expect(server.bodies.single.containsKey('deviceId'), isFalse);
  });

  test('new Android installs do not take the OS build as their id', () {
    // The build string ("BP2A.250605.031.A3") is the same on every phone with
    // that update. Comments stripped, so only code can match.
    final source = File('lib/core/sync/services/sync_service.dart')
        .readAsStringSync()
        .replaceAll(RegExp(r'//.*'), '');
    expect(source, isNot(contains('androidInfo.id')));
  });

  test('the app\'s interceptor reads the id the app stored', () async {
    SharedPreferences.setMockInitialValues({'sync_device_id': 'device-xyz'});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
    ]);
    addTearDown(container.dispose);

    final resolve = container.read(apiInterceptorProvider).deviceIdResolver;
    expect(resolve?.call(), 'device-xyz');

    // Stored after the interceptor was built, as on a first launch.
    await prefs.setString('sync_device_id', 'device-later');
    expect(resolve?.call(), 'device-later');
  });

  test('a refresh answered after signing out changes nothing', () async {
    for (final status in [200, 401]) {
      for (final next in [null, 'user-2']) {
        await auth.saveToken(AuthToken(
          accessToken: 'old-access',
          refreshToken: 'old-refresh',
          expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
          userId: 'user-1',
        ));
        server
          ..status = status
          ..beforeAnswer = () async {
            await auth.clearToken();
            if (next == null) return;
            await auth.saveToken(AuthToken(
              accessToken: 'theirs',
              refreshToken: 'their-refresh',
              expiresAt: DateTime.now().add(const Duration(hours: 1)),
              userId: next,
            ));
          };
        expect(await interceptor().refreshAccessToken(), isFalse);
        expect(auth.currentToken?.userId, next, reason: '$status');
        expect(auth.currentToken?.refreshToken,
            next == null ? null : 'their-refresh');
      }
    }
  });

  test('a pull says which schema the app has, and the types it wants', () async {
    await auth.saveToken(AuthToken(
      accessToken: 'a',
      refreshToken: 'r',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
      userId: 'user-1',
    ));
    final api = interceptor();
    final client = HttpSyncClient(
        config: api.config, authService: auth, interceptor: api, deviceId: 'd');
    await client.pullOperations(cursor: '5_x', types: 'verse_list');
    await client.pullOperations(cursor: '5_x');
    final [first, second] =
        server.pulls.map((u) => u.queryParameters).toList();
    expect(first, containsPair('types', 'verse_list'));
    expect(first, containsPair('cursor', '5_x'));
    expect(first, containsPair('schema', '${SyncDatabase.currentSchemaVersion}'));
    expect(SyncDatabase.currentSchemaVersion, greaterThanOrEqualTo(42));
    expect(second.containsKey('types'), isFalse);
    expect(second, contains('schema'));
  });
}
