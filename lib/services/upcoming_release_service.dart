/// Hardened upcoming chapter release predictor backed by MangaUpdates API v1
/// release logs, local SQLite chapter upload history, and Smart Update cadence.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/bookmark.dart';
import '../models/chapter_record.dart';
import '../models/unified_manga_metadata.dart';
import '../tracker/mangaupdates/mangaupdates_api_client.dart';
import 'chapter_source.dart';
import 'chapter_store.dart';
import 'metadata/manga_metadata_service.dart';
import 'update_settings_store.dart';

/// Where a release date prediction originated.
enum ReleasePredictionSource {
  mangaUpdates,
  localChapters,
  updateCadence;

  String get label => switch (this) {
        ReleasePredictionSource.mangaUpdates => 'MangaUpdates',
        ReleasePredictionSource.localChapters => 'Chapter history',
        ReleasePredictionSource.updateCadence => 'Update cadence',
      };
}

/// Statistical confidence of a release prediction.
enum ReleasePredictionConfidence {
  high,
  medium,
  low;

  String get label => switch (this) {
        ReleasePredictionConfidence.high => 'Consistent',
        ReleasePredictionConfidence.medium => 'Estimated',
        ReleasePredictionConfidence.low => 'Tentative',
      };
}

/// One dated chapter release observation (from MangaUpdates or local SQLite).
@immutable
class DatedChapterObservation {
  const DatedChapterObservation({
    required this.publishedAt,
    this.chapterNumber,
  });

  final DateTime publishedAt;
  final double? chapterNumber;
}

/// Hardened release-cadence prediction for one ongoing library title.
@immutable
class UpcomingReleasePrediction {
  const UpcomingReleasePrediction({
    required this.bookmarkKey,
    required this.nextReleaseDate,
    required this.cadenceDays,
    required this.confidence,
    required this.source,
    this.lastReleaseDate,
    this.predictedChapter,
    this.preferredWeekday,
    this.isRecurring = true,
    this.mangaUpdatesSeriesId,
    this.fetchedAtMs = 0,
  });

  final String bookmarkKey;

  /// Normalized local calendar day (`DateTime(year, month, day)`).
  final DateTime nextReleaseDate;

  /// Estimated interval between releases in days (`2..45`, or `0` for a
  /// one-off update cadence fallback without recurring rhythm).
  final int cadenceDays;
  final ReleasePredictionConfidence confidence;
  final ReleasePredictionSource source;
  final DateTime? lastReleaseDate;
  final double? predictedChapter;

  /// `DateTime.monday` (1) .. `DateTime.sunday` (7) when releases consistently
  /// land on a specific day of the week.
  final int? preferredWeekday;
  final bool isRecurring;
  final int? mangaUpdatesSeriesId;
  final int fetchedAtMs;

  String get cadenceLabel {
    if (cadenceDays <= 0) return 'Estimated';
    if (cadenceDays == 7) return 'Weekly';
    if (cadenceDays == 14) return 'Biweekly';
    if (cadenceDays == 21) return 'Every 3 weeks';
    if (cadenceDays >= 28 && cadenceDays <= 31) return 'Monthly';
    return 'Every $cadenceDays days';
  }

  Map<String, dynamic> toJson() => {
        'bookmarkKey': bookmarkKey,
        'nextReleaseDate': nextReleaseDate.toIso8601String(),
        'cadenceDays': cadenceDays,
        'confidence': confidence.name,
        'source': source.name,
        if (lastReleaseDate != null)
          'lastReleaseDate': lastReleaseDate!.toIso8601String(),
        if (predictedChapter != null) 'predictedChapter': predictedChapter,
        if (preferredWeekday != null) 'preferredWeekday': preferredWeekday,
        'isRecurring': isRecurring,
        if (mangaUpdatesSeriesId != null)
          'mangaUpdatesSeriesId': mangaUpdatesSeriesId,
        'fetchedAtMs': fetchedAtMs,
      };

