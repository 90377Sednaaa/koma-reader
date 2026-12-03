/// A manga title as returned by the Jikan (MyAnimeList) API.
class Manga {
  const Manga({
    required this.id,
    required this.title,
    this.titleEnglish,
    required this.coverUrl,
    this.synopsis,
    this.score = 0,
    this.genres = const [],
    this.authors = const [],
    this.artists = const [],
    this.serializations = const [],
    this.chapters,
    this.volumes,
    this.rank,
    this.status,
  });

  /// MyAnimeList id.
  final int id;

  /// Romaji title.
  final String title;

  /// English title, when MyAnimeList has one.
  final String? titleEnglish;

  /// Cover image URL (Jikan CDN).
  final String coverUrl;

  final String? synopsis;
  final double score;
  final List<String> genres;

  /// Story author names, e.g. "Fuse".
  final List<String> authors;

  /// Artist / illustrator names when distinct from [authors].
  final List<String> artists;

  /// Magazine/publisher serializations, e.g. "Monthly Shonen Sunday".
  final List<String> serializations;

  final int? chapters;
  final int? volumes;
  final int? rank;
  final String? status;

  String get displayTitle =>
      titleEnglish != null && titleEnglish!.isNotEmpty ? titleEnglish! : title;

  /// Parse the Jikan `/manga` / `/top/manga` payload.
  factory Manga.fromJikan(Map<String, dynamic> json) {
    final images = json['images'] as Map<String, dynamic>? ?? const {};
    final webp = images['webp'] as Map<String, dynamic>? ?? const {};
    final jpg = images['jpg'] as Map<String, dynamic>? ?? const {};

    final cover =
        (webp['large_image_url'] ??
                webp['image_url'] ??
                jpg['large_image_url'] ??
                jpg['image_url'] ??
                '')
            .toString();

    final genres = <String>[];
    if (json['genres'] is List) {
      for (final g in json['genres'] as List) {
        final name = (g as Map<String, dynamic>)['name'];
        if (name != null && name.toString().isNotEmpty) {
          genres.add(name.toString());
        }
      }
    }

    return Manga(
      id: json['mal_id'] as int? ?? 0,
      title: json['title']?.toString() ?? 'Untitled',
      titleEnglish: json['title_english']?.toString(),
      coverUrl: cover,
      synopsis: json['synopsis']?.toString(),
      score: (json['score'] as num?)?.toDouble() ?? 0,
      genres: genres,
      authors: [
        for (final a in (json['authors'] as List? ?? const []))
          if ((a as Map<String, dynamic>)['name'] != null)
            a['name'].toString(),
      ],
      serializations: [
        for (final s in (json['serializations'] as List? ?? const []))
          if ((s as Map<String, dynamic>)['name'] != null)
            s['name'].toString(),
      ],
      chapters: json['chapters'] as int?,
      volumes: json['volumes'] as int?,
      rank: json['rank'] as int?,
      status: json['status']?.toString(),
    );
  }
}
