import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/chapter.dart';
import '../providers/bookmark_provider.dart';
import 'chapter_source.dart';
import 'comic_info_xml.dart';
import 'crash_log_service.dart';
import 'download_cleanup_prefs.dart';
import 'download_notification_manager.dart';
import 'download_store.dart';
import 'koma_database.dart';

/// Lifecycle of one chapter download, as the UI reads it.
enum DownloadTaskStatus { none, queued, active, failed, downloaded }

/// Pages-done / pages-total for the ACTIVE task, null otherwise.
class DownloadProgress {
  const DownloadProgress({required this.done, required this.total});

  final int done;
  final int total;
}

/// Structured representation of an active or queued chapter download.
class DownloadQueueItem {
  const DownloadQueueItem({
    required this.key,
    required this.chapterId,
    required this.chapterLabel,
    required this.chapterNumber,
    required this.mangaTitle,
    required this.coverUrl,
    required this.sourceId,
    required this.isActive,
    this.progressDone = 0,
    this.progressTotal = 0,
  });

  final String key;
  final String chapterId;
  final String chapterLabel;
  final double chapterNumber;
  final String mangaTitle;
  final String coverUrl;
  final String sourceId;
  final bool isActive;
  final int progressDone;
  final int progressTotal;
}

/// Fetches one page image. Injectable so tests run network-free; the
/// production implementation pulls bytes through Dio with the source's
/// image headers ([ChapterSource.imageHeaders]).
typedef PageFetcher = Future<Uint8List> Function(
    String url, Map<String, String> headers);

/// Variant of [PageFetcher] that receives a [CancelToken] so in-flight HTTP
/// reads abort immediately when the user cancels a chapter or clears the queue.
typedef CancellablePageFetcher = Future<Uint8List> Function(
    String url, Map<String, String> headers, CancelToken cancelToken);

/// Queries free storage bytes for [path], returning `-1` when unknown.
///
/// Mirrors Mihon's `DiskUtil.getAvailableStorageSpace` `-1L` convention so an
/// unavailable volume query never blocks downloads.
typedef AvailableSpaceProvider = Future<int> Function(String path);

class _InsufficientStorageException implements Exception {
  const _InsufficientStorageException({
    required this.availableBytes,
    required this.requiredBytes,
  });

  final int availableBytes;
  final int requiredBytes;

  String get userMessage {
    final availMb = (availableBytes / (1024 * 1024)).floor();
    final reqMb = (requiredBytes / (1024 * 1024)).ceil();
    return 'Insufficient storage space ($availMb MB available; at least $reqMb MB required).';
  }
}

Future<Uint8List> dioPageFetcher(
  Dio dio,
  String url,
  Map<String, String> headers, {
  CancelToken? cancelToken,
}) async {
  final response = await dio.get<List<int>>(
    url,
    cancelToken: cancelToken,
    options: Options(headers: headers, responseType: ResponseType.bytes),
  );
  final data = response.data;
  if (data == null) {
    throw DioException.connectionError(
        requestOptions: response.requestOptions, reason: 'empty body');
  }
  return Uint8List.fromList(data);
}

class _Task {
  _Task({
    required this.key,
    required this.source,
    required this.entry,
    required this.chapter,
  });

  final String key;
  final ChapterSource source;
  final SourceEntry entry;
  final Chapter chapter;
  final CancelToken cancelToken = CancelToken();
  bool cancelled = false;
  int done = 0;
  int total = 0;

  String get id => chapter.id;

  void cancel([String reason = 'cancelled']) {
    cancelled = true;
    if (!cancelToken.isCancelled) {
      cancelToken.cancel(reason);
    }
  }
}

class _CancelledException implements Exception {
  const _CancelledException();
}

/// Summary of downloaded chapters that are already marked as read.
class ReadDownloadsSummary {
  const ReadDownloadsSummary({
    required this.chapterCount,
    required this.totalBytes,
    required this.chapterIdsByTitle,
  });

  static const ReadDownloadsSummary empty = ReadDownloadsSummary(
    chapterCount: 0,
    totalBytes: 0,
    chapterIdsByTitle: {},
  );

  final int chapterCount;
  final int totalBytes;
  final Map<String, List<String>> chapterIdsByTitle;

  bool get isEmpty => chapterCount == 0;
}

/// Sequential Mihon-style download queue.
///
/// One chapter at a time: resolve the page-url list via
/// [ChapterSource.pages], then fetch each image with a per-host politeness gap
/// and write it under `<root>/<key>/<chapterId>/<idx><ext>`. A chapter is recorded in the
/// [DownloadStore] only when ALL pages are on disk; failure or cancel
/// deletes the chapter's partial directory, so a partial download can
/// never surface as "downloaded".
class DownloadService extends ChangeNotifier {
  DownloadService({
    required this.store,
    Directory? root,
    Future<Directory> Function()? rootResolver,
    bool deferInit = false,
    this.sources = const [],
    this.sourceResolver,
    DownloadNotificationManager? notificationManager,
    PageFetcher? fetcher,
    CancellablePageFetcher? cancellableFetcher,
    Future<void> Function(Duration duration)? delay,
    DateTime Function()? now,
    AvailableSpaceProvider? availableSpaceProvider,
    int Function()? maxConcurrentPagesPerHostProvider,
    // ignore: prefer_initializing_formals
    KomaDatabase? database,
    // ignore: prefer_initializing_formals
    Future<bool> Function()? canDownloadNow,
  })  : assert(root != null || rootResolver != null,
            'Provide either an eager root or a deferred rootResolver'),
        _root = root,
        _rootResolver = rootResolver,
        // ignore: prefer_initializing_formals
        _database = database,
        // ignore: prefer_initializing_formals
        _canDownloadNow = canDownloadNow,
        notificationManager =
            notificationManager ?? NoOpDownloadNotificationManager(),
        _fetcher = cancellableFetcher ??
            (fetcher != null
                ? (url, headers, _) => fetcher(url, headers)
                : _defaultFetcher),
        _delay = delay ?? _sleep,
        _now = now ?? DateTime.now,
        _availableSpace = availableSpaceProvider ?? _defaultAvailableSpace,
        // ignore: prefer_initializing_formals
        _maxConcurrentPagesPerHostProvider = maxConcurrentPagesPerHostProvider {
    if (!deferInit) {
      unawaited(initialize());
    }
  }

  final DownloadStore store;
  final KomaDatabase? _database;
  final Future<bool> Function()? _canDownloadNow;
  Directory? _root;
  final Future<Directory> Function()? _rootResolver;

  static const String wifiOnlyPrefKey = 'koma_downloads_wifi_only';
  static const String persistedQueueKey = 'download_queue_v1';

  /// Resolved download directory, falling back to `./downloads` only if a
  /// caller reads it synchronously before [initialize] completes.
  Directory get root => _root ?? Directory('./downloads');

