import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/bookmark.dart';
import '../models/chapter.dart';
import '../services/bookmark_source_entry.dart';
import '../services/chapter_source.dart';
import '../services/scraped_http_client.dart';
import '../services/muted_updates_store.dart';
import '../services/notification_read_store.dart';
import '../services/update_error_store.dart';
import '../services/update_known_store.dart';
import '../services/update_notification_service.dart';
import '../services/update_settings_store.dart';
import '../services/update_sweep_cursor.dart';
import '../services/updates_store.dart';
import '../services/metadata/manga_metadata_service.dart';

/// A single newly published chapter detected during a library update sweep.
class ChapterUpdateEntry {
  const ChapterUpdateEntry({
    required this.chapterId,
    required this.label,
    this.chapterNumber = 0,
    required this.chapterIndex,
    required this.detectedAt,
    this.publishedAt,
    this.scanlator,
    this.memo,
  });

  final String chapterId;
  final String label;
  final double chapterNumber;
  final int chapterIndex;
  final DateTime detectedAt;
  final DateTime? publishedAt;
  final String? scanlator;
  final String? memo;

  /// Reconstructs a [Chapter] for direct downloading or reader launching.
  Chapter toChapter() => Chapter(
        id: chapterId,
        number: chapterNumber,
        title: label,
        publishedAt: publishedAt,
        scanlator: scanlator,
        memo: memo,
      );

  /// Formats a human-readable Mihon-style chapter label (e.g.
  /// `Chapter 15: Unchanging Feelings` or `Chapter 79.2`).
  static String formatChapterLabel(Chapter ch) {
    final trimmed = ch.title?.trim() ?? '';
    if (trimmed.isNotEmpty) {
      if (ch.number > 0) {
        final lower = trimmed.toLowerCase();
        final numStr = Chapter.formatNumber(ch.number);
        final startsWithMarker = lower.startsWith('ch') ||
            lower.startsWith('#') ||
            lower.startsWith(numStr);
        if (!startsWithMarker) {
          return 'Chapter $numStr: $trimmed';
        }
      }
      return trimmed;
    }
    if (ch.number > 0) {
      return 'Chapter ${Chapter.formatNumber(ch.number)}';
    }
    return ch.label;
  }

  Map<String, dynamic> toJson() => {
        'id': chapterId,
        'label': label,
        'number': chapterNumber,
        'index': chapterIndex,
        'detectedAtMs': detectedAt.millisecondsSinceEpoch,
        if (publishedAt != null)
          'publishedAtMs': publishedAt!.millisecondsSinceEpoch,
        if (scanlator != null && scanlator!.isNotEmpty) 'scanlator': scanlator,
        if (memo != null && memo!.isNotEmpty) 'memo': memo,
      };

  factory ChapterUpdateEntry.fromJson(Map<String, dynamic> json) {
    final detectedMs = (json['detectedAtMs'] as num?)?.toInt() ?? 0;
    final publishedMs = (json['publishedAtMs'] as num?)?.toInt();
    return ChapterUpdateEntry(
      chapterId: json['id'] as String? ?? '',
      label: json['label'] as String? ?? '',
      chapterNumber: (json['number'] as num?)?.toDouble() ?? 0,
      chapterIndex: (json['index'] as num?)?.toInt() ?? 0,
      detectedAt: detectedMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(detectedMs)
          : DateTime.now(),
      publishedAt: publishedMs != null && publishedMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(publishedMs)
          : null,
      scanlator: json['scanlator'] as String?,
      memo: json['memo'] as String?,
    );
  }
}

/// One row in the Mihon-style per-chapter Updates feed.
class ChapterUpdateItem {
  const ChapterUpdateItem({
    required this.titleUpdate,
    required this.chapter,
    this.isLegacyAggregate = false,
  });

  final TitleUpdate titleUpdate;
  final ChapterUpdateEntry chapter;

  /// True when synthesized from a persisted [TitleUpdate] that predates
  /// per-chapter storage (`titleUpdate.chapters` is empty).
  final bool isLegacyAggregate;

  String get bookmarkKey => titleUpdate.key;
  String get chapterId => chapter.chapterId;

  /// Stable dismiss key for [Dismissible] and [NotificationReadStore].
  String get dismissKey => isLegacyAggregate
      ? NotificationReadStore.key(titleUpdate.key, titleUpdate.latestIndex)
      : UpdatesProvider.chapterReadKey(titleUpdate.key, chapter.chapterId);
}

/// One followed title's update status relative to its publish baseline.
class TitleUpdate {
  const TitleUpdate({
    required this.key,
    required this.title,
    required this.coverUrl,
    required this.malId,
    required this.sourceId,
    required this.sourceKey,
    required this.newCount,
    required this.started,
    required this.latestLabel,
    required this.latestIndex,
    required this.checkedAt,
    this.chapters = const [],
  });

  final String key;
  final String title;
  final String coverUrl;
  final int malId;

  /// Which built-in source owns this title and its key within it. Empty
  /// for legacy Jikan-era bookmarks -- those still resolve via external source.
  final String sourceId;
  final String sourceKey;

  /// Chapters published since the last-seen latest for this title.
  /// Zero when nothing newer than the stored baseline exists - reading
  /// position and backlog never inflate it; only fresh publications do.
  final int newCount;

  /// Whether the reader has any recorded position for this title.
  final bool started;
  final String latestLabel;
  final int latestIndex;
  final DateTime checkedAt;

  /// Newly published chapter entries saved for the per-chapter Updates feed
  /// (newest first). Empty for legacy aggregate rows.
  final List<ChapterUpdateEntry> chapters;

  TitleUpdate copyWith({
    int? newCount,
    bool? started,
    String? latestLabel,
    int? latestIndex,
    DateTime? checkedAt,
    List<ChapterUpdateEntry>? chapters,
  }) =>
      TitleUpdate(
        key: key,
        title: title,
        coverUrl: coverUrl,
        malId: malId,
        sourceId: sourceId,
        sourceKey: sourceKey,
        newCount: newCount ?? this.newCount,
        started: started ?? this.started,
        latestLabel: latestLabel ?? this.latestLabel,
        latestIndex: latestIndex ?? this.latestIndex,
        checkedAt: checkedAt ?? this.checkedAt,
        chapters: chapters ?? this.chapters,
      );

  Map<String, dynamic> toJson() => {
        'key': key,
        'title': title,
        'coverUrl': coverUrl,
        'malId': malId,
        'sourceId': sourceId,
        'sourceKey': sourceKey,
        'newCount': newCount,
        'started': started,
        'latestLabel': latestLabel,
        'latestIndex': latestIndex,
        'checkedAt': checkedAt.toIso8601String(),
        if (chapters.isNotEmpty)
          'chapters': [for (final c in chapters) c.toJson()],
      };

