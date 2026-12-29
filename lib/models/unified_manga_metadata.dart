import '../services/chapter_source.dart';
import '../services/manga_preferences.dart';

/// Clean canonical metadata for a manga title, typically sourced from AniList
/// with graceful fallback to source-scraped metadata.
class UnifiedMangaMetadata {
  const UnifiedMangaMetadata({
    required this.id,
    this.malId,
    this.titleEnglish = '',
    this.titleRomaji = '',
    this.titleNative = '',
    this.titleUserPreferred = '',
    required this.coverUrl,
    this.bannerUrl,
    this.description = '',
    this.genres = const [],
    this.tags = const [],
    this.tagsFetched = false,
    this.authors = const [],
    this.artists = const [],
    this.status = '',
    this.format = '',
    this.isOneShot = false,
    this.averageScore,
    this.totalChapters,
    this.synonyms = const [],
  });

  /// AniList Media ID, or negative synthetic ID for unindexed/offline fallback.
  final int id;

  /// Official MyAnimeList manga ID (`idMal`) when reported by AniList.
  final int? malId;

  final String titleEnglish;
  final String titleRomaji;
  final String titleNative;
  final String titleUserPreferred;

  /// High-resolution permanent cover image URL.
  final String coverUrl;

  /// High-resolution banner image URL (if provided by AniList).
  final String? bannerUrl;

  /// Clean synopsis without scanlator adverts or HTML entities.
  final String description;

  /// Standardized genre tags.
  final List<String> genres;

  /// High-relevance non-spoiler thematic/demographic tags (e.g. `Isekai`,
  /// `Martial Arts`, `Regression`, `Shounen`, `Boys' Love`) reported by
  /// AniList alongside its 18 core [genres].
  final List<String> tags;

  /// True when [tags] was fetched from AniList (so older cached entries from
  /// before tag support can be upgraded lazily in a single `id_in` batch).
  final bool tagsFetched;

  /// Story author / original creator names.
  final List<String> authors;

  /// Artist / illustrator names when reported separately from [authors].
  final List<String> artists;

  /// Publication status (e.g. 'Ongoing', 'Completed', 'Hiatus', 'Cancelled').
  final String status;

  /// Publication format (e.g. 'Manga', 'Manhwa', 'Manhua').
  final String format;

  /// True when the upstream database explicitly classified this record as a
  /// one-shot (`ONE_SHOT`), so ambiguous short-title filter matching can
  /// distinguish a one-shot hit from a serialized source entry.
  final bool isOneShot;

  /// AniList average score (0..100).
  final int? averageScore;

  /// Total chapters count reported by the database.
  final int? totalChapters;

  /// Alternative titles / aliases.
  final List<String> synonyms;

  /// Preferred title based on language setting.
  String displayTitle({bool preferEnglish = true}) {
    if (preferEnglish && titleEnglish.trim().isNotEmpty) {
      return titleEnglish.trim();
    }
    if (titleRomaji.trim().isNotEmpty) {
      return titleRomaji.trim();
    }
    if (titleUserPreferred.trim().isNotEmpty) {
      return titleUserPreferred.trim();
    }
    if (titleEnglish.trim().isNotEmpty) {
      return titleEnglish.trim();
    }
    if (titleNative.trim().isNotEmpty) {
      return titleNative.trim();
    }
    return '';
  }

  /// Construct fallback metadata from a [SourceEntry] scraped from a reading source.
  factory UnifiedMangaMetadata.fromSourceEntry(SourceEntry entry) {
    final inferred = inferEntryFormat(entry);
    final String formatStr;
    if (inferred == 'manhwa') {
      formatStr = 'Manhwa';
    } else if (inferred == 'manhua') {
      formatStr = 'Manhua';
    } else if (inferred == 'manga') {
      formatStr = 'Manga';
    } else {
      formatStr = entry.format?.trim() ?? '';
    }

    return UnifiedMangaMetadata(
      id: -1 * entry.key.hashCode.abs(),
      titleEnglish: entry.title,
      titleRomaji: entry.altTitles.isNotEmpty ? entry.altTitles.first : '',
      titleUserPreferred: entry.title,
      coverUrl: entry.coverUrl,
      description: entry.description ?? '',
      genres: entry.genres,
      authors: entry.authors,
      artists: entry.artists,
      status: entry.status ?? '',
      format: formatStr,
      synonyms: entry.altTitles,
    );
  }

