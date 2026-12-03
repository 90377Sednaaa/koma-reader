import '../models/bookmark.dart';
import 'chapter_source.dart';

/// Rebuilds the [SourceEntry] a bookmark was saved from.
///
/// Returns null for legacy Jikan-era bookmarks that carry no source
/// identity (`sourceId`/`sourceKey` empty) -- callers fall back to their
/// existing `Manga`-based route for those.
SourceEntry? sourceEntryFromBookmark(Bookmark bookmark) {
  if (bookmark.sourceId.isEmpty || bookmark.sourceKey.isEmpty) return null;
  return SourceEntry(
    sourceId: bookmark.sourceId,
    key: bookmark.sourceKey,
    title: bookmark.title,
    coverUrl: bookmark.coverUrl,
  );
}
