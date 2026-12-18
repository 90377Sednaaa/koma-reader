import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'chapter_source.dart';
import 'koma_database.dart';

/// One source's Home rails as they last painted.
///
/// This is a *display* snapshot, not a cache of truth: it exists so a cold
/// boot or a source switch can paint real covers on frame 0 while the live
/// fetch revalidates behind it. Entries are trimmed to what a card renders.
@immutable
class KomaSourceSnapshot {
  const KomaSourceSnapshot({
    this.trending = const [],
    this.newReleases = const [],
    this.recommended = const [],
    this.recentlyAdded = const [],
    this.savedAt,
  });

  final List<SourceEntry> trending;
  final List<SourceEntry> newReleases;
  final List<SourceEntry> recommended;
  final List<SourceEntry> recentlyAdded;
  final DateTime? savedAt;

  bool get isEmpty =>
      trending.isEmpty &&
      newReleases.isEmpty &&
      recommended.isEmpty &&
      recentlyAdded.isEmpty;

  KomaSourceSnapshot copyWith({
    List<SourceEntry>? trending,
    List<SourceEntry>? newReleases,
    List<SourceEntry>? recommended,
    List<SourceEntry>? recentlyAdded,
    DateTime? savedAt,
  }) {
    return KomaSourceSnapshot(
      trending: trending ?? this.trending,
      newReleases: newReleases ?? this.newReleases,
      recommended: recommended ?? this.recommended,
      recentlyAdded: recentlyAdded ?? this.recentlyAdded,
      savedAt: savedAt ?? this.savedAt,
    );
  }
}

/// Persists [KomaSourceSnapshot]s per source id under one SharedPreferences
/// key.
///
/// Written after every Home rail lands, read once per cold start. Everything
/// here is defensive: a half-written or hand-edited value must never block
/// boot, so any decode failure degrades to "no snapshot" instead of throwing.
class KomaFeedSnapshotStore {
  KomaFeedSnapshotStore({
    this.maxEntriesPerRail = defaultMaxEntriesPerRail,
    KomaDatabase? db,
  }) : _dbOverride = db;

  static const String prefsKey = 'koma_feed_snapshots_v1';

  /// Twenty cards is more than a rail shows before a scroll; storing the
  /// whole feed would multiply the boot decode for pixels nobody sees.
  static const int defaultMaxEntriesPerRail = 20;

  /// Bound stored source snapshots so cold boot never decodes an unbounded
  /// history of tried extensions.
  static const int maxStoredSources = 10;

  final int maxEntriesPerRail;
  final KomaDatabase? _dbOverride;

  KomaDatabase get _db => _dbOverride ?? KomaDatabase.instance;

  Map<String, dynamic>? _document;
  Future<Map<String, dynamic>>? _loading;
  Future<void> _writeTail = Future<void>.value();

  /// Every stored snapshot, keyed by source id. Never throws.
  Future<Map<String, KomaSourceSnapshot>> load() async {
    final document = await _ensureDocument();
    final snapshots = <String, KomaSourceSnapshot>{};
    for (final entry in document.entries) {
      final snapshot = _decodeSnapshot(entry.value);
      if (snapshot != null && !snapshot.isEmpty) {
        snapshots[entry.key] = snapshot;
      }
    }
    return snapshots;
  }

  /// Stores [snapshot] for [sourceId], merging into the existing document.
  ///
  /// Concurrent calls are safe: the document is mutated in memory in call
  /// order and writes are serialized, so four rails landing together cannot
  /// clobber each other.
  Future<void> saveSource(String sourceId, KomaSourceSnapshot snapshot) async {
    final document = await _ensureDocument();
    document[sourceId] = _encodeSnapshot(snapshot);
    if (document.length > maxStoredSources) {
      final ranked = document.entries.toList()
        ..sort((a, b) {
          final aRaw = a.value is Map ? a.value['savedAt'] : null;
          final bRaw = b.value is Map ? b.value['savedAt'] : null;
          final aMs = aRaw is String ? (DateTime.tryParse(aRaw)?.millisecondsSinceEpoch ?? 0) : 0;
          final bMs = bRaw is String ? (DateTime.tryParse(bRaw)?.millisecondsSinceEpoch ?? 0) : 0;
          return bMs.compareTo(aMs);
        });
      for (final stale in ranked.skip(maxStoredSources)) {
        if (stale.key != sourceId) {
          document.remove(stale.key);
        }
      }
    }
    final encoded = jsonEncode(document);
    _writeTail = _writeTail.then((_) async {
      try {
        await _db.writeString(prefsKey, encoded);
      } catch (e) {
        debugPrint('KomaFeedSnapshotStore write failed: $e');
      }
    });
    return _writeTail;
  }

