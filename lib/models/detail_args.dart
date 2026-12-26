import '../models/manga.dart';
import '../models/unified_manga_metadata.dart';
import '../services/chapter_source.dart';

/// Arguments passed to the '/detail' route.
///
/// Encapsulates the target title identity ([entry] or [manga]) along with
/// the optional origin [heroTag] so the Title Details cover smoothly morphs
/// from the exact card the user tapped, without collisions across sections.
class DetailArgs {
  const DetailArgs({
    this.entry,
    this.manga,
    this.heroTag,
    this.preferredSourceId,
    this.anilistId,
    this.initialMetadata,
  });

  final SourceEntry? entry;
  final Manga? manga;
  final String? heroTag;

  /// Optional originating source ID prioritized when opening a suggested
  /// title without an explicit [entry] (e.g. from a Community Extension).
  final String? preferredSourceId;

  /// Canonical AniList Media ID when [manga] originated from AniList
  /// (e.g. Suggestions) rather than a legacy MAL/Jikan record.
  final int? anilistId;

  /// Pre-known metadata (English/Romaji/synonyms/synopsis) carried from a
  /// suggestion card so source matching keeps all title variants even when
  /// AniList metadata enrichment is disabled.
  final UnifiedMangaMetadata? initialMetadata;
}