  factory TitleUpdate.fromJson(Map<String, dynamic> json) {
    final rawChapters = json['chapters'];
    final parsedChapters = <ChapterUpdateEntry>[];
    if (rawChapters is List) {
      for (final item in rawChapters) {
        if (item is Map<String, dynamic>) {
          final entry = ChapterUpdateEntry.fromJson(item);
          if (entry.chapterId.isNotEmpty) {
            parsedChapters.add(entry);
          }
        }
      }
    }
    return TitleUpdate(
      key: json['key'] as String? ?? '',
      title: json['title'] as String? ?? '',
      coverUrl: json['coverUrl'] as String? ?? '',
      malId: (json['malId'] as num?)?.toInt() ?? 0,
      sourceId: json['sourceId'] as String? ?? '',
      sourceKey: json['sourceKey'] as String? ?? '',
      newCount: (json['newCount'] as num?)?.toInt() ?? 0,
      started: json['started'] as bool? ?? false,
      latestLabel: json['latestLabel'] as String? ?? '',
      latestIndex: (json['latestIndex'] as num?)?.toInt() ?? 0,
      checkedAt: json['checkedAt'] != null
          ? DateTime.tryParse(json['checkedAt'] as String) ?? DateTime.now()
          : DateTime.now(),
      chapters: parsedChapters,
    );
  }
}

/// Checks every followed (bookmarked) title against its own stored
/// source's chapter list and tracks how many chapters were published
/// since the last-seen latest. Results feed the notification bell.
class UpdatesProvider extends ChangeNotifier {
  UpdatesProvider({
    NotificationReadStore? readStore,
    UpdateKnownStore? knownStore,
    UpdateSweepCursor? sweepCursor,
    MutedUpdatesStore? mutedStore,
    UpdatesStore? updatesStore,
    UpdateErrorStore? errorStore,
    UpdateNotificationService? notificationService,
    this.settingsStore,
    this.requestDelayOverride,
    this.titleTimeout = const Duration(seconds: 25),
  })
    : _reads = readStore ?? NotificationReadStore(),
      _known = knownStore ?? UpdateKnownStore(),
      _cursor = sweepCursor ?? UpdateSweepCursor(),
      _muted = mutedStore ?? MutedUpdatesStore(),
      _notificationService =
          notificationService ?? UpdateNotificationService.instance,
      _updatesStore = updatesStore ??
          (readStore != null || knownStore != null
              ? InMemoryUpdatesStore()
              : UpdatesStore()),
      _errorStore = errorStore ??
          (readStore != null || knownStore != null
              ? UpdateErrorStore.inMemory()
              : UpdateErrorStore());

  /// Upper bound on one title's chapter fetch. A source that never
  /// answers used to hold the whole sweep open indefinitely.
  final Duration titleTimeout;

  final UpdateSettingsStore? settingsStore;
  final UpdateNotificationService _notificationService;
  final Duration? requestDelayOverride;

  /// Persisted updates store for surviving app restarts immediately.
  final UpdatesStore _updatesStore;
  final UpdateErrorStore _errorStore;
  bool _updatesLoaded = false;
  bool _errorsLoaded = false;
  final Map<String, UpdateErrorEntry> _persistentErrors = {};

  /// All persisted update check failures, newest first.
  List<UpdateErrorEntry> get persistentErrors {
    final list = _persistentErrors.values.toList()
      ..sort((a, b) => b.occurredAtMs.compareTo(a.occurredAtMs));
    return List.unmodifiable(list);
  }

  Future<void> dismissError(String key) async {
    final removed = _persistentErrors.remove(key) != null;
    final removedInMemory = _errors.remove(key) != null;
    if (removed || removedInMemory) notifyListeners();
    await _errorStore.remove(key);
  }

  Future<void> clearAllErrors() async {
    if (_persistentErrors.isEmpty && _errors.isEmpty) return;
    _persistentErrors.clear();
    _errors.clear();
    await _errorStore.clearAll();
    notifyListeners();
  }

  Future<bool> retryError(
    Bookmark bookmark,
    List<ChapterSource> sources,
  ) async {
    await _ensureLoaded();
    final ok = await _checkOne(
      bookmark,
      sources,
      respectCategories: false,
      respectReleaseCadence: false,
      bypassEligibility: true,
    );
    await _flushPendingSweepState();
    if (ok) {
      await _updatesStore.save(_updates, lastCheck: _lastCheck);
    }
    return ok;
  }

  /// Dismissed-notification keys; filters [all] and [totalNew].
  final NotificationReadStore _reads;
  bool _readsLoaded = false;

  /// Per-title publish baseline (latest index already seen); the source
  /// of truth for what counts as new in [refresh].
  final UpdateKnownStore _known;
  bool _knownLoaded = false;

  /// Rotation cursor for the tail sweep; see [UpdateSweepCursor].
  final UpdateSweepCursor _cursor;

  bool _cursorLoaded = false;

  /// Per-title notification mutes; muted titles skip the sweep entirely.
  final MutedUpdatesStore _muted;
  bool _mutedLoaded = false;

  /// Single-flight guard so a startup load and a pull-to-refresh cannot
  /// read the same stores twice in parallel.
  Future<void>? _loading;

  /// First-sight baselines collected during a sweep, flushed in one write.
  final Map<String, int> _pendingBaselines = {};

  /// Baselines lowered when a source removes duplicate/deleted chapters so
  /// future new releases are not swallowed by a stale high index.
  final Map<String, int> _pendingLoweredBaselines = {};
  final Map<String, DateTime> _pendingNextDue = {};
  final Map<String, int> _pendingMisses = {};
  final List<TitleUpdate> _newlyNotifiable = [];
  int _lastSkippedCount = 0;

  /// Number of titles skipped by Smart Update / Category rules on the last sweep.
  int get lastSkippedCount => _lastSkippedCount;

  /// Titles whose last check failed. In-memory only: a stale error must
  /// never survive a restart. The next successful sweep clears the row.
  final Map<String, String> _errors = {};

  /// Why the last check for [key] failed, or null when it succeeded.
  /// Surfaces in the Updates list so a stale unread count is never
  /// mistaken for a real "nothing new" result.
  String? errorFor(String key) => _errors[key];

  /// Chapter counts are index-based; every source flavor must agree on
  /// ascending order for the math below to hold.
  Future<List<Chapter>> _chaptersFor(
    Bookmark bookmark,
    List<ChapterSource> sources,
  ) async {
    final entry = sourceEntryFromBookmark(bookmark);
    if (entry != null) {
      ChapterSource? owned;
      for (final source in sources) {
        if (source.id == entry.sourceId) {
          owned = source;
          break;
        }
      }
      // A stale/unknown source id cannot be queried.
      return owned == null ? const [] : owned.chapters(entry);
    }
    return const [];
  }

  final Map<String, TitleUpdate> _updates = {};
  bool _checking = false;
  int _checkedCount = 0;
  String? _activeRefreshScope;
  bool _hasRunLaunchCheck = false;

  /// True once this app session has already performed an automatic launch
  /// update check (prevents `AutoUpdateInterval.onLaunch` from firing again on
  /// every bell tap or app resume).
  bool get hasRunLaunchCheck => _hasRunLaunchCheck;

  /// Human-readable label of the active refresh scope (e.g. a category name
  /// or `null` when checking all saved titles).
  String? get activeRefreshScope => _activeRefreshScope;

  /// Update entry for [key], or null when no update has been recorded.
  TitleUpdate? updateFor(String key) => _updates[key];

  /// Number of newly detected, unseen chapters for [key], or `0` once
  /// cleared/visited or muted.
  int newCountFor(String key) {
    final update = _updates[key];
    if (update == null) return 0;
    if (isMuted(key) || isRead(update)) return 0;
    return _activeNewCountOf(update);
  }

