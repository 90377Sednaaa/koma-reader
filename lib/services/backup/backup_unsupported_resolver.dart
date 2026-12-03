import '../../models/bookmark.dart';
import '../../services/chapter_source.dart';
import 'backup_model.dart';
import 'backup_restorer.dart';

/// Result of auto-resolving unsupported Mihon sources.
class UnsupportedResolutionResult {
  const UnsupportedResolutionResult({
    required this.resolvedBookmarks,
    required this.unresolvedManga,
  });

  final List<Bookmark> resolvedBookmarks;
  final List<MihonBackupManga> unresolvedManga;

  int get resolvedCount => resolvedBookmarks.length;
  int get unresolvedCount => unresolvedManga.length;
}

/// Resolves titles from unsupported Mihon sources across active sources,
/// with strict monotonic deduplication against existing library bookmarks.
class BackupUnsupportedResolver {
  const BackupUnsupportedResolver({
    required this.sources,
    this.existingBookmarks = const {},
  });

  final List<ChapterSource> sources;
  final Map<String, Bookmark> existingBookmarks;

  static String normalize(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  /// Searches active sources for a match matching [title].
  Future<SourceEntry?> matchOnSources(String title) async {
    final query = title.trim();
    if (query.isEmpty) return null;
    final normQuery = normalize(query);

    for (final source in sources) {
      try {
        final results = await source.search(query);
        for (final entry in results) {
          final normResult = normalize(entry.title);
          if (normResult == normQuery ||
              (normResult.isNotEmpty &&
                  normQuery.isNotEmpty &&
                  (normResult.contains(normQuery) ||
                      normQuery.contains(normResult)))) {
            return entry;
          }
        }
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  /// Converts a [MihonBackupManga] with a matched [SourceEntry] into a [Bookmark],
  /// monotonically merging with existing bookmarks if a matching key or title exists.
  Bookmark resolveToBookmark({
    required MihonBackupManga manga,
    required MihonBackup parent,
    required SourceEntry matchedEntry,
    required ChapterSource matchedSource,
  }) {
    final prefix = matchedSource.keyPrefix;
    final sourceKey = matchedEntry.key;
    final key = Bookmark.keyFor(prefix: prefix, key: sourceKey);

    final categoryNames = <String>[
      for (final index in manga.categories)
        if (index >= 0 && index < parent.categories.length)
          parent.categories[index],
    ];

    final incoming = Bookmark(
      key: key,
      title: matchedEntry.title.isNotEmpty ? matchedEntry.title : manga.title,
      coverUrl: matchedEntry.coverUrl.isNotEmpty
          ? matchedEntry.coverUrl
          : manga.thumbnailUrl,
      sourceId: matchedSource.id,
      sourceKey: sourceKey,
      lastChapterId: '',
      lastChapterLabel: '',
      lastChapterIndex: manga.chapters.where((c) => c.read).length,
      page: 0,
      chapterCount: manga.chapters.length,
      completedChapterIds: const [],
      categories: categoryNames,
      updatedAt: manga.historyLastReadMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(manga.historyLastReadMs)
          : DateTime.fromMillisecondsSinceEpoch(0),
    );

    // Strict monotonic deduplication:
    // 1. If key already exists in library, merge with it
    final existingByKey = existingBookmarks[key];
    if (existingByKey != null) {
      return mergeBookmarks(existingByKey, incoming);
    }

    // 2. If normalized title matches any existing library bookmark, merge with it
    final normTitle = normalize(incoming.title);
    if (normTitle.isNotEmpty) {
      for (final existing in existingBookmarks.values) {
        if (normalize(existing.title) == normTitle) {
          return mergeBookmarks(existing, incoming);
        }
      }
    }

    return incoming;
  }

  /// Batch resolves unsupported Mihon manga.
  Future<UnsupportedResolutionResult> autoResolveAll({
    required List<MihonBackupManga> unsupportedManga,
    required MihonBackup parent,
  }) async {
    final resolved = <Bookmark>[];
    final unresolved = <MihonBackupManga>[];

    for (final manga in unsupportedManga) {
      final title = manga.title.isNotEmpty ? manga.title : manga.url;
      final matchedEntry = await matchOnSources(title);
      if (matchedEntry != null) {
        final matchedSource = sources.firstWhere(
          (s) => s.id == matchedEntry.sourceId,
          orElse: () => sources.first,
        );
        final bookmark = resolveToBookmark(
          manga: manga,
          parent: parent,
          matchedEntry: matchedEntry,
          matchedSource: matchedSource,
        );
        resolved.add(bookmark);
      } else {
        unresolved.add(manga);
      }
    }

    return UnsupportedResolutionResult(
      resolvedBookmarks: resolved,
      unresolvedManga: unresolved,
    );
  }
}
