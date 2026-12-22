import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/bookmark.dart';
import '../models/chapter.dart';
import '../providers/bookmark_provider.dart';
import '../providers/tracker_provider.dart';
import '../tracker/matching/match_engine.dart';
import 'bookmark_source_entry.dart';
import 'chapter_source.dart';
import 'koma_database.dart';
import 'migration_service.dart';

enum MassMigrationStatus {
  queued,
  searching,
  matched,
  notFound,
  migrating,
  migrated,
  skipped,
  error,
}

typedef MassMigrationAlternate = ({
  ChapterSource source,
  MigrationCandidate candidate,
});

/// Live state for one manga inside a mass migration batch.
class MassMigrationRow {
  MassMigrationRow({
    required this.originBookmark,
    required this.originEntry,
    this.status = MassMigrationStatus.queued,
    this.matchedSource,
    this.matchedCandidate,
    this.alternates = const [],
    this.targetChapters = const [],
    this.sourceChapters = const [],
    this.chapterResult,
    this.errorMessage,
  });

  final Bookmark originBookmark;
  final SourceEntry originEntry;
  MassMigrationStatus status;
  ChapterSource? matchedSource;
  MigrationCandidate? matchedCandidate;
  List<MassMigrationAlternate> alternates;
  List<Chapter> targetChapters;
  List<Chapter> sourceChapters;
  ChapterMigrationResult? chapterResult;
  String? errorMessage;

  int get originChapterCount =>
      sourceChapters.isNotEmpty ? sourceChapters.length : originBookmark.chapterCount;

  int get targetChapterCount => targetChapters.length;

  bool get needsReview =>
      status == MassMigrationStatus.notFound ||
      status == MassMigrationStatus.error ||
      (status == MassMigrationStatus.matched &&
          matchedCandidate != null &&
          matchedCandidate!.tier != MatchTier.idLink &&
          matchedCandidate!.tier != MatchTier.exactTitle);
}

/// Optional search/chapter hooks so unit tests can drive [MassMigrationEngine]
/// deterministically without network or SQLite.
typedef CandidateSearchFn = Future<MigrationSearchResult> Function(
  SourceEntry origin,
  ChapterSource targetSource,
);
typedef ChaptersLoaderFn = Future<List<Chapter>> Function(
  ChapterSource source,
  SourceEntry entry,
);

/// Parallel mass-migration engine with bounded concurrency (`3..5`), target
/// source priority order, `<= maxChapterRead` backfill, alternate swapping,
/// and per-title atomic commit + tracker link rekeying.
class MassMigrationEngine extends ChangeNotifier {
  MassMigrationEngine({
    required List<Bookmark> bookmarks,
    required this.originSourcesById,
    required this.orderedTargetSources,
    this.flags = const MigrationFlags(),
    int maxConcurrency = 4,
    CandidateSearchFn? searchFn,
    ChaptersLoaderFn? chaptersFn,
  })  : maxConcurrency = maxConcurrency.clamp(3, 5),
        _searchFn = searchFn ??
            ((origin, target) => findCandidatesWithStatus(
                  origin: origin,
                  targetSource: target,
                )),
        _chaptersFn = chaptersFn ?? ((source, entry) => source.chapters(entry)),
        rows = [
          for (final b in bookmarks)
            MassMigrationRow(
              originBookmark: b,
              originEntry: sourceEntryFromBookmark(b) ??
                  SourceEntry(
                    sourceId: b.sourceId,
                    key: b.sourceKey,
                    title: b.title,
                    coverUrl: b.coverUrl,
                  ),
            ),
        ];

  static const String flagsStorageKey = 'koma_migration_flags_v1';

  final Map<String, ChapterSource> originSourcesById;
  final List<ChapterSource> orderedTargetSources;
  final MigrationFlags flags;
  final int maxConcurrency;
  final CandidateSearchFn _searchFn;
  final ChaptersLoaderFn _chaptersFn;
  final List<MassMigrationRow> rows;

  bool _searching = false;
  bool _committing = false;
  bool _disposed = false;
  int _completedSearches = 0;

  bool get isSearching => _searching;
  bool get isCommitting => _committing;
  int get completedSearchCount => _completedSearches;
  int get totalCount => rows.length;

  int get matchedCount =>
      rows.where((r) => r.status == MassMigrationStatus.matched).length;
  int get migratedCount =>
      rows.where((r) => r.status == MassMigrationStatus.migrated).length;
  int get needsReviewCount => rows.where((r) => r.needsReview).length;