  Future<Map<String, dynamic>> _ensureDocument() {
    final cached = _document;
    if (cached != null) return Future.value(cached);
    return _loading ??= _readDocument();
  }

  Future<Map<String, dynamic>> _readDocument() async {
    Map<String, dynamic> document = <String, dynamic>{};
    try {
      final raw = await _db.readString(prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          document = <String, dynamic>{
            for (final entry in decoded.entries)
              if (entry.key is String && entry.value is Map)
                entry.key as String: entry.value,
          };
        }
      }
    } catch (e) {
      // Corrupt JSON, a missing plugin, or a permissions error: a snapshot
      // is an optimization, so boot continues with nothing.
      debugPrint('KomaFeedSnapshotStore read failed: $e');
    }
    return _document = document;
  }

  Map<String, dynamic> _encodeSnapshot(KomaSourceSnapshot snapshot) => {
        'savedAt': (snapshot.savedAt ?? DateTime.now()).toIso8601String(),
        'trending': _encodeRail(snapshot.trending),
        'newReleases': _encodeRail(snapshot.newReleases),
        'recommended': _encodeRail(snapshot.recommended),
        'recentlyAdded': _encodeRail(snapshot.recentlyAdded),
      };

  List<Map<String, dynamic>> _encodeRail(List<SourceEntry> entries) => [
        for (final entry in entries.take(maxEntriesPerRail))
          _encodeEntry(entry),
      ];

  static Map<String, dynamic> _encodeEntry(SourceEntry entry) => {
        'sourceId': entry.sourceId,
        'key': entry.key,
        'title': entry.title,
        'coverUrl': entry.coverUrl,
        if (entry.description != null) 'description': entry.description,
        if (entry.authors.isNotEmpty) 'authors': entry.authors,
        if (entry.genres.isNotEmpty) 'genres': entry.genres,
        if (entry.status != null) 'status': entry.status,
        if (entry.format != null) 'format': entry.format,
        if (entry.externalIds.isNotEmpty) 'externalIds': entry.externalIds,
        if (entry.altTitles.isNotEmpty) 'altTitles': entry.altTitles,
      };

  KomaSourceSnapshot? _decodeSnapshot(Object? raw) {
    if (raw is! Map) return null;
    try {
      return KomaSourceSnapshot(
        trending: _decodeRail(raw['trending']),
        newReleases: _decodeRail(raw['newReleases']),
        recommended: _decodeRail(raw['recommended']),
        recentlyAdded: _decodeRail(raw['recentlyAdded']),
        savedAt: DateTime.tryParse(raw['savedAt'] as String? ?? ''),
      );
    } catch (_) {
      return null;
    }
  }

  List<SourceEntry> _decodeRail(Object? raw) {
    if (raw is! List) return const [];
    final entries = <SourceEntry>[];
    for (final item in raw.take(maxEntriesPerRail)) {
      final entry = _decodeEntry(item);
      if (entry != null) entries.add(entry);
    }
    return entries;
  }

  static SourceEntry? _decodeEntry(Object? raw) {
    if (raw is! Map) return null;
    final sourceId = raw['sourceId'];
    final key = raw['key'];
    final title = raw['title'];
    final coverUrl = raw['coverUrl'];
    if (sourceId is! String || key is! String || title is! String) return null;
    return SourceEntry(
      sourceId: sourceId,
      key: key,
      title: title,
      coverUrl: coverUrl is String ? coverUrl : '',
      description: raw['description'] as String?,
      authors: _stringList(raw['authors']),
      genres: _stringList(raw['genres']),
      status: raw['status'] as String?,
      format: raw['format'] as String?,
      externalIds: _stringMap(raw['externalIds']),
      altTitles: _stringList(raw['altTitles']),
    );
  }

  static List<String> _stringList(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final value in raw)
        if (value is String) value,
    ];
  }

  static Map<String, String> _stringMap(Object? raw) {
    if (raw is! Map) return const {};
    return {
      for (final entry in raw.entries)
        if (entry.key is String && entry.value is String)
          entry.key as String: entry.value as String,
    };
  }
}
