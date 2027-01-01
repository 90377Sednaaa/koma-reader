// ignore_for_file: unnecessary_non_null_assertion
/// UI-facing facade over the tracker module: connection lifecycle, sync
/// triggers, import operations, simultaneous multi-tracker fan-out, and lookup
/// maps for badges across AniList, MyAnimeList, Kitsu, and MangaUpdates.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show IOException, Platform;

import 'package:flutter/foundation.dart';

import '../models/bookmark.dart';
import '../models/bookmark_progress_event.dart';
import '../models/unified_manga_metadata.dart';
import '../services/backup/backup_sources.dart'
    show canonicalKeyForSource, legacyKeyForSource;
import '../services/chapter_source.dart';
import '../services/connectivity_monitor.dart';
import '../services/koma_database.dart';
import '../services/koma_image_caches.dart';
import '../services/metadata/manga_metadata_service.dart';
import '../tracker/anilist/anilist_api.dart';
import '../tracker/anilist/anilist_models.dart';
import '../tracker/anilist/anilist_oauth.dart' show anilistClientSecret;
import '../tracker/kitsu/kitsu_tracker_api.dart';
import '../tracker/mal/mal_jikan_client.dart';
import '../tracker/mal/mal_tracker_api.dart';
import '../tracker/mangaupdates/mangaupdates_tracker_api.dart';
import '../tracker/matching/import_runner.dart';
import '../tracker/matching/match_engine.dart';
import '../tracker/matching/title_matcher.dart';
import '../tracker/sync/conflict_resolver.dart';
import '../tracker/sync/progress_numbers.dart';
import '../tracker/sync/sync_engine.dart';
import '../tracker/tracker_models.dart';
import '../tracker/tracker_repository.dart';
import '../tracker/tracker_service_id.dart';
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
    MalTrackerApiClient? malApi,
    MalJikanClient? jikanApi,
    KitsuTrackerApiClient? kitsuApi,
    MangaUpdatesTrackerApiClient? mangaUpdatesApi,
    TrackerRepository? repository,
    TrackerTokenStore? tokenStore,
    TrackerSettingsStore? settings,
    SyncEngine? engine,
    ConnectivityMonitor? connectivityMonitor,
  })  : _api = api ?? AniListApiClient.shared,
        _hasCustomAniListApi = api != null,
        _malApiOverride = malApi,
        _jikanApiOverride = jikanApi,
        _kitsuApiOverride = kitsuApi,
        _muApiOverride = mangaUpdatesApi,
        _repository = repository ?? LocalTrackerRepository(),
        _tokens = tokenStore ?? TrackerTokenStore(),
        _settings = settings ?? TrackerSettingsStore(),
        _engineOverride = engine,
        _connectivityOverride = connectivityMonitor {
    if (_bookmarks != null) _wireEventSubscription();
  }

  static const String trackerId = SyncEngine.trackerId;
  static const String _pendingAutoTrackStorageKey =
      'tracker_pending_autotrack_v1';

  final String uid;
  CatalogProvider? _catalog;
  BookmarkProvider? _bookmarks;
  final AniListApiClient _api;
  final bool _hasCustomAniListApi;
  final MalTrackerApiClient? _malApiOverride;
  final MalJikanClient? _jikanApiOverride;
  final KitsuTrackerApiClient? _kitsuApiOverride;
  final MangaUpdatesTrackerApiClient? _muApiOverride;
  final TrackerRepository _repository;
  final TrackerTokenStore _tokens;
  final TrackerSettingsStore _settings;
  final SyncEngine? _engineOverride;
  SyncEngine? _engine;
  final ConnectivityMonitor? _connectivityOverride;
  ConnectivityMonitor? _ownedConnectivity;

  MalTrackerApiClient get _malApi =>
      _malApiOverride ?? MalTrackerApiClient.shared;
  MalJikanClient get _jikanApi => _jikanApiOverride ?? MalJikanClient.shared;
  KitsuTrackerApiClient get _kitsuApi =>
      _kitsuApiOverride ?? KitsuTrackerApiClient.shared;
  MangaUpdatesTrackerApiClient get _muApi =>
      _muApiOverride ?? MangaUpdatesTrackerApiClient.shared;

  bool get _canUseAniListBridge =>
      _hasCustomAniListApi || !Platform.environment.containsKey('FLUTTER_TEST');
  bool get _canUseJikanBridge =>
      _jikanApiOverride != null ||
      !Platform.environment.containsKey('FLUTTER_TEST');

  final List<StreamSubscription<dynamic>> _accountSubs = [];
  final List<StreamSubscription<dynamic>> _mappingSubs = [];
  StreamSubscription<BookmarkProgressEvent>? _eventSub;
  StreamSubscription<String>? _savedSub;
  StreamSubscription<bool>? _onlineSub;
  bool _listening = false;

  final Map<TrackerServiceId, TrackerAccount> _accounts = {};
  final Map<TrackerServiceId, Map<String, TrackerMangaMapping>>
      _mappingsByTracker = {
    for (final s in TrackerServiceId.values) s: <String, TrackerMangaMapping>{},
  };
  final Set<String> _unmappedKeys = <String>{};
  final Map<String, Map<String, SourceMatch?>> _availability = {};
  final Set<String> _positionAttempts = {};

  final Set<TrackerServiceId> _syncingServices = {};
  final Map<TrackerServiceId, SyncReport> _lastReports = {};
  final Map<TrackerServiceId, String> _serviceErrors = {};
  final Map<TrackerServiceId, Future<void>> _inFlightServiceSyncs = {};
  final Map<TrackerServiceId, LibraryPushProgress> _libraryPushProgress = {};
  final Set<TrackerServiceId> _cancelledLibraryPushes = {};
  final Map<TrackerServiceId, Future<LibraryPushProgress>>
      _inFlightLibraryPushes = {};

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

  Future<void>? _inFlightSync;
  Future<void>? _hydration;

  SyncEngine get _sync => _engine ??= _buildEngine();

  TrackerAccount? get _account => _accounts[TrackerServiceId.anilist];
  set _account(TrackerAccount? value) {
    if (value == null) {
      _accounts.remove(TrackerServiceId.anilist);
    } else {
      _accounts[TrackerServiceId.anilist] = value;
    }
  }

  Map<String, TrackerMangaMapping> get _mappingsByKey =>
      _mappingsByTracker[TrackerServiceId.anilist]!;

  /// Backwards-compatible AniList account getter.
  TrackerAccount? get account => _accounts[TrackerServiceId.anilist];

  /// Account state for any tracker service.
  TrackerAccount? accountFor(TrackerServiceId service) => _accounts[service];

  bool isConnectedTo(TrackerServiceId service) =>
      _accounts[service]?.connectionState == TrackerConnectionState.connected;

  List<TrackerServiceId> get connectedTrackers => [
        if (isConnected) TrackerServiceId.anilist,
        for (final s in _secondaryServices)
          if (isConnectedTo(s)) s,
      ];

  bool get hasAnyConnectedTracker =>
      isConnected || _secondaryServices.any(isConnectedTo);

  /// Backwards-compatible AniList connection flag.
  bool get isConnected => isConnectedTo(TrackerServiceId.anilist);

  bool get needsReconnect =>
      _account?.connectionState == TrackerConnectionState.reconnectNeeded;

  /// True while any tracker sync cycle is running.
  bool get syncing => _syncingServices.isNotEmpty;

  /// True while [service] is running a sync cycle. Honors subclasses that
  /// override [syncing] directly in tests.
  bool isSyncing(TrackerServiceId service) =>
      _syncingServices.contains(service) ||
      (service == TrackerServiceId.anilist &&
          syncing &&
          _syncingServices.isEmpty);

  /// Most recent sync report for [service], if any.
  ///
  /// Strictly scoped per tracker so another service's report (e.g. MAL
  /// finishing before AniList) can never bleed onto AniList's card.
  /// Falls back to [lastReport] for AniList ONLY when `_lastReports` is empty
  /// (so test subclasses overriding `lastReport` directly keep working).
  SyncReport? reportFor(TrackerServiceId service) {
    final direct = _lastReports[service];
    if (direct != null) return direct;
    if (service == TrackerServiceId.anilist && _lastReports.isEmpty) {
      return lastReport;
    }
    return null;
  }

  /// Backwards-compatible last report getter (prefers AniList, else latest).
  SyncReport? get lastReport =>
      _lastReports[TrackerServiceId.anilist] ??
      (_lastReports.isNotEmpty ? _lastReports.values.last : null);

  /// Most recent sync/auth error scoped to [service], if any.
  String? errorFor(TrackerServiceId service) => _serviceErrors[service];

  /// Live progress of a bulk library-to-tracker push for [service], if active.
  LibraryPushProgress? libraryPushProgressFor(TrackerServiceId service) =>
      _libraryPushProgress[service];

  /// True while [syncLibraryToTracker] is running for [service].
  bool isPushingLibrary(TrackerServiceId service) =>
      _inFlightLibraryPushes.containsKey(service);

  /// Number of library bookmarks currently linked to [service].
  int mappedCountFor(TrackerServiceId service) =>
      _mappingsByTracker[service]?.length ?? 0;

  /// Number of saved library bookmarks not yet linked to [service].
  int unlinkedLibraryCount(TrackerServiceId service) {
    final bookmarks = _bookmarks;
    if (bookmarks == null) return 0;
    final mapped = _mappingsByTracker[service];
    var count = 0;
    for (final b in bookmarks.all) {
      if (b.title.trim().isEmpty) continue;
      if (mapped != null && mapped.containsKey(b.key)) continue;
      count++;
    }
    return count;
  }

  /// Requests cancellation of an in-flight [syncLibraryToTracker] run.
  void cancelLibraryPush(TrackerServiceId service) {
    if (_inFlightLibraryPushes.containsKey(service)) {
      _cancelledLibraryPushes.add(service);
      final current = _libraryPushProgress[service];
      if (current != null) {
        _libraryPushProgress[service] = LibraryPushProgress(
          service: service,
          total: current.total,
          processed: current.processed,
          linked: current.linked,
          skipped: current.skipped,
          currentTitle: current.currentTitle,
          cancelled: true,
        );
        notifyListeners();
      }
    }
  }

  String? lastError;

  /// Resolves which connected tracker's profile (avatar + username) should be
  /// shown on [ProfileScreen], honoring the user's [TrackerSettingsStore.profileDisplayTracker]
  /// preference. Returns `null` when the user explicitly chose `'local'` or no
  /// trackers are connected.
  TrackerServiceId? get effectiveProfileTracker {
    final pref = _settings.profileDisplayTracker.trim().toLowerCase();
    if (pref == 'local') return null;
    final parsed = TrackerServiceId.tryParse(pref);
    if (parsed != null && isConnectedTo(parsed)) return parsed;
    final connected = connectedTrackers;
    return connected.isNotEmpty ? connected.first : null;
  }

  /// Updates which connected tracker's identity is displayed on [ProfileScreen]
  /// (`'local'`, `''` for auto, or a [TrackerServiceId.id]) and notifies listeners.
  void setProfileDisplayTracker(String value) {
    final normalized = value.trim().toLowerCase();
    if (_settings.profileDisplayTracker == normalized) return;
    _settings.profileDisplayTracker = normalized;
    notifyListeners();
  }

  void reportError(String message) {
    lastError = message;
    notifyListeners();
  }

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

  void attach({
    required CatalogProvider catalog,
    required BookmarkProvider bookmarks,
  }) {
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
    for (final service in TrackerServiceId.values) {
      _accountSubs.add(
        _repository.watchAccount(uid, service.id).listen((account) {
          if (account == null) {
            _accounts.remove(service);
          } else {
            _accounts[service] = account;
            KomaImageCaches.prewarmAvatar(account.avatarUrl);
          }
          notifyListeners();
        }),
      );
      _mappingSubs.add(
        _repository
            .watchMappings(uid, service.id)
            .listen((list) => _absorbMappingsFor(service, list)),
      );
    }
    _wireEventSubscription();
    _wireConnectivitySubscription();
  }

  void _wireConnectivitySubscription() {
    unawaited(_onlineSub?.cancel());
    final monitor = _connectivityOverride ??
        (_ownedConnectivity ??= ConnectivityMonitor());
    monitor.start();
    _onlineSub = monitor.onOnline.listen((online) {
      if (!online || _disposed || !hasAnyConnectedTracker) return;
      if (isConnected) {
        unawaited(_sync.flushOutbox(uid: uid).catchError((_) {}));
      }
      if (_secondaryServices.any(isConnectedTo)) {
        unawaited(flushSecondaryOutbox().catchError((_) {}));
      }
      if (_queuedOfflineAutoTrack.isNotEmpty) {
        unawaited(flushPendingAutoTrack().catchError((_) {}));
      }
    });
  }

  void _wireEventSubscription() {
    final bookmarks = _bookmarks;
    if (bookmarks == null) return;
    unawaited(_eventSub?.cancel());
    unawaited(_savedSub?.cancel());
    _eventSub = bookmarks.progressEvents.listen((event) {
      unawaited(_onProgressEvent(event).catchError((_) {}));
    });
    _savedSub = bookmarks.savedEvents.listen((key) {
      unawaited(_onBookmarkSaved(key).catchError((_) {}));
    });
  }

  Future<void> _onProgressEvent(BookmarkProgressEvent event) async {
    if (!hasAnyConnectedTracker || !_settings.autoSyncProgress) return;
    if (_bookmarks?.isBookmarkedKey(event.key) != true) return;

    final secondaryFuture = _fanOutSecondaryProgress(event);

    if (isConnected) {
      final hasMapping = _mappingsByKey.containsKey(event.key) ||
          (!_unmappedKeys.contains(event.key) && await _hasMapping(event.key));
      if (hasMapping) {
        await _sync.handleProgressEvent(uid, event).catchError((_) {});
      } else if (_settings.isAutoTrackEnabledFor(TrackerServiceId.anilist)) {
        final row = _bookmarks?.progressFor(event.key);
        if (row != null && row.title.isNotEmpty) {
          final mediaId = await _resolveAniListMediaId(
            row.title,
            null,
            sourceId: row.sourceId,
            sourceKey: row.sourceKey,
          );
          if (mediaId != null) {
            final created = await _trackBookmark(event.key, mediaId);
            if (created != null) {
              _unmappedKeys.remove(event.key);
              await _sync.handleProgressEvent(uid, event).catchError((_) {});
            }
          }
        }
      }
    }

    await secondaryFuture;
  }

  Future<void> _fanOutSecondaryProgress(BookmarkProgressEvent event) async {
    final chapterNum =
        (event.chapterNumber ?? parseChapterNumber(event.chapterLabel))
                ?.floor() ??
            0;
    if (chapterNum <= 0) return;

    final tasks = <Future<void>>[];
    for (final service in _secondaryServices) {
      if (!isConnectedTo(service)) continue;
      final mapping = _mappingsByTracker[service]?[event.key];
      if (mapping == null || chapterNum <= mapping.progress) continue;
      tasks.add(
        _pushSecondaryUpdate(
          service: service,
          mapping: mapping,
          progress: chapterNum,
        ).catchError((_) => false),
      );
    }
    if (tasks.isNotEmpty) {
      await Future.wait(tasks);
    }
  }

  final Map<String, Completer<void>> _inFlightAutoTrack = {};

  /// Services currently resolving a freshly-saved bookmark in the background
  /// so the UI can optimistically show auto-tracked badges immediately ("show
  /// now, sync later").
  final Map<String, Set<TrackerServiceId>> _pendingAutoTrack = {};

  /// Bookmarks whose auto-track resolution hit an offline/transient error and
  /// are durably queued to resolve and sync once connectivity returns.
  final Map<String, Set<TrackerServiceId>> _queuedOfflineAutoTrack = {};

  /// Mapping keys (`'${service.id}:$bookmarkKey'`) whose local mapping is
  /// already displayed immediately while the initial remote push is still in
  /// flight or queued in the outbox.
  final Set<String> _pendingSyncMappings = {};
  bool _flushingPendingAutoTrack = false;

  final Map<String, TitleAliasLookup> _titleBridgeCache = {};

  /// Connected services currently actively resolving a freshly-saved bookmark.
  bool isAutoTrackResolving(String bookmarkKey, TrackerServiceId service) =>
      (_pendingAutoTrack[bookmarkKey]?.contains(service) ?? false) &&
      isConnectedTo(service) &&
      !(_mappingsByTracker[service]?.containsKey(bookmarkKey) ?? false);

  /// Connected services queued offline for [bookmarkKey] (saved while offline
  /// or during a transient failure; will auto-resolve and sync when online).
  bool isAutoTrackQueuedOffline(String bookmarkKey, TrackerServiceId service) =>
      !isAutoTrackResolving(bookmarkKey, service) &&
      (_queuedOfflineAutoTrack[bookmarkKey]?.contains(service) ?? false) &&
      isConnectedTo(service) &&
      !(_mappingsByTracker[service]?.containsKey(bookmarkKey) ?? false);

  /// Connected services currently auto-tracking (resolving or queued offline)
  /// for [bookmarkKey] that do not yet have a resolved local mapping.
  List<TrackerServiceId> pendingAutoTrackServicesFor(String bookmarkKey) {
    if (bookmarkKey.isEmpty) return const [];
    final active = _pendingAutoTrack[bookmarkKey];
    final queued = _queuedOfflineAutoTrack[bookmarkKey];
    if ((active == null || active.isEmpty) &&
        (queued == null || queued.isEmpty)) {
      return const [];
    }
    return [
      for (final s in TrackerServiceId.values)
        if (((active?.contains(s) ?? false) || (queued?.contains(s) ?? false)) &&
            isConnectedTo(s) &&
            !(_mappingsByTracker[s]?.containsKey(bookmarkKey) ?? false))
          s,
    ];
  }

  /// True while [bookmarkKey] has active or queued auto-track work (optionally
  /// scoped to [service]).
  bool isAutoTracking(String bookmarkKey, [TrackerServiceId? service]) {
    if (service != null) {
      return pendingAutoTrackServicesFor(bookmarkKey).contains(service);
    }
    return pendingAutoTrackServicesFor(bookmarkKey).isNotEmpty;
  }

  /// True when a local mapping for [service] on [bookmarkKey] is already shown
  /// in the UI while its remote push is still running or queued for later sync.
  bool isSyncPendingFor(String bookmarkKey, TrackerServiceId service) =>
      _pendingSyncMappings.contains('${service.id}:$bookmarkKey');

  int _resolveLocalProgress(Bookmark? row) =>
      parseChapterNumber(row?.lastChapterLabel ?? '')?.floor() ?? 0;

  DateTime _defaultStartDate() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  Future<void> _loadQueuedAutoTrack() async {
    try {
      final raw = await KomaDatabase.instance
          .readString(_pendingAutoTrackStorageKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        final key = entry.key.toString();
        if (key.isEmpty || entry.value is! List) continue;
        final services = <TrackerServiceId>{};
        for (final item in entry.value as List) {
          final parsed = TrackerServiceId.tryParse(item?.toString());
          if (parsed != null) services.add(parsed);
        }
        if (services.isNotEmpty) {
          _queuedOfflineAutoTrack
              .putIfAbsent(key, () => <TrackerServiceId>{})
              .addAll(services);
        }
      }
    } catch (_) {}
  }

  Future<void> _persistQueuedAutoTrack() async {
    try {
      if (_queuedOfflineAutoTrack.isEmpty) {
        await KomaDatabase.instance.remove(_pendingAutoTrackStorageKey);
        return;
      }
      final payload = <String, List<String>>{
        for (final entry in _queuedOfflineAutoTrack.entries)
          if (entry.value.isNotEmpty)
            entry.key: [for (final s in entry.value) s.id],
      };
      if (payload.isEmpty) {
        await KomaDatabase.instance.remove(_pendingAutoTrackStorageKey);
      } else {
        await KomaDatabase.instance.writeString(
          _pendingAutoTrackStorageKey,
          jsonEncode(payload),
        );
      }
    } catch (_) {}
  }

  void _clearPendingAutoTrackFor(String key, TrackerServiceId service) {
    final active = _pendingAutoTrack[key];
    if (active != null) {
      active.remove(service);
      if (active.isEmpty) _pendingAutoTrack.remove(key);
    }
    final queued = _queuedOfflineAutoTrack[key];
    if (queued != null && queued.remove(service)) {
      if (queued.isEmpty) _queuedOfflineAutoTrack.remove(key);
      unawaited(_persistQueuedAutoTrack());
    }
  }

  void _enqueueOfflineAutoTrack(String key, TrackerServiceId service) {
    _queuedOfflineAutoTrack
        .putIfAbsent(key, () => <TrackerServiceId>{})
        .add(service);
    unawaited(_persistQueuedAutoTrack());
  }

  /// Retries any bookmarks saved while offline (or during a transient tracker
  /// failure) so their auto-track links and remote sync complete automatically.
  Future<void> flushPendingAutoTrack() async {
    if (_disposed || _flushingPendingAutoTrack) return;
    if (_queuedOfflineAutoTrack.isEmpty || !hasAnyConnectedTracker) return;
    _flushingPendingAutoTrack = true;
    try {
      final snapshot = <String, Set<TrackerServiceId>>{
        for (final e in _queuedOfflineAutoTrack.entries)
          e.key: Set<TrackerServiceId>.from(e.value),
      };
      for (final entry in snapshot.entries) {
        if (_disposed) return;
        final key = entry.key;
        final isStillBookmarked = _bookmarks?.isBookmarkedKey(key) ?? false;
        if (!isStillBookmarked) {
          _queuedOfflineAutoTrack.remove(key);
          await _persistQueuedAutoTrack();
          continue;
        }
        final services = entry.value.where(isConnectedTo).toList();
        if (services.isEmpty) continue;
        await _onBookmarkSaved(key, onlyServices: services.toSet());
      }
    } finally {
      _flushingPendingAutoTrack = false;
    }
  }

  /// Optimistic "show now, sync later" auto-track handler triggered whenever a
  /// title is saved to the library.
  ///
  /// Phase 0 (synchronous, zero network):
  /// - Services whose remote ID is already known locally (bookmark `malId` or
  ///   cached AniList metadata `id` / `idMal`) create their local mapping
  ///   immediately and notify listeners before any network await.
  /// - Remaining enabled services enter [_pendingAutoTrack] immediately so the
  ///   Detail tracking pill and Tracking sheet reflect auto-tracking right away.
  ///
  /// Phase 1 (background):
  /// - Resolves missing remote IDs (using English <-> Romaji cross-language
  ///   bridging), writes local mappings immediately upon match, and pushes
  ///   initial state to each tracker asynchronously (queuing to the durable
  ///   outbox on offline/transient failure so it syncs later automatically).
  Future<void> _onBookmarkSaved(
    String key, {
    Set<TrackerServiceId>? onlyServices,
  }) async {
    if (!hasAnyConnectedTracker || !_settings.autoTrackOnSave) return;
    final row = _bookmarks?.progressFor(key);
    if (row == null || row.title.isEmpty) return;

    final eligible = <TrackerServiceId>[
      for (final service in TrackerServiceId.values)
        if ((onlyServices == null || onlyServices.contains(service)) &&
            isConnectedTo(service) &&
            _settings.isAutoTrackEnabledFor(service) &&
            !(_mappingsByTracker[service]?.containsKey(key) ?? false))
          service,
    ];
    if (eligible.isEmpty) return;

    final gate = Completer<void>();
    _inFlightAutoTrack[key] = gate;

    // ---- Phase 0: Synchronous local fast-bind + optimistic pending state ----
    final probeEntry = SourceEntry(
      sourceId: row.sourceId,
      key: row.sourceKey,
      title: row.title,
      coverUrl: row.coverUrl,
    );
    final cachedBridge = MangaMetadataService.instance.getCachedTitleBridge(
      title: row.title,
      sourceId: row.sourceId,
      sourceKey: row.sourceKey,
    );
    final cachedAlId = cachedBridge?.anilistId ??
        MangaMetadataService.instance.getCachedAniListIdForEntry(probeEntry);
    final cachedMalId =
        row.malId > 0 ? row.malId : (cachedBridge?.malId ?? 0);

    final immediateAniList = <TrackerMangaMapping>[];
    final immediateSecondary = <(TrackerServiceId, TrackerMangaMapping)>[];
    final servicesToResolve = <TrackerServiceId>[];

    final localProgress = _resolveLocalProgress(row);
    final startDate = _defaultStartDate();

    for (final service in eligible) {
      if (service == TrackerServiceId.anilist &&
          cachedAlId != null &&
          cachedAlId > 0) {
        final status = trackerStatusFromLocalName(row.status) ??
            (localProgress > 0
                ? TrackerStatus.reading
                : TrackerStatus.planToRead);
        final mapping = TrackerMangaMapping(
          tracker: trackerId,
          trackerMangaId: cachedAlId,
          bookmarkKey: key,
          sourceId: row.sourceId,
          sourceKey: row.sourceKey,
          titleSnapshot: cachedBridge?.titleUserPreferred.isNotEmpty == true
              ? cachedBridge!.titleUserPreferred
              : row.title,
          coverUrl: cachedBridge?.coverUrl.isNotEmpty == true
              ? cachedBridge!.coverUrl
              : row.coverUrl,
          statusRaw: anilistStatusFor(status),
          progress: localProgress,
          score100: row.score100.toDouble(),
          startedAt: startDate,
          mediaChapters: cachedBridge?.totalChapters,
          lastPushedProgress: localProgress,
          state: TrackerMappingState.ok,
          lastSyncedAt: DateTime.now(),
        );
        _mappingsByKey[key] = mapping;
        _unmappedKeys.remove(key);
        _clearPendingAutoTrackFor(key, service);
        _pendingSyncMappings.add('${service.id}:$key');
        immediateAniList.add(mapping);
      } else if (service == TrackerServiceId.mal && cachedMalId > 0) {
        final status =
            trackerStatusFromLocalName(row.status) ?? TrackerStatus.reading;
        final titleSnapshot = cachedBridge?.titleRomaji.isNotEmpty == true
            ? cachedBridge!.titleRomaji
            : (cachedBridge?.titleEnglish.isNotEmpty == true
                ? cachedBridge!.titleEnglish
                : row.title);
        final mapping = TrackerMangaMapping(
          tracker: TrackerServiceId.mal.id,
          trackerMangaId: cachedMalId,
          bookmarkKey: key,
          sourceId: row.sourceId,
          sourceKey: row.sourceKey,
          titleSnapshot: titleSnapshot,
          coverUrl: cachedBridge?.coverUrl.isNotEmpty == true
              ? cachedBridge!.coverUrl
              : row.coverUrl,
          statusRaw: anilistStatusFor(status),
          progress: localProgress,
          score100: row.score100.toDouble(),
          startedAt: startDate,
          mediaChapters: cachedBridge?.totalChapters,
          lastPushedProgress: localProgress,
          state: TrackerMappingState.ok,
          lastSyncedAt: DateTime.now(),
        );
        _mappingsByTracker[TrackerServiceId.mal]![key] = mapping;
        _clearPendingAutoTrackFor(key, service);
        _pendingSyncMappings.add('${service.id}:$key');
        immediateSecondary.add((TrackerServiceId.mal, mapping));
      } else {
        _pendingAutoTrack
            .putIfAbsent(key, () => <TrackerServiceId>{})
            .add(service);
        servicesToResolve.add(service);
      }
    }

    // Notify ONCE synchronously so the UI reflects tracking on Frame 0.
    notifyListeners();

    // ---- Phase 1: Persist locally & sync to remote trackers in background ----
    try {
      final tasks = <Future<void>>[];

      // Persist + background-sync immediately bound AniList mappings.
      for (final mapping in immediateAniList) {
        tasks.add(() async {
          try {
            await _repository.saveMapping(uid, mapping);
          } catch (_) {}
          if (_bookmarks?.isBookmarkedKey(key) != true) return;
          unawaited(
            _sync
                .pushEntry(
                  uid: uid,
                  mapping: mapping,
                  status: mapping.status,
                  progress: mapping.progress > 0 ? mapping.progress : null,
                  score100: (_settings.syncRatings && row.score100 > 0)
                      ? row.score100
                      : null,
                  startedAt: mapping.startedAt,
                )
                .catchError((_) => false)
                .whenComplete(() {
              if (_pendingSyncMappings.remove('anilist:$key')) {
                notifyListeners();
              }
            }),
          );
        }());
      }

      // Persist + background-sync immediately bound secondary (MAL) mappings.
      for (final (service, mapping) in immediateSecondary) {
        tasks.add(() async {
          try {
            await _repository.saveMapping(uid, mapping);
          } catch (_) {}
          if (_bookmarks?.isBookmarkedKey(key) != true) return;
          unawaited(
            _pushSecondaryUpdate(
              service: service,
              mapping: mapping,
              status: mapping.status,
              progress: mapping.progress > 0 ? mapping.progress : null,
              score100: (_settings.syncRatings && row.score100 > 0)
                  ? row.score100
                  : null,
              startedAt: mapping.startedAt,
            ).catchError((_) => false).whenComplete(() {
              if (_pendingSyncMappings.remove('${service.id}:$key')) {
                notifyListeners();
              }
            }),
          );
        }());
      }

      // Resolve any remaining services without cached IDs.
      if (servicesToResolve.contains(TrackerServiceId.anilist)) {
        tasks.add(() async {
          var transientFailure = false;
          int? mediaId;
          try {
            mediaId = await _resolveAniListMediaId(
              row.title,
              null,
              sourceId: row.sourceId,
              sourceKey: row.sourceKey,
              rethrowTransientError: true,
            );
          } catch (_) {
            transientFailure = true;
          }
          if (_disposed || _bookmarks?.isBookmarkedKey(key) != true) {
            _clearPendingAutoTrackFor(key, TrackerServiceId.anilist);
            notifyListeners();
            return;
          }
          if (mediaId == null) {
            _pendingAutoTrack[key]?.remove(TrackerServiceId.anilist);
            if (_pendingAutoTrack[key]?.isEmpty ?? false) {
              _pendingAutoTrack.remove(key);
            }
            if (transientFailure) {
              _enqueueOfflineAutoTrack(key, TrackerServiceId.anilist);
            } else {
              _clearPendingAutoTrackFor(key, TrackerServiceId.anilist);
            }
            notifyListeners();
            return;
          }
          _clearPendingAutoTrackFor(key, TrackerServiceId.anilist);
          if (_mappingsByKey.containsKey(key)) {
            notifyListeners();
            return;
          }
          final created = await _trackBookmark(
            key,
            mediaId,
            pushInitial: true,
            awaitRemotePush: false,
          );
          if (created != null) _unmappedKeys.remove(key);
        }());
      }

      for (final service in servicesToResolve) {
        if (service == TrackerServiceId.anilist) continue;
        tasks.add(() async {
          var transientFailure = false;
          TrackerSearchResult? match;
          try {
            match = await _resolveSecondaryAutoTrackMatch(
              service,
              row.title,
              bookmarkKey: key,
              sourceId: row.sourceId,
              sourceKey: row.sourceKey,
              malId: row.malId,
              rethrowTransientError: true,
            );
          } catch (_) {
            transientFailure = true;
          }
          if (_disposed || _bookmarks?.isBookmarkedKey(key) != true) {
            _clearPendingAutoTrackFor(key, service);
            notifyListeners();
            return;
          }
          if (match == null) {
            _pendingAutoTrack[key]?.remove(service);
            if (_pendingAutoTrack[key]?.isEmpty ?? false) {
              _pendingAutoTrack.remove(key);
            }
            if (transientFailure) {
              _enqueueOfflineAutoTrack(key, service);
            } else {
              _clearPendingAutoTrackFor(key, service);
            }
            notifyListeners();
            return;
          }
          _clearPendingAutoTrackFor(key, service);
          if (_mappingsByTracker[service]?.containsKey(key) ?? false) {
            notifyListeners();
            return;
          }
          await bindTrackerToBookmark(
            service: service,
            bookmarkKey: key,
            target: match,
            skipRemoteRead: true,
            awaitRemotePush: false,
          );
        }());
      }

      if (tasks.isNotEmpty) {
        await Future.wait(tasks);
      }
    } finally {
      if (!gate.isCompleted) gate.complete();
      if (identical(_inFlightAutoTrack[key], gate)) {
        _inFlightAutoTrack.remove(key);
      }
    }
  }

  /// Resolves English <-> Romaji title aliases and cross-tracker IDs (`idMal`,
  /// `anilistId`) from L1 caches first, then via AniList public search when
  /// [allowRemote] is true. Never throws.
  Future<TitleAliasLookup?> _resolveTitleBridge(
    String title, {
    String? bookmarkKey,
    String? sourceId,
    String? sourceKey,
    bool allowRemote = true,
  }) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return null;

    // 1. 0ms synchronous L1 cache peek (works even when AniList display
    //    enrichment is disabled).
    final normKey = normalizeMangaTitle(trimmed);
    final memHit = normKey.isEmpty ? null : _titleBridgeCache[normKey];
    if (memHit != null && !memHit.isEmpty) return memHit;

    final cached = MangaMetadataService.instance.getCachedTitleBridge(
      title: trimmed,
      sourceId: sourceId,
      sourceKey: sourceKey,
    );
    if (cached != null && !cached.isEmpty) {
      if (normKey.isNotEmpty) _titleBridgeCache[normKey] = cached;
      return cached;
    }

    // 2. If already linked to AniList on this bookmark, check `al:<id>` cache.
    if (bookmarkKey != null && bookmarkKey.isNotEmpty) {
      final alMapping = _mappingsByKey[bookmarkKey];
      if (alMapping != null && alMapping.trackerMangaId > 0) {
        final byAlId = MangaMetadataService.instance.getCachedTitleBridge(
          title: alMapping.titleSnapshot.isNotEmpty
              ? alMapping.titleSnapshot
              : trimmed,
          sourceId: 'al',
          sourceKey: '${alMapping.trackerMangaId}',
        );
        if (byAlId != null && !byAlId.isEmpty) return byAlId;
      }
    }

    if (!allowRemote) return null;

    // 3. MangaMetadataService alias resolver (respects test overrides).
    try {
      final viaMeta = await MangaMetadataService.instance.resolveTitleAliases(
        trimmed,
        sourceId: sourceId,
        sourceKey: sourceKey,
      );
      if (viaMeta != null && !viaMeta.isEmpty) return viaMeta;
    } catch (_) {}

    // 4. Direct AniList search via this provider's `_api` (gives `idMal` +
    //    Romaji + English + synonyms even if `MangaMetadataService` uses a
    //    different client instance or is disabled).
    if (!_canUseAniListBridge) return null;
    final cleaned = stripEditionTags(trimmed);
    final query = foldTypographicPunctuation(
      cleaned.isNotEmpty ? cleaned : trimmed,
    ).trim();
    if (query.isEmpty) return null;

    final targetCluster = TitleCluster([
      trimmed,
      if (cleaned.isNotEmpty) cleaned,
      ?subtitlePrefixOf(query),
    ]);

    try {
      final richHits = await _api.searchMediaRich(query: query, priority: true);
      final eligibleRich = [
        for (final m in richHits)
          if (m.format.trim().toLowerCase() != 'novel') m,
      ];
      UnifiedMangaMetadata? bestRich;
      var bestRichScore = 0.0;
      UnifiedMangaMetadata? oneShotExactRich;
      for (final m in eligibleRich) {
        final cluster = TitleCluster([
          m.titleEnglish,
          m.titleRomaji,
          m.titleUserPreferred,
          m.titleNative,
          ...m.synonyms,
        ]);
        if (cluster.normalizedMatches(targetCluster)) {
          if (!_isOneShotMediaType(m.format)) {
            bestRich = m;
            bestRichScore = 1.0;
            break;
          }
          oneShotExactRich ??= m;
          continue;
        }
        final score = cluster.fuzzyScoreAgainst(targetCluster);
        if (score > bestRichScore) {
          bestRichScore = score;
          bestRich = m;
        }
      }
      if (bestRichScore < 1.0 && oneShotExactRich != null) {
        bestRich = oneShotExactRich;
        bestRichScore = 1.0;
      }
      if (bestRich != null && bestRichScore >= 0.78) {
        final lookup = TitleAliasLookup(
          anilistId: bestRich.id > 0 ? bestRich.id : null,
          malId: bestRich.malId,
          titleEnglish: bestRich.titleEnglish,
          titleRomaji: bestRich.titleRomaji,
          titleUserPreferred: bestRich.titleUserPreferred,
          synonyms: bestRich.synonyms,
          coverUrl: bestRich.coverUrl,
          totalChapters: bestRich.totalChapters,
        );
        if (normKey.isNotEmpty) _titleBridgeCache[normKey] = lookup;
        return lookup;
      }
    } catch (_) {}

    // Fallback to compact AniList search (also carries idMal + romaji/english).
    try {
      final token = await _tokens.readAniListToken() ?? '';
      final hits = await _api.searchMedia(
        accessToken: token,
        query: query,
        priority: true,
      );
      AniListMedia? best;
      var bestScore = 0.0;
      AniListMedia? oneShotExact;
      for (final m in hits) {
        if (m.format.trim().toUpperCase() == 'NOVEL') continue;
        final cluster = TitleCluster(m.searchableTitles);
        if (cluster.normalizedMatches(targetCluster)) {
          if (!_isOneShotMediaType(m.format)) {
            best = m;
            bestScore = 1.0;
            break;
          }
          oneShotExact ??= m;
          continue;
        }
        final score = cluster.fuzzyScoreAgainst(targetCluster);
        if (score > bestScore) {
          bestScore = score;
          best = m;
        }
      }
      if (bestScore < 1.0 && oneShotExact != null) {
        best = oneShotExact;
        bestScore = 1.0;
      }
      if (best != null && bestScore >= 0.78) {
        final lookup = TitleAliasLookup(
          anilistId: best.id > 0 ? best.id : null,
          malId: best.malId,
          titleEnglish: best.titleEnglish,
          titleRomaji: best.titleRomaji,
          titleUserPreferred: best.titleUserPreferred,
          synonyms: best.synonyms,
          coverUrl: best.coverUrl,
          totalChapters: best.totalChapters,
        );
        if (normKey.isNotEmpty) _titleBridgeCache[normKey] = lookup;
        return lookup;
      }
    } catch (_) {}

    return null;
  }

  static bool _isOneShotMediaType(String? mediaType) {
    final norm = (mediaType ?? '').trim().toLowerCase().replaceAll('_', '');
    return norm == 'oneshot';
  }

  static bool _hasStrongSearchHit(
    Iterable<TrackerSearchResult> hits,
    Iterable<String> queryVariants,
  ) {
    final target = TitleCluster(queryVariants);
    if (target.isEmpty) return false;
    for (final hit in hits) {
      final cluster = TitleCluster([hit.title, ...hit.altTitles]);
      if (cluster.normalizedMatches(target)) return true;
      if (cluster.fuzzyScoreAgainst(target) >= 0.85) return true;
    }
    return false;
  }

  static List<TrackerSearchResult> _rankSearchHits(
    Iterable<TrackerSearchResult> hits,
    Iterable<String> queryVariants, {
    int? preferredRemoteId,
  }) {
    final list = hits.toList(growable: false);
    if (list.length <= 1) return list;
    final target = TitleCluster(queryVariants);
    if (target.isEmpty && preferredRemoteId == null) return list;

    final indexed = <(int, TrackerSearchResult, double)>[];
    for (var i = 0; i < list.length; i++) {
      final hit = list[i];
      double score;
      if (preferredRemoteId != null && hit.remoteId == preferredRemoteId) {
        score = 2.0;
      } else {
        final cluster = TitleCluster([hit.title, ...hit.altTitles]);
        score = cluster.normalizedMatches(target)
            ? (_isOneShotMediaType(hit.mediaType) ? 0.98 : 1.0)
            : cluster.fuzzyScoreAgainst(target);
      }
      indexed.add((i, hit, score));
    }
    indexed.sort((a, b) {
      final cmp = b.$3.compareTo(a.$3);
      return cmp != 0 ? cmp : a.$1.compareTo(b.$1);
    });
    return [for (final item in indexed) item.$2];
  }

  Future<TrackerSearchResult?> _resolveSecondaryAutoTrackMatch(
    TrackerServiceId service,
    String title, {
    String? bookmarkKey,
    String? sourceId,
    String? sourceKey,
    int malId = 0,
    bool rethrowTransientError = false,
  }) async {
    // Fast path 1: explicit bookmark MAL ID.
    if (service == TrackerServiceId.mal && malId > 0) {
      return TrackerSearchResult(
        service: TrackerServiceId.mal,
        remoteId: malId,
        title: title,
      );
    }

    // Fast path 2: cached local metadata / title bridge (`idMal` + Romaji).
    var bridge = await _resolveTitleBridge(
      title,
      bookmarkKey: bookmarkKey,
      sourceId: sourceId,
      sourceKey: sourceKey,
      allowRemote: false,
    );
    if (service == TrackerServiceId.mal &&
        bridge?.malId != null &&
        bridge!.malId! > 0) {
      return TrackerSearchResult(
        service: TrackerServiceId.mal,
        remoteId: bridge.malId!,
        title: bridge.titleRomaji.isNotEmpty
            ? bridge.titleRomaji
            : (bridge.titleEnglish.isNotEmpty ? bridge.titleEnglish : title),
        altTitles: bridge.allTitles,
        coverUrl: bridge.coverUrl,
        totalChapters: bridge.totalChapters,
      );
    }

    // If no local bridge yet, resolve English <-> Romaji (and idMal) BEFORE
    // running narrow MAL text queries so English titles resolve directly to
    // their Romaji MAL entry.
    bridge ??= await _resolveTitleBridge(
      title,
      bookmarkKey: bookmarkKey,
      sourceId: sourceId,
      sourceKey: sourceKey,
      allowRemote: true,
    );
    if (service == TrackerServiceId.mal &&
        bridge?.malId != null &&
        bridge!.malId! > 0) {
      return TrackerSearchResult(
        service: TrackerServiceId.mal,
        remoteId: bridge.malId!,
        title: bridge.titleRomaji.isNotEmpty
            ? bridge.titleRomaji
            : (bridge.titleEnglish.isNotEmpty ? bridge.titleEnglish : title),
        altTitles: bridge.allTitles,
        coverUrl: bridge.coverUrl,
        totalChapters: bridge.totalChapters,
      );
    }

    final candidates = <String>[];
    final seenNorm = <String>{};
    void addCandidate(String? raw) {
      if (raw == null) return;
      final trimmed = foldTypographicPunctuation(raw).trim();
      if (trimmed.isEmpty) return;
      final norm = normalizeMangaTitle(trimmed);
      if (norm.isEmpty || !seenNorm.add(norm)) return;
      candidates.add(trimmed);
    }

    // Prioritize clean title + Romaji/English bridge BEFORE shortened queries
    // so Romaji is never pushed past the query cap!
    final cleanedTitle = stripEditionTags(title);
    addCandidate(cleanedTitle);
    if (bridge != null) {
      if (service == TrackerServiceId.mal) {
        addCandidate(bridge.titleRomaji);
        addCandidate(bridge.titleEnglish);
        addCandidate(bridge.titleUserPreferred);
      } else {
        addCandidate(bridge.titleEnglish);
        addCandidate(bridge.titleRomaji);
        addCandidate(bridge.titleUserPreferred);
      }
      for (final syn in bridge.synonyms) {
        addCandidate(syn);
      }
    }
    addCandidate(title);
    addCandidate(subtitlePrefixOf(cleanedTitle));
    if (bridge != null) {
      addCandidate(subtitlePrefixOf(bridge.titleRomaji));
      addCandidate(subtitlePrefixOf(bridge.titleEnglish));
    }
    addCandidate(leadingSearchPrefix(cleanedTitle.isNotEmpty ? cleanedTitle : title));
    for (final s in shortenedSearchQueries(cleanedTitle.isNotEmpty ? cleanedTitle : title)) {
      addCandidate(s);
    }

    if (candidates.isEmpty) return null;

    var target = TitleCluster(candidates);
    TrackerSearchResult? bestOverall;
    var bestOverallScore = 0.0;
    var runnerUpScore = 0.0;
    Object? lastTransientError;
    var anyCallSucceeded = false;

    Future<TrackerSearchResult?> searchPass(Iterable<String> queries) async {
      for (final query in queries) {
        final folded = foldTypographicPunctuation(query).trim();
        if (folded.isEmpty) continue;
        final List<TrackerSearchResult> results;
        try {
          results = await searchTrackerManga(
            service,
            folded,
            bookmarkKey: bookmarkKey,
            sourceId: sourceId,
            sourceKey: sourceKey,
            useCrossLanguageBridge: false,
          );
          anyCallSucceeded = true;
        } on MalTrackerApiException catch (e) {
          if (_isTransientStatus(e.statusCode)) lastTransientError = e;
          continue;
        } on KitsuTrackerApiException catch (e) {
          if (_isTransientStatus(e.statusCode)) lastTransientError = e;
          continue;
        } on MangaUpdatesTrackerApiException catch (e) {
          if (_isTransientStatus(e.statusCode)) lastTransientError = e;
          continue;
        } catch (e) {
          if (e is TimeoutException || e is IOException) {
            lastTransientError = e;
          }
          continue;
        }
        if (results.isEmpty) continue;
        TrackerSearchResult? oneShotExact;
        for (final hit in results) {
          final cluster = TitleCluster([hit.title, ...hit.altTitles]);
          if (cluster.normalizedMatches(target)) {
            if (!_isOneShotMediaType(hit.mediaType)) return hit;
            oneShotExact ??= hit;
            continue;
          }
          final score = cluster.fuzzyScoreAgainst(target);
          final currentBest = bestOverall;
          if (score > bestOverallScore) {
            if (currentBest != null && currentBest.remoteId != hit.remoteId) {
              runnerUpScore = bestOverallScore;
            }
            bestOverallScore = score;
            bestOverall = hit;
          } else if (currentBest != null &&
              currentBest.remoteId != hit.remoteId &&
              score > runnerUpScore) {
            runnerUpScore = score;
          }
        }
        if (oneShotExact != null) return oneShotExact;
        if (bestOverallScore >= 0.88) break;
      }
      return null;
    }

    final directExact = await searchPass(candidates.take(5));
    if (directExact != null) return directExact;

    // Fallback for MAL: Jikan v4 matches English & synonym titles that MAL v2
    // search misses when AniList also lacked an idMal mapping.
    if (service == TrackerServiceId.mal &&
        bestOverallScore < 0.85 &&
        _canUseJikanBridge) {
      try {
        final jikanHits = await _jikanApi.searchManga(
          query: cleanedTitle.isNotEmpty ? cleanedTitle : title,
        );
        if (jikanHits.isNotEmpty) {
          anyCallSucceeded = true;
          for (final hit in jikanHits) {
            final cluster = TitleCluster([hit.title, ...hit.altTitles]);
            if (cluster.normalizedMatches(target)) return hit;
            final score = cluster.fuzzyScoreAgainst(target);
            final currentBest = bestOverall;
            if (score > bestOverallScore) {
              if (currentBest != null && currentBest.remoteId != hit.remoteId) {
                runnerUpScore = bestOverallScore;
              }
              bestOverallScore = score;
              bestOverall = hit;
            } else if (currentBest != null &&
                currentBest.remoteId != hit.remoteId &&
                score > runnerUpScore) {
              runnerUpScore = score;
            }
          }
        }
      } catch (_) {}
    }

    // Last-resort fallback: fetch source.details() ONLY if direct + bridged
    // lookups didn't find a strong match (avoids stalling every save by 2-6s).
    if (bestOverallScore < 0.85 &&
        sourceId != null &&
        sourceId.isNotEmpty &&
        sourceKey != null &&
        sourceKey.isNotEmpty) {
      final extraQueries = <String>[];
      try {
        final source = _catalog?.sourceFor(sourceId);
        if (source != null) {
          final enriched = await source
              .details(SourceEntry(
                sourceId: sourceId,
                key: sourceKey,
                title: title,
                coverUrl: '',
              ))
              .timeout(const Duration(seconds: 4));
          for (final alt in enriched.altTitles) {
            final before = candidates.length;
            addCandidate(stripEditionTags(alt));
            addCandidate(alt);
            if (candidates.length > before) {
              extraQueries.addAll(candidates.sublist(before));
            }
          }
        }
      } catch (_) {}
      if (extraQueries.isNotEmpty) {
        target = TitleCluster(candidates);
        final altExact = await searchPass(extraQueries.take(2));
        if (altExact != null) return altExact;
      }
    }

    if (bestOverall != null &&
        (bestOverallScore >= 0.85 ||
            (bestOverallScore >= 0.80 &&
                bestOverallScore - runnerUpScore >= 0.05))) {
      return bestOverall;
    }
    if (!anyCallSucceeded && lastTransientError != null && rethrowTransientError) {
      throw lastTransientError!;
    }
    return null;
  }

  Future<bool> _hasMapping(String bookmarkKey) async {
    try {
      final all = await _repository.fetchMappings(uid, trackerId);
      _absorbMappingsFor(TrackerServiceId.anilist, all);
      final found = _mappingsByKey.containsKey(bookmarkKey);
      if (!found) _unmappedKeys.add(bookmarkKey);
      return found;
    } catch (_) {
      return false;
    }
  }

  Future<void> _hydrate() async {
    try {
      await _settings.load();
      for (final service in TrackerServiceId.values) {
        final loaded = await _repository.loadAccount(uid, service.id);
        if (loaded != null &&
            (loaded.trackerId.isEmpty || loaded.trackerId == service.id)) {
          _accounts[service] = loaded;
          KomaImageCaches.prewarmAvatar(loaded.avatarUrl);
        } else {
          _accounts.remove(service);
        }
        final mappings = await _repository.fetchMappings(uid, service.id);
        _absorbMappingsFor(service, mappings, notify: false);
      }
      await _loadQueuedAutoTrack();
      notifyListeners();
      if (isConnected) {
        unawaited(_sync.flushOutbox(uid: uid).catchError((_) {}));
      }
      if (_secondaryServices.any(isConnectedTo)) {
        unawaited(flushSecondaryOutbox().catchError((_) {}));
      }
      if (_queuedOfflineAutoTrack.isNotEmpty) {
        unawaited(flushPendingAutoTrack().catchError((_) {}));
      }
    } catch (_) {/* offline: watchers will fill in */}
  }

  void _absorbMappingsFor(
    TrackerServiceId service,
    List<TrackerMangaMapping> mappings, {
    bool notify = true,
  }) {
    final target = _mappingsByTracker[service]!;
    target.clear();
    final repaired = <TrackerMangaMapping>[];
    for (final m in mappings) {
      if (!m.hasBookmark) continue;
      final legacy = legacyKeyForSource(m.sourceId, m.sourceKey);
      final canonical = canonicalKeyForSource(
        m.sourceId,
        m.sourceKey,
        fallback: m.bookmarkKey,
      );
      final needsRepair =
          legacy.isNotEmpty && m.bookmarkKey == legacy && canonical != legacy;
      final mapping = needsRepair ? m.copyWith(bookmarkKey: canonical) : m;
      if (needsRepair) repaired.add(mapping);
      target[mapping.bookmarkKey] = mapping;
      if (service == TrackerServiceId.anilist) {
        _unmappedKeys.remove(mapping.bookmarkKey);
      }
    }
    if (repaired.isNotEmpty) {
      unawaited(_persistRepairedMappings(repaired));
    }
    if (notify) {
      notifyListeners();
    }
  }

  Future<void> _persistRepairedMappings(
    List<TrackerMangaMapping> mappings,
  ) async {
    final repo = _repository;
    if (repo is LocalTrackerRepository) {
      try {
        await repo.saveMappingsBatch(uid, mappings);
      } catch (_) {}
      return;
    }
    for (final mapping in mappings) {
      try {
        await repo.saveMapping(uid, mapping);
      } catch (_) {}
    }
  }

  void stopListening() {
    for (final sub in _accountSubs) {
      unawaited(sub.cancel());
    }
    for (final sub in _mappingSubs) {
      unawaited(sub.cancel());
    }
    _accountSubs.clear();
    _mappingSubs.clear();
    unawaited(_eventSub?.cancel());
    unawaited(_savedSub?.cancel());
    _eventSub = null;
    _savedSub = null;
    _listening = false;
  }

  void reset() {
    stopListening();
    _accounts.clear();
    _lastReports.clear();
    _serviceErrors.clear();
    _syncingServices.clear();
    _pendingAutoTrack.clear();
    _queuedOfflineAutoTrack.clear();
    _pendingSyncMappings.clear();
    _titleBridgeCache.clear();
    lastError = null;
    for (final map in _mappingsByTracker.values) {
      map.clear();
    }
    _unmappedKeys.clear();
    _availability.clear();
    notifyListeners();
  }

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
    for (final sub in _accountSubs) {
      unawaited(sub.cancel());
    }
    for (final sub in _mappingSubs) {
      unawaited(sub.cancel());
    }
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

  /// Completes AniList login.
  ///
  /// When [isImplicitToken] is true, or when neither [clientSecret] nor
  /// build-time `ANILIST_CLIENT_SECRET` is configured, treats [tokenOrCode]
  /// directly as a zero-secret Implicit Grant `access_token`. Otherwise
  /// performs the legacy authorization-code exchange.
  Future<bool> completeConnect(
    String tokenOrCode, {
    String? clientSecret,
    bool isImplicitToken = false,
  }) async {
    lastError = null;
    final secret = clientSecret ?? anilistClientSecret;
    try {
      final String accessToken;
      if (!isImplicitToken && secret.isNotEmpty) {
        accessToken = await _api.exchangeAuthorizationCode(
          code: tokenOrCode,
          clientSecret: secret,
        );
      } else {
        accessToken = tokenOrCode.trim();
        if (accessToken.isEmpty) {
          lastError = 'AniList login returned no access token.';
          notifyListeners();
          return false;
        }
      }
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

  /// Completes zero-secret MyAnimeList OAuth2 PKCE sign-in.
  Future<bool> connectMal({
    required String code,
    required String codeVerifier,
    String? clientId,
  }) async {
    lastError = null;
    try {
      final bundle = await _malApi.exchangeCode(
        code: code,
        codeVerifier: codeVerifier,
        clientId: clientId,
      );
      final viewer = await _malApi.fetchViewer(bundle.accessToken);
      await _tokens.writeToken(TrackerServiceId.mal.id, bundle.accessToken);
      if (bundle.refreshToken.isNotEmpty) {
        await _tokens.writeRefreshToken(
          TrackerServiceId.mal.id,
          bundle.refreshToken,
        );
      }
      final acct = TrackerAccount(
        trackerId: TrackerServiceId.mal.id,
        username: viewer.username,
        trackerUserId: viewer.id,
        avatarUrl: viewer.avatarUrl,
        connectedAt: DateTime.now(),
        connectionState: TrackerConnectionState.connected,
      );
      _accounts[TrackerServiceId.mal] = acct;
      _serviceErrors.remove(TrackerServiceId.mal);
      await _repository.saveAccount(uid, acct);
      notifyListeners();
      unawaited(syncService(TrackerServiceId.mal));
      return true;
    } on MalTrackerApiException catch (e) {
      lastError = e.message;
      notifyListeners();
      return false;
    }
  }

  /// Completes zero-secret Kitsu login via OAuth2 Password Grant.
  ///
  /// The password is never stored; only returned bearer tokens persist.
  Future<bool> connectKitsu({
    required String username,
    required String password,
  }) async {
    lastError = null;
    try {
      final bundle = await _kitsuApi.login(
        username: username,
        password: password,
      );
      final viewer = await _kitsuApi.fetchViewer(bundle.accessToken);
      await _tokens.writeToken(TrackerServiceId.kitsu.id, bundle.accessToken);
      if (bundle.refreshToken.isNotEmpty) {
        await _tokens.writeRefreshToken(
          TrackerServiceId.kitsu.id,
          bundle.refreshToken,
        );
      }
      final acct = TrackerAccount(
        trackerId: TrackerServiceId.kitsu.id,
        username: viewer.username,
        trackerUserId: int.tryParse(viewer.id) ?? 0,
        avatarUrl: viewer.avatarUrl,
        connectedAt: DateTime.now(),
        connectionState: TrackerConnectionState.connected,
      );
      _accounts[TrackerServiceId.kitsu] = acct;
      _serviceErrors.remove(TrackerServiceId.kitsu);
      await _repository.saveAccount(uid, acct);
      notifyListeners();
      unawaited(syncService(TrackerServiceId.kitsu));
      return true;
    } on KitsuTrackerApiException catch (e) {
      lastError = e.message;
      notifyListeners();
      return false;
    }
  }

  /// Completes zero-secret MangaUpdates login via API v1 session login.
  ///
  /// The password is never stored; only the returned session token persists.
  Future<bool> connectMangaUpdates({
    required String username,
    required String password,
  }) async {
    lastError = null;
    try {
      final session = await _muApi.login(
        username: username,
        password: password,
      );
      final viewer = await _muApi.fetchProfile(session.sessionToken);
      await _tokens.writeToken(
        TrackerServiceId.mangaupdates.id,
        session.sessionToken,
      );
      final acct = TrackerAccount(
        trackerId: TrackerServiceId.mangaupdates.id,
        username: viewer.username.isNotEmpty ? viewer.username : username.trim(),
        trackerUserId: viewer.id > 0 ? viewer.id : session.uid,
        avatarUrl: viewer.avatarUrl,
        connectedAt: DateTime.now(),
        connectionState: TrackerConnectionState.connected,
      );
      _accounts[TrackerServiceId.mangaupdates] = acct;
      _serviceErrors.remove(TrackerServiceId.mangaupdates);
      await _repository.saveAccount(uid, acct);
      notifyListeners();
      unawaited(syncService(TrackerServiceId.mangaupdates));
      return true;
    } on MangaUpdatesTrackerApiException catch (e) {
      lastError = e.message;
      notifyListeners();
      return false;
    }
  }

  Future<void> disconnectService(TrackerServiceId service) async {
    await _tokens.clearTrackerTokens(service.id);
    if (service == TrackerServiceId.anilist) {
      await _sync.clearOutbox();
    }
    _lastReports.remove(service);
    _serviceErrors.remove(service);
    _positionAttempts.removeWhere((k) => k.startsWith('${service.id}:'));
    _pendingSyncMappings.removeWhere((k) => k.startsWith('${service.id}:'));
    for (final set in _pendingAutoTrack.values) {
      set.remove(service);
    }
    _pendingAutoTrack.removeWhere((_, v) => v.isEmpty);
    var queuedChanged = false;
    for (final set in _queuedOfflineAutoTrack.values) {
      if (set.remove(service)) queuedChanged = true;
    }
    _queuedOfflineAutoTrack.removeWhere((_, v) => v.isEmpty);
    if (queuedChanged) unawaited(_persistQueuedAutoTrack());
    try {
      await _repository.deleteAccount(uid, service.id);
    } catch (_) {}
    _accounts.remove(service);
    lastError = null;
    notifyListeners();
  }

  Future<void> disconnect() => disconnectService(TrackerServiceId.anilist);

  // ---- sync ----

  /// Syncs every connected tracker (AniList, MyAnimeList, Kitsu, MangaUpdates)
  /// with independent error isolation per service.
  Future<void> syncNow() async {
    final inFlight = _inFlightSync;
    if (inFlight != null) return inFlight;
    final services = connectedTrackers;
    if (services.isEmpty) return;
    _inFlightSync = Future.wait([
      for (final s in services) syncService(s),
    ]);
    try {
      await _inFlightSync;
    } finally {
      _inFlightSync = null;
    }
  }

  /// Syncs one tracker service ([service]): flushes its outbox, pulls its
  /// remote manga library, reconciles progress/status/ratings bidirectionally,
  /// updates `lastSyncAt`, and publishes a per-service [SyncReport].
  Future<void> syncService(TrackerServiceId service) async {
    final inFlight = _inFlightServiceSyncs[service];
    if (inFlight != null) return inFlight;
    final future = service == TrackerServiceId.anilist
        ? _runAniListSyncCycle()
        : _runSecondarySyncCycle(service);
    _inFlightServiceSyncs[service] = future;
    try {
      await future;
    } finally {
      if (identical(_inFlightServiceSyncs[service], future)) {
        unawaited(_inFlightServiceSyncs.remove(service));
      }
    }
  }

  Future<void> _runAniListSyncCycle() async {
    final bookmarks = _bookmarks;
    final catalog = _catalog;
    if (!isConnected || bookmarks == null || catalog == null) return;
    _syncingServices.add(TrackerServiceId.anilist);
    _serviceErrors.remove(TrackerServiceId.anilist);
    lastError = null;
    notifyListeners();
    try {
      // Cancel background metadata prefetches so interactive Sync Now does not
      // compete for AniList's 30 req/min rate-limit budget.
      MangaMetadataService.instance.cancelPrefetch();
      await _sync
          .flushOutbox(
            uid: uid,
            failFastOnRateLimit: true,
            maxItems: 10,
          )
          .catchError((_) {});
      if (_queuedOfflineAutoTrack.isNotEmpty) {
        await flushPendingAutoTrack().catchError((_) {});
      }
      final previousAvatarUrl = _account?.avatarUrl ?? '';
      final report = await _sync.pullAndReconcile(
        uid: uid,
        savedBookmarks: bookmarks.all,
        orderedSources: catalog.orderedSources,
        refreshProfile: true,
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
      _lastReports[TrackerServiceId.anilist] = report;
      final refreshedAccount =
          await _repository.loadAccount(uid, TrackerServiceId.anilist.id);
      if (refreshedAccount != null) {
        _accounts[TrackerServiceId.anilist] = refreshedAccount;
        if (refreshedAccount.avatarUrl.isNotEmpty) {
          if (previousAvatarUrl.isNotEmpty &&
              previousAvatarUrl != refreshedAccount.avatarUrl) {
            KomaImageCaches.invalidateAvatar(previousAvatarUrl);
          }
          KomaImageCaches.invalidateAvatar(refreshedAccount.avatarUrl);
          KomaImageCaches.prewarmAvatar(refreshedAccount.avatarUrl);
        }
      }
      try {
        _absorbMappingsFor(
          TrackerServiceId.anilist,
          await _repository.fetchMappings(uid, trackerId),
        );
      } catch (_) {}
    } on AniListAuthException {
      await _markReconnectNeeded(
        TrackerServiceId.anilist,
        'AniList session expired - please reconnect.',
      );
    } catch (e) {
      final msg = e.toString();
      _serviceErrors[TrackerServiceId.anilist] = msg;
      lastError = msg;
    } finally {
      _syncingServices.remove(TrackerServiceId.anilist);
      notifyListeners();
    }
  }

  Future<void> _runSecondarySyncCycle(TrackerServiceId service) async {
    final bookmarks = _bookmarks;
    final catalog = _catalog;
    if (!isConnectedTo(service) || bookmarks == null || catalog == null) return;
    final account = _accounts[service];
    if (account == null) return;

    _syncingServices.add(service);
    _serviceErrors.remove(service);
    notifyListeners();
    try {
      await flushSecondaryOutbox().catchError((_) {});
      if (_queuedOfflineAutoTrack.isNotEmpty) {
        await flushPendingAutoTrack().catchError((_) {});
      }
      final entries = await _fetchSecondaryLibrary(service);
      if (entries == null) {
        // Token wrapper already transitioned the account to reconnectNeeded.
        return;
      }

      final byMediaId = {for (final e in entries) e.media.id: e};
      final bookmarkByKey = {for (final b in bookmarks.all) b.key: b};
      final syncedTitles = <String>{
        for (final e in entries)
          if (e.media.titleUserPreferred.isNotEmpty)
            e.media.titleUserPreferred,
      };

      final mappings = await _repository.fetchMappings(uid, service.id);
      final knownIds = {for (final m in mappings) m.trackerMangaId};

      final errors = <String>[];
      final pendingPositions =
          <(TrackerMangaMapping, int, DateTime)>[];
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
          mappingsToSave
              .add(mapping.copyWith(state: TrackerMappingState.orphaned));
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
          syncStatus: _settings.syncStatus,
        );

        final adoptedScore =
            _settings.syncRatings ? rec.applyRemote.score100 : mapping.score100;
        final resolvedRemoteEntryId = service == TrackerServiceId.kitsu &&
                entry.id > 0 &&
                mapping.remoteEntryId.isEmpty
            ? '${entry.id}'
            : (service == TrackerServiceId.mangaupdates &&
                    mapping.remoteEntryId.isEmpty
                ? 'exists'
                : mapping.remoteEntryId);

        final changed = adoptedScore != mapping.score100 ||
            rec.applyRemote.progress != mapping.progress ||
            rec.applyRemote.statusRaw != mapping.statusRaw ||
            entry.media.titleUserPreferred != mapping.titleSnapshot ||
            entry.media.totalChapters != mapping.mediaChapters ||
            resolvedRemoteEntryId != mapping.remoteEntryId;

        var next = mapping.copyWith(
          titleSnapshot: entry.media.titleUserPreferred.isNotEmpty
              ? entry.media.titleUserPreferred
              : mapping.titleSnapshot,
          coverUrl: entry.media.coverUrl.isNotEmpty
              ? entry.media.coverUrl
              : mapping.coverUrl,
          progress: rec.applyRemote.progress,
          progressVolumes: rec.applyRemote.progressVolumes,
          statusRaw: rec.applyRemote.statusRaw,
          score100: adoptedScore,
          notes: entry.notes.isNotEmpty ? entry.notes : mapping.notes,
          remoteEntryId: resolvedRemoteEntryId,
          startedAt: entry.startedAt ?? mapping.startedAt,
          completedAt: entry.completedAt ?? mapping.completedAt,
          remoteUpdatedAt: entry.remoteUpdatedAt,
          clearMediaChapters: entry.media.totalChapters == null,
          mediaChapters: entry.media.totalChapters,
          lastSyncedAt: DateTime.now(),
          state: TrackerMappingState.ok,
          errorMessage: '',
        );

        TrackerStatus? localStatus;
        if (_settings.syncStatus &&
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
        if (_settings.syncRatings &&
            bookmark != null &&
            bookmark.score100 > 0 &&
            bookmark.score100 != mapping.score100.round() &&
            bookmark.score100 != entry.score100.round()) {
          localScore = bookmark.score100;
          next = next.copyWith(score100: localScore.toDouble());
        }
        final pushProgress =
            _settings.autoSyncProgress ? rec.pushProgress : null;
        if (pushProgress != null || localStatus != null || localScore != null) {
          pendingPushes.add((next, pushProgress, localStatus, localScore));
        }

        if (bookmark != null &&
            entry.progress > localProgress &&
            entry.progress > 0) {
          mappingsToSave.add(next);
          if (changed || mapping.state != TrackerMappingState.ok) {
            updated++;
            updatedTitles.add(next.titleSnapshot);
          }
          pendingPositions.add((
            next,
            entry.progress,
            mapping.lastSyncedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
          ));
        } else if (changed || mapping.state != TrackerMappingState.ok) {
          mappingsToSave.add(next);
          updated++;
          updatedTitles.add(next.titleSnapshot);
        }

        if (_settings.syncStatus &&
            bookmark != null &&
            bookmark.status != trackerStatusFor(next.statusRaw).name) {
          await bookmarks.setStatus(
            key: bookmark.key,
            status: trackerStatusFor(next.statusRaw).name,
          );
        }
        if (_settings.syncRatings &&
            bookmark != null &&
            next.score100 > 0 &&
            bookmark.score100 != next.score100.round()) {
          await bookmarks.setRating(
            key: bookmark.key,
            score100: next.score100.round(),
          );
        }
      }

      if (mappingsToSave.isNotEmpty) {
        final repo = _repository;
        if (repo is LocalTrackerRepository) {
          await repo.saveMappingsBatch(uid, mappingsToSave);
        } else {
          for (final m in mappingsToSave) {
            await repo.saveMapping(uid, m);
          }
        }
      }

      for (final (mapping, progress, status, scoreRaw) in pendingPushes) {
        final ok = await _pushSecondaryUpdate(
          service: service,
          mapping: mapping,
          progress: progress,
          status: status,
          score100: scoreRaw,
        ).catchError((_) => false);
        if (!ok) break;
      }

      pendingPositions.sort((a, b) => a.$3.compareTo(b.$3));
      final secondaryQueue = pendingPositions
          .take(SyncEngine.maxPositionFetchesPerPull)
          .toList(growable: false);
      const posConcurrency = 4;
      const posTimeout = Duration(seconds: 6);
      for (var i = 0; i < secondaryQueue.length; i += posConcurrency) {
        final slice = secondaryQueue.sublist(
          i,
          (i + posConcurrency).clamp(0, secondaryQueue.length),
        );
        final resolved = await Future.wait(
          slice.map((item) async {
            final (mapping, _, _) = item;
            final src = catalog.sourceFor(mapping.sourceId);
            if (src == null) return (item, null, null);
            try {
              final chapters = await src
                  .chapters(SourceEntry(
                    sourceId: mapping.sourceId,
                    key: mapping.sourceKey,
                    title: mapping.titleSnapshot,
                    coverUrl: mapping.coverUrl,
                  ))
                  .timeout(posTimeout);
              return (item, chapters, null);
            } catch (e) {
              return (item, null, e);
            }
          }),
        );
        for (final (item, chapters, err) in resolved) {
          final (mapping, target, _) = item;
          if (err != null) {
            errors.add('${mapping.titleSnapshot}: position resolve failed ($err)');
            continue;
          }
          if (chapters == null) continue;
          final index =
              resolveChapterIndexByNumber(chapters, target.toDouble());
          if (index == null) continue;
          await bookmarks.applyTrackerPosition(
            key: mapping.bookmarkKey,
            chapterId: chapters[index].id,
            chapterLabel: chapters[index].label,
            chapterIndex: index,
          );
          positionsApplied++;
          updated++;
          if (mapping.titleSnapshot.isNotEmpty) {
            updatedTitles.add(mapping.titleSnapshot);
          }
        }
      }

      final unmatched = [
        for (final e in entries)
          if (!knownIds.contains(e.media.id)) e,
      ];
      if (_settings.autoImportNew) {
        final preferred = _settings.preferredSourceId.isNotEmpty
            ? _settings.preferredSourceId
            : (catalog.orderedSources.isNotEmpty
                ? catalog.orderedSources.first.id
                : '');
        for (final entry in unmatched.take(SyncEngine.maxAutoImportsPerPull)) {
          try {
            final matches = await matchAcrossSources(
              media: entry.media,
              orderedSources: catalog.orderedSources,
              service: service,
            ).timeout(const Duration(seconds: 6));
            final chosen = bestImportCandidate(matches, preferred);
            if (chosen != null) {
              await importMedia(
                entry: entry,
                chosen: chosen,
                service: service,
              );
            }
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
      _lastReports[service] = report;

      // Refresh username & profile picture from the remote tracker on every
      // sync so profile renames and new avatars show up automatically without
      // disconnecting and reconnecting.
      var resolvedUsername = account.username;
      var resolvedAvatarUrl = account.avatarUrl;
      final previousAvatarUrl = account.avatarUrl;
      try {
        switch (service) {
          case TrackerServiceId.mal:
            final viewer = await _withMalToken((t) => _malApi.fetchViewer(t));
            if (viewer != null) {
              if (viewer.username.isNotEmpty) {
                resolvedUsername = viewer.username;
              }
              if (viewer.avatarUrl.isNotEmpty) {
                resolvedAvatarUrl = viewer.avatarUrl;
              }
            }
            if (_malApiOverride == null && resolvedUsername.isNotEmpty) {
              final freshAvatar =
                  await _malApi.fetchPublicAvatar(resolvedUsername);
              if (freshAvatar.isNotEmpty) {
                resolvedAvatarUrl = freshAvatar;
              }
            }
          case TrackerServiceId.kitsu:
            final viewer = await _withKitsuToken((t) => _kitsuApi.fetchViewer(t));
            if (viewer != null) {
              if (viewer.username.isNotEmpty) {
                resolvedUsername = viewer.username;
              }
              if (viewer.avatarUrl.isNotEmpty) {
                resolvedAvatarUrl = viewer.avatarUrl;
              }
            }
          case TrackerServiceId.mangaupdates:
            final viewer = await _withMuToken((t) => _muApi.fetchProfile(t));
            if (viewer != null) {
              if (viewer.username.isNotEmpty) {
                resolvedUsername = viewer.username;
              }
              if (viewer.avatarUrl.isNotEmpty) {
                resolvedAvatarUrl = viewer.avatarUrl;
              }
            }
          case TrackerServiceId.anilist:
            break;
        }
      } catch (_) {
        // Best-effort profile refresh; never fail a completed sync.
      }

      if (previousAvatarUrl.isNotEmpty &&
          previousAvatarUrl != resolvedAvatarUrl) {
        KomaImageCaches.invalidateAvatar(previousAvatarUrl);
      }
      if (resolvedAvatarUrl.isNotEmpty) {
        KomaImageCaches.invalidateAvatar(resolvedAvatarUrl);
        KomaImageCaches.prewarmAvatar(resolvedAvatarUrl);
      }

      final updatedAccount = account.copyWith(
        username: resolvedUsername,
        avatarUrl: resolvedAvatarUrl,
        lastSyncAt: DateTime.now(),
        lastSyncSummary: SyncSummary(
          syncedCount: report.syncedCount,
          updatedCount: report.updatedCount,
          unmatchedCount: report.unmatchedCount,
          orphanedCount: report.orphanedCount,
          errors: report.errors,
        ),
        connectionState: TrackerConnectionState.connected,
      );
      _accounts[service] = updatedAccount;
      await _repository.saveAccount(uid, updatedAccount);

      try {
        _absorbMappingsFor(
          service,
          await _repository.fetchMappings(uid, service.id),
        );
      } catch (_) {}
    } catch (e) {
      final msg = e.toString();
      _serviceErrors[service] = msg;
      lastError = msg;
    } finally {
      _syncingServices.remove(service);
      notifyListeners();
    }
  }

  Future<List<AniListMediaListEntry>?> _fetchSecondaryLibrary(
    TrackerServiceId service,
  ) async {
    switch (service) {
      case TrackerServiceId.mal:
        return _withMalToken(
          (token) => _malApi.fetchLibrary(accessToken: token),
        );
      case TrackerServiceId.kitsu:
        final kitsuUid = _accounts[TrackerServiceId.kitsu]?.trackerUserId ?? 0;
        if (kitsuUid <= 0) return const [];
        return _withKitsuToken(
          (token) => _kitsuApi.fetchLibrary(
            accessToken: token,
            userId: '$kitsuUid',
          ),
        );
      case TrackerServiceId.mangaupdates:
        return _withMuToken(
          (token) => _muApi.fetchLibrary(sessionToken: token),
        );
      case TrackerServiceId.anilist:
        return fetchLibraryEntries(service: TrackerServiceId.anilist);
    }
  }

  Future<void> maybeSyncOnStartup() async {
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
    final now = DateTime.now();
    final dueServices = <TrackerServiceId>[
      for (final service in connectedTrackers)
        if (_accounts[service]?.lastSyncAt == null ||
            now.difference(_accounts[service]!.lastSyncAt!) >= window)
          service,
    ];
    if (dueServices.isEmpty) return;
    await Future.wait([
      for (final service in dueServices) syncService(service),
    ]);
  }

  // ---- per-manga multi-tracker management ----

  static const List<TrackerServiceId> _secondaryServices = [
    TrackerServiceId.mal,
    TrackerServiceId.kitsu,
    TrackerServiceId.mangaupdates,
  ];

  Future<List<TrackerSearchResult>> searchTrackerManga(
    TrackerServiceId service,
    String query, {
    String? bookmarkKey,
    String? sourceId,
    String? sourceKey,
    bool useCrossLanguageBridge = true,
  }) async {
    final clean = query.trim();
    if (clean.isEmpty) return const [];
    switch (service) {
      case TrackerServiceId.anilist:
        final token = await _tokens.readAniListToken() ?? '';
        final folded = foldTypographicPunctuation(clean);
        final hits = await _api.searchMedia(accessToken: token, query: folded);
        final mapped = [
          for (final m in hits)
            if (m.format.trim().toUpperCase() != 'NOVEL')
              TrackerSearchResult(
                service: TrackerServiceId.anilist,
                remoteId: m.id,
                title: m.titleUserPreferred.isNotEmpty
                    ? m.titleUserPreferred
                    : (m.titleEnglish.isNotEmpty
                        ? m.titleEnglish
                        : m.titleRomaji),
                altTitles: m.searchableTitles,
                coverUrl: m.coverUrl,
                totalChapters: m.totalChapters,
                mediaType: m.format.isNotEmpty ? m.format.toLowerCase() : null,
              ),
        ];
        return _rankSearchHits(mapped, [clean, stripEditionTags(clean)]);
      case TrackerServiceId.mal:
        return _searchMalWithRomajiBridge(
          clean,
          bookmarkKey: bookmarkKey,
          sourceId: sourceId,
          sourceKey: sourceKey,
          useCrossLanguageBridge: useCrossLanguageBridge,
        );
      case TrackerServiceId.kitsu:
        final hits = await _kitsuApi.searchManga(query: clean);
        if (!useCrossLanguageBridge) return hits;
        return _enrichSecondarySearchWithBridge(
          service: TrackerServiceId.kitsu,
          query: clean,
          initialHits: hits,
          searchFn: (q) => _kitsuApi.searchManga(query: q),
          bookmarkKey: bookmarkKey,
          sourceId: sourceId,
          sourceKey: sourceKey,
        );
      case TrackerServiceId.mangaupdates:
        final hits = await _muApi.searchManga(query: clean);
        if (!useCrossLanguageBridge) return hits;
        return _enrichSecondarySearchWithBridge(
          service: TrackerServiceId.mangaupdates,
          query: clean,
          initialHits: hits,
          searchFn: (q) => _muApi.searchManga(query: q),
          bookmarkKey: bookmarkKey,
          sourceId: sourceId,
          sourceKey: sourceKey,
        );
    }
  }

  /// Searches MAL API v2 and automatically bridges English <-> Romaji titles
  /// (via cached metadata, AniList `idMal`/Romaji cross-walk, subtitle prefix,
  /// and Jikan v4 fallback) whenever direct MAL text search returns empty or
  /// weak hits.
  Future<List<TrackerSearchResult>> _searchMalWithRomajiBridge(
    String clean, {
    String? bookmarkKey,
    String? sourceId,
    String? sourceKey,
    bool useCrossLanguageBridge = true,
  }) async {
    final stripped = stripEditionTags(clean);
    final effectiveQuery = stripped.isNotEmpty ? stripped : clean;
    final byId = <int, TrackerSearchResult>{};
    final triedQueries = <String>{};

    void absorb(Iterable<TrackerSearchResult> list) {
      for (final hit in list) {
        final existing = byId[hit.remoteId];
        if (existing == null) {
          byId[hit.remoteId] = hit;
        } else if (hit.altTitles.isNotEmpty) {
          final mergedAlts = <String>{
            ...existing.altTitles,
            ...hit.altTitles,
          }.toList(growable: false);
          byId[hit.remoteId] = TrackerSearchResult(
            service: existing.service,
            remoteId: existing.remoteId,
            title: existing.title,
            altTitles: mergedAlts,
            coverUrl:
                existing.coverUrl.isNotEmpty ? existing.coverUrl : hit.coverUrl,
            totalChapters: existing.totalChapters ?? hit.totalChapters,
            mediaType: existing.mediaType ?? hit.mediaType,
            status: existing.status ?? hit.status,
          );
        }
      }
    }

    Future<void> runMalQuery(String q) async {
      final sanitized = MalTrackerApiClient.sanitizeSearchQuery(q);
      if (sanitized.length < 3) return;
      if (!triedQueries.add(sanitized.toLowerCase())) return;
      final hits = await _withMalToken(
        (token) => _malApi.searchManga(accessToken: token, query: sanitized),
      );
      if (hits != null && hits.isNotEmpty) {
        absorb(hits);
      }
    }

    // 1. Primary MAL v2 query (edition-stripped first if caller passed raw tags).
    await runMalQuery(effectiveQuery);
    if (effectiveQuery != clean && byId.isEmpty) {
      await runMalQuery(clean);
    }

    if (!useCrossLanguageBridge) {
      return byId.values.toList(growable: false);
    }

    final targetVariants = <String>[
      clean,
      if (effectiveQuery != clean) effectiveQuery,
    ];

    final row = (bookmarkKey != null && bookmarkKey.isNotEmpty)
        ? _bookmarks?.progressFor(bookmarkKey)
        : null;
    final effSourceId = sourceId ?? row?.sourceId;
    final effSourceKey = sourceKey ?? row?.sourceKey;
    final queryMatchesRow = row == null ||
        TitleCluster([row.title]).normalizedMatches(TitleCluster([clean])) ||
        TitleCluster([row.title]).fuzzyScoreAgainst(TitleCluster([clean])) >=
            0.75;

    // 2. Always peek 0ms cached bridge so Romaji/English alt titles help
    //    detect whether MAL v2 already returned the right comic.
    var bridge = await _resolveTitleBridge(
      effectiveQuery,
      bookmarkKey: queryMatchesRow ? bookmarkKey : null,
      sourceId: queryMatchesRow ? effSourceId : null,
      sourceKey: queryMatchesRow ? effSourceKey : null,
      allowRemote: false,
    );
    if (bridge != null) {
      targetVariants.addAll(bridge.allTitles);
    }

    int? preferredMalId;
    if (queryMatchesRow && row != null && row.malId > 0) {
      preferredMalId = row.malId;
    } else if (bridge?.malId != null && bridge!.malId! > 0) {
      preferredMalId = bridge.malId;
    }

    final hasStrong = _hasStrongSearchHit(byId.values, targetVariants);
    if (!hasStrong) {
      // 3. Resolve cross-language English <-> Romaji bridge via AniList.
      bridge ??= await _resolveTitleBridge(
        effectiveQuery,
        bookmarkKey: queryMatchesRow ? bookmarkKey : null,
        sourceId: queryMatchesRow ? effSourceId : null,
        sourceKey: queryMatchesRow ? effSourceKey : null,
        allowRemote: true,
      );
      if (bridge != null) {
        targetVariants.addAll(bridge.allTitles);
        if (preferredMalId == null &&
            bridge.malId != null &&
            bridge.malId! > 0) {
          preferredMalId = bridge.malId;
        }
      }

      // 4. Direct MAL ID lookup when bridge/bookmark gave an exact idMal.
      if (preferredMalId != null &&
          preferredMalId > 0 &&
          !byId.containsKey(preferredMalId)) {
        try {
          final exactHit = await _withMalToken(
            (token) => _malApi.fetchMangaById(
              accessToken: token,
              mangaId: preferredMalId!,
            ),
          );
          if (exactHit != null) {
            final extraAlts = <String>[
              ...exactHit.altTitles,
              if (bridge != null)
                for (final t in bridge.allTitles)
                  if (t.toLowerCase() != exactHit.title.toLowerCase() &&
                      !exactHit.altTitles
                          .any((a) => a.toLowerCase() == t.toLowerCase()))
                    t,
            ];
            absorb([
              TrackerSearchResult(
                service: TrackerServiceId.mal,
                remoteId: exactHit.remoteId,
                title: exactHit.title,
                altTitles: extraAlts,
                coverUrl: exactHit.coverUrl.isNotEmpty
                    ? exactHit.coverUrl
                    : (bridge?.coverUrl ?? ''),
                totalChapters:
                    exactHit.totalChapters ?? bridge?.totalChapters,
                mediaType: exactHit.mediaType,
                status: exactHit.status,
              ),
            ]);
          } else if (bridge != null && bridge.allTitles.isNotEmpty) {
            final primary = bridge.titleRomaji.isNotEmpty
                ? bridge.titleRomaji
                : bridge.allTitles.first;
            absorb([
              TrackerSearchResult(
                service: TrackerServiceId.mal,
                remoteId: preferredMalId,
                title: primary,
                altTitles: bridge.allTitles
                    .where((t) => t.toLowerCase() != primary.toLowerCase())
                    .toList(growable: false),
                coverUrl: bridge.coverUrl,
                totalChapters: bridge.totalChapters,
              ),
            ]);
          }
        } catch (_) {}
      }

      // 5. Search MAL v2 with Romaji / alternate official titles (Romaji
      //    first since MAL indexes canonical entries in Romaji; prefer clean
      //    subtitle prefix first for >50-char light-novel titles).
      if (bridge != null && !_hasStrongSearchHit(byId.values, targetVariants)) {
        final cleanedRomaji = stripEditionTags(bridge.titleRomaji);
        final cleanedPreferred = stripEditionTags(bridge.titleUserPreferred);
        final cleanedEnglish = stripEditionTags(bridge.titleEnglish);
        final romajiPrefix = subtitlePrefixOf(cleanedRomaji);
        final altQueries = <String>[
          if (romajiPrefix != null && cleanedRomaji.length > 50) romajiPrefix,
          if (cleanedRomaji.isNotEmpty) cleanedRomaji,
          ?romajiPrefix,
          ?leadingSearchPrefix(cleanedRomaji),
          if (cleanedPreferred.isNotEmpty) cleanedPreferred,
          if (cleanedEnglish.isNotEmpty) cleanedEnglish,
        ];
        var ran = 0;
        for (final alt in altQueries) {
          if (ran >= 3) break;
          final sanitized = MalTrackerApiClient.sanitizeSearchQuery(alt);
          if (sanitized.length < 3 ||
              triedQueries.contains(sanitized.toLowerCase())) {
            continue;
          }
          await runMalQuery(sanitized);
          ran++;
          if (_hasStrongSearchHit(byId.values, targetVariants)) break;
        }
      }

      // 6. Subtitle-stripped & leading-prefix fallbacks (e.g.
      //    "Frieren: Beyond Journey's End" -> "Frieren", long LN titles -> 4 words).
      if (!_hasStrongSearchHit(byId.values, targetVariants)) {
        final prefix = subtitlePrefixOf(effectiveQuery);
        if (prefix != null) {
          await runMalQuery(prefix);
        }
      }
      if (!_hasStrongSearchHit(byId.values, targetVariants)) {
        final lead = leadingSearchPrefix(effectiveQuery);
        if (lead != null) {
          await runMalQuery(lead);
        }
      }

      // 7. Jikan v4 fallback when MAL v2 still returned empty or weak hits.
      if (!_hasStrongSearchHit(byId.values, targetVariants) &&
          _canUseJikanBridge) {
        try {
          final jikanHits = await _jikanApi.searchManga(query: effectiveQuery);
          absorb(jikanHits);
          if (byId.isEmpty &&
              bridge != null &&
              bridge.titleRomaji.trim().isNotEmpty) {
            final romajiHits =
                await _jikanApi.searchManga(query: bridge.titleRomaji.trim());
            absorb(romajiHits);
          }
        } catch (_) {}
      }
    }

    // Attach bridged English & alternate titles onto matching Romaji results so
    // the Tracking sheet shows a recognizable English subtitle and bulk sync
    // matches synonyms/English titles cleanly.
    if (bridge != null && bridge.allTitles.isNotEmpty) {
      final preferredOrder = <String>[
        if (bridge.titleEnglish.trim().isNotEmpty) bridge.titleEnglish.trim(),
        for (final t in bridge.allTitles)
          if (t.trim().isNotEmpty &&
              t.trim().toLowerCase() !=
                  bridge.titleEnglish.trim().toLowerCase())
            t.trim(),
      ];
      final bridgeCluster = TitleCluster(bridge.allTitles);
      for (final entry in byId.entries.toList()) {
        final hit = entry.value;
        final isSame = (preferredMalId != null && hit.remoteId == preferredMalId) ||
            TitleCluster([hit.title, ...hit.altTitles])
                .normalizedMatches(bridgeCluster);
        if (!isSame) continue;
        final additions = <String>[
          for (final t in preferredOrder)
            if (t.toLowerCase() != hit.title.toLowerCase() &&
                !hit.altTitles.any((a) => a.toLowerCase() == t.toLowerCase()))
              t,
        ];
        if (additions.isNotEmpty) {
          byId[entry.key] = TrackerSearchResult(
            service: hit.service,
            remoteId: hit.remoteId,
            title: hit.title,
            altTitles: [...additions, ...hit.altTitles],
            coverUrl: hit.coverUrl,
            totalChapters: hit.totalChapters,
            mediaType: hit.mediaType,
            status: hit.status,
          );
        }
      }
    }

    return _rankSearchHits(
      byId.values,
      targetVariants,
      preferredRemoteId: preferredMalId,
    );
  }

  Future<List<TrackerSearchResult>> _enrichSecondarySearchWithBridge({
    required TrackerServiceId service,
    required String query,
    required List<TrackerSearchResult> initialHits,
    required Future<List<TrackerSearchResult>> Function(String q) searchFn,
    String? bookmarkKey,
    String? sourceId,
    String? sourceKey,
  }) async {
    final stripped = stripEditionTags(query);
    final variants = <String>[query, if (stripped != query) stripped];
    if (_hasStrongSearchHit(initialHits, variants)) return initialHits;

    final bridge = await _resolveTitleBridge(
      stripped.isNotEmpty ? stripped : query,
      bookmarkKey: bookmarkKey,
      sourceId: sourceId,
      sourceKey: sourceKey,
      allowRemote: true,
    );
    if (bridge == null) return initialHits;
    variants.addAll(bridge.allTitles);
    if (_hasStrongSearchHit(initialHits, variants)) {
      return _rankSearchHits(initialHits, variants);
    }

    final byId = <int, TrackerSearchResult>{
      for (final h in initialHits) h.remoteId: h,
    };
    final tried = <String>{query.toLowerCase()};
    final cleanedRomaji = stripEditionTags(bridge.titleRomaji);
    final romajiPrefix = subtitlePrefixOf(cleanedRomaji);
    for (final alt in [
      if (romajiPrefix != null && cleanedRomaji.length > 50) romajiPrefix,
      cleanedRomaji,
      ?romajiPrefix,
      ?leadingSearchPrefix(cleanedRomaji),
      stripEditionTags(bridge.titleEnglish),
      stripEditionTags(bridge.titleUserPreferred),
    ]) {
      final cleanAlt = alt.trim();
      if (cleanAlt.isEmpty || !tried.add(cleanAlt.toLowerCase())) continue;
      try {
        final extra = await searchFn(cleanAlt);
        for (final h in extra) {
          byId.putIfAbsent(h.remoteId, () => h);
        }
        if (_hasStrongSearchHit(byId.values, variants)) break;
      } catch (_) {}
    }
    return _rankSearchHits(byId.values, variants);
  }

  /// Links [service] manga [target] to local [bookmarkKey] so future reading,
  /// status, and rating updates fan out to [service] alongside other trackers.
  ///
  /// Commits and notifies the local mapping **immediately** (optimistic "show
  /// now") before running remote reconciliation and remote upsert ("sync
  /// later"), so UI pills and tracking cards appear with zero network stall.
  Future<TrackerMangaMapping?> bindTrackerToBookmark({
    required TrackerServiceId service,
    required String bookmarkKey,
    required TrackerSearchResult target,
    AniListMediaListEntry? prefetchedRemote,
    bool skipRemoteRead = false,
    bool awaitRemotePush = true,
  }) async {
    final row = _bookmarks?.progressFor(bookmarkKey);
    final localStatus = trackerStatusFromLocalName(row?.status) ??
        TrackerStatus.reading;
    final localProgress =
        parseChapterNumber(row?.lastChapterLabel ?? '')?.floor() ?? 0;
    final localScore = row?.score100 ?? 0;

    var status = localStatus;
    var progress = localProgress;
    var score100 = localScore;
    var remoteEntryId = '';

    if (prefetchedRemote != null) {
      if (prefetchedRemote.progress > progress) {
        progress = prefetchedRemote.progress;
      }
      if (score100 <= 0 && prefetchedRemote.score100 > 0) {
        score100 = prefetchedRemote.score100.round();
      }
      if (row?.status.isEmpty == true && prefetchedRemote.statusRaw.isNotEmpty) {
        status = trackerStatusFor(prefetchedRemote.statusRaw);
      }
      if (service == TrackerServiceId.kitsu && prefetchedRemote.id > 0) {
        remoteEntryId = '${prefetchedRemote.id}';
      } else if (service == TrackerServiceId.mangaupdates) {
        remoteEntryId = 'exists';
      }
    }

    final startDate = _defaultStartDate();
    var mapping = TrackerMangaMapping(
      tracker: service.id,
      trackerMangaId: target.remoteId,
      bookmarkKey: bookmarkKey,
      sourceId: row?.sourceId ?? '',
      sourceKey: row?.sourceKey ?? '',
      titleSnapshot: target.title,
      coverUrl:
          target.coverUrl.isNotEmpty ? target.coverUrl : (row?.coverUrl ?? ''),
      statusRaw: anilistStatusFor(status),
      progress: progress,
      score100: score100.toDouble(),
      startedAt: startDate,
      mediaChapters: target.totalChapters,
      remoteEntryId: remoteEntryId,
      lastPushedProgress: progress,
      lastSyncedAt: DateTime.now(),
      state: TrackerMappingState.ok,
    );

    // Show NOW: write to memory & local repository and notify immediately
    // before any remote read or remote write touches the network.
    _mappingsByTracker[service]![bookmarkKey] = mapping;
    _clearPendingAutoTrackFor(bookmarkKey, service);
    if (service == TrackerServiceId.anilist) {
      _unmappedKeys.remove(bookmarkKey);
    }
    if (isConnectedTo(service)) {
      _pendingSyncMappings.add('${service.id}:$bookmarkKey');
    }
    notifyListeners();
    try {
      await _repository.saveMapping(uid, mapping);
    } catch (_) {}

    Future<void> syncRemote() async {
      try {
        if (prefetchedRemote == null &&
            !skipRemoteRead &&
            isConnectedTo(service)) {
          try {
            var mergedRemote = false;
            switch (service) {
              case TrackerServiceId.mal:
                final existing = await _withMalToken(
                  (t) => _malApi.fetchMangaEntry(
                    accessToken: t,
                    mangaId: target.remoteId,
                  ),
                );
                if (existing != null) {
                  if (existing.progress > progress) {
                    progress = existing.progress;
                    mergedRemote = true;
                  }
                  if (score100 <= 0 && existing.score100 > 0) {
                    score100 = existing.score100;
                    mergedRemote = true;
                  }
                  if (existing.status != null && row?.status.isEmpty == true) {
                    status = existing.status!;
                    mergedRemote = true;
                  }
                }
              case TrackerServiceId.kitsu:
                final uidInt =
                    _accounts[TrackerServiceId.kitsu]?.trackerUserId ?? 0;
                if (uidInt <= 0) break;
                final existing = await _withKitsuToken(
                  (t) => _kitsuApi.fetchLibraryEntry(
                    accessToken: t,
                    userId: '$uidInt',
                    mangaId: target.remoteId,
                  ),
                );
                if (existing != null) {
                  if (existing.entryId.isNotEmpty) {
                    remoteEntryId = existing.entryId;
                    mergedRemote = true;
                  }
                  if (existing.progress > progress) {
                    progress = existing.progress;
                    mergedRemote = true;
                  }
                  if (score100 <= 0 && existing.score100 > 0) {
                    score100 = existing.score100;
                    mergedRemote = true;
                  }
                  if (existing.status != null && row?.status.isEmpty == true) {
                    status = existing.status!;
                    mergedRemote = true;
                  }
                }
              case TrackerServiceId.mangaupdates:
                final existing = await _withMuToken(
                  (t) => _muApi.fetchSeriesListEntry(
                    sessionToken: t,
                    seriesId: target.remoteId,
                  ),
                );
                if (existing != null) {
                  remoteEntryId = 'exists';
                  mergedRemote = true;
                  if (existing.progress > progress) {
                    progress = existing.progress;
                  }
                  if (row?.status.isEmpty == true) {
                    status = existing.status;
                  }
                }
              case TrackerServiceId.anilist:
                break;
            }
            if (mergedRemote &&
                _mappingsByTracker[service]?[bookmarkKey]?.trackerMangaId ==
                    target.remoteId) {
              mapping = mapping.copyWith(
                statusRaw: anilistStatusFor(status),
                progress: progress,
                score100: score100.toDouble(),
                remoteEntryId: remoteEntryId,
                lastPushedProgress: progress,
                lastSyncedAt: DateTime.now(),
              );
              _mappingsByTracker[service]![bookmarkKey] = mapping;
              notifyListeners();
              try {
                await _repository.saveMapping(uid, mapping);
              } catch (_) {}
            }
          } catch (_) {
            // Proceed with local binding even if initial remote read hiccups.
          }
        }

        if (!isConnectedTo(service)) return;
        // Abort remote push if user unlinked while remote read was in flight.
        if (_mappingsByTracker[service]?[bookmarkKey]?.trackerMangaId !=
            target.remoteId) {
          return;
        }

        if (service == TrackerServiceId.anilist) {
          await _sync
              .pushEntry(
                uid: uid,
                mapping: mapping,
                status: status,
                progress: progress > 0 ? progress : null,
                score100: (_settings.syncRatings && score100 > 0)
                    ? score100
                    : null,
                startedAt: startDate,
              )
              .catchError((_) => false);
        } else {
          await _pushSecondaryUpdate(
            service: service,
            mapping: mapping,
            status: status,
            progress: progress > 0 ? progress : null,
            score100: (_settings.syncRatings && score100 > 0) ? score100 : null,
            startedAt: startDate,
          ).catchError((_) => false);
        }
      } finally {
        if (_pendingSyncMappings.remove('${service.id}:$bookmarkKey')) {
          notifyListeners();
        }
      }
    }

    if (isConnectedTo(service)) {
      if (service == TrackerServiceId.anilist || !awaitRemotePush) {
        unawaited(syncRemote());
      } else {
        // Await the initial upsert so Kitsu's remoteEntryId and MangaUpdates'
        // exists marker are persisted before follow-up taps can create duplicates.
        await syncRemote();
      }
    }
    return _mappingsByTracker[service]?[bookmarkKey] ?? mapping;
  }

  /// Removes only [service]'s link for [bookmarkKey] without affecting other
  /// trackers linked to the same manga. When [deleteRemote] is true and the
  /// tracker is connected, attempts to delete the entry from the remote list
  /// first.
  Future<void> unlinkTrackerFromBookmark({
    required TrackerServiceId service,
    required String bookmarkKey,
    bool deleteRemote = false,
  }) async {
    final existing = _mappingsByTracker[service]?.remove(bookmarkKey);
    _clearPendingAutoTrackFor(bookmarkKey, service);
    _pendingSyncMappings.remove('${service.id}:$bookmarkKey');
    if (existing == null) {
      notifyListeners();
      return;
    }
    notifyListeners();
    if (deleteRemote && isConnectedTo(service)) {
      try {
        switch (service) {
          case TrackerServiceId.anilist:
            final entryId = int.tryParse(existing.remoteEntryId) ?? 0;
            if (entryId > 0) {
              final token = await _tokens.readAniListToken();
              if (token != null && token.isNotEmpty) {
                await _api.deleteEntry(accessToken: token, entryId: entryId);
              }
            }
          case TrackerServiceId.mal:
            await _withMalToken(
              (token) => _malApi.deleteMangaListStatus(
                accessToken: token,
                mangaId: existing.trackerMangaId,
              ),
            );
          case TrackerServiceId.kitsu:
            if (existing.remoteEntryId.isNotEmpty) {
              await _withKitsuToken(
                (token) => _kitsuApi.deleteLibraryEntry(
                  accessToken: token,
                  entryId: existing.remoteEntryId,
                ),
              );
            }
          case TrackerServiceId.mangaupdates:
            await _withMuToken(
              (token) => _muApi.deleteSeriesListEntry(
                sessionToken: token,
                seriesId: existing.trackerMangaId,
              ),
            );
        }
      } catch (_) {}
    }
    try {
      await _repository.deleteMapping(uid, service.id, existing.trackerMangaId);
    } catch (_) {}
  }

  /// Optimistically applies a local chapter progress edit immediately so rapid
  /// `-`/`+` taps or typed chapter numbers update the UI with zero lag while
  /// remote synchronization runs asynchronously in the background.
  void updateTrackerProgressOptimistic({
    required TrackerServiceId service,
    required String bookmarkKey,
    required int progress,
  }) {
    final mapping = _mappingsByTracker[service]?[bookmarkKey];
    if (mapping == null) return;
    final clamped = progress.clamp(0, 99999);
    if (mapping.progress == clamped) return;
    final updated = mapping.copyWith(
      progress: clamped,
      lastSyncedAt: DateTime.now(),
    );
    _mappingsByTracker[service]![bookmarkKey] = updated;
    notifyListeners();
    unawaited(_repository.saveMapping(uid, updated).catchError((_) {}));
  }

  /// Updates a single linked tracker entry's status, progress, score, dates,
  /// or privacy flag.
  Future<bool> updateTrackerEntry({
    required TrackerServiceId service,
    required String bookmarkKey,
    TrackerStatus? status,
    int? progress,
    int? score100,
    DateTime? startedAt,
    DateTime? completedAt,
    bool? isPrivate,
  }) async {
    final mapping = _mappingsByTracker[service]?[bookmarkKey];
    if (mapping == null) return false;
    if (service == TrackerServiceId.anilist) {
      if (!isConnected) return false;
      var next = mapping;
      try {
        if (progress != null ||
            startedAt != null ||
            completedAt != null ||
            isPrivate != null) {
          final token = await _tokens.readAniListToken();
          if (token == null || token.isEmpty) {
            await _markReconnectNeeded(
              TrackerServiceId.anilist,
              'AniList session expired - please reconnect.',
            );
            return false;
          }
          final clampedScore = score100?.clamp(0, 100);
          await _api.saveEntry(
            accessToken: token,
            mediaId: mapping.trackerMangaId,
            progress: progress,
            status: status,
            scoreRaw: clampedScore,
            startedAt: startedAt,
            completedAt: completedAt,
            isPrivate: isPrivate,
          );
          next = next.copyWith(
            statusRaw: status != null ? anilistStatusFor(status) : next.statusRaw,
            score100: clampedScore != null ? clampedScore.toDouble() : next.score100,
            progress: progress ?? next.progress,
            lastPushedProgress: progress ?? next.lastPushedProgress,
            startedAt: startedAt ?? next.startedAt,
            completedAt: completedAt ?? next.completedAt,
            isPrivate: isPrivate ?? next.isPrivate,
            lastSyncedAt: DateTime.now(),
          );
        } else {
          if (status != null) {
            await _sync.pushStatus(uid: uid, mapping: next, status: status);
            next = next.copyWith(statusRaw: anilistStatusFor(status));
          }
          if (score100 != null) {
            final clamped = score100.clamp(0, 100);
            await _sync.pushScore(uid: uid, mapping: next, score100: clamped);
            next = next.copyWith(score100: clamped.toDouble());
          }
        }
      } on AniListAuthException {
        await _markReconnectNeeded(
          TrackerServiceId.anilist,
          'AniList session expired - please reconnect.',
        );
        return false;
      } on AniListApiException catch (e) {
        lastError = e.message;
        notifyListeners();
        return false;
      } catch (e) {
        lastError = e.toString();
        notifyListeners();
        return false;
      }
      _mappingsByKey[bookmarkKey] = next;
      await _repository.saveMapping(uid, next);
      notifyListeners();
      return true;
    }

    return _pushSecondaryUpdate(
      service: service,
      mapping: mapping,
      status: status,
      progress: progress,
      score100: score100,
      startedAt: startedAt,
      completedAt: completedAt,
      isPrivate: isPrivate,
    );
  }

  bool _isTransientStatus(int? statusCode) =>
      statusCode == null || statusCode == 429 || statusCode >= 500;

  bool _flushingSecondaryOutbox = false;

  /// Drains durable pending mutations for secondary trackers (MAL, Kitsu,
  /// MangaUpdates). Safe to call on startup and connectivity reconnect.
  Future<void> flushSecondaryOutbox() async {
    if (_disposed || _flushingSecondaryOutbox) return;
    _flushingSecondaryOutbox = true;
    try {
      final pending = await _sync.pendingExternalPushes();
      if (pending.isEmpty) return;
      final blockedServices = <TrackerServiceId>{};
      for (final item in pending) {
        if (_disposed) return;
        final service = TrackerServiceId.tryParse(item.trackerId);
        if (service == null || service == TrackerServiceId.anilist) {
          await _sync.removeExternalPush(item.outboxKey, item.updatedAtMs);
          continue;
        }
        if (blockedServices.contains(service)) continue;
        if (!isConnectedTo(service)) continue;
        final mapping = _mappingsByTracker[service]?[item.bookmarkKey];
        if (mapping == null) {
          await _sync.removeExternalPush(item.outboxKey, item.updatedAtMs);
          continue;
        }
        final ok = await _pushSecondaryUpdate(
          service: service,
          mapping: mapping,
          status: item.status,
          progress: item.progress,
          score100: item.scoreRaw,
          fromOutbox: true,
        );
        if (ok) {
          await _sync.removeExternalPush(item.outboxKey, item.updatedAtMs);
        } else {
          blockedServices.add(service);
        }
      }
    } finally {
      _flushingSecondaryOutbox = false;
    }
  }

  Future<bool> _pushSecondaryUpdate({
    required TrackerServiceId service,
    required TrackerMangaMapping mapping,
    TrackerStatus? status,
    int? progress,
    int? score100,
    DateTime? startedAt,
    DateTime? completedAt,
    bool? isPrivate,
    bool fromOutbox = false,
  }) async {
    if (!isConnectedTo(service)) return false;
    final kitsuUserId = _accounts[TrackerServiceId.kitsu]?.trackerUserId ?? 0;
    if (service == TrackerServiceId.kitsu && kitsuUserId <= 0) {
      return false;
    }
    Future<void> enqueueIfTransient(int? statusCode) async {
      if (fromOutbox || !_isTransientStatus(statusCode)) return;
      await _sync.enqueueExternalPush(
        PendingTrackerPush(
          trackerId: service.id,
          uid: uid,
          bookmarkKey: mapping.bookmarkKey,
          mediaId: mapping.trackerMangaId,
          progress: progress,
          status: status,
          scoreRaw: score100,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }

    var remoteEntryId = mapping.remoteEntryId;
    final bool ok;
    try {
      ok = switch (service) {
        TrackerServiceId.mal => await _withMalToken((token) async {
            await _malApi.updateMangaListStatus(
              accessToken: token,
              mangaId: mapping.trackerMangaId,
              status: status,
              numChaptersRead: progress,
              score100: score100,
              startDate: startedAt,
              finishDate: completedAt,
            );
            return true;
          }) ??
            false,
        TrackerServiceId.kitsu => await _withKitsuToken((token) async {
            final nextId = await _kitsuApi.upsertLibraryEntry(
              accessToken: token,
              userId: '$kitsuUserId',
              mangaId: mapping.trackerMangaId,
              entryId: remoteEntryId.isNotEmpty ? remoteEntryId : null,
              status: status,
              progress: progress,
              score100: score100,
              startedAt: startedAt,
              finishedAt: completedAt,
              isPrivate: isPrivate,
            );
            if (nextId.isNotEmpty) remoteEntryId = nextId;
            return true;
          }) ??
            false,
        TrackerServiceId.mangaupdates => await _withMuToken((token) async {
            await _muApi.upsertSeriesListEntry(
              sessionToken: token,
              seriesId: mapping.trackerMangaId,
              existsOnList: remoteEntryId.isNotEmpty,
              status: status ?? mapping.status,
              progress: progress,
              score100: score100,
            );
            remoteEntryId = 'exists';
            return true;
          }) ??
            false,
        TrackerServiceId.anilist => false,
      };
    } on MalTrackerApiException catch (e) {
      await enqueueIfTransient(e.statusCode);
      lastError = e.message;
      notifyListeners();
      return false;
    } on KitsuTrackerApiException catch (e) {
      await enqueueIfTransient(e.statusCode);
      lastError = e.message;
      notifyListeners();
      return false;
    } on MangaUpdatesTrackerApiException catch (e) {
      await enqueueIfTransient(e.statusCode);
      lastError = e.message;
      notifyListeners();
      return false;
    } on TimeoutException catch (e) {
      await enqueueIfTransient(null);
      lastError = e.message ?? '${service.displayName} request timed out';
      notifyListeners();
      return false;
    } on IOException catch (e) {
      await enqueueIfTransient(null);
      lastError = e.toString();
      notifyListeners();
      return false;
    }

    if (!ok) return false;
    _pendingSyncMappings.remove('${service.id}:${mapping.bookmarkKey}');
    final updated = mapping.copyWith(
      statusRaw: status != null ? anilistStatusFor(status) : mapping.statusRaw,
      progress: progress ?? mapping.progress,
      lastPushedProgress: progress ?? mapping.lastPushedProgress,
      score100: score100 != null ? score100.clamp(0, 100).toDouble() : mapping.score100,
      startedAt: startedAt ?? mapping.startedAt,
      completedAt: completedAt ?? mapping.completedAt,
      isPrivate: isPrivate ?? mapping.isPrivate,
      remoteEntryId: remoteEntryId,
      lastSyncedAt: DateTime.now(),
    );
    _mappingsByTracker[service]![mapping.bookmarkKey] = updated;
    await _repository.saveMapping(uid, updated);
    notifyListeners();
    return true;
  }

  Future<T?> _withMalToken<T>(Future<T> Function(String token) op) async {
    var token = await _tokens.readToken(TrackerServiceId.mal.id);
    if (token == null || token.isEmpty) {
      await _markReconnectNeeded(
        TrackerServiceId.mal,
        'MyAnimeList session expired - please reconnect.',
      );
      return null;
    }
    try {
      return await op(token);
    } on MalTrackerAuthException {
      final refresh = await _tokens.readRefreshToken(TrackerServiceId.mal.id);
      if (refresh != null && refresh.isNotEmpty) {
        try {
          final renewed =
              await _malApi.refreshAccessToken(refreshToken: refresh);
          await _tokens.writeToken(
            TrackerServiceId.mal.id,
            renewed.accessToken,
          );
          if (renewed.refreshToken.isNotEmpty) {
            await _tokens.writeRefreshToken(
              TrackerServiceId.mal.id,
              renewed.refreshToken,
            );
          }
          token = renewed.accessToken;
          return await op(token);
        } on MalTrackerAuthException {
          // Fall through to mark reconnect needed.
        }
      }
      await _markReconnectNeeded(
        TrackerServiceId.mal,
        'MyAnimeList session expired - please reconnect.',
      );
      return null;
    }
  }

  Future<T?> _withKitsuToken<T>(Future<T> Function(String token) op) async {
    var token = await _tokens.readToken(TrackerServiceId.kitsu.id);
    if (token == null || token.isEmpty) {
      await _markReconnectNeeded(
        TrackerServiceId.kitsu,
        'Kitsu session expired - please reconnect.',
      );
      return null;
    }
    try {
      return await op(token);
    } on KitsuTrackerAuthException {
      final refresh = await _tokens.readRefreshToken(TrackerServiceId.kitsu.id);
      if (refresh != null && refresh.isNotEmpty) {
        try {
          final renewed = await _kitsuApi.refreshAccessToken(refresh);
          await _tokens.writeToken(
            TrackerServiceId.kitsu.id,
            renewed.accessToken,
          );
          if (renewed.refreshToken.isNotEmpty) {
            await _tokens.writeRefreshToken(
              TrackerServiceId.kitsu.id,
              renewed.refreshToken,
            );
          }
          token = renewed.accessToken;
          return await op(token);
        } on KitsuTrackerAuthException {
          // Fall through to mark reconnect needed.
        }
      }
      await _markReconnectNeeded(
        TrackerServiceId.kitsu,
        'Kitsu session expired - please reconnect.',
      );
      return null;
    }
  }

  Future<T?> _withMuToken<T>(Future<T> Function(String token) op) async {
    final token = await _tokens.readToken(TrackerServiceId.mangaupdates.id);
    if (token == null || token.isEmpty) {
      await _markReconnectNeeded(
        TrackerServiceId.mangaupdates,
        'MangaUpdates session expired - please reconnect.',
      );
      return null;
    }
    try {
      return await op(token);
    } on MangaUpdatesTrackerAuthException {
      await _markReconnectNeeded(
        TrackerServiceId.mangaupdates,
        'MangaUpdates session expired - please reconnect.',
      );
      return null;
    }
  }

  Future<void> _markReconnectNeeded(
    TrackerServiceId service,
    String message,
  ) async {
    final current = _accounts[service];
    if (current != null) {
      final updated = current.copyWith(
        connectionState: TrackerConnectionState.reconnectNeeded,
      );
      _accounts[service] = updated;
      try {
        await _repository.saveAccount(uid, updated);
      } catch (_) {}
    }
    lastError = message;
    notifyListeners();
  }

  // ---- fan-out status & score ----

  Future<void> pushStatusFor({
    required String bookmarkKey,
    required TrackerStatus status,
  }) async {
    final row = _bookmarks?.progressFor(bookmarkKey);
    final localProgress = _resolveLocalProgress(row);
    final tasks = <Future<void>>[];
    final aniListMapping = _mappingsByKey[bookmarkKey];
    if (aniListMapping != null && isConnected) {
      final pushProgress =
          localProgress > aniListMapping.progress ? localProgress : null;
      final pushStartDate =
          aniListMapping.startedAt == null ? _defaultStartDate() : null;
      final updated = aniListMapping.copyWith(
        statusRaw: anilistStatusFor(status),
        progress: pushProgress ?? aniListMapping.progress,
        startedAt: aniListMapping.startedAt ?? pushStartDate,
        lastSyncedAt: DateTime.now(),
      );
      _mappingsByKey[bookmarkKey] = updated;
      notifyListeners();
      unawaited(_repository.saveMapping(uid, updated).catchError((_) {}));
      tasks.add(
        _sync.pushEntry(
          uid: uid,
          mapping: updated,
          status: status,
          progress: pushProgress,
          startedAt: pushStartDate,
        ),
      );
    }
    for (final service in _secondaryServices) {
      if (!isConnectedTo(service)) continue;
      final mapping = _mappingsByTracker[service]?[bookmarkKey];
      if (mapping == null) continue;
      final pushProgress =
          localProgress > mapping.progress ? localProgress : null;
      final pushStartDate =
          mapping.startedAt == null ? _defaultStartDate() : null;
      tasks.add(
        _pushSecondaryUpdate(
          service: service,
          mapping: mapping,
          status: status,
          progress: pushProgress,
          startedAt: pushStartDate,
        ).catchError((_) => false),
      );
    }
    if (tasks.isNotEmpty) {
      await Future.wait(tasks);
    }
  }

  Future<void> pushScoreFor({
    required String bookmarkKey,
    required int score100,
  }) async {
    if (!_settings.syncRatings) return;
    final clamped = score100.clamp(0, 100);
    final tasks = <Future<void>>[];

    final aniListMapping = _mappingsByKey[bookmarkKey];
    if (aniListMapping != null && isConnected) {
      tasks.add(() async {
        final ok = await _sync.pushScore(
          uid: uid,
          mapping: aniListMapping,
          score100: clamped,
        );
        if (!ok) return;
        _mappingsByKey[bookmarkKey] =
            aniListMapping.copyWith(score100: clamped.toDouble());
        notifyListeners();
      }());
    }
    for (final service in _secondaryServices) {
      if (!isConnectedTo(service)) continue;
      final mapping = _mappingsByTracker[service]?[bookmarkKey];
      if (mapping == null) continue;
      tasks.add(
        _pushSecondaryUpdate(
          service: service,
          mapping: mapping,
          score100: clamped,
        ).catchError((_) => false),
      );
    }
    if (tasks.isNotEmpty) {
      await Future.wait(tasks);
    }
  }

  Future<void> rateAndTrackIfNeeded({
    required String bookmarkKey,
    required int score100,
    required String title,
    String? externalAniListId,
    String? sourceId,
    String? sourceKey,
  }) async {
    if (!hasAnyConnectedTracker || !_settings.syncRatings) return;
    try {
      await pushScoreFor(bookmarkKey: bookmarkKey, score100: score100);
      if (!isConnected || _mappingsByKey.containsKey(bookmarkKey)) return;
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
      final ok = await _sync.pushScore(
        uid: uid,
        mapping: mapping,
        score100: score100.clamp(0, 100),
      );
      if (ok) {
        _mappingsByKey[bookmarkKey] =
            mapping.copyWith(score100: score100.clamp(0, 100).toDouble());
        notifyListeners();
      }
    } catch (e) {
      lastError = e.toString();
    }
  }

  Future<void> statusAndTrackIfNeeded({
    required String bookmarkKey,
    required TrackerStatus status,
    required String title,
    String? externalAniListId,
    String? sourceId,
    String? sourceKey,
  }) async {
    if (!hasAnyConnectedTracker) return;
    try {
      final pendingSaveTrack = _inFlightAutoTrack[bookmarkKey];
      if (pendingSaveTrack != null) {
        await pendingSaveTrack.future;
      }
      await pushStatusFor(bookmarkKey: bookmarkKey, status: status);
      if (!isConnected || _mappingsByKey.containsKey(bookmarkKey)) return;
      final row = _bookmarks?.progressFor(bookmarkKey);
      final mediaId = await _resolveAniListMediaId(
        title,
        externalAniListId,
        sourceId: sourceId ?? row?.sourceId,
        sourceKey: sourceKey ?? row?.sourceKey,
      );
      if (mediaId == null) return;
      if (_mappingsByKey.containsKey(bookmarkKey)) {
        await pushStatusFor(bookmarkKey: bookmarkKey, status: status);
        return;
      }
      await _trackBookmark(
        bookmarkKey,
        mediaId,
        initialStatus: status,
        pushInitial: true,
      );
    } catch (e) {
      lastError = e.toString();
    }
  }

  Future<int?> _resolveAniListMediaId(
    String title,
    String? externalAniListId, {
    String? sourceId,
    String? sourceKey,
    bool rethrowTransientError = false,
  }) async {
    final explicit = int.tryParse(externalAniListId ?? '');
    if (explicit != null && explicit > 0) return explicit;
    final cachedBridge = MangaMetadataService.instance.getCachedTitleBridge(
      title: title,
      sourceId: sourceId,
      sourceKey: sourceKey,
    );
    if (cachedBridge?.anilistId != null && cachedBridge!.anilistId! > 0) {
      return cachedBridge.anilistId;
    }
    final token = await _tokens.readAniListToken();
    if (token == null) return null;

    final candidates = <String>[];
    final seenNorm = <String>{};
    void addCandidate(String? raw) {
      if (raw == null) return;
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return;
      final folded = foldTypographicPunctuation(trimmed);
      final norm = normalizeMangaTitle(folded);
      if (norm.isEmpty || !seenNorm.add(norm)) return;
      candidates.add(folded);
    }

    final cleaned = stripEditionTags(title);
    if (cleaned.isNotEmpty) addCandidate(cleaned);
    addCandidate(title);
    if (cachedBridge != null) {
      addCandidate(cachedBridge.titleRomaji);
      addCandidate(cachedBridge.titleEnglish);
      addCandidate(cachedBridge.titleUserPreferred);
    }
    addCandidate(subtitlePrefixOf(cleaned.isNotEmpty ? cleaned : title));
    addCandidate(leadingSearchPrefix(cleaned.isNotEmpty ? cleaned : title));
    for (final shortened in shortenedSearchQueries(title)) {
      addCandidate(shortened);
    }
    if (candidates.isEmpty) return null;

    var target = TitleCluster(candidates);
    AniListMedia? bestOverall;
    var bestOverallScore = 0.0;
    Object? lastTransientError;
    var anyCallSucceeded = false;

    Future<int?> searchPass(Iterable<String> queries) async {
      for (final query in queries) {
        final folded = foldTypographicPunctuation(query);
        if (folded.trim().isEmpty) continue;
        final List<AniListMedia> results;
        try {
          results = await _api.searchMedia(accessToken: token, query: folded);
          anyCallSucceeded = true;
        } on AniListRateLimitException catch (e) {
          lastTransientError = e;
          continue;
        } on AniListApiException catch (e) {
          if (_isTransientStatus(e.statusCode)) lastTransientError = e;
          continue;
        } catch (e) {
          if (e is TimeoutException || e is IOException) {
            lastTransientError = e;
          }
          continue;
        }
        if (results.isEmpty) continue;
        AniListMedia? best;
        var bestScore = 0.0;
        int? oneShotExactId;
        for (final media in results) {
          if (media.format.trim().toUpperCase() == 'NOVEL') continue;
          final cluster = TitleCluster([
            media.titleRomaji,
            media.titleEnglish,
            media.titleNative,
            ...media.synonyms,
          ]);
          if (cluster.normalizedMatches(target)) {
            if (!_isOneShotMediaType(media.format)) return media.id;
            oneShotExactId ??= media.id;
            continue;
          }
          final score = cluster.fuzzyScoreAgainst(target);
          if (score > bestScore) {
            bestScore = score;
            best = media;
          }
        }
        if (oneShotExactId != null) return oneShotExactId;
        if (bestScore > bestOverallScore) {
          bestOverallScore = bestScore;
          bestOverall = best;
        }
        if (bestOverallScore >= 0.9) break;
      }
      return null;
    }

    final directHit = await searchPass(candidates);
    if (directHit != null) return directHit;
    if (bestOverallScore >= 0.9) return bestOverall?.id;

    // Only call source.details() if direct search missed, avoiding a 2-6s
    // network stall on every save when the primary title already matches.
    if (sourceId != null &&
        sourceId.isNotEmpty &&
        sourceKey != null &&
        sourceKey.isNotEmpty) {
      final extraQueries = <String>[];
      try {
        final source = _catalog?.sourceFor(sourceId);
        if (source != null) {
          final enriched = await source
              .details(SourceEntry(
                sourceId: sourceId,
                key: sourceKey,
                title: title,
                coverUrl: '',
              ))
              .timeout(const Duration(seconds: 4));
          for (final alt in enriched.altTitles) {
            final before = candidates.length;
            addCandidate(alt);
            if (candidates.length > before) {
              extraQueries.addAll(candidates.sublist(before));
            }
          }
        }
      } catch (_) {}
      if (extraQueries.isNotEmpty) {
        target = TitleCluster(candidates);
        final altHit = await searchPass(extraQueries);
        if (altHit != null) return altHit;
      }
    }

    if (bestOverallScore >= 0.9) return bestOverall?.id;
    if (!anyCallSucceeded &&
        lastTransientError != null &&
        rethrowTransientError) {
      throw lastTransientError!;
    }
    return null;
  }

  Future<TrackerMangaMapping?> _trackBookmark(
    String bookmarkKey,
    int mediaId, {
    TrackerStatus? initialStatus,
    bool pushInitial = false,
    bool awaitRemotePush = true,
  }) async {
    final bookmarks = _bookmarks;
    if (bookmarks == null) return null;
    final row = bookmarks.progressFor(bookmarkKey);
    if (row == null) return null;
    final localProgress = _resolveLocalProgress(row);
    final resolvedStatus = initialStatus ??
        trackerStatusFromLocalName(row.status) ??
        (localProgress > 0 ? TrackerStatus.reading : TrackerStatus.planToRead);
    final startDate = _defaultStartDate();
    final mapping = TrackerMangaMapping(
      tracker: trackerId,
      trackerMangaId: mediaId,
      bookmarkKey: bookmarkKey,
      sourceId: row.sourceId,
      sourceKey: row.sourceKey,
      titleSnapshot: row.title,
      coverUrl: row.coverUrl,
      statusRaw: anilistStatusFor(resolvedStatus),
      progress: localProgress,
      score100: row.score100.toDouble(),
      startedAt: startDate,
      lastPushedProgress: localProgress,
      state: TrackerMappingState.ok,
      lastSyncedAt: DateTime.now(),
    );
    _mappingsByKey[bookmarkKey] = mapping;
    _clearPendingAutoTrackFor(bookmarkKey, TrackerServiceId.anilist);
    if (pushInitial && isConnected) {
      _pendingSyncMappings.add('anilist:$bookmarkKey');
    }
    notifyListeners();
    try {
      await _repository.saveMapping(uid, mapping);
    } catch (_) {}
    if (pushInitial && isConnected) {
      final pushFuture = _sync
          .pushEntry(
            uid: uid,
            mapping: mapping,
            status: resolvedStatus,
            progress: localProgress > 0 ? localProgress : null,
            score100: (_settings.syncRatings && row.score100 > 0)
                ? row.score100
                : null,
            startedAt: startDate,
          )
          .catchError((_) => false)
          .whenComplete(() {
        if (_pendingSyncMappings.remove('anilist:$bookmarkKey')) {
          notifyListeners();
        }
      });
      if (awaitRemotePush) {
        await pushFuture;
      } else {
        unawaited(pushFuture);
      }
    }
    return mapping;
  }

  // ---- import ----

  Future<List<AniListMediaListEntry>> fetchLibraryEntries({
    TrackerServiceId service = TrackerServiceId.anilist,
  }) async {
    if (service == TrackerServiceId.anilist) {
      final token = await _tokens.readAniListToken();
      final account = _account;
      if (token == null || account == null) return const [];
      return _api.fetchLibrary(
        accessToken: token,
        userId: account.trackerUserId,
      );
    }
    return await _fetchSecondaryLibrary(service) ?? const [];
  }

  Future<Map<String, SourceMatch?>> discoverAvailability(
    AniListMedia media, {
    TrackerServiceId service = TrackerServiceId.anilist,
  }) async {
    final cacheKey = '${service.id}:${media.id}';
    final cached = _availability[cacheKey];
    if (cached != null) return cached;
    final catalog = _catalog;
    if (catalog == null) return const {};
    final matches = await matchAcrossSources(
      media: media,
      orderedSources: catalog.orderedSources,
      service: service,
    );
    _availability[cacheKey] = matches;
    notifyListeners();
    return matches;
  }

  Future<TrackerMangaMapping?> importMedia({
    required AniListMediaListEntry entry,
    required SourceEntry chosen,
    TrackerServiceId service = TrackerServiceId.anilist,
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
        malId: service == TrackerServiceId.mal
            ? entry.media.id
            : (int.tryParse(chosen.externalIds['mal'] ?? '') ?? 0),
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

    final remoteEntryId = switch (service) {
      TrackerServiceId.anilist || TrackerServiceId.kitsu =>
        entry.id > 0 ? '${entry.id}' : '',
      TrackerServiceId.mangaupdates => 'exists',
      TrackerServiceId.mal => '',
    };

    final mapping = TrackerMangaMapping(
      tracker: service.id,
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
      remoteEntryId: remoteEntryId,
      startedAt: entry.startedAt,
      completedAt: entry.completedAt,
      remoteUpdatedAt: entry.remoteUpdatedAt,
      mediaChapters: entry.media.totalChapters,
      lastPushedProgress: entry.progress,
      lastSyncedAt: DateTime.now(),
      state: TrackerMappingState.ok,
    );
    await _repository.saveMapping(uid, mapping);
    _mappingsByTracker[service]![key] = mapping;
    notifyListeners();

    unawaited(resolvePendingPosition(key, service: service));
    return mapping;
  }

  /// All tracker mappings linked to [bookmarkKey], ordered across services.
  List<TrackerMangaMapping> mappingsForBookmark(String bookmarkKey) => [
        for (final service in TrackerServiceId.values)
          ?_mappingsByTracker[service]?[bookmarkKey],
      ];

  /// Specific mapping for [service] on [bookmarkKey], if linked.
  TrackerMangaMapping? mappingForTracker(
    String bookmarkKey,
    TrackerServiceId service,
  ) =>
      _mappingsByTracker[service]?[bookmarkKey];

  /// Returns AniList mapping if present, else the first linked tracker mapping.
  TrackerMangaMapping? mappingFor(String bookmarkKey) {
    final aniList = _mappingsByKey[bookmarkKey];
    if (aniList != null) return aniList;
    for (final service in _secondaryServices) {
      final m = _mappingsByTracker[service]?[bookmarkKey];
      if (m != null) return m;
    }
    return null;
  }

  TrackerMangaMapping? mappingForMediaId(
    int mediaId, {
    TrackerServiceId service = TrackerServiceId.anilist,
  }) {
    final map = _mappingsByTracker[service];
    if (map == null) return null;
    for (final m in map.values) {
      if (m.trackerMangaId == mediaId) return m;
    }
    return null;
  }

  Iterable<TrackerMangaMapping> get allMappings => [
        for (final map in _mappingsByTracker.values) ...map.values,
      ];

  /// Moves all local tracker links from [oldBookmarkKey] to [newBookmarkKey]
  /// (updating `sourceId`/`sourceKey` when provided) without triggering remote
  /// tracker API calls. Returns the number of mappings moved.
  Future<int> rekeyMappings({
    required String oldBookmarkKey,
    required String newBookmarkKey,
    String? newSourceId,
    String? newSourceKey,
  }) async {
    if (oldBookmarkKey.isEmpty ||
        newBookmarkKey.isEmpty ||
        oldBookmarkKey == newBookmarkKey) {
      return 0;
    }
    final moved = <TrackerMangaMapping>[];
    for (final service in TrackerServiceId.values) {
      final map = _mappingsByTracker[service];
      final existing = map?.remove(oldBookmarkKey);
      if (existing == null || map == null) continue;
      final updated = existing.copyWith(
        bookmarkKey: newBookmarkKey,
        sourceId: newSourceId,
        sourceKey: newSourceKey,
      );
      map[newBookmarkKey] = updated;
      moved.add(updated);
    }
    if (moved.isEmpty) return 0;
    _unmappedKeys.remove(newBookmarkKey);
    notifyListeners();
    if (uid.isNotEmpty) {
      final repo = _repository;
      if (repo is LocalTrackerRepository) {
        try {
          await repo.saveMappingsBatch(uid, moved);
        } catch (_) {}
      } else {
        for (final m in moved) {
          try {
            await repo.saveMapping(uid, m);
          } catch (_) {}
        }
      }
    }
    return moved.length;
  }

  Future<void> restoreMappings(List<TrackerMangaMapping> mappings) async {
    if (mappings.isEmpty) return;
    for (final m in mappings) {
      final service =
          TrackerServiceId.tryParse(m.tracker) ?? TrackerServiceId.anilist;
      _mappingsByTracker[service]![m.bookmarkKey] = m;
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
      } catch (_) {}
    }
  }

  Future<void> clearMappings() async {
    final existing = allMappings.toList(growable: false);
    for (final map in _mappingsByTracker.values) {
      map.clear();
    }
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
      } catch (_) {}
    }
  }

  Future<void> resolvePendingPosition(
    String bookmarkKey, {
    TrackerServiceId service = TrackerServiceId.anilist,
  }) async {
    final mapping = _mappingsByTracker[service]?[bookmarkKey];
    final bookmarks = _bookmarks;
    final catalog = _catalog;
    if (mapping == null || bookmarks == null || catalog == null) return;
    final row = bookmarks.progressFor(bookmarkKey);
    if (row == null) return;
    final localNumber = parseChapterNumber(row.lastChapterLabel)?.floor() ?? 0;
    if (mapping.progress <= localNumber) return;
    if (!_positionAttempts.add('${service.id}:$bookmarkKey')) return;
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
    } catch (_) {}
  }

  Future<ImportSummaryResult> startBulkImport({
    required List<AniListMediaListEntry> targets,
    TrackerServiceId service = TrackerServiceId.anilist,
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
      service: service,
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

  void cancelBulkImport() {
    _activeBulkImport?.cancel();
  }

  // ---- bulk library -> tracker push ----

  List<String> _localQueriesForBulkPush(
    Bookmark bookmark, {
    UnifiedMangaMetadata? enrichedMeta,
  }) {
    final out = <String>[];
    final seenNorm = <String>{};
    void add(String? raw) {
      if (raw == null) return;
      final trimmed = foldTypographicPunctuation(raw).trim();
      if (trimmed.isEmpty) return;
      final norm = normalizeMangaTitle(trimmed);
      if (norm.isEmpty || !seenNorm.add(norm)) return;
      out.add(trimmed);
    }

    final cleaned = stripEditionTags(bookmark.title);
    if (cleaned.isNotEmpty) add(cleaned);
    add(bookmark.title);

    // Reuse canonical titles from any other already-linked tracker mapping
    // (e.g. an AniList mapping's titleSnapshot when pushing to MAL).
    for (final other in TrackerServiceId.values) {
      final m = _mappingsByTracker[other]?[bookmark.key];
      if (m != null && m.titleSnapshot.trim().isNotEmpty) {
        add(stripEditionTags(m.titleSnapshot));
        add(m.titleSnapshot);
      }
    }

    // Prefer enriched AniList metadata (from batch idMal/alias lookup) and
    // instant in-memory metadata cache (zero extra per-title network I/O).
    final meta = enrichedMeta ??
        MangaMetadataService.instance.getCached(
          bookmark.sourceId,
          bookmark.sourceKey,
        );
    if (meta != null) {
      add(meta.titleEnglish);
      add(meta.titleRomaji);
      add(meta.titleUserPreferred);
      for (final syn in meta.synonyms) {
        add(syn);
      }
    }

    // Subtitle-stripped prefix & leading-prefix fallbacks (e.g.
    // "Pick Me Up: Infinite Gacha" -> "Pick Me Up", long LN titles -> 4 words).
    add(subtitlePrefixOf(cleaned));
    add(leadingSearchPrefix(cleaned));
    if (meta != null) {
      add(subtitlePrefixOf(meta.titleEnglish));
      add(subtitlePrefixOf(meta.titleRomaji));
      add(leadingSearchPrefix(meta.titleRomaji));
    }

    return out;
  }

  /// Batch-fetches AniList metadata (including official `idMal` and all
  /// English/Romaji/Native synonyms) for bookmarks already linked to AniList
  /// in chunks of 50 (1-2 GraphQL calls for an entire library).
  Future<Map<int, UnifiedMangaMetadata>> _batchFetchAniListMetadataForTargets(
    List<Bookmark> targets,
  ) async {
    final aniListIds = {
      for (final b in targets)
        if (_mappingsByKey[b.key] != null &&
            _mappingsByKey[b.key]!.trackerMangaId > 0)
          _mappingsByKey[b.key]!.trackerMangaId,
    }.toList(growable: false);
    if (aniListIds.isEmpty) return const {};

    final out = <int, UnifiedMangaMetadata>{};
    const chunkSize = 50;
    for (var i = 0; i < aniListIds.length; i += chunkSize) {
      if (_disposed) break;
      final chunk = aniListIds.sublist(
        i,
        (i + chunkSize).clamp(0, aniListIds.length),
      );
      try {
        final fetched = await _api.fetchMediaRichByIds(chunk, priority: true);
        out.addAll(fetched);
      } catch (_) {
        // Best-effort enrichment; fall back to local title queries on failure.
        break;
      }
    }
    return out;
  }

  /// Matches every unlinked bookmark in the local Koma library against
  /// [service], binds each high-confidence match, and pushes local reading
  /// progress, status, and ratings to [service].
  ///
  /// Uses zero-search fast paths when `bookmark.malId > 0` (for MAL) or when
  /// the title already exists on [service]'s remote list, and streams live
  /// progress via [libraryPushProgressFor].
  Future<LibraryPushProgress> syncLibraryToTracker(
    TrackerServiceId service,
  ) {
    final existing = _inFlightLibraryPushes[service];
    if (existing != null) return existing;

    final future = _runSyncLibraryToTracker(service);
    _inFlightLibraryPushes[service] = future;
    unawaited(future.whenComplete(() {
      _inFlightLibraryPushes.remove(service);
    }));
    return future;
  }

  Future<LibraryPushProgress> _runSyncLibraryToTracker(
    TrackerServiceId service,
  ) async {
    final bookmarks = _bookmarks;
    if (!isConnectedTo(service) || bookmarks == null) {
      return LibraryPushProgress(
        service: service,
        total: 0,
        processed: 0,
        linked: 0,
        skipped: 0,
      );
    }

    final mapped = _mappingsByTracker[service]!;
    final targets = [
      for (final b in bookmarks.all)
        if (b.title.trim().isNotEmpty && !mapped.containsKey(b.key)) b,
    ];
    if (targets.isEmpty) {
      await syncService(service);
      return LibraryPushProgress(
        service: service,
        total: 0,
        processed: 0,
        linked: 0,
        skipped: 0,
      );
    }

    _cancelledLibraryPushes.remove(service);
    _serviceErrors.remove(service);
    var processed = 0;
    var linked = 0;
    var skipped = 0;
    var cancelled = false;

    void emit(String currentTitle) {
      if (_disposed) return;
      _libraryPushProgress[service] = LibraryPushProgress(
        service: service,
        total: targets.length,
        processed: processed,
        linked: linked,
        skipped: skipped,
        currentTitle: currentTitle,
        cancelled: cancelled,
      );
      notifyListeners();
    }

    emit(targets.first.title);

    // Fetch existing remote list once so titles already on the tracker link
    // immediately without per-title search or GET requests.
    List<AniListMediaListEntry> remoteEntries = const [];
    var remoteListLoaded = false;
    try {
      remoteEntries = await fetchLibraryEntries(service: service);
      remoteListLoaded = true;
    } catch (_) {}
    final remoteByMediaId = {
      for (final e in remoteEntries) e.media.id: e,
    };
    final remoteClusters = <(AniListMediaListEntry, TitleCluster)>[
      for (final e in remoteEntries)
        (e, TitleCluster(e.media.searchableTitles)),
    ];

    // Batch-enrich AniList-linked titles in 1-2 GraphQL calls so MAL gets
    // exact official `idMal` cross-walks (zero ambiguity) and Kitsu/MU get
    // full English/Romaji/Native synonyms.
    final aniListMetaById = service == TrackerServiceId.anilist
        ? const <int, UnifiedMangaMetadata>{}
        : await _batchFetchAniListMetadataForTargets(targets);

    try {
      for (final bookmark in targets) {
        if (_disposed ||
            _cancelledLibraryPushes.contains(service) ||
            !isConnectedTo(service)) {
          cancelled = true;
          break;
        }
        emit(bookmark.title);

        if (mapped.containsKey(bookmark.key)) {
          processed++;
          continue;
        }

        final aniListId = _mappingsByKey[bookmark.key]?.trackerMangaId ?? 0;
        final enrichedMeta = aniListId > 0 ? aniListMetaById[aniListId] : null;
        final cachedMeta = enrichedMeta ??
            MangaMetadataService.instance.getCached(
              bookmark.sourceId,
              bookmark.sourceKey,
            );
        final cachedBridge = cachedMeta == null
            ? MangaMetadataService.instance.getCachedTitleBridge(
                title: bookmark.title,
                sourceId: bookmark.sourceId,
                sourceKey: bookmark.sourceKey,
              )
            : null;
        final resolvedMalId = bookmark.malId > 0
            ? bookmark.malId
            : (cachedMeta?.malId ?? cachedBridge?.malId ?? 0);

        final localQueries = _localQueriesForBulkPush(
          bookmark,
          enrichedMeta: enrichedMeta,
        );
        if (cachedBridge != null) {
          for (final t in cachedBridge.allTitles) {
            if (!localQueries.any((q) => q.toLowerCase() == t.toLowerCase())) {
              localQueries.add(t);
            }
          }
        }
        final targetCluster = TitleCluster(localQueries);
        var didLink = false;

        try {
          // Fast path 1: direct official MAL ID (from bookmark or AniList idMal cross-walk).
          if (service == TrackerServiceId.mal && resolvedMalId > 0) {
            final bound = await bindTrackerToBookmark(
              service: TrackerServiceId.mal,
              bookmarkKey: bookmark.key,
              target: TrackerSearchResult(
                service: TrackerServiceId.mal,
                remoteId: resolvedMalId,
                title: cachedMeta?.displayTitle().isNotEmpty == true
                    ? cachedMeta!.displayTitle()
                    : bookmark.title,
                coverUrl: cachedMeta?.coverUrl.isNotEmpty == true
                    ? cachedMeta!.coverUrl
                    : bookmark.coverUrl,
                totalChapters: cachedMeta?.totalChapters,
              ),
              prefetchedRemote: remoteByMediaId[resolvedMalId],
              skipRemoteRead: remoteListLoaded,
            );
            didLink = bound != null;
          }

          // Fast path 2: title already exists on this tracker's remote list.
          if (!didLink && remoteClusters.isNotEmpty) {
            AniListMediaListEntry? matchedRemote;
            var bestRemoteScore = 0.0;
            var runnerUpRemoteScore = 0.0;
            for (final (entry, cluster) in remoteClusters) {
              if (cluster.normalizedMatches(targetCluster)) {
                matchedRemote = entry;
                bestRemoteScore = 1.0;
                break;
              }
              final score = cluster.fuzzyScoreAgainst(targetCluster);
              if (score > bestRemoteScore) {
                runnerUpRemoteScore = bestRemoteScore;
                bestRemoteScore = score;
                matchedRemote = entry;
              } else if (score > runnerUpRemoteScore) {
                runnerUpRemoteScore = score;
              }
            }
            final remoteAccepted = matchedRemote != null &&
                (bestRemoteScore >= 0.85 ||
                    (bestRemoteScore >= 0.78 &&
                        bestRemoteScore - runnerUpRemoteScore >= 0.06));
            if (remoteAccepted) {
              if (service == TrackerServiceId.anilist) {
                final created = await _trackBookmark(
                  bookmark.key,
                  matchedRemote.media.id,
                  pushInitial: true,
                );
                if (created != null) {
                  _unmappedKeys.remove(bookmark.key);
                  didLink = true;
                }
              } else {
                final bound = await bindTrackerToBookmark(
                  service: service,
                  bookmarkKey: bookmark.key,
                  target: TrackerSearchResult(
                    service: service,
                    remoteId: matchedRemote.media.id,
                    title: matchedRemote.media.titleUserPreferred.isNotEmpty
                        ? matchedRemote.media.titleUserPreferred
                        : bookmark.title,
                    coverUrl: matchedRemote.media.coverUrl,
                    totalChapters: matchedRemote.media.totalChapters,
                  ),
                  prefetchedRemote: matchedRemote,
                  skipRemoteRead: true,
                );
                didLink = bound != null;
              }
            }
          }

          // Search path: query tracker API with up to 4 clean title variants
          // (exact match, >= 0.85, or >= 0.78 with clear >= 0.06 runner-up lead).
          if (!didLink) {
            TrackerSearchResult? bestHit;
            var bestScore = 0.0;
            var runnerUpScore = 0.0;
            for (final query in localQueries.take(4)) {
              if (_disposed ||
                  _cancelledLibraryPushes.contains(service) ||
                  !isConnectedTo(service)) {
                cancelled = true;
                break;
              }
              final hits = await searchTrackerManga(
                service,
                query,
                bookmarkKey: bookmark.key,
                sourceId: bookmark.sourceId,
                sourceKey: bookmark.sourceKey,
              );
              // Expand target cluster with any newly bridged Romaji/English
              // aliases so Romaji hits returned via the bridge match 1.0.
              final bridgedNow =
                  _titleBridgeCache[normalizeMangaTitle(bookmark.title)] ??
                      MangaMetadataService.instance.getCachedTitleBridge(
                        title: bookmark.title,
                        sourceId: bookmark.sourceId,
                        sourceKey: bookmark.sourceKey,
                      );
              final effectiveTarget = bridgedNow != null
                  ? TitleCluster([...localQueries, ...bridgedNow.allTitles])
                  : targetCluster;
              TrackerSearchResult? oneShotExact;
              for (final hit in hits) {
                final cluster = TitleCluster([hit.title, ...hit.altTitles]);
                if (cluster.normalizedMatches(effectiveTarget)) {
                  if (!_isOneShotMediaType(hit.mediaType)) {
                    bestHit = hit;
                    bestScore = 1.0;
                    break;
                  }
                  oneShotExact ??= hit;
                  continue;
                }
                final score = cluster.fuzzyScoreAgainst(effectiveTarget);
                if (score > bestScore) {
                  if (bestHit != null && bestHit.remoteId != hit.remoteId) {
                    runnerUpScore = bestScore;
                  }
                  bestScore = score;
                  bestHit = hit;
                } else if (bestHit != null &&
                    bestHit.remoteId != hit.remoteId &&
                    score > runnerUpScore) {
                  runnerUpScore = score;
                }
              }
              if (bestScore < 1.0 && oneShotExact != null) {
                bestHit = oneShotExact;
                bestScore = 1.0;
              }
              if (bestScore >= 0.88) break;
            }
            if (cancelled) break;

            final searchAccepted = bestHit != null &&
                (bestScore >= 0.85 ||
                    (bestScore >= 0.78 && bestScore - runnerUpScore >= 0.06));
            if (searchAccepted) {
              if (service == TrackerServiceId.anilist) {
                final created = await _trackBookmark(
                  bookmark.key,
                  bestHit.remoteId,
                  pushInitial: true,
                );
                if (created != null) {
                  _unmappedKeys.remove(bookmark.key);
                  didLink = true;
                }
              } else {
                final bound = await bindTrackerToBookmark(
                  service: service,
                  bookmarkKey: bookmark.key,
                  target: bestHit,
                  prefetchedRemote: remoteByMediaId[bestHit.remoteId],
                  skipRemoteRead: remoteListLoaded,
                );
                didLink = bound != null;
              }
            }
          }
        } catch (e) {
          // Stop early if auth expired mid-batch; otherwise skip this title
          // and keep going.
          if (!isConnectedTo(service)) {
            cancelled = true;
            break;
          }
        }

        processed++;
        if (didLink) {
          linked++;
        } else {
          skipped++;
        }
        emit(bookmark.title);
      }
    } finally {
      _libraryPushProgress.remove(service);
      _cancelledLibraryPushes.remove(service);
      if (!_disposed) {
        notifyListeners();
      }
    }

    if (linked > 0 && isConnectedTo(service) && !_disposed) {
      await syncService(service);
    }

    return LibraryPushProgress(
      service: service,
      total: targets.length,
      processed: processed,
      linked: linked,
      skipped: skipped,
      cancelled: cancelled,
    );
  }
}
