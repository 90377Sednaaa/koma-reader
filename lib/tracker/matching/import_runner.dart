import 'dart:async';

import '../../models/bookmark.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/catalog_provider.dart';
import '../../providers/tracker_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/title_normalizer.dart';
import '../anilist/anilist_models.dart';
import '../tracker_service_id.dart';
import 'match_engine.dart';
import 'title_matcher.dart';

/// Progress state emitted during bulk library import.
class ImportProgress {
  const ImportProgress({
    required this.total,
    required this.checked,
    required this.imported,
    required this.alreadyInLibrary,
    required this.notFound,
    required this.currentTitle,
    required this.isDone,
    required this.isCancelled,
  });

  final int total;
  final int checked;
  final int imported;
  final int alreadyInLibrary;
  final int notFound;
  final String currentTitle;
  final bool isDone;
  final bool isCancelled;

  double get fraction => total == 0 ? 1.0 : (checked / total).clamp(0.0, 1.0);
}

/// Final report summary produced by [ImportRunner].
class ImportSummaryResult {
  const ImportSummaryResult({
    required this.total,
    required this.checked,
    required this.imported,
    required this.alreadyInLibrary,
    required this.notFound,
    required this.isCancelled,
  });

  final int total;
  final int checked;
  final List<AniListMediaListEntry> imported;
  final List<AniListMediaListEntry> alreadyInLibrary;
  final List<AniListMediaListEntry> notFound;
  final bool isCancelled;

  int get importedCount => imported.length;
  int get alreadyInLibraryCount => alreadyInLibrary.length;
  int get notFoundCount => notFound.length;
}

/// High-performance bulk import engine with bounded concurrency,
/// politeness delays, and strict 3-tier deduplication.
class ImportRunner {
  ImportRunner({
    required this.targets,
    required this.tracker,
    this.service = TrackerServiceId.anilist,
    this.bookmarks,
    required this.catalog,
    this.maxConcurrent = 3,
    this.politenessDelay = const Duration(milliseconds: 150),
    this.cachedMatches = const {},
    this.pickedSources = const {},
  });

  final List<AniListMediaListEntry> targets;
  final TrackerProvider tracker;
  final TrackerServiceId service;
  final BookmarkProvider? bookmarks;
  final CatalogProvider catalog;
  final int maxConcurrent;
  final Duration politenessDelay;
  final Map<int, Map<String, SourceMatch?>> cachedMatches;
  final Map<int, String> pickedSources;

  bool _cancelled = false;
  void cancel() => _cancelled = true;
  bool get isCancelled => _cancelled;

  String _normalize(String s) => normalizeTitleForMatch(s);

  SourceEntry? _candidateFor(
      AniListMediaListEntry entry, Map<String, SourceMatch?> matches) {
    final picked = pickedSources[entry.media.id];
    final foundIds = catalog.orderedSources
        .where((s) => matches[s.id]?.entry != null)
        .map((s) => s.id)
        .toList(growable: false);

    final preferred = tracker.settings.preferredSourceId;
    final primary = catalog.primarySourceId;

    final effectivePick = (picked != null && (picked.isEmpty || foundIds.contains(picked)))
        ? picked
        : (preferred.isNotEmpty && foundIds.contains(preferred))
            ? preferred
            : foundIds.contains(primary)
                ? primary
                : foundIds.isEmpty
                    ? ''
                    : foundIds.first;

    return bestImportCandidate(matches, effectivePick);
  }

  Future<ImportSummaryResult> run({
    void Function(ImportProgress progress)? onProgress,
  }) async {
    final total = targets.length;
    var checked = 0;
    final imported = <AniListMediaListEntry>[];
    final alreadyInLibrary = <AniListMediaListEntry>[];
    final notFound = <AniListMediaListEntry>[];

    void emit(String title, {bool done = false}) {
      onProgress?.call(ImportProgress(
        total: total,
        checked: checked,
        imported: imported.length,
        alreadyInLibrary: alreadyInLibrary.length,
        notFound: notFound.length,
        currentTitle: title,
        isDone: done,
        isCancelled: _cancelled,
      ));
    }

    emit('', done: total == 0);
    if (total == 0) {
      return ImportSummaryResult(
        total: 0,
        checked: 0,
        imported: const [],
        alreadyInLibrary: const [],
        notFound: const [],
        isCancelled: false,
      );
    }

    // Build pre-normalized set & TitleClusters of existing library titles
    // for 3-tier dedup across English/Romaji/spacing variants.
    final existingTitles = <String>{
      if (bookmarks != null)
        for (final b in bookmarks!.items.values) _normalize(b.title),
    };
    final existingClusters = <TitleCluster>[
      if (bookmarks != null)
        for (final b in bookmarks!.items.values)
          if (b.title.trim().isNotEmpty) TitleCluster([b.title]),
    ];

    var nextIndex = 0;

    Future<void> worker() async {
      while (!_cancelled) {
        final index = nextIndex++;
        if (index >= targets.length) break;

        final target = targets[index];
        final mediaId = target.media.id;
        final title = target.media.titleUserPreferred;
        final normTitle = _normalize(title);

        emit(title);

        // Tier 1: Check if already mapped by tracker media ID
        if (tracker.mappingForMediaId(mediaId, service: service) != null) {
          alreadyInLibrary.add(target);
          checked++;
          emit(title);
          continue;
        }

        // Tier 2: Check if library already contains this title (including
        // Romaji/English/compound-spacing variants across searchableTitles).
        final targetCluster = TitleCluster(target.media.searchableTitles);
        final matchedExisting =
            (normTitle.isNotEmpty && existingTitles.contains(normTitle)) ||
                (!targetCluster.isEmpty &&
                    existingClusters
                        .any((c) => c.normalizedMatches(targetCluster)));
        if (matchedExisting) {
          alreadyInLibrary.add(target);
          checked++;
          emit(title);
          continue;
        }

        // Discover matches across sources
        Map<String, SourceMatch?>? matches = cachedMatches[mediaId];
        if (matches == null) {
          try {
            matches = await tracker.discoverAvailability(
              target.media,
              service: service,
            );
          } catch (_) {
            matches = const {};
          }
        }

        if (_cancelled) break;

        final candidate = _candidateFor(target, matches);
        if (candidate == null) {
          notFound.add(target);
        } else {
          final source = catalog.sourceFor(candidate.sourceId);
          final key = source != null
              ? Bookmark.keyFor(prefix: source.keyPrefix, key: candidate.key)
              : '';

          // Tier 3: Check if bookmark key is already in library
          if (key.isNotEmpty && bookmarks?.isBookmarkedKey(key) == true) {
            alreadyInLibrary.add(target);
          } else {
            try {
              await tracker.importMedia(
                entry: target,
                chosen: candidate,
                service: service,
              );
              imported.add(target);
              if (normTitle.isNotEmpty) existingTitles.add(normTitle);
              if (!targetCluster.isEmpty) existingClusters.add(targetCluster);
            } catch (_) {
              notFound.add(target);
            }
          }
        }

        checked++;
        emit(title);

        if (politenessDelay > Duration.zero) {
          await Future<void>.delayed(politenessDelay);
        }
      }
    }

    final workerCount = maxConcurrent.clamp(1, targets.length);
    final workers = List.generate(workerCount, (_) => worker());
    await Future.wait(workers);

    final result = ImportSummaryResult(
      total: total,
      checked: checked,
      imported: imported,
      alreadyInLibrary: alreadyInLibrary,
      notFound: notFound,
      isCancelled: _cancelled,
    );

    emit('', done: true);
    return result;
  }
}
