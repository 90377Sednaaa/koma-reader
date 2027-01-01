// lib/services/source_matcher.dart
//
// Finds the same title on another installed source, and re-points a bookmark
// at it.
//
// This is what makes a stub recoverable: a title restored from a backup whose
// extension is gone can be matched to a source the device *can* run, instead
// of being stuck behind an extension that may no longer exist in any repo.
//
// It grew out of the restore-time resolver. That flow is gone - a restore now
// keeps the title as a stub rather than silently re-pointing it - so the
// matching logic lives here and runs only when the user asks for it.
import '../models/bookmark.dart';
import '../tracker/matching/title_matcher.dart' show foldTypographicPunctuation;
import 'backup/backup_restorer.dart' show mergeBookmarks;
import 'chapter_source.dart';

/// One candidate: a source and the entry it thinks matches.
class SourceMatch {
  const SourceMatch({required this.source, required this.entry});

  final ChapterSource source;
  final SourceEntry entry;

  String get sourceName => source.name;
  String get title => entry.title.isNotEmpty ? entry.title : entry.key;
}

/// Finds saved bookmarks in [saved] whose normalized title matches [title],
/// excluding [excludeKey] (used for duplicate-title warnings before adding).
List<Bookmark> findDuplicateLibraryTitles(
  Iterable<Bookmark> saved, {
  required String title,
  required String excludeKey,
}) {
  final normTarget = SourceMatcher.normalize(title);
  if (normTarget.isEmpty) return const [];
  return [
    for (final b in saved)
      if (b.key != excludeKey && SourceMatcher.normalize(b.title) == normTarget)
        b,
  ];
}

class SourceMatcher {
  const SourceMatcher({
    required this.sources,
    this.existingBookmarks = const {},
  });

  /// Sources to search, in the order the app ranks them.
  final List<ChapterSource> sources;

  /// The current library, so a migration can merge instead of clobbering.
  final Map<String, Bookmark> existingBookmarks;

  /// Lowercase letters and digits across all Unicode scripts - "One Piece!"
  /// and "one piece" compare equal, and CJK/Hangul/Cyrillic titles survive.
  static String normalize(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

  /// Every source that appears to carry [title], exact matches first.
  ///
  /// Queries sources concurrently in bounded batches (preserving [sources]
  /// ranking order). A source that throws (offline, dead host) is skipped
  /// rather than failing the whole search.
  Future<List<SourceMatch>> searchAll(String title) async {
    final query = foldTypographicPunctuation(title).trim();
    final normQuery = normalize(query);
    if (normQuery.isEmpty) return const [];

    const maxConcurrency = 5;
    final perSource = <List<SourceMatch>>[];
    for (var i = 0; i < sources.length; i += maxConcurrency) {
      final end = (i + maxConcurrency) < sources.length
          ? (i + maxConcurrency)
          : sources.length;
      final batch = sources.sublist(i, end);
      final batchResults = await Future.wait([
        for (final source in batch)
          () async {
            final matches = <SourceMatch>[];
            try {
              final results = await source.search(query);
              for (final entry in results) {
                final normResult = normalize(entry.title);
                if (normResult.isEmpty) continue;
                if (normResult == normQuery ||
                    normResult.contains(normQuery) ||
                    normQuery.contains(normResult)) {
                  matches.add(SourceMatch(source: source, entry: entry));
                }
              }
            } catch (_) {
              return const <SourceMatch>[];
            }
            return matches;
          }(),
      ]);
      perSource.addAll(batchResults);
    }

    final exact = <SourceMatch>[];
    final partial = <SourceMatch>[];
    for (final list in perSource) {
      for (final m in list) {
        if (normalize(m.entry.title) == normQuery) {
          exact.add(m);
        } else {
          partial.add(m);
        }
      }
    }
    return [...exact, ...partial];
  }

  /// The single best candidate for [title], or null.
  Future<SourceMatch?> matchOnSources(String title) async {
    final matches = await searchAll(title);
    return matches.isEmpty ? null : matches.first;
  }

  /// The same title under another source.
  ///
  /// Chapter ids belong to the source that produced them and cannot transfer,
  /// so [Bookmark.completedChapterIds] is dropped. The reading POSITION
  /// (`lastChapterIndex` + `page`) carries over so the reader resumes near
  /// where it left off rather than at the start.
  ///
  /// Merges with an existing bookmark at the target key when there is one, so
  /// matching never creates a duplicate.
  Bookmark migrateToSource(Bookmark from, SourceMatch match) {
    final key = Bookmark.keyFor(
      prefix: match.source.keyPrefix,
      key: match.entry.key,
    );
    final moved = Bookmark(
      key: key,
      title: match.entry.title.isNotEmpty ? match.entry.title : from.title,
      coverUrl: match.entry.coverUrl.isNotEmpty
          ? match.entry.coverUrl
          : from.coverUrl,
      sourceId: match.source.id,
      sourceKey: match.entry.key,
      lastChapterId: '',
      lastChapterLabel: from.lastChapterLabel,
      lastChapterIndex: from.lastChapterIndex,
      page: from.page,
      totalPages: from.totalPages,
      chapterCount: from.chapterCount,
      completedChapterIds: const [],
      pinnedChapterId: '',
      pinnedChapterIndex: 0,
      status: from.status,
      score100: from.score100,
      updateStrategy: from.updateStrategy,
      categories: from.categories,
      updatedAt: DateTime.now(),
    );
    final existing = existingBookmarks[key];
    return existing == null ? moved : mergeBookmarks(existing, moved);
  }
}
