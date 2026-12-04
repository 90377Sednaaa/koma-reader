/// A saved title with the reader's position in it.
///
/// Stored under `users/{uid}/bookmarks/{key}` so progress syncs across
/// devices and works for every title - not just store products.
class Bookmark {
  Bookmark({
    required this.key,
    required this.title,
    this.coverUrl = '',
    this.malId = 0,
    this.mdMangaId = '',
    this.sourceId = '',
    this.sourceKey = '',
    this.lastChapterId = '',
    this.lastChapterLabel = '',
    this.lastChapterIndex = 0,
    this.page = 0,
    this.totalPages = 0,
    this.chapterCount = 0,
    this.completedChapterIds = const [],
    this.pinnedChapterId = '',
    this.pinnedChapterIndex = 0,
    this.status = '',
    this.score100 = 0,
    this.updateStrategy = 0,
    this.categories = const [],
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);

  /// Stable document id: `md<uuid>` when known, else `mal<malId>`.
  final String key;
  final String title;
  final String coverUrl;
  final int malId;
  final String mdMangaId;

  /// Which built-in source owns this title (`'external source'`, `'external source'`)
  /// and its key within that source. Empty for legacy Jikan-only bookmarks.
  final String sourceId;
  final String sourceKey;

  /// Reading position.
  final String lastChapterId;
  final String lastChapterLabel;
  final int lastChapterIndex;
  final int page;
  final int totalPages;

  /// Total chapters the active source reported when the reader last saved.
  /// 0 = unknown (legacy rows); unread badges and the unread sort hide/sink.
  final int chapterCount;

  /// Chapters the reader finished in this title.
  final List<String> completedChapterIds;

  /// Chapters not yet read. Unknown totals (0) report 0 - never a guess.
  int get unreadCount {
    if (chapterCount <= 0) return 0;
    return (chapterCount - completedChapterIds.length).clamp(0, chapterCount);
  }

  /// Chapter the reader pinned as their resume anchor (`''`/`0` when none).
  final String pinnedChapterId;
  final int pinnedChapterIndex;

  /// Reading status: `''` unset, else a TrackerStatus name
  /// (reading/completed/onHold/dropped/planToRead). Unknown decode -> `''`.
  final String status;

  /// Personal rating on a normalized 0–100 scale (`0` = unrated). Displayed
  /// as 0–10 in 0.5 steps (e.g. `85` -> `8.5 / 10`) and sent to AniList via
  /// `scoreRaw` when rating sync is enabled.
  final int score100;

  /// Mihon's per-title update strategy: `0` = always update, `1` = only fetch
  /// once (used for completed series).
  ///
  /// Koma has no update-strategy UI, so nothing acts on this yet. It is
  /// carried purely so a Koma -> Mihon export does not silently reset every
  /// title the user had set to "only fetch once".
  final int updateStrategy;

  /// Library categories this title belongs to (names, synced with the
  /// bookmark document; the category list itself is derived from all
  /// assignments, never stored separately). Empty on legacy docs.
  final List<String> categories;

  final DateTime updatedAt;

  bool get hasProgress => lastChapterId.isNotEmpty;

  /// Whether [chapterId] has been marked finished in this title.
  bool isChapterCompleted(String chapterId) =>
      completedChapterIds.contains(chapterId);

  /// Human summary for rails/cards, e.g. "Ch. 12 - p.34".
  String get progressLabel {
    if (!hasProgress) return 'Not started';
    final chapter = lastChapterLabel.isEmpty ? 'Ch. ?' : lastChapterLabel;
    return page > 0 && totalPages > 0 ? '$chapter - p.${page + 1}' : chapter;
  }

  /// The same document under [key]. [copyWith] deliberately cannot change the
  /// key - it is the document identity - so a re-key round-trips through the
  /// map form. Returns `this` when the key already matches, so the common
  /// (already-canonical) path allocates nothing.
  Bookmark withKey(String key) =>
      key == this.key ? this : Bookmark.fromMap(key, toMap());

  Bookmark copyWith({
    String? title,
    String? coverUrl,
    int? malId,
    String? mdMangaId,
    String? sourceId,
    String? sourceKey,
    String? lastChapterId,
    String? lastChapterLabel,
    int? lastChapterIndex,
    int? page,
    int? totalPages,
    int? chapterCount,
    List<String>? completedChapterIds,
    String? pinnedChapterId,
    int? pinnedChapterIndex,
    String? status,
    int? score100,
    int? updateStrategy,
    List<String>? categories,
    DateTime? updatedAt,
  }) {
    return Bookmark(
      key: key,
      title: title ?? this.title,
      coverUrl: coverUrl ?? this.coverUrl,
      malId: malId ?? this.malId,
      mdMangaId: mdMangaId ?? this.mdMangaId,
      sourceId: sourceId ?? this.sourceId,
      sourceKey: sourceKey ?? this.sourceKey,
      lastChapterId: lastChapterId ?? this.lastChapterId,
      lastChapterLabel: lastChapterLabel ?? this.lastChapterLabel,
      lastChapterIndex: lastChapterIndex ?? this.lastChapterIndex,
      page: page ?? this.page,
      totalPages: totalPages ?? this.totalPages,
      chapterCount: chapterCount ?? this.chapterCount,
      completedChapterIds: completedChapterIds ?? this.completedChapterIds,
      pinnedChapterId: pinnedChapterId ?? this.pinnedChapterId,
      pinnedChapterIndex: pinnedChapterIndex ?? this.pinnedChapterIndex,
      status: status ?? this.status,
      score100: score100 ?? this.score100,
      updateStrategy: updateStrategy ?? this.updateStrategy,
      categories: categories ?? this.categories,
      updatedAt: updatedAt ?? DateTime.now(),
    );
  }

  factory Bookmark.fromMap(String key, Map<String, dynamic> map) {
    return Bookmark(
      key: key,
      title: map['title']?.toString() ?? '',
      coverUrl: map['coverUrl']?.toString() ?? '',
      malId: (map['malId'] as num?)?.toInt() ?? 0,
      mdMangaId: map['mdMangaId']?.toString() ?? '',
      sourceId: map['sourceId']?.toString() ?? '',
      sourceKey: map['sourceKey']?.toString() ?? '',
      lastChapterId: map['lastChapterId']?.toString() ?? '',
      lastChapterLabel: map['lastChapterLabel']?.toString() ?? '',
      lastChapterIndex: (map['lastChapterIndex'] as num?)?.toInt() ?? 0,
      page: (map['page'] as num?)?.toInt() ?? 0,
      totalPages: (map['totalPages'] as num?)?.toInt() ?? 0,
      chapterCount: (map['chapterCount'] as num?)?.toInt() ?? 0,
      completedChapterIds: _stringListOf(map['completedChapterIds']),
      pinnedChapterId: map['pinnedChapterId']?.toString() ?? '',
      pinnedChapterIndex: (map['pinnedChapterIndex'] as num?)?.toInt() ?? 0,
      status: _statusOf(map['status']),
      score100: (map['score100'] as num?)?.round().clamp(0, 100) ?? 0,
      updateStrategy: (map['updateStrategy'] as num?)?.toInt() ?? 0,
      categories: _stringListOf(map['categories']),
      updatedAt: _timestampOf(map['updatedAt']),
    );
  }

  /// Tracker status names [Bookmark.status] accepts; anything else decodes
  /// to the empty "unset" value.
  static const Set<String> _knownStatuses = {
    'reading', 'completed', 'onHold', 'dropped', 'planToRead',
  };

  static String _statusOf(dynamic value) {
    final s = value?.toString() ?? '';
    return _knownStatuses.contains(s) ? s : '';
  }

  /// Decode a legacy-optional string list, skipping null/empty entries.
  static List<String> _stringListOf(dynamic value) {
    if (value is! List) return const [];
    return [
      for (final element in value)
        if (element != null && element.toString().isNotEmpty)
          element.toString(),
    ];
  }

  /// Firestore delivers Timestamps (`.toDate()`); plain DateTimes appear in
  /// tests/exports. Both accepted, everything else falls back to epoch.
  static DateTime _timestampOf(dynamic value) {
    if (value == null) return DateTime.fromMillisecondsSinceEpoch(0);
    try {
      final parsed = (value as dynamic).toDate();
      if (parsed is DateTime) return parsed;
    } catch (_) {}
    if (value is DateTime) return value;
    return DateTime.tryParse(value.toString()) ??
        DateTime.fromMillisecondsSinceEpoch(0);
  }

  Map<String, dynamic> toMap() => {
        'title': title,
        'coverUrl': coverUrl,
        'malId': malId,
        'mdMangaId': mdMangaId,
        'sourceId': sourceId,
        'sourceKey': sourceKey,
        'lastChapterId': lastChapterId,
        'lastChapterLabel': lastChapterLabel,
        'lastChapterIndex': lastChapterIndex,
        'page': page,
        'totalPages': totalPages,
        'chapterCount': chapterCount,
        'completedChapterIds': completedChapterIds,
        'pinnedChapterId': pinnedChapterId,
        'pinnedChapterIndex': pinnedChapterIndex,
        'status': status,
        'score100': score100,
        'updateStrategy': updateStrategy,
        'categories': categories,
        'updatedAt': updatedAt,
      };

  /// Escapes `/` (and `%` so the transform is injective) for single-segment
  /// Firestore document IDs. Slash-free keys pass through unchanged.
  static String sanitizeDocumentKey(String raw) {
    if (!raw.contains('/') && !raw.contains('%')) return raw;
    return raw.replaceAll('%', '%25').replaceAll('/', '%2F');
  }

  /// Stable key for a title regardless of which ids are available.
  ///
  /// Source-scoped form: [prefix] + [key] (e.g. `md<uuid>`, `wc<seriesId>`),
  /// with slashes escaped so community extension URLs stay valid Firestore
  /// document IDs.
  /// Legacy Jikan form: `md<uuid>` when known, else `mal<malId>`.
  static String keyFor({int? malId, String? mdMangaId, String? prefix, String? key}) {
    if (prefix != null && key != null && prefix.isNotEmpty && key.isNotEmpty) {
      return '${sanitizeDocumentKey(prefix)}${sanitizeDocumentKey(key)}';
    }
    if (mdMangaId != null && mdMangaId.isNotEmpty) {
      return 'md${sanitizeDocumentKey(mdMangaId)}';
    }
    return 'mal${malId ?? 0}';
  }
}
