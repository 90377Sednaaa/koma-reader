/// Pure rules behind the chapter list's Filter / Sort / Display controls.
///
/// Kept free of Flutter imports so every rule (the title extraction, the
/// display labels, the scanlation-origin keys) can be driven by plain
/// Dart tests instead of a widget test.
library;

import '../services/chapter_number.dart';
import 'chapter.dart';

/// How a chapter row spells itself.
enum ChapterDisplayMode {
  /// `Ch. 12 - The Final Battle` - the source's own chapter name.
  sourceTitle,

  /// `Chapter 12` - the bare chapter number, without the source title.
  chapterNumber,
}

/// Origin key of an official release.
const String kOfficialOrigin = 'official';

/// Origin key of an unofficial (fan) scanlation.
const String kUnofficialOrigin = 'unofficial';

/// Prefix for origin keys that name a scanlation group.
const String kGroupOriginPrefix = 'group:';

/// Matches a leading `Chapter 12` / `Ch. 12` style prefix.
///
/// The number is `\d+(?:\.\d+)?` on purpose. A greedy `[\d.]+` lets the
/// regex engine backtrack inside a decimal - `Ch. 12.2` gives the `.` to
/// the separator class and leaves `2` behind, which then rendered as the
/// chapter's "unique title" (`Ch. 12.2 - 2`).
final RegExp _chapterPrefix = RegExp(
  r'^(?:chapter|ch\.?)\s*\d+(?:\.\d+)?\s*(?:[:\-\u2014]|\.\s)\s*',
  caseSensitive: false,
);

/// Matches a leading volume prefix (with optional `Chapter 0` noise such as
/// `Vol. 3 Chapter 0: Volume 3` or `Vol. 3 - Title`).
final RegExp _volumeReleasePrefix = RegExp(
  r'^(?:vol(?:ume)?\.?\s*[:#\-]?\s*\d+(?:\.\d+)?)\s*(?:(?:ch(?:apter)?\.?\s*0(?:\.0+)?)\s*)?(?:[:\-\u2014]|\.\s)?\s*',
  caseSensitive: false,
);

/// Matches any letter, in any script.
final RegExp _letter = RegExp(r'[^\W\d_]', unicode: true);

final RegExp _nonAlphanumeric = RegExp(r'[^a-z0-9]');

/// Lowercase, digits only - the comparison form of a label.
String _normalize(String value) =>
    value.toLowerCase().replaceAll(_nonAlphanumeric, '');

/// The chapter's own title, minus the redundant `Ch. 12` prefix.
///
/// Returns null when the source title carries no information beyond the
/// chapter number - `Chapter 12`, `Ch. 12.2` and `Ch. 12.2 - 2` all mean
/// "the number again", not a title.
String? uniqueChapterTitle(Chapter chapter) {
  final raw = chapter.title?.trim();
  if (raw == null || raw.isEmpty) return null;

  if (chapter.isVolumeRelease) {
    final vol = chapter.volumeNumber!;
    final normVol = _normalize(Chapter.formatNumber(vol));
    var cleaned = raw.replaceFirst(_volumeReleasePrefix, '').trim();
    if (cleaned.isEmpty) return null;
    if (!_letter.hasMatch(cleaned)) return null;
    final normCleaned = _normalize(cleaned);
    if (normCleaned.isEmpty ||
        normCleaned == 'vol$normVol' ||
        normCleaned == 'volume$normVol' ||
        normCleaned == 'vol${normVol}chapter0' ||
        normCleaned == 'vol${normVol}ch0') {
      return null;
    }
    return cleaned;
  }

  final cleaned = raw.replaceFirst(_chapterPrefix, '').trim();
  if (cleaned.isEmpty) return null;

  // A leftover without a single letter is the number echoing itself
  // (`Ch. 12.2 - 2`), never a title.
  if (!_letter.hasMatch(cleaned)) return null;

  final normCleaned = _normalize(cleaned);
  final normLabel = _normalize(chapter.label);
  if (normCleaned.isEmpty || normCleaned == normLabel) return null;

  // `Chapter 12` / `Ch 12` for a chapter numbered 12 - the number again.
  final normNumber = _normalize(Chapter.formatNumber(chapter.number));
  if (normNumber.isNotEmpty &&
      (normCleaned == 'chapter$normNumber' || normCleaned == 'ch$normNumber')) {
    return null;
  }

  return cleaned;
}