  /// Parse from AniList GraphQL JSON response.
  factory UnifiedMangaMetadata.fromAniListJson(Map<String, dynamic> json) {
    final title = json['title'] as Map<String, dynamic>? ?? const {};
    final romaji = (title['romaji'] ?? '').toString();
    final english = (title['english'] ?? '').toString();
    final native = (title['native'] ?? '').toString();
    final userPreferred = (title['userPreferred'] ?? '').toString();

    final coverImage = json['coverImage'] as Map<String, dynamic>? ?? const {};
    final cover = (coverImage['extraLarge'] ??
            coverImage['large'] ??
            coverImage['medium'] ??
            '')
        .toString();

    final banner = json['bannerImage']?.toString();

    var desc = (json['description'] ?? '').toString();
    // Strip common HTML entities/tags if returned
    desc = desc
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&quot;', '"')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&#039;', "'")
        .replaceAll('&nbsp;', ' ')
        .trim();

    final genres = <String>[];
    if (json['genres'] is List) {
      for (final g in json['genres'] as List) {
        if (g != null && g.toString().trim().isNotEmpty) {
          genres.add(g.toString().trim());
        }
      }
    }
    if (json['isAdult'] == true &&
        !genres.any((g) => g.toLowerCase() == 'hentai')) {
      genres.add('Hentai');
    }

    final tags = <String>[];
    final hasTagsField = json.containsKey('tags');
    if (json['tags'] is List) {
      final ranked = <(String, int)>[];
      for (final rawTag in json['tags'] as List) {
        if (rawTag is! Map) continue;
        if (rawTag['isMediaSpoiler'] == true) continue;
        final name = (rawTag['name'] ?? '').toString().trim();
        if (name.isEmpty) continue;
        final rank = (rawTag['rank'] as num?)?.toInt() ?? 0;
        // Keep high-relevance tags (rank >= 40) so weakly related tags never
        // cause false positives when filtering Comic Preferences.
        if (rank >= 40) {
          ranked.add((name, rank));
        }
      }
      ranked.sort((a, b) => b.$2.compareTo(a.$2));
      for (final (name, _) in ranked) {
        if (!tags.contains(name)) tags.add(name);
      }
    }

    final synonyms = <String>[];
    if (json['synonyms'] is List) {
      for (final s in json['synonyms'] as List) {
        if (s != null && s.toString().trim().isNotEmpty) {
          synonyms.add(s.toString().trim());
        }
      }
    }

    final authors = <String>[];
    final artists = <String>[];
    final staff = json['staff'];
    if (staff is Map && staff['edges'] is List) {
      for (final edge in staff['edges'] as List) {
        if (edge is! Map) continue;
        final node = edge['node'];
        final name = node is Map && node['name'] is Map
            ? node['name']['full']?.toString().trim() ?? ''
            : '';
        if (name.isEmpty) continue;
        final role = (edge['role'] ?? '').toString().toLowerCase();
        const excludedRoles = [
          'translat',
          'letter',
          'editor',
          'assistant',
          'touch-up',
          'proofread',
          'typeset',
          'retouch',
          'localiz',
          'clean',
        ];
        if (excludedRoles.any(role.contains)) continue;
        final isStory = role.contains('story') ||
            role.contains('original') ||
            role.contains('author') ||
            role.contains('writer') ||
            role.contains('script');
        final isArt = role.contains('art') || role.contains('illustrat');
        if (isStory && !authors.contains(name)) authors.add(name);
        if (isArt && !artists.contains(name)) artists.add(name);
      }
    } else if (staff is Map && staff['nodes'] is List) {
      for (final node in staff['nodes'] as List) {
        if (node is Map && node['name'] is Map) {
          final full = node['name']['full'];
          if (full != null && full.toString().trim().isNotEmpty) {
            final clean = full.toString().trim();
            if (!authors.contains(clean)) authors.add(clean);
          }
        }
      }
    }

    // Format determination: check NOVEL before countryOfOrigin so Korean and
    // Chinese web novels stay 'Novel' instead of being misclassified as
    // 'Manhwa' / 'Manhua' and slipping into manga metadata matching.
    String formatStr = 'Manga';
    final rawFormat = (json['format'] ?? '').toString().toUpperCase();
    final country = (json['countryOfOrigin'] ?? '').toString().toUpperCase();
    if (rawFormat == 'NOVEL') {
      formatStr = 'Novel';
    } else if (country == 'KR') {
      formatStr = 'Manhwa';
    } else if (country == 'CN' || country == 'TW' || country == 'HK') {
      formatStr = 'Manhua';
    } else {
      if (rawFormat == 'MANHWA') {
        formatStr = 'Manhwa';
      } else if (rawFormat == 'MANHUA') {
        formatStr = 'Manhua';
      } else if (rawFormat == 'ONE_SHOT' || rawFormat == 'MANGA') {
        formatStr = 'Manga';
      } else if (rawFormat.isNotEmpty) {
        formatStr = rawFormat[0] + rawFormat.substring(1).toLowerCase();
      }
    }

    // Status normalization: 'RELEASING' -> 'Ongoing', 'FINISHED' -> 'Completed'
    final rawStatus = (json['status'] ?? '').toString().toUpperCase();
    String statusStr = switch (rawStatus) {
      'RELEASING' => 'Ongoing',
      'FINISHED' => 'Completed',
      'NOT_YET_RELEASED' => 'Upcoming',
      'CANCELLED' => 'Cancelled',
      'HIATUS' => 'Hiatus',
      _ => rawStatus.isNotEmpty
          ? rawStatus[0] + rawStatus.substring(1).toLowerCase()
          : '',
    };

    final rawMalId = json['idMal'];
    final parsedMalId = rawMalId is int
        ? rawMalId
        : int.tryParse('${rawMalId ?? ''}');
    return UnifiedMangaMetadata(
      id: json['id'] is int ? json['id'] as int : int.tryParse('${json['id']}') ?? 0,
      malId: (parsedMalId != null && parsedMalId > 0) ? parsedMalId : null,
      titleEnglish: english,
      titleRomaji: romaji,
      titleNative: native,
      titleUserPreferred: userPreferred,
      coverUrl: cover,
      bannerUrl: banner,
      description: desc,
      genres: genres,
      tags: tags,
      tagsFetched: hasTagsField,
      authors: authors,
      artists: artists,
      status: statusStr,
      format: formatStr,
      isOneShot: rawFormat == 'ONE_SHOT',
      averageScore: json['averageScore'] is int
          ? json['averageScore'] as int
          : int.tryParse('${json['averageScore']}'),
      totalChapters: json['chapters'] is int
          ? json['chapters'] as int
          : int.tryParse('${json['chapters']}'),
      synonyms: synonyms,
    );
  }

