// ignore_for_file: unnecessary_non_null_assertion
/// UI-facing facade over the tracker module: connection lifecycle, sync
/// triggers, import operations, and lookup maps for badges.
///
/// Owns NO business rules - decisions live in [SyncEngine] and the pure
/// helpers; this class adapts them to providers/routes and exposes
/// ChangeNotifier state for screens.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/bookmark.dart';
import '../models/bookmark_progress_event.dart';
import '../services/backup/backup_sources.dart'
    show canonicalKeyForSource, legacyKeyForSource;
import '../services/chapter_source.dart';
import '../services/connectivity_monitor.dart';
import '../services/koma_image_caches.dart';
import '../tracker/anilist/anilist_api.dart';
import '../tracker/anilist/anilist_models.dart';
import '../tracker/anilist/anilist_oauth.dart'
    show anilistClientSecret;
import '../tracker/matching/import_runner.dart';
import '../tracker/matching/match_engine.dart';
import '../tracker/matching/title_matcher.dart';
import '../tracker/sync/progress_numbers.dart';
import '../tracker/sync/sync_engine.dart';
import '../tracker/tracker_models.dart';
import '../tracker/tracker_repository.dart';
import '../tracker/tracker_settings_store.dart';
import '../tracker/tracker_status.dart';
import '../tracker/tracker_token_store.dart';
import 'bookmark_provider.dart';
import 'catalog_provider.dart';

class TrackerProvider extends ChangeNotifier {
  TrackerProvider({
    this.uid = 'local',
    this._catalog,
    this._bookmarks,
    AniListApiClient? api,
    TrackerRepository? repository,
    TrackerTokenStore? tokenStore,
    TrackerSettingsStore? settings,
    SyncEngine? engine,
    ConnectivityMonitor? connectivityMonitor,
  })  : _api = api ?? AniListApiClient.shared,
        _repository = repository ?? LocalTrackerRepository(),
        _tokens = tokenStore ?? TrackerTokenStore(),
        _settings = settings ?? TrackerSettingsStore(),
        _engineOverride = engine,
        _connectivityOverride = connectivityMonitor {
    // Reader progress must flow into the engine as soon as both ends exist;
    // [_onProgressEvent] gates on connection + settings, so a disconnected
    // provider stays inert. startListening/attach re-run this safely.
    if (_bookmarks != null) _wireEventSubscription();
  }

  static const String trackerId = SyncEngine.trackerId;

  final String uid;
  CatalogProvider? _catalog;
  BookmarkProvider? _bookmarks;
  final AniListApiClient _api;
  final TrackerRepository _repository;
  final TrackerTokenStore _tokens;
  final TrackerSettingsStore _settings;
  final SyncEngine? _engineOverride;
  SyncEngine? _engine;
  final ConnectivityMonitor? _connectivityOverride;
  ConnectivityMonitor? _ownedConnectivity;

  StreamSubscription? _accountSub;
  StreamSubscription? _mappingsSub;
  StreamSubscription<BookmarkProgressEvent>? _eventSub;
  StreamSubscription<String>? _savedSub;
  StreamSubscription<bool>? _onlineSub;
  bool _listening = false;

  TrackerAccount? _account;
  final Map<String, TrackerMangaMapping> _mappingsByKey = {};
  final Set<String> _unmappedKeys = <String>{};
  final Map<int, Map<String, SourceMatch?>> _availability = {};
  final Set<String> _positionAttempts = {};

  bool _syncing = false;
  SyncReport? _lastReport;

  ImportRunner? _activeBulkImport;
  Future<ImportSummaryResult>? _inFlightBulkImport;
  final ValueNotifier<ImportProgress?> bulkImportProgress =
      ValueNotifier<ImportProgress?>(null);
  ImportSummaryResult? _lastBulkImportSummary;

  bool get isBulkImportRunning => _activeBulkImport != null;
  ImportSummaryResult? get lastBulkImportSummary => _lastBulkImportSummary;
  void clearLastBulkImportSummary() {
    _lastBulkImportSummary = null;
  }

  /// The cycle currently in flight, so overlapping triggers (the
  /// connect-time pull and an explicit "sync now") join ONE run instead of
  /// racing or double-pulling. Null whenever no cycle is running.
  Future<void>? _inFlightSync;

  /// One-shot hydration (settings load + stored account + mappings).
  /// Startup decisions await it so a cold start can never read a null
  /// account and silently drop the session's auto-sync.
  Future<void>? _hydration;

  SyncEngine get _sync => _engine ??= _buildEngine();

