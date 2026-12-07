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

  static const int minConcurrentPagesPerHost = 1;
  static const int maxConcurrentPagesPerHostLimit = 3;
  static const int defaultConcurrentPagesPerHost = 1;

  static DownloadCleanupPrefs instance = DownloadCleanupPrefs();

  bool _autoDeleteAfterReading = false;
  bool _keepPinnedChapter = true;
  int _maxConcurrentPagesPerHost = defaultConcurrentPagesPerHost;
  bool _loaded = false;

  /// Invoked when a deferred chapter delete drains after the reader leaves
  /// that chapter. Wired by `KomaApp` to `DownloadService.deleteChapter`.
  ChapterDeleteCallback? onDeleteChapter;

  Object? _activeOwner;
  String? _activeKey;
  String? _activeChapterId;
  final Set<(String, String)> _deferredDeletes = <(String, String)>{};

  bool get autoDeleteAfterReading => _autoDeleteAfterReading;
  bool get keepPinnedChapter => _keepPinnedChapter;
  int get maxConcurrentPagesPerHost => _maxConcurrentPagesPerHost;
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
  /// to another chapter or closes.
  void deferDelete(String key, String chapterId) {
    if (!_autoDeleteAfterReading) return;
    _deferredDeletes.add((key, chapterId));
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
    } catch (_) {}
    _loaded = true;
    notifyListeners();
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