  factory UnifiedMangaMetadata.fromJson(Map<String, dynamic> json) {
    return UnifiedMangaMetadata(
      id: json['id'] as int? ?? 0,
      malId: json['malId'] as int?,
      titleEnglish: json['titleEnglish'] as String? ?? '',
      titleRomaji: json['titleRomaji'] as String? ?? '',
      titleNative: json['titleNative'] as String? ?? '',
      titleUserPreferred: json['titleUserPreferred'] as String? ?? '',
      coverUrl: json['coverUrl'] as String? ?? '',
      bannerUrl: json['bannerUrl'] as String?,
      description: json['description'] as String? ?? '',
      genres: (json['genres'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      tags: (json['tags'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      tagsFetched: json['tagsFetched'] == true,
      authors: (json['authors'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      artists: (json['artists'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      status: json['status'] as String? ?? '',
      format: json['format'] as String? ?? '',
      isOneShot: json['isOneShot'] == true,
      averageScore: json['averageScore'] as int?,
      totalChapters: json['totalChapters'] as int?,
      synonyms: (json['synonyms'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        if (malId != null && malId! > 0) 'malId': malId,
        'titleEnglish': titleEnglish,
        'titleRomaji': titleRomaji,
        'titleNative': titleNative,
        'titleUserPreferred': titleUserPreferred,
        'coverUrl': coverUrl,
        'bannerUrl': bannerUrl,
        'description': description,
        'genres': genres,
        if (tags.isNotEmpty) 'tags': tags,
        if (tagsFetched) 'tagsFetched': true,
        'authors': authors,
        'artists': artists,
        'status': status,
        'format': format,
        if (isOneShot) 'isOneShot': true,
        'averageScore': averageScore,
        'totalChapters': totalChapters,
        'synonyms': synonyms,
      };
}
