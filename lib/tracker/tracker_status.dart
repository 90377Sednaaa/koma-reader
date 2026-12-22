/// Reader-facing tracking statuses, shared by every tracker integration.
///
/// The mapping registry is centralized here (spec: "Status Mapping") so
/// adding MyAnimeList later means extending these functions, not touching
/// synchronization logic.
enum TrackerStatus { reading, completed, onHold, dropped, planToRead, repeating }

/// AniList `MediaListStatus` wire value for [status].
String anilistStatusFor(TrackerStatus status) => switch (status) {
      TrackerStatus.reading => 'CURRENT',
      TrackerStatus.completed => 'COMPLETED',
      TrackerStatus.onHold => 'PAUSED',
      TrackerStatus.dropped => 'DROPPED',
      TrackerStatus.planToRead => 'PLANNING',
      TrackerStatus.repeating => 'REPEATING',
    };

/// Parses an AniList status string; anything unknown degrades to reading
/// rather than dropping the entry.
TrackerStatus trackerStatusFor(String? anilistStatus) =>
    switch (anilistStatus) {
      'CURRENT' => TrackerStatus.reading,
      'REPEATING' => TrackerStatus.repeating,
      'COMPLETED' => TrackerStatus.completed,
      'PAUSED' => TrackerStatus.onHold,
      'DROPPED' => TrackerStatus.dropped,
      'PLANNING' => TrackerStatus.planToRead,
      _ => TrackerStatus.reading,
    };

/// MyAnimeList API v2 `my_list_status.status` wire value for [status].
String malStatusFor(TrackerStatus status) => switch (status) {
      TrackerStatus.reading || TrackerStatus.repeating => 'reading',
      TrackerStatus.completed => 'completed',
      TrackerStatus.onHold => 'on_hold',
      TrackerStatus.dropped => 'dropped',
      TrackerStatus.planToRead => 'plan_to_read',
    };

/// Parses a MyAnimeList API v2 list status string.
TrackerStatus trackerStatusFromMal(String? malStatus) =>
    switch (malStatus?.trim().toLowerCase()) {
      'reading' => TrackerStatus.reading,
      'completed' => TrackerStatus.completed,
      'on_hold' => TrackerStatus.onHold,
      'dropped' => TrackerStatus.dropped,
      'plan_to_read' => TrackerStatus.planToRead,
      _ => TrackerStatus.reading,
    };

/// Kitsu JSON:API `libraryEntries.status` wire value for [status].
String kitsuStatusFor(TrackerStatus status) => switch (status) {
      TrackerStatus.reading || TrackerStatus.repeating => 'current',
      TrackerStatus.completed => 'completed',
      TrackerStatus.onHold => 'on_hold',
      TrackerStatus.dropped => 'dropped',
      TrackerStatus.planToRead => 'planned',
    };

/// Parses a Kitsu JSON:API library entry status string.
TrackerStatus trackerStatusFromKitsu(String? kitsuStatus) =>
    switch (kitsuStatus?.trim().toLowerCase()) {
      'current' => TrackerStatus.reading,
      'completed' => TrackerStatus.completed,
      'on_hold' => TrackerStatus.onHold,
      'dropped' => TrackerStatus.dropped,
      'planned' => TrackerStatus.planToRead,
      _ => TrackerStatus.reading,
    };

/// MangaUpdates API v1 list ID for [status].
int mangaUpdatesListIdFor(TrackerStatus status) => switch (status) {
      TrackerStatus.reading || TrackerStatus.repeating => 0,
      TrackerStatus.planToRead => 1,
      TrackerStatus.completed => 2,
      TrackerStatus.dropped => 3,
      TrackerStatus.onHold => 4,
    };

/// Parses a MangaUpdates API v1 list ID.
TrackerStatus trackerStatusFromMangaUpdatesListId(int? listId) =>
    switch (listId) {
      0 => TrackerStatus.reading,
      1 => TrackerStatus.planToRead,
      2 => TrackerStatus.completed,
      3 => TrackerStatus.dropped,
      4 => TrackerStatus.onHold,
      _ => TrackerStatus.reading,
    };

/// Parses a device-local status name (as stored on `Bookmark.status`)
/// back to [TrackerStatus]; null when empty or unknown (callers then keep
/// showing the unset state). Distinct from [trackerStatusFor], which
/// decodes AniList wire values - a local name is never a wire value.
TrackerStatus? trackerStatusFromLocalName(String? name) {
  if (name == null || name.isEmpty) return null;
  for (final status in TrackerStatus.values) {
    if (status.name == name) return status;
  }
  return null;
}

/// Human-readable label used across tracker UI.
String trackerStatusLabel(TrackerStatus status) => switch (status) {
      TrackerStatus.reading => 'Reading',
      TrackerStatus.completed => 'Completed',
      TrackerStatus.onHold => 'On Hold',
      TrackerStatus.dropped => 'Dropped',
      TrackerStatus.planToRead => 'Plan to Read',
      TrackerStatus.repeating => 'Rereading',
    };