  /// Active unread chapter count for [update] (respecting per-chapter
  /// dismissals when per-chapter entries are stored).
  int _activeNewCountOf(TitleUpdate update) {
    if (isRead(update)) return 0;
    if (update.chapters.isNotEmpty) {
      return _visibleChaptersOf(update).length;
    }
    return update.newCount;
  }

  List<ChapterUpdateEntry> _visibleChaptersOf(TitleUpdate update) {
    if (isRead(update) || update.chapters.isEmpty) return const [];
    return [
      for (final c in update.chapters)
        if (!_reads.contains(chapterReadKey(update.key, c.chapterId))) c,
    ];
  }

  /// Timestamp of the last recorded chapter update check for [key].
  DateTime? lastCheckedAtFor(String key) => _updates[key]?.checkedAt;

  /// Unmodifiable snapshot of recorded updates keyed by bookmark key.
  Map<String, TitleUpdate> get updatesByKey => Map.unmodifiable(_updates);

  int _totalNewTitlesRevision = -1;
  int _totalNewTitlesCache = 0;

  /// Count of titles currently holding at least one unseen newly detected chapter.
  int get totalNewTitlesCount {
    if (_totalNewTitlesRevision != _revision) {
      _totalNewTitlesCache = _updates.values
          .where((u) => !isMuted(u.key) && _activeNewCountOf(u) > 0)
          .length;
      _totalNewTitlesRevision = _revision;
    }
    return _totalNewTitlesCache;
  }

  static const String _lastTabSeenPrefKey = 'last_updates_tab_seen_ms';
  static const int maxStoredChaptersPerTitle = 50;

  DateTime? _lastTabSeenAt;
  bool _lastTabSeenLoaded = false;

  int _unseenBadgeRevision = -1;
  int _unseenBadgeCache = 0;

  /// Badge count for the Updates navigation tab.
  ///
  /// Clears immediately to `0` when [markTabVisited] is called (leaving the
  /// chapter rows intact in the Updates feed), and rises again only when newer
  /// chapters arrive after that visit.
  int get unseenBadgeCount {
    if (_unseenBadgeRevision != _revision) {
      final seenAt = _lastTabSeenAt;
      var count = 0;
      for (final u in _updates.values) {
        if (isMuted(u.key)) continue;
        final activeCount = _activeNewCountOf(u);
        if (activeCount <= 0) continue;
        if (seenAt == null) {
          count++;
          continue;
        }
        final newestAt = u.chapters.isNotEmpty
            ? _visibleChaptersOf(u)
                .map((c) => c.detectedAt)
                .reduce((a, b) => a.isAfter(b) ? a : b)
            : u.checkedAt;
        if (newestAt.isAfter(seenAt)) {
          count++;
        }
      }
      _unseenBadgeCache = count;
      _unseenBadgeRevision = _revision;
    }
    return _unseenBadgeCache;
  }

