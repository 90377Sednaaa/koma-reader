import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../models/chapter.dart';
import '../providers/bookmark_provider.dart';
import 'chapter_source.dart';
import 'crash_log_service.dart';
import 'download_notification_manager.dart';
import 'download_store.dart';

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
  })  : assert(root != null || rootResolver != null,
            'Provide either an eager root or a deferred rootResolver'),
        _root = root,
        _rootResolver = rootResolver,
        notificationManager =
            notificationManager ?? NoOpDownloadNotificationManager(),
        _fetcher = cancellableFetcher ??
            (fetcher != null
                ? (url, headers, _) => fetcher(url, headers)
                : _defaultFetcher),
        _delay = delay ?? _sleep,
        _now = now ?? DateTime.now {
    if (!deferInit) {
      unawaited(initialize());
    }
  }

  final DownloadStore store;
  Directory? _root;
  final Future<Directory> Function()? _rootResolver;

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

  static const _defaultGap = Duration(milliseconds: 300);
  static const _jitter = Duration(milliseconds: 150);

  /// Maximum number of distinct sources downloading concurrently. Each source
  /// is still strictly serialized (1 active chapter per source) so host rate
  /// limits and Cloudflare gates are respected.
  static const int maxConcurrentSources = 3;

  final Map<String, DateTime> _lastRequest = {};
  final Random _random = Random();

  final List<_Task> _queue = [];
  final Map<String, _Task> _activeBySource = {};
  final Map<String, Future<void>> _activeFutures = {};
  final Set<String> _failed = {};
  Completer<void>? _idleCompleter;
  bool _disposed = false;
  bool _paused = false;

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
      _queue.add(
          _Task(key: key, source: source, entry: entry, chapter: chapter));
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
              title: 'Downloading: ${entry.title}',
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
          sourceKey: entry.key,
          title: entry.title,
          coverUrl: entry.coverUrl);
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
    if (store.chapterCount(key) == 0 &&
        !_queue.any((t) => t.key == key) &&
        !_activeBySource.values.any((t) => t.key == key)) {
      await store.removeTitle(key);
      await _deleteDir(Directory('${root.path}/${_sanitize(key)}'));
    }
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
      for (final chapterId in entry.value) {
        await _cancelActiveMatching(
          (t) => t.key == key && t.id == chapterId,
          'read chapter deleted',
        );
        _queue.removeWhere((t) => t.key == key && t.id == chapterId);
        _failed.remove('$key\x00$chapterId');
        await store.removeChapter(key, chapterId);
        await _deleteDir(
          Directory('${root.path}/${_sanitize(key)}/${_sanitize(chapterId)}'),
        );
      }
      if (store.chapterCount(key) == 0 &&
          !_queue.any((t) => t.key == key) &&
          !_activeBySource.values.any((t) => t.key == key)) {
        await store.removeTitle(key);
        await _deleteDir(Directory('${root.path}/${_sanitize(key)}'));
      }
    }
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
    _notify();
  }

  /// Deletes every download and drains the queue.
  Future<void> clearAll() async {
    await initialize();
    await _cancelActiveMatching((_) => true, 'downloads cleared');
    _queue.clear();
    _failed.clear();
    await store.clearAll();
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
    try {
      if (Platform.environment.containsKey('FLUTTER_TEST')) {
        _sweepOrphansOnWorker(rootPath, expected);
      } else {
        await Isolate.run(() => _sweepOrphansOnWorker(rootPath, expected));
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

  void _pump() {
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

  Future<void> _process(_Task task) async {
    final key = task.key;
    final chapter = task.chapter;
    final dir = Directory(
        '${root.path}/${_sanitize(key)}/${_sanitize(chapter.id)}');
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
      await dir.create(recursive: true);
      task.total = urls.length;
      task.done = 0;

      _pushOngoingNotification(force: true);

      var total = 0;
      for (var i = 0; i < urls.length; i++) {
        if (task.cancelled) throw const _CancelledException();
        while (_paused && !task.cancelled && !_disposed) {
          await _delay(const Duration(milliseconds: 150));
        }
        if (task.cancelled) throw const _CancelledException();
        final gap = _nextGap(urls[i]);
        if (gap > Duration.zero) await _delay(gap);
        if (task.cancelled) throw const _CancelledException();
        _lastRequest[_hostOf(urls[i])] = _now();
        final bytes = await _fetcher(
          urls[i],
          task.source.imageHeaders,
          task.cancelToken,
        );
        // Even if a custom fetcher ignored the cancel token, discard the result.
        if (task.cancelled) throw const _CancelledException();
        final file = File('${dir.path}/$i${_extOf(urls[i])}');
        await file.writeAsBytes(bytes, flush: true);
        total += bytes.length;
        task.done = i + 1;

        _pushOngoingNotification(force: task.done == task.total);

        _notify();
      }
      await store.recordChapter(key, chapter.id,
          label: chapter.label,
          number: chapter.number,
          pages: urls,
          groups: groups,
          bytes: total);
      _completedBatchCount++;
      _notify();
    } on _CancelledException {
      await _deleteDir(dir);
      await _pruneTitleIfUnused(key, task);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || task.cancelled) {
        await _deleteDir(dir);
        await _pruneTitleIfUnused(key, task);
      } else {
        await _deleteDir(dir);
        _failedBatchCount++;
        _failed.add('$key\x00${chapter.id}');
        await _pruneTitleIfUnused(key, task);
      }
    } catch (_) {
      await _deleteDir(dir);
      if (!task.cancelled) {
        _failedBatchCount++;
        _failed.add('$key\x00${chapter.id}');
      }
      await _pruneTitleIfUnused(key, task);
    }
  }

  /// Politeness gap before hitting [url]: a host's first-ever request goes
  /// immediately; repeats wait the host gap minus the time already elapsed
  /// since the last request, plus a little jitter so waits never become a
  /// deterministic bot signature.
  Duration _nextGap(String url) {
    final host = _hostOf(url);
    final last = _lastRequest[host];
    if (last == null) return Duration.zero;
    final remaining = last.add(_defaultGap).difference(_now());
    if (remaining <= Duration.zero) return Duration.zero;
    final jitter = Duration(milliseconds: _random.nextInt(2 * _jitter.inMilliseconds + 1)) - _jitter;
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
) {
  final rootDir = Directory(rootPath);
  if (!rootDir.existsSync()) return;

  for (final entity in rootDir.listSync()) {
    if (entity is! Directory) continue;
    final dirName = entity.path.split(Platform.pathSeparator).last;
    final chapters = expected[dirName];
    if (chapters == null) {
      try {
        entity.deleteSync(recursive: true);
      } catch (_) {}
      continue;
    }

    for (final chapterDir in entity.listSync()) {
      if (chapterDir is! Directory) continue;
      final chapterDirName =
          chapterDir.path.split(Platform.pathSeparator).last;
      final pageCount = chapters[chapterDirName] ?? 0;

      for (final file in chapterDir.listSync()) {
        if (file is! File) continue;
        final name = file.path.split(Platform.pathSeparator).last;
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
