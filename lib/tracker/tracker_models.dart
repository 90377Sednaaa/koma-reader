/// Domain objects for tracker integration: the connected account, one
/// mapping per tracked manga (the AniList <-> bookmark relationship), and
/// the last-sync summary surfaced in reports.
///
/// Serialization is hand-rolled like [Bookmark] - tolerant of missing or
/// malformed fields so old/partial documents never crash the app.
library;

import 'tracker_service_id.dart';
import 'tracker_status.dart';

/// Search hit returned when binding a bookmark to any supported tracker.
class TrackerSearchResult {
  const TrackerSearchResult({
    required this.service,
    required this.remoteId,
    required this.title,
    this.altTitles = const [],
    this.coverUrl = '',
    this.totalChapters,
    this.mediaType,
    this.status,
  });

  final TrackerServiceId service;
  final int remoteId;
  final String title;
  final List<String> altTitles;
  final String coverUrl;
  final int? totalChapters;
  final String? mediaType;
  final String? status;
}

/// Live progress snapshot for pushing unlinked local library titles to a
/// connected tracker ([TrackerProvider.syncLibraryToTracker]).
class LibraryPushProgress {
  const LibraryPushProgress({
    required this.service,
    required this.total,
    required this.processed,
    required this.linked,
    required this.skipped,
    this.currentTitle = '',
    this.cancelled = false,
  });

  final TrackerServiceId service;
  final int total;
  final int processed;
  final int linked;
  final int skipped;
  final String currentTitle;
  final bool cancelled;

  double get fraction => total <= 0 ? 0 : (processed / total).clamp(0.0, 1.0);
}

enum TrackerConnectionState { connected, reconnectNeeded, error }

TrackerConnectionState trackerConnectionStateOf(String? raw) =>
    switch (raw) {
      'reconnectNeeded' => TrackerConnectionState.reconnectNeeded,
      'error' => TrackerConnectionState.error,
      _ => TrackerConnectionState.connected,
    };

enum TrackerMappingState { ok, unmatched, orphaned, error }

TrackerMappingState trackerMappingStateOf(String? raw) =>
    switch (raw) {
      'ok' => TrackerMappingState.ok,
      'orphaned' => TrackerMappingState.orphaned,
      'error' => TrackerMappingState.error,
      _ => TrackerMappingState.unmatched,
    };

class SyncSummary {
  const SyncSummary({
    this.syncedCount = 0,
    this.updatedCount = 0,
    this.unmatchedCount = 0,
    this.orphanedCount = 0,
    this.errors = const [],
  });

  final int syncedCount;
  final int updatedCount;
  final int unmatchedCount;
  final int orphanedCount;
  final List<String> errors;

  Map<String, dynamic> toMap() => {
        'syncedCount': syncedCount,
        'updatedCount': updatedCount,
        'unmatchedCount': unmatchedCount,
        'orphanedCount': orphanedCount,
        'errors': errors,
      };

  factory SyncSummary.fromMap(Map<String, dynamic> map) => SyncSummary(
        syncedCount: (map['syncedCount'] as num?)?.toInt() ?? 0,
        updatedCount: (map['updatedCount'] as num?)?.toInt() ?? 0,
        unmatchedCount: (map['unmatchedCount'] as num?)?.toInt() ?? 0,
        orphanedCount: (map['orphanedCount'] as num?)?.toInt() ?? 0,
        errors: [
          for (final e in (map['errors'] as List?) ?? const [])
            if (e != null) e.toString(),
        ],
      );
}

class TrackerAccount {
  const TrackerAccount({
    required this.trackerId,
    required this.username,
    required this.trackerUserId,
    required this.avatarUrl,
    this.connectedAt,
    this.lastSyncAt,
    this.lastSyncSummary,
    this.connectionState = TrackerConnectionState.connected,
  });

  final String trackerId;
  final String username;
  final int trackerUserId;
  final String avatarUrl;
  final DateTime? connectedAt;
  final DateTime? lastSyncAt;
  final SyncSummary? lastSyncSummary;
  final TrackerConnectionState connectionState;

  TrackerAccount copyWith({
    String? username,
    int? trackerUserId,
    String? avatarUrl,
    DateTime? lastSyncAt,
    SyncSummary? lastSyncSummary,
    TrackerConnectionState? connectionState,
  }) =>
      TrackerAccount(
        trackerId: trackerId,
        username: username ?? this.username,
        trackerUserId: trackerUserId ?? this.trackerUserId,
        avatarUrl: avatarUrl ?? this.avatarUrl,
        connectedAt: connectedAt,
        lastSyncAt: lastSyncAt ?? this.lastSyncAt,
        lastSyncSummary: lastSyncSummary ?? this.lastSyncSummary,
        connectionState: connectionState ?? this.connectionState,
      );