  /// Null until [root] is eagerly supplied or [initialize] resolves
  /// [_rootResolver]. Used by [DownloadAwareCacheManager] to fall back cleanly
  /// to the network cache during the first milliseconds of cold boot.
  Directory? get resolvedRoot => _root;

  Future<void>? _initFuture;

  /// Idempotently resolves the download root directory, loads [store] once,
  /// and sweeps leftover partial files. Safe to call from startup background
  /// tasks or awaited automatically by mutations.
  Future<void> initialize() => _initFuture ??= _doInitialize();

  Future<void> _doInitialize() async {
    await Future.wait<void>([
      if (_root == null && _rootResolver != null)
        _rootResolver().then<void>((d) => _root = d).catchError((Object _) {
          _root ??= Directory('./downloads');
        }),
      store.load().catchError((Object _) {}),
      SharedPreferences.getInstance().then<void>((prefs) {
        _wifiOnly = prefs.getBool(wifiOnlyPrefKey) ?? false;
      }).catchError((Object _) {}),
    ]);
    _root ??= Directory('./downloads');
    await sweepOrphans();
    _notify();
  }

  /// Sources this service can download from.
  final List<ChapterSource> sources;
  final ChapterSource? Function(String id)? sourceResolver;

  /// Manager for background notifications and foreground service persistence.
  final DownloadNotificationManager notificationManager;
  final CancellablePageFetcher _fetcher;
  final Future<void> Function(Duration duration) _delay;

  /// Clock seam. The politeness gap is computed from wall-clock time, so a
  /// test that asserts on it is inherently racy under load: enough elapsed
  /// time between two pages and the gap is already satisfied, which skips the
  /// delay entirely. Injecting the clock makes that deterministic.
  final DateTime Function() _now;
  final AvailableSpaceProvider _availableSpace;
  final int Function()? _maxConcurrentPagesPerHostProvider;

  int get maxConcurrentPagesPerHost {
    final raw = _maxConcurrentPagesPerHostProvider?.call() ??
        DownloadCleanupPrefs.instance.maxConcurrentPagesPerHost;
    return raw.clamp(
      DownloadCleanupPrefs.minConcurrentPagesPerHost,
      DownloadCleanupPrefs.maxConcurrentPagesPerHostLimit,
    );
  }

  static const MethodChannel _storageChannel = MethodChannel('koma/storage');

  /// Minimum free disk headroom before starting a chapter download
  /// (Mihon's `MIN_DISK_SPACE = 200 MB`).
  static const int minFreeDiskBytes = 200 * 1024 * 1024;

  /// Fallback per-page estimate before completed chapters establish an observed
  /// average.
  static const int defaultEstimatedBytesPerPage = 250 * 1024;

  static const _defaultGap = Duration(milliseconds: 300);
  static const _jitter = Duration(milliseconds: 150);

  /// Maximum number of distinct sources downloading concurrently. Each source
  /// is still strictly serialized (1 active chapter per source) so host rate
  /// limits and Cloudflare gates are respected.
  static const int maxConcurrentSources = 3;

  final Map<String, DateTime> _lastRequest = {};
  final Map<String, List<DateTime>> _recentHostRequests = {};
  final Map<String, int> _inFlightByHost = {};
  final Map<String, List<Completer<void>>> _hostWaiters = {};
  final Random _random = Random();

  final List<_Task> _queue = [];
  final Map<String, _Task> _activeBySource = {};
  final Map<String, Future<void>> _activeFutures = {};
  final Set<String> _failed = {};
  final Map<String, String> _failureMessages = {};
  String? _lastErrorMessage;
  int _observedBytes = 0;
  int _observedPages = 0;
  Completer<void>? _idleCompleter;
  bool _disposed = false;
  bool _paused = false;
  bool _wifiOnly = false;
  bool _checkingNetwork = false;
  String? _pausedReason;

  bool get wifiOnly => _wifiOnly;
  String? get pausedReason => _pausedReason;

  Future<void> setWifiOnly(bool value) async {
    if (_wifiOnly == value) return;
    _wifiOnly = value;
    if (!value) {
      _pausedReason = null;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(wifiOnlyPrefKey, value);
    } catch (_) {}
    _notify();
    if (!_disposed && !_paused && _queue.isNotEmpty) {
      _pump();
    }
  }

  /// Re-evaluates the queue when device connectivity returns or changes.
  void onConnectivityChanged() {
    if (_disposed || _paused || _queue.isEmpty) return;
    _pump();
  }

  /// Most recent human-readable failure reason (e.g. insufficient storage),
  /// or null if no failure has occurred.
  String? get lastErrorMessage => _lastErrorMessage;

  /// Human-readable failure reason for a specific failed chapter, if recorded.
  String? failureMessage(String key, String chapterId) =>
      _failureMessages['$key\x00$chapterId'];

  /// Required free bytes before downloading a chapter with [pageCount] pages:
  /// enforces at least [minFreeDiskBytes] (200 MB) and scales up automatically
  /// for large multi-hundred-page chapters using observed bytes/page.
  int requiredBytesForChapter(int pageCount) {
    final avgPerPage = _observedPages > 0
        ? (_observedBytes ~/ _observedPages).clamp(32 * 1024, 4 * 1024 * 1024)
        : defaultEstimatedBytesPerPage;
    final projected = pageCount <= 0
        ? 0
        : ((pageCount * avgPerPage) * 1.25).ceil();
    return projected > minFreeDiskBytes ? projected : minFreeDiskBytes;
  }

  static Future<int> _defaultAvailableSpace(String path) async {
    if (kIsWeb || !Platform.isAndroid) return -1;
    try {
      final bytes = await _storageChannel
          .invokeMethod<int>('getAvailableBytes', {'path': path})
          .timeout(const Duration(seconds: 5));
      return bytes ?? -1;
    } catch (_) {
      return -1;
    }
  }

  int _totalBatchCount = 0;
  int _completedBatchCount = 0;
  int _failedBatchCount = 0;
  DateTime _lastNotificationUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  int get totalBatchCount => _totalBatchCount;
  int get completedBatchCount => _completedBatchCount;

  bool get isPaused => _paused;

  DownloadQueueItem? get currentItem {
    if (_activeBySource.isEmpty) return null;
    final c = _activeBySource.values.first;
    return DownloadQueueItem(
      key: c.key,
      chapterId: c.chapter.id,
      chapterLabel: c.chapter.label,
      chapterNumber: c.chapter.number,
      mangaTitle: c.entry.title,
      coverUrl: c.entry.coverUrl,
      sourceId: c.source.id,
      isActive: true,
      progressDone: c.done,
      progressTotal: c.total,
    );
  }

  /// All currently active chapter downloads across distinct sources.
  List<DownloadQueueItem> get activeItems => _activeBySource.values
      .map(
        (c) => DownloadQueueItem(
          key: c.key,
          chapterId: c.chapter.id,
          chapterLabel: c.chapter.label,
          chapterNumber: c.chapter.number,
          mangaTitle: c.entry.title,
          coverUrl: c.entry.coverUrl,
          sourceId: c.source.id,
          isActive: true,
          progressDone: c.done,
          progressTotal: c.total,
        ),
      )
      .toList();

