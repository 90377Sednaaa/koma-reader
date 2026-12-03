/// Two-way synchronization between Koma progress and AniList.
///
/// Push: reader events -> debounce -> monotonic guard -> throttled mutation.
/// Pull: one batched library fetch -> conflict-policy reconcile -> lazy,
/// bounded position resolution. The engine holds NO Flutter/UI framework
/// imports; every side effect arrives through injected seams so tests drive
/// it purely in memory.
library;

import 'dart:async';

import '../../models/bookmark.dart';
import '../../models/bookmark_progress_event.dart';
import '../../models/chapter.dart';
import '../../services/chapter_source.dart';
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

class SyncEngine {
  SyncEngine({
    required this.api,
    required this.repository,
    required this.tokens,
    required this.settings,
    this.sourceResolver,
    DateTime Function()? now,
    void Function(Duration delay, void Function() callback)? schedule,
    Future<void> Function(Duration)? sleep,
    this.maxAttemptsPerPush = 3,
  })  : _now = now ?? DateTime.now,
        _schedule =
            schedule ?? ((delay, callback) => Timer(delay, callback)),
        _sleep = sleep ?? ((d) => Future<void>.delayed(d));

  static const String trackerId = 'anilist';

  final AniListApiClient api;
  final TrackerRepository repository;
  final TrackerTokenStore tokens;
  final TrackerSettingsStore settings;
  final ChapterSource? Function(String sourceId)? sourceResolver;
  final DateTime Function() _now;
  final void Function(Duration, void Function()) _schedule;
  final Future<void> Function(Duration) _sleep;
  final int maxAttemptsPerPush;

  final Map<String, _PendingPush> _pending = {};
  bool _disposed = false;

  /// Cancels pending debounced pushes. Timers themselves are injected (so
  /// tests can drive the clock); the flag makes any that already fired a
  /// no-op after the provider is torn down on an account switch.
  void dispose() {
    _disposed = true;
    _pending.clear();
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

    await _pushToAniList(uid, mapping, progress: n, status: status);
  }

  /// Shared push core for [_flush], [pushStatus], [pushScore], and the pull's
  /// divergence push-back: mirrors [progress]/[status]/[scoreRaw] to AniList
  /// with the engine's retry/backoff policy and refreshes the mapping cache on
  /// success. Never throws to the caller - failures land in mapping state.
  Future<void> _pushToAniList(
    String uid,
    TrackerMangaMapping mapping, {
    int? progress,
    TrackerStatus? status,
    int? scoreRaw,
  }) async {
    final token = await tokens.readAniListToken();
    if (token == null) {
      await _markReconnectNeeded(uid);
      return;
    }

    Object? lastError;
    for (var attempt = 1; attempt <= maxAttemptsPerPush; attempt++) {
      try {
        await api.saveEntry(
          accessToken: token,
          mediaId: mapping.trackerMangaId,
          progress: progress,
          status: status,
          scoreRaw: scoreRaw,
        );
        var next = mapping;
        if (progress != null && progress > mapping.lastPushedProgress) {
          next = next.copyWith(lastPushedProgress: progress);
        }
        if (status != null) {
          next = next.copyWith(statusRaw: anilistStatusFor(status));
        }
        if (scoreRaw != null) {
          next = next.copyWith(score100: scoreRaw.clamp(0, 100).toDouble());
        }
        await repository.saveMapping(
            uid,
            next.copyWith(
              lastSyncedAt: _now(),
              state: TrackerMappingState.ok,
              errorMessage: '',
            ));
        return;
      } on AniListRateLimitException catch (e) {
        lastError = e;
        await _sleep(e.retryAfter);
      } on AniListAuthException {
        await _markReconnectNeeded(uid);
        return;
      } on AniListApiException catch (e) {
        lastError = e;
        if (attempt < maxAttemptsPerPush) {
          await _sleep(Duration(seconds: 1 << attempt)); // 2s, 4s, ...
        }
      }
    }
    await repository.saveMapping(
        uid,
        mapping.copyWith(
          state: TrackerMappingState.error,
          errorMessage:
              'AniList update failed after $maxAttemptsPerPush attempts: '
              '$lastError',
        ));
  }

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
  Future<void> pushScore({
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
      if (stored != null && stored.trackerUserId > 0) {
        account = stored.copyWith(
          connectionState: TrackerConnectionState.connected,
        );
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

    for (final mapping in mappings) {
      final entry = byMediaId[mapping.trackerMangaId];
      if (entry == null) {
        orphans++;
        if (mapping.titleSnapshot.isNotEmpty) {
          orphanedTitles.add(mapping.titleSnapshot);
        }
        await repository.saveMapping(
            uid, mapping.copyWith(state: TrackerMappingState.orphaned));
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

      final changed = adoptedScore != mapping.score100 ||
          rec.applyRemote.progress != mapping.progress ||
          rec.applyRemote.statusRaw != mapping.statusRaw ||
          entry.notes != mapping.notes ||
          entry.media.titleUserPreferred != mapping.titleSnapshot ||
          entry.media.totalChapters != mapping.mediaChapters;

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
        // Persist the refreshed cache NOW; position fetches are bounded and
        // may lag a cycle, but the cache must never wait on them.
        await repository.saveMapping(uid, next);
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
        await repository.saveMapping(uid, next);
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

    // Push the divergences back now that every entry was reconciled. The
    // client serializes + throttles, so this cannot race the library fetch.
    for (final (mapping, progress, status, scoreRaw) in pendingPushes) {
      await _pushToAniList(
        uid,
        mapping,
        progress: progress,
        status: status,
        scoreRaw: scoreRaw,
      );
    }

    // Resolve queued positions oldest-synced-first, capped per cycle.
    pendingPositions.sort((a, b) => a.requestedAt.compareTo(b.requestedAt));
    for (final request in pendingPositions.take(maxPositionFetchesPerPull)) {
      final mapping = request.mapping;
      final src = sourceResolver?.call(mapping.sourceId);
      if (src == null) continue;
      try {
        final chapters = await src.chapters(SourceEntry(
          sourceId: mapping.sourceId,
          key: mapping.sourceKey,
          title: mapping.titleSnapshot,
          coverUrl: mapping.coverUrl,
        ));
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
      } catch (e) {
        errors.add('${mapping.titleSnapshot}: position resolve failed ($e)');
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
      for (final entry in unmatched) {
        try {
          final matches = await matchAcrossSources(
              media: entry.media, orderedSources: orderedSources);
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
