// ignore_for_file: unnecessary_non_null_assertion
/// UI-facing facade over the tracker module: connection lifecycle, sync
/// triggers, import operations, simultaneous multi-tracker fan-out, and lookup
/// maps for badges across AniList, MyAnimeList, Kitsu, and MangaUpdates.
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
import '../tracker/anilist/anilist_oauth.dart' show anilistClientSecret;
import '../tracker/kitsu/kitsu_tracker_api.dart';
import '../tracker/mal/mal_tracker_api.dart';
import '../tracker/mangaupdates/mangaupdates_tracker_api.dart';
import '../tracker/matching/import_runner.dart';
import '../tracker/matching/match_engine.dart';
import '../tracker/matching/title_matcher.dart';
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
    KitsuTrackerApiClient? kitsuApi,
    MangaUpdatesTrackerApiClient? mangaUpdatesApi,
    TrackerRepository? repository,
    TrackerTokenStore? tokenStore,
    TrackerSettingsStore? settings,
    SyncEngine? engine,
    ConnectivityMonitor? connectivityMonitor,
  })  : _api = api ?? AniListApiClient.shared,
        _malApiOverride = malApi,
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

  final String uid;
  CatalogProvider? _catalog;
  BookmarkProvider? _bookmarks;
  final AniListApiClient _api;
  final MalTrackerApiClient? _malApiOverride;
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
  KitsuTrackerApiClient get _kitsuApi =>
      _kitsuApiOverride ?? KitsuTrackerApiClient.shared;
  MangaUpdatesTrackerApiClient get _muApi =>
      _muApiOverride ?? MangaUpdatesTrackerApiClient.shared;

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
  bool get syncing => _syncing;
  SyncReport? get lastReport => _lastReport;
  String? lastError;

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

  int _resolveLocalProgress(Bookmark? row) =>
      parseChapterNumber(row?.lastChapterLabel ?? '')?.floor() ?? 0;

  DateTime _defaultStartDate() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  Future<void> _onBookmarkSaved(String key) async {
    if (!hasAnyConnectedTracker || !_settings.autoTrackOnSave) return;
    final row = _bookmarks?.progressFor(key);
    if (row == null || row.title.isEmpty) return;

    final gate = Completer<void>();
    _inFlightAutoTrack[key] = gate;
    try {
      final tasks = <Future<void>>[];

      if (isConnectedTo(TrackerServiceId.anilist) &&
          _settings.isAutoTrackEnabledFor(TrackerServiceId.anilist) &&
          !_mappingsByKey.containsKey(key)) {
        tasks.add(() async {
          final mediaId = await _resolveAniListMediaId(
            row.title,
            null,
            sourceId: row.sourceId,
            sourceKey: row.sourceKey,
          );
          if (mediaId == null) return;
          if (_mappingsByKey.containsKey(key)) return;
          final created =
              await _trackBookmark(key, mediaId, pushInitial: true);
          if (created != null) _unmappedKeys.remove(key);
        }().catchError((_) {}));
      }

      for (final service in _secondaryServices) {
        if (!isConnectedTo(service) ||
            !_settings.isAutoTrackEnabledFor(service) ||
            (_mappingsByTracker[service]?.containsKey(key) ?? false)) {
          continue;
        }
        tasks.add(() async {
          final match = await _resolveSecondaryAutoTrackMatch(
            service,
            row.title,
            sourceId: row.sourceId,
            sourceKey: row.sourceKey,
          );
          if (match == null) return;
          if (_mappingsByTracker[service]?.containsKey(key) ?? false) return;
          await bindTrackerToBookmark(
            service: service,
            bookmarkKey: key,
            target: match,
          );
        }().catchError((_) {}));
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

  Future<TrackerSearchResult?> _resolveSecondaryAutoTrackMatch(
    TrackerServiceId service,
    String title, {
    String? sourceId,
    String? sourceKey,
  }) async {
    final candidates = await _candidateQueriesForAutoTrack(
      title,
      sourceId: sourceId,
      sourceKey: sourceKey,
    );
    if (candidates.isEmpty) return null;
    final target = TitleCluster(candidates);
    try {
      TrackerSearchResult? bestOverall;
      var bestOverallScore = 0.0;
      for (final query in candidates) {
        final folded = foldTypographicPunctuation(query);
        if (folded.trim().isEmpty) continue;
        final results = await searchTrackerManga(service, folded);
        if (results.isEmpty) continue;
        TrackerSearchResult? best;
        var bestScore = 0.0;
        for (final hit in results) {
          final cluster = TitleCluster([hit.title]);
          if (cluster.normalizedMatches(target)) return hit;
          final score = cluster.fuzzyScoreAgainst(target);
          if (score > bestScore) {
            bestScore = score;
            best = hit;
          }
        }
        if (bestScore > bestOverallScore) {
          bestOverallScore = bestScore;
          bestOverall = best;
        }
        if (bestOverallScore >= 0.9) break;
      }
      return bestOverallScore >= 0.9 ? bestOverall : null;
    } catch (_) {
      return null;
    }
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
        if (loaded != null) {
          _accounts[service] = loaded;
          KomaImageCaches.prewarmAvatar(loaded.avatarUrl);
        } else {
          _accounts.remove(service);
        }
        final mappings = await _repository.fetchMappings(uid, service.id);
        _absorbMappingsFor(service, mappings, notify: false);
      }
      notifyListeners();
      if (isConnected) {
        unawaited(_sync.flushOutbox(uid: uid).catchError((_) {}));
      }
      if (_secondaryServices.any(isConnectedTo)) {
        unawaited(flushSecondaryOutbox().catchError((_) {}));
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
    _lastReport = null;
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
      await _repository.saveAccount(uid, acct);
      notifyListeners();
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
      await _repository.saveAccount(uid, acct);
      notifyListeners();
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
      await _repository.saveAccount(uid, acct);
      notifyListeners();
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
      _lastReport = null;
      _positionAttempts.clear();
    }
    try {
      await _repository.deleteAccount(uid, service.id);
    } catch (_) {}
    _accounts.remove(service);
    lastError = null;
    notifyListeners();
  }

  Future<void> disconnect() => disconnectService(TrackerServiceId.anilist);

  // ---- sync ----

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
      lastError = e.toString();
    } finally {
      _syncing = false;
      notifyListeners();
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
    final since = _account?.lastSyncAt;
    if (since != null && DateTime.now().difference(since) < window) return;
    await syncNow();
  }

  // ---- per-manga multi-tracker management ----

  static const List<TrackerServiceId> _secondaryServices = [
    TrackerServiceId.mal,
    TrackerServiceId.kitsu,
    TrackerServiceId.mangaupdates,
  ];

  Future<List<TrackerSearchResult>> searchTrackerManga(
    TrackerServiceId service,
    String query,
  ) async {
    final clean = query.trim();
    if (clean.isEmpty) return const [];
    switch (service) {
      case TrackerServiceId.anilist:
        final token = await _tokens.readAniListToken() ?? '';
        final hits = await _api.searchMedia(accessToken: token, query: clean);
        return [
          for (final m in hits)
            TrackerSearchResult(
              service: TrackerServiceId.anilist,
              remoteId: m.id,
              title: m.titleUserPreferred.isNotEmpty
                  ? m.titleUserPreferred
                  : (m.titleEnglish.isNotEmpty ? m.titleEnglish : m.titleRomaji),
              coverUrl: m.coverUrl,
              totalChapters: m.totalChapters,
            ),
        ];
      case TrackerServiceId.mal:
        final hits = await _withMalToken(
          (token) => _malApi.searchManga(accessToken: token, query: clean),
        );
        return hits ?? const [];
      case TrackerServiceId.kitsu:
        return _kitsuApi.searchManga(query: clean);
      case TrackerServiceId.mangaupdates:
        return _muApi.searchManga(query: clean);
    }
  }

  /// Links [service] manga [target] to local [bookmarkKey] so future reading,
  /// status, and rating updates fan out to [service] alongside other trackers.
  Future<TrackerMangaMapping?> bindTrackerToBookmark({
    required TrackerServiceId service,
    required String bookmarkKey,
    required TrackerSearchResult target,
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

    if (isConnectedTo(service)) {
      try {
        switch (service) {
          case TrackerServiceId.mal:
            final existing = await _withMalToken(
              (t) => _malApi.fetchMangaEntry(
                accessToken: t,
                mangaId: target.remoteId,
              ),
            );
            if (existing != null) {
              if (existing.progress > progress) progress = existing.progress;
              if (score100 <= 0 && existing.score100 > 0) {
                score100 = existing.score100;
              }
              if (existing.status != null && row?.status.isEmpty == true) {
                status = existing.status!;
              }
            }
          case TrackerServiceId.kitsu:
            final uidInt = _accounts[TrackerServiceId.kitsu]?.trackerUserId ?? 0;
            if (uidInt <= 0) break;
            final existing = await _withKitsuToken(
              (t) => _kitsuApi.fetchLibraryEntry(
                accessToken: t,
                userId: '$uidInt',
                mangaId: target.remoteId,
              ),
            );
            if (existing != null) {
              remoteEntryId = existing.entryId;
              if (existing.progress > progress) progress = existing.progress;
              if (score100 <= 0 && existing.score100 > 0) {
                score100 = existing.score100;
              }
              if (existing.status != null && row?.status.isEmpty == true) {
                status = existing.status!;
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
              if (existing.progress > progress) progress = existing.progress;
              if (row?.status.isEmpty == true) {
                status = existing.status;
              }
            }
          case TrackerServiceId.anilist:
            break;
        }
      } catch (_) {
        // Proceed with local binding even if initial remote read hiccups.
      }
    }

    final startDate = _defaultStartDate();
    final mapping = TrackerMangaMapping(
      tracker: service.id,
      trackerMangaId: target.remoteId,
      bookmarkKey: bookmarkKey,
      sourceId: row?.sourceId ?? '',
      sourceKey: row?.sourceKey ?? '',
      titleSnapshot: target.title,
      coverUrl: target.coverUrl.isNotEmpty ? target.coverUrl : (row?.coverUrl ?? ''),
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

    await _repository.saveMapping(uid, mapping);
    _mappingsByTracker[service]![bookmarkKey] = mapping;
    if (service == TrackerServiceId.anilist) {
      _unmappedKeys.remove(bookmarkKey);
    }
    notifyListeners();

    if (isConnectedTo(service)) {
      if (service == TrackerServiceId.anilist) {
        unawaited(
          _sync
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
              .catchError((_) => false),
        );
      } else {
        // Await the initial upsert so Kitsu's remoteEntryId and MangaUpdates'
        // exists marker are persisted before follow-up taps can create duplicates.
        await _pushSecondaryUpdate(
          service: service,
          mapping: mapping,
          status: status,
          progress: progress > 0 ? progress : null,
          score100: (_settings.syncRatings && score100 > 0) ? score100 : null,
          startedAt: startDate,
        ).catchError((_) => false);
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
    if (existing == null) return;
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
    }

    if (!ok) return false;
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
        final results =
            await _api.searchMedia(accessToken: token, query: folded);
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
      } catch (_) {}
    }
    for (final shortened in shortenedSearchQueries(primary)) {
      add(shortened);
    }
    return out;
  }

  Future<TrackerMangaMapping?> _trackBookmark(
    String bookmarkKey,
    int mediaId, {
    TrackerStatus? initialStatus,
    bool pushInitial = false,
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
    await _repository.saveMapping(uid, mapping);
    _mappingsByKey[bookmarkKey] = mapping;
    notifyListeners();
    if (pushInitial && isConnected) {
      await _sync.pushEntry(
        uid: uid,
        mapping: mapping,
        status: resolvedStatus,
        progress: localProgress > 0 ? localProgress : null,
        score100: (_settings.syncRatings && row.score100 > 0)
            ? row.score100
            : null,
        startedAt: startDate,
      );
    }
    return mapping;
  }

  // ---- import ----

  Future<List<AniListMediaListEntry>> fetchLibraryEntries() async {
    final token = await _tokens.readAniListToken();
    final account = _account;
    if (token == null || account == null) return const [];
    return _api.fetchLibrary(
      accessToken: token,
      userId: account.trackerUserId,
    );
  }

  Future<Map<String, SourceMatch?>> discoverAvailability(
    AniListMedia media,
  ) async {
    final cached = _availability[media.id];
    if (cached != null) return cached;
    final catalog = _catalog;
    if (catalog == null) return const {};
    final matches = await matchAcrossSources(
      media: media,
      orderedSources: catalog.orderedSources,
    );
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
      mediaChapters: entry.media.totalChapters,
      lastPushedProgress: entry.progress,
      lastSyncedAt: DateTime.now(),
      state: TrackerMappingState.ok,
    );
    await _repository.saveMapping(uid, mapping);
    _mappingsByKey[key] = mapping;
    notifyListeners();

    unawaited(resolvePendingPosition(key));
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

  TrackerMangaMapping? mappingForMediaId(int mediaId) {
    for (final m in _mappingsByKey.values) {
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

  Future<void> resolvePendingPosition(String bookmarkKey) async {
    final mapping = _mappingsByKey[bookmarkKey];
    final bookmarks = _bookmarks;
    final catalog = _catalog;
    if (mapping == null || bookmarks == null || catalog == null) return;
    final row = bookmarks.progressFor(bookmarkKey);
    if (row == null) return;
    final localNumber = parseChapterNumber(row.lastChapterLabel)?.floor() ?? 0;
    if (mapping.progress <= localNumber) return;
    if (!_positionAttempts.add(bookmarkKey)) return;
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

  void cancelBulkImport() {
    _activeBulkImport?.cancel();
  }
}
