
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/bookmark.dart';
import '../models/bookmark_progress_event.dart';
import '../models/chapter_record.dart';
import '../models/manga.dart';
import '../services/bookmark_store.dart';
import '../services/chapter_store.dart';
import '../services/crash_log_service.dart';
import '../services/local_progress_store.dart';
import '../services/read_event_store.dart';
import '../services/update_settings_store.dart';
import '../services/updates_store.dart';
import '../tracker/sync/progress_numbers.dart';

/// The reader's saved titles and reading positions (100% local-first on SQLite).
///
/// Progress lives in two local tiers: saved bookmarks persisted via
/// [BookmarkStore] ([_items]); titles never explicitly saved keep device-local
/// progress in [LocalProgressStore] (mirrored in [_localItems]) and are only
/// promoted into saved bookmarks by an explicit save via [toggleEntry].
/// Un-saving demotes the bookmark's progress back into the local tier, so
/// read-state, position, and pins survive removal.
class BookmarkProvider extends ChangeNotifier {
  BookmarkProvider({
    this.uid = 'local',
    BookmarkStore? store,
    LocalProgressStore? localProgress,
    this.readEvents,
    this.onBookmarkRemoved,
    this.onChapterCompleted,
    ChapterStore? chapters,
  })  : _store = store ?? BookmarkStore(),
        _localProgress = localProgress ?? LocalProgressStore(),
        _chapters = chapters ?? ChapterStore();

  /// Per-chapter progress tier. Table-backed, so it needs no shared instance;
  /// when SQLite is unavailable every write is a no-op.
  final ChapterStore _chapters;

  /// Invoked when a saved title is removed so callers can clean up
  /// device-local side data (the download service deletes its chapters).
  final void Function(String key)? onBookmarkRemoved;