/// The label a chapter row shows under [mode].
String chapterRowLabel(Chapter chapter, ChapterDisplayMode mode) {
  if (mode == ChapterDisplayMode.chapterNumber) {
    if (chapter.number > 0) {
      return 'Chapter ${Chapter.formatNumber(chapter.number)}';
    }
    if (chapter.isVolumeRelease) {
      return 'Volume ${Chapter.formatNumber(chapter.volumeNumber!)}';
    }
    final title = chapter.title?.trim();
    if (title != null &&
        title.isNotEmpty &&
        tryChapterNumberFromName(title) == 0.0) {
      return 'Chapter 0';
    }
    if (title != null && title.isNotEmpty) return title;
    return chapter.label;
  }
  final unique = uniqueChapterTitle(chapter);
  return unique == null ? chapter.label : '${chapter.label} - $unique';
}

/// The origin key of [chapter], or null when the source reports neither a
/// release type nor a scanlation group.
///
/// `official` / `unofficial` cover sources that flag the release type;
/// `group:<name>` covers a named scanlation group, which is what Mihon
/// extensions report through their `scanlator` field. Some extensions do
/// not set the release-type flag and instead spell it in `scanlator`
/// ("Official", "official", "Unofficial", ...) - those fold into the
/// canonical keys so one release type can never appear twice in the
/// Scanlator picker.
final RegExp _collapseSpaces = RegExp(r'\s+');

String? chapterOriginKey(Chapter chapter) {
  final official = chapter.official;
  if (official == true) return kOfficialOrigin;
  if (official == false) return kUnofficialOrigin;
  final rawGroup = chapter.scanlator?.trim();
  if (rawGroup == null || rawGroup.isEmpty) return null;
  final group = rawGroup.replaceAll(_collapseSpaces, ' ');
  final lower = group.toLowerCase();
  if (lower == 'official') return kOfficialOrigin;
  if (lower == 'unofficial') return kUnofficialOrigin;
  return '$kGroupOriginPrefix$group';
}

/// The badge shown next to a chapter's publish date.
///
/// `Official` / `Unofficial` when the source flags the release type, the
/// scanlation group's name when only that is known, and null when the
/// source says nothing about the origin. Derived from
/// [chapterOriginKey] so the label and the filter key can never disagree.
String? chapterOriginLabel(Chapter chapter) {
  final key = chapterOriginKey(chapter);
  return key == null ? null : chapterOriginTitle(key);
}

/// True for an official release, false for a fan scanlation and null for
/// a named group (or no origin at all).
bool? chapterOriginIsOfficial(String? key) => key == kOfficialOrigin
    ? true
    : key == kUnofficialOrigin
        ? false
        : null;

/// Human label for an origin key.
String chapterOriginTitle(String key) => key.startsWith(kGroupOriginPrefix)
    ? key.substring(kGroupOriginPrefix.length)
    : key == kOfficialOrigin
        ? 'Official'
        : 'Unofficial';

/// Every origin present in [chapters], official/unofficial first and the
/// scanlation groups after them, each in a stable order.
///
/// Group names dedupe case-insensitively: "Asura" and "asura" are the same
/// publisher, and the picker must not grow two rows for it.
List<String> chapterOriginKeys(Iterable<Chapter> chapters) {
  final groups = <String>[];
  final seenGroups = <String>{};
  var official = false;
  var unofficial = false;
  for (final chapter in chapters) {
    final key = chapterOriginKey(chapter);
    if (key == null) continue;
    if (key == kOfficialOrigin) {
      official = true;
    } else if (key == kUnofficialOrigin) {
      unofficial = true;
    } else if (seenGroups.add(key.toLowerCase())) {
      groups.add(key);
    }
  }
  return [
    if (official) kOfficialOrigin,
    if (unofficial) kUnofficialOrigin,
    ...groups,
  ];
}

/// Whether [key] is present in [hiddenOrigins] (case-insensitive for named
/// scanlation groups so `group:Asura` and `group:asura` match identically).
bool isOriginHidden(String key, Set<String> hiddenOrigins) {
  if (hiddenOrigins.isEmpty) return false;
  if (hiddenOrigins.contains(key)) return true;
  final lower = key.toLowerCase();
  for (final hidden in hiddenOrigins) {
    if (hidden.toLowerCase() == lower) return true;
  }
  return false;
}

