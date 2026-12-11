import '../models/catalog_song.dart';
import 'base_social_api_service.dart';

/// Online-only access to the hosted song catalog (`/v1/catalog/songs`).
///
/// The catalog is far too large to sync to a device, so it is searched on the
/// server and a song is fetched only when the user looks at it or adds it. It
/// reuses [BaseSocialApiService] for token refresh, retry and timeouts; only the
/// URL prefix differs.
class CatalogApiService extends BaseSocialApiService {
  CatalogApiService({
    required super.config,
    required super.authService,
    required super.interceptor,
  });

  @override
  Uri buildUri(String path, [Map<String, String>? queryParams]) {
    return Uri.parse('${config.apiBaseUrl}/v1/catalog/songs$path').replace(
      queryParameters: queryParams?.isNotEmpty == true ? queryParams : null,
    );
  }

  /// Searches published catalog songs. [query] must be at least two
  /// characters; the server rejects shorter ones. [language] is a catalog code
  /// (`te`, `en`, `hi`, `ur`) or null for any language.
  Future<CatalogSearchPage> search(
    String query, {
    String? language,
    int limit = 20,
    int offset = 0,
  }) async {
    final response = await httpGet(
      '/search',
      queryParams: {
        'q': query,
        if (language != null && language.isNotEmpty) 'lang': language,
        'limit': '$limit',
        'offset': '$offset',
      },
    );
    assertSuccess(response, 'Search songs');
    return CatalogSearchPage.fromJson(parseBody(response));
  }

  /// The full song with lyrics. Throws [SocialApiException] with status 404
  /// when the song is unknown or has been unpublished.
  Future<CatalogSong> getSong(String id) async {
    final response = await httpGet('/$id');
    assertSuccess(response, 'Load song');
    final body = parseBody(response);
    return CatalogSong.fromJson(body['song'] as Map<String, dynamic>);
  }
}
