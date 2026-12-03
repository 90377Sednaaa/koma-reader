/// Reader-facing tracking statuses, shared by every tracker integration.
///
/// The mapping registry is centralized here (spec: "Status Mapping") so
/// adding MyAnimeList later means extending these functions, not touching
/// synchronization logic.
enum TrackerStatus { reading, completed, onHold, dropped, planToRead }

/// AniList `MediaListStatus` wire value for [status].
String anilistStatusFor(TrackerStatus status) => switch (status) {
      TrackerStatus.reading => 'CURRENT',
      TrackerStatus.completed => 'COMPLETED',
      TrackerStatus.onHold => 'PAUSED',
      TrackerStatus.dropped => 'DROPPED',
      TrackerStatus.planToRead => 'PLANNING',
    };

/// Parses an AniList status string. REPEATING is a reread, i.e. reading;
/// anything unknown degrades to reading rather than dropping the entry.
TrackerStatus trackerStatusFor(String? anilistStatus) =>
    switch (anilistStatus) {
      'CURRENT' || 'REPEATING' => TrackerStatus.reading,
      'COMPLETED' => TrackerStatus.completed,
      'PAUSED' => TrackerStatus.onHold,
      'DROPPED' => TrackerStatus.dropped,
      'PLANNING' => TrackerStatus.planToRead,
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
    };