  static UpcomingReleasePrediction? fromJson(Map<String, dynamic> json) {
    final key = (json['bookmarkKey'] ?? '').toString().trim();
    final nextRaw = DateTime.tryParse((json['nextReleaseDate'] ?? '').toString());
    if (key.isEmpty || nextRaw == null) return null;
    final lastRaw = json['lastReleaseDate'] != null
        ? DateTime.tryParse(json['lastReleaseDate'].toString())
        : null;
    final confName = (json['confidence'] ?? '').toString();
    final srcName = (json['source'] ?? '').toString();
    return UpcomingReleasePrediction(
      bookmarkKey: key,
      nextReleaseDate: DateTime(nextRaw.year, nextRaw.month, nextRaw.day),
      cadenceDays: (json['cadenceDays'] as num?)?.toInt() ?? 0,
      confidence: ReleasePredictionConfidence.values.firstWhere(
        (v) => v.name == confName,
        orElse: () => ReleasePredictionConfidence.medium,
      ),
      source: ReleasePredictionSource.values.firstWhere(
        (v) => v.name == srcName,
        orElse: () => ReleasePredictionSource.mangaUpdates,
      ),
      lastReleaseDate:
          lastRaw == null ? null : DateTime(lastRaw.year, lastRaw.month, lastRaw.day),
      predictedChapter: (json['predictedChapter'] as num?)?.toDouble(),
      preferredWeekday: (json['preferredWeekday'] as num?)?.toInt(),
      isRecurring: json['isRecurring'] != false,
      mangaUpdatesSeriesId: (json['mangaUpdatesSeriesId'] as num?)?.toInt(),
      fetchedAtMs: (json['fetchedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// One projected release card shown on a specific day of the calendar.
@immutable
class ScheduledReleaseOccurrence {
  const ScheduledReleaseOccurrence({
    required this.day,
    required this.bookmark,
    required this.prediction,
    this.estimatedChapter,
  });

  final DateTime day;
  final Bookmark bookmark;
  final UpcomingReleasePrediction prediction;
  final double? estimatedChapter;
}

/// Whether [remoteStatus] text (e.g. from MangaUpdates) indicates a series has
/// stopped publishing (completed, cancelled, or on hiatus) with no ongoing run.
bool isTerminalOrHiatusStatus(String? remoteStatus) {
  if (remoteStatus == null) return false;
  final lower = remoteStatus.trim().toLowerCase();
  if (lower.isEmpty) return false;
  // Series with multiple parts like "Season 1 (Complete) / Season 2 (Ongoing)"
  // remain active.
  if (lower.contains('ongoing') || lower.contains('releasing')) {
    return false;
  }
  return lower.contains('complete') ||
      lower.contains('finished') ||
      lower.contains('cancelled') ||
      lower.contains('canceled') ||
      lower.contains('hiatus') ||
      lower.contains('discontinued') ||
      lower.contains('axed');
}

/// Hardened eligibility check: excludes completed, dropped, local-archive,
/// `ONLY_FETCH_ONCE`, finished, cancelled, and hiatus titles so they never
/// pollute the Upcoming Releases calendar.
bool isBookmarkEligibleForUpcoming(
  Bookmark bookmark, {
  UnifiedMangaMetadata? metadata,
  bool remoteCompleted = false,
  String? remoteStatus,
}) {
  if (bookmark.sourceId.trim().isEmpty ||
      bookmark.sourceId.trim().toLowerCase() == 'local') {
    return false;
  }
  if (bookmark.updateStrategy == 1 && bookmark.chapterCount > 0) {
    return false;
  }
  final userStatus = bookmark.status.trim().toLowerCase();
  if (userStatus == 'completed' || userStatus == 'dropped') {
    return false;
  }
  if (remoteCompleted) return false;
  if (isTerminalOrHiatusStatus(remoteStatus)) return false;

  final metaStatus = metadata?.status.trim().toLowerCase() ?? '';
  if (metaStatus == 'completed' ||
      metaStatus == 'finished' ||
      metaStatus == 'cancelled' ||
      metaStatus == 'canceled' ||
      metaStatus == 'hiatus') {
    return false;
  }
  return true;
}

/// Computes a hardened release-cadence prediction from dated chapter release
/// observations (either MangaUpdates release history or local SQLite chapters).
///
/// Defends against:
/// - Multi-scanlator duplicate uploads of the same chapter number (takes the
///   earliest timestamp per distinct chapter number).
/// - Mass launch/batch uploads within 18 hours (collapsed into one drop event).
/// - Author hiatus/break outliers (> 3x median gap & > 45 days).
/// - Dormant/hiatus titles silent for > max(4 * cadence, 60) days (returns null).
/// - Bogus 6-hour defaults when < 2 distinct release dates exist (returns null).
UpcomingReleasePrediction? estimateUpcomingFromObservations({
  required String bookmarkKey,
  required List<DatedChapterObservation> observations,
  required ReleasePredictionSource source,
  DateTime? now,
  int? mangaUpdatesSeriesId,
  int fetchedAtMs = 0,
}) {
  if (observations.length < 2) return null;
  final ref = (now ?? DateTime.now()).toLocal();
  final today = DateTime(ref.year, ref.month, ref.day);
  final maxValid = ref.add(const Duration(hours: 36));

  // 1. Filter invalid/future timestamps.
  final valid = <DatedChapterObservation>[];
  for (final obs in observations) {
    final local = obs.publishedAt.toLocal();
    if (local.year < 2000 || local.isAfter(maxValid)) continue;
    valid.add(
      DatedChapterObservation(
        publishedAt: local,
        chapterNumber: obs.chapterNumber,
      ),
    );
  }
  if (valid.length < 2) return null;

  // 2. Deduplicate by chapter number (keep earliest upload per chapter number
  // so multiple scanlation groups uploading the same chapter don't collapse
  // the cadence to daily).
  final earliestByChapter = <String, DatedChapterObservation>{};
  final unnumbered = <DatedChapterObservation>[];
  for (final obs in valid) {
    final numVal = obs.chapterNumber;
    if (numVal != null && numVal > 0) {
      final key = numVal.toStringAsFixed(2);
      final prev = earliestByChapter[key];
      if (prev == null || obs.publishedAt.isBefore(prev.publishedAt)) {
        earliestByChapter[key] = obs;
      }
    } else {
      unnumbered.add(obs);
    }
  }

  final deduped = <DatedChapterObservation>[
    ...earliestByChapter.values,
    ...unnumbered,
  ]..sort((a, b) => a.publishedAt.compareTo(b.publishedAt));

  if (deduped.length < 2) return null;

  // 3. Collapse same-day / mass-upload bursts (< 18h apart) into one release
  // event, preserving the highest chapter number in that drop.
  final events = <DatedChapterObservation>[];
  for (final obs in deduped) {
    if (events.isEmpty) {
      events.add(obs);
      continue;
    }
    final prev = events.last;
    if (obs.publishedAt.difference(prev.publishedAt).inHours < 18) {
      final bestChapter =
          (obs.chapterNumber != null &&
                  (prev.chapterNumber == null ||
                      obs.chapterNumber! > prev.chapterNumber!))
              ? obs.chapterNumber
              : prev.chapterNumber;
      events[events.length - 1] = DatedChapterObservation(
        publishedAt: obs.publishedAt,
        chapterNumber: bestChapter,
      );
    } else {
      events.add(obs);
    }
  }
  if (events.length < 2) return null;

  // Focus on the most recent 12 distinct release events so ancient schedule
  // changes (e.g. a manga that moved from weekly to monthly 3 years ago) don't
  // distort the current cadence.
  final recent = events.length > 12 ? events.sublist(events.length - 12) : events;

  // 4. Compute consecutive release gaps in days.
  final rawGaps = <double>[];
  for (var i = 1; i < recent.length; i++) {
    final hours = recent[i].publishedAt.difference(recent[i - 1].publishedAt).inHours;
    if (hours >= 18) {
      rawGaps.add(hours / 24.0);
    }
  }
  if (rawGaps.isEmpty) return null;

  double medianOf(List<double> values) {
    final sorted = List<double>.of(values)..sort();
    final mid = sorted.length ~/ 2;
    if (sorted.length.isOdd) return sorted[mid];
    return (sorted[mid - 1] + sorted[mid]) / 2.0;
  }

  final initialMedian = medianOf(rawGaps);

  // 5. Reject extreme hiatus outliers when we have enough samples.
  var filteredGaps = rawGaps;
  if (rawGaps.length >= 4) {
    final cap = max(initialMedian * 3.0, 45.0);
    final trimmed = [
      for (final g in rawGaps)
        if (g <= cap) g,
    ];
    if (trimmed.length >= 2) {
      filteredGaps = trimmed;
    }
  }

  final medianDays = medianOf(filteredGaps);
  final deviations = [for (final g in filteredGaps) (g - medianDays).abs()];
  final mad = medianOf(deviations);

  // Clamp to supported recurring publication cadences (2..45 days).
  if (medianDays > 60.0) return null;
  var cadenceDays = medianDays.round().clamp(2, 45);

  // Gently snap regular near-standard publication cycles.
  if (cadenceDays >= 6 && cadenceDays <= 8 && mad <= 2.5) {
    cadenceDays = 7;
  } else if (cadenceDays >= 13 && cadenceDays <= 15 && mad <= 3.0) {
    cadenceDays = 14;
  } else if (cadenceDays >= 27 && cadenceDays <= 32 && mad <= 4.0) {
    cadenceDays = 30;
  }

  // 6. Detect dormant / hiatus titles.
  final latestEvent = recent.last;
  final lastDay = DateTime(
    latestEvent.publishedAt.year,
    latestEvent.publishedAt.month,
    latestEvent.publishedAt.day,
  );
  final daysSinceLast = today.difference(lastDay).inDays;
  final dormantThreshold = max(cadenceDays * 4, 60);
  if (daysSinceLast > dormantThreshold) {
    return null;
  }

  // 7. Detect consistent weekday anchoring (e.g. Sunday Shonen Jump drops or
  // Tuesday webtoons) across the last up to 6 releases.
  int? preferredWeekday;
  if (cadenceDays == 7 || cadenceDays == 14 || cadenceDays == 21 || cadenceDays == 28) {
    final tail = recent.length > 6 ? recent.sublist(recent.length - 6) : recent;
    final counts = <int, int>{};
    for (final e in tail) {
      final wd = e.publishedAt.weekday;
      counts[wd] = (counts[wd] ?? 0) + 1;
    }
    final top = counts.entries.reduce((a, b) => a.value >= b.value ? a : b);
    if (top.value / tail.length >= 0.6) {
      preferredWeekday = top.key;
    }
  }

  // 8. Compute next upcoming release date (anchored to weekday when consistent).
  var nextDate = lastDay.add(Duration(days: cadenceDays));
  if (preferredWeekday != null) {
    nextDate = _snapToNearestWeekday(nextDate, preferredWeekday, maxShiftDays: 2);
  }
  var advancedSteps = 0;
  while (nextDate.isBefore(today) && advancedSteps < 4) {
    nextDate = nextDate.add(Duration(days: cadenceDays));
    if (preferredWeekday != null) {
      nextDate =
          _snapToNearestWeekday(nextDate, preferredWeekday, maxShiftDays: 2);
    }
    advancedSteps++;
  }
  if (nextDate.isBefore(today)) return null;

  // 9. Predict next chapter number when numeric chapter data is available.
  double? predictedChapter;
  double? maxChapter;
  for (final e in recent) {
    final c = e.chapterNumber;
    if (c != null && c > 0 && (maxChapter == null || c > maxChapter)) {
      maxChapter = c;
    }
  }
  if (maxChapter != null && maxChapter > 0) {
    predictedChapter = maxChapter.floorToDouble() + 1 + advancedSteps;
  }

  // 10. Compute confidence tier.
  final ReleasePredictionConfidence confidence;
  if (recent.length >= 4 &&
      mad <= max(1.5, cadenceDays * 0.35) &&
      daysSinceLast <= cadenceDays * 2) {
    confidence = ReleasePredictionConfidence.high;
  } else if (recent.length >= 3 && daysSinceLast <= cadenceDays * 3) {
    confidence = ReleasePredictionConfidence.medium;
  } else {
    confidence = ReleasePredictionConfidence.low;
  }

  return UpcomingReleasePrediction(
    bookmarkKey: bookmarkKey,
    nextReleaseDate: nextDate,
    cadenceDays: cadenceDays,
    confidence: confidence,
    source: source,
    lastReleaseDate: lastDay,
    predictedChapter: predictedChapter,
    preferredWeekday: preferredWeekday,
    isRecurring: true,
    mangaUpdatesSeriesId: mangaUpdatesSeriesId,
    fetchedAtMs: fetchedAtMs,
  );
}

DateTime _snapToNearestWeekday(
  DateTime date,
  int targetWeekday, {
  required int maxShiftDays,
}) {
  var diff = targetWeekday - date.weekday;
  if (diff > 3) diff -= 7;
  if (diff < -3) diff += 7;
  if (diff.abs() <= maxShiftDays) {
    return date.add(Duration(days: diff));
  }
  return date;
}

/// Projects all predicted release occurrences landing inside [year]/[month],
/// including recurring weekly/biweekly/monthly occurrences for future dates.
Map<DateTime, List<ScheduledReleaseOccurrence>> projectUpcomingForMonth({
  required List<Bookmark> bookmarks,
  required Map<String, UpcomingReleasePrediction> predictionsByKey,
  required int year,
  required int month,
}) {
  final monthStart = DateTime(year, month, 1);
  final monthEnd = DateTime(year, month + 1, 0);
  final out = <DateTime, List<ScheduledReleaseOccurrence>>{};

  for (final bm in bookmarks) {
    final pred = predictionsByKey[bm.key];
    if (pred == null) continue;
    final anchor = DateTime(
      pred.nextReleaseDate.year,
      pred.nextReleaseDate.month,
      pred.nextReleaseDate.day,
    );

    if (!pred.isRecurring || pred.cadenceDays < 2) {
      if (!anchor.isBefore(monthStart) && !anchor.isAfter(monthEnd)) {
        out.putIfAbsent(anchor, () => <ScheduledReleaseOccurrence>[]).add(
              ScheduledReleaseOccurrence(
                day: anchor,
                bookmark: bm,
                prediction: pred,
                estimatedChapter: pred.predictedChapter,
              ),
            );
      }
      continue;
    }

    if (anchor.isAfter(monthEnd)) continue;

    // Fast-forward from anchor to the first occurrence on or after monthStart.
    var step = 0;
    if (anchor.isBefore(monthStart)) {
      final diffDays = monthStart.difference(anchor).inDays;
      step = (diffDays + pred.cadenceDays - 1) ~/ pred.cadenceDays;
    }

    var safety = 0;
    while (safety++ < 20) {
      var occ = anchor.add(Duration(days: step * pred.cadenceDays));
      if (pred.preferredWeekday != null) {
        occ = _snapToNearestWeekday(
          occ,
          pred.preferredWeekday!,
          maxShiftDays: 2,
        );
      }
      if (occ.isAfter(monthEnd)) break;
      if (!occ.isBefore(monthStart)) {
        final estChapter = pred.predictedChapter != null
            ? pred.predictedChapter! + step
            : null;
        out.putIfAbsent(occ, () => <ScheduledReleaseOccurrence>[]).add(
              ScheduledReleaseOccurrence(
                day: occ,
                bookmark: bm,
                prediction: pred,
                estimatedChapter: estChapter,
              ),
            );
      }
      step++;
    }
  }

  for (final list in out.values) {
    list.sort((a, b) {
      final conf = a.prediction.confidence.index
          .compareTo(b.prediction.confidence.index);
      if (conf != 0) return conf;
      return a.bookmark.title
          .toLowerCase()
          .compareTo(b.bookmark.title.toLowerCase());
    });
  }
  return out;
}

class _CachedMuEntry {
  const _CachedMuEntry({
    required this.fetchedAtMs,
    this.seriesId,
    this.excluded = false,
    this.prediction,
  });

  final int fetchedAtMs;
  final int? seriesId;
  final bool excluded;
  final UpcomingReleasePrediction? prediction;

  Map<String, dynamic> toJson() => {
        'fetchedAtMs': fetchedAtMs,
        if (seriesId != null) 'seriesId': seriesId,
        if (excluded) 'excluded': true,
        if (prediction != null) 'prediction': prediction!.toJson(),
      };

  static _CachedMuEntry? fromJson(Map<String, dynamic> json) {
    final fetchedAtMs = (json['fetchedAtMs'] as num?)?.toInt() ?? 0;
    if (fetchedAtMs <= 0) return null;
    final rawPred = json['prediction'];
    return _CachedMuEntry(
      fetchedAtMs: fetchedAtMs,
      seriesId: (json['seriesId'] as num?)?.toInt(),
      excluded: json['excluded'] == true,
      prediction: rawPred is Map
          ? UpcomingReleasePrediction.fromJson(
              Map<String, dynamic>.from(rawPred),
            )
          : null,
    );
  }
}

/// Coordinates local SQLite chapter-history predictions, Smart Update cadence
/// fallbacks, and zero-auth MangaUpdates API v1 release schedule syncs with a
/// 24-hour local cache.
class UpcomingReleaseService extends ChangeNotifier {
  UpcomingReleaseService({
    MangaUpdatesApiClient? mangaUpdatesClient,
    ChapterStore? chapterStore,
    MangaMetadataService? metadataService,
    SharedPreferences? prefs,
  })  : _muClientOverride = mangaUpdatesClient,
        _chapterStore = chapterStore ?? ChapterStore(),
        _metadataOverride = metadataService,
        _prefsOverride = prefs;

  static final UpcomingReleaseService instance = UpcomingReleaseService();

  static const String cacheStorageKey = 'koma_upcoming_mu_cache_v1';
  static const Duration cacheTtl = Duration(hours: 24);
  static const int maxApiTitlesPerSync = 20;

  final MangaUpdatesApiClient? _muClientOverride;
  final ChapterStore _chapterStore;
  final MangaMetadataService? _metadataOverride;
  final SharedPreferences? _prefsOverride;

  MangaUpdatesApiClient get _mu =>
      _muClientOverride ?? MangaUpdatesApiClient.shared;
  MangaMetadataService get _metadata =>
      _metadataOverride ?? MangaMetadataService.instance;

  bool get _canQueryNetwork =>
      !Platform.environment.containsKey('FLUTTER_TEST') ||
      _muClientOverride != null;

  SharedPreferences? _prefs;
  bool _cacheLoaded = false;
  bool _syncing = false;
  int _syncedCount = 0;
  int _syncTotal = 0;
  String? _lastError;

  final Map<String, _CachedMuEntry> _muCache = {};
  final Map<String, UpcomingReleasePrediction> _localPredictions = {};

  bool get syncing => _syncing;
  int get syncedCount => _syncedCount;
  int get syncTotal => _syncTotal;
  String? get lastError => _lastError;

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  Future<void> loadCache() async {
    if (_cacheLoaded) return;
    _cacheLoaded = true;
    try {
      final prefs = await _ensurePrefs();
      final raw = prefs.getString(cacheStorageKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        if (entry.value is! Map) continue;
        final parsed = _CachedMuEntry.fromJson(
          Map<String, dynamic>.from(entry.value as Map),
        );
        if (parsed != null) {
          _muCache[entry.key.toString()] = parsed;
        }
      }
    } catch (_) {}
  }

  Future<void> _persistCache() async {
    try {
      final prefs = await _ensurePrefs();
      // Keep bounded to 250 newest cached titles.
      if (_muCache.length > 250) {
        final entries = _muCache.entries.toList()
          ..sort((a, b) => b.value.fetchedAtMs.compareTo(a.value.fetchedAtMs));
        _muCache
          ..clear()
          ..addEntries(entries.take(250));
      }
      final encoded = {
        for (final entry in _muCache.entries) entry.key: entry.value.toJson(),
      };
      await prefs.setString(cacheStorageKey, jsonEncode(encoded));
    } catch (_) {}
  }

  /// Hydrates local SQLite chapter-history predictions (0ms offline) for all
  /// eligible bookmarks.
  Future<void> hydrateLocalHistory(
    List<Bookmark> bookmarks, {
    DateTime? now,
  }) async {
    await loadCache();
    final ref = now ?? DateTime.now();
    final eligibleKeys = <String>[
      for (final bm in bookmarks)
        if (isBookmarkEligibleForUpcoming(
          bm,
          metadata: _cachedMetaFor(bm),
        ))
          bm.key,
    ];
    if (eligibleKeys.isEmpty) {
      if (_localPredictions.isNotEmpty) {
        _localPredictions.clear();
        notifyListeners();
      }
      return;
    }

    Map<String, List<ChapterRecord>> byKey;
    try {
      byKey = await _chapterStore.forBookmarks(eligibleKeys);
    } catch (_) {
      byKey = const {};
    }

    var changed = false;
    for (final key in eligibleKeys) {
      final records = byKey[key];
      if (records == null || records.length < 2) continue;
      final observations = <DatedChapterObservation>[
        for (final r in records)
          if (r.dateUploadMs > 0)
            DatedChapterObservation(
              publishedAt: DateTime.fromMillisecondsSinceEpoch(r.dateUploadMs),
              chapterNumber: r.number > 0 ? r.number : null,
            ),
      ];
      final pred = estimateUpcomingFromObservations(
        bookmarkKey: key,
        observations: observations,
        source: ReleasePredictionSource.localChapters,
        now: ref,
      );
      if (pred != null) {
        _localPredictions[key] = pred;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// Merges the best available hardened prediction per eligible bookmark:
  /// 1. Cached MangaUpdates API v1 prediction (highest authority; also prunes
  ///    titles MangaUpdates reports as completed/hiatus).
  /// 2. Local SQLite `ChapterStore` release cadence.
  /// 3. Non-backoff `UpdateSettingsStore.nextDueByKey` fallback (only when
  ///    `consecutiveMisses == 0` so hiatus backoff timers never appear).
  Map<String, UpcomingReleasePrediction> resolvePredictions(
    List<Bookmark> bookmarks, {
    UpdateSettingsStore? settingsStore,
    DateTime? now,
  }) {
    final ref = (now ?? DateTime.now()).toLocal();
    final today = DateTime(ref.year, ref.month, ref.day);
    final out = <String, UpcomingReleasePrediction>{};

    for (final bm in bookmarks) {
      final meta = _cachedMetaFor(bm);
      final cachedMu = _muCache[bm.key];
      if (cachedMu != null && cachedMu.excluded) {
        continue;
      }
      if (!isBookmarkEligibleForUpcoming(bm, metadata: meta)) {
        continue;
      }

      if (cachedMu?.prediction != null) {
        final adjusted = _refreshPredictionAnchor(cachedMu!.prediction!, today);
        if (adjusted != null) {
          out[bm.key] = adjusted;
          continue;
        }
      }

      final localPred = _localPredictions[bm.key];
      if (localPred != null) {
        final adjusted = _refreshPredictionAnchor(localPred, today);
        if (adjusted != null) {
          out[bm.key] = adjusted;
          continue;
        }
      }

      // Safe fallback to UpdateSettingsStore.nextDueByKey ONLY when the title
      // is not in hiatus backoff (`consecutiveMisses == 0`).
      final settings = settingsStore;
      if (settings != null && settings.consecutiveMissesFor(bm.key) == 0) {
        final due = settings.nextDueByKey[bm.key];
        if (due != null) {
          final localDue = due.toLocal();
          final dueDay = DateTime(localDue.year, localDue.month, localDue.day);
          // Reject stale overdue dates (> 14 days old) and far-future noise.
          if (!dueDay.isBefore(today.subtract(const Duration(days: 14))) &&
              !dueDay.isAfter(today.add(const Duration(days: 60)))) {
            out[bm.key] = UpcomingReleasePrediction(
              bookmarkKey: bm.key,
              nextReleaseDate: dueDay,
              cadenceDays: 0,
              confidence: ReleasePredictionConfidence.low,
              source: ReleasePredictionSource.updateCadence,
              isRecurring: false,
            );
          }
        }
      }
    }
    return out;
  }

  /// Syncs authoritative release history from MangaUpdates API v1 for eligible
  /// ongoing bookmarks whose cache is missing or expired (or all when [force]
  /// is true). Uses linked [linkedSeriesIdsByKey] when present to skip search.
  Future<void> syncFromMangaUpdates(
    List<Bookmark> bookmarks, {
    Map<String, int> linkedSeriesIdsByKey = const {},
    bool force = false,
    DateTime? now,
  }) async {
    if (!_canQueryNetwork || _syncing) return;
    await loadCache();
    final ref = now ?? DateTime.now();
    final nowMs = ref.millisecondsSinceEpoch;

    final targets = <Bookmark>[];
    for (final bm in bookmarks) {
      if (!isBookmarkEligibleForUpcoming(bm, metadata: _cachedMetaFor(bm))) {
        continue;
      }
      if (!force) {
        final cached = _muCache[bm.key];
        if (cached != null &&
            (nowMs - cached.fetchedAtMs) < cacheTtl.inMilliseconds) {
          continue;
        }
      }
      targets.add(bm);
      if (targets.length >= maxApiTitlesPerSync) break;
    }

    if (targets.isEmpty) return;

    _syncing = true;
    _syncedCount = 0;
    _syncTotal = targets.length;
    _lastError = null;
    notifyListeners();

    var anyFailed = false;
    var anySucceeded = false;

    try {
      for (final bm in targets) {
        try {
          var seriesId = linkedSeriesIdsByKey[bm.key] ??
              _muCache[bm.key]?.seriesId;
          if (seriesId == null || seriesId <= 0) {
            final meta = _cachedMetaFor(bm);
            final altTitles = <String>[
              if (meta != null && meta.titleEnglish.isNotEmpty)
                meta.titleEnglish,
              if (meta != null && meta.titleRomaji.isNotEmpty) meta.titleRomaji,
              if (meta != null) ...meta.synonyms.take(2),
            ];
            seriesId = await _mu.resolveSeriesId(
              title: bm.title,
              altTitles: altTitles,
              allowAdult: true,
            );
          }
          if (seriesId == null || seriesId <= 0) {
            _muCache[bm.key] = _CachedMuEntry(fetchedAtMs: nowMs);
            anySucceeded = true;
            continue;
          }

          final seriesStatus = await _mu.fetchSeriesStatus(seriesId);
          if (!isBookmarkEligibleForUpcoming(
            bm,
            metadata: _cachedMetaFor(bm),
            remoteCompleted: seriesStatus.completed,
            remoteStatus: seriesStatus.status,
          )) {
            _muCache[bm.key] = _CachedMuEntry(
              fetchedAtMs: nowMs,
              seriesId: seriesId,
              excluded: true,
            );
            anySucceeded = true;
            continue;
          }

          final releases = await _mu.fetchSeriesReleases(seriesId, perPage: 15);
          final observations = <DatedChapterObservation>[
            for (final rel in releases)
              DatedChapterObservation(
                publishedAt: rel.releaseDate,
                chapterNumber: rel.chapterNumber,
              ),
          ];
          final pred = estimateUpcomingFromObservations(
            bookmarkKey: bm.key,
            observations: observations,
            source: ReleasePredictionSource.mangaUpdates,
            now: ref,
            mangaUpdatesSeriesId: seriesId,
            fetchedAtMs: nowMs,
          );
          _muCache[bm.key] = _CachedMuEntry(
            fetchedAtMs: nowMs,
            seriesId: seriesId,
            prediction: pred,
          );
          anySucceeded = true;
        } on MangaUpdatesRateLimitException {
          anyFailed = true;
          _lastError = 'MangaUpdates rate limit reached — try again shortly.';
          break;
        } catch (_) {
          anyFailed = true;
        } finally {
          _syncedCount++;
          notifyListeners();
        }
      }
      if (anyFailed && !anySucceeded && _lastError == null) {
        _lastError = 'Could not reach MangaUpdates right now.';
      }
      await _persistCache();
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  UnifiedMangaMetadata? _cachedMetaFor(Bookmark bm) {
    if (bm.sourceId.isEmpty || bm.sourceKey.isEmpty) return null;
    final direct = _metadata.getCached(bm.sourceId, bm.sourceKey);
    if (direct != null) return direct;
    return _metadata.getCachedForEntry(
      SourceEntry(
        sourceId: bm.sourceId,
        key: bm.sourceKey,
        title: bm.title,
        coverUrl: bm.coverUrl,
      ),
    );
  }

  UpcomingReleasePrediction? _refreshPredictionAnchor(
    UpcomingReleasePrediction pred,
    DateTime today,
  ) {
    if (!pred.isRecurring || pred.cadenceDays < 2) {
      return pred;
    }
    var next = pred.nextReleaseDate;
    var steps = 0;
    while (next.isBefore(today) && steps < 4) {
      next = next.add(Duration(days: pred.cadenceDays));
      if (pred.preferredWeekday != null) {
        next = _snapToNearestWeekday(
          next,
          pred.preferredWeekday!,
          maxShiftDays: 2,
        );
      }
      steps++;
    }
    if (next.isBefore(today)) return null;
    if (steps == 0) return pred;
    return UpcomingReleasePrediction(
      bookmarkKey: pred.bookmarkKey,
      nextReleaseDate: next,
      cadenceDays: pred.cadenceDays,
      confidence: pred.confidence,
      source: pred.source,
      lastReleaseDate: pred.lastReleaseDate,
      predictedChapter: pred.predictedChapter != null
          ? pred.predictedChapter! + steps
          : null,
      preferredWeekday: pred.preferredWeekday,
      isRecurring: pred.isRecurring,
      mangaUpdatesSeriesId: pred.mangaUpdatesSeriesId,
      fetchedAtMs: pred.fetchedAtMs,
    );
  }

  @visibleForTesting
  void clearForTesting() {
    _muCache.clear();
    _localPredictions.clear();
    _cacheLoaded = false;
    _syncing = false;
    _syncedCount = 0;
    _syncTotal = 0;
    _lastError = null;
  }
}
