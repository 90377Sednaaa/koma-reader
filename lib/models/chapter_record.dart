import 'package:flutter/foundation.dart';

import 'chapter.dart';

/// One chapter of one title, as persisted in the `chapters` table.
///
/// This is the per-chapter state the v1 schema could not express: a series
/// carried a single `page` plus a flat `completedChapterIds` list, so
/// "read ch.1-5, stopped on page 12 of ch.6" had nowhere to live.
@immutable
class ChapterRecord {
  const ChapterRecord({
    required this.bookmarkKey,
    required this.chapterId,
    this.name = '',
    this.number = 0,
    this.scanlator,
    this.read = false,
    this.bookmarked = false,
    this.lastPageRead = 0,
    this.sourceOrder = 0,
    this.dateUploadMs = 0,
    this.lastReadMs = 0,
    this.readDurationMs = 0,
    this.memo,
  });

  /// Canonical bookmark key of the owning title.
  final String bookmarkKey;

  /// Chapter id in the source's own terms (a Mihon chapter URL).
  final String chapterId;

  final String name;
  final double number;
  final String? scanlator;
  final bool read;
  final bool bookmarked;

  /// 0-based page index the reader stopped on inside this chapter.
  final int lastPageRead;

  /// Position in the source's chapter list; drives ordering and resume.
  final int sourceOrder;

  final int dateUploadMs;
  final int lastReadMs;
  final int readDurationMs;

  /// Opaque extension memo JSON (`SChapter.memo`) needed by some Mihon
  /// extensions to resolve page lists without re-scraping the chapter list.
  final String? memo;

  /// Reconstructs a readable [Chapter] from this persisted record.
  Chapter toChapter() => Chapter(
        id: chapterId,
        number: number,
        title: name.isNotEmpty ? name : null,
        publishedAt: dateUploadMs > 0
            ? DateTime.fromMillisecondsSinceEpoch(dateUploadMs)
            : null,
        scanlator: scanlator,
        memo: memo,
      );

  /// Monotonic merge, matching Mihon's restore semantics: progress never
  /// regresses, and metadata is only refreshed where the incoming row knows
  /// more than the stored one.
  ///
  /// `this` is the stored row, [incoming] the one being applied.
  ChapterRecord mergedWith(ChapterRecord incoming) => ChapterRecord(
        bookmarkKey: bookmarkKey,
        chapterId: chapterId,
        // An empty name from a backup must not erase a good local one.
        name: incoming.name.isNotEmpty ? incoming.name : name,
        number: incoming.number > 0 ? incoming.number : number,
        scanlator: (incoming.scanlator?.isNotEmpty ?? false)
            ? incoming.scanlator
            : scanlator,
        read: read || incoming.read,
        bookmarked: bookmarked || incoming.bookmarked,
        lastPageRead: incoming.lastPageRead > lastPageRead
            ? incoming.lastPageRead
            : lastPageRead,
        sourceOrder:
            incoming.sourceOrder != 0 ? incoming.sourceOrder : sourceOrder,
        dateUploadMs: incoming.dateUploadMs > dateUploadMs
            ? incoming.dateUploadMs
            : dateUploadMs,
        lastReadMs:
            incoming.lastReadMs > lastReadMs ? incoming.lastReadMs : lastReadMs,
        // Max, not sum: a re-run of the same backup must not inflate the
        // duration. Mihon sums duplicates *within* one backup, which
        // `ChapterStore.upsertAll` already does before writing.
        readDurationMs: incoming.readDurationMs > readDurationMs
            ? incoming.readDurationMs
            : readDurationMs,
        memo: (incoming.memo?.isNotEmpty ?? false) ? incoming.memo : memo,
      );