  Map<String, dynamic> toMap() => {
        'trackerId': trackerId,
        'username': username,
        'trackerUserId': trackerUserId,
        'avatarUrl': avatarUrl,
        'connectedAt': connectedAt,
        'lastSyncAt': lastSyncAt,
        'connectionState': switch (connectionState) {
          TrackerConnectionState.connected => 'connected',
          TrackerConnectionState.reconnectNeeded => 'reconnectNeeded',
          TrackerConnectionState.error => 'error',
        },
        if (lastSyncSummary != null) 'lastSyncSummary': lastSyncSummary!.toMap(),
      };

  factory TrackerAccount.fromMap(Map<String, dynamic> map) => TrackerAccount(
        trackerId: map['trackerId']?.toString() ?? '',
        username: map['username']?.toString() ?? '',
        trackerUserId: (map['trackerUserId'] as num?)?.toInt() ?? 0,
        avatarUrl: map['avatarUrl']?.toString() ?? '',
        connectedAt: _timestamp(map['connectedAt']),
        lastSyncAt: _timestamp(map['lastSyncAt']),
        lastSyncSummary: map['lastSyncSummary'] is Map
            ? SyncSummary.fromMap(
                (map['lastSyncSummary'] as Map).cast<String, dynamic>())
            : null,
        connectionState:
            trackerConnectionStateOf(map['connectionState']?.toString()),
      );
}

class TrackerMangaMapping {
  const TrackerMangaMapping({
    required this.tracker,
    required this.trackerMangaId,
    this.bookmarkKey = '',
    this.sourceId = '',
    this.sourceKey = '',
    this.titleSnapshot = '',
    this.coverUrl = '',
    this.statusRaw = 'PLANNING',
    this.progress = 0,
    this.progressVolumes = 0,
    this.score100 = 0,
    this.mediaChapters,
    this.notes = '',
    this.remoteEntryId = '',
    this.startedAt,
    this.completedAt,
    this.isPrivate = false,
    this.scoreFormat = 'POINT_100',
    this.remoteUpdatedAt,
    this.lastPushedProgress = 0,
    this.lastSyncedAt,
    // Default `ok`, not `unmatched`: an unstated state must survive a
    // toMap/fromMap roundtrip as `ok`, while decoding a document that has no
    // stored state still degrades to `unmatched` via [trackerMappingStateOf].
    this.state = TrackerMappingState.ok,
    this.errorMessage = '',
  });

  final String tracker;
  final int trackerMangaId;
  final String bookmarkKey;
  final String sourceId;
  final String sourceKey;
  final String titleSnapshot;
  final String coverUrl;

  /// Raw AniList status; interpretation goes through the central registry.
  final String statusRaw;
  TrackerStatus get status => trackerStatusFor(statusRaw);

  final int progress;
  final int progressVolumes;
  final double score100;
  final int? mediaChapters;
  final String notes;

  /// Optional remote list-entry identifier (e.g. Kitsu JSON:API
  /// `library-entries/{id}`) so updates PATCH directly without extra queries.
  final String remoteEntryId;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final bool isPrivate;
  final String scoreFormat;
  final DateTime? remoteUpdatedAt;
  final int lastPushedProgress;
  final DateTime? lastSyncedAt;
  final TrackerMappingState state;
  final String errorMessage;

  /// Deterministic Firestore doc id - the unique constraint that makes
  /// duplicate imports of the same tracked manga impossible.
  String get documentId => '$tracker:$trackerMangaId';

  bool get hasBookmark => bookmarkKey.isNotEmpty;

  TrackerMangaMapping copyWith({
    String? bookmarkKey,
    String? sourceId,
    String? sourceKey,
    String? titleSnapshot,
    String? coverUrl,
    String? statusRaw,
    int? progress,
    int? progressVolumes,
    double? score100,
    int? mediaChapters,
    bool clearMediaChapters = false,
    String? notes,
    String? remoteEntryId,
    DateTime? startedAt,
    DateTime? completedAt,
    bool? isPrivate,
    String? scoreFormat,
    DateTime? remoteUpdatedAt,
    int? lastPushedProgress,
    DateTime? lastSyncedAt,
    TrackerMappingState? state,
    String? errorMessage,
  }) =>
      TrackerMangaMapping(
        tracker: tracker,
        trackerMangaId: trackerMangaId,
        bookmarkKey: bookmarkKey ?? this.bookmarkKey,
        sourceId: sourceId ?? this.sourceId,
        sourceKey: sourceKey ?? this.sourceKey,
        titleSnapshot: titleSnapshot ?? this.titleSnapshot,
        coverUrl: coverUrl ?? this.coverUrl,
        statusRaw: statusRaw ?? this.statusRaw,
        progress: progress ?? this.progress,
        progressVolumes: progressVolumes ?? this.progressVolumes,
        score100: score100 ?? this.score100,
        mediaChapters:
            clearMediaChapters ? null : mediaChapters ?? this.mediaChapters,
        notes: notes ?? this.notes,
        remoteEntryId: remoteEntryId ?? this.remoteEntryId,
        startedAt: startedAt ?? this.startedAt,
        completedAt: completedAt ?? this.completedAt,
        isPrivate: isPrivate ?? this.isPrivate,
        scoreFormat: scoreFormat ?? this.scoreFormat,
        remoteUpdatedAt: remoteUpdatedAt ?? this.remoteUpdatedAt,
        lastPushedProgress: lastPushedProgress ?? this.lastPushedProgress,
        lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
        state: state ?? this.state,
        errorMessage: errorMessage ?? this.errorMessage,
      );

