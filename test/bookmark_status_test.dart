import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

void main() {
  test('status roundtrips through toMap/fromMap', () {
    final b = Bookmark(key: 'md1', title: 'T', status: 'reading');
    expect(Bookmark.fromMap('md1', b.toMap()).status, 'reading');
  });

  test('missing or unknown status decodes to empty', () {
    expect(Bookmark.fromMap('md1', {'title': 'T'}).status, '');
    expect(
        Bookmark.fromMap('md1', {'title': 'T', 'status': 'bogus'}).status,
        '');
  });

  test('copyWith preserves and updates status', () {
    // Non-const: Bookmark's constructor normalizes updatedAt at runtime and
    // therefore cannot be const.
    final b = Bookmark(key: 'k', title: 'T', status: 'onHold');
    expect(b.copyWith(title: 'X').status, 'onHold');
    expect(b.copyWith(status: 'dropped').status, 'dropped');
  });

  testWidgets('setStatus writes both tiers and creates local rows',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final bookmarks = BookmarkProvider(
        uid: 'u', store: _FakeFirestore(),
        localProgress: LocalProgressStore());
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();

    // Unsaved title: creates a local row.
    await bookmarks.setStatus(key: 'wc9', status: 'planToRead');
    expect(bookmarks.progressFor('wc9')!.status, 'planToRead');

    // Clearing back to empty keeps the row but blanks the status.
    await bookmarks.setStatus(key: 'wc9', status: '');
    expect(bookmarks.progressFor('wc9')!.status, '');
  });

  test('pending-write merge preserves status', () {
    final pending = Bookmark(key: 'k', title: 'T', status: 'reading');
    final incoming = Bookmark(key: 'k', title: 'T2');
    final merged = BookmarkProvider.mergePendingOverForTest(pending, incoming);
    expect(merged.status, 'reading');
  });
}
