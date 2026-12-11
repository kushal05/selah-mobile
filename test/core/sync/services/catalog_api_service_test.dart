// The catalog is searched and fetched over HTTP, never synced, so the request
// the app sends and the way it reads the answer are the whole contract with
// GET /v1/catalog/songs/*.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notify/core/sync/config/sync_config.dart';
import 'package:notify/core/sync/models/catalog_song.dart';
import 'package:notify/core/sync/services/api_interceptor.dart';
import 'package:notify/core/sync/services/auth_service.dart';
import 'package:notify/core/sync/services/base_social_api_service.dart';
import 'package:notify/core/sync/services/catalog_api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferences prefs;
  late List<http.Request> requests;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    requests = [];
  });

  CatalogApiService serviceAnswering(int status, Object body) {
    final auth = AuthService(prefs);
    final client = MockClient((request) async {
      requests.add(request);
      return http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final config = SyncConfig.fromEnvironment(apiBaseUrl: 'https://example.test');
    return CatalogApiService(
      config: config,
      authService: auth,
      interceptor: ApiInterceptor(config: config, authService: auth, httpClient: client),
    );
  }

  const hit = {
    'id': 'cat-1',
    'title': 'తలవంచకు నేస్తమా',
    'titleEn': 'Talavanchaku nestamaa',
    'language': 'te',
    'book': 'Telugu Christian Songs',
    'number': '12',
    'source': 'songsofzion',
    'snippet': 'తలవంచకు నేస్తమా నీ తలనెత్తి చూడు',
  };

  group('search', () {
    test('asks /v1/catalog/songs/search with the query, language and paging',
        () async {
      final api = serviceAnswering(200, {'success': true, 'songs': [hit], 'hasMore': false});

      await api.search('తలవంచకు', language: 'te', limit: 20, offset: 40);

      final url = requests.single.url;
      expect(url.path, '/v1/catalog/songs/search');
      expect(url.queryParameters, {
        'q': 'తలవంచకు',
        'lang': 'te',
        'limit': '20',
        'offset': '40',
      }, reason: 'Telugu text must survive URL encoding');
      expect(requests.single.method, 'GET');
    });

    test('leaves out lang when no language is chosen', () async {
      final api = serviceAnswering(200, {'success': true, 'songs': [], 'hasMore': false});

      await api.search('grace');

      expect(requests.single.url.queryParameters.containsKey('lang'), isFalse);
      expect(requests.single.url.queryParameters['limit'], '20');
      expect(requests.single.url.queryParameters['offset'], '0');
    });

    test('reads hits and the has-more flag', () async {
      final api = serviceAnswering(200, {'success': true, 'songs': [hit], 'hasMore': true});

      final page = await api.search('talavanchaku');

      expect(page.hasMore, isTrue);
      final song = page.songs.single;
      expect(song.id, 'cat-1');
      expect(song.title, 'తలవంచకు నేస్తమా');
      expect(song.titleEn, 'Talavanchaku nestamaa');
      expect(song.language, 'te');
      expect(song.book, 'Telugu Christian Songs');
      expect(song.number, '12');
      expect(song.snippet, startsWith('తలవంచకు'));
    });

    test('an empty page is empty, not an error', () async {
      final api = serviceAnswering(200, {'success': true, 'songs': [], 'hasMore': false});

      final page = await api.search('zzzz');

      expect(page.songs, isEmpty);
      expect(page.hasMore, isFalse);
    });

    test('a hit with only the required fields still parses', () {
      final song = CatalogSongSummary.fromJson(
          {'id': 'a', 'title': 'T', 'language': 'en'});

      expect(song.titleEn, '');
      expect(song.snippet, '');
    });

    test('a validation error surfaces the server message', () async {
      final api = serviceAnswering(400, {
        'success': false,
        'error': 'VALIDATION_ERROR',
        'message': 'q must be between 2 and 100 characters',
      });

      await expectLater(
        api.search('a'),
        throwsA(isA<SocialApiException>()
            .having((e) => e.statusCode, 'statusCode', 400)
            .having((e) => e.message, 'message', contains('between 2 and 100'))),
      );
    });

    test('a rate-limit response throws with its status', () async {
      final api = serviceAnswering(429, {'success': false, 'error': 'RATE_LIMITED', 'message': 'slow down'});

      await expectLater(
        api.search('grace'),
        throwsA(isA<SocialApiException>().having((e) => e.statusCode, 'statusCode', 429)),
      );
    });
  });

  group('getSong', () {
    test('fetches /v1/catalog/songs/:id and reads the song', () async {
      final api = serviceAnswering(200, {
        'success': true,
        'song': {
          ...hit,
          'url': 'https://songsofzion.org/songs/x',
          'artist': '',
          'bibleVerse': 'Romans 12:2',
          'youtube': '',
          'genre': '',
          'lyrics': 'తలవంచకు నేస్తమా\nనీ తలనెత్తి చూడు',
          'copyright': '',
        },
      });

      final song = await api.getSong('cat-1');

      expect(requests.single.url.path, '/v1/catalog/songs/cat-1');
      expect(song.id, 'cat-1');
      expect(song.url, 'https://songsofzion.org/songs/x');
      expect(song.bibleVerse, 'Romans 12:2');
      expect(song.lyrics, 'తలవంచకు నేస్తమా\nనీ తలనెత్తి చూడు');
    });

    test('an unknown or unpublished song is a 404', () async {
      final api = serviceAnswering(404, {'success': false, 'error': 'NOT_FOUND', 'message': 'song not found'});

      await expectLater(
        api.getSong('nope'),
        throwsA(isA<SocialApiException>().having((e) => e.statusCode, 'statusCode', 404)),
      );
    });
  });
}
