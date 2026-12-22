import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef ChapterDeleteCallback = void Function(String key, String chapterId);

/// Persisted download auto-cleanup preferences (auto-delete chapters once
/// marked read, optionally protecting a pinned chapter).
class DownloadCleanupPrefs extends ChangeNotifier {
  DownloadCleanupPrefs();

  static const String keyAutoDeleteAfterReading =
      'downloads_auto_delete_after_reading';
  static const String keyKeepPinnedChapter =
      'downloads_keep_pinned_chapter';
  static const String keyMaxConcurrentPagesPerHost =
      'downloads_max_concurrent_pages_per_host';
  static const String keyAutoDownloadAheadCount =
      'downloads_auto_download_ahead_count';
  static const String keyRemoveAfterReadSlots =
      'downloads_remove_after_read_slots';

  static const int minConcurrentPagesPerHost = 1;
  static const int maxConcurrentPagesPerHostLimit = 3;
  static const int defaultConcurrentPagesPerHost = 1;
  static const int minAutoDownloadAhead = 1;
  static const int maxAutoDownloadAhead = 10;
  static const int defaultAutoDownloadAhead = 1;
  static const int minRemoveAfterReadSlots = 0;
  static const int maxRemoveAfterReadSlots = 5;
  static const int defaultRemoveAfterReadSlots = 0;

  static DownloadCleanupPrefs instance = DownloadCleanupPrefs();

  bool _autoDeleteAfterReading = false;
  bool _keepPinnedChapter = true;
  int _maxConcurrentPagesPerHost = defaultConcurrentPagesPerHost;
  int _autoDownloadAheadCount = defaultAutoDownloadAhead;
  int _removeAfterReadSlots = defaultRemoveAfterReadSlots;
  bool _loaded = false;

  /// Invoked when a deferred chapter delete drains after the reader leaves
  /// that chapter. Wired by `KomaApp` to `DownloadService.deleteChapter`.
  ChapterDeleteCallback? onDeleteChapter;

  Object? _activeOwner;
  String? _activeKey;
  String? _activeChapterId;
  final Set<(String, String)> _deferredDeletes = <(String, String)>{};
  final Map<String, List<String>> _graceBuffers = <String, List<String>>{};

  bool get autoDeleteAfterReading => _autoDeleteAfterReading;
  bool get keepPinnedChapter => _keepPinnedChapter;
  int get maxConcurrentPagesPerHost => _maxConcurrentPagesPerHost;
  int get autoDownloadAheadCount => _autoDownloadAheadCount;
  int get removeAfterReadSlots => _removeAfterReadSlots;
  bool get isLoaded => _loaded;

  /// Whether a downloaded chapter that just finished reading should be removed.
  bool shouldDelete({required bool isPinned}) {
    if (!_autoDeleteAfterReading) return false;
    if (_keepPinnedChapter && isPinned) return false;
    return true;
  }

  /// Whether [chapterId] of [key] is currently open on screen in `ReaderScreen`.
  ///
  /// Deletions for the active chapter must be deferred via [deferDelete] so
  /// offline files are not unlinked underneath the reader while the user is
  /// still viewing or scrolling back through the chapter.
  bool isActiveChapter(String key, String chapterId) =>
      _activeKey == key && _activeChapterId == chapterId;

  /// Schedules [chapterId] of [key] to be deleted as soon as the reader moves
  /// to another chapter or closes. When [removeAfterReadSlots] > 0, keeps the
  /// most recent `N` finished chapters per series in a grace buffer and only
  /// deletes chapters pushed past the buffer.
  void deferDelete(String key, String chapterId) {
    if (!_autoDeleteAfterReading) return;
    if (_removeAfterReadSlots <= 0) {
      _deferredDeletes.add((key, chapterId));
      return;
    }
    recordReadForGraceCleanup(key: key, chapterId: chapterId);
  }

  /// Tracks [chapterId] inside [key]'s grace buffer and schedules deletion for
  /// any older chapters evicted past [removeAfterReadSlots].
  List<String> recordReadForGraceCleanup({
    required String key,
    required String chapterId,
  }) {
    if (!_autoDeleteAfterReading) return const [];
    final evicted = <String>[];
    if (_removeAfterReadSlots <= 0) {
      _deferredDeletes.add((key, chapterId));
      evicted.add(chapterId);
      _drainDeferredDeletes();
      return evicted;
    }
    final buffer = _graceBuffers.putIfAbsent(key, () => <String>[]);
    buffer.remove(chapterId);
    buffer.add(chapterId);
    while (buffer.length > _removeAfterReadSlots) {
      final oldest = buffer.removeAt(0);
      evicted.add(oldest);
      _deferredDeletes.add((key, oldest));
    }
    if (evicted.isNotEmpty) {
      _drainDeferredDeletes();
    }
    return evicted;
  }