  TrackerAccount? get account => _account;
  bool get isConnected =>
      _account?.connectionState == TrackerConnectionState.connected;
  bool get needsReconnect =>
      _account?.connectionState == TrackerConnectionState.reconnectNeeded;
  bool get syncing => _syncing;
  SyncReport? get lastReport => _lastReport;
  String? lastError;

  /// Surfaces a session-level error for screens (inline notice usage).
  /// The screen-layer surrogate for the protected `notifyListeners`.
  void reportError(String message) {
    lastError = message;
    notifyListeners();
  }

  /// The live settings store backing the engine AND the event gate.
  /// Settings UI must mutate THIS instance - building a separate store
  /// would orphan every preference change for the session.
  TrackerSettingsStore get settings => _settings;
  BookmarkProvider? get bookmarks => _bookmarks;

  SyncEngine _buildEngine() => _engineOverride ??
      SyncEngine(
        api: _api,
        repository: _repository,
        tokens: _tokens,
        settings: _settings,
        sourceResolver: (id) => _catalog?.sourceFor(id),
      );

  bool get isListening => _listening;

  // ---- lifecycle ----

  void attach(
      {required CatalogProvider catalog, required BookmarkProvider bookmarks}) {
    final bookmarksChanged = !identical(_bookmarks, bookmarks);
    _catalog = catalog;
    _bookmarks = bookmarks;
    if ((_listening || _eventSub != null) &&
        (bookmarksChanged || _eventSub == null)) {
      _wireEventSubscription();
    }
  }

  void startListening() {
    if (_listening || uid.isEmpty) return;
    _listening = true;
    _hydration = _hydrate();
    _accountSub =
        _repository.watchAccount(uid, trackerId).listen((account) {
      _account = account;
      KomaImageCaches.prewarmAvatar(account?.avatarUrl);
      notifyListeners();
    });
    _mappingsSub =
        _repository.watchMappings(uid, trackerId).listen(_absorbMappings);
    _wireEventSubscription();
    _wireConnectivitySubscription();
  }

  void _wireConnectivitySubscription() {
    unawaited(_onlineSub?.cancel());
    final monitor = _connectivityOverride ??
        (_ownedConnectivity ??= ConnectivityMonitor());
    monitor.start();
    _onlineSub = monitor.onOnline.listen((online) {
      if (!online || _disposed || !isConnected) return;
      unawaited(_sync.flushOutbox(uid: uid).catchError((_) {}));
    });
  }

  void _wireEventSubscription() {
    final bookmarks = _bookmarks;
    if (bookmarks == null) return; // attach() re-runs this once available.
    unawaited(_eventSub?.cancel());
    unawaited(_savedSub?.cancel());
    _eventSub = bookmarks.progressEvents.listen((event) {
      unawaited(_onProgressEvent(event).catchError((_) {}));
    });
    _savedSub = bookmarks.savedEvents.listen((key) {
      unawaited(_onBookmarkSaved(key).catchError((_) {}));
    });
  }

  /// AniList tracking is library-gated: a chapter read on a title the
  /// reader never saved keeps its device-local resume point, but must not
  /// create an AniList entry, a mapping, or a progress push.
  Future<void> _onProgressEvent(BookmarkProgressEvent event) async {
    if (!isConnected || !_settings.autoSyncProgress) return;
    if (_bookmarks?.isBookmarkedKey(event.key) != true) return;

    final hasMapping = _mappingsByKey.containsKey(event.key) ||
        (!_unmappedKeys.contains(event.key) && await _hasMapping(event.key));
    if (hasMapping) {
      await _sync.handleProgressEvent(uid, event).catchError((_) {});
      return;
    }
    final row = _bookmarks?.progressFor(event.key);
    if (row == null || row.title.isEmpty) return;
    final mediaId = await _resolveAniListMediaId(
      row.title,
      null,
      sourceId: row.sourceId,
      sourceKey: row.sourceKey,
    );
    if (mediaId == null) return;
    final created = await _trackBookmark(event.key, mediaId);
    if (created == null) return;
    _unmappedKeys.remove(event.key);
    await _sync.handleProgressEvent(uid, event).catchError((_) {});
  }

  /// Saving a title to the library is the moment it becomes trackable.
  /// Resolve its AniList id and create the mapping right away so a later
  /// read syncs against it (and a manual status push finds it).
  Future<void> _onBookmarkSaved(String key) async {
    if (!isConnected || !_settings.autoSyncProgress) return;
    if (_mappingsByKey.containsKey(key)) return;
    final row = _bookmarks?.progressFor(key);
    if (row == null || row.title.isEmpty) return;
    final mediaId = await _resolveAniListMediaId(
      row.title,
      null,
      sourceId: row.sourceId,
      sourceKey: row.sourceKey,
    );
    if (mediaId == null) return;
    final created = await _trackBookmark(key, mediaId);
    if (created != null) _unmappedKeys.remove(key);
  }

