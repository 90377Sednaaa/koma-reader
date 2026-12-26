/// Two-way synchronization between Koma progress and AniList.
///
/// Push: reader events -> debounce -> monotonic guard -> throttled mutation.
/// Pull: one batched library fetch -> conflict-policy reconcile -> lazy,
/// bounded position resolution. The engine holds NO Flutter/UI framework
/// imports; every side effect arrives through injected seams so tests drive
/// it purely in memory.
library;

import 'dart:async';
import 'dart:convert';

import '../../models/bookmark.dart';
import '../../models/bookmark_progress_event.dart';
import '../../models/chapter.dart';
import '../../services/chapter_source.dart';
import '../../services/koma_database.dart';
import '../anilist/anilist_api.dart';
import '../anilist/anilist_models.dart';
import '../matching/match_engine.dart';
import '../tracker_models.dart';
import '../tracker_repository.dart';
import '../tracker_settings_store.dart';
import '../tracker_status.dart';
import '../tracker_token_store.dart';
import 'conflict_resolver.dart';
import 'progress_numbers.dart';

/// Outcome of one [SyncEngine.pullAndReconcile] cycle, mirrored onto the
/// account's [SyncSummary] and surfaced to callers.
class SyncReport {
  const SyncReport({
    required this.syncedCount,
    required this.updatedCount,
    required this.unmatchedCount,
    required this.orphanedCount,
    required this.positionAppliedCount,
    this.syncedTitles = const [],
    this.updatedTitles = const [],
    this.orphanedTitles = const [],
    required this.unmatched,
    required this.errors,
  });

  /// Remote entries processed in the library batch.
  final int syncedCount;

  /// Mappings whose cached data changed (or that applied a position).
  final int updatedCount;
  final int unmatchedCount;
  final int orphanedCount;
  final int positionAppliedCount;

  /// Titles behind the counts - display-only detail backing the tappable
  /// Integrations pills. Ordered, deduped; session-lived (the persisted
  /// [SyncSummary] stays count-only). Empty strings are dropped.
  final List<String> syncedTitles;
  final List<String> updatedTitles;
  final List<String> orphanedTitles;

  /// Entries with no mapping yet - feed these to the Import screen.
  final List<AniListMediaListEntry> unmatched;
  final List<String> errors;
}

/// A resolved remote reading position destined for an app bookmark. The
/// engine never imports BookmarkProvider - the provider adapts the
/// `applyPosition` callback around this value.
class TrackerPositionUpdate {
  const TrackerPositionUpdate({
    required this.bookmarkKey,
    required this.chapterId,
    required this.chapterLabel,
    required this.chapterIndex,
  });

  final String bookmarkKey;
  final String chapterId;
  final String chapterLabel;
  final int chapterIndex;
}

const Duration _debounceWindow = Duration(seconds: 10);

class _PendingPush {
  int number = 0;
}

/// One durable pending AniList mutation queued when offline or during a
/// transient failure. Stored in [KomaDatabase] under
/// [SyncEngine.outboxStorageKey] and drained automatically on reconnect.
class PendingTrackerPush {
  const PendingTrackerPush({
    this.trackerId = 'anilist',
    required this.uid,
    required this.bookmarkKey,
    required this.mediaId,
    this.progress,
    this.status,
    this.scoreRaw,
    required this.updatedAtMs,
  });

  final String trackerId;
  final String uid;
  final String bookmarkKey;
  final int mediaId;
  final int? progress;
  final TrackerStatus? status;
  final int? scoreRaw;
  final int updatedAtMs;

  String get outboxKey => '$trackerId:$bookmarkKey';