/// Chapter count per canonical origin key, matching [chapterOriginKeys]'s
/// case-insensitive group deduplication.
Map<String, int> chapterOriginCounts(Iterable<Chapter> chapters) {
  final canonicalByLower = <String, String>{};
  final counts = <String, int>{};
  for (final chapter in chapters) {
    final key = chapterOriginKey(chapter);
    if (key == null) continue;
    final lower = key.toLowerCase();
    final canonical = canonicalByLower.putIfAbsent(lower, () => key);
    counts[canonical] = (counts[canonical] ?? 0) + 1;
  }
  return counts;
}

/// Whether [chapter] survives the origin filter.
///
/// Chapters the source does not classify (no key) always survive - a filter
/// may only hide what the source actually told us.
bool chapterPassesOriginFilter(Chapter chapter, Set<String> hiddenOrigins) {
  if (hiddenOrigins.isEmpty) return true;
  final key = chapterOriginKey(chapter);
  if (key == null) return true;
  return !isOriginHidden(key, hiddenOrigins);
}

/// Filters [chapters] for reading & reader navigation.
///
/// Applies release-origin filtering ([hiddenOrigins]) and optionally
/// [downloadedOnly]. Intentionally never strips read chapters so readers can
/// always step back to previous chapters.
List<Chapter> filterChaptersForReading(
  List<Chapter> chapters, {
  Set<String> hiddenOrigins = const <String>{},
  bool downloadedOnly = false,
  bool Function(Chapter)? isDownloaded,
}) {
  if (hiddenOrigins.isEmpty && !downloadedOnly) {
    return chapters;
  }
  return [
    for (final chapter in chapters)
      if (chapterPassesOriginFilter(chapter, hiddenOrigins) &&
          (!downloadedOnly || (isDownloaded?.call(chapter) ?? false)))
        chapter,
  ];
}

/// Distinct volume numbers present across [chapters], sorted ascending.
List<double> chapterVolumeNumbers(Iterable<Chapter> chapters) {
  final seen = <double>{};
  for (final chapter in chapters) {
    final vol = chapter.volumeNumber;
    if (vol != null) seen.add(vol);
  }
  final sorted = seen.toList()..sort();
  return sorted;
}

/// Groups chapters by their parsed volume number in ascending volume order.
Map<double, List<Chapter>> chaptersByVolume(Iterable<Chapter> chapters) {
  final buckets = <double, List<Chapter>>{};
  for (final chapter in chapters) {
    final vol = chapter.volumeNumber;
    if (vol == null) continue;
    buckets.putIfAbsent(vol, () => <Chapter>[]).add(chapter);
  }
  final sortedKeys = buckets.keys.toList()..sort();
  return {
    for (final k in sortedKeys) k: buckets[k]!,
  };
}

/// Whether [chapter] survives the active volume filter in [options].
bool chapterPassesVolumeFilter(Chapter chapter, ChapterViewOptions options) {
  final selectedVol = options.selectedVolume;
  if (selectedVol != null) {
    return chapter.volumeNumber == selectedVol;
  }
  if (options.volumesOnly) {
    return chapter.volumeNumber != null;
  }
  return true;
}

/// Filters [chapters] for the Detail screen chapter list & bulk actions.
///
/// Composes [ChapterViewOptions.unreadOnly], [ChapterViewOptions.downloadedOnly],
/// [ChapterViewOptions.bookmarkedOnly], [ChapterViewOptions.hiddenOrigins],
/// and volume filters ([ChapterViewOptions.selectedVolume] /
/// [ChapterViewOptions.volumesOnly]).
List<Chapter> filterChaptersForView(
  List<Chapter> chapters,
  ChapterViewOptions options, {
  bool Function(Chapter)? isRead,
  bool Function(Chapter)? isDownloaded,
  bool Function(Chapter)? isBookmarked,
}) {
  if (!options.unreadOnly &&
      !options.downloadedOnly &&
      !options.bookmarkedOnly &&
      !options.volumesOnly &&
      options.selectedVolume == null &&
      options.hiddenOrigins.isEmpty) {
    return chapters;
  }
  return [
    for (final chapter in chapters)
      if ((!options.unreadOnly || !(isRead?.call(chapter) ?? false)) &&
          (!options.downloadedOnly || (isDownloaded?.call(chapter) ?? false)) &&
          (!options.bookmarkedOnly || (isBookmarked?.call(chapter) ?? false)) &&
          chapterPassesVolumeFilter(chapter, options) &&
          chapterPassesOriginFilter(chapter, options.hiddenOrigins))
        chapter,
  ];
}

