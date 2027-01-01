/// GraphQL documents for the AniList API. Kept as constants so the API
/// client (Task 5) stays free of wire-format details.
library;

const String anilistViewerQuery = '''
query {
  Viewer {
    id
    name
    avatar { large }
  }
}
''';

/// Full manga library for the signed-in user, including the media metadata
/// the matcher needs. Chunked pagination is handled by requesting the whole
/// collection (AniList returns every chunk under `lists`).
const String anilistLibraryQuery = '''
query (\$userId: Int) {
  MediaListCollection(userId: \$userId, type: MANGA) {
    lists {
      name
      entries {
        id
        status
        progress
        progressVolumes
        score(format: POINT_100)
        notes
        startedAt { year month day }
        completedAt { year month day }
        private
        updatedAt
        media {
          id
          idMal
          chapters
          volumes
          synonyms
          title {
            romaji
            english
            native
            userPreferred
          }
          coverImage { large }
        }
      }
    }
  }
}
''';

const String anilistSaveEntryMutation = '''
mutation (
  \$mediaId: Int
  \$status: MediaListStatus
  \$progress: Int
  \$scoreRaw: Int
  \$startedAt: FuzzyDateInput
  \$completedAt: FuzzyDateInput
  \$private: Boolean
) {
  SaveMediaListEntry(
    mediaId: \$mediaId
    status: \$status
    progress: \$progress
    scoreRaw: \$scoreRaw
    startedAt: \$startedAt
    completedAt: \$completedAt
    private: \$private
  ) {
    id
    mediaId
    status
    progress
    score(format: POINT_100)
    private
  }
}
''';

const String anilistDeleteEntryMutation = '''
mutation (\$id: Int) {
  DeleteMediaListEntry(id: \$id) {
    deleted
  }
}
''';

/// Small ranked MANGA search used to auto-identify an untracked bookmark
/// before mirroring its manual status. Adult entries are INCLUDED: sources
/// such as external source surface adult titles, and filtering them out would
/// make those saved titles impossible to identify and track.
const String anilistMediaSearchQuery = '''
query (\$search: String) {
  Page(perPage: 8) {
    media(search: \$search, type: MANGA, format_not: NOVEL) {
      id
      idMal
      format
      chapters
      volumes
      synonyms
      title {
        romaji
        english
        native
        userPreferred
      }
      coverImage { large }
    }
  }
}
''';


const String _anilistRichMediaFields = '''
      id
      idMal
      chapters
      volumes
      status
      format
      countryOfOrigin
      description(asHtml: false)
      genres
      tags {
        name
        rank
        isMediaSpoiler
      }
      averageScore
      synonyms
      title {
        romaji
        english
        native
        userPreferred
      }
      coverImage {
        extraLarge
        large
        medium
      }
      bannerImage
      staff(sort: [RELEVANCE, ID], perPage: 10) {
        edges {
          role
          node {
            name {
              full
            }
          }
        }
      }
''';

/// Rich manga search used by the unified metadata engine. Excludes `NOVEL`
/// format so manga adaptations do not waste search slots on light novels.
const String anilistMediaSearchRichQuery = '''
query (\$search: String) {
  Page(perPage: 8) {
    media(search: \$search, type: MANGA, format_not: NOVEL) {
$_anilistRichMediaFields
    }
  }
}
''';

/// Direct query by AniList ID for exact external link resolution.
const String anilistMediaByIdQuery = '''
query (\$id: Int) {
  Media(id: \$id, type: MANGA) {
$_anilistRichMediaFields
  }
}
''';

/// Batched lookup by AniList IDs (`id_in`) for zero-ambiguity background
/// prefetch when sources (e.g. external source, external source) already report `al` IDs.
const String anilistMediaByIdsQuery = '''
query (\$ids: [Int]) {
  Page(perPage: 50) {
    media(id_in: \$ids, type: MANGA) {
$_anilistRichMediaFields
    }
  }
}
''';

/// Builds a single aliased GraphQL query resolving up to [count] title
/// searches in one HTTP round-trip for background browse sweeps.
String buildAniListBatchSearchRichQuery(int count) {
  final vars = [for (var i = 0; i < count; i++) '\$q$i: String'].join(', ');
  final pages = [
    for (var i = 0; i < count; i++)
      '  q$i: Page(perPage: 5) { media(search: \$q$i, type: MANGA, format_not: NOVEL) {\n$_anilistRichMediaFields  } }',
  ].join('\n');
  return 'query ($vars) {\n$pages\n}';
}

/// Minimal AniList fields needed solely for Comic Preferences classification
/// (format/origin, genres, non-spoiler tags, adult flag, and title matching)
/// without fetching display assets (descriptions, covers, banners, or staff).
const String _anilistFilterMediaFields = '''
      id
      format
      countryOfOrigin
      isAdult
      genres
      tags {
        name
        rank
        isMediaSpoiler
      }
      synonyms
      title {
        romaji
        english
        native
        userPreferred
      }
''';

/// Lightweight aliased GraphQL batch query used for Comic Preferences
/// classification when AniList display metadata enrichment is turned off.
String buildAniListBatchSearchFilterQuery(int count) {
  final vars = [for (var i = 0; i < count; i++) '\$q$i: String'].join(', ');
  final pages = [
    for (var i = 0; i < count; i++)
      '  q$i: Page(perPage: 5) { media(search: \$q$i, type: MANGA, format_not: NOVEL) {\n$_anilistFilterMediaFields  } }',
  ].join('\n');
  return 'query ($vars) {\n$pages\n}';
}

/// Zero-auth AniList query returning related manga and user recommendations
/// for a resolved AniList Media ID.
const String anilistMediaSuggestionsQuery = '''
query (\$id: Int) {
  Media(id: \$id, type: MANGA) {
    id
    idMal
    relations {
      edges {
        relationType(version: 2)
        node {
          type
          isAdult
$_anilistRichMediaFields
        }
      }
    }
    recommendations(sort: [RATING_DESC, ID], perPage: 25) {
      nodes {
        rating
        mediaRecommendation {
          type
          isAdult
$_anilistRichMediaFields
        }
      }
    }
  }
}
''';