  static Future<MigrationFlags> loadSavedFlags({
    KomaDatabase? db,
    SharedPreferences? prefs,
  }) async {
    try {
      final raw = await (db ?? KomaDatabase.instance).readString(
        flagsStorageKey,
        legacyPrefs: prefs,
      );
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return MigrationFlags.fromJson(Map<String, dynamic>.from(decoded));
        }
      }
    } catch (_) {}
    return const MigrationFlags();
  }

  static Future<void> saveFlags(
    MigrationFlags flags, {
    KomaDatabase? db,
    SharedPreferences? prefs,
  }) async {
    try {
      await (db ?? KomaDatabase.instance).writeString(
        flagsStorageKey,
        jsonEncode(flags.toJson()),
        fallbackPrefs: prefs,
      );
    } catch (_) {}
  }

  MassMigrationRow? _rowByKey(String key) {
    for (final r in rows) {
      if (r.originBookmark.key == key) return r;
    }
    return null;
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> startSearch() async {
    if (_searching || rows.isEmpty) return;
    _searching = true;
    _completedSearches = 0;
    final pending = Queue<MassMigrationRow>.from(
      rows.where((r) => r.status == MassMigrationStatus.queued),
    );
    _safeNotify();

    Future<void> worker() async {
      while (pending.isNotEmpty) {
        if (_disposed) return;
        final row = pending.removeFirst();
        await _searchRow(row);
        _completedSearches++;
        _safeNotify();
      }
    }

    final workerCount =
        pending.length < maxConcurrency ? pending.length : maxConcurrency;
    if (workerCount > 0) {
      await Future.wait([
        for (var i = 0; i < workerCount; i++) worker(),
      ]);
    }
    _searching = false;
    _safeNotify();
  }

  Future<void> retryOne(String bookmarkKey) async {
    final row = _rowByKey(bookmarkKey);
    if (row == null) return;
    await _searchRow(row);
    _safeNotify();
  }

  Future<void> _searchRow(MassMigrationRow row) async {
    row.status = MassMigrationStatus.searching;
    row.errorMessage = null;
    row.matchedSource = null;
    row.matchedCandidate = null;
    row.alternates = const [];
    row.chapterResult = null;
    row.targetChapters = const [];
    _safeNotify();

    final targets = orderedTargetSources
        .where((s) => s.id != row.originBookmark.sourceId)
        .toList(growable: false);
    if (targets.isEmpty) {
      row.status = MassMigrationStatus.notFound;
      row.errorMessage = 'No other target sources selected';
      return;
    }

    final allAlternates = <MassMigrationAlternate>[];
    MassMigrationAlternate? bestStrong;
    MassMigrationAlternate? bestAny;
    String? lastError;

    for (final target in targets) {
      if (_disposed) return;
      try {
        final result = await _searchFn(row.originEntry, target);
        if (result.candidates.isEmpty) {
          if (result.error != null && result.error!.trim().isNotEmpty) {
            lastError = result.error!.trim();
          }
          continue;
        }
        for (final cand in result.candidates.take(5)) {
          allAlternates.add((source: target, candidate: cand));
        }
        final top = result.candidates.first;
        final isStrong = top.tier == MatchTier.idLink ||
            top.tier == MatchTier.exactTitle ||
            (top.tier == MatchTier.fuzzy && top.score >= 0.72);
        if (isStrong) {
          bestStrong = (source: target, candidate: top);
          break;
        }
        if (bestAny == null || _compareCandidate(top, bestAny.candidate) > 0) {
          bestAny = (source: target, candidate: top);
        }
      } catch (e) {
        lastError = e.toString().replaceFirst('Exception: ', '');
      }
    }

    final chosen = bestStrong ?? bestAny;
    if (chosen == null) {
      row.alternates = const [];
      row.status = lastError != null
          ? MassMigrationStatus.error
          : MassMigrationStatus.notFound;
      row.errorMessage = lastError ?? 'No matching title found';
      return;
    }

    row.alternates = allAlternates;
    row.matchedSource = chosen.source;
    row.matchedCandidate = chosen.candidate;

    try {
      await _computeChapters(row, chosen.source, chosen.candidate);
      row.status = MassMigrationStatus.matched;
    } catch (e) {
      row.status = MassMigrationStatus.error;
      row.errorMessage = e.toString().replaceFirst('Exception: ', '');
    }
  }

  static int _tierWeight(MatchTier t) => switch (t) {
        MatchTier.idLink => 3,
        MatchTier.exactTitle => 2,
        MatchTier.fuzzy => 1,
        MatchTier.none => 0,
      };

  static int _compareCandidate(MigrationCandidate a, MigrationCandidate b) {
    final tierCmp = _tierWeight(a.tier).compareTo(_tierWeight(b.tier));
    if (tierCmp != 0) return tierCmp;
    return a.score.compareTo(b.score);
  }

  Future<void> _computeChapters(
    MassMigrationRow row,
    ChapterSource targetSource,
    MigrationCandidate candidate,
  ) async {
    if (row.sourceChapters.isEmpty) {
      final originSource = originSourcesById[row.originBookmark.sourceId];
      if (originSource != null) {
        try {
          row.sourceChapters = await _chaptersFn(originSource, row.originEntry);
        } catch (_) {
          // Origin source may be offline/broken; keep empty and rely on target.
        }
      }
    }
    row.targetChapters = await _chaptersFn(targetSource, candidate.entry);
    row.chapterResult = remapProgress(
      sourceChapters: row.sourceChapters,
      targetChapters: row.targetChapters,
      originBookmark: row.originBookmark,
      fillReadUpToMax: flags.fillReadUpToMax,
    );
  }

  Future<void> selectAlternate(
    String bookmarkKey,
    ChapterSource source,
    MigrationCandidate candidate,
  ) async {
    final row = _rowByKey(bookmarkKey);
    if (row == null) return;
    row.status = MassMigrationStatus.searching;
    row.errorMessage = null;
    row.matchedSource = source;
    row.matchedCandidate = candidate;
    _safeNotify();
    try {
      await _computeChapters(row, source, candidate);
      row.status = MassMigrationStatus.matched;
    } catch (e) {
      row.status = MassMigrationStatus.error;
      row.errorMessage = e.toString().replaceFirst('Exception: ', '');
    }
    _safeNotify();
  }

  void toggleSkip(String bookmarkKey) {
    final row = _rowByKey(bookmarkKey);
    if (row == null || row.status == MassMigrationStatus.migrated) return;
    if (row.status == MassMigrationStatus.skipped) {
      row.status = row.matchedCandidate != null && row.matchedSource != null
          ? MassMigrationStatus.matched
          : MassMigrationStatus.notFound;
    } else {
      row.status = MassMigrationStatus.skipped;
    }
    _safeNotify();
  }

  void markManuallyMigrated(String bookmarkKey) {
    final row = _rowByKey(bookmarkKey);
    if (row == null) return;
    row.status = MassMigrationStatus.migrated;
    _safeNotify();
  }

  Future<bool> commitOne(
    String bookmarkKey, {
    required BookmarkProvider bookmarks,
    TrackerProvider? trackers,
  }) async {
    final row = _rowByKey(bookmarkKey);
    if (row == null ||
        row.status != MassMigrationStatus.matched ||
        row.matchedSource == null ||
        row.matchedCandidate == null ||
        row.chapterResult == null) {
      return false;
    }

    row.status = MassMigrationStatus.migrating;
    _safeNotify();

    try {
      final newBookmark = buildMigratedBookmark(
        originBookmark: row.originBookmark,
        targetEntry: row.matchedCandidate!.entry,
        targetSource: row.matchedSource!,
        targetChapters: row.targetChapters,
        chapterResult: row.chapterResult!,
        flags: flags,
      );
      await bookmarks.migrateBookmark(
        oldBookmark: row.originBookmark,
        newBookmark: newBookmark,
        removeOriginal: flags.deleteOriginal,
      );
      if (flags.trackers && trackers != null) {
        await trackers.rekeyMappings(
          oldBookmarkKey: row.originBookmark.key,
          newBookmarkKey: newBookmark.key,
          newSourceId: newBookmark.sourceId,
          newSourceKey: newBookmark.sourceKey,
        );
      }
      row.status = MassMigrationStatus.migrated;
      _safeNotify();
      return true;
    } catch (e) {
      row.status = MassMigrationStatus.error;
      row.errorMessage = e.toString().replaceFirst('Exception: ', '');
      _safeNotify();
      return false;
    }
  }

  Future<int> commitAllMatched({
    required BookmarkProvider bookmarks,
    TrackerProvider? trackers,
  }) async {
    if (_committing) return 0;
    _committing = true;
    _safeNotify();
    var count = 0;
    try {
      final keys = rows
          .where((r) => r.status == MassMigrationStatus.matched)
          .map((r) => r.originBookmark.key)
          .toList(growable: false);
      for (final key in keys) {
        if (_disposed) break;
        final ok = await commitOne(
          key,
          bookmarks: bookmarks,
          trackers: trackers,
        );
        if (ok) count++;
      }
    } finally {
      _committing = false;
      _safeNotify();
    }
    return count;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
