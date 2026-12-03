import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/reader_mode.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/manga_preferences.dart';
import 'package:koma/services/reader_prefs_store.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';

class _RecordingFirestore extends BookmarkStore {
  final List<Bookmark> upserted = [];
  final List<String> deleted = [];

  @override
  Future<void> upsertBookmarks(List<Bookmark> bookmarks) async {
    upserted.addAll(bookmarks);
  }

  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {
    upserted.add(bookmark);
  }

  @override
  Future<void> deleteAllBookmarks(Iterable<String> keys) async {
    deleted.addAll(keys);
  }

  @override
  Stream<List<Bookmark>> streamBookmarks() => const Stream.empty();
}

/// In-memory TrackerRepository so TrackerProvider.restoreMappings runs
/// in-memory (same stand-in recipe as tracker_provider_test.dart).
class _MemTrackerRepo implements TrackerRepository {
  final mappings = <String, TrackerMangaMapping>{};
  int saveCalls = 0;

  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async =>
      null;

  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();

  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async {}

  @override
  Future<void> deleteAccount(String uid, String trackerId) async {}

  @override
  Stream<List<TrackerMangaMapping>> watchMappings(
          String uid, String trackerId) =>
      const Stream.empty();

  @override
  Future<List<TrackerMangaMapping>> fetchMappings(
      String uid, String trackerId) async =>
      const [];

  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async {
    saveCalls++;
    mappings[mapping.documentId] = mapping;
  }

  @override
  Future<void> deleteMapping(
      String uid, String trackerId, int trackerMangaId) async {}
}

Bookmark _row(String key, {String title = 'T'}) =>
    Bookmark(key: key, title: title, updatedAt: DateTime.utc(2026, 10, 23));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('restoreBookmarks writes optimistically and through the service',
      () async {
    SharedPreferences.setMockInitialValues({});
    final service = _RecordingFirestore();
    final provider = BookmarkProvider(uid: 'u1', store: service);
    await provider.restoreBookmarks([_row('wcA'), _row('wcB')]);
    expect(provider.items.containsKey('wcA'), isTrue);
    expect(service.upserted.length, 2);
  });

  test('wipeLibraryForRestore deletes docs without touching downloads hook',
      () async {
    SharedPreferences.setMockInitialValues({});
    var downloadHookFired = 0;
    final service = _RecordingFirestore();
    final provider = BookmarkProvider(
      uid: 'u1',
      store: service,
      onBookmarkRemoved: (_) => downloadHookFired++,
    );
    await provider.restoreBookmarks([_row('wcA')]);
    await provider.wipeLibraryForRestore();
    expect(service.deleted, ['wcA']);
    expect(downloadHookFired, 0);
    expect(provider.items, isEmpty);
  });

  test('restoreLocalRows persists through LocalProgressStore', () async {
    SharedPreferences.setMockInitialValues({});
    final service = _RecordingFirestore();
    final provider = BookmarkProvider(uid: 'u1', store: service);
    await provider.restoreLocalRows([_row('mdX', title: 'Local')]);
    expect(provider.progressFor('mdX')?.title, 'Local');
    final fresh = LocalProgressStore();
    await fresh.load();
    expect(fresh.get('mdX')?.title, 'Local');
  });

  test('wipeLibraryForRestore also clears the device-local tier', () async {
    SharedPreferences.setMockInitialValues({});
    final service = _RecordingFirestore();
    final provider = BookmarkProvider(uid: 'u1', store: service);
    await provider.restoreBookmarks([_row('wcA')]);
    await provider.restoreLocalRows([_row('mdLocal', title: 'Unsaved')]);
    expect(provider.progressFor('mdLocal')?.title, 'Unsaved');

    await provider.wipeLibraryForRestore();

    expect(provider.items, isEmpty);
    expect(provider.progressFor('mdLocal'), isNull);
    final fresh = LocalProgressStore();
    await fresh.load();
    expect(fresh.entries(), isEmpty);
  });

  test('reader prefs clearAll + allOverrides round-trip', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ReaderPrefsStore();
    await store.load();
    await store.setMode('wcA', ReaderMode.vertical);
    expect(store.allOverrides(), {'wcA': ReaderMode.vertical});
    await store.clearAll();
    expect(store.allOverrides(), isEmpty);
    final fresh = ReaderPrefsStore();
    await fresh.load();
    expect(fresh.hasOverride('wcA'), isFalse);
  });

  test('local progress clear empties persisted rows', () async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalProgressStore();
    await store.upsert(_row('mdY'));
    await store.clear();
    final fresh = LocalProgressStore();
    await fresh.load();
    expect(fresh.entries(), isEmpty);
  });

  test('manga preferences replaceFromJson applies hidden sets', () async {
    SharedPreferences.setMockInitialValues({});
    final store = MangaPreferencesStore();
    await store.load();
    await store.replaceFromJson('{"types":["webtoon"],"genres":["action"]}');
    expect(store.hiddenTypes, contains('webtoon'));
    expect(store.hiddenGenres, contains('action'));
    expect(store.isDefault, isFalse);
    final fresh = MangaPreferencesStore();
    await fresh.load();
    expect(fresh.hiddenTypes, contains('webtoon'));
  });

  test('restoreMappings caches in memory and persists per row', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = _MemTrackerRepo();
    final provider = TrackerProvider(uid: 'u1', repository: repo);
    const mapping = TrackerMangaMapping(
      tracker: 'anilist',
      trackerMangaId: 42,
      bookmarkKey: 'wcA',
    );
    await provider.restoreMappings([mapping]);
    expect(provider.mappingFor('wcA')?.trackerMangaId, 42);
    expect(repo.saveCalls, 1);
    expect(repo.mappings['anilist:42']?.bookmarkKey, 'wcA');
  });
}