  Map<String, dynamic> toMap() => {
        'tracker': tracker,
        'trackerMangaId': trackerMangaId,
        'bookmarkKey': bookmarkKey,
        'sourceId': sourceId,
        'sourceKey': sourceKey,
        'titleSnapshot': titleSnapshot,
        'coverUrl': coverUrl,
        'statusRaw': statusRaw,
        'progress': progress,
        'progressVolumes': progressVolumes,
        'score100': score100,
        if (mediaChapters != null) 'mediaChapters': mediaChapters,
        'notes': notes,
        if (remoteEntryId.isNotEmpty) 'remoteEntryId': remoteEntryId,
        'startedAt': startedAt,
        'completedAt': completedAt,
        if (isPrivate) 'isPrivate': isPrivate,
        if (scoreFormat != 'POINT_100') 'scoreFormat': scoreFormat,
        'remoteUpdatedAt': remoteUpdatedAt,
        'lastPushedProgress': lastPushedProgress,
        'lastSyncedAt': lastSyncedAt,
        'state': switch (state) {
          TrackerMappingState.ok => 'ok',
          TrackerMappingState.unmatched => 'unmatched',
          TrackerMappingState.orphaned => 'orphaned',
          TrackerMappingState.error => 'error',
        },
        'errorMessage': errorMessage,
      };

  factory TrackerMangaMapping.fromMap(Map<String, dynamic> map) =>
      TrackerMangaMapping(
        tracker: map['tracker']?.toString() ?? 'anilist',
        trackerMangaId: (map['trackerMangaId'] as num?)?.toInt() ?? 0,
        bookmarkKey: map['bookmarkKey']?.toString() ?? '',
        sourceId: map['sourceId']?.toString() ?? '',
        sourceKey: map['sourceKey']?.toString() ?? '',
        titleSnapshot: map['titleSnapshot']?.toString() ?? '',
        coverUrl: map['coverUrl']?.toString() ?? '',
        statusRaw: map['statusRaw']?.toString() ?? 'PLANNING',
        progress: (map['progress'] as num?)?.toInt() ?? 0,
        progressVolumes: (map['progressVolumes'] as num?)?.toInt() ?? 0,
        score100: (map['score100'] as num?)?.toDouble() ?? 0,
        mediaChapters: (map['mediaChapters'] as num?)?.toInt(),
        notes: map['notes']?.toString() ?? '',
        remoteEntryId: map['remoteEntryId']?.toString() ?? '',
        startedAt: _timestamp(map['startedAt']),
        completedAt: _timestamp(map['completedAt']),
        isPrivate: map['isPrivate'] == true,
        scoreFormat: (map['scoreFormat']?.toString().isNotEmpty ?? false)
            ? map['scoreFormat'].toString()
            : 'POINT_100',
        remoteUpdatedAt: _timestamp(map['remoteUpdatedAt']),
        lastPushedProgress: (map['lastPushedProgress'] as num?)?.toInt() ?? 0,
        lastSyncedAt: _timestamp(map['lastSyncedAt']),
        state: trackerMappingStateOf(map['state']?.toString()),
        errorMessage: map['errorMessage']?.toString() ?? '',
      );
}

/// Accepts Firestore Timestamps (via .toDate()), DateTimes, ISO strings, and
/// epoch-millis ints; anything else degrades to null. Mirrors the defensive
/// decoding in `Bookmark._timestampOf`.
DateTime? _timestamp(dynamic value) {
  if (value == null) return null;
  try {
    final parsed = (value as dynamic).toDate();
    if (parsed is DateTime) return parsed;
  } catch (_) {}
  if (value is DateTime) return value;
  if (value is num) {
    // Epoch millis are absolute instants; decode as UTC so equality against
    // DateTime.utc(...) expectations holds regardless of device timezone.
    return DateTime.fromMillisecondsSinceEpoch(value.toInt(), isUtc: true);
  }
  return DateTime.tryParse(value.toString());
}