  Future<bool> _hasMapping(String bookmarkKey) async {
    try {
      final all = await _repository.fetchMappings(uid, trackerId);
      _absorbMappings(all);
      final found = _mappingsByKey.containsKey(bookmarkKey);
      if (!found) _unmappedKeys.add(bookmarkKey);
      return found;
    } catch (_) {
      return false;
    }
  }

  /// Loads settings, then the stored account and mappings, once per
  /// listening session. Everything that must decide against persisted state
  /// (e.g. [maybeSyncOnStartup]) awaits this instead of racing it.
  Future<void> _hydrate() async {
    try {
      await _settings.load();
      _account = await _repository.loadAccount(uid, trackerId);
      KomaImageCaches.prewarmAvatar(_account?.avatarUrl);
      _absorbMappings(await _repository.fetchMappings(uid, trackerId));
      notifyListeners();
      if (isConnected) {
        unawaited(_sync.flushOutbox(uid: uid).catchError((_) {}));
      }
    } catch (_) {/* offline: watchers will fill in */}
  }

  void _absorbMappings(List<TrackerMangaMapping> mappings) {
    _mappingsByKey.clear();
    final repaired = <TrackerMangaMapping>[];
    for (final m in mappings) {
      if (!m.hasBookmark) continue;
      // A mapping saved by a pre-canonical-key restore points at a bookmark
      // key the library no longer uses, so its badge and progress push would
      // silently stop matching. The mapping carries its own source identity,
      // so it can repair itself - no journal or migration pass needed.
      //
      // Only the exact pre-fix shape (`'$prefix$sourceKey'`) is repaired: a
      // key that is merely different might belong to a title the user moved
      // to another source, and rewriting it would break a working link.
      final legacy = legacyKeyForSource(m.sourceId, m.sourceKey);
      final canonical = canonicalKeyForSource(
        m.sourceId,
        m.sourceKey,
        fallback: m.bookmarkKey,
      );
      final needsRepair =
          legacy.isNotEmpty && m.bookmarkKey == legacy && canonical != legacy;
      final mapping =
          needsRepair ? m.copyWith(bookmarkKey: canonical) : m;
      if (needsRepair) repaired.add(mapping);
      _mappingsByKey[mapping.bookmarkKey] = mapping;
      _unmappedKeys.remove(mapping.bookmarkKey);
    }
    if (repaired.isNotEmpty) {
      // Fire-and-forget: the next snapshot already carries the repaired key,
      // so a failed write only costs one more repair pass.
      unawaited(_persistRepairedMappings(repaired));
    }
    notifyListeners();
  }

  Future<void> _persistRepairedMappings(
      List<TrackerMangaMapping> mappings) async {
    final repo = _repository;
    if (repo is LocalTrackerRepository) {
      try {
        await repo.saveMappingsBatch(uid, mappings);
      } catch (_) {
        // Best-effort: the in-memory map already serves this session.
      }
      return;
    }
    for (final mapping in mappings) {
      try {
        await repo.saveMapping(uid, mapping);
      } catch (_) {
        // Best-effort: the in-memory map already serves this session.
      }
    }
  }

  void stopListening() {
    unawaited(_accountSub?.cancel());
    unawaited(_mappingsSub?.cancel());
    unawaited(_eventSub?.cancel());
    unawaited(_savedSub?.cancel());
    _accountSub = _mappingsSub = null;
    _eventSub = null;
    _savedSub = null;
    _listening = false;
  }

  void reset() {
    stopListening();
    _account = null;
    _lastReport = null;
    lastError = null;
    _mappingsByKey.clear();
    _unmappedKeys.clear();
    _availability.clear();
    notifyListeners();
  }