/// Resolves the best resume index inside [filteredChapters], respecting a
/// pinned chapter over the last-read chapter.
///
/// If the target chapter ID was hidden by a release-origin or download filter
/// (still present in [allChapters] but absent from [filteredChapters]), this
/// matches the chapter in [filteredChapters] with the closest chapter number
/// so switching from Official to Unofficial keeps the reader at the same point
/// in the story.
int resolveFilteredResumeIndex({
  required List<Chapter> filteredChapters,
  required List<Chapter> allChapters,
  required String pinnedChapterId,
  int pinnedChapterIndex = 0,
  required String lastChapterId,
  int lastChapterIndex = 0,
}) {
  if (filteredChapters.isEmpty) return 0;

  int? resolveOne(String targetId, int hint) {
    if (targetId.isEmpty) return null;
    final exact = filteredChapters.indexWhere((c) => c.id == targetId);
    if (exact >= 0) return exact;

    final inAll = allChapters.indexWhere((c) => c.id == targetId);
    if (inAll >= 0) {
      final targetNumber = allChapters[inAll].number;
      var bestIdx = 0;
      var bestDiff = (filteredChapters[0].number - targetNumber).abs();
      for (var i = 1; i < filteredChapters.length; i++) {
        final diff = (filteredChapters[i].number - targetNumber).abs();
        if (diff < bestDiff) {
          bestDiff = diff;
          bestIdx = i;
        }
      }
      return bestIdx;
    }

    if (hint >= 0 && hint < filteredChapters.length) return hint;
    return null;
  }

  return resolveOne(pinnedChapterId, pinnedChapterIndex) ??
      resolveOne(lastChapterId, lastChapterIndex) ??
      0;
}

/// Canonical ordered list of origin keys to display in the Scanlator picker
/// and filter summary.
///
/// - When the title's chapters use Official/Unofficial release typing, both
///   [kOfficialOrigin] and [kUnofficialOrigin] appear first so the reader can
///   pre-filter the opposite release type before one lands.
/// - When the title only reports named scanlation groups (standard Mihon
///   extensions), phantom Official/Unofficial rows are NOT injected.
/// - Any stale key still present in [hiddenOrigins] is preserved at the end so
///   an active filter is never hidden from the UI without a way to clear it.
List<String> displayOriginKeys({
  required List<String> originKeys,
  Set<String> hiddenOrigins = const <String>{},
}) {
  final hasOfficialPair = originKeys.any(
    (k) => k == kOfficialOrigin || k == kUnofficialOrigin,
  );
  final result = <String>[];
  final seenLower = <String>{};

  void addUnique(String key) {
    final lower = key.toLowerCase();
    if (seenLower.add(lower)) {
      result.add(key);
    }
  }

  if (hasOfficialPair) {
    addUnique(kOfficialOrigin);
    addUnique(kUnofficialOrigin);
  }
  for (final k in originKeys) {
    if (k == kOfficialOrigin || k == kUnofficialOrigin) continue;
    addUnique(k);
  }
  for (final hidden in hiddenOrigins) {
    if (hidden.trim().isEmpty) continue;
    addUnique(hidden);
  }
  return result;
}

/// Human-readable summary of the active Scanlator / release-origin filter.
String describeOriginFilter({
  required List<String> originKeys,
  required Set<String> hiddenOrigins,
}) {
  final allKeys = displayOriginKeys(
    originKeys: originKeys,
    hiddenOrigins: hiddenOrigins,
  );
  if (allKeys.isEmpty) {
    return 'No scanlator info from this source';
  }
  final isOnlyOfficialPair = allKeys.length == 2 &&
      allKeys.contains(kOfficialOrigin) &&
      allKeys.contains(kUnofficialOrigin);
  if (hiddenOrigins.isEmpty) {
    return isOnlyOfficialPair
        ? 'Showing official and unofficial releases'
        : 'Showing all scanlators';
  }
  final visible = [
    for (final k in allKeys)
      if (!isOriginHidden(k, hiddenOrigins)) k,
  ];
  if (visible.isEmpty) return 'All origins hidden';
  if (visible.length == 1) {
    return '${chapterOriginTitle(visible.first)} only';
  }
  if (visible.length <= 2) {
    return 'Showing ${visible.map(chapterOriginTitle).join(' & ')}';
  }
  return '${visible.length} of ${allKeys.length} origins shown';
}

/// The chapter list's view options for one title.
///
/// Persisted per title so a reader who always wants "Chapter number" for
/// one title does not have to pick it again on every visit.
class ChapterViewOptions {
  const ChapterViewOptions({
    this.ascending = false,
    this.unreadOnly = false,
    this.downloadedOnly = false,
    this.bookmarkedOnly = false,
    this.volumesOnly = false,
    this.selectedVolume,
    this.displayMode = ChapterDisplayMode.sourceTitle,
    this.hiddenOrigins = const <String>{},
  });

