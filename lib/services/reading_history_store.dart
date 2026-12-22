import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'koma_database.dart';

/// One chapter reading history entry with cumulative foreground duration.
class ReadingHistoryEntry {
  const ReadingHistoryEntry({
    required this.bookmarkKey,
    required this.chapterId,
    required this.title,
    required this.coverUrl,
    required this.sourceId,
    required this.sourceKey,
    required this.chapterLabel,
    required this.chapterNumber,
    required this.lastReadMs,
    this.readDurationMs = 0,
  });

  final String bookmarkKey;
  final String chapterId;
  final String title;
  final String coverUrl;
  final String sourceId;
  final String sourceKey;
  final String chapterLabel;
  final double chapterNumber;
  final int lastReadMs;
  final int readDurationMs;

  DateTime get lastReadAt => DateTime.fromMillisecondsSinceEpoch(lastReadMs);

  ReadingHistoryEntry copyWith({
    String? title,
    String? coverUrl,
    String? sourceId,
    String? sourceKey,
    String? chapterLabel,
    double? chapterNumber,
    int? lastReadMs,
    int? readDurationMs,
  }) =>
      ReadingHistoryEntry(
        bookmarkKey: bookmarkKey,
        chapterId: chapterId,
        title: title ?? this.title,
        coverUrl: coverUrl ?? this.coverUrl,
        sourceId: sourceId ?? this.sourceId,
        sourceKey: sourceKey ?? this.sourceKey,
        chapterLabel: chapterLabel ?? this.chapterLabel,
        chapterNumber: chapterNumber ?? this.chapterNumber,
        lastReadMs: lastReadMs ?? this.lastReadMs,
        readDurationMs: readDurationMs ?? this.readDurationMs,
      );

  Map<String, Object?> toSqlMap() => {
        'bookmark_key': bookmarkKey,
        'chapter_id': chapterId,
        'title': title,
        'cover_url': coverUrl,
        'source_id': sourceId,
        'source_key': sourceKey,
        'chapter_label': chapterLabel,
        'chapter_number': chapterNumber,
        'last_read_ms': lastReadMs,
        'read_duration_ms': readDurationMs,
      };

