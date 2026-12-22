// lib/services/chapter_store.dart
//
// Per-chapter persistence: read state, page progress, bookmarks, ordering.
//
// Backed by the `chapters` table (schema v2), keyed by
// `(bookmark_key, chapter_id)`. Unlike the JSON-blob stores, a single chapter
// update touches one row instead of re-encoding the whole library, and a
// restore writes a whole title in one transaction.
//
// When SQLite is unavailable (headless tests without an ffi factory) every
// read returns empty and every write is a no-op: callers keep working, they
// just have no chapter data.
import 'package:sqflite/sqflite.dart';

import '../models/chapter.dart';
import '../models/chapter_record.dart';
import 'koma_database.dart';

class ChapterStore {
  ChapterStore({KomaDatabase? database})
      : _database = database ?? KomaDatabase.instance;

  final KomaDatabase _database;

  static const String _table = KomaDatabase.tableChapters;

  Future<void> _withTxn(
    Future<void> Function(DatabaseExecutor txn) body,
  ) async {
    final active = _database.activeTransaction;
    if (active != null) {
      await body(active);
      return;
    }
    final db = await _database.open();
    if (db == null) return;
    await db.transaction((txn) => body(txn));
  }

  /// Every stored chapter of [bookmarkKey], in source order.
  Future<List<ChapterRecord>> forBookmark(String bookmarkKey) async {
    final db = await _database.executor;
    if (db == null) return const [];
    final rows = await db.query(
      _table,
      where: 'bookmark_key = ?',
      whereArgs: [bookmarkKey],
      orderBy: 'source_order ASC, chapter_id ASC',
    );
    return [for (final row in rows) ChapterRecord.fromMap(row)];
  }

  /// Reconstructs persisted chapters for [bookmarkKey] in source order so the
  /// reader can open immediately from SQLite before refreshing from the source.
  Future<List<Chapter>> cachedChaptersFor(String bookmarkKey) async {
    if (bookmarkKey.isEmpty) return const [];
    final records = await forBookmark(bookmarkKey);
    if (records.isEmpty) return const [];
    return [for (final record in records) record.toChapter()];
  }