  /// Oldest-first view. False keeps the newest-first default.
  final bool ascending;

  /// Hide chapters already recorded as read.
  final bool unreadOnly;

  /// Hide chapters that are not downloaded yet.
  final bool downloadedOnly;

  /// Hide chapters that are not bookmarked.
  final bool bookmarkedOnly;

  /// Show only chapters belonging to a volume.
  final bool volumesOnly;

  /// When non-null, show only chapters belonging to this volume number.
  final double? selectedVolume;

  /// How a row spells its label.
  final ChapterDisplayMode displayMode;

  /// Origin keys the reader switched off.
  final Set<String> hiddenOrigins;

  /// Whether any filter or sort is deviating from the default view.
  bool get isFiltered =>
      ascending ||
      unreadOnly ||
      downloadedOnly ||
      bookmarkedOnly ||
      volumesOnly ||
      selectedVolume != null ||
      hiddenOrigins.isNotEmpty ||
      displayMode != ChapterDisplayMode.sourceTitle;

  ChapterViewOptions copyWith({
    bool? ascending,
    bool? unreadOnly,
    bool? downloadedOnly,
    bool? bookmarkedOnly,
    bool? volumesOnly,
    double? selectedVolume,
    bool clearSelectedVolume = false,
    ChapterDisplayMode? displayMode,
    Set<String>? hiddenOrigins,
  }) {
    return ChapterViewOptions(
      ascending: ascending ?? this.ascending,
      unreadOnly: unreadOnly ?? this.unreadOnly,
      downloadedOnly: downloadedOnly ?? this.downloadedOnly,
      bookmarkedOnly: bookmarkedOnly ?? this.bookmarkedOnly,
      volumesOnly: volumesOnly ?? this.volumesOnly,
      selectedVolume:
          clearSelectedVolume ? null : (selectedVolume ?? this.selectedVolume),
      displayMode: displayMode ?? this.displayMode,
      hiddenOrigins: hiddenOrigins ?? this.hiddenOrigins,
    );
  }

  Map<String, dynamic> toJson() => {
        'ascending': ascending,
        'unreadOnly': unreadOnly,
        'downloadedOnly': downloadedOnly,
        'bookmarkedOnly': bookmarkedOnly,
        'volumesOnly': volumesOnly,
        if (selectedVolume != null) 'selectedVolume': selectedVolume,
        'displayMode': displayMode.name,
        'hiddenOrigins': hiddenOrigins.toList(),
      };

  factory ChapterViewOptions.fromJson(Map<String, dynamic> json) {
    final rawOrigins = json['hiddenOrigins'];
    final rawVol = json['selectedVolume'];
    return ChapterViewOptions(
      ascending: json['ascending'] == true,
      unreadOnly: json['unreadOnly'] == true,
      downloadedOnly: json['downloadedOnly'] == true,
      bookmarkedOnly: json['bookmarkedOnly'] == true,
      volumesOnly: json['volumesOnly'] == true,
      selectedVolume: rawVol is num ? rawVol.toDouble() : null,
      displayMode: ChapterDisplayMode.values.firstWhere(
        (mode) => mode.name == json['displayMode'],
        orElse: () => ChapterDisplayMode.sourceTitle,
      ),
      hiddenOrigins: {
        for (final v in (rawOrigins is List ? rawOrigins : const <Object>[]))
          if (v != null) v.toString(),
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ChapterViewOptions &&
      other.ascending == ascending &&
      other.unreadOnly == unreadOnly &&
      other.downloadedOnly == downloadedOnly &&
      other.bookmarkedOnly == bookmarkedOnly &&
      other.volumesOnly == volumesOnly &&
      other.selectedVolume == selectedVolume &&
      other.displayMode == displayMode &&
      setEquals(other.hiddenOrigins, hiddenOrigins);

  @override
  int get hashCode => Object.hash(
        ascending,
        unreadOnly,
        downloadedOnly,
        bookmarkedOnly,
        volumesOnly,
        selectedVolume,
        displayMode,
        Object.hashAllUnordered(hiddenOrigins),
      );
}

/// Set equality without importing `foundation` into a pure model.
bool setEquals(Set<String> a, Set<String> b) {
  if (a.length != b.length) return false;
  return a.containsAll(b);
}