  /// main() replaces this provider when the signed-in uid changes. An
  /// in-flight sync cycle can finish afterwards, so every late
  /// notification must be suppressed instead of crashing the framework.
  bool _disposed = false;

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _activeBulkImport?.cancel();
    bulkImportProgress.dispose();
    _engine?.dispose();
    unawaited(_accountSub?.cancel());
    unawaited(_mappingsSub?.cancel());
    unawaited(_eventSub?.cancel());
    unawaited(_savedSub?.cancel());
    unawaited(_onlineSub?.cancel());
    if (_ownedConnectivity != null) {
      unawaited(_ownedConnectivity!.dispose());
      _ownedConnectivity = null;
    }
    super.dispose();
  }

  // ---- connection ----

  /// Completes the OAuth flow: [authorizationCode] comes back from the
  /// login WebView and is exchanged (with the build-time client secret) for
  /// an access token before the account is verified and stored.
  /// [clientSecret] overrides the dart-define secret (tests).
  Future<bool> completeConnect(
    String authorizationCode, {
    String? clientSecret,
  }) async {
    lastError = null;
    final secret = clientSecret ?? anilistClientSecret;
    try {
      if (secret.isEmpty) {
        lastError =
            'AniList OAuth is not configured in this build (missing '
            'client secret). See README - AniList Tracking.';
        notifyListeners();
        return false;
      }
      final accessToken = await _api.exchangeAuthorizationCode(
        code: authorizationCode,
        clientSecret: secret,
      );
      final viewer = await _api.fetchViewer(accessToken);
      await _tokens.writeAniListToken(accessToken);
      _account = TrackerAccount(
        trackerId: trackerId,
        username: viewer.name,
        trackerUserId: viewer.id,
        avatarUrl: viewer.avatarUrl,
        connectedAt: DateTime.now(),
        connectionState: TrackerConnectionState.connected,
      );
      await _repository.saveAccount(uid, _account!);
      notifyListeners();
      unawaited(syncNow());
      return true;
    } on AniListApiException catch (e) {
      lastError = e.message;
      notifyListeners();
      return false;
    }
  }

  Future<void> disconnect() async {
    await _tokens.deleteAniListToken();
    await _sync.clearOutbox();
    try {
      await _repository.deleteAccount(uid, trackerId);
    } catch (_) {}
    _account = null;
    _lastReport = null;
    lastError = null;
    _positionAttempts.clear();
    notifyListeners();
  }

  // ---- sync ----

  /// Runs one pull/reconcile cycle; callers arriving mid-cycle join the
  /// running one rather than queueing a duplicate network pass.
  Future<void> syncNow() async {
    final inFlight = _inFlightSync;
    if (inFlight != null) return inFlight;
    _inFlightSync = _runSyncCycle();
    try {
      await _inFlightSync;
    } finally {
      _inFlightSync = null;
    }
  }

  Future<void> _runSyncCycle() async {
    final bookmarks = _bookmarks;
    final catalog = _catalog;
    if (!isConnected || bookmarks == null || catalog == null) return;
    _syncing = true;
    notifyListeners();
    try {
      _lastReport = await _sync.pullAndReconcile(
        uid: uid,
        savedBookmarks: bookmarks.all,
        orderedSources: catalog.orderedSources,
        applyPosition: (update) => bookmarks.applyTrackerPosition(
          key: update.bookmarkKey,
          chapterId: update.chapterId,
          chapterLabel: update.chapterLabel,
          chapterIndex: update.chapterIndex,
        ),
        applyStatus: (key, s) =>
            bookmarks.setStatus(key: key, status: s.name),
        applyScore: (key, score100) =>
            bookmarks.setRating(key: key, score100: score100),
        autoImportEntry: (entry, chosen) =>
            importMedia(entry: entry, chosen: chosen),
      );
      // Surface refreshed caches immediately: badges read mappingFor()
      // straight after a manual sync and must not wait on repository
      // watcher latency to reflect what this pull just wrote.
      try {
        _absorbMappings(await _repository.fetchMappings(uid, trackerId));
      } catch (_) {/* keep the report even if this refetch fails */}
    } on AniListAuthException {
      // Account-level failure only: mapping state stays untouched so a
      // reconnect resumes from exactly where the cache was.
      _account = _account
          ?.copyWith(connectionState: TrackerConnectionState.reconnectNeeded);
      try {
        if (_account != null) await _repository.saveAccount(uid, _account!);
      } catch (_) {}
      lastError = 'AniList session expired - please reconnect.';
    } catch (e) {
      lastError = e.toString();
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  Future<void> maybeSyncOnStartup() async {
    // Frequency/throttle decisions read persisted state (settings and the
    // hydrated account); wait out the one-shot hydration so the post-frame
    // startup trigger cannot run against a null account and no-op.
    final hydration = _hydration;
    if (hydration != null) await hydration;
    switch (_settings.frequency) {
      case TrackerSyncFrequency.manual:
        return;
      case TrackerSyncFrequency.onAppOpen:
      case TrackerSyncFrequency.onAppOpenHourly:
        break;
    }
    final window = _settings.frequency == TrackerSyncFrequency.onAppOpenHourly
        ? const Duration(hours: 1)
        : const Duration(minutes: 15);
    final since = _account?.lastSyncAt;
    if (since != null && DateTime.now().difference(since) < window) return;
    await syncNow();
  }

  /// Pushes a manual status to AniList for a mapped, connected title.
  /// Local save is the CALLER's job (BookmarkProvider.setStatus); this
  /// only mirrors the change to the tracker when a mapping exists.
  Future<void> pushStatusFor({
    required String bookmarkKey,
    required TrackerStatus status,
  }) async {
    final mapping = _mappingsByKey[bookmarkKey];
    if (mapping == null || !isConnected) return;
    await _sync.pushStatus(uid: uid, mapping: mapping, status: status);
  }

  /// Pushes a personal rating (`0..100` normalized `scoreRaw`) to AniList for
  /// a mapped, connected title when `Sync ratings` is enabled.
  Future<void> pushScoreFor({
    required String bookmarkKey,
    required int score100,
  }) async {
    final mapping = _mappingsByKey[bookmarkKey];
    if (mapping == null || !isConnected || !_settings.syncRatings) return;
    final clamped = score100.clamp(0, 100);
    final ok =
        await _sync.pushScore(uid: uid, mapping: mapping, score100: clamped);
    if (!ok) return;
    _mappingsByKey[bookmarkKey] =
        mapping.copyWith(score100: clamped.toDouble());
    notifyListeners();
  }

  /// Mirrors a rating (`0..100`) to AniList when connected and `Sync ratings`
  /// is enabled, auto-tracking unmapped titles just like
  /// [statusAndTrackIfNeeded]. Local save is the CALLER's job
  /// (`BookmarkProvider.setRating`).
  Future<void> rateAndTrackIfNeeded({
    required String bookmarkKey,
    required int score100,
    required String title,
    String? externalAniListId,
    String? sourceId,
    String? sourceKey,
  }) async {
    if (!isConnected || !_settings.syncRatings) return;
    try {
      if (_mappingsByKey.containsKey(bookmarkKey)) {
        await pushScoreFor(bookmarkKey: bookmarkKey, score100: score100);
        return;
      }
      final row = _bookmarks?.progressFor(bookmarkKey);
      final mediaId = await _resolveAniListMediaId(
        title,
        externalAniListId,
        sourceId: sourceId ?? row?.sourceId,
        sourceKey: sourceKey ?? row?.sourceKey,
      );
      if (mediaId == null) return;
      final mapping = await _trackBookmark(bookmarkKey, mediaId);
      if (mapping == null) return;
      await pushScoreFor(bookmarkKey: bookmarkKey, score100: score100);
    } catch (e) {
      lastError = e.toString();
    }
  }

  /// Mirrors a manual status to AniList even when the title is not
  /// tracked yet (connected accounts only). Mapped titles reuse
  /// [pushStatusFor]; unmapped ones are auto-tracked first:
  ///
  ///  1. An explicit AniList id ([externalAniListId], e.g. the entry's
  ///     `externalIds['al']`) wins immediately.
  ///  2. Otherwise the title is searched on AniList and the best match
  ///     (exact normalized title, or fuzzy >= 0.9) is used.
  ///
  /// A missing or ambiguous match degrades to local-only - never a guess.
  /// Local save is the CALLER's job (BookmarkProvider.setStatus).
  Future<void> statusAndTrackIfNeeded({
    required String bookmarkKey,
    required TrackerStatus status,
    required String title,
    String? externalAniListId,
    String? sourceId,
    String? sourceKey,
  }) async {
    if (!isConnected) return;
    try {
      if (_mappingsByKey.containsKey(bookmarkKey)) {
        await pushStatusFor(bookmarkKey: bookmarkKey, status: status);
        return;
      }
      // Prefer the bookmark row's stored source identity for the
      // slug-derived Romaji fallback (external source keys are Romaji slugs);
      // the caller may also supply the active entry's identity directly.
      final row = _bookmarks?.progressFor(bookmarkKey);
      final mediaId = await _resolveAniListMediaId(
        title,
        externalAniListId,
        sourceId: sourceId ?? row?.sourceId,
        sourceKey: sourceKey ?? row?.sourceKey,
      );
      if (mediaId == null) return;
      final mapping = await _trackBookmark(bookmarkKey, mediaId);
      if (mapping == null) return;
      // The fresh mapping is live in [_mappingsByKey], so the ordinary
      // push path picks it up and mirrors the status (creating the
      // AniList list entry).
      await pushStatusFor(bookmarkKey: bookmarkKey, status: status);
    } catch (e) {
      // Callers fire this without awaiting (the local status is already
      // saved), so a DNS/socket failure here must not escape as an
      // unhandled async error.
      lastError = e.toString();
    }
  }

  /// Resolves an AniList media id for an untracked bookmark: the explicit
  /// id if supplied, else the best title-search match. Null when nothing
  /// is trustworthy - the caller keeps the write local-only.
  ///
  /// Falls back from the display (often English) title to a slug-derived
  /// Romaji candidate on external source: the list title there can be a free
  /// English translation ("I'm Just a Mob Priest...") while AniList only
  /// indexes the Romaji ("Mob Shisai Dakedo..."). The slug
  /// `mob-shisai-...` is the Romaji, so a second search with it finds
  /// `id:200345` while the English search 404s.
  Future<int?> _resolveAniListMediaId(
    String title,
    String? externalAniListId, {
    String? sourceId,
    String? sourceKey,
  }) async {
    final explicit = int.tryParse(externalAniListId ?? '');
    if (explicit != null && explicit > 0) return explicit;
    final token = await _tokens.readAniListToken();
    if (token == null) return null;
    final candidates = await _candidateQueriesForAutoTrack(
      title,
      sourceId: sourceId,
      sourceKey: sourceKey,
    );
    if (candidates.isEmpty) return null;
    final target = TitleCluster(candidates);
    try {
      AniListMedia? bestOverall;
      var bestOverallScore = 0.0;
      for (final query in candidates) {
        final folded = foldTypographicPunctuation(query);
        if (folded.trim().isEmpty) continue;
        final results = await _api.searchMedia(
            accessToken: token, query: folded);
        if (results.isEmpty) continue;
        AniListMedia? best;
        var bestScore = 0.0;
        for (final media in results) {
          final cluster = TitleCluster([
            media.titleRomaji,
            media.titleEnglish,
            media.titleNative,
            ...media.synonyms,
          ]);
          if (cluster.normalizedMatches(target)) return media.id;
          final score = cluster.fuzzyScoreAgainst(target);
          if (score > bestScore) {
            bestScore = score;
            best = media;
          }
        }
        if (bestScore > bestOverallScore) {
          bestOverallScore = bestScore;
          bestOverall = best;
        }
        if (bestOverallScore >= 0.9) break;
      }
      return bestOverallScore >= 0.9 ? bestOverall?.id : null;
    } catch (_) {
      // Offline/API hiccup: keep the status local-only.
      return null;
    }
  }

  Future<List<String>> _candidateQueriesForAutoTrack(
    String primary, {
    String? sourceId,
    String? sourceKey,
  }) async {
    final out = <String>[];
    final seenNorm = <String>{};
    void add(String? raw) {
      if (raw == null) return;
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return;
      final folded = foldTypographicPunctuation(trimmed);
      final norm = normalizeMangaTitle(folded);
      if (norm.isEmpty || seenNorm.contains(norm)) return;
      seenNorm.add(norm);
      out.add(folded);
    }

    add(primary);
    if (sourceId != null &&
        sourceId.isNotEmpty &&
        sourceKey != null &&
        sourceKey.isNotEmpty) {
      try {
        final source = _catalog?.sourceFor(sourceId);
        if (source != null) {
          final enriched = await source
              .details(SourceEntry(
                sourceId: sourceId,
                key: sourceKey,
                title: primary,
                coverUrl: '',
              ))
              .timeout(const Duration(seconds: 6));
          for (final alt in enriched.altTitles) {
            add(alt);
          }
        }
      } catch (_) {
        // Best-effort; primary candidates remain.
      }
    }
    // A source can spell the leading word differently from AniList
    // (external source's "Deliheal ..." vs the Romaji "Deriheru ..."), which
    // makes the full-title search return ZERO results. Drop the leading
    // token once and search again; the caller's strict fuzzy guard still
    // decides whether the candidate is trustworthy.
    for (final shortened in shortenedSearchQueries(primary)) {
      add(shortened);
    }
    return out;
  }

  /// Creates an `ok` mapping for [bookmarkKey] against [mediaId] so the
  /// status push has a live registry entry. Returns null when the
  /// bookmark is unknown to the provider.
  Future<TrackerMangaMapping?> _trackBookmark(
    String bookmarkKey,
    int mediaId,
  ) async {
    final bookmarks = _bookmarks;
    if (bookmarks == null) return null;
    final row = bookmarks.progressFor(bookmarkKey);
    if (row == null) return null;
    final mapping = TrackerMangaMapping(
      tracker: trackerId,
      trackerMangaId: mediaId,
      bookmarkKey: bookmarkKey,
      sourceId: row.sourceId,
      sourceKey: row.sourceKey,
      titleSnapshot: row.title,
      coverUrl: row.coverUrl,
      state: TrackerMappingState.ok,
      lastSyncedAt: DateTime.now(),
    );
    await _repository.saveMapping(uid, mapping);
    _mappingsByKey[bookmarkKey] = mapping;
    notifyListeners();
    return mapping;
  }

  // ---- import ----

  /// Full tracked library for the import screen (cached per call site).
  Future<List<AniListMediaListEntry>> fetchLibraryEntries() async {
    final token = await _tokens.readAniListToken();
    final account = _account;
    if (token == null || account == null) return const [];
    return _api.fetchLibrary(accessToken: token, userId: account.trackerUserId);
  }

  Future<Map<String, SourceMatch?>> discoverAvailability(
      AniListMedia media) async {
    final cached = _availability[media.id];
    if (cached != null) return cached;
    final catalog = _catalog;
    if (catalog == null) return const {};
    final matches =
        await matchAcrossSources(media: media, orderedSources: catalog.orderedSources);
    _availability[media.id] = matches;
    notifyListeners();
    return matches;
  }

  Future<TrackerMangaMapping?> importMedia({
    required AniListMediaListEntry entry,
    required SourceEntry chosen,
  }) async {
    final bookmarks = _bookmarks;
    final catalog = _catalog;
    if (bookmarks == null || catalog == null) return null;
    final source = catalog.sourceFor(chosen.sourceId);
    if (source == null) return null;

    final key = Bookmark.keyFor(prefix: source.keyPrefix, key: chosen.key);
    if (!bookmarks.isBookmarkedKey(key)) {
      await bookmarks.toggleEntry(
        key: key,
        sourceId: chosen.sourceId,
        sourceKey: chosen.key,
        title: entry.media.titleUserPreferred,
        coverUrl: entry.media.coverUrl,
        malId: int.tryParse(chosen.externalIds['mal'] ?? '') ?? 0,
      );
    }
    if (_settings.syncStatus) {
      await bookmarks.setStatus(
        key: key,
        status: trackerStatusFor(entry.statusRaw).name,
      );
    }
    if (_settings.syncRatings && entry.score100 > 0) {
      await bookmarks.setRating(
        key: key,
        score100: entry.score100.round(),
      );
    }

    final mapping = TrackerMangaMapping(
      tracker: trackerId,
      trackerMangaId: entry.media.id,
      bookmarkKey: key,
      sourceId: chosen.sourceId,
      sourceKey: chosen.key,
      titleSnapshot: entry.media.titleUserPreferred,
      coverUrl: entry.media.coverUrl,
      statusRaw: entry.statusRaw,
      progress: entry.progress,
      progressVolumes: entry.progressVolumes,
      score100: entry.score100,
      notes: entry.notes,
      startedAt: entry.startedAt,
      completedAt: entry.completedAt,
      remoteUpdatedAt: entry.remoteUpdatedAt,
      // totalChapters is null when AniList reports none, so a fresh mapping
      // never starts with a stale total (the copyWith clear flag equivalent).
      mediaChapters: entry.media.totalChapters,
      lastPushedProgress: entry.progress,
      lastSyncedAt: DateTime.now(),
      state: TrackerMappingState.ok,
    );
    await _repository.saveMapping(uid, mapping);
    _mappingsByKey[key] = mapping;
    notifyListeners();

    // Best-effort immediate position resolution so the imported title opens
    // at its tracked chapter without waiting for the next pull.
    unawaited(resolvePendingPosition(key));
    return mapping;
  }

  TrackerMangaMapping? mappingFor(String bookmarkKey) =>
      _mappingsByKey[bookmarkKey];

  TrackerMangaMapping? mappingForMediaId(int mediaId) {
    for (final m in _mappingsByKey.values) {
      if (m.trackerMangaId == mediaId) return m;
    }
    return null;
  }

  Iterable<TrackerMangaMapping> get allMappings => _mappingsByKey.values;

  /// Restore path: bulk mapping write. Cache-first so the UI sees the
  /// mappings immediately; persists in a single batched write on
  /// [LocalTrackerRepository] instead of O(n^2) per-row rewrites.
  Future<void> restoreMappings(List<TrackerMangaMapping> mappings) async {
    if (mappings.isEmpty) return;
    for (final m in mappings) {
      _mappingsByKey[m.bookmarkKey] = m;
    }
    notifyListeners();
    if (uid.isEmpty) return;
    final repo = _repository;
    if (repo is LocalTrackerRepository) {
      try {
        await repo.saveMappingsBatch(uid, mappings);
      } catch (_) {}
      return;
    }
    for (final m in mappings) {
      try {
        await _repository.saveMapping(uid, m);
      } catch (_) {
        // Best-effort: the pull sync re-links mappings later.
      }
    }
  }

  /// Drops every stored tracker mapping (replace-mode restore).
  Future<void> clearMappings() async {
    final existing = _mappingsByKey.values.toList(growable: false);
    _mappingsByKey.clear();
    await _sync.clearOutbox();
    notifyListeners();
    if (uid.isEmpty || existing.isEmpty) return;
    final repo = _repository;
    if (repo is LocalTrackerRepository) {
      final trackers = {for (final m in existing) m.tracker};
      for (final trackerId in trackers) {
        try {
          await repo.clearMappingsForTracker(uid, trackerId);
        } catch (_) {}
      }
      return;
    }
    for (final m in existing) {
      try {
        await _repository.deleteMapping(uid, m.tracker, m.trackerMangaId);
      } catch (_) {
        // Best-effort cleanup; memory is already cleared.
      }
    }
  }

  Future<void> resolvePendingPosition(String bookmarkKey) async {
    final mapping = _mappingsByKey[bookmarkKey];
    final bookmarks = _bookmarks;
    final catalog = _catalog;
    if (mapping == null || bookmarks == null || catalog == null) return;
    final row = bookmarks.progressFor(bookmarkKey);
    if (row == null) return;
    final localNumber = parseChapterNumber(row.lastChapterLabel)?.floor() ?? 0;
    if (mapping.progress <= localNumber) return;
    if (!_positionAttempts.add(bookmarkKey)) return; // once per session
    final source = catalog.sourceFor(mapping.sourceId);
    if (source == null) return;
    try {
      final chapters = await source.chapters(SourceEntry(
        sourceId: mapping.sourceId,
        key: mapping.sourceKey,
        title: mapping.titleSnapshot,
        coverUrl: mapping.coverUrl,
      ));
      final index =
          resolveChapterIndexByNumber(chapters, mapping.progress.toDouble());
      if (index == null) return;
      final completedIds = <String>[
        for (var i = 0; i <= index; i++) chapters[i].id,
        for (final ch in chapters)
          if (ch.number > 0 && ch.number <= mapping.progress) ch.id,
      ];
      await bookmarks.applyTrackerPosition(
        key: bookmarkKey,
        chapterId: chapters[index].id,
        chapterLabel: chapters[index].label,
        chapterIndex: index,
        markCompletedChapterIds: completedIds,
      );
    } catch (_) {
      // Best-effort AND once per session: the attempts guard fired before
      // the fetch, so a failed resolve is not retried until restart.
    }
  }

  /// Starts (or joins) a bulk AniList library import owned by [TrackerProvider]
  /// so navigating away from [AniListImportScreen] keeps the import running in
  /// the background until it finishes or the user explicitly cancels it.
  Future<ImportSummaryResult> startBulkImport({
    required List<AniListMediaListEntry> targets,
    BookmarkProvider? bookmarks,
    CatalogProvider? catalog,
    Map<int, Map<String, SourceMatch?>> cachedMatches = const {},
    Map<int, String> pickedSources = const {},
  }) {
    final existing = _inFlightBulkImport;
    if (existing != null) return existing;

    final effectiveCatalog = catalog ?? _catalog;
    if (effectiveCatalog == null || targets.isEmpty) {
      return Future.value(const ImportSummaryResult(
        total: 0,
        checked: 0,
        imported: [],
        alreadyInLibrary: [],
        notFound: [],
        isCancelled: false,
      ));
    }

    final runner = ImportRunner(
      targets: targets,
      tracker: this,
      bookmarks: bookmarks ?? _bookmarks,
      catalog: effectiveCatalog,
      cachedMatches: Map<int, Map<String, SourceMatch?>>.from(cachedMatches),
      pickedSources: Map<int, String>.from(pickedSources),
    );
    _activeBulkImport = runner;
    _lastBulkImportSummary = null;
    notifyListeners();

    final future = runner.run(
      onProgress: (progress) {
        if (!_disposed) {
          bulkImportProgress.value = progress;
        }
      },
    ).then((result) {
      _lastBulkImportSummary = result;
      return result;
    }).whenComplete(() {
      _activeBulkImport = null;
      _inFlightBulkImport = null;
      if (!_disposed) {
        notifyListeners();
      }
    });
    _inFlightBulkImport = future;
    return future;
  }

  /// Explicitly cancels any running background AniList bulk import.
  void cancelBulkImport() {
    _activeBulkImport?.cancel();
  }
}
