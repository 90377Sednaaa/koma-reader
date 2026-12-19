/// Canonical identifiers for external manga database/tracker services.
///
/// AniList currently supports full two-way list sync and suggestions;
/// MyAnimeList (via Jikan v4), Kitsu (via Kitsu JSON:API), and MangaUpdates
/// (via MangaUpdates API v1) currently power zero-auth suggestions and are
/// registered here so future OAuth tracking plugs directly into
/// [TrackerRepository] and [TrackerTokenStore].
enum TrackerServiceId {
  anilist,
  mal,
  kitsu,
  mangaupdates;

  String get id => switch (this) {
        TrackerServiceId.anilist => 'anilist',
        TrackerServiceId.mal => 'mal',
        TrackerServiceId.kitsu => 'kitsu',
        TrackerServiceId.mangaupdates => 'mangaupdates',
      };

  String get displayName => switch (this) {
        TrackerServiceId.anilist => 'AniList',
        TrackerServiceId.mal => 'MyAnimeList',
        TrackerServiceId.kitsu => 'Kitsu',
        TrackerServiceId.mangaupdates => 'MangaUpdates',
      };

  String get shortLabel => switch (this) {
        TrackerServiceId.anilist => 'AniList',
        TrackerServiceId.mal => 'MAL',
        TrackerServiceId.kitsu => 'Kitsu',
        TrackerServiceId.mangaupdates => 'MU',
      };

  bool get supportsSync => true;

  bool get supportsSuggestions => true;

  static TrackerServiceId? tryParse(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    return switch (normalized) {
      'anilist' || 'al' => TrackerServiceId.anilist,
      'mal' || 'myanimelist' => TrackerServiceId.mal,
      'kitsu' => TrackerServiceId.kitsu,
      'mangaupdates' ||
      'mu' ||
      'bakaupdates' ||
      'baka-updates' =>
        TrackerServiceId.mangaupdates,
      _ => null,
    };
  }
}
