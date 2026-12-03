import '../models/chapter.dart';
import 'chapter_source.dart';
import 'scraped_http_client.dart';
import 'title_normalizer.dart';

/// A Koma source that also carries the title you are looking at.
class KomaMirrorMatch {
  const KomaMirrorMatch({
    required this.source,
    required this.entry,
    required this.chapters,
  });

  final ChapterSource source;
  final SourceEntry entry;
  final List<Chapter> chapters;

  int get chapterCount => chapters.length;

  /// Highest chapter number the mirror reports, or null when it has none.
  double? get newestChapter {
    double? newest;
    for (final chapter in chapters) {
      if (newest == null || chapter.number > newest) newest = chapter.number;
    }
    return newest;
  }
}

/// Finds the same title on the other built-in Koma scrapers.
///
/// Detail uses this to offer a one-tap switch when the source you opened has
/// a gap (a missing chapter, a blocked host) that another scraper covers.
/// Everything runs on the background lane and swallows per-source failures:
/// a mirror is a bonus, never a reason for Detail to fail.
class KomaCrossSourceMatcher {
  KomaCrossSourceMatcher._();

  static final KomaCrossSourceMatcher instance = KomaCrossSourceMatcher._();

  /// Short on purpose: a mirror can gain chapters, and a session-long cache
  /// would keep a stale chapter count on screen until the app restarts.
  static const Duration cacheTtl = Duration(minutes: 10);
  static const int maxCachedTitles = 20;

  final Map<String, _CachedMirrors> _cache = {};

  Future<List<KomaMirrorMatch>> findMirrors({
    required SourceEntry entry,
    required List<ChapterSource> komaSources,
  }) async {
    final wanted = normalizeTitleForMatch(entry.title);
    if (wanted.isEmpty) return const [];

    final key = '${entry.sourceId}:$wanted';
    final cached = _cache[key];
    if (cached != null &&
        DateTime.now().difference(cached.at) < cacheTtl) {
      _cache.remove(key);
      _cache[key] = cached;
      return cached.matches;
    }

    final matches = await runWithScrapePriority(
      ScrapePriority.background,
      () => _query(entry, komaSources, wanted),
    );
    _store(key, matches);
    return matches;
  }

  Future<List<KomaMirrorMatch>> _query(
    SourceEntry entry,
    List<ChapterSource> komaSources,
    String wanted,
  ) async {
    final altTitles = {
      for (final alt in entry.altTitles)
        if (normalizeTitleForMatch(alt).isNotEmpty)
          normalizeTitleForMatch(alt),
    };
    final targets = [
      for (final source in komaSources)
        if (source.id != entry.sourceId) source,
    ];
    if (targets.isEmpty) return const [];

    final results = await Future.wait([
      for (final source in targets)
        _matchOne(source, entry.title, wanted, altTitles),
    ]);
    return [
      for (final match in results) ?match,
    ];
  }

  Future<KomaMirrorMatch?> _matchOne(
    ChapterSource source,
    String query,
    String wanted,
    Set<String> altTitles,
  ) async {
    try {
      final hits = await source.search(query);
      if (hits.isEmpty) return null;

      SourceEntry? matched;
      for (final hit in hits) {
        if (normalizeTitleForMatch(hit.title) == wanted) {
          matched = hit;
          break;
        }
      }
      if (matched == null && altTitles.isNotEmpty) {
        for (final hit in hits) {
          if (altTitles.contains(normalizeTitleForMatch(hit.title))) {
            matched = hit;
            break;
          }
        }
      }
      if (matched == null) return null;

      final chapters = await source.chapters(matched);
      if (chapters.isEmpty) return null;
      return KomaMirrorMatch(
        source: source,
        entry: matched,
        chapters: chapters,
      );
    } catch (_) {
      // A mirror is best-effort: one source being down must not fail Detail.
      return null;
    }
  }

  void _store(String key, List<KomaMirrorMatch> matches) {
    _cache.remove(key);
    _cache[key] = _CachedMirrors(DateTime.now(), matches);
    while (_cache.length > maxCachedTitles) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// Drops every cached match. Tests and an explicit "refresh mirrors" action.
  void clear() => _cache.clear();
}

class _CachedMirrors {
  _CachedMirrors(this.at, this.matches);

  final DateTime at;
  final List<KomaMirrorMatch> matches;
}