  PendingTrackerPush mergeWith(PendingTrackerPush incoming) {
    final mergedProgress = switch ((progress, incoming.progress)) {
      (final int a, final int b) => a >= b ? a : b,
      (final int a, null) => a,
      (null, final int b) => b,
      (null, null) => null,
    };
    return PendingTrackerPush(
      trackerId: trackerId,
      uid: incoming.uid.isNotEmpty ? incoming.uid : uid,
      bookmarkKey: bookmarkKey,
      mediaId: incoming.mediaId > 0 ? incoming.mediaId : mediaId,
      progress: mergedProgress,
      status: incoming.status ?? status,
      scoreRaw: incoming.scoreRaw ?? scoreRaw,
      updatedAtMs:
          incoming.updatedAtMs >= updatedAtMs ? incoming.updatedAtMs : updatedAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
        if (trackerId != 'anilist') 'trackerId': trackerId,
        'uid': uid,
        'bookmarkKey': bookmarkKey,
        'mediaId': mediaId,
        'progress': ?progress,
        if (status != null) 'status': status!.name,
        'scoreRaw': ?scoreRaw,
        'updatedAtMs': updatedAtMs,
      };

  static PendingTrackerPush? fromJson(Map<String, dynamic> map) {
    final bookmarkKey = map['bookmarkKey'] as String? ?? '';
    if (bookmarkKey.isEmpty) return null;
    final rawTrackerId = (map['trackerId'] as String? ?? '').trim();
    final statusName = map['status'] as String?;
    TrackerStatus? parsedStatus;
    if (statusName != null) {
      for (final s in TrackerStatus.values) {
        if (s.name == statusName) {
          parsedStatus = s;
          break;
        }
      }
    }
    return PendingTrackerPush(
      trackerId: rawTrackerId.isEmpty ? 'anilist' : rawTrackerId,
      uid: map['uid'] as String? ?? '',
      bookmarkKey: bookmarkKey,
      mediaId: (map['mediaId'] as num?)?.toInt() ?? 0,
      progress: (map['progress'] as num?)?.toInt(),
      status: parsedStatus,
      scoreRaw: (map['scoreRaw'] as num?)?.toInt(),
      updatedAtMs: (map['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class SyncEngine {
  SyncEngine({
    required this.api,
    required this.repository,
    required this.tokens,
    required this.settings,
    this.sourceResolver,
    KomaDatabase? outboxDb,
    DateTime Function()? now,
    void Function(Duration delay, void Function() callback)? schedule,
    Future<void> Function(Duration)? sleep,
    this.maxAttemptsPerPush = 3,
  })  : _outboxDb = outboxDb ?? KomaDatabase.instance,
        _now = now ?? DateTime.now,
        _schedule =
            schedule ?? ((delay, callback) => Timer(delay, callback)),
        _sleep = sleep ?? ((d) => Future<void>.delayed(d));

  static const String trackerId = 'anilist';
  static const String outboxStorageKey = 'tracker_pending_pushes_v1';

  final AniListApiClient api;
  final TrackerRepository repository;
  final TrackerTokenStore tokens;
  final TrackerSettingsStore settings;
  final ChapterSource? Function(String sourceId)? sourceResolver;
  final KomaDatabase _outboxDb;
  final DateTime Function() _now;
  final void Function(Duration, void Function()) _schedule;
  final Future<void> Function(Duration) _sleep;
  final int maxAttemptsPerPush;

  final Map<String, _PendingPush> _pending = {};
  final Map<String, PendingTrackerPush> _outbox = {};
  bool _outboxLoaded = false;
  bool _flushingOutbox = false;
  bool _disposed = false;

  /// Number of pending pushes currently held in the durable outbox.
  int get pendingOutboxCount => _outbox.length;

  /// Cancels pending debounced pushes. Timers themselves are injected (so
  /// tests can drive the clock); the flag makes any that already fired a
  /// no-op after the provider is torn down on an account switch.
  void dispose() {
    _disposed = true;
    _pending.clear();
  }

  Future<void> _ensureOutboxLoaded() async {
    if (_outboxLoaded) return;
    _outboxLoaded = true;
    try {
      final raw = await _outboxDb.readString(outboxStorageKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      for (final item in decoded) {
        if (item is! Map) continue;
        final parsed =
            PendingTrackerPush.fromJson(Map<String, dynamic>.from(item));
        if (parsed == null) continue;
        final key = parsed.outboxKey;
        final existing = _outbox[key];
        _outbox[key] = existing == null ? parsed : existing.mergeWith(parsed);
      }
    } catch (_) {
      // Corrupt or unavailable outbox degrades cleanly to empty.
    }
  }

  Future<void> _persistOutbox() async {
    try {
      if (_outbox.isEmpty) {
        await _outboxDb.remove(outboxStorageKey);
        return;
      }
      final encoded = jsonEncode([
        for (final entry in _outbox.values) entry.toJson(),
      ]);
      await _outboxDb.writeString(outboxStorageKey, encoded);
    } catch (_) {
      // Best-effort persistence so tests without SharedPreferences still run.
    }
  }

  Future<void> _enqueueOutbox(PendingTrackerPush entry) async {
    await _ensureOutboxLoaded();
    final key = entry.outboxKey;
    final existing = _outbox[key];
    _outbox[key] = existing == null ? entry : existing.mergeWith(entry);
    await _persistOutbox();
  }

  Future<void> _removeFromOutbox(String outboxKey, int pushedAtMs) async {
    await _ensureOutboxLoaded();
    final current = _outbox[outboxKey];
    if (current == null) return;
    // Keep the entry if a newer local mutation arrived while the push was in flight.
    if (current.updatedAtMs > pushedAtMs) return;
    _outbox.remove(outboxKey);
    await _persistOutbox();
  }

  /// Persists a transient failure for a non-AniList tracker (MAL, Kitsu,
  /// MangaUpdates) in the shared durable outbox.
  Future<void> enqueueExternalPush(PendingTrackerPush entry) =>
      _enqueueOutbox(entry);

  /// Snapshot of pending non-AniList tracker mutations ordered FIFO by time.
  Future<List<PendingTrackerPush>> pendingExternalPushes() async {
    await _ensureOutboxLoaded();
    final entries = [
      for (final item in _outbox.values)
        if (item.trackerId != trackerId) item,
    ]..sort((a, b) => a.updatedAtMs.compareTo(b.updatedAtMs));
    return entries;
  }

  /// Removes a drained or stale non-AniList outbox entry if no newer edit
  /// superseded [pushedAtMs].
  Future<void> removeExternalPush(String outboxKey, int pushedAtMs) =>
      _removeFromOutbox(outboxKey, pushedAtMs);

  /// Drops every queued offline push (e.g. on AniList sign-out or Replace
  /// library restore).
  Future<void> clearOutbox() async {
    _outboxLoaded = true;
    _outbox.clear();
    _pending.clear();
    try {
      await _outboxDb.remove(outboxStorageKey);
    } catch (_) {}
  }

  /// Drains any durable pending pushes in FIFO order (by `updatedAtMs`).
  /// Safe to call repeatedly on app startup or connectivity reconnect.
  ///
  /// When [failFastOnRateLimit] is true (interactive `Sync Now`), stops
  /// immediately on a rate-limit or transport failure and bounds the batch
  /// so `Sync Now` never hangs waiting out multi-minute 429 cooldowns.
  Future<void> flushOutbox({
    String? uid,
    bool failFastOnRateLimit = false,
    int? maxItems,
  }) async {
    if (_disposed || _flushingOutbox) return;
    _flushingOutbox = true;
    try {
      await _ensureOutboxLoaded();
      if (_outbox.isEmpty) return;

      final snapshot = _outbox.values
          .where((item) => item.trackerId == trackerId)
          .toList()
        ..sort((a, b) => a.updatedAtMs.compareTo(b.updatedAtMs));

      var attempted = 0;
      for (final item in snapshot) {
        if (_disposed) return;
        if (maxItems != null && attempted >= maxItems) break;
        final effectiveUid = (uid != null && uid.isNotEmpty) ? uid : item.uid;
        if (effectiveUid.isEmpty) continue;

        final mapping = await _mappingFor(effectiveUid, item.bookmarkKey);
        if (mapping == null) {
          // Mapping was removed locally; discard the stale outbox entry.
          await _removeFromOutbox(item.outboxKey, item.updatedAtMs);
          continue;
        }

        final effectiveProgress =
            item.progress != null && item.progress! > _maxKnownProgress(mapping)
                ? item.progress
                : null;
        if (effectiveProgress == null &&
            item.status == null &&
            item.scoreRaw == null) {
          await _removeFromOutbox(item.outboxKey, item.updatedAtMs);
          continue;
        }

        attempted++;
        final ok = await _pushToAniList(
          effectiveUid,
          mapping,
          progress: effectiveProgress,
          status: item.status,
          scoreRaw: item.scoreRaw,
          fromOutbox: true,
          outboxTimestampMs: item.updatedAtMs,
          failFastOnRateLimit: failFastOnRateLimit,
        );
        if (!ok) {
          // Stop draining on first persistent failure (offline / auth / 429).
          break;
        }
      }
    } finally {
      _flushingOutbox = false;
    }
  }

  // ---------------- PUSH ----------------

  /// Entry point subscribed to BookmarkProvider.progressEvents.
  /// Fire-and-forget safe: never throws; failures land in mapping/account
  /// state instead of surfacing to the caller.
  Future<void> handleProgressEvent(
      String uid, BookmarkProgressEvent event) async {
    if (!settings.autoSyncProgress) return;
    final mapping = await _mappingFor(uid, event.key);
    if (mapping == null || !mapping.hasBookmark) return; // unmapped: ignore

    if (event.chapterNumber == null || event.chapterNumber! <= 0) {
      await repository.saveMapping(
          uid,
          mapping.copyWith(
            state: TrackerMappingState.error,
            errorMessage:
                'Chapter label "${event.chapterLabel}" carries no readable '
                'chapter number; progress was not synced.',
          ));
      return;
    }

    final n = event.chapterNumber!.floor();
    if (n <= _maxKnownProgress(mapping)) return; // echo/no-op

    // Persist immediately into the durable outbox so progress survives if the
    // app is killed during the debounce window or while offline.
    var nextStatus = mapping.status;
    if (nextStatus == TrackerStatus.planToRead) {
      nextStatus = TrackerStatus.reading;
    }
    await _enqueueOutbox(PendingTrackerPush(
      uid: uid,
      bookmarkKey: event.key,
      mediaId: mapping.trackerMangaId,
      progress: n,
      status: nextStatus != mapping.status ? nextStatus : null,
      updatedAtMs: _now().millisecondsSinceEpoch,
    ));

    final pending = _pending.putIfAbsent(event.key, _PendingPush.new);
    if (pending.number > 0) {
      pending.number = n > pending.number ? n : pending.number;
    } else {
      pending.number = n;
      _schedule(_debounceWindow, () {
        if (_disposed) return;
        unawaited(_flush(uid, event.key));
      });
    }
  }

  Future<void> _flush(String uid, String key) async {
    final pending = _pending.remove(key);
    if (pending == null || pending.number <= 0) return;

    final mapping = await _mappingFor(uid, key);
    if (mapping == null) return;
    final n = pending.number;
    if (n <= _maxKnownProgress(mapping)) return;

    // Status handling: PLANNING bumps to CURRENT; crossing the known total
    // completes after the source confirms nothing newer exists.
    var status = mapping.status;
    if (status == TrackerStatus.planToRead) {
      status = TrackerStatus.reading;
    }
    var completed = false;
    if (mapping.mediaChapters != null &&
        mapping.mediaChapters! > 0 &&
        n >= mapping.mediaChapters!) {
      completed = await _sourceConfirmsEnd(mapping, n);
    }
    if (completed) status = TrackerStatus.completed;

    await _pushToAniList(
      uid,
      mapping,
      progress: n,
      // Only send status when this progress tick actually changed it, so a
      // queued outbox status change (e.g. onHold set offline) is not clobbered.
      status: status != mapping.status ? status : null,
    );
  }

  /// Shared push core for [_flush], [pushStatus], [pushScore], [flushOutbox],
  /// and the pull's divergence push-back: persists to the durable outbox before
  /// calling AniList, removes the outbox entry on `200 OK`, and keeps it queued
  /// on failure so reconnect drains it. Returns `true` on success.
  Future<bool> _pushToAniList(
    String uid,
    TrackerMangaMapping mapping, {
    int? progress,
    TrackerStatus? status,
    int? scoreRaw,
    DateTime? startedAt,
    bool fromOutbox = false,
    int? outboxTimestampMs,
    bool failFastOnRateLimit = false,
  }) async {
    final pushTimestampMs = outboxTimestampMs ?? _now().millisecondsSinceEpoch;
    if (!fromOutbox) {
      await _enqueueOutbox(PendingTrackerPush(
        uid: uid,
        bookmarkKey: mapping.bookmarkKey,
        mediaId: mapping.trackerMangaId,
        progress: progress,
        status: status,
        scoreRaw: scoreRaw,
        updatedAtMs: pushTimestampMs,
      ));
    }

    final token = await tokens.readAniListToken();
    if (token == null) {
      await _markReconnectNeeded(uid);
      return false;
    }

    final maxAttempts = failFastOnRateLimit ? 1 : maxAttemptsPerPush;
    Object? lastError;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        await api.saveEntry(
          accessToken: token,
          mediaId: mapping.trackerMangaId,
          progress: progress,
          status: status,
          scoreRaw: scoreRaw,
          startedAt: startedAt,
        );
        // Re-read the latest persisted mapping so concurrent pulls or user
        // status/score edits during a 429/retry sleep are not clobbered.
        final latest = await _mappingFor(uid, mapping.bookmarkKey) ?? mapping;
        var next = latest;
        if (progress != null) {
          next = next.copyWith(
            progress: progress > latest.progress ? progress : latest.progress,
            lastPushedProgress: progress > latest.lastPushedProgress
                ? progress
                : latest.lastPushedProgress,
          );
        }
        if (status != null) {
          next = next.copyWith(statusRaw: anilistStatusFor(status));
        }
        if (scoreRaw != null) {
          next = next.copyWith(score100: scoreRaw.clamp(0, 100).toDouble());
        }
        if (startedAt != null && latest.startedAt == null) {
          next = next.copyWith(startedAt: startedAt);
        }
        await repository.saveMapping(
            uid,
            next.copyWith(
              lastSyncedAt: _now(),
              state: TrackerMappingState.ok,
              errorMessage: '',
            ));
        await _removeFromOutbox(
          '$trackerId:${mapping.bookmarkKey}',
          pushTimestampMs,
        );
        return true;
      } on AniListRateLimitException catch (e) {
        lastError = e;
        if (failFastOnRateLimit || attempt >= maxAttempts) {
          // Entry remains safely queued in the durable outbox for retry later.
          return false;
        }
        await _sleep(e.retryAfter);
      } on AniListAuthException {
        await _markReconnectNeeded(uid);
        return false;
      } on AniListApiException catch (e) {
        lastError = e;
        if (failFastOnRateLimit) return false;
        if (attempt < maxAttempts) {
          await _sleep(Duration(seconds: 1 << attempt)); // 2s, 4s, ...
        }
      } catch (e) {
        // Network/SocketException while offline: leave entry in durable outbox.
        lastError = e;
        if (failFastOnRateLimit) return false;
        if (attempt < maxAttempts) {
          await _sleep(Duration(seconds: 1 << attempt));
        }
      }
    }
    final latestOnFail = await _mappingFor(uid, mapping.bookmarkKey) ?? mapping;
    await repository.saveMapping(
        uid,
        latestOnFail.copyWith(
          state: TrackerMappingState.error,
          errorMessage:
              'AniList update failed after $maxAttemptsPerPush attempts: '
              '$lastError',
        ));
    return false;
  }

  /// Combined mutation pushing status, chapter progress, score, and/or start
  /// date in a single AniList request with the engine's retry/outbox policy.
  Future<bool> pushEntry({
    required String uid,
    required TrackerMangaMapping mapping,
    TrackerStatus? status,
    int? progress,
    int? score100,
    DateTime? startedAt,
  }) =>
      _pushToAniList(
        uid,
        mapping,
        status: status,
        progress: progress,
        scoreRaw: score100?.clamp(0, 100),
        startedAt: startedAt,
      );

  /// Status-only mutation for a mapped title. Status is unordered, so the
  /// monotonic progress guard does not apply here, while sharing the same
  /// rate-limit and transient retry policy as progress pushes.
  Future<void> pushStatus({
    required String uid,
    required TrackerMangaMapping mapping,
    required TrackerStatus status,
  }) =>
      _pushToAniList(uid, mapping, status: status);

  /// Score-only mutation (`0..100` normalized `scoreRaw`, `0` clears the score
  /// on AniList) sharing the engine's retry/backoff policy.
  Future<bool> pushScore({
    required String uid,
    required TrackerMangaMapping mapping,
    required int score100,
  }) =>
      _pushToAniList(uid, mapping, scoreRaw: score100.clamp(0, 100));

  int _maxKnownProgress(TrackerMangaMapping m) =>
      m.progress > m.lastPushedProgress ? m.progress : m.lastPushedProgress;

  Future<TrackerMangaMapping?> _mappingFor(String uid, String key) async {
    try {
      final all = await repository.fetchMappings(uid, trackerId);
      for (final m in all) {
        if (m.bookmarkKey == key) return m;
      }
    } catch (_) {/* offline: drop this tick */}
    return null;
  }

  Future<bool> _sourceConfirmsEnd(TrackerMangaMapping mapping, int n) async {
    final source = sourceResolver?.call(mapping.sourceId);
    if (source == null) return false;
    try {
      final chapters = await source.chapters(SourceEntry(
        sourceId: mapping.sourceId,
        key: mapping.sourceKey,
        title: mapping.titleSnapshot,
        coverUrl: mapping.coverUrl,
      ));
      return !chapters.any((c) => c.number > n + 0.001);
    } catch (_) {
      return false; // unverifiable -> stay CURRENT rather than guess
    }
  }

  Future<void> _markReconnectNeeded(String uid) async {
    try {
      final account = await repository.loadAccount(uid, trackerId);
      if (account != null) {
        await repository.saveAccount(
            uid,
            account.copyWith(
                connectionState: TrackerConnectionState.reconnectNeeded));
      }
    } catch (_) {}
  }

  // ---------------- PULL ----------------

  /// Chapter-list fetches allowed per pull for position resolution.
  static const int maxPositionFetchesPerPull = 20;

  /// Batched pull/reconcile: refresh every mapping's cache from one library
  /// fetch, adopt remote advances under the max-progress policy, queue
  /// bounded chapter-list lookups for new remote positions, and surface
  /// unmatched entries (optionally auto-importing them).
  ///
  /// Throws [AniListAuthException] - after flipping the stored account to
  /// reconnectNeeded - when the token is missing or dead; every other API
  /// failure propagates untouched so the provider can report it.
  /// Maximum synchronous auto-imports attempted inside one pull cycle so
  /// `Sync Now` cannot stall for minutes searching every extension.
  static const int maxAutoImportsPerPull = 5;

  Future<SyncReport> pullAndReconcile({
    required String uid,
    required List<Bookmark> savedBookmarks,
    required List<ChapterSource> orderedSources,
    required Future<void> Function(TrackerPositionUpdate update) applyPosition,
    required Future<void> Function(String bookmarkKey, TrackerStatus status)
        applyStatus,
    Future<void> Function(String bookmarkKey, int score100)? applyScore,
    required Future<void> Function(
            AniListMediaListEntry entry, SourceEntry chosen)
        autoImportEntry,
    bool refreshProfile = false,
  }) async {
    final token = await tokens.readAniListToken();
    if (token == null) {
      await _markReconnectNeeded(uid);
      throw AniListAuthException('No stored tracker token');
    }

    late final TrackerAccount account;
    late final List<AniListMediaListEntry> entries;
    try {
      final stored = await repository.loadAccount(uid, trackerId);
      if (stored != null && stored.trackerUserId > 0 && !refreshProfile) {
        account = stored.copyWith(
          connectionState: TrackerConnectionState.connected,
        );
      } else if (stored != null && stored.trackerUserId > 0 && refreshProfile) {
        var refreshed = stored.copyWith(
          connectionState: TrackerConnectionState.connected,
        );
        try {
          final viewer = await api.fetchViewer(token);
          refreshed = refreshed.copyWith(
            username: viewer.name.isNotEmpty ? viewer.name : refreshed.username,
            avatarUrl: viewer.avatarUrl.isNotEmpty
                ? viewer.avatarUrl
                : refreshed.avatarUrl,
            trackerUserId:
                viewer.id > 0 ? viewer.id : refreshed.trackerUserId,
          );
        } on AniListAuthException {
          rethrow;
        } catch (_) {
          // Best-effort profile refresh; proceed with library pull.
        }
        account = refreshed;
      } else {
        final viewer = await api.fetchViewer(token);
        var refreshed = (stored ??
                TrackerAccount(
                    trackerId: trackerId,
                    username: viewer.name,
                    trackerUserId: viewer.id,
                    avatarUrl: viewer.avatarUrl))
            .copyWith(
          username: viewer.name,
          avatarUrl: viewer.avatarUrl,
          connectionState: TrackerConnectionState.connected,
        );
        if (refreshed.trackerUserId == 0) {
          refreshed = refreshed.copyWith(trackerUserId: viewer.id);
        }
        account = refreshed;
      }
      entries =
          await api.fetchLibrary(accessToken: token, userId: account.trackerUserId);
    } on AniListAuthException {
      await _markReconnectNeeded(uid);
      rethrow;
    }

    final byMediaId = {for (final e in entries) e.media.id: e};
    final bookmarkByKey = {for (final b in savedBookmarks) b.key: b};

    // Pill detail: every title AniList sent this cycle, insertion-ordered.
    final syncedTitles = <String>{
      for (final e in entries)
        if (e.media.titleUserPreferred.isNotEmpty) e.media.titleUserPreferred,
    };

    final mappings = await repository.fetchMappings(uid, trackerId);
    final knownIds = {for (final m in mappings) m.trackerMangaId};

    final errors = <String>[];
    final pendingPositions = <_PositionRequest>[];
    // Divergences to push back: (cache snapshot, progress, status, scoreRaw).
    // Local advances the reconcile decided to adopt but AniList never received.
    final pendingPushes =
        <(TrackerMangaMapping, int?, TrackerStatus?, int?)>[];
    final updatedTitles = <String>{};
    final orphanedTitles = <String>{};
    var updated = 0;
    var orphans = 0;
    var positionsApplied = 0;
    final mappingsToSave = <TrackerMangaMapping>[];

    for (final mapping in mappings) {
      final entry = byMediaId[mapping.trackerMangaId];
      if (entry == null) {
        orphans++;
        if (mapping.titleSnapshot.isNotEmpty) {
          orphanedTitles.add(mapping.titleSnapshot);
        }
        mappingsToSave.add(mapping.copyWith(state: TrackerMappingState.orphaned));
        continue;
      }

      final bookmark = bookmarkByKey[mapping.bookmarkKey];
      final localProgress = bookmark == null
          ? 0
          : (parseChapterNumber(bookmark.lastChapterLabel)?.floor() ?? 0);

      final rec = reconcileTrackerEntry(
        remote: TrackerFieldValues(
          progress: entry.progress,
          progressVolumes: entry.progressVolumes,
          statusRaw: entry.statusRaw,
          score100: entry.score100,
        ),
        cachedRemoteProgress: mapping.progress,
        cachedRemoteStatusRaw: mapping.statusRaw,
        localProgress: localProgress,
        lastPushedProgress: mapping.lastPushedProgress,
        syncStatus: settings.syncStatus,
      );

      // Score adoption honors the syncRatings toggle: ratings off preserve
      // the mapping's cached score instead of mirroring AniList's.
      final adoptedScore =
          settings.syncRatings ? rec.applyRemote.score100 : mapping.score100;

      final resolvedEntryId =
          entry.id > 0 ? '${entry.id}' : mapping.remoteEntryId;
      final changed = adoptedScore != mapping.score100 ||
          rec.applyRemote.progress != mapping.progress ||
          rec.applyRemote.statusRaw != mapping.statusRaw ||
          entry.notes != mapping.notes ||
          entry.media.titleUserPreferred != mapping.titleSnapshot ||
          entry.media.totalChapters != mapping.mediaChapters ||
          resolvedEntryId != mapping.remoteEntryId;

      // Mirror the remote entry wholesale; totalChapters clears when AniList
      // reports none so the cache never shows stale totals.
      var next = mapping.copyWith(
        titleSnapshot: entry.media.titleUserPreferred,
        coverUrl: entry.media.coverUrl,
        progress: rec.applyRemote.progress,
        progressVolumes: rec.applyRemote.progressVolumes,
        statusRaw: rec.applyRemote.statusRaw,
        score100: adoptedScore,
        notes: entry.notes,
        remoteEntryId: resolvedEntryId,
        startedAt: entry.startedAt,
        completedAt: entry.completedAt,
        remoteUpdatedAt: entry.remoteUpdatedAt,
        clearMediaChapters: entry.media.totalChapters == null,
        mediaChapters: entry.media.totalChapters,
        lastSyncedAt: _now(),
        state: TrackerMappingState.ok,
        errorMessage: '',
      );

      // Divergence push-back. A lost debounced push (app died inside the
      // debounce window, transient API error) otherwise gets adopted into
      // the cache here and then suppressed forever by the monotonic
      // progress guard - so the reconcile's push decisions are actually
      // sent after the loop, through the same throttled client. A local
      // status the user set but AniList never received wins this cycle:
      // cache it (instead of re-adopting the stale remote) and push it.
      TrackerStatus? localStatus;
      if (settings.syncStatus &&
          bookmark != null &&
          bookmark.status.isNotEmpty) {
        final local = trackerStatusFromLocalName(bookmark.status);
        if (local != null &&
            anilistStatusFor(local) != mapping.statusRaw &&
            anilistStatusFor(local) != entry.statusRaw) {
          localStatus = local;
          next = next.copyWith(statusRaw: anilistStatusFor(local));
        }
      }
      int? localScore;
      if (settings.syncRatings &&
          bookmark != null &&
          bookmark.score100 > 0 &&
          bookmark.score100 != mapping.score100.round() &&
          bookmark.score100 != entry.score100.round()) {
        localScore = bookmark.score100;
        next = next.copyWith(score100: localScore.toDouble());
      }
      final pushProgress = settings.autoSyncProgress ? rec.pushProgress : null;
      if (pushProgress != null || localStatus != null || localScore != null) {
        pendingPushes.add((next, pushProgress, localStatus, localScore));
      }

      if (bookmark != null &&
          entry.progress > localProgress &&
          entry.progress > 0) {
        // Queue the refreshed cache write for one batched commit after the
        // reconcile loop instead of rewriting the full JSON blob per title.
        mappingsToSave.add(next);
        if (changed || mapping.state != TrackerMappingState.ok) {
          updated++;
          updatedTitles.add(entry.media.titleUserPreferred);
        }
        pendingPositions.add(_PositionRequest(
          mapping: next,
          target: entry.progress,
          requestedAt:
              mapping.lastSyncedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
        ));
      } else if (changed || mapping.state != TrackerMappingState.ok) {
        mappingsToSave.add(next);
        updated++;
        updatedTitles.add(entry.media.titleUserPreferred);
      }

      // Status adoption flows to the app bookmark no matter which
      // persistence branch ran above; the syncStatus gate mirrors the
      // reconcile decision so ratings-style toggles stay authoritative.
      if (settings.syncStatus &&
          bookmark != null &&
          bookmark.status != trackerStatusFor(next.statusRaw).name) {
        await applyStatus(bookmark.key, trackerStatusFor(next.statusRaw));
      }
      if (settings.syncRatings &&
          applyScore != null &&
          bookmark != null &&
          bookmark.score100 != next.score100.round()) {
        await applyScore(bookmark.key, next.score100.round());
      }
    }

    if (mappingsToSave.isNotEmpty) {
      final repo = repository;
      if (repo is LocalTrackerRepository) {
        await repo.saveMappingsBatch(uid, mappingsToSave);
      } else {
        for (final m in mappingsToSave) {
          await repo.saveMapping(uid, m);
        }
      }
    }

    // Push divergences back without letting rate-limit retries stall Sync Now:
    // if a push fails (e.g. HTTP 429 or offline), enqueue remaining items in
    // the durable outbox and finish the pull immediately.
    var pushHalted = false;
    for (final (mapping, progress, status, scoreRaw) in pendingPushes) {
      if (pushHalted) {
        await _enqueueOutbox(PendingTrackerPush(
          uid: uid,
          bookmarkKey: mapping.bookmarkKey,
          mediaId: mapping.trackerMangaId,
          progress: progress,
          status: status,
          scoreRaw: scoreRaw,
          updatedAtMs: _now().millisecondsSinceEpoch,
        ));
        continue;
      }
      final ok = await _pushToAniList(
        uid,
        mapping,
        progress: progress,
        status: status,
        scoreRaw: scoreRaw,
        failFastOnRateLimit: true,
      );
      if (!ok) {
        pushHalted = true;
      }
    }

    // Resolve queued positions oldest-synced-first in bounded concurrent
    // batches with a per-title timeout so one slow or Cloudflare-blocked
    // extension never stalls the whole sync cycle.
    pendingPositions.sort((a, b) => a.requestedAt.compareTo(b.requestedAt));
    final batchQueue =
        pendingPositions.take(maxPositionFetchesPerPull).toList(growable: false);
    const positionConcurrency = 4;
    const positionTimeout = Duration(seconds: 6);
    for (var i = 0; i < batchQueue.length; i += positionConcurrency) {
      final slice = batchQueue.sublist(
        i,
        (i + positionConcurrency).clamp(0, batchQueue.length),
      );
      final resolved = await Future.wait(
        slice.map((request) async {
          final mapping = request.mapping;
          final src = sourceResolver?.call(mapping.sourceId);
          if (src == null) return (request, null as List<Chapter>?, null as Object?);
          try {
            final chapters = await src
                .chapters(SourceEntry(
                  sourceId: mapping.sourceId,
                  key: mapping.sourceKey,
                  title: mapping.titleSnapshot,
                  coverUrl: mapping.coverUrl,
                ))
                .timeout(positionTimeout);
            return (request, chapters, null as Object?);
          } catch (e) {
            return (request, null as List<Chapter>?, e);
          }
        }),
      );
      for (final (request, chapters, err) in resolved) {
        final mapping = request.mapping;
        if (err != null) {
          errors.add('${mapping.titleSnapshot}: position resolve failed ($err)');
          continue;
        }
        if (chapters == null) continue;
        final index =
            resolveChapterIndexByNumber(chapters, request.target.toDouble());
        if (index == null) continue;
        await applyPosition(TrackerPositionUpdate(
          bookmarkKey: mapping.bookmarkKey,
          chapterId: chapters[index].id,
          chapterLabel: chapters[index].label,
          chapterIndex: index,
        ));
        positionsApplied++;
        updated++;
        if (mapping.titleSnapshot.isNotEmpty) {
          updatedTitles.add(mapping.titleSnapshot);
        }
      }
    }

    // Unmatched remote entries -> report (+ optional auto-import).
    final unmatched = [
      for (final e in entries)
        if (!knownIds.contains(e.media.id)) e,
    ];
    if (settings.autoImportNew) {
      final preferred = settings.preferredSourceId.isNotEmpty
          ? settings.preferredSourceId
          : (orderedSources.isNotEmpty ? orderedSources.first.id : '');
      for (final entry in unmatched.take(maxAutoImportsPerPull)) {
        try {
          final matches = await matchAcrossSources(
            media: entry.media,
            orderedSources: orderedSources,
          ).timeout(const Duration(seconds: 6));
          final chosen = bestImportCandidate(matches, preferred);
          if (chosen != null) await autoImportEntry(entry, chosen);
        } catch (e) {
          errors.add('${entry.media.titleUserPreferred}: import failed ($e)');
        }
      }
    }

    final report = SyncReport(
      syncedCount: entries.length,
      updatedCount: updated,
      unmatchedCount: unmatched.length,
      orphanedCount: orphans,
      positionAppliedCount: positionsApplied,
      syncedTitles: syncedTitles.toList(growable: false),
      updatedTitles: updatedTitles.toList(growable: false),
      orphanedTitles: orphanedTitles.toList(growable: false),
      unmatched: unmatched,
      errors: errors,
    );

    await repository.saveAccount(
      uid,
      account.copyWith(
        lastSyncAt: _now(),
        lastSyncSummary: SyncSummary(
          syncedCount: report.syncedCount,
          updatedCount: report.updatedCount,
          unmatchedCount: report.unmatchedCount,
          orphanedCount: report.orphanedCount,
          errors: report.errors,
        ),
      ),
    );
    return report;
  }
}

/// One queued "remote is ahead" item awaiting a bounded chapter fetch.
class _PositionRequest {
  _PositionRequest({
    required this.mapping,
    required this.target,
    required this.requestedAt,
  });

  final TrackerMangaMapping mapping;
  final int target;
  final DateTime requestedAt;
}

/// Exact chapter-number hit wins, else the greatest number <= target (never
/// spoil ahead). Null when nothing fits.
int? resolveChapterIndexByNumber(List<Chapter> chapters, double target) {
  const eps = 0.001;
  for (var i = 0; i < chapters.length; i++) {
    if ((chapters[i].number - target).abs() <= eps) return i;
  }
  int? best;
  var bestNumber = double.negativeInfinity;
  for (var i = 0; i < chapters.length; i++) {
    final n = chapters[i].number;
    if (n > eps && n <= target + eps && n > bestNumber) {
      bestNumber = n;
      best = i;
    }
  }
  return best;
}
