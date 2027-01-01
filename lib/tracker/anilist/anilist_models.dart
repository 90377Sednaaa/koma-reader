/// Parsed AniList domain objects. Field names deliberately avoid the wire
/// vocabulary so the rest of the tracker layer reads in app terms.
library;

class AniListViewer {
  const AniListViewer({
    required this.id,
    required this.name,
    required this.avatarUrl,
  });

  final int id;
  final String name;
  final String avatarUrl;
}

class AniListMedia {
  const AniListMedia({
    required this.id,
    this.malId,
    this.format = '',
    required this.totalChapters,
    required this.totalVolumes,
    required this.titleRomaji,
    required this.titleEnglish,
    required this.titleNative,
    required this.titleUserPreferred,
    required this.synonyms,
    required this.coverUrl,
  });

  final int id;
  final int? malId;
  final String format;
  final int? totalChapters;
  final int? totalVolumes;
  final String titleRomaji;
  final String titleEnglish;
  final String titleNative;
  final String titleUserPreferred;
  final List<String> synonyms;
  final String coverUrl;

  /// Every distinct non-empty title variant, for the matching engine.
  List<String> get searchableTitles => {
        titleRomaji,
        titleEnglish,
        titleNative,
        titleUserPreferred,
        ...synonyms,
      }.where((t) => t.trim().isNotEmpty).toList(growable: false);
}

class AniListMediaListEntry {
  const AniListMediaListEntry({
    required this.id,
    required this.media,
    required this.statusRaw,
    required this.progress,
    required this.progressVolumes,
    required this.score100,
    required this.notes,
    required this.startedAt,
    required this.completedAt,
    required this.remoteUpdatedAt,
  });

  final int id;
  final AniListMedia media;

  /// Raw AniList status ('CURRENT', 'REPEATING', ...). Interpretation goes
  /// through `trackerStatusFor` so the mapping stays centralized.
  final String statusRaw;
  final int progress;
  final int progressVolumes;

  /// Score on the POINT_100 scale (0..100); the app's canonical form.
  final double score100;
  final String notes;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final DateTime remoteUpdatedAt;
}