  /// Invoked whenever a chapter newly transitions to completed (either via
  /// reading to the end or marking read), so callers can apply auto-cleanup
  /// rules such as deleting downloaded chapters after reading.
  final void Function(String key, String chapterId, {required bool isPinned})?
      onChapterCompleted;

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    unawaited(_progressEvents.close());
    unawaited(_savedEvents.close());
    super.dispose();
  }

  final String uid;
  final BookmarkStore _store;
  final LocalProgressStore _localProgress;

  /// Device-local completed-chapter log feeding the stats screen; null
  /// skips recording (tests that never assert on it). Public so the
  /// Profile > Reading stats tile hands the SAME instance to the screen.
  final ReadEventStore? readEvents;

  StreamSubscription? _sub;
  Map<String, Bookmark> _items = {};

  /// Bumped on every [notifyListeners] - the single invalidation signal for
  /// the derived views below.
  ///
  /// Every mutation of the two tiers already ends in a notification, so
  /// hooking the counter here means a derived view can never go stale: it
  /// is rebuilt exactly when the UI is told the data changed.
  int _revision = 0;

  @override
  void notifyListeners() {
    _revision++;
    super.notifyListeners();
  }

  // Memoized derived views, each rebuilt only when the revision moves.
  int _itemsCacheRevision = -1;
  Map<String, Bookmark> _itemsCache = const {};
  int _allCacheRevision = -1;
  List<Bookmark> _allCache = const [];
  int _categoryNamesCacheRevision = -1;
  List<String> _categoryNamesCache = const [];
  int _inProgressCacheRevision = -1;
  List<Bookmark> _inProgressCache = const [];
  int _localEntriesCacheRevision = -1;
  List<Bookmark> _localEntriesCache = const [];
  int _continueEntriesCacheRevision = -1;
  List<Bookmark> _continueEntriesCache = const [];

  final StreamController<BookmarkProgressEvent> _progressEvents =
      StreamController<BookmarkProgressEvent>.broadcast();

  /// Completed-chapter occurrences for tracker sync engines. Broadcast:
  /// zero listeners (tests, tracker disabled) are fine.
  Stream<BookmarkProgressEvent> get progressEvents =>
      _progressEvents.stream;

  final StreamController<String> _savedEvents =
      StreamController<String>.broadcast();

  /// Keys of titles the reader just SAVED to the library. AniList tracking
  /// is library-gated, so this - not a chapter read - is the moment a title
  /// becomes eligible for a tracker mapping. Broadcast: zero listeners is
  /// normal when the tracker is disconnected.
  Stream<String> get savedEvents => _savedEvents.stream;

  /// Device-local rows for unsaved titles. Kept outside [_items] because the
  /// bookmark stream rebuilds that map on every snapshot.
  final Map<String, Bookmark> _localItems = {};
  Future<void>? _localLoad;

  /// Progress snapshots of removed bookmarks so an unsave/re-save cycle
  /// never loses the reading position.
  final Map<String, Bookmark> _progressMemory = {};

  /// Optimistic writes still in flight, keyed by bookmark key. Merged over
  /// incoming snapshots until each write finishes.
  final Map<String, Bookmark> _pendingWrites = {};

  /// key -> bookmark
  Map<String, Bookmark> get items {
    if (_itemsCacheRevision != _revision) {
      _itemsCache = Map.unmodifiable(_items);
      _itemsCacheRevision = _revision;
    }
    return _itemsCache;
  }

  /// Keeps the PREVIOUS list when the new one holds the same elements.
  ///
  /// Widget selectors compare by identity, so a derived list that keeps its
  /// identity while its content is unchanged tells the UI "nothing to
  /// rebuild" - a status edit on one title must not repaint the whole
  /// library.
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

  bool get isListening => _sub != null;

  List<Bookmark> get all {
    if (_allCacheRevision != _revision) {
      final sorted = _items.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      _allCache = _stableList(_allCache, List.unmodifiable(sorted));
      _allCacheRevision = _revision;
    }
    return _allCache;
  }

  /// Number of saved titles - a count, so callers do not have to sort the
  /// whole library just to render "N saved".
  int get bookmarkCount => _items.length;

  static const String _categoriesPrefKey = 'koma_ordered_categories_v1';

  /// Persisted user-ordered category names (including empty categories).
  final List<String> _customCategories = [];

  /// Every known category name in user-defined order: persisted custom
  /// categories first, followed by any bookmark-assigned categories not yet
  /// listed (sorted case-insensitively).
  List<String> get categoryNames {
    if (_categoryNamesCacheRevision != _revision) {
      final result = <String>[];
      final seenLower = <String>{};
      for (final name in _customCategories) {
        final trimmed = name.trim();
        if (trimmed.isEmpty) continue;
        if (seenLower.add(trimmed.toLowerCase())) {
          result.add(trimmed);
        }
      }
      final extra = <String>[];
      for (final b in _items.values) {
        for (final name in b.categories) {
          final trimmed = name.trim();
          if (trimmed.isEmpty) continue;
          if (seenLower.add(trimmed.toLowerCase())) {
            extra.add(trimmed);
          }
        }
      }
      extra.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      result.addAll(extra);
      _categoryNamesCache =
          _stableList(_categoryNamesCache, List.unmodifiable(result));
      _categoryNamesCacheRevision = _revision;
    }
    return _categoryNamesCache;
  }

  Future<void> _persistCategories() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_categoriesPrefKey, _customCategories);
    } catch (e, st) {
      CrashLogService.instance.recordSoftError(
        e,
        stack: st,
        context: 'BookmarkProvider._persistCategories',
      );
    }
  }

  /// Bookmarks with real reading progress, newest first (Continue Reading).
  List<Bookmark> get inProgress {
    if (_inProgressCacheRevision != _revision) {
      _inProgressCache = _stableList(
        _inProgressCache,
        List.unmodifiable(all.where((b) => b.hasProgress).toList()),
      );
      _inProgressCacheRevision = _revision;
    }
    return _inProgressCache;
  }

  Bookmark? forKey(String key) => _items[key];

  /// Reading position for [key]: the saved bookmark wins, else the
  /// device-local row for a never-saved title.
  Bookmark? progressFor(String key) => _items[key] ?? _localItems[key];

  /// Whether [key] has an explicitly saved bookmark (local rows do not count).
  bool isBookmarkedKey(String key) => _items.containsKey(key);

  bool isBookmarked({required int malId, String? mdMangaId}) =>
      _items.containsKey(Bookmark.keyFor(malId: malId, mdMangaId: mdMangaId));

  /// Every locally-tracked title, unordered. Stats reads this so
  /// device-local reading counts toward totals and top titles.
  List<Bookmark> get localEntriesForStats {
    if (_localEntriesCacheRevision != _revision) {
      _localEntriesCache = _stableList(
        _localEntriesCache,
        List.unmodifiable(_localItems.values),
      );
      _localEntriesCacheRevision = _revision;
    }
    return _localEntriesCache;
  }

  /// Continue-reading rail: saved in-progress bookmarks plus device-local
  /// in-progress rows whose keys no bookmark shadows. Newest first.
  List<Bookmark> get continueEntries {
    if (_continueEntriesCacheRevision != _revision) {
      final entries = [...inProgress];
      final savedKeys = entries.map((b) => b.key).toSet();
      entries.addAll(_localItems.values
          .where((b) => b.hasProgress && !savedKeys.contains(b.key)));
      entries.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      _continueEntriesCache = _stableList(
        _continueEntriesCache,
        List.unmodifiable(entries),
      );
      _continueEntriesCacheRevision = _revision;
    }
    return _continueEntriesCache;
  }

  /// Loads the local progress tier exactly once; safe to await anywhere.
  /// UI surfaces that show [continueEntries] should await this first so
  /// device-local rows are visible without waiting for a reader session.
  Future<void> ensureLocalProgressLoaded() =>
      _localLoad ??= _loadLocalTier();

  Future<void> _loadLocalTier() async {
    try {
      await _localProgress.load();
    } catch (_) {
      // Storage unavailable: the in-memory tier keeps working this session.
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getStringList(_categoriesPrefKey);
      if (stored != null) {
        _customCategories
          ..clear()
          ..addAll(stored.map((s) => s.trim()).where((s) => s.isNotEmpty));
      }
    } catch (_) {
      // Storage unavailable: keep in-memory categories.
    }
    _localItems
      ..clear()
      ..addAll({for (final b in _localProgress.entries()) b.key: b});
    notifyListeners();
  }

  void startListening() {
    if (_sub != null) return;
    // Surface device-local progress as soon as the session starts so
    // progressFor/continueEntries cover unsaved titles without waiting for
    // a reader session to trigger the load.
    unawaited(ensureLocalProgressLoaded());
    _sub = _store.streamBookmarks().listen(
      (bookmarks) {
        // Skip self-originated echoes (e.g. from _writeProgress with notify:
        // false or optimistic updates already notified synchronously) when the
        // incoming snapshot holds the exact same Bookmark instances and keys.
        if (_sameBookmarkSnapshot(_items, bookmarks)) return;
        _items = {for (final b in bookmarks) b.key: b};
        _reapplyPendingWrites();
        notifyListeners();
      },
      onError: (Object e) {
        debugPrint('Bookmark stream error: $e');
      },
    );
  }

  static bool _sameBookmarkSnapshot(
    Map<String, Bookmark> current,
    List<Bookmark> incoming,
  ) {
    if (current.length != incoming.length) return false;
    for (final b in incoming) {
      if (!identical(current[b.key], b)) return false;
    }
    return true;
  }

  void stopListening() {
    // stopListening stays subscribed-safe: do NOT close here because the
    // provider object survives uid swaps in main.dart. Closing happens nowhere
    // in production; tests cancel their subscriptions via tearDown.
    _sub?.cancel();
    _sub = null;
  }

  void reset() {
    stopListening();
    // stopListening stays subscribed-safe: do NOT close here because the
    // provider object survives uid swaps in main.dart. Closing happens nowhere
    // in production; tests cancel their subscriptions via tearDown.
    _items = {};
    _pendingWrites.clear();
    notifyListeners();
  }

  /// Merge still-in-flight optimistic writes over a fresh snapshot so a
  /// snapshot captured before those writes landed cannot erase them.
  void _reapplyPendingWrites() {
    _pendingWrites.forEach((key, pending) {
      final incoming = _items[key];
      _items[key] =
          incoming == null ? pending : _mergePendingOver(pending, incoming);
    });
  }

  /// Field-level merge where non-default [pending] values win over
  /// [incoming].
  static Bookmark _mergePendingOver(Bookmark pending, Bookmark incoming) {
    String pickText(String pendingValue, String incomingValue) =>
        pendingValue.isNotEmpty ? pendingValue : incomingValue;
    int pickNumber(int pendingValue, int incomingValue) =>
        pendingValue != 0 ? pendingValue : incomingValue;
    return incoming.copyWith(
      title: pickText(pending.title, incoming.title),
      coverUrl: pickText(pending.coverUrl, incoming.coverUrl),
      malId: pending.malId != 0 ? pending.malId : null,
      mdMangaId: pickText(pending.mdMangaId, incoming.mdMangaId),
      sourceId: pickText(pending.sourceId, incoming.sourceId),
      sourceKey: pickText(pending.sourceKey, incoming.sourceKey),
      lastChapterId: pickText(pending.lastChapterId, incoming.lastChapterId),
      lastChapterLabel:
          pickText(pending.lastChapterLabel, incoming.lastChapterLabel),
      lastChapterIndex:
          pickNumber(pending.lastChapterIndex, incoming.lastChapterIndex),
      page: pickNumber(pending.page, incoming.page),
      totalPages: pickNumber(pending.totalPages, incoming.totalPages),
      completedChapterIds: pending.completedChapterIds.isNotEmpty
          ? pending.completedChapterIds
          : null,
      pinnedChapterId:
          pickText(pending.pinnedChapterId, incoming.pinnedChapterId),
      pinnedChapterIndex: pickNumber(
          pending.pinnedChapterIndex, incoming.pinnedChapterIndex),
      status: pickText(pending.status, incoming.status),
      categories: pending.categories.isNotEmpty ? pending.categories : null,
      updatedAt: pending.updatedAt.isAfter(incoming.updatedAt)
          ? pending.updatedAt
          : incoming.updatedAt,
    );
  }

  /// Test seam over [_mergePendingOver]; production callers use it through
  /// [_reapplyPendingWrites].
  @visibleForTesting
  static Bookmark mergePendingOverForTest(Bookmark pending, Bookmark incoming) =>
      _mergePendingOver(pending, incoming);

  Future<void> toggle(Manga manga, {String? mdMangaId}) async {
    final key = Bookmark.keyFor(malId: manga.id, mdMangaId: mdMangaId);
    if (_items.containsKey(key)) {
      // Demote progress before removing so re-saving restores it and the
      // title keeps its read-state while unsaved.
      final existing = _items[key];
      if (existing != null && _hasRestorableState(existing)) {
        _progressMemory[key] = existing;
        await _demoteToLocal(existing);
      }
      _items.remove(key);
      notifyListeners();
      try {
        await _store.deleteBookmark(key);
      } catch (_) {}
    } else {
      final restored = _progressMemory.remove(key);
      final next = restored ??
          Bookmark(
            key: key,
            title: manga.displayTitle,
            coverUrl: manga.coverUrl,
            malId: manga.id,
            mdMangaId: mdMangaId ?? '',
          );
      _items[key] = next;
      _pendingWrites[key] = next;
      notifyListeners();
      if (!_savedEvents.isClosed) _savedEvents.add(key);
      try {
        await _store.upsertBookmark(next);
      } catch (_) {
      } finally {
        // Clear the guard only while it is still our write's entry; a newer
        // overlapping write may have replaced it and must keep its guard.
        if (identical(_pendingWrites[key], next)) {
          _pendingWrites.remove(key);
        }
      }
    }
  }

  /// Remove a saved title by key. Removal is optimistic - the title leaves
  /// [all] immediately so a dismissed Library card is never still in the
  /// tree - and its progress is demoted into the device-local tier first,
  /// so read-state survives the removal.
  Future<void> remove(String key) async {
    final existing = _items[key];
    final preservedProgress =
        existing != null && _hasRestorableState(existing);
    if (existing != null) {
      _items.remove(key);
      notifyListeners();
      if (preservedProgress) {
        _progressMemory[key] = existing;
        await _demoteToLocal(existing);
      }
    }
    try {
      await _store.deleteBookmark(key);
    } catch (_) {}
    // Drop orphaned chapter cache rows when no reading progress was preserved,
    // and always drop stale library-update notification rows for unsaved titles.
    if (!preservedProgress) {
      try {
        await _chapters.clearFor(key);
      } catch (_) {}
    }
    unawaited(UpdatesStore.deleteRowByKey(key));
    unawaited(UpdateSettingsStore.instance.clearNextDueFor(key));
    // Device-local side data (downloaded chapters, update badges) follows the title out.
    onBookmarkRemoved?.call(key);
  }

  /// Drops [key] out of Continue Reading without destroying anything:
  /// clears the reading position on the saved bookmark (or the device-local
  /// row) while keeping the save itself, completed chapters, and any pin.
  /// Optimistic, so a dismissed Continue card leaves the tree at once.
  Future<void> clearContinuePosition(String key) async {
    Bookmark clear(Bookmark row) {
      if (!row.hasProgress) return row;
      return row.copyWith(
        lastChapterId: '',
        lastChapterLabel: '',
        lastChapterIndex: 0,
        page: 0,
        totalPages: 0,
      );
    }

    final existing = _items[key];
    if (existing != null) {
      await _writeProgress(clear(existing));
      return;
    }
    await _mutateProgress(key, clear);
  }

  /// External (tracker-driven) reading-position update. Never creates rows -
  /// it only retargets titles that already exist in either tier, so tracker
  /// pulls can never materialize phantom library entries.
  ///
  /// When [markCompletedChapterIds] is non-empty, those chapter IDs are
  /// unioned into [Bookmark.completedChapterIds] without firing synthetic
  /// reading-history events (so imported historical progress does not skew
  /// daily stats or Unfold recaps).
  Future<void> applyTrackerPosition({
    required String key,
    required String chapterId,
    required String chapterLabel,
    required int chapterIndex,
    Iterable<String> markCompletedChapterIds = const [],
  }) {
    return _mutateProgress(
      key,
      (existing) {
        final mergedCompleted = markCompletedChapterIds.isEmpty
            ? existing.completedChapterIds
            : <String>{
                ...existing.completedChapterIds,
                ...markCompletedChapterIds,
              }.toList(growable: false);
        return existing.copyWith(
          lastChapterId: chapterId,
          lastChapterLabel: chapterLabel,
          lastChapterIndex: chapterIndex,
          completedChapterIds: mergedCompleted,
          page: 0,
          totalPages: 0,
        );
      },
    );
  }

  /// Whether [bookmark] carries anything worth keeping after a removal.
  static bool _hasRestorableState(Bookmark bookmark) =>
      bookmark.hasProgress ||
      bookmark.completedChapterIds.isNotEmpty ||
      bookmark.pinnedChapterId.isNotEmpty ||
      bookmark.status.isNotEmpty ||
      bookmark.score100 > 0;

  /// Demotes a removed bookmark into the device-local tier: read-state,
  /// position, pins, and status stay visible through [progressFor] while the
  /// title is unsaved, and survive app restarts (unlike [_progressMemory]).
  Future<void> _demoteToLocal(Bookmark bookmark) async {
    await ensureLocalProgressLoaded();
    _localItems[bookmark.key] = bookmark;
    notifyListeners();
    try {
      await _localProgress.upsert(bookmark);
    } catch (_) {
      // Local progress is best-effort; memory keeps this session covered.
    }
  }

  /// Publishes one completed-chapter occurrence for tracker sync engines.
  ///
  /// [row] supplies identity only (key/sourceId/sourceKey and a label
  /// fallback); chapter specifics come from the arguments. Broadcast and
  /// purely additive - never touches progress state.
  void _emitChapterCompleted(
    Bookmark row, {
    required String chapterId,
    required int chapterIndex,
    String? chapterLabel,
    double? chapterNumber,
    bool wasPinned = false,
    bool recordEvent = true,
  }) {
    if (_progressEvents.isClosed) return;
    // Stats logging rides the same broadcast, best-effort: a chapter
    // counts once (the store dedupes by key+chapterId) and never blocks
    // the reader's own write path.
    if (recordEvent) {
      final events = readEvents;
      if (events != null) {
        unawaited(events.record(
          DateTime.now(),
          row.key,
          chapterId,
        ).catchError((Object _) {}));
      }
    }
    onChapterCompleted?.call(row.key, chapterId, isPinned: wasPinned);
    _progressEvents.add(BookmarkProgressEvent(
      key: row.key,
      sourceId: row.sourceId,
      sourceKey: row.sourceKey,
      chapterId: chapterId,
      chapterLabel: chapterLabel ?? row.lastChapterLabel,
      chapterIndex: chapterIndex,
      chapterNumber:
          chapterNumber ?? parseChapterNumber(row.lastChapterLabel),
      at: DateTime.now(),
    ));
  }

  /// Shared optimistic write for every progress-mutating action on a saved
  /// bookmark: swap the in-memory row, guard it in [_pendingWrites], notify,
  /// then persist to local SQLite best-effort.
  Future<void> _writeProgress(Bookmark next, {bool notify = true}) async {
    final key = next.key;
    _items[key] = next;
    _pendingWrites[key] = next;
    if (notify) notifyListeners();
    try {
      await _store.upsertBookmark(next);
    } catch (_) {
      // Progress persistence is best-effort; memory keeps serving this session.
    } finally {
      // Clear the guard only while it is still our write's entry; a newer
      // overlapping write may have replaced it and must keep its guard.
      if (identical(_pendingWrites[key], next)) {
        _pendingWrites.remove(key);
      }
    }
  }

  /// Applies [mutate] to the row stored for [key] - the Firestore bookmark
  /// when present, otherwise the device-local row - and persists through
  /// that tier's own write path so optimistic/pending semantics match
  /// [saveProgress].
  ///
  /// When [createIfMissing] is set and both tiers are empty, a minimal
  /// device-local row is created for the action. This never auto-saves:
  /// the row stays off Firestore and out of the Saved library, it only
  /// gives manual pin/mark-read actions a place to live.
  Future<void> _mutateProgress(
    String key,
    Bookmark Function(Bookmark existing) mutate, {
    bool createIfMissing = false,
  }) async {
    final existing = _items[key];
    if (existing != null) {
      await _writeProgress(mutate(existing));
      return;
    }
    await ensureLocalProgressLoaded();
    final base = _localItems[key];
    if (base == null && !createIfMissing) return;
    final next = mutate(base ?? Bookmark(key: key, title: ''));
    // Never persist a freshly created row that carries no state at all
    // (e.g. un-marking read on a title unknown to both tiers).
    if (base == null && !_hasRestorableState(next)) return;
    _localItems[key] = next;
    notifyListeners();
    try {
      await _localProgress.upsert(next);
    } catch (_) {
      // Local progress is best-effort; memory keeps this session covered.
    }
  }

  /// Pins [chapterId] as the resume anchor for [key].
  ///
  /// Saved titles go through the Firestore optimistic path; unsaved or
  /// never-opened titles get a device-local row.
  Future<void> setPinnedChapter({
    required String key,
    required String chapterId,
    required int chapterIndex,
  }) {
    return _mutateProgress(
      key,
      (existing) => existing.copyWith(
        pinnedChapterId: chapterId,
        pinnedChapterIndex: chapterIndex,
      ),
      createIfMissing: true,
    );
  }

  /// Drops any resume anchor on [key].
  Future<void> clearPin({required String key}) {
    return _mutateProgress(
      key,
      (existing) => existing.copyWith(
        pinnedChapterId: '',
        pinnedChapterIndex: 0,
      ),
    );
  }

  /// Sets the reading status on either tier. Creates a device-local row
  /// for titles unknown to both tiers (never auto-saves).
  Future<void> setStatus({required String key, required String status}) {
    return _mutateProgress(
      key,
      (existing) => existing.copyWith(status: status),
      createIfMissing: true,
    );
  }

  /// Sets the personal rating (`0..100`, where `0` = unrated) on either tier.
  /// Creates a device-local row for titles unknown to both tiers (never
  /// auto-saves).
  Future<void> setRating({required String key, required int score100}) {
    final clamped = score100.clamp(0, 100);
    return _mutateProgress(
      key,
      (existing) => existing.copyWith(score100: clamped),
      createIfMissing: true,
    );
  }

  /// Replaces [key]'s category membership. Saved titles only - categories
  /// are library organization and travel on the synced bookmark document;
  /// unsaved titles are a silent no-op (they never appear on the Saved
  /// tab). An empty list clears the membership.
  Future<void> setCategories({
    required String key,
    required List<String> categories,
  }) {
    final existing = _items[key];
    if (existing == null) return Future.value();
    final cleaned = [
      for (final name in categories)
        if (name.trim().isNotEmpty) name.trim(),
    ];
    return _writeProgress(existing.copyWith(categories: cleaned));
  }

  /// Adds a new category (even before any title is assigned to it) and persists
  /// the ordered category list. Returns `false` if [name] is empty or already
  /// exists (case-insensitively).
  Future<bool> addCategory(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return false;
    final current = categoryNames;
    if (current.any((c) => c.toLowerCase() == trimmed.toLowerCase())) {
      return false;
    }
    _customCategories
      ..clear()
      ..addAll(current)
      ..add(trimmed);
    notifyListeners();
    await _persistCategories();
    return true;
  }

  /// Moves the category at [oldIndex] to [newIndex] (using already-adjusted
  /// destination indices, matching `ReorderableListView.onReorderItem`) and
  /// persists the new order.
  Future<void> reorderCategories(int oldIndex, int newIndex) async {
    final ordered = List<String>.from(categoryNames);
    if (oldIndex < 0 ||
        oldIndex >= ordered.length ||
        newIndex < 0 ||
        newIndex >= ordered.length ||
        oldIndex == newIndex) {
      return;
    }
    final moved = ordered.removeAt(oldIndex);
    ordered.insert(newIndex, moved);
    _customCategories
      ..clear()
      ..addAll(ordered);
    notifyListeners();
    await _persistCategories();
  }

  /// Replaces category membership across multiple saved [keys] in one
  /// batched in-memory update, one [notifyListeners], and one Firestore batch.
  Future<void> setCategoriesForKeys({
    required Iterable<String> keys,
    required List<String> categories,
  }) async {
    final cleaned = [
      for (final name in categories)
        if (name.trim().isNotEmpty) name.trim(),
    ];
    // Ensure any newly created category names join the persisted order.
    var orderChanged = false;
    if (_customCategories.isNotEmpty) {
      final existingLower =
          _customCategories.map((c) => c.toLowerCase()).toSet();
      for (final name in cleaned) {
        if (existingLower.add(name.toLowerCase())) {
          _customCategories.add(name);
          orderChanged = true;
        }
      }
    }
    final updated = <Bookmark>[
      for (final key in keys)
        if (_items[key] case final existing?)
          existing.copyWith(categories: cleaned),
    ];
    if (orderChanged) {
      await _persistCategories();
    }
    if (updated.isEmpty) return;
    await restoreBookmarks(updated);
  }

  /// Applies a 3-state bulk category update across [keys]: adds [toAdd] and
  /// removes [toRemove] (case-insensitively) while preserving any untouched
  /// categories already on each title.
  Future<void> applyBulkCategoryDelta({
    required Iterable<String> keys,
    required Set<String> toAdd,
    required Set<String> toRemove,
  }) async {
    final cleanedAdd = <String>[];
    final addLower = <String>{};
    for (final raw in toAdd) {
      final name = raw.trim();
      if (name.isEmpty) continue;
      if (addLower.add(name.toLowerCase())) {
        cleanedAdd.add(name);
      }
    }
    final removeLower = {
      for (final raw in toRemove)
        if (raw.trim().isNotEmpty) raw.trim().toLowerCase(),
    };

    if (cleanedAdd.isEmpty && removeLower.isEmpty) return;

    var orderChanged = false;
    if (_customCategories.isNotEmpty && cleanedAdd.isNotEmpty) {
      final existingLower =
          _customCategories.map((c) => c.toLowerCase()).toSet();
      for (final name in cleanedAdd) {
        if (existingLower.add(name.toLowerCase())) {
          _customCategories.add(name);
          orderChanged = true;
        }
      }
    }

    final updated = <Bookmark>[];
    for (final key in keys) {
      final existing = _items[key];
      if (existing == null) continue;
      final next = <String>[];
      final seenLower = <String>{};
      for (final cat in existing.categories) {
        final lower = cat.toLowerCase();
        if (removeLower.contains(lower)) continue;
        if (seenLower.add(lower)) {
          next.add(cat);
        }
      }
      for (final cat in cleanedAdd) {
        if (seenLower.add(cat.toLowerCase())) {
          next.add(cat);
        }
      }
      next.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      final changed = next.length != existing.categories.length ||
          !List.generate(
            next.length,
            (i) => next[i] == existing.categories[i],
          ).every((eq) => eq);
      if (changed) {
        updated.add(existing.copyWith(categories: next));
      }
    }

    if (orderChanged) {
      await _persistCategories();
    }
    if (updated.isEmpty) return;
    await restoreBookmarks(updated);
  }

  /// Renames [oldName] to [newName] in the ordered category list and across
  /// every saved bookmark in one batch.
  Future<void> renameCategory(String oldName, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty || oldName == trimmed) return;
    final oldLower = oldName.toLowerCase();
    final current = List<String>.from(categoryNames);
    final idx = current.indexWhere((c) => c.toLowerCase() == oldLower);
    if (idx != -1) {
      final dupIdx = current.indexWhere(
        (c) => c.toLowerCase() == trimmed.toLowerCase(),
      );
      if (dupIdx != -1 && dupIdx != idx) {
        current.removeAt(idx);
      } else {
        current[idx] = trimmed;
      }
      _customCategories
        ..clear()
        ..addAll(current);
      await _persistCategories();
    }
    final updated = <Bookmark>[];
    for (final b in _items.values) {
      if (!b.categories.any((c) => c.toLowerCase() == oldLower)) continue;
      final next = <String>[];
      final seenLower = <String>{};
      for (final c in b.categories) {
        final mapped = c.toLowerCase() == oldLower ? trimmed : c;
        if (seenLower.add(mapped.toLowerCase())) {
          next.add(mapped);
        }
      }
      updated.add(b.copyWith(categories: next));
    }
    if (updated.isEmpty) {
      notifyListeners();
      return;
    }
    await restoreBookmarks(updated);
  }

  /// Removes [name] from the ordered category list and from every saved
  /// bookmark's categories list in one batch.
  Future<void> deleteCategory(String name) async {
    final targetLower = name.toLowerCase();
    final removedFromCustom = _customCategories.any(
      (c) => c.toLowerCase() == targetLower,
    );
    if (removedFromCustom) {
      _customCategories.removeWhere(
        (c) => c.toLowerCase() == targetLower,
      );
      await _persistCategories();
    }
    final updated = <Bookmark>[
      for (final b in _items.values)
        if (b.categories.any((c) => c.toLowerCase() == targetLower))
          b.copyWith(
            categories: b.categories
                .where((c) => c.toLowerCase() != targetLower)
                .toList(),
          ),
    ];
    if (updated.isEmpty) {
      if (removedFromCustom) notifyListeners();
      return;
    }
    await restoreBookmarks(updated);
  }

  /// Adds or removes [chapterIds] from the finished set of [key], deduped.
  /// Marking read creates a device-local row for titles unknown to both
  /// tiers; un-marking never creates one.
  ///
  /// [chapterNumbersById] optionally supplies parsed chapter numbers so
  /// completed events carry exact values; ids without an entry fall back to
  /// parsing the row's last label.
  Future<void> setChaptersRead({
    required String key,
    required List<String> chapterIds,
    required bool read,
    Map<String, double> chapterNumbersById = const {},
  }) {
    if (chapterIds.isEmpty) return Future.value();
    return _mutateProgress(key, (existing) {
      final ids = {...existing.completedChapterIds};
      // Echo protection: only NEWLY added ids become completed now, so only
      // they emit - re-marking an already-read chapter stays silent.
      final freshlyAdded =
          read ? chapterIds.where((id) => !ids.contains(id)).toList() : <String>[];
      if (read) {
        ids.addAll(chapterIds);
      } else {
        ids.removeAll(chapterIds);
      }
      if (read && freshlyAdded.isNotEmpty) {
        final events = readEvents;
        if (events != null) {
          final now = DateTime.now();
          unawaited(events.recordAll([
            for (final id in freshlyAdded)
              ReadEventEntry(
                timestamp: now,
                bookmarkKey: existing.key,
                chapterId: id,
              ),
          ]).catchError((Object _) {}));
        }
        // Identity comes from the row itself; mark-read events carry no real
        // list position (-1) because the source chapter list is not in hand.
        for (final id in freshlyAdded) {
          _emitChapterCompleted(
            existing,
            chapterId: id,
            chapterIndex: -1,
            chapterNumber: chapterNumbersById[id],
            wasPinned: existing.pinnedChapterId == id,
            recordEvent: false,
          );
        }
      }
      final resetLastPage =
          !read && chapterIds.contains(existing.lastChapterId);
      return existing.copyWith(
        completedChapterIds: ids.toList(),
        page: resetLastPage ? 0 : existing.page,
      );
    }, createIfMissing: read);
  }

  /// Persist the reader position for a title.
  ///
  /// Saved titles go through the Firestore optimistic path; titles without a
  /// bookmark stay device-local instead of being auto-saved - the reader
  /// decides what syncs by saving explicitly via [toggleEntry].
  ///
  /// [keyOverride] + [sourceId]/[sourceKey] let entry-mode readers (no
  /// Jikan record) persist under their stable source-scoped identity.
  ///
  /// [notify] exists for the reader's periodic page-turn flush. Progress is
  /// written to memory and SQLite either way, but notifying marks every
  /// mounted route that watches this provider - `LibraryScreen`,
  /// `DetailScreen`, `HomeShell` - dirty while they sit behind the reader,
  /// and Flutter then rebuilds those off-screen trees between page turns.
  /// The reader passes `false` while it is on screen and lets the final
  /// forced save on exit (and any chapter switch) notify normally.
  Future<void> saveProgress({
    required Manga manga,
    String? mdMangaId,
    required String chapterId,
    required String chapterLabel,
    required int chapterIndex,
    required int page,
    required int totalPages,
    int? totalChapters,
    String? keyOverride,
    String? sourceId,
    String? sourceKey,
    bool chapterCompleted = false,
    int addReadDurationMs = 0,
    bool notify = true,
  }) async {
    final key = keyOverride ??
        Bookmark.keyFor(malId: manga.id, mdMangaId: mdMangaId);
    if (!_items.containsKey(key)) {
      await _saveLocalProgress(
        key: key,
        manga: manga,
        mdMangaId: mdMangaId,
        chapterId: chapterId,
        chapterLabel: chapterLabel,
        chapterIndex: chapterIndex,
        page: page,
        totalPages: totalPages,
        totalChapters: totalChapters,
        sourceId: sourceId,
        sourceKey: sourceKey,
        chapterCompleted: chapterCompleted,
        addReadDurationMs: addReadDurationMs,
        notify: notify,
      );
      return;
    }
    final existingRow = _items[key]!;
    var next = existingRow.copyWith(
      sourceId: sourceId,
      sourceKey: sourceKey,
      // Identity backfill: a saved bookmark whose row carries no title or
      // cover (saved from an identity-less entry) gets healed by this
      // read; populated fields stay untouched.
      title: existingRow.title.isEmpty ? manga.displayTitle : existingRow.title,
      coverUrl:
          existingRow.coverUrl.isEmpty ? manga.coverUrl : existingRow.coverUrl,
      lastChapterId: chapterId,
      lastChapterLabel: chapterLabel,
      lastChapterIndex: chapterIndex,
      page: page,
      totalPages: totalPages,
      // The reader backfills the chapter total on every save; call sites
      // that do not know it leave the stored value untouched.
      chapterCount: totalChapters ?? existingRow.chapterCount,
    );
    // Echo protection: only a chapter that BECOMES completed now may emit;
    // re-flushing an already-completed chapter stays silent.
    final newlyCompleted =
        chapterCompleted && !next.isChapterCompleted(chapterId);
    if (newlyCompleted) {
      next = next.copyWith(
        completedChapterIds: [...next.completedChapterIds, chapterId],
      );
    }
    // Reaching the pinned chapter's end consumes the pin: it has served its
    // purpose as a resume anchor and must not pull the reader back.
    final wasPinned = next.pinnedChapterId == chapterId;
    if (chapterCompleted && wasPinned) {
      next = next.copyWith(pinnedChapterId: '', pinnedChapterIndex: 0);
    }
    if (newlyCompleted) {
      _emitChapterCompleted(
        next,
        chapterId: chapterId,
        chapterIndex: chapterIndex,
        chapterLabel: chapterLabel,
        wasPinned: wasPinned,
      );
    }
    await _writeProgress(next, notify: notify);
    await _recordChapterProgress(
      key: key,
      chapterId: chapterId,
      chapterLabel: chapterLabel,
      chapterIndex: chapterIndex,
      page: page,
      chapterCompleted: chapterCompleted,
      addReadDurationMs: addReadDurationMs,
    );
  }

  /// Returns stored per-chapter records for [key], keyed by `chapterId`.
  Future<Map<String, ChapterRecord>> chapterRecordsFor(String key) =>
      _chapters.byChapterId(key);

  /// Toggles the per-chapter bookmark marker for [chapterId] on [key] and
  /// returns the new bookmarked state.
  Future<bool> toggleChapterBookmark(String key, String chapterId) async {
    final existing = await _chapters.byChapterId(key);
    final next = !(existing[chapterId]?.bookmarked ?? false);
    await _chapters.setBookmarked(key, chapterId, bookmarked: next);
    return next;
  }

  /// Per-chapter tier write.
  ///
  /// Deliberately runs AFTER the in-memory bookmark has been updated and
  /// notified: [saveProgress] promises a synchronous optimistic update, and a
  /// SQLite round trip at the top would break that. Best-effort - the
  /// series-level `page` remains the fallback if this write is lost.
  Future<void> _recordChapterProgress({
    required String key,
    required String chapterId,
    required String chapterLabel,
    required int chapterIndex,
    required int page,
    required bool chapterCompleted,
    int addReadDurationMs = 0,
  }) async {
    try {
      await _chapters.recordReading(
        key,
        chapterId,
        page: page,
        name: chapterLabel,
        sourceOrder: chapterIndex,
        chapterCompleted: chapterCompleted,
        addReadDurationMs: addReadDurationMs,
      );
    } catch (e, st) {
      CrashLogService.instance.recordSoftError(
        e,
        stack: st,
        context: 'BookmarkProvider._recordChapterProgress',
      );
    }
  }

  /// Device-local tier of [saveProgress] for never-saved titles: upsert the
  /// row (merging onto any previous local position), notify, then persist.
  Future<void> _saveLocalProgress({
    required String key,
    required Manga manga,
    String? mdMangaId,
    required String chapterId,
    required String chapterLabel,
    required int chapterIndex,
    required int page,
    required int totalPages,
    int? totalChapters,
    String? sourceId,
    String? sourceKey,
    bool chapterCompleted = false,
    int addReadDurationMs = 0,
    bool notify = true,
  }) async {
    await ensureLocalProgressLoaded();
    final prior = _localItems[key];
    var next = (prior ??
            Bookmark(
              key: key,
              title: manga.displayTitle,
              coverUrl: manga.coverUrl,
              malId: manga.id,
              mdMangaId: mdMangaId ?? '',
            ))
        .copyWith(
      sourceId: sourceId,
      sourceKey: sourceKey,
      lastChapterId: chapterId,
      lastChapterLabel: chapterLabel,
      lastChapterIndex: chapterIndex,
      page: page,
      totalPages: totalPages,
      chapterCount: totalChapters ?? prior?.chapterCount ?? 0,
    );
    // Identity backfill: rows created before any data existed (e.g. a
    // createIfMissing status write) must not stay blank once a read
    // arrives - merge this read's identity over the empty fields.
    next = next.copyWith(
      title: next.title.isEmpty ? manga.displayTitle : next.title,
      coverUrl: next.coverUrl.isEmpty ? manga.coverUrl : next.coverUrl,
      malId: next.malId == 0 ? manga.id : next.malId,
    );
    // Echo protection mirrors the Firestore tier of [saveProgress]: only a
    // chapter that BECOMES completed now may emit.
    final newlyCompleted =
        chapterCompleted && !next.isChapterCompleted(chapterId);
    if (newlyCompleted) {
      next = next.copyWith(
        completedChapterIds: [...next.completedChapterIds, chapterId],
      );
    }
    // Same pin-consumption rule as the Firestore tier of [saveProgress].
    final wasPinned = next.pinnedChapterId == chapterId;
    if (chapterCompleted && wasPinned) {
      next = next.copyWith(pinnedChapterId: '', pinnedChapterIndex: 0);
    }
    if (newlyCompleted) {
      _emitChapterCompleted(
        next,
        chapterId: chapterId,
        chapterIndex: chapterIndex,
        chapterLabel: chapterLabel,
        wasPinned: wasPinned,
      );
    }
    _localItems[key] = next;
    if (notify) notifyListeners();
    try {
      await _localProgress.upsert(next);
    } catch (_) {
      // Local progress is best-effort; memory keeps this session covered.
    }
    await _recordChapterProgress(
      key: key,
      chapterId: chapterId,
      chapterLabel: chapterLabel,
      chapterIndex: chapterIndex,
      page: page,
      chapterCompleted: chapterCompleted,
      addReadDurationMs: addReadDurationMs,
    );
  }

  /// Explicitly saves or un-saves a source-scoped title.
  ///
  /// Creating absorbs any device-local progress for [key] (position,
  /// completed chapters, pin) into the new bookmark, retires the local row,
  /// and writes optimistically before Firestore answers. Un-saving stashes
  /// progress so a re-save restores it.
  Future<void> toggleEntry({
    required String key,
    required String sourceId,
    required String sourceKey,
    required String title,
    required String coverUrl,
    int? malId,
  }) async {
    if (_items.containsKey(key)) {
      // Demote progress before removing so re-saving restores it and the
      // title keeps its read-state while unsaved.
      final existing = _items[key];
      if (existing != null && _hasRestorableState(existing)) {
        _progressMemory[key] = existing;
        await _demoteToLocal(existing);
      }
      _items.remove(key);
      notifyListeners();
      unawaited(UpdatesStore.deleteRowByKey(key));
      try {
        await _store.deleteBookmark(key);
      } catch (_) {}
      return;
    }
    await ensureLocalProgressLoaded();
    final localRow = _localItems[key];
    final restored = _progressMemory.remove(key);
    var next = Bookmark(
      key: key,
      title: title,
      coverUrl: coverUrl,
      malId: malId ?? 0,
      sourceId: sourceId,
      sourceKey: sourceKey,
    );
    final absorbed = localRow ?? restored;
    if (absorbed != null) {
      next = next.copyWith(
        lastChapterId: absorbed.lastChapterId,
        lastChapterLabel: absorbed.lastChapterLabel,
        lastChapterIndex: absorbed.lastChapterIndex,
        page: absorbed.page,
        totalPages: absorbed.totalPages,
        chapterCount: absorbed.chapterCount,
        completedChapterIds: absorbed.completedChapterIds,
        pinnedChapterId: absorbed.pinnedChapterId,
        pinnedChapterIndex: absorbed.pinnedChapterIndex,
        status: absorbed.status,
        score100: absorbed.score100,
        categories: absorbed.categories,
      );
    }
    // Optimistic visibility first (single synchronous notify): publish the
    // absorbed bookmark and retire the local row before any await.
    _items[key] = next;
    _pendingWrites[key] = next;
    _localItems.remove(key);
    notifyListeners();
    // Saving - not reading - is what makes a title trackable on AniList.
    if (!_savedEvents.isClosed) _savedEvents.add(key);
    try {
      await _localProgress.remove(key);
    } catch (_) {}
    // Already updated in-memory and notified above; persist without a
    // redundant second notifyListeners() call.
    await _writeProgress(next, notify: false);
  }

  /// Migrates [oldBookmark] to [newBookmark].
  ///
  /// Optimistically commits [newBookmark] through [_writeProgress]. If
  /// [removeOriginal] is true, [oldBookmark] is removed from saved titles.
  Future<void> migrateBookmark({
    required Bookmark oldBookmark,
    required Bookmark newBookmark,
    required bool removeOriginal,
  }) async {
    await _writeProgress(newBookmark);
    if (removeOriginal && oldBookmark.key != newBookmark.key) {
      // Delete the old row outright instead of demoting its progress into
      // LocalProgressStore, which would double-count completed chapters in
      // Overall stats now that progress lives on [newBookmark].
      _items.remove(oldBookmark.key);
      _progressMemory.remove(oldBookmark.key);
      notifyListeners();
      try {
        await _store.deleteBookmark(oldBookmark.key);
      } catch (_) {}
      try {
        await _chapters.clearFor(oldBookmark.key);
      } catch (_) {}
      unawaited(UpdatesStore.deleteRowByKey(oldBookmark.key));
      unawaited(UpdateSettingsStore.instance.clearNextDueFor(oldBookmark.key));
      onBookmarkRemoved?.call(oldBookmark.key);
    }
  }

  /// Removes pre-canonical duplicate keys folded during a Merge restore.
  Future<void> deleteKeysForRestore(List<String> keys) async {
    if (keys.isEmpty) return;
    for (final key in keys) {
      _items.remove(key);
      _progressMemory.remove(key);
    }
    notifyListeners();
    try {
      await _store.deleteAllBookmarks(keys);
    } catch (e, st) {
      CrashLogService.instance.recordSoftError(
        e,
        stack: st,
        context: 'BookmarkProvider.deleteKeysForRestore',
      );
      rethrow;
    }
  }

  /// Bulk restore write: optimistic in-memory + notify, then one batched
  /// SQLite upsert. Rethrows persistence failures so Restore never reports
  /// success after a failed write.
  Future<void> restoreBookmarks(List<Bookmark> bookmarks) async {
    if (bookmarks.isEmpty) return;
    for (final b in bookmarks) {
      _items[b.key] = b;
      _pendingWrites[b.key] = b;
    }
    notifyListeners();
    try {
      await _store.upsertBookmarks(bookmarks);
    } catch (e, st) {
      CrashLogService.instance.recordSoftError(
        e,
        stack: st,
        context: 'BookmarkProvider.restoreBookmarks',
      );
      rethrow;
    } finally {
      for (final b in bookmarks) {
        if (identical(_pendingWrites[b.key], b)) _pendingWrites.remove(b.key);
      }
    }
  }

  /// Restore path for the unsaved device-local tier: every row is mirrored
  /// into the in-memory local tier (so progressFor/continueEntries see it
  /// immediately) and persisted in a single batched write through
  /// [LocalProgressStore].
  Future<void> restoreLocalRows(List<Bookmark> rows) async {
    if (rows.isEmpty) return;
    await ensureLocalProgressLoaded();
    for (final b in rows) {
      _localItems[b.key] = b;
    }
    try {
      await _localProgress.upsertAll(rows);
    } catch (_) {
      // Local progress is best-effort; memory keeps this session covered.
    }
    notifyListeners();
  }

  /// Persists category names restored from a backup (preserving order and
  /// empty categories). In replace mode, replaces [_customCategories]; in
  /// merge mode, appends any category not already present.
  Future<void> restoreCategories(
    List<String> categories, {
    bool replace = false,
  }) async {
    await ensureLocalProgressLoaded();
    final cleaned = <String>[];
    final seen = <String>{};
    for (final raw in categories) {
      final name = raw.trim();
      if (name.isEmpty) continue;
      if (seen.add(name.toLowerCase())) cleaned.add(name);
    }
    if (replace) {
      _customCategories
        ..clear()
        ..addAll(cleaned);
    } else {
      final existing = _customCategories.map((c) => c.toLowerCase()).toSet();
      for (final name in cleaned) {
        if (existing.add(name.toLowerCase())) {
          _customCategories.add(name);
        }
      }
    }
    await _persistCategories();
    notifyListeners();
  }

  /// Replace-mode wipe. Deliberately does NOT fire [onBookmarkRemoved]:
  /// a replace-restore re-adds the same keys, and deleting their chapter
  /// downloads would destroy the user's offline library.
  Future<void> wipeLibraryForRestore() async {
    final keys = _items.keys.toList(growable: false);
    _items.clear();
    _pendingWrites.clear();
    // Replace also wipes the device-local tier - both the in-memory mirror
    // and the store - so unsaved rows from before the restore cannot
    // linger underneath the freshly restored library.
    _localItems.clear();
    notifyListeners();
    try {
      await _localProgress.clear();
    } catch (_) {
      // Best-effort: memory no longer serves those rows either way.
    }
    if (keys.isEmpty) return;
    try {
      await _store.deleteAllBookmarks(keys);
    } catch (_) {
      // Best-effort local wipe.
    }
  }
}

/// Where reading should start in a chapter list: a pinned chapter beats the
/// last-read position when both are set.
///
/// Each id resolves by list membership first, then falls back to its
/// remembered index hint; anything unresolvable lands on [fallback] (the
/// newest chapter). Pure so reader and detail entry points share one rule
/// and tests can pin it down directly.
int resolveResumeIndex({
  required List<String> chapterIds,
  required String pinnedChapterId,
  int pinnedChapterIndex = 0,
  required String lastChapterId,
  int lastChapterIndex = 0,
  int fallback = 0,
}) {
  final byPin =
      _resumeIndexFor(chapterIds, pinnedChapterId, pinnedChapterIndex);
  if (byPin != null) return byPin;
  return _resumeIndexFor(chapterIds, lastChapterId, lastChapterIndex) ??
      fallback;
}

int? _resumeIndexFor(List<String> chapterIds, String chapterId, int hint) {
  if (chapterId.isEmpty) return null;
  final byId = chapterIds.indexOf(chapterId);
  if (byId >= 0) return byId;
  if (hint >= 0 && hint < chapterIds.length) return hint;
  return null;
}
