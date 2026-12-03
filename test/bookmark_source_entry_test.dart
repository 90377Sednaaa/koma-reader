import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/services/bookmark_source_entry.dart';

void main() {
  group('sourceEntryFromBookmark', () {
    test('reconstructs a source_alpha bookmark into its SourceEntry', () {
      final bookmark = Bookmark(
        key: 'wcs01',
        title: 'Nano Machine',
        coverUrl: 'https://x/cover.jpg',
        sourceId: 'source_alpha',
        sourceKey: 's01',
      );

      final entry = sourceEntryFromBookmark(bookmark);

      expect(entry, isNotNull);
      expect(entry!.sourceId, 'source_alpha');
      expect(entry.key, 's01');
      expect(entry.title, 'Nano Machine');
      expect(entry.coverUrl, 'https://x/cover.jpg');
    });

    test('works for source_gamma bookmarks too', () {
      final bookmark = Bookmark(
        key: 'mkk1',
        title: 'Solo Leveling',
        sourceId: 'source_gamma',
        sourceKey: 'k1',
      );

      final entry = sourceEntryFromBookmark(bookmark);

      expect(entry, isNotNull);
      expect(entry!.sourceId, 'source_gamma');
      expect(entry.key, 'k1');
    });

    test('legacy MAL-only bookmarks return null', () {
      final legacy = Bookmark(key: 'mal42', title: 'Old title', malId: 42);

      expect(sourceEntryFromBookmark(legacy), isNull);
    });

    test('a missing sourceKey alone returns null', () {
      final half = Bookmark(
        key: 'wcs01',
        title: 'Half identity',
        sourceId: 'source_alpha',
      );

      expect(sourceEntryFromBookmark(half), isNull);
    });
  });
}