  /// Persists a freshly fetched source chapter list for [bookmarkKey],
  /// updating metadata, `sourceOrder`, and `memo` while monotonically
  /// preserving any existing read state, bookmarks, and page progress.
  Future<void> syncSourceChapters(
    String bookmarkKey,
    List<Chapter> chapters,
  ) async {
    if (bookmarkKey.isEmpty || chapters.isEmpty) return;
    await _withTxn((txn) async {
      final rows = await txn.query(
        _table,
        where: 'bookmark_key = ?',
        whereArgs: [bookmarkKey],
      );
      final existingById = <String, ChapterRecord>{
        for (final row in rows)
          if (row['chapter_id'] is String)
            row['chapter_id'] as String: ChapterRecord.fromMap(row),
      };

      final seenIds = <String>{};
      var batch = txn.batch();
      var pending = 0;
      for (var i = 0; i < chapters.length; i++) {
        final ch = chapters[i];
        if (ch.id.isEmpty || !seenIds.add(ch.id)) continue;
        final prior = existingById[ch.id];
        final incoming = ChapterRecord(
          bookmarkKey: bookmarkKey,
          chapterId: ch.id,
          name: ch.title ?? '',
          number: ch.number,
          scanlator: ch.scanlator,
          sourceOrder: i,
          dateUploadMs: ch.publishedAt?.millisecondsSinceEpoch ?? 0,
          memo: ch.memo,
        );
        // Preserve read/bookmark/page/duration state while adopting the
        // authoritative sourceOrder (including 0) and fresh metadata/memo.
        final merged = prior == null
            ? incoming
            : prior.mergedWith(incoming).copyWith(sourceOrder: i);
        batch.insert(
          _table,
          merged.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        pending++;
        if (pending >= 1000) {
          await batch.commit(noResult: true);
          batch = txn.batch();
          pending = 0;
        }
      }
      if (pending > 0) {
        await batch.commit(noResult: true);
      }
    });
  }

  /// Stored chapters of [bookmarkKey] keyed by chapter id.
  Future<Map<String, ChapterRecord>> byChapterId(String bookmarkKey) async {
    final rows = await forBookmark(bookmarkKey);
    return {for (final row in rows) row.chapterId: row};
  }

  /// Chapters for many titles in one pass, keyed by bookmark key.
  ///
  /// Chunked because SQLite caps bound variables per statement - a 1,000-title
  /// export would otherwise blow the limit.
  Future<Map<String, List<ChapterRecord>>> forBookmarks(
      Iterable<String> bookmarkKeys) async {
    final db = await _database.open();
    if (db == null) return const {};
    final keys = bookmarkKeys.where((k) => k.isNotEmpty).toSet().toList();
    if (keys.isEmpty) return const {};

    final out = <String, List<ChapterRecord>>{};
    for (var i = 0; i < keys.length; i += 500) {
      final chunk = keys.sublist(i, (i + 500).clamp(0, keys.length));
      final placeholders = List.filled(chunk.length, '?').join(', ');
      final rows = await db.query(
        _table,
        where: 'bookmark_key IN ($placeholders)',
        whereArgs: chunk,
        orderBy: 'bookmark_key ASC, source_order ASC, chapter_id ASC',
      );
      for (final row in rows) {
        final record = ChapterRecord.fromMap(row);
        out.putIfAbsent(record.bookmarkKey, () => []).add(record);
      }
    }
    return out;
  }

  /// `chapterId -> last page read`, for the chapters that have any progress.
  Future<Map<String, int>> pageProgress(String bookmarkKey) async {
    final db = await _database.open();
    if (db == null) return const {};
    final rows = await db.query(
      _table,
      columns: const ['chapter_id', 'last_page_read'],
      where: 'bookmark_key = ? AND last_page_read > 0',
      whereArgs: [bookmarkKey],
    );
    return {
      for (final row in rows)
        if (row['chapter_id'] is String)
          row['chapter_id'] as String:
              (row['last_page_read'] as num?)?.toInt() ?? 0,
    };
  }

  /// Chapters of [bookmarkKey] the reader finished, in source order.
  Future<List<String>> readChapterIds(String bookmarkKey) async {
    final db = await _database.open();
    if (db == null) return const [];
    final rows = await db.query(
      _table,
      columns: const ['chapter_id'],
      where: 'bookmark_key = ? AND read = 1',
      whereArgs: [bookmarkKey],
      orderBy: 'source_order ASC, chapter_id ASC',
    );
    return [
      for (final row in rows)
        if (row['chapter_id'] is String) row['chapter_id'] as String,
    ];
  }

  /// Writes [records], merging each against what is already stored.
  ///
  /// Duplicate chapter ids inside one call are folded first (a Mihon backup can
  /// list the same chapter URL twice), then each title is read-merge-written in
  /// a single transaction, so a 1,000-chapter restore is one round trip per
  /// title rather than one per chapter.
  Future<void> upsertAll(List<ChapterRecord> records) async {
    if (records.isEmpty) return;
    final db = await _database.open();
    if (db == null) return;

    // Fold duplicates within the incoming batch before touching the table.
    final grouped = <String, Map<String, ChapterRecord>>{};
    for (final record in records) {
      if (record.chapterId.isEmpty) continue;
      final byId = grouped.putIfAbsent(record.bookmarkKey, () => {});
      final prior = byId[record.chapterId];
      byId[record.chapterId] = prior == null ? record : prior.mergedWith(record);
    }
    if (grouped.isEmpty) return;

    await _withTxn((txn) async {
      // Read existing rows in chunks of 500 bookmark keys instead of one
      // SELECT per title (cuts hundreds of platform-channel round trips to ~1).
      final keys = grouped.keys.toList(growable: false);
      final stored = <String, Map<String, ChapterRecord>>{};
      for (var i = 0; i < keys.length; i += 500) {
        final chunk = keys.sublist(i, (i + 500).clamp(0, keys.length));
        final placeholders = List.filled(chunk.length, '?').join(', ');
        final rows = await txn.query(
          _table,
          where: 'bookmark_key IN ($placeholders)',
          whereArgs: chunk,
        );
        for (final row in rows) {
          final record = ChapterRecord.fromMap(row);
          stored.putIfAbsent(record.bookmarkKey, () => {})[record.chapterId] =
              record;
        }
      }

      // Commit merged inserts in bounded batches of 1,000 rows so large
      // backups stay fast without overflowing the platform channel buffer.
      var batch = txn.batch();
      var pending = 0;
      for (final entry in grouped.entries) {
        final existingById = stored[entry.key];
        for (final incoming in entry.value.values) {
          final prior = existingById?[incoming.chapterId];
          final merged = prior == null ? incoming : prior.mergedWith(incoming);
          batch.insert(
            _table,
            merged.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          pending++;
          if (pending >= 1000) {
            await batch.commit(noResult: true);
            batch = txn.batch();
            pending = 0;
          }
        }
      }
      if (pending > 0) {
        await batch.commit(noResult: true);
      }
    });
  }

  Future<void> upsert(ChapterRecord record) => upsertAll([record]);

  /// Records a live reading position from the reader.
  ///
  /// Unlike [upsert] (monotonic, for restores), the page here is the *latest*
  /// position rather than the highest: rewinding to page 3 after reaching page
  /// 20 must stick, because that is where the reader actually is. `read` stays
  /// sticky - finishing a chapter is never undone by re-opening it.
  Future<void> recordReading(
    String bookmarkKey,
    String chapterId, {
    required int page,
    String? name,
    int? sourceOrder,
    bool chapterCompleted = false,
    int addReadDurationMs = 0,
    DateTime? at,
  }) async {
    if (chapterId.isEmpty) return;
    final existing = await _single(bookmarkKey, chapterId);
    final base = existing ??
        ChapterRecord(bookmarkKey: bookmarkKey, chapterId: chapterId);
    final deltaMs = addReadDurationMs > 0 ? addReadDurationMs : 0;
    await _write(ChapterRecord(
      bookmarkKey: bookmarkKey,
      chapterId: chapterId,
      name: (name?.isNotEmpty ?? false) ? name! : base.name,
      number: base.number,
      scanlator: base.scanlator,
      read: base.read || chapterCompleted,
      bookmarked: base.bookmarked,
      lastPageRead: page,
      sourceOrder: sourceOrder ?? base.sourceOrder,
      dateUploadMs: base.dateUploadMs,
      lastReadMs: (at ?? DateTime.now()).millisecondsSinceEpoch,
      readDurationMs: base.readDurationMs + deltaMs,
      memo: base.memo,
    ));
  }

  /// Marks [chapterId] read/unread. Reading a chapter also records the page
  /// and the moment it happened; un-reading clears both.
  Future<void> setRead(
    String bookmarkKey,
    String chapterId, {
    required bool read,
    int? page,
    DateTime? at,
  }) async {
    if (chapterId.isEmpty) return;
    final existing = await _single(bookmarkKey, chapterId);
    final base = existing ??
        ChapterRecord(bookmarkKey: bookmarkKey, chapterId: chapterId);
    final stamp = (at ?? DateTime.now()).millisecondsSinceEpoch;
    await _write(
      read
          ? base.copyWith(
              read: true,
              lastPageRead: page ?? base.lastPageRead,
              lastReadMs: stamp > base.lastReadMs ? stamp : base.lastReadMs,
            )
          : base.copyWith(read: false, lastPageRead: 0),
    );
  }

  Future<void> setBookmarked(
    String bookmarkKey,
    String chapterId, {
    required bool bookmarked,
  }) async {
    if (chapterId.isEmpty) return;
    final existing = await _single(bookmarkKey, chapterId);
    final base = existing ??
        ChapterRecord(bookmarkKey: bookmarkKey, chapterId: chapterId);
    await _write(base.copyWith(bookmarked: bookmarked));
  }

  /// Records the page the reader stopped on inside [chapterId].
  ///
  /// Monotonic in time: an older session finishing late must not overwrite a
  /// newer position. Pass [at] for a historical write (a restore).
  Future<void> setPage(
    String bookmarkKey,
    String chapterId,
    int page, {
    DateTime? at,
  }) async {
    if (chapterId.isEmpty) return;
    final existing = await _single(bookmarkKey, chapterId);
    final base = existing ??
        ChapterRecord(bookmarkKey: bookmarkKey, chapterId: chapterId);
    final stamp = (at ?? DateTime.now()).millisecondsSinceEpoch;
    if (stamp < base.lastReadMs) return;
    await _write(
      base.copyWith(
        lastPageRead: page,
        lastReadMs: stamp,
        // Reaching a page implies the chapter was opened, not finished.
        read: base.read,
      ),
    );
  }

  /// Drops every chapter of [bookmarkKey] (unsave / replace-mode wipe).
  Future<void> clearFor(String bookmarkKey) async {
    final db = await _database.executor;
    if (db == null) return;
    await db.delete(_table, where: 'bookmark_key = ?', whereArgs: [bookmarkKey]);
  }

  Future<void> deleteAll() async {
    final db = await _database.executor;
    if (db == null) return;
    await db.delete(_table);
  }

  /// Moves rows recorded against a legacy title key onto its canonical key.
  ///
  /// Merges rather than overwrites: when both keys have rows for the same
  /// chapter, the monotonic merge keeps whichever knows more. Idempotent - a
  /// source key with no rows is skipped.
  Future<void> rekey(Map<String, String> keyMap) async {
    if (keyMap.isEmpty) return;
    for (final entry in keyMap.entries) {
      if (entry.key == entry.value) continue;
      final source = await forBookmark(entry.key);
      if (source.isEmpty) continue;
      await upsertAll([
        for (final record in source) record.withBookmarkKey(entry.value),
      ]);
      await clearFor(entry.key);
    }
  }

  Future<ChapterRecord?> _single(String bookmarkKey, String chapterId) async {
    final db = await _database.executor;
    if (db == null) return null;
    final rows = await db.query(
      _table,
      where: 'bookmark_key = ? AND chapter_id = ?',
      whereArgs: [bookmarkKey, chapterId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return ChapterRecord.fromMap(rows.first);
  }

  Future<void> _write(ChapterRecord record) async {
    final db = await _database.executor;
    if (db == null) return;
    await db.insert(
      _table,
      record.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