  ChapterRecord copyWith({
    String? name,
    double? number,
    String? scanlator,
    bool? read,
    bool? bookmarked,
    int? lastPageRead,
    int? sourceOrder,
    int? dateUploadMs,
    int? lastReadMs,
    int? readDurationMs,
    String? memo,
  }) =>
      ChapterRecord(
        bookmarkKey: bookmarkKey,
        chapterId: chapterId,
        name: name ?? this.name,
        number: number ?? this.number,
        scanlator: scanlator ?? this.scanlator,
        read: read ?? this.read,
        bookmarked: bookmarked ?? this.bookmarked,
        lastPageRead: lastPageRead ?? this.lastPageRead,
        sourceOrder: sourceOrder ?? this.sourceOrder,
        dateUploadMs: dateUploadMs ?? this.dateUploadMs,
        lastReadMs: lastReadMs ?? this.lastReadMs,
        readDurationMs: readDurationMs ?? this.readDurationMs,
        memo: memo ?? this.memo,
      );

  /// The same chapter under another title key (library key migration).
  ChapterRecord withBookmarkKey(String key) => key == bookmarkKey
      ? this
      : ChapterRecord(
          bookmarkKey: key,
          chapterId: chapterId,
          name: name,
          number: number,
          scanlator: scanlator,
          read: read,
          bookmarked: bookmarked,
          lastPageRead: lastPageRead,
          sourceOrder: sourceOrder,
          dateUploadMs: dateUploadMs,
          lastReadMs: lastReadMs,
          readDurationMs: readDurationMs,
          memo: memo,
        );

  Map<String, Object?> toMap() => {
        'bookmark_key': bookmarkKey,
        'chapter_id': chapterId,
        'name': name,
        'number': number,
        'scanlator': scanlator,
        'read': read ? 1 : 0,
        'bookmarked': bookmarked ? 1 : 0,
        'last_page_read': lastPageRead,
        'source_order': sourceOrder,
        'date_upload_ms': dateUploadMs,
        'last_read_ms': lastReadMs,
        'read_duration_ms': readDurationMs,
        'memo': memo,
      };

  factory ChapterRecord.fromMap(Map<String, Object?> row) => ChapterRecord(
        bookmarkKey: row['bookmark_key'] as String? ?? '',
        chapterId: row['chapter_id'] as String? ?? '',
        name: row['name'] as String? ?? '',
        number: (row['number'] as num?)?.toDouble() ?? 0,
        scanlator: row['scanlator'] as String?,
        read: ((row['read'] as num?)?.toInt() ?? 0) != 0,
        bookmarked: ((row['bookmarked'] as num?)?.toInt() ?? 0) != 0,
        lastPageRead: (row['last_page_read'] as num?)?.toInt() ?? 0,
        sourceOrder: (row['source_order'] as num?)?.toInt() ?? 0,
        dateUploadMs: (row['date_upload_ms'] as num?)?.toInt() ?? 0,
        lastReadMs: (row['last_read_ms'] as num?)?.toInt() ?? 0,
        readDurationMs: (row['read_duration_ms'] as num?)?.toInt() ?? 0,
        memo: row['memo'] as String?,
      );

  @override
  bool operator ==(Object other) =>
      other is ChapterRecord &&
      other.bookmarkKey == bookmarkKey &&
      other.chapterId == chapterId &&
      other.name == name &&
      other.number == number &&
      other.scanlator == scanlator &&
      other.read == read &&
      other.bookmarked == bookmarked &&
      other.lastPageRead == lastPageRead &&
      other.sourceOrder == sourceOrder &&
      other.dateUploadMs == dateUploadMs &&
      other.lastReadMs == lastReadMs &&
      other.readDurationMs == readDurationMs &&
      other.memo == memo;

  @override
  int get hashCode => Object.hash(
        bookmarkKey,
        chapterId,
        name,
        number,
        scanlator,
        read,
        bookmarked,
        lastPageRead,
        sourceOrder,
        dateUploadMs,
        lastReadMs,
        readDurationMs,
        memo,
      );

  @override
  String toString() => 'ChapterRecord($bookmarkKey / $chapterId, '
      'read: $read, page: $lastPageRead, order: $sourceOrder)';
}