  /// Marks the Updates tab as visited: clears the nav-bar badge and cancels
  /// any active Android OS update notifications without removing saved rows.
  Future<void> markTabVisited() async {
    var marker = DateTime.now();
    for (final u in _updates.values) {
      if (u.checkedAt.isAfter(marker)) marker = u.checkedAt;
      for (final c in u.chapters) {
        if (c.detectedAt.isAfter(marker)) marker = c.detectedAt;
      }
    }
    _lastTabSeenAt = marker;
    _lastTabSeenLoaded = true;
    notifyListeners();
    unawaited(_notificationService.cancel());
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_lastTabSeenPrefKey, marker.millisecondsSinceEpoch);
    } catch (_) {}
  }

  /// Per-chapter dismiss key stored in [NotificationReadStore].
  static String chapterReadKey(String bookmarkKey, String chapterId) =>
      'ch:$bookmarkKey:$chapterId';

  /// Marks any unseen update notification for [key] as read.
  Future<void> markReadByKey(String key) async {
    final update = _updates[key];
    if (update == null || isRead(update)) return;
    await markRead(update);
  }

  /// Drops any persisted update notification for [key] (called when a title
  /// is removed from Library so stale update rows, errors, and badges vanish cleanly).
  Future<void> removeByKey(String key) async {
    if (key.isEmpty) return;
    final removedUpdate = _updates.remove(key) != null;
    final removedError = _errors.remove(key) != null;
    final removedPersistentError = _persistentErrors.remove(key) != null;
    if (removedUpdate || removedError || removedPersistentError) {
      notifyListeners();
    }
    await _updatesStore.remove(key);
    if (removedPersistentError) {
      await _errorStore.remove(key);
    }
    await settingsStore?.clearNextDueFor(key);
    if (totalNew == 0) {
      unawaited(_notificationService.cancel());
    }
  }
  int _totalBatchCount = 0;
  DateTime? _lastCheck;

  int _revision = 0;

  @override
  void notifyListeners() {
    _revision++;
    super.notifyListeners();
  }

  int _allRevision = -1;
  List<TitleUpdate> _allCache = const [];

  int _totalNewRevision = -1;
  int _totalNewCache = 0;

  /// Keeps the previous list when the new one holds the same elements, so
  /// a progress tick does not hand the list a new identity.
  static List<T> _stableList<T>(List<T>? previous, List<T> next) {
    if (previous != null && previous.length == next.length) {
      var same = true;
      for (var i = 0; i < next.length; i++) {
        if (!identical(previous[i], next[i])) {
          same = false;
          break;
        }
      }
      if (same) return previous;
    }
    return next;
  }

  /// key -> update status
  Map<String, TitleUpdate> get updates => Map.unmodifiable(_updates);

  bool get checking => _checking;
  int get checkedCount => _checkedCount;
  int get totalBatchCount => _totalBatchCount;
  DateTime? get lastCheck => _lastCheck;

  /// Loads persisted notification updates, read state, baselines,
  /// mutes, and the sweep cursor from disk. Called at app startup so
  /// unread notifications render immediately.
  Future<void> loadPersisted() async {
    if (_updatesLoaded && _loading == null) return;
    await _ensureLoaded();
    notifyListeners();
  }

  /// Re-reads persisted updates, errors, read state, and baselines directly
  /// from disk so results written by the native headless background update
  /// worker appear immediately without restarting the app.
  Future<void> reloadFromDisk() async {
    if (_checking) return;
    await Future.wait<void>([
      _reads.reload().then((_) => _readsLoaded = true),
      _known.reload().then((_) => _knownLoaded = true),
      _muted.reload().then((_) => _mutedLoaded = true),
      if (!_cursorLoaded) _cursor.load().then((_) => _cursorLoaded = true),
      if (settingsStore != null && !settingsStore!.loaded)
        settingsStore!.load(),
      _updatesStore.load(),
      _errorStore.loadAll().then((rows) {
        _persistentErrors
          ..clear()
          ..addEntries(rows.map((e) => MapEntry(e.bookmarkKey, e)));
        _errorsLoaded = true;
      }),
      if (!_lastTabSeenLoaded)
        SharedPreferences.getInstance().then((prefs) {
          final ms = prefs.getInt(_lastTabSeenPrefKey);
          if (ms != null && ms > 0) {
            _lastTabSeenAt = DateTime.fromMillisecondsSinceEpoch(ms);
          }
          _lastTabSeenLoaded = true;
        }).catchError((Object _) {
          _lastTabSeenLoaded = true;
        }),
    ]);
    _lastCheck = _updatesStore.lastCheck;
    _updates
      ..clear()
      ..addAll(_updatesStore.all);
    _updatesLoaded = true;
    notifyListeners();
  }

  /// Loads every persisted tier at once - the old sequential reads made a
  /// cold start pay five disk round trips before the first notification.
  Future<void> _ensureLoaded() =>
      _loading ??= _loadAll().whenComplete(() => _loading = null);

  Future<void> _loadAll() async {
    final loadUpdates = !_updatesLoaded;
    await Future.wait<void>([
      if (!_readsLoaded) _reads.load().then((_) => _readsLoaded = true),
      if (!_knownLoaded) _known.load().then((_) => _knownLoaded = true),
      if (!_mutedLoaded) _muted.load().then((_) => _mutedLoaded = true),
      if (!_cursorLoaded) _cursor.load().then((_) => _cursorLoaded = true),
      if (settingsStore != null && !settingsStore!.loaded)
        settingsStore!.load(),
      if (loadUpdates) _updatesStore.load(),
      if (!_errorsLoaded)
        _errorStore.loadAll().then((rows) {
          _persistentErrors
            ..clear()
            ..addEntries(rows.map((e) => MapEntry(e.bookmarkKey, e)));
          _errorsLoaded = true;
        }),
      if (!_lastTabSeenLoaded)
        SharedPreferences.getInstance().then((prefs) {
          final ms = prefs.getInt(_lastTabSeenPrefKey);
          if (ms != null && ms > 0) {
            _lastTabSeenAt = DateTime.fromMillisecondsSinceEpoch(ms);
          }
          _lastTabSeenLoaded = true;
        }).catchError((Object _) {
          _lastTabSeenLoaded = true;
        }),
    ]);
    if (loadUpdates) {
      _lastCheck = _updatesStore.lastCheck;
      _updates
        ..clear()
        ..addAll(_updatesStore.all);
      _updatesLoaded = true;
    }
  }

  /// Read-state key for [update] (`'$bookmarkKey:$latestIndex'`).
  String readKeyOf(TitleUpdate update) =>
      NotificationReadStore.key(update.key, update.latestIndex);

  /// Whether the user swiped this update's notification away.
  bool isRead(TitleUpdate update) => _reads.contains(readKeyOf(update));

  /// Dismisses this update's notification and persists the read state
  /// immediately; the row disappears from the list and bell badge. The
  /// swiped wave's latest index also becomes the publish baseline, so a
  /// re-check before anything new is published stays quiet. The listener
  /// notification fires before the disk writes resolve so the swiped
  /// card leaves the tree at once.
  Future<void> markRead(TitleUpdate update) async {
    final readKey = readKeyOf(update);
    if (_reads.contains(readKey)) return;
    final chapterKeys = [
      for (final c in update.chapters) chapterReadKey(update.key, c.chapterId),
    ];
    final persisted = chapterKeys.isEmpty
        ? _reads.markRead(readKey)
        : _reads.markAllRead([readKey, ...chapterKeys]);
    final baselinePut = _raiseBaseline(update);
    notifyListeners();
    await persisted;
    await baselinePut;
  }

  /// Dismisses a single chapter row from the Updates feed (explicit swipe).
  ///
  /// When the last visible chapter of a title is dismissed, also acknowledges
  /// the title-level baseline so subsequent sweeps stay quiet until a newer
  /// chapter lands.
  Future<void> dismissChapterUpdate(ChapterUpdateItem item) async {
    if (item.isLegacyAggregate) {
      await markRead(item.titleUpdate);
      return;
    }
    final key = item.bookmarkKey;
    final current = _updates[key] ?? item.titleUpdate;
    final chKey = chapterReadKey(key, item.chapterId);
    if (_reads.contains(chKey)) return;

    final persisted = _reads.markRead(chKey);
    final remaining = _visibleChaptersOf(current);
    Future<void>? titleReadFut;
    Future<void>? baselineFut;
    if (remaining.isEmpty) {
      titleReadFut = _reads.markRead(readKeyOf(current));
      baselineFut = _raiseBaseline(current);
    }
    notifyListeners();
    await persisted;
    if (titleReadFut != null) await titleReadFut;
    if (baselineFut != null) await baselineFut;
  }

  /// Restores a previously swiped chapter row (Undo snackbar).
  Future<void> restoreChapterUpdate(ChapterUpdateItem item) async {
    if (item.isLegacyAggregate) {
      await unmarkRead(item.titleUpdate);
      return;
    }
    final key = item.bookmarkKey;
    final current = _updates[key] ?? item.titleUpdate;
    final chKey = chapterReadKey(key, item.chapterId);
    await _reads.unmarkRead(chKey);
    final titleKey = readKeyOf(current);
    if (_reads.contains(titleKey)) {
      await _reads.unmarkRead(titleKey);
      final prevBaseline = current.latestIndex - current.newCount;
      if (prevBaseline >= 0) {
        await _known.put(key, prevBaseline);
      }
    }
    notifyListeners();
  }

  /// Automatically removes a chapter from the Updates feed once the reader
  /// finishes reading it from start to finish (or marks it read).
  Future<void> clearCompletedChapter(
    String bookmarkKey,
    String chapterId,
  ) async {
    if (bookmarkKey.isEmpty || chapterId.isEmpty) return;
    await _ensureLoaded();
    final current = _updates[bookmarkKey];
    if (current == null || current.chapters.isEmpty) return;
    final idx = current.chapters.indexWhere((c) => c.chapterId == chapterId);
    if (idx < 0) return;

    final chKey = chapterReadKey(bookmarkKey, chapterId);
    final nextChapters = [
      for (final c in current.chapters)
        if (c.chapterId != chapterId) c,
    ];
    final nextVisibleCount = nextChapters
        .where((c) => !_reads.contains(chapterReadKey(bookmarkKey, c.chapterId)))
        .length;
    final updated = current.copyWith(
      newCount: nextVisibleCount,
      chapters: nextChapters,
    );
    _updates[bookmarkKey] = updated;

    final readFut = _reads.markRead(chKey);
    Future<void>? titleReadFut;
    Future<void>? baselineFut;
    if (nextVisibleCount == 0) {
      titleReadFut = _reads.markRead(readKeyOf(updated));
      baselineFut = _raiseBaseline(updated);
    }
    notifyListeners();
    await readFut;
    if (titleReadFut != null) await titleReadFut;
    if (baselineFut != null) await baselineFut;
    await _updatesStore.upsertOne(updated, lastCheck: _lastCheck);
    if (totalNew == 0) {
      unawaited(_notificationService.cancel());
    }
  }

  /// Dismisses all unread update notifications and persists read state immediately.
  /// Also raises baselines for all dismissed rows so subsequent re-checks stay quiet.
  Future<void> markAllRead() async {
    await markAllReadWithUndo();
  }

  /// Dismisses all unread update notifications and returns the exact keys and
  /// prior baselines modified so Undo restores only what this action dismissed
  /// without resurrecting previously dismissed chapters.
  Future<({List<String> readKeys, Map<String, int?> previousBaselines})>
      markAllReadWithUndo() async {
    final unread =
        all.where((u) => !isMuted(u.key) && !isRead(u)).toList();
    if (unread.isEmpty) {
      return (readKeys: const <String>[], previousBaselines: const <String, int?>{});
    }
    final keys = <String>[];
    final baselines = <String, int>{};
    final previousBaselines = <String, int?>{};
    for (final u in unread) {
      final titleKey = readKeyOf(u);
      if (!_reads.contains(titleKey)) {
        keys.add(titleKey);
      }
      for (final c in u.chapters) {
        final chKey = chapterReadKey(u.key, c.chapterId);
        if (!_reads.contains(chKey)) {
          keys.add(chKey);
        }
      }
      final current = _known.get(u.key);
      if (current == null || current < u.latestIndex) {
        previousBaselines[u.key] = current ?? (u.latestIndex - u.newCount);
        baselines[u.key] = u.latestIndex;
      }
    }
    await _reads.markAllRead(keys);
    notifyListeners();
    await _known.putAll(baselines);
    unawaited(_notificationService.cancel());
    return (readKeys: keys, previousBaselines: previousBaselines);
  }

  /// Restores the exact read state and baselines captured by [markAllReadWithUndo].
  Future<void> restoreMarkAllRead(
    ({List<String> readKeys, Map<String, int?> previousBaselines}) snapshot,
  ) async {
    if (snapshot.readKeys.isEmpty && snapshot.previousBaselines.isEmpty) return;
    for (final key in snapshot.readKeys) {
      await _reads.unmarkRead(key);
    }
    for (final entry in snapshot.previousBaselines.entries) {
      final prev = entry.value;
      if (prev != null && prev >= 0) {
        await _known.put(entry.key, prev);
      }
    }
    notifyListeners();
  }

  /// Restores an update row previously dismissed, removing its read key and
  /// rolling back its baseline to the chapter count prior to this update wave.
  Future<void> unmarkRead(TitleUpdate update) async {
    final readKey = readKeyOf(update);
    await _reads.unmarkRead(readKey);
    for (final c in update.chapters) {
      await _reads.unmarkRead(chapterReadKey(update.key, c.chapterId));
    }
    final prevBaseline = update.latestIndex - update.newCount;
    if (prevBaseline >= 0) {
      await _known.put(update.key, prevBaseline);
    }
    notifyListeners();
  }

  /// Raises (never lowers) [update.key]'s stored baseline to
  /// [TitleUpdate.latestIndex].
  Future<void> _raiseBaseline(TitleUpdate update) async {
    final current = _known.get(update.key);
    if (current != null && current >= update.latestIndex) return;
    await _known.put(update.key, update.latestIndex);
  }

  /// Whether [key]'s title is muted (the sweep skips it; the list and
  /// bell badge exclude it).
  bool isMuted(String key) => _muted.isMuted(key);

  /// Mutes or unmutes [key]'s title and refreshes the list immediately.
  /// The stored row (if any) stays visible, muted-marked, but its count
  /// never badges; the sweep stops re-checking the title either way.
  void setMuted(String key, bool muted) {
    _muted.setMuted(key, muted).then((_) {}, onError: (_) {});
    notifyListeners();
  }

  static const Duration _progressNotifyGap = Duration(milliseconds: 200);
  DateTime _lastProgressNotify = DateTime.fromMillisecondsSinceEpoch(0);

  /// Notifies at most every [progressNotifyGap] while a sweep streams in;
  /// the old fixed "every 5 checks" made the whole list pop in chunks.
  void _notifyProgress({bool force = false}) {
    final now = DateTime.now();
    if (!force && now.difference(_lastProgressNotify) < _progressNotifyGap) {
      return;
    }
    _lastProgressNotify = now;
    notifyListeners();
  }

  /// Total newly published chapters across followed titles - the bell
  /// badge. Read-dismissed updates and zero-delta rows do not count.
  int get totalNew {
    if (_totalNewRevision != _revision) {
      _totalNewCache = _updates.values
          .where((u) => !isMuted(u.key) && !isRead(u))
          .fold(0, (sum, u) => sum + _activeNewCountOf(u));
      _totalNewRevision = _revision;
    }
    return _totalNewCache;
  }

  List<TitleUpdate> get all {
    if (_allRevision != _revision) {
      // Muted rows stay listed (bell-off, never counted) so the mute can
      // be undone from this screen; the sweep never refreshes them.
      final list = _updates.values
          .where((u) =>
              !isRead(u) && (_activeNewCountOf(u) > 0 || isMuted(u.key)))
          .toList()
        ..sort((a, b) {
          final byCount =
              _activeNewCountOf(b).compareTo(_activeNewCountOf(a));
          return byCount != 0 ? byCount : a.title.compareTo(b.title);
        });
      _allCache = _stableList(_allCache, List.unmodifiable(list));
      _allRevision = _revision;
    }
    return _allCache;
  }

  int _chapterItemsRevision = -1;
  List<ChapterUpdateItem> _chapterItemsCache = const [];

  /// Per-chapter Mihon-style Updates feed, sorted newest-first by detection
  /// day/time, then descending chapter index within the same title.
  List<ChapterUpdateItem> get chapterItems {
    if (_chapterItemsRevision != _revision) {
      final list = <ChapterUpdateItem>[];
      for (final u in _updates.values) {
        if (isRead(u)) continue;
        final visible = _visibleChaptersOf(u);
        if (visible.isNotEmpty) {
          for (final ch in visible) {
            list.add(ChapterUpdateItem(titleUpdate: u, chapter: ch));
          }
        } else if (u.chapters.isEmpty && (u.newCount > 0 || isMuted(u.key))) {
          // Legacy pre-v9 aggregate row (or muted row with no chapter entries).
          list.add(
            ChapterUpdateItem(
              titleUpdate: u,
              chapter: ChapterUpdateEntry(
                chapterId: '',
                label: u.latestLabel.isNotEmpty ? u.latestLabel : 'New chapter',
                chapterIndex: u.latestIndex,
                detectedAt: u.checkedAt,
              ),
              isLegacyAggregate: true,
            ),
          );
        }
      }
      list.sort((a, b) {
        final dayA = DateTime(
          a.chapter.detectedAt.year,
          a.chapter.detectedAt.month,
          a.chapter.detectedAt.day,
        );
        final dayB = DateTime(
          b.chapter.detectedAt.year,
          b.chapter.detectedAt.month,
          b.chapter.detectedAt.day,
        );
        final byDay = dayB.compareTo(dayA);
        if (byDay != 0) return byDay;
        final byTime = b.chapter.detectedAt.compareTo(a.chapter.detectedAt);
        if (byTime != 0) return byTime;
        final byTitle = a.titleUpdate.title.compareTo(b.titleUpdate.title);
        if (byTitle != 0) return byTitle;
        return b.chapter.chapterIndex.compareTo(a.chapter.chapterIndex);
      });
      _chapterItemsCache = List.unmodifiable(list);
      _chapterItemsRevision = _revision;
    }
    return _chapterItemsCache;
  }

  List<ChapterUpdateEntry> _mergeDiscoveredChapters({
    required String bookmarkKey,
    required TitleUpdate? prev,
    required List<Chapter> chapters,
    required int? known,
    required Set<String> completedIds,
    required DateTime now,
  }) {
    final byId = <String, ChapterUpdateEntry>{};
    if (prev != null && !isRead(prev)) {
      for (final existing in prev.chapters) {
        if (existing.chapterId.isEmpty) continue;
        if (completedIds.contains(existing.chapterId)) continue;
        if (_reads.contains(chapterReadKey(bookmarkKey, existing.chapterId))) {
          continue;
        }
        byId[existing.chapterId] = existing;
      }
    }
    if (known != null && chapters.length - 1 > known) {
      final start = (known + 1).clamp(0, chapters.length);
      for (var i = start; i < chapters.length; i++) {
        final ch = chapters[i];
        if (ch.id.isEmpty) continue;
        if (completedIds.contains(ch.id)) continue;
        if (_reads.contains(chapterReadKey(bookmarkKey, ch.id))) continue;
        byId.putIfAbsent(
          ch.id,
          () => ChapterUpdateEntry(
            chapterId: ch.id,
            label: ChapterUpdateEntry.formatChapterLabel(ch),
            chapterNumber: ch.number,
            chapterIndex: i,
            detectedAt: now,
            publishedAt: ch.publishedAt,
            scanlator: ch.scanlator,
            memo: ch.memo,
          ),
        );
      }
    }
    final merged = byId.values.toList()
      ..sort((a, b) {
        final byTime = b.detectedAt.compareTo(a.detectedAt);
        if (byTime != 0) return byTime;
        return b.chapterIndex.compareTo(a.chapterIndex);
      });
    if (merged.length > maxStoredChaptersPerTitle) {
      return merged.sublist(0, maxStoredChaptersPerTitle);
    }
    return merged;
  }

  static const int activeBatchSize = 12;
  static const int tailBatchSize = 25;

  /// Checks whether [bookmark] is eligible for chapter update sweeps under
  /// active Smart Update and category exclusion rules.
  bool isEligibleForUpdate(
    Bookmark bookmark, {
    bool respectCategories = true,
    bool respectReleaseCadence = true,
    UpdateSettingsStore? settingsOverride,
    DateTime? now,
  }) {
    if (_muted.isMuted(bookmark.key)) return false;
    // Honor Mihon's ONLY_FETCH_ONCE strategy once chapters have been fetched.
    if (bookmark.updateStrategy == 1 && bookmark.chapterCount > 0) return false;

    final settings = settingsOverride ?? settingsStore;

    if (respectCategories &&
        settings != null &&
        settings.excludedCategories.isNotEmpty &&
        bookmark.categories.isNotEmpty &&
        bookmark.categories.every(settings.excludedCategories.contains)) {
      return false;
    }

    final status = bookmark.status.trim().toLowerCase();
    final checkCompleted = settings?.skipCompletedOrDropped ?? true;
    if (settings != null) {
      if (!settings.isStatusIncluded(bookmark.status)) {
        return false;
      }
    } else if (status == 'completed' || status == 'dropped') {
      return false;
    }

    // Check canonical metadata publishing status (0ms in-memory Frame-0 peek)
    if (checkCompleted &&
        bookmark.sourceId.isNotEmpty &&
        bookmark.sourceKey.isNotEmpty) {
      final meta = MangaMetadataService.instance
          .getCached(bookmark.sourceId, bookmark.sourceKey);
      if (meta != null) {
        final pubStatus = meta.status.trim().toLowerCase();
        if (pubStatus == 'completed' ||
            pubStatus == 'finished' ||
            pubStatus == 'cancelled') {
          return false;
        }
      }
    }

    if (settings != null) {
      if (settings.skipNotStarted &&
          !bookmark.hasProgress &&
          bookmark.completedChapterIds.isEmpty) {
        return false;
      }
      if (settings.skipWithUnread && bookmark.unreadCount > 0) {
        return false;
      }
      if (respectReleaseCadence && settings.useReleaseCadence) {
        final dueAt = settings.nextDueAtFor(bookmark.key);
        if (dueAt != null && (now ?? DateTime.now()).isBefore(dueAt)) {
          return false;
        }
      }
    }

    return true;
  }

  /// Re-check saved titles belonging to [category] without pruning update
  /// entries from other categories or disturbing the global sweep cursor.
  Future<void> refreshCategory(
    String category,
    List<Bookmark> allBookmarks, {
    required List<ChapterSource> sources,
    bool force = true,
  }) {
    final subset = allBookmarks
        .where((b) => b.categories.contains(category))
        .toList();
    return refresh(
      subset,
      sources: sources,
      force: force,
      preserveOtherUpdates: true,
      advanceCursor: false,
      respectCategories: false,
      scopeLabel: category,
    );
  }

  /// Re-check saved titles, prioritizing sources with the largest entry count
  /// and throttling requests sequentially per source.
  ///
  /// Automatic sweeps (`force: false`) use a bounded two-tier rotating batch
  /// (12 active + 25 tail = 37) to stay polite in the background. Manual
  /// refreshes (`force: true`) check all eligible titles unless [boundedBatch]
  /// is explicitly set to `true`.
  Future<void> refresh(
    List<Bookmark> bookmarks, {
    required List<ChapterSource> sources,
    bool force = false,
    Duration? cooldown,
    bool preserveOtherUpdates = false,
    bool advanceCursor = true,
    bool respectCategories = true,
    bool? boundedBatch,
    String? scopeLabel,
  }) async {
    await _ensureLoaded();
    if (_checking) return;
    if (!force &&
        cooldown != null &&
        _lastCheck != null &&
        DateTime.now().difference(_lastCheck!) < cooldown) {
      return;
    }
    _checking = true;
    _checkedCount = 0;
    _totalBatchCount = 0;
    _lastSkippedCount = 0;
    _activeRefreshScope = scopeLabel;
    _hasRunLaunchCheck = true;
    notifyListeners();

    var anyChecked = false;
    try {
      final now = DateTime.now();
      final respectReleaseCadence = !force;
      final availableSourceIds = <String>{for (final s in sources) s.id};
      final seenKeys = <String>{};
      final uniqueBookmarks = <Bookmark>[
        for (final b in bookmarks)
          if (b.key.isNotEmpty && seenKeys.add(b.key)) b,
      ];
      final resolvable = <Bookmark>[
        for (final b in uniqueBookmarks)
          if (_hasResolvableSource(b, availableSourceIds)) b,
      ];
      final eligible = resolvable
          .where(
            (b) => isEligibleForUpdate(
              b,
              respectCategories: respectCategories,
              respectReleaseCadence: respectReleaseCadence,
              now: now,
            ),
          )
          .toList();
      _lastSkippedCount = max(0, resolvable.length - eligible.length);
      if (eligible.isEmpty) {
        _totalBatchCount = 0;
        _checkedCount = 0;
        return;
      }

      final useBoundedBatch = boundedBatch ?? !force;
      final List<Bookmark> batch;
      final tail = eligible.skip(activeBatchSize).toList();
      int tailStart = 0;
      int tailCount = 0;
      if (useBoundedBatch) {
        final active = eligible.take(activeBatchSize).toList();
        final tailBatch = <Bookmark>[];
        if (tail.isNotEmpty) {
          tailStart = advanceCursor ? (_cursor.offset % tail.length) : 0;
          tailCount = min(tailBatchSize, tail.length);
          for (var i = 0; i < tailCount; i++) {
            tailBatch.add(tail[(tailStart + i) % tail.length]);
          }
        }
        batch = [...active, ...tailBatch];
      } else {
        batch = eligible;
      }
      _totalBatchCount = batch.length;
      _checkedCount = 0;
      notifyListeners();

      int newCursorOffset = _cursor.offset;
      if (useBoundedBatch && advanceCursor && tail.isNotEmpty && tailCount > 0) {
        newCursorOffset = (tailStart + tailCount) % tail.length;
      }

      final groups = <String, List<Bookmark>>{};
      for (final bookmark in batch) {
        groups
            .putIfAbsent(_groupFor(bookmark, sources), () => [])
            .add(bookmark);
      }

      // Mihon-style Source Prioritization: largest library sources run first,
      // drained through a bounded pool of up to 3 active source queues.
      final orderedGroups = groups.entries.toList()
        ..sort((a, b) => b.value.length.compareTo(a.value.length));
      var nextGroup = 0;
      const maxConcurrentGroups = 3;
      Future<void> groupWorker() async {
        while (nextGroup < orderedGroups.length) {
          final group = orderedGroups[nextGroup++];
          final groupChecked = await _runGroup(
            group.value,
            sources,
            _concurrencyFor(group.key, sources),
            _delayFor(group.key, sources),
            respectCategories: respectCategories,
            respectReleaseCadence: respectReleaseCadence,
          );
          if (groupChecked) anyChecked = true;
        }
      }

      await Future.wait([
        for (var i = 0;
            i < maxConcurrentGroups && i < orderedGroups.length;
            i++)
          groupWorker(),
      ]);

      if (useBoundedBatch && advanceCursor && tail.isNotEmpty && tailCount > 0) {
        await _cursor.put(newCursorOffset);
      }
    } finally {
      _checking = false;
      _activeRefreshScope = null;
      if (anyChecked) {
        _lastCheck = DateTime.now();
      }
      if (!preserveOtherUpdates) {
        final validKeys = bookmarks.map((b) => b.key).toSet();
        _updates.removeWhere((key, _) => !validKeys.contains(key));
        _errors.removeWhere((key, _) => !validKeys.contains(key));
        final staleErrorKeys = _persistentErrors.keys
            .where((key) => !validKeys.contains(key))
            .toList();
        for (final staleKey in staleErrorKeys) {
          _persistentErrors.remove(staleKey);
          await _errorStore.remove(staleKey);
        }
        await settingsStore?.pruneTrackingMaps(validKeys);
      }
      await _flushPendingSweepState();
      await _updatesStore.save(_updates, lastCheck: _lastCheck);
      notifyListeners();
    }
  }

  Future<void> _flushPendingSweepState() async {
    if (_pendingBaselines.isNotEmpty) {
      final pending = Map<String, int>.from(_pendingBaselines);
      _pendingBaselines.clear();
      await _known.putAll(pending);
    }
    if (_pendingLoweredBaselines.isNotEmpty) {
      final lowered = Map<String, int>.from(_pendingLoweredBaselines);
      _pendingLoweredBaselines.clear();
      for (final entry in lowered.entries) {
        await _known.put(entry.key, entry.value);
      }
    }
    if (_pendingNextDue.isNotEmpty) {
      final pendingDue = Map<String, DateTime>.from(_pendingNextDue);
      _pendingNextDue.clear();
      await settingsStore?.recordNextDueBatch(pendingDue);
    }
    if (_pendingMisses.isNotEmpty) {
      final pendingMisses = Map<String, int>.from(_pendingMisses);
      _pendingMisses.clear();
      await settingsStore?.recordConsecutiveMissesBatch(pendingMisses);
    }
    if (_newlyNotifiable.isNotEmpty) {
      final toNotify = List<TitleUpdate>.of(_newlyNotifiable);
      _newlyNotifiable.clear();
      final shouldNotify = settingsStore?.notifyOnNewChapters ?? true;
      if (shouldNotify) {
        unawaited(
          _notificationService.showNewChapters(
            toNotify,
            hideContent: settingsStore?.hideNotificationContent ?? false,
          ),
        );
      }
    }
  }

  /// Counts newly detected chapters without resurrecting already-completed or
  /// dismissed chapters as a phantom legacy aggregate count.
  static int _resolvedNewCount({
    required List<Chapter> chapters,
    required int? known,
    required List<ChapterUpdateEntry> mergedChapters,
  }) {
    if (mergedChapters.isNotEmpty) return mergedChapters.length;
    if (known == null || chapters.length - 1 <= known) return 0;
    final start = (known + 1).clamp(0, chapters.length);
    var idlessCount = 0;
    for (var i = start; i < chapters.length; i++) {
      if (chapters[i].id.isEmpty) idlessCount++;
    }
    return idlessCount;
  }

  /// Records freshly fetched chapters from a direct single-series pull-to-refresh,
  /// bypassing Smart Update eligibility rules and syncing notifications/baselines.
  Future<void> recordSeriesChaptersCheck({
    required Bookmark bookmark,
    required List<Chapter> chapters,
  }) async {
    await _ensureLoaded();
    if (chapters.isEmpty) return;

    final now = DateTime.now();
    final latestIndex = chapters.length - 1;
    final known = _known.get(bookmark.key);
    final prev = _updates[bookmark.key];
    final mergedChapters = _mergeDiscoveredChapters(
      bookmarkKey: bookmark.key,
      prev: prev,
      chapters: chapters,
      known: known,
      completedIds: bookmark.completedChapterIds.toSet(),
      now: now,
    );
    final newCount = _resolvedNewCount(
      chapters: chapters,
      known: known,
      mergedChapters: mergedChapters,
    );
    final started = bookmark.lastChapterId.isNotEmpty ||
        bookmark.lastChapterIndex > 0 ||
        bookmark.completedChapterIds.isNotEmpty;

    _errors.remove(bookmark.key);
    final removedPersistentError =
        _persistentErrors.remove(bookmark.key) != null;
    if (removedPersistentError) {
      await _errorStore.remove(bookmark.key);
    }
    final updated = TitleUpdate(
      key: bookmark.key,
      title: bookmark.title,
      coverUrl: bookmark.coverUrl,
      malId: bookmark.malId,
      sourceId: bookmark.sourceId,
      sourceKey: bookmark.sourceKey,
      newCount: newCount,
      started: started,
      latestLabel: chapters[latestIndex].label,
      latestIndex: latestIndex,
      checkedAt: now,
      chapters: mergedChapters,
    );
    _updates[bookmark.key] = updated;

    if (known == null || latestIndex < known) {
      await _known.put(bookmark.key, latestIndex);
    }
    final nextMisses = newCount > 0
        ? 0
        : (settingsStore?.consecutiveMissesFor(bookmark.key) ?? 0);
    final nextDue = UpdateSettingsStore.estimateNextDueAt(
      chapters,
      consecutiveMisses: nextMisses,
    );
    await settingsStore?.recordConsecutiveMissesBatch({bookmark.key: nextMisses});
    await settingsStore?.recordNextDueBatch({bookmark.key: nextDue});
    await _updatesStore.upsertOne(updated, lastCheck: _lastCheck);
    notifyListeners();
  }

  static const String _legacyGroup = '__legacy__';
  static const String _staleGroup = '__stale__';

  bool _hasResolvableSource(
    Bookmark bookmark,
    Set<String> availableSourceIds,
  ) {
    final entry = sourceEntryFromBookmark(bookmark);
    if (entry == null) return false;
    return availableSourceIds.contains(entry.sourceId);
  }

  /// Sweep group for [bookmark]: its owning source id, or a pseudo id for
  /// a legacy external source bookmark / a stale source id.
  String _groupFor(Bookmark bookmark, List<ChapterSource> sources) {
    final entry = sourceEntryFromBookmark(bookmark);
    if (entry == null) return _legacyGroup;
    for (final source in sources) {
      if (source.id == entry.sourceId) return source.id;
    }
    return _staleGroup;
  }

  int _concurrencyFor(String groupId, List<ChapterSource> sources) {
    if (groupId == _legacyGroup) return 2;
    if (groupId == _staleGroup) return 1;
    for (final source in sources) {
      if (source.id == groupId) return max(1, source.updateConcurrency);
    }
    return 1;
  }

  Duration _delayFor(String groupId, List<ChapterSource> sources) {
    if (requestDelayOverride != null) return requestDelayOverride!;
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return Duration.zero;
    }
    if (groupId == _legacyGroup) return const Duration(milliseconds: 150);
    if (groupId == _staleGroup) return Duration.zero;
    for (final source in sources) {
      if (source.id == groupId) return source.updateRequestDelay;
    }
    return const Duration(milliseconds: 600);
  }

  /// Drains [items] with [width] workers and a polite [delay] between
  /// sequential requests to the same source. Returns `true` when at least one
  /// title resolved against a live source and returned chapters.
  Future<bool> _runGroup(
    List<Bookmark> items,
    List<ChapterSource> sources,
    int width,
    Duration delay, {
    required bool respectCategories,
    required bool respectReleaseCadence,
  }) async {
    var next = 0;
    var anyChecked = false;
    Future<void> worker() async {
      while (next < items.length) {
        final idx = next++;
        final checked = _muted.isMuted(items[idx].key)
            ? false
            : await _checkOne(
                items[idx],
                sources,
                respectCategories: respectCategories,
                respectReleaseCadence: respectReleaseCadence,
                bypassEligibility: true,
              );
        if (checked) anyChecked = true;
        _checkedCount++;
        _notifyProgress(force: _checkedCount >= _totalBatchCount);
        // `next` is the shared claim index, not this worker's position: sleep
        // only while unclaimed work remains, so the last item a worker takes
        // never pays a trailing politeness delay before the loop exits.
        if (delay > Duration.zero && next < items.length) {
          await Future<void>.delayed(delay);
        }
      }
    }

    await Future.wait([
      for (var i = 0; i < width && i < items.length; i++) worker(),
    ]);
    return anyChecked;
  }

  Future<bool> _checkOne(
    Bookmark bookmark,
    List<ChapterSource> sources, {
    required bool respectCategories,
    required bool respectReleaseCadence,
    bool bypassEligibility = false,
  }) async {
    if (!bypassEligibility &&
        !isEligibleForUpdate(
          bookmark,
          respectCategories: respectCategories,
          respectReleaseCadence: respectReleaseCadence,
        )) {
      return false;
    }
    try {
      // An update sweep is speculative: it must never sit in front of a
      // request the reader is waiting on.
      final chapters = await runWithScrapePriority(
        ScrapePriority.background,
        () => _chaptersFor(bookmark, sources),
      ).timeout(titleTimeout);
      if (chapters.isEmpty) return false;

      final now = DateTime.now();
      final latestIndex = chapters.length - 1;
      final known = _known.get(bookmark.key);
      final prev = _updates[bookmark.key];
      final mergedChapters = _mergeDiscoveredChapters(
        bookmarkKey: bookmark.key,
        prev: prev,
        chapters: chapters,
        known: known,
        completedIds: bookmark.completedChapterIds.toSet(),
        now: now,
      );
      final newCount = _resolvedNewCount(
        chapters: chapters,
        known: known,
        mergedChapters: mergedChapters,
      );
      final started = bookmark.lastChapterId.isNotEmpty ||
          bookmark.lastChapterIndex > 0 ||
          bookmark.completedChapterIds.isNotEmpty;

      final recoveredFromError = _errors.remove(bookmark.key) != null;
      final recoveredFromPersistentError =
          _persistentErrors.remove(bookmark.key) != null;
      final Future<void>? errorRemoval = recoveredFromPersistentError
          ? _errorStore.remove(bookmark.key)
          : null;

      final updated = TitleUpdate(
        key: bookmark.key,
        title: bookmark.title,
        coverUrl: bookmark.coverUrl,
        malId: bookmark.malId,
        sourceId: bookmark.sourceId,
        sourceKey: bookmark.sourceKey,
        newCount: newCount,
        started: started,
        latestLabel: chapters[latestIndex].label,
        latestIndex: latestIndex,
        checkedAt: now,
        chapters: mergedChapters,
      );
      _updates[bookmark.key] = updated;

      final previousLatest = prev?.latestIndex ?? known;
      final foundNewThisSweep =
          known != null && newCount > 0 && latestIndex > previousLatest!;

      if (known == null) {
        _pendingBaselines[bookmark.key] = latestIndex;
      } else if (latestIndex < known) {
        _pendingLoweredBaselines[bookmark.key] = latestIndex;
      }
      if (settingsStore != null) {
        final nextMisses = known == null || foundNewThisSweep
            ? 0
            : settingsStore!.consecutiveMissesFor(bookmark.key) + 1;
        _pendingMisses[bookmark.key] = nextMisses;
        _pendingNextDue[bookmark.key] = UpdateSettingsStore.estimateNextDueAt(
          chapters,
          consecutiveMisses: nextMisses,
        );
      }
      if (foundNewThisSweep && !isMuted(bookmark.key) && !isRead(updated)) {
        _newlyNotifiable.add(updated);
      }
      if (recoveredFromError ||
          recoveredFromPersistentError ||
          (newCount > 0 && (prev == null || prev.newCount != newCount))) {
        notifyListeners();
      }
      if (errorRemoval != null) {
        await errorRemoval;
      }
      return true;
    } catch (e) {
      debugPrint('Update check failed for ${bookmark.title}: $e');
      final (type, message) = classifyUpdateError(e);
      final errEntry = UpdateErrorEntry(
        bookmarkKey: bookmark.key,
        title: bookmark.title,
        coverUrl: bookmark.coverUrl,
        sourceId: bookmark.sourceId,
        sourceKey: bookmark.sourceKey,
        errorType: type,
        errorMessage: message,
        occurredAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      _persistentErrors[bookmark.key] = errEntry;
      unawaited(_errorStore.upsert(errEntry));
      if (_errors[bookmark.key] == null) {
        _errors[bookmark.key] = 'Couldn\'t check for updates';
      }
      notifyListeners();
      return false;
    }
  }
}
