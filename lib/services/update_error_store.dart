import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'koma_database.dart';

/// Persisted failure entry for one followed title whose update check failed.
class UpdateErrorEntry {
  const UpdateErrorEntry({
    required this.bookmarkKey,
    required this.title,
    required this.coverUrl,
    required this.sourceId,
    required this.sourceKey,
    required this.errorType,
    required this.errorMessage,
    required this.occurredAtMs,
  });

  final String bookmarkKey;
  final String title;
  final String coverUrl;
  final String sourceId;
  final String sourceKey;
  final String errorType;
  final String errorMessage;
  final int occurredAtMs;

  DateTime get occurredAt => DateTime.fromMillisecondsSinceEpoch(occurredAtMs);

  Map<String, Object?> toSqlMap() => {
        'bookmark_key': bookmarkKey,
        'title': title,
        'cover_url': coverUrl,
        'source_id': sourceId,
        'source_key': sourceKey,
        'error_type': errorType,
        'error_message': errorMessage,
        'occurred_at_ms': occurredAtMs,
      };

  factory UpdateErrorEntry.fromSqlMap(Map<String, Object?> row) =>
      UpdateErrorEntry(
        bookmarkKey: '${row['bookmark_key'] ?? ''}',
        title: '${row['title'] ?? ''}',
        coverUrl: '${row['cover_url'] ?? ''}',
        sourceId: '${row['source_id'] ?? ''}',
        sourceKey: '${row['source_key'] ?? ''}',
        errorType: '${row['error_type'] ?? 'Extension Error'}',
        errorMessage: '${row['error_message'] ?? ''}',
        occurredAtMs: (row['occurred_at_ms'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'bookmarkKey': bookmarkKey,
        'title': title,
        'coverUrl': coverUrl,
        'sourceId': sourceId,
        'sourceKey': sourceKey,
        'errorType': errorType,
        'errorMessage': errorMessage,
        'occurredAtMs': occurredAtMs,
      };

  factory UpdateErrorEntry.fromJson(Map<String, dynamic> json) =>
      UpdateErrorEntry(
        bookmarkKey: '${json['bookmarkKey'] ?? ''}',
        title: '${json['title'] ?? ''}',
        coverUrl: '${json['coverUrl'] ?? ''}',
        sourceId: '${json['sourceId'] ?? ''}',
        sourceKey: '${json['sourceKey'] ?? ''}',
        errorType: '${json['errorType'] ?? 'Extension Error'}',
        errorMessage: '${json['errorMessage'] ?? ''}',
        occurredAtMs: (json['occurredAtMs'] as num?)?.toInt() ?? 0,
      );
}

/// Classifies a thrown update-check error into a user-facing error bucket and
/// concise message for grouping on `UpdateErrorsScreen`.
(String type, String message) classifyUpdateError(Object error) {
  final raw = error.toString().trim();
  final lower = raw.toLowerCase();
  if (lower.contains('cloudflare') || lower.contains('challenge')) {
    return ('Cloudflare', raw);
  }
  if (error is TimeoutException ||
      error is SocketException ||
      lower.contains('timeout') ||
      lower.contains('timed out') ||
      lower.contains('socket') ||
      lower.contains('network') ||
      lower.contains('connection')) {
    return ('Network / Timeout', raw);
  }
  if (lower.contains('source missing') ||
      lower.contains('not loaded') ||
      lower.contains('not installed')) {
    return ('Source Missing', raw);
  }
  if (RegExp(r'\b(4\d\d|5\d\d)\b').hasMatch(lower) || lower.contains('http')) {
    return ('HTTP Error', raw);
  }
  if (error is FormatException ||
      lower.contains('parse') ||
      lower.contains('json') ||
      lower.contains('xml')) {
    return ('Parse Error', raw);
  }
  return ('Extension Error', raw.isEmpty ? 'Unknown extension error' : raw);
}

/// SQLite-backed store for persistent library update errors (`update_errors`),
/// with transparent `SharedPreferences` fallback for headless tests.
class UpdateErrorStore {
  UpdateErrorStore({
    KomaDatabase? database,
    this.inMemory = false,
  }) : _dbOverride = database;

  UpdateErrorStore.inMemory()
      : _dbOverride = null,
        inMemory = true;

  static const String _prefsKey = 'update_errors_v1';

  final KomaDatabase? _dbOverride;
  final bool inMemory;
  final Map<String, UpdateErrorEntry> _memory = {};

  KomaDatabase get _db => _dbOverride ?? KomaDatabase.instance;

  Future<List<UpdateErrorEntry>> loadAll() async {
    if (inMemory) {
      return _sorted(_memory.values);
    }
    final db = await _db.executor;
    if (db != null) {
      try {
        final rows = await db.query(
          KomaDatabase.tableUpdateErrors,
          orderBy: 'occurred_at_ms DESC',
        );
        return [for (final r in rows) UpdateErrorEntry.fromSqlMap(r)];
      } catch (_) {}
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const [];
      final entries = <UpdateErrorEntry>[];
      decoded.forEach((_, v) {
        if (v is Map) {
          entries.add(UpdateErrorEntry.fromJson(Map<String, dynamic>.from(v)));
        }
      });
      return _sorted(entries);
    } catch (_) {
      return const [];
    }
  }

  Future<void> upsert(UpdateErrorEntry entry) async {
    if (inMemory) {
      _memory[entry.bookmarkKey] = entry;
      return;
    }
    final db = await _db.executor;
    if (db != null) {
      try {
        await db.insert(
          KomaDatabase.tableUpdateErrors,
          entry.toSqlMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        return;
      } catch (_) {}
    }
    final current = {for (final e in await loadAll()) e.bookmarkKey: e};
    current[entry.bookmarkKey] = entry;
    await _writePrefs(current);
  }

  Future<void> remove(String bookmarkKey) async {
    if (inMemory) {
      _memory.remove(bookmarkKey);
      return;
    }
    final db = await _db.executor;
    if (db != null) {
      try {
        await db.delete(
          KomaDatabase.tableUpdateErrors,
          where: 'bookmark_key = ?',
          whereArgs: [bookmarkKey],
        );
        return;
      } catch (_) {}
    }
    final current = {for (final e in await loadAll()) e.bookmarkKey: e};
    if (current.remove(bookmarkKey) != null) {
      await _writePrefs(current);
    }
  }

  Future<void> clearAll() async {
    if (inMemory) {
      _memory.clear();
      return;
    }
    final db = await _db.executor;
    if (db != null) {
      try {
        await db.delete(KomaDatabase.tableUpdateErrors);
        return;
      } catch (_) {}
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey);
    } catch (_) {}
  }

  Future<void> _writePrefs(Map<String, UpdateErrorEntry> map) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode({for (final e in map.entries) e.key: e.value.toJson()}),
      );
    } catch (_) {}
  }

  static List<UpdateErrorEntry> _sorted(Iterable<UpdateErrorEntry> items) =>
      items.toList()..sort((a, b) => b.occurredAtMs.compareTo(a.occurredAtMs));
}