  /// Marks [chapterId] of [key] as the chapter currently displayed by [owner],
  /// immediately draining any deferred deletes for other chapters.
  void setActiveChapter({
    required Object owner,
    required String key,
    required String chapterId,
  }) {
    _activeOwner = owner;
    _activeKey = key;
    _activeChapterId = chapterId;
    _drainDeferredDeletes();
  }

  /// Clears the active chapter owned by [owner] (e.g. when `ReaderScreen`
  /// disposes) and drains any deferred deletes.
  void clearActiveChapter({required Object owner}) {
    if (!identical(_activeOwner, owner)) return;
    _activeOwner = null;
    _activeKey = null;
    _activeChapterId = null;
    _drainDeferredDeletes();
  }

  void _drainDeferredDeletes() {
    if (_deferredDeletes.isEmpty) return;
    if (!_autoDeleteAfterReading) {
      _deferredDeletes.clear();
      return;
    }
    final ready = <(String, String)>[];
    for (final item in _deferredDeletes) {
      if (item.$1 != _activeKey || item.$2 != _activeChapterId) {
        ready.add(item);
      }
    }
    if (ready.isEmpty) return;
    for (final item in ready) {
      _deferredDeletes.remove(item);
    }
    final delete = onDeleteChapter;
    if (delete == null) return;
    for (final item in ready) {
      delete(item.$1, item.$2);
    }
  }

  @visibleForTesting
  void resetSessionForTesting() {
    _activeOwner = null;
    _activeKey = null;
    _activeChapterId = null;
    _deferredDeletes.clear();
    _graceBuffers.clear();
    onDeleteChapter = null;
  }

  Future<void> load() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      _autoDeleteAfterReading =
          prefs.getBool(keyAutoDeleteAfterReading) ?? false;
      _keepPinnedChapter = prefs.getBool(keyKeepPinnedChapter) ?? true;
      final savedConcurrency = prefs.getInt(keyMaxConcurrentPagesPerHost);
      if (savedConcurrency != null) {
        _maxConcurrentPagesPerHost = savedConcurrency.clamp(
          minConcurrentPagesPerHost,
          maxConcurrentPagesPerHostLimit,
        );
      }
      final savedAhead = prefs.getInt(keyAutoDownloadAheadCount);
      if (savedAhead != null) {
        _autoDownloadAheadCount = savedAhead.clamp(
          minAutoDownloadAhead,
          maxAutoDownloadAhead,
        );
      }
      final savedSlots = prefs.getInt(keyRemoveAfterReadSlots);
      if (savedSlots != null) {
        _removeAfterReadSlots = savedSlots.clamp(
          minRemoveAfterReadSlots,
          maxRemoveAfterReadSlots,
        );
      }
    } catch (_) {}
    _loaded = true;
    notifyListeners();
  }

  Future<void> setAutoDownloadAheadCount(int value) async {
    final clamped = value.clamp(minAutoDownloadAhead, maxAutoDownloadAhead);
    _autoDownloadAheadCount = clamped;
    _loaded = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(keyAutoDownloadAheadCount, clamped);
    } catch (_) {}
  }

  Future<void> setRemoveAfterReadSlots(int value) async {
    final clamped = value.clamp(
      minRemoveAfterReadSlots,
      maxRemoveAfterReadSlots,
    );
    _removeAfterReadSlots = clamped;
    _loaded = true;
    if (clamped == 0) {
      _graceBuffers.clear();
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(keyRemoveAfterReadSlots, clamped);
    } catch (_) {}
  }

  Future<void> setMaxConcurrentPagesPerHost(int value) async {
    final clamped = value.clamp(
      minConcurrentPagesPerHost,
      maxConcurrentPagesPerHostLimit,
    );
    _maxConcurrentPagesPerHost = clamped;
    _loaded = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(keyMaxConcurrentPagesPerHost, clamped);
    } catch (_) {}
  }

  Future<void> setAutoDeleteAfterReading(bool value) async {
    _autoDeleteAfterReading = value;
    _loaded = true;
    if (!value) {
      _deferredDeletes.clear();
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(keyAutoDeleteAfterReading, value);
    } catch (_) {}
  }

  Future<void> setKeepPinnedChapter(bool value) async {
    _keepPinnedChapter = value;
    _loaded = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(keyKeepPinnedChapter, value);
    } catch (_) {}
  }
}
