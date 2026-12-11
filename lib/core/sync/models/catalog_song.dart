/// One hit from the hosted song catalog (`GET /v1/catalog/songs/search`).
///
/// A summary carries only a short snippet of lyrics; the full song comes from
/// `GET /v1/catalog/songs/:id` as a [CatalogSong]. Catalog songs are reference
/// data owned by the server: a user's copy is an ordinary song that records
/// [id] as its `catalogSongId`.
class CatalogSongSummary {
  final String id;
  final String title;

  /// Latin transliteration of the title. Empty when the source gave none.
  final String titleEn;

  /// Catalog language code: `te`, `en`, `hi` or `ur`.
  final String language;
  final String book;
  final String number;
  final String source;

  /// First ~80 characters of the lyrics, whitespace collapsed.
  final String snippet;

  const CatalogSongSummary({
    required this.id,
    required this.title,
    this.titleEn = '',
    required this.language,
    this.book = '',
    this.number = '',
    this.source = '',
    this.snippet = '',
  });

  factory CatalogSongSummary.fromJson(Map<String, dynamic> json) {
    return CatalogSongSummary(
      id: json['id'] as String,
      title: json['title'] as String,
      titleEn: json['titleEn'] as String? ?? '',
      language: json['language'] as String? ?? '',
      book: json['book'] as String? ?? '',
      number: json['number'] as String? ?? '',
      source: json['source'] as String? ?? '',
      snippet: json['snippet'] as String? ?? '',
    );
  }
}

/// One page of search hits.
class CatalogSearchPage {
  final List<CatalogSongSummary> songs;

  /// True when the page came back full, so another page may exist. A hint: the
  /// next page can still be empty.
  final bool hasMore;

  const CatalogSearchPage({required this.songs, required this.hasMore});

  factory CatalogSearchPage.fromJson(Map<String, dynamic> json) {
    final list = (json['songs'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(CatalogSongSummary.fromJson)
        .toList();
    return CatalogSearchPage(
      songs: list,
      hasMore: json['hasMore'] as bool? ?? false,
    );
  }
}

/// A full catalog song, with lyrics and attribution.
class CatalogSong {
  final String id;
  final String source;

  /// Page the song was taken from, kept for attribution.
  final String url;
  final String title;
  final String titleEn;
  final String language;
  final String artist;
  final String book;
  final String number;
  final String bibleVerse;
  final String youtube;
  final String genre;
  final String lyrics;
  final String copyright;

  const CatalogSong({
    required this.id,
    this.source = '',
    this.url = '',
    required this.title,
    this.titleEn = '',
    required this.language,
    this.artist = '',
    this.book = '',
    this.number = '',
    this.bibleVerse = '',
    this.youtube = '',
    this.genre = '',
    required this.lyrics,
    this.copyright = '',
  });

  factory CatalogSong.fromJson(Map<String, dynamic> json) {
    return CatalogSong(
      id: json['id'] as String,
      source: json['source'] as String? ?? '',
      url: json['url'] as String? ?? '',
      title: json['title'] as String,
      titleEn: json['titleEn'] as String? ?? '',
      language: json['language'] as String? ?? '',
      artist: json['artist'] as String? ?? '',
      book: json['book'] as String? ?? '',
      number: json['number'] as String? ?? '',
      bibleVerse: json['bibleVerse'] as String? ?? '',
      youtube: json['youtube'] as String? ?? '',
      genre: json['genre'] as String? ?? '',
      lyrics: json['lyrics'] as String? ?? '',
      copyright: json['copyright'] as String? ?? '',
    );
  }
}