  List<DownloadQueueItem> get queueItems {
    return _queue
        .map((t) => DownloadQueueItem(
              key: t.key,
              chapterId: t.chapter.id,
              chapterLabel: t.chapter.label,
              chapterNumber: t.chapter.number,
              mangaTitle: t.entry.title,
              coverUrl: t.entry.coverUrl,
              sourceId: t.source.id,
              isActive: false,
            ))
        .toList();
  }

  int get totalPendingCount => _activeBySource.length + _queue.length;

  void pause() {
    if (_paused) return;
    _paused = true;
    _notify();
    final (done, total) = _aggregateActiveProgress();
    unawaited(notificationManager.updateProgress(
      title: 'Downloads Paused ($_completedBatchCount/$_totalBatchCount chapters)',
      text: 'Tap to resume or view download queue',
      progress: done,
      maxProgress: total > 0 ? total : 1,
      isPaused: true,
    ));
  }

  void resume() {
    if (!_paused) return;
    _paused = false;
    _notify();
    if (_activeBySource.isNotEmpty) {
      _pushOngoingNotification(force: true);
    }
    _pump();
  }

  void reorderQueue(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _queue.length) return;
    if (newIndex > oldIndex) {
      newIndex -= 1;
    }
    newIndex = newIndex.clamp(0, _queue.length - 1);
    final task = _queue.removeAt(oldIndex);
    _queue.insert(newIndex, task);
    unawaited(_persistQueue());
    _notify();
  }

  void moveToTop(String key, String chapterId) {
    final idx = _queue.indexWhere((t) => t.key == key && t.id == chapterId);
    if (idx <= 0) return;
    final task = _queue.removeAt(idx);
    _queue.insert(0, task);
    unawaited(_persistQueue());
    _notify();
  }

  void moveToBottom(String key, String chapterId) {
    final idx = _queue.indexWhere((t) => t.key == key && t.id == chapterId);
    if (idx < 0 || idx >= _queue.length - 1) return;
    final task = _queue.removeAt(idx);
    _queue.add(task);
    unawaited(_persistQueue());
    _notify();
  }

  Future<void> cancelSeries(String key) async {
    final cancelledIds = <String>[
      for (final t in _queue)
        if (t.key == key) t.id,
      for (final t in _activeBySource.values)
        if (t.key == key) t.id,
    ];
    _queue.removeWhere((t) => t.key == key);
    await _cancelActiveMatching((t) => t.key == key, 'series cancelled');
    for (final chId in cancelledIds) {
      await _deleteDir(
        Directory('${root.path}/${_sanitize(key)}/${_sanitize(chId)}_tmp'),
      );
    }
    unawaited(_persistQueue());
    _notify();
  }

  Future<void> clearQueue() async {
    for (final task in _queue) {
      task.cancel('queue cleared');
    }
    _queue.clear();
    final activeTasksSnapshot = _activeBySource.values.toList();
    final activeFuturesSnapshot = _activeFutures.values.toList();
    for (final task in activeTasksSnapshot) {
      task.cancel('queue cleared');
    }
    if (activeFuturesSnapshot.isNotEmpty) {
      await Future.wait(activeFuturesSnapshot);
    }
    unawaited(notificationManager.stopOngoing());
    _totalBatchCount = 0;
    _completedBatchCount = 0;
    _failedBatchCount = 0;
    _pausedReason = null;
    unawaited(_persistQueue());
    _notify();
  }

  static final Dio _sharedDio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 30),
    receiveTimeout: const Duration(seconds: 30),
  ));

  static Future<Uint8List> _defaultFetcher(
    String url,
    Map<String, String> headers,
    CancelToken cancelToken,
  ) =>
      dioPageFetcher(_sharedDio, url, headers, cancelToken: cancelToken);

  ChapterSource? sourceFor(String id) {
    final resolved = sourceResolver?.call(id);
    if (resolved != null) return resolved;
    for (final s in sources) {
      if (s.id == id) return s;
    }
    return null;
  }

  // ------------------------------------------------------------- queries

  DownloadTaskStatus statusFor(String key, String chapterId) {
    if (store.isDownloaded(key, chapterId)) {
      return DownloadTaskStatus.downloaded;
    }
    for (final active in _activeBySource.values) {
      if (active.key == key && active.id == chapterId) {
        return DownloadTaskStatus.active;
      }
    }
    for (final task in _queue) {
      if (task.key == key && task.id == chapterId) {
        return DownloadTaskStatus.queued;
      }
    }
    return _failed.contains('$key\x00$chapterId')
        ? DownloadTaskStatus.failed
        : DownloadTaskStatus.none;
  }

  DownloadProgress? progressFor(String key, String chapterId) {
    for (final active in _activeBySource.values) {
      if (active.key == key && active.id == chapterId) {
        return DownloadProgress(done: active.done, total: active.total);
      }
    }
    return null;
  }

  /// Active task chapter IDs currently being downloaded.
  List<String> get activeTasks =>
      _activeBySource.values.map((t) => t.id).toList();

  /// Chapter IDs waiting in the download queue.
  List<String> get queue => _queue.map((t) => t.id).toList();

  /// Completes once nothing is queued or running (immediately if idle).
  Future<void> get onIdle {
    if (_activeBySource.isEmpty && _queue.isEmpty) return Future.value();
    return (_idleCompleter ??= Completer<void>()).future;
  }

  // ------------------------------------------------------------ mutations

  /// Queues [chapters] for download. Idempotent: chapters already
  /// downloaded, queued, or active are skipped. A failed chapter CAN be
  /// re-enqueued - that is the retry path.
  Future<void> enqueue(String key, ChapterSource source, SourceEntry entry,
      List<Chapter> chapters) async {
    if (_disposed) return;
    await initialize();
    if (_disposed) return;
    final storedCover = (store.titleOf(key)?['coverUrl'] as String? ?? '').trim();
    final effectiveEntry = entry.coverUrl.trim().isEmpty && storedCover.isNotEmpty
        ? entry.copyWith(coverUrl: storedCover)
        : entry;
    var added = false;
    var addedCount = 0;
    for (final chapter in chapters) {
      final status = statusFor(key, chapter.id);
      if (status == DownloadTaskStatus.downloaded ||
          status == DownloadTaskStatus.queued ||
          status == DownloadTaskStatus.active) {
        continue;
      }
      _failed.remove('$key\x00${chapter.id}');
      _queue.add(_Task(
        key: key,
        source: source,
        entry: effectiveEntry,
        chapter: chapter,
      ));
      added = true;
      addedCount++;
    }
    if (added) {
      if (_queue.length == addedCount && _activeBySource.isEmpty) {
        _totalBatchCount = addedCount;
        _completedBatchCount = 0;
        _failedBatchCount = 0;
        unawaited(() async {
          final granted = await notificationManager.requestNotificationPermission();
          if (granted) {
            await notificationManager.startOngoing(
              title: 'Downloading: ${effectiveEntry.title}',
              text: 'Starting download ($addedCount chapters)',
              progress: 0,
              maxProgress: 100,
              isPaused: _paused,
            );
          }
        }());
      } else {
        _totalBatchCount += addedCount;
      }
      await store.recordTitle(key,
          sourceId: source.id,
          sourceKey: effectiveEntry.key,
          title: effectiveEntry.title,
          coverUrl: effectiveEntry.coverUrl);
      unawaited(_persistQueue());
      _notify();
      _pump();
    }
  }

  Future<void> _cancelActiveMatching(
    bool Function(_Task task) predicate,
    String reason,
  ) async {
    final futures = <Future<void>>[];
    for (final entry in _activeBySource.entries.toList()) {
      if (predicate(entry.value)) {
        entry.value.cancel(reason);
        final future = _activeFutures[entry.key];
        if (future != null) futures.add(future);
      }
    }
    if (futures.isNotEmpty) {
      await Future.wait(futures);
    }
  }

  /// Cancels a queued or active chapter; it falls back to [none]. Propagates
  /// a [CancelToken] to abort any in-flight page HTTP request immediately,
  /// then discards the chapter's partial directory.
  Future<void> cancel(String key, String chapterId) async {
    _queue.removeWhere((t) => t.key == key && t.id == chapterId);
    await _cancelActiveMatching(
      (t) => t.key == key && t.id == chapterId,
      'chapter cancelled',
    );
    await _deleteDir(
      Directory('${root.path}/${_sanitize(key)}/${_sanitize(chapterId)}_tmp'),
    );
    unawaited(_persistQueue());
    _notify();
  }

  /// Deletes one downloaded chapter (and any active/queued task for it).
  /// Prunes the parent title record and directory once its last chapter is gone.
  Future<void> deleteChapter(String key, String chapterId) async {
    await initialize();
    await _cancelActiveMatching(
      (t) => t.key == key && t.id == chapterId,
      'chapter deleted',
    );
    _queue.removeWhere((t) => t.key == key && t.id == chapterId);
    _failed.remove('$key\x00$chapterId');
    await store.removeChapter(key, chapterId);
    await _deleteDir(
      Directory('${root.path}/${_sanitize(key)}/${_sanitize(chapterId)}'),
    );
    await _deleteDir(
      Directory('${root.path}/${_sanitize(key)}/${_sanitize(chapterId)}_tmp'),
    );
    if (store.chapterCount(key) == 0 &&
        !_queue.any((t) => t.key == key) &&
        !_activeBySource.values.any((t) => t.key == key)) {
      await store.removeTitle(key);
      await _deleteDir(Directory('${root.path}/${_sanitize(key)}'));
    }
    unawaited(_persistQueue());
    _notify();
  }

  /// Summarizes downloaded chapters already marked as read in [bookmarks].
  /// Pass [keyFilter] to inspect a single series.
  ReadDownloadsSummary summarizeReadChapters(
    BookmarkProvider bookmarks, {
    String? keyFilter,
  }) {
    var count = 0;
    var bytes = 0;
    final byTitle = <String, List<String>>{};
    final keys = keyFilter != null
        ? [if (store.titleOf(keyFilter) != null) keyFilter]
        : store.titles.keys.toList();
    for (final key in keys) {
      final progress = bookmarks.progressFor(key);
      if (progress == null || progress.completedChapterIds.isEmpty) continue;
      final readIds = progress.completedChapterIds.toSet();
      final matched = <String>[];
      for (final chId in store.chapterIdsFor(key)) {
        if (readIds.contains(chId)) {
          matched.add(chId);
          count++;
          bytes += store.bytesForChapter(key, chId);
        }
      }
      if (matched.isNotEmpty) {
        byTitle[key] = matched;
      }
    }
    if (count == 0) return ReadDownloadsSummary.empty;
    return ReadDownloadsSummary(
      chapterCount: count,
      totalBytes: bytes,
      chapterIdsByTitle: byTitle,
    );
  }

  /// Deletes every downloaded chapter already marked as read in [bookmarks]
  /// (optionally scoped to a single [keyFilter]) and returns what was reclaimed.
  Future<ReadDownloadsSummary> deleteReadChapters(
    BookmarkProvider bookmarks, {
    String? keyFilter,
  }) async {
    await initialize();
    await bookmarks.ensureLocalProgressLoaded();
    final summary = summarizeReadChapters(bookmarks, keyFilter: keyFilter);
    if (summary.isEmpty) return summary;

    for (final entry in summary.chapterIdsByTitle.entries) {
      final key = entry.key;
      final chapterIds = entry.value;
      for (final chapterId in chapterIds) {
        await _cancelActiveMatching(
          (t) => t.key == key && t.id == chapterId,
          'read chapter deleted',
        );
        _queue.removeWhere((t) => t.key == key && t.id == chapterId);
        _failed.remove('$key\x00$chapterId');
      }
      await store.removeChapters(key, chapterIds);
      final safeKey = _sanitize(key);
      for (final chapterId in chapterIds) {
        await _deleteDir(
          Directory('${root.path}/$safeKey/${_sanitize(chapterId)}'),
        );
      }
      if (store.chapterCount(key) == 0 &&
          !_queue.any((t) => t.key == key) &&
          !_activeBySource.values.any((t) => t.key == key)) {
        await store.removeTitle(key);
        await _deleteDir(Directory('${root.path}/$safeKey'));
      }
    }
    unawaited(_persistQueue());
    _notify();
    return summary;
  }

  /// Deletes everything belonging to [key] (the unsave cleanup path).
  Future<void> deleteTitle(String key) async {
    await initialize();
    await _cancelActiveMatching((t) => t.key == key, 'title deleted');
    _queue.removeWhere((t) => t.key == key);
    _failed.removeWhere((f) => f.startsWith('$key\x00'));
    await store.removeTitle(key);
    await _deleteDir(Directory('${root.path}/${_sanitize(key)}'));
    unawaited(_persistQueue());
    _notify();
  }

  /// Deletes every download and drains the queue.
  Future<void> clearAll() async {
    await initialize();
    await _cancelActiveMatching((_) => true, 'downloads cleared');
    _queue.clear();
    _failed.clear();
    await store.clearAll();
    unawaited(_persistQueue());
    // Notify before the disk sweep: the UI should drop its counts at
    // once; removing the tree is only cleanup.
    _notify();
    try {
      if (root.existsSync()) await root.delete(recursive: true);
    } catch (_) {}
  }

  /// Best-effort cleanup: any file whose (key, chapterId, index) is not
  /// covered by the registry is a leftover from a crashed session and gets
  /// deleted; empty directories are pruned afterwards.
  ///
  /// Snapshots the expected `(sanitizedKey -> sanitizedChapter -> pageCount)`
  /// map on the main isolate and runs the recursive directory traversal inside
  /// [Isolate.run] so large offline libraries never block UI frames.
  Future<void> sweepOrphans() async {
    final rootPath = root.path;
    if (rootPath == Directory.systemTemp.path) return;
    final expected = <String, Map<String, int>>{};
    for (final entry in store.titles.entries) {
      final chaptersMap = <String, int>{};
      final chapters = entry.value['chapters'];
      if (chapters is Map<String, dynamic>) {
        for (final chEntry in chapters.entries) {
          final val = chEntry.value;
          final pageCount = val is Map<String, dynamic>
              ? (val['pages'] as List?)?.length ?? 0
              : 0;
          chaptersMap[_sanitize(chEntry.key)] = pageCount;
        }
      }
      expected[_sanitize(entry.key)] = chaptersMap;
    }
    final preserveTmpDirs = <String>{
      for (final t in _queue) '${_sanitize(t.key)}/${_sanitize(t.id)}_tmp',
      for (final t in _activeBySource.values)
        '${_sanitize(t.key)}/${_sanitize(t.id)}_tmp',
      for (final failedKey in _failed)
        if (failedKey.contains('\x00'))
          '${_sanitize(failedKey.split('\x00').first)}/${_sanitize(failedKey.split('\x00').last)}_tmp',
    };
    // Preserve resumable `_tmp` folders for tasks still queued in SQLite
    // (initialize() runs sweepOrphans() before restorePersistedQueue()).
    try {
      final db = _database ?? KomaDatabase.instance;
      final raw = await db.readString(persistedQueueKey);
      if (raw != null && raw.isNotEmpty) {
        final parsed = jsonDecode(raw);
        if (parsed is List) {
          for (final item in parsed) {
            if (item is! Map) continue;
            final key = item['key']?.toString() ?? '';
            final rawChapter = item['chapter'];
            final chapterId = rawChapter is Map
                ? (rawChapter['id']?.toString() ?? '')
                : '';
            if (key.isNotEmpty && chapterId.isNotEmpty) {
              preserveTmpDirs.add(
                '${_sanitize(key)}/${_sanitize(chapterId)}_tmp',
              );
            }
          }
        }
      }
    } catch (_) {}
    try {
      if (Platform.environment.containsKey('FLUTTER_TEST')) {
        _sweepOrphansOnWorker(rootPath, expected, preserveTmpDirs);
      } else {
        await Isolate.run(
          () => _sweepOrphansOnWorker(rootPath, expected, preserveTmpDirs),
        );
      }
    } catch (e, st) {
      CrashLogService.instance.recordSoftError(
        e,
        stack: st,
        context: 'DownloadService.sweepOrphans',
      );
      // Sweeping is best-effort; never let it crash startup.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final task in _queue) {
      task.cancel('service disposed');
    }
    for (final task in _activeBySource.values) {
      task.cancel('service disposed');
    }
    unawaited(notificationManager.stopOngoing());
    super.dispose();
  }

  // -------------------------------------------------------------- engine

  (int done, int total) _aggregateActiveProgress() {
    var done = 0;
    var total = 0;
    for (final task in _activeBySource.values) {
      done += task.done;
      total += task.total;
    }
    return (done, total);
  }

  void _pushOngoingNotification({bool force = false}) {
    if (_activeBySource.isEmpty) return;
    final now = DateTime.now();
    if (!force &&
        now.difference(_lastNotificationUpdate) <
            const Duration(milliseconds: 400)) {
      return;
    }
    _lastNotificationUpdate = now;

    final currentChapterIndex = _completedBatchCount + 1;
    final totalBatch =
        _totalBatchCount > 0 ? _totalBatchCount : currentChapterIndex;

    if (_activeBySource.length == 1) {
      final task = _activeBySource.values.first;
      unawaited(notificationManager.updateProgress(
        title: 'Downloading: ${task.entry.title}',
        text:
            '${task.chapter.label} • Page ${task.done}/${task.total} ($currentChapterIndex/$totalBatch chapters)',
        progress: task.done,
        maxProgress: task.total > 0 ? task.total : 1,
        isPaused: _paused,
      ));
    } else {
      final (done, total) = _aggregateActiveProgress();
      unawaited(notificationManager.updateProgress(
        title: 'Downloading (${_activeBySource.length} sources)',
        text:
            'Page $done/$total ($_completedBatchCount/$totalBatch chapters)',
        progress: done,
        maxProgress: total > 0 ? total : 1,
        isPaused: _paused,
      ));
    }
  }

  // --------------------------------------------------- queue persistence

  Future<void> _persistQueue() async {
    final db = _database ?? KomaDatabase.instance;
    final tasks = <_Task>[
      ..._activeBySource.values,
      ..._queue,
    ].where((t) => !t.cancelled).toList();
    if (tasks.isEmpty) {
      try {
        await db.remove(persistedQueueKey);
      } catch (_) {}
      return;
    }
    final payload = [
      for (final t in tasks)
        {
          'key': t.key,
          'sourceId': t.source.id,
          'entry': {
            'sourceId': t.entry.sourceId,
            'key': t.entry.key,
            'title': t.entry.title,
            'coverUrl': t.entry.coverUrl,
            if (t.entry.memo != null) 'memo': t.entry.memo,
          },
          'chapter': {
            'id': t.chapter.id,
            'number': t.chapter.number,
            if (t.chapter.title != null) 'title': t.chapter.title,
            'pageCount': t.chapter.pageCount,
            if (t.chapter.publishedAt != null)
              'publishedAtMs': t.chapter.publishedAt!.millisecondsSinceEpoch,
            if (t.chapter.official != null) 'official': t.chapter.official,
            if (t.chapter.scanlator != null) 'scanlator': t.chapter.scanlator,
            if (t.chapter.memo != null) 'memo': t.chapter.memo,
          },
        },
    ];
    try {
      await db.writeString(persistedQueueKey, jsonEncode(payload));
    } catch (_) {}
  }

  /// Rehydrates pending/interrupted download tasks saved across process death.
  /// Entries whose source cannot be resolved are skipped. Returns the count
  /// of tasks restored into the queue.
  Future<int> restorePersistedQueue({
    ChapterSource? Function(String sourceId)? resolver,
  }) async {
    if (_disposed) return 0;
    await initialize();
    if (_disposed) return 0;
    final db = _database ?? KomaDatabase.instance;
    final raw = await db.readString(persistedQueueKey);
    if (raw == null || raw.isEmpty) return 0;

    List<dynamic> decoded;
    try {
      final parsed = jsonDecode(raw);
      if (parsed is! List) return 0;
      decoded = parsed;
    } catch (_) {
      return 0;
    }

    final lookup = resolver ?? sourceFor;
    var restored = 0;
    for (final item in decoded) {
      if (item is! Map) continue;
      final key = item['key']?.toString() ?? '';
      final sourceId = item['sourceId']?.toString() ?? '';
      final rawEntry = item['entry'];
      final rawChapter = item['chapter'];
      if (key.isEmpty ||
          sourceId.isEmpty ||
          rawEntry is! Map ||
          rawChapter is! Map) {
        continue;
      }
      final source = lookup(sourceId);
      if (source == null) continue;
      final entryKey = rawEntry['key']?.toString() ?? '';
      final chapterId = rawChapter['id']?.toString() ?? '';
      if (entryKey.isEmpty || chapterId.isEmpty) continue;
      final status = statusFor(key, chapterId);
      if (status == DownloadTaskStatus.downloaded ||
          status == DownloadTaskStatus.queued ||
          status == DownloadTaskStatus.active) {
        continue;
      }
      final rawCover = (rawEntry['coverUrl']?.toString() ?? '').trim();
      final fallbackCover =
          (store.titleOf(key)?['coverUrl'] as String? ?? '').trim();
      final entry = SourceEntry(
        sourceId: rawEntry['sourceId']?.toString() ?? sourceId,
        key: entryKey,
        title: rawEntry['title']?.toString() ?? '',
        coverUrl: rawCover.isNotEmpty ? rawCover : fallbackCover,
        memo: rawEntry['memo']?.toString(),
      );
      final publishedMs = rawChapter['publishedAtMs'];
      final chapter = Chapter(
        id: chapterId,
        number: (rawChapter['number'] as num?)?.toDouble() ?? 0,
        title: rawChapter['title']?.toString(),
        pageCount: (rawChapter['pageCount'] as num?)?.toInt() ?? 0,
        publishedAt: publishedMs is num
            ? DateTime.fromMillisecondsSinceEpoch(publishedMs.toInt())
            : null,
        official: rawChapter['official'] is bool
            ? rawChapter['official'] as bool
            : null,
        scanlator: rawChapter['scanlator']?.toString(),
        memo: rawChapter['memo']?.toString(),
      );
      _queue.add(
        _Task(key: key, source: source, entry: entry, chapter: chapter),
      );
      restored++;
    }
    if (restored > 0) {
      _totalBatchCount += restored;
      await _persistQueue();
      _notify();
      _pump();
    } else if (_queue.isEmpty && _activeBySource.isEmpty) {
      await _persistQueue();
    }
    return restored;
  }

  void _pump() {
    if (_disposed || _paused) return;
    _queue.removeWhere((t) => t.cancelled);
    if (_queue.isEmpty) {
      _pausedReason = null;
      _checkIdle();
      return;
    }
    if (_wifiOnly || _canDownloadNow != null) {
      unawaited(_checkNetworkAndPump());
      return;
    }
    if (_pausedReason != null) {
      _pausedReason = null;
      _notify();
    }
    _launchAvailableTasks();
  }

  Future<void> _checkNetworkAndPump() async {
    if (_checkingNetwork || _disposed || _paused) return;
    _checkingNetwork = true;
    try {
      String? blockReason;
      if (_canDownloadNow != null) {
        final allowed = await _canDownloadNow();
        if (!allowed) {
          blockReason = _wifiOnly ? 'Waiting for Wi-Fi' : 'Offline';
        }
      } else if (_wifiOnly) {
        try {
          final results = await Connectivity().checkConnectivity();
          if (results.contains(ConnectivityResult.none) || results.isEmpty) {
            blockReason = 'Offline';
          } else if (!results.contains(ConnectivityResult.wifi) &&
              !results.contains(ConnectivityResult.ethernet)) {
            blockReason = 'Waiting for Wi-Fi';
          }
        } catch (_) {
          // If platform connectivity check is unavailable, fail open.
        }
      }
      if (_disposed || _paused) return;
      if (blockReason != null) {
        if (_pausedReason != blockReason) {
          _pausedReason = blockReason;
          _notify();
        }
        return;
      }
      if (_pausedReason != null) {
        _pausedReason = null;
        _notify();
      }
      _launchAvailableTasks();
    } finally {
      _checkingNetwork = false;
    }
  }

  void _launchAvailableTasks() {
    if (_disposed || _paused) return;
    _queue.removeWhere((t) => t.cancelled);

    while (_activeBySource.length < maxConcurrentSources) {
      final nextIdx = _queue.indexWhere(
        (t) => !t.cancelled && !_activeBySource.containsKey(t.source.id),
      );
      if (nextIdx == -1) break;
      final task = _queue.removeAt(nextIdx);
      final sourceId = task.source.id;
      _activeBySource[sourceId] = task;
      final future = _process(task);
      _activeFutures[sourceId] = future;
      _notify();
      unawaited(future.whenComplete(() {
        if (identical(_activeBySource[sourceId], task)) {
          _activeBySource.remove(sourceId);
          _activeFutures.remove(sourceId);
        }
        unawaited(_persistQueue());
        _notify();
        if (!_disposed && !_paused) {
          _pump();
          _checkIdle();
        }
      }));
    }

    _checkIdle();
  }

  void _checkIdle() {
    if (!_paused && _queue.isEmpty && _activeBySource.isEmpty) {
      unawaited(notificationManager.stopOngoing());
      if (_completedBatchCount > 0 || _failedBatchCount > 0) {
        unawaited(notificationManager.showComplete(
          completedCount: _completedBatchCount,
          failedCount: _failedBatchCount,
        ));
      }
      _totalBatchCount = 0;
      _completedBatchCount = 0;
      _failedBatchCount = 0;
      final idle = _idleCompleter;
      _idleCompleter = null;
      idle?.complete();
    }
  }

  Future<void> _pruneTitleIfUnused(String key, _Task finishedTask) async {
    if (store.chapterCount(key) == 0 &&
        !_queue.any((t) => t.key == key) &&
        !_activeBySource.values
            .any((t) => !identical(t, finishedTask) && t.key == key)) {
      await store.removeTitle(key);
    }
  }

  static const List<Duration> _pageRetryDelays = [
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
  ];

  static bool _isNonRetryableError(Object error) {
    if (error is DioException) {
      final code = error.response?.statusCode;
      if (code == 401 || code == 403 || code == 404) return true;
    }
    return false;
  }

  Future<Uint8List> _fetchPageWithRetry({
    required String url,
    required _Task task,
    required CancelToken cancelToken,
    required int window,
  }) async {
    for (var attempt = 0; ; attempt++) {
      if (task.cancelled || cancelToken.isCancelled || _disposed) {
        throw const _CancelledException();
      }
      try {
        return await _fetchPageWithHostWindow(
          url: url,
          task: task,
          cancelToken: cancelToken,
          window: window,
        );
      } on _CancelledException {
        rethrow;
      } catch (e) {
        if (task.cancelled ||
            cancelToken.isCancelled ||
            _disposed ||
            _isNonRetryableError(e) ||
            attempt >= _pageRetryDelays.length) {
          rethrow;
        }
        await _delay(_pageRetryDelays[attempt]);
      }
    }
  }

  Future<void> _process(_Task task) async {
    final key = task.key;
    final chapter = task.chapter;
    final dir = Directory(
        '${root.path}/${_sanitize(key)}/${_sanitize(chapter.id)}');
    final tmpDir = Directory('${dir.path}_tmp');
    try {
      await store.recordTitle(key,
          sourceId: task.source.id,
          sourceKey: task.entry.key,
          title: task.entry.title,
          coverUrl: task.entry.coverUrl);
      // The page GROUPS know which image chunks make up one page (a source
      // may upload a page as several stacked chunks), but every chunk has
      // to be fetched - so the groups are flattened for the download.
      final groups = await task.source.pageImages(chapter);
      final urls = [for (final group in groups) ...group];
      if (urls.isEmpty) throw Exception('This chapter has no pages.');

      // Free-space guard before creating the chapter directory or writing a
      // single byte: unknown (`< 0`) passes through, low space refuses cleanly.
      final availBytes = await _availableSpace(root.path);
      final requiredBytes = requiredBytesForChapter(urls.length);
      if (availBytes >= 0 && availBytes < requiredBytes) {
        throw _InsufficientStorageException(
          availableBytes: availBytes,
          requiredBytes: requiredBytes,
        );
      }

      _failureMessages.remove('$key\x00${chapter.id}');
      await tmpDir.create(recursive: true);
      task.total = urls.length;
      task.done = 0;

      _pushOngoingNotification(force: true);

      var total = 0;
      final window = maxConcurrentPagesPerHost;
      if (window <= 1 || urls.length <= 1) {
        for (var i = 0; i < urls.length; i++) {
          final file = File('${tmpDir.path}/$i${_extOf(urls[i])}');
          if (file.existsSync() && file.lengthSync() > 0) {
            total += file.lengthSync();
            task.done = i + 1;
            _notify();
            continue;
          }
          final bytes = await _fetchPageWithRetry(
            url: urls[i],
            task: task,
            cancelToken: task.cancelToken,
            window: window,
          );
          await file.writeAsBytes(bytes, flush: true);
          total += bytes.length;
          task.done = i + 1;

          _pushOngoingNotification(force: task.done == task.total);

          _notify();
        }
      } else {
        final batchCancel = CancelToken();
        if (task.cancelled) {
          batchCancel.cancel('cancelled');
        } else {
          unawaited(task.cancelToken.whenCancel.then<void>((_) {
            if (!batchCancel.isCancelled) {
              batchCancel.cancel('cancelled');
            }
          }).catchError((Object _) {}));
        }

        Object? firstError;
        StackTrace? firstStack;
        var nextIndex = 0;
        final workerCount = min(window, urls.length);

        Future<void> pageWorker() async {
          while (true) {
            if (task.cancelled || _disposed || firstError != null) return;
            final i = nextIndex++;
            if (i >= urls.length) return;
            try {
              final file = File('${tmpDir.path}/$i${_extOf(urls[i])}');
              if (file.existsSync() && file.lengthSync() > 0) {
                total += file.lengthSync();
                task.done++;
                _notify();
                continue;
              }
              final bytes = await _fetchPageWithRetry(
                url: urls[i],
                task: task,
                cancelToken: batchCancel,
                window: window,
              );
              if (task.cancelled || _disposed || firstError != null) return;
              await file.writeAsBytes(bytes, flush: true);
              total += bytes.length;
              task.done++;

              _pushOngoingNotification(force: task.done == task.total);

              _notify();
            } catch (e, st) {
              if (task.cancelled || e is _CancelledException) {
                return;
              }
              if (firstError == null) {
                firstError = e;
                firstStack = st;
                if (!batchCancel.isCancelled) {
                  batchCancel.cancel('sibling page failed');
                }
              }
              return;
            }
          }
        }

        await Future.wait([
          for (var w = 0; w < workerCount; w++) pageWorker(),
        ]);

        if (task.cancelled) throw const _CancelledException();
        if (firstError != null) {
          Error.throwWithStackTrace(firstError!, firstStack!);
        }
      }

      // Emit ComicInfo.xml sidecar before atomically promoting _tmp -> dir.
      try {
        final comicInfo = buildComicInfoXml(
          series: task.entry.title,
          title: chapter.title,
          number: chapter.number,
          writers: task.entry.authors,
          pencillers: task.entry.artists,
          genres: task.entry.genres,
          summary: task.entry.description,
          scanlator: chapter.scanlator,
          publishedAt: chapter.publishedAt,
          pageCount: urls.length,
        );
        await File('${tmpDir.path}/ComicInfo.xml')
            .writeAsString(comicInfo, flush: true);
      } catch (_) {}

      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
      await tmpDir.rename(dir.path);

      await store.recordChapter(key, chapter.id,
          label: chapter.label,
          number: chapter.number,
          pages: urls,
          groups: groups,
          bytes: total);
      if (total > 0 && urls.isNotEmpty) {
        _observedBytes += total;
        _observedPages += urls.length;
      }
      _completedBatchCount++;
      _notify();
    } on _InsufficientStorageException catch (e) {
      _failedBatchCount++;
      final failedKey = '$key\x00${chapter.id}';
      _failed.add(failedKey);
      _failureMessages[failedKey] = e.userMessage;
      _lastErrorMessage = e.userMessage;
      await _pruneTitleIfUnused(key, task);
      _notify();
    } on _CancelledException {
      await _deleteDir(tmpDir);
      await _deleteDir(dir);
      await _pruneTitleIfUnused(key, task);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || task.cancelled) {
        await _deleteDir(tmpDir);
        await _deleteDir(dir);
        await _pruneTitleIfUnused(key, task);
      } else {
        // Keep tmpDir on transient failure so re-enqueue resumes downloaded pages.
        _failedBatchCount++;
        _failed.add('$key\x00${chapter.id}');
        await _pruneTitleIfUnused(key, task);
      }
    } catch (_) {
      if (task.cancelled) {
        await _deleteDir(tmpDir);
        await _deleteDir(dir);
      } else {
        // Keep tmpDir on transient failure so re-enqueue resumes downloaded pages.
        _failedBatchCount++;
        _failed.add('$key\x00${chapter.id}');
      }
      await _pruneTitleIfUnused(key, task);
    }
  }

  Future<Uint8List> _fetchPageWithHostWindow({
    required String url,
    required _Task task,
    required CancelToken cancelToken,
    required int window,
  }) async {
    final host = _hostOf(url);
    await _acquireHostSlot(host, task, cancelToken, window);
    try {
      if (task.cancelled || cancelToken.isCancelled || _disposed) {
        throw const _CancelledException();
      }
      final gap = _nextGap(url, window: window);
      if (gap > Duration.zero) await _delay(gap);
      if (task.cancelled || cancelToken.isCancelled || _disposed) {
        throw const _CancelledException();
      }
      final launchTime = _now();
      _recordHostLaunch(host, launchTime, window: window);
      final bytes = await _fetcher(
        url,
        task.source.imageHeaders,
        cancelToken,
      );
      // Even if a custom fetcher ignored the cancel token, discard the result.
      if (task.cancelled || cancelToken.isCancelled || _disposed) {
        throw const _CancelledException();
      }
      return bytes;
    } finally {
      _releaseHostSlot(host);
    }
  }

  Future<void> _acquireHostSlot(
    String host,
    _Task task,
    CancelToken cancelToken,
    int window,
  ) async {
    while (true) {
      if (task.cancelled || cancelToken.isCancelled || _disposed) {
        throw const _CancelledException();
      }
      while (_paused && !task.cancelled && !cancelToken.isCancelled && !_disposed) {
        await _delay(const Duration(milliseconds: 150));
      }
      if (task.cancelled || cancelToken.isCancelled || _disposed) {
        throw const _CancelledException();
      }
      final inFlight = _inFlightByHost[host] ?? 0;
      if (inFlight < window) {
        _inFlightByHost[host] = inFlight + 1;
        return;
      }
      final waiter = Completer<void>();
      _hostWaiters.putIfAbsent(host, () => []).add(waiter);
      unawaited(cancelToken.whenCancel.then<void>((_) {
        _hostWaiters[host]?.remove(waiter);
        if (!waiter.isCompleted) waiter.complete();
      }).catchError((Object _) {}));
      await waiter.future;
    }
  }

  void _releaseHostSlot(String host) {
    final current = _inFlightByHost[host] ?? 0;
    if (current <= 1) {
      _inFlightByHost.remove(host);
    } else {
      _inFlightByHost[host] = current - 1;
    }
    final waiters = _hostWaiters[host];
    if (waiters != null && waiters.isNotEmpty) {
      final next = waiters.removeAt(0);
      if (waiters.isEmpty) _hostWaiters.remove(host);
      if (!next.isCompleted) next.complete();
    }
  }

  void _recordHostLaunch(String host, DateTime now, {required int window}) {
    _lastRequest[host] = now;
    final list = _recentHostRequests.putIfAbsent(host, () => <DateTime>[]);
    final cutoff = now.subtract(_defaultGap);
    list.removeWhere((t) => !t.isAfter(cutoff));
    list.add(now);
    final maxKeep = max(window, 1);
    if (list.length > maxKeep) {
      list.removeRange(0, list.length - maxKeep);
    }
  }

  /// Politeness gap before hitting [url]:
  /// - When [window] is 1 (default conservative mode): repeats wait the host
  ///   gap minus elapsed time since the last request, plus jitter.
  /// - When [window] > 1: up to [window] requests may launch within the host
  ///   window without artificial serialization; once the window is saturated,
  ///   the next request waits for the oldest launch in the window to clear
  ///   [_defaultGap] plus jitter.
  Duration _nextGap(String url, {int window = 1}) {
    final host = _hostOf(url);
    final now = _now();
    if (window <= 1) {
      final last = _lastRequest[host];
      if (last == null) return Duration.zero;
      final remaining = last.add(_defaultGap).difference(now);
      if (remaining <= Duration.zero) return Duration.zero;
      final jitter =
          Duration(milliseconds: _random.nextInt(2 * _jitter.inMilliseconds + 1)) -
              _jitter;
      var wait = remaining + jitter;
      if (wait < Duration.zero) wait = Duration.zero;
      return wait;
    }
    final list = _recentHostRequests[host];
    if (list == null || list.isEmpty) return Duration.zero;
    final cutoff = now.subtract(_defaultGap);
    list.removeWhere((t) => !t.isAfter(cutoff));
    if (list.length < window) return Duration.zero;
    final oldest = list.first;
    final remaining = oldest.add(_defaultGap).difference(now);
    if (remaining <= Duration.zero) return Duration.zero;
    final jitter =
        Duration(milliseconds: _random.nextInt(2 * _jitter.inMilliseconds + 1)) -
            _jitter;
    var wait = remaining + jitter;
    if (wait < Duration.zero) wait = Duration.zero;
    return wait;
  }

  static String _hostOf(String url) {
    try {
      return Uri.parse(url).host;
    } catch (_) {
      return '';
    }
  }

  static String _extOf(String url) {
    final clean = url.split('?').first.split('#').first;
    final dot = clean.lastIndexOf('.');
    final slash = clean.lastIndexOf('/');
    if (dot > slash && dot >= 0) {
      final ext = clean.substring(dot).toLowerCase();
      if (ext.length <= 5 && RegExp(r'^\.[a-z0-9]+$').hasMatch(ext)) {
        return ext;
      }
    }
    return '.jpg';
  }

  static String _sanitize(String key) => DownloadStore.sanitize(key);

  static Future<void> _sleep(Duration duration) =>
      Future<void>.delayed(duration);

  Future<void> _deleteDir(Directory dir) async {
    try {
      if (dir.existsSync()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }
}

/// Worker-isolate orphan sweep: deletes any chapter directory or page file not
/// present in [expected] (`sanitizedKeyDir -> { sanitizedChapterDir -> pageCount }`)
/// and prunes empty directories.
void _sweepOrphansOnWorker(
  String rootPath,
  Map<String, Map<String, int>> expected,
  Set<String> preserveTmpDirs,
) {
  final rootDir = Directory(rootPath);
  if (!rootDir.existsSync()) return;

  for (final entity in rootDir.listSync()) {
    if (entity is! Directory) continue;
    final dirName = entity.path.split(Platform.pathSeparator).last;
    final chapters = expected[dirName] ?? const <String, int>{};

    for (final chapterDir in entity.listSync()) {
      if (chapterDir is! Directory) continue;
      final chapterDirName =
          chapterDir.path.split(Platform.pathSeparator).last;
      if (chapterDirName.endsWith('_tmp') &&
          preserveTmpDirs.contains('$dirName/$chapterDirName')) {
        continue;
      }
      final pageCount = chapters[chapterDirName] ?? 0;

      for (final file in chapterDir.listSync()) {
        if (file is! File) continue;
        final name = file.path.split(Platform.pathSeparator).last;
        if (name == 'ComicInfo.xml' && pageCount > 0) continue;
        final dot = name.indexOf('.');
        final idx = dot <= 0 ? null : int.tryParse(name.substring(0, dot));
        if (idx == null || idx < 0 || idx >= pageCount) {
          try {
            file.deleteSync();
          } catch (_) {}
        }
      }

      try {
        if (chapterDir.listSync().isEmpty) {
          chapterDir.deleteSync();
        }
      } catch (_) {}
    }

    try {
      if (entity.listSync().isEmpty) {
        entity.deleteSync();
      }
    } catch (_) {}
  }
}