  factory ReadingHistoryEntry.fromSqlMap(Map<String, Object?> row) =>
      ReadingHistoryEntry(
        bookmarkKey: '${row['bookmark_key'] ?? ''}',
        chapterId: '${row['chapter_id'] ?? ''}',
        title: '${row['title'] ?? ''}',
        coverUrl: '${row['cover_url'] ?? ''}',
        sourceId: '${row['source_id'] ?? ''}',
        sourceKey: '${row['source_key'] ?? ''}',
        chapterLabel: '${row['chapter_label'] ?? ''}',
        chapterNumber: (row['chapter_number'] as num?)?.toDouble() ?? 0,
        lastReadMs: (row['last_read_ms'] as num?)?.toInt() ?? 0,
        readDurationMs: (row['read_duration_ms'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'bookmarkKey': bookmarkKey,
        'chapterId': chapterId,
        'title': title,
        'coverUrl': coverUrl,
        'sourceId': sourceId,
        'sourceKey': sourceKey,
        'chapterLabel': chapterLabel,
        'chapterNumber': chapterNumber,
        'lastReadMs': lastReadMs,
        'readDurationMs': readDurationMs,
      };

  factory ReadingHistoryEntry.fromJson(Map<String, dynamic> json) =>
      ReadingHistoryEntry(
        bookmarkKey: '${json['bookmarkKey'] ?? ''}',
        chapterId: '${json['chapterId'] ?? ''}',
        title: '${json['title'] ?? ''}',
        coverUrl: '${json['coverUrl'] ?? ''}',
        sourceId: '${json['sourceId'] ?? ''}',
        sourceKey: '${json['sourceKey'] ?? ''}',
        chapterLabel: '${json['chapterLabel'] ?? ''}',
        chapterNumber: (json['chapterNumber'] as num?)?.toDouble() ?? 0,
        lastReadMs: (json['lastReadMs'] as num?)?.toInt() ?? 0,
        readDurationMs: (json['readDurationMs'] as num?)?.toInt() ?? 0,
      );
}

/// Groups [entries] by local calendar day (newest day first), filtering by
/// case-insensitive substring [query] across title, chapter label, and source.
List<({DateTime day, List<ReadingHistoryEntry> items})> groupHistoryByDay(
  List<ReadingHistoryEntry> entries, {
  String query = '',
}) {
  final needle = query.trim().toLowerCase();
  final filtered = <ReadingHistoryEntry>[
    for (final e in entries)
      if (needle.isEmpty ||
          e.title.toLowerCase().contains(needle) ||
          e.chapterLabel.toLowerCase().contains(needle) ||
          e.sourceId.toLowerCase().contains(needle))
        e,
  ]..sort((a, b) => b.lastReadMs.compareTo(a.lastReadMs));

  final byDay = <DateTime, List<ReadingHistoryEntry>>{};
  for (final e in filtered) {
    final dt = e.lastReadAt.toLocal();
    final day = DateTime(dt.year, dt.month, dt.day);
    byDay.putIfAbsent(day, () => <ReadingHistoryEntry>[]).add(e);
  }
  final days = byDay.keys.toList()..sort((a, b) => b.compareTo(a));
  return [for (final d in days) (day: d, items: byDay[d]!)];
}

/// Persistent store backing the Reading History screen and real reading-time
/// totals in Stats. Uses `KomaDatabase.tableReadingHistory` (v8+) with a
/// transparent `SharedPreferences` fallback for headless tests.
class ReadingHistoryStore extends ChangeNotifier {
  ReadingHistoryStore({
    KomaDatabase? db,
    this.inMemory = false,
  }) : _dbOverride = db;

  ReadingHistoryStore.inMemory()
      : _dbOverride = null,
        inMemory = true;

  static ReadingHistoryStore instance = ReadingHistoryStore();
  static const String _prefsKey = 'reading_history_v1';

  final KomaDatabase? _dbOverride;
  final bool inMemory;
  final Map<String, ReadingHistoryEntry> _entries = {};
  bool _loaded = false;
  Future<void>? _loading;

  KomaDatabase get _db => _dbOverride ?? KomaDatabase.instance;
  bool get isLoaded => _loaded;

  List<ReadingHistoryEntry> get entries {
    final list = _entries.values.toList()
      ..sort((a, b) => b.lastReadMs.compareTo(a.lastReadMs));
    return List.unmodifiable(list);
  }

  int get totalDurationMs =>
      _entries.values.fold<int>(0, (sum, e) => sum + e.readDurationMs);

  int durationMsForRange(DateTime start, DateTime end) {
    final startMs = start.millisecondsSinceEpoch;
    final endMs = end.millisecondsSinceEpoch;
    var total = 0;
    for (final e in _entries.values) {
      if (e.lastReadMs >= startMs && e.lastReadMs < endMs) {
        total += e.readDurationMs;
      }
    }
    return total;
  }

  static String _rowKey(String bookmarkKey, String chapterId) =>
      '$bookmarkKey\x00$chapterId';

  Future<void> load({bool force = false}) {
    if (_loaded && !force) return Future<void>.value();
    return _loading ??= _loadInternal().whenComplete(() => _loading = null);
  }

  Future<void> _loadInternal() async {
    _entries.clear();
    if (inMemory) {
      _loaded = true;
      return;
    }
    final db = await _db.executor;
    if (db != null) {
      try {
        final rows = await db.query(
          KomaDatabase.tableReadingHistory,
          orderBy: 'last_read_ms DESC',
        );
        for (final row in rows) {
          final entry = ReadingHistoryEntry.fromSqlMap(row);
          if (entry.bookmarkKey.isNotEmpty && entry.chapterId.isNotEmpty) {
            _entries[_rowKey(entry.bookmarkKey, entry.chapterId)] = entry;
          }
        }
        _loaded = true;
        notifyListeners();
        return;
      } catch (_) {}
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              final entry = ReadingHistoryEntry.fromJson(
                Map<String, dynamic>.from(item),
              );
              if (entry.bookmarkKey.isNotEmpty && entry.chapterId.isNotEmpty) {
                _entries[_rowKey(entry.bookmarkKey, entry.chapterId)] = entry;
              }
            }
          }
        }
      }
    } catch (_) {}
    _loaded = true;
    notifyListeners();
  }

  Future<void> recordRead({
    required String bookmarkKey,
    required String chapterId,
    required String title,
    required String coverUrl,
    required String sourceId,
    required String sourceKey,
    required String chapterLabel,
    required double chapterNumber,
    int addedDurationMs = 0,
    DateTime? readAt,
    bool incognito = false,
  }) async {
    if (incognito || bookmarkKey.isEmpty || chapterId.isEmpty) return;
    if (!_loaded) await load();
    final key = _rowKey(bookmarkKey, chapterId);
    final existing = _entries[key];
    final safeDelta = addedDurationMs > 0 ? addedDurationMs : 0;
    final next = ReadingHistoryEntry(
      bookmarkKey: bookmarkKey,
      chapterId: chapterId,
      title: title.isNotEmpty ? title : (existing?.title ?? ''),
      coverUrl: coverUrl.isNotEmpty ? coverUrl : (existing?.coverUrl ?? ''),
      sourceId: sourceId.isNotEmpty ? sourceId : (existing?.sourceId ?? ''),
      sourceKey: sourceKey.isNotEmpty ? sourceKey : (existing?.sourceKey ?? ''),
      chapterLabel:
          chapterLabel.isNotEmpty ? chapterLabel : (existing?.chapterLabel ?? ''),
      chapterNumber: chapterNumber > 0
          ? chapterNumber
          : (existing?.chapterNumber ?? 0),
      lastReadMs: (readAt ?? DateTime.now()).millisecondsSinceEpoch,
      readDurationMs: (existing?.readDurationMs ?? 0) + safeDelta,
    );
    _entries[key] = next;
    notifyListeners();

    if (inMemory) return;
    final db = await _db.executor;
    if (db != null) {
      try {
        await db.insert(
          KomaDatabase.tableReadingHistory,
          next.toSqlMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        return;
      } catch (_) {}
    }
    await _persistPrefs();
  }

  Future<void> removeChapter(String bookmarkKey, String chapterId) async {
    if (_entries.remove(_rowKey(bookmarkKey, chapterId)) == null) return;
    notifyListeners();
    if (inMemory) return;
    final db = await _db.executor;
    if (db != null) {
      try {
        await db.delete(
          KomaDatabase.tableReadingHistory,
          where: 'bookmark_key = ? AND chapter_id = ?',
          whereArgs: [bookmarkKey, chapterId],
        );
        return;
      } catch (_) {}
    }
    await _persistPrefs();
  }

  Future<void> removeSeries(String bookmarkKey) async {
    final before = _entries.length;
    _entries.removeWhere((_, v) => v.bookmarkKey == bookmarkKey);
    if (_entries.length == before) return;
    notifyListeners();
    if (inMemory) return;
    final db = await _db.executor;
    if (db != null) {
      try {
        await db.delete(
          KomaDatabase.tableReadingHistory,
          where: 'bookmark_key = ?',
          whereArgs: [bookmarkKey],
        );
        return;
      } catch (_) {}
    }
    await _persistPrefs();
  }

  Future<void> clearAll() async {
    if (_entries.isEmpty && inMemory) return;
    _entries.clear();
    notifyListeners();
    if (inMemory) return;
    final db = await _db.executor;
    if (db != null) {
      try {
        await db.delete(KomaDatabase.tableReadingHistory);
        return;
      } catch (_) {}
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey);
    } catch (_) {}
  }

  Future<void> _persistPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode([for (final e in _entries.values) e.toJson()]),
      );
    } catch (_) {}
  }
}
