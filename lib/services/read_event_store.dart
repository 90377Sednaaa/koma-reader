import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'koma_database.dart';

/// One recorded completed-chapter occurrence: when a chapter finished,
/// for which title. The timestamp is what the stats screen adds over
/// the plain completed-chapter lists (which carry no dates).
class ReadEventEntry {
  const ReadEventEntry({
    required this.timestamp,
    required this.bookmarkKey,
    required this.chapterId,
  });

  final DateTime timestamp;
  final String bookmarkKey;
  final String chapterId;
}

/// Device-local log of completed chapters, fed from
/// [BookmarkProvider]'s chapter-completed broadcast.
///
/// One SharedPreferences string holding a compact JSON array of
/// `{ts, k, c}` entries. A chapter counts ONCE per title, ever -
/// re-reading or re-marking never inflates stats. A generous rolling cap
/// (20,000 entries) preserves multi-year history for yearly stats and
/// Unfold archives while keeping the blob bounded; corrupt payloads
/// degrade to empty rather than crashing.
class ReadEventStore {
  ReadEventStore({
    SharedPreferences? prefs,
    KomaDatabase? db,
    this.cap = 20000,
  })  : _prefsOverride = prefs,
        _dbOverride = db;

  /// Storage key backing the whole log.
  static const String storageKey = 'reading_events';

  /// Newest entries kept on write; oldest are pruned.
  final int cap;

  final SharedPreferences? _prefsOverride;
  final KomaDatabase? _dbOverride;
  SharedPreferences? _prefs;
  bool _loaded = false;

  final List<ReadEventEntry> _entries = [];
  final Set<String> _seen = {};

  bool get _useDatabase => _dbOverride != null || _prefsOverride == null;
  KomaDatabase get _db => _dbOverride ?? KomaDatabase.instance;

  /// Chronological (oldest first).
  List<ReadEventEntry> get entries => List.unmodifiable(_entries);

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  /// Decodes persisted entries into memory. Safe to call repeatedly;
  /// writes call it first so a stray early write cannot wipe the log.
  Future<void> load() async {
    _entries.clear();
    _seen.clear();
    final String? raw;
    if (_useDatabase) {
      raw = await _db.readString(storageKey, legacyPrefs: _prefsOverride);
    } else {
      final prefs = await _ensurePrefs();
      raw = prefs.getString(storageKey);
    }
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final element in decoded) {
            if (element is! Map) continue;
            final ts = element['ts']?.toString();
            final k = element['k']?.toString();
            final c = element['c']?.toString();
            if (ts == null || k == null || c == null || k.isEmpty) continue;
            final time = DateTime.tryParse(ts);
            if (time == null) continue;
            _entries.add(ReadEventEntry(
                timestamp: time, bookmarkKey: k, chapterId: c));
            _seen.add('$k\u0000$c');
          }
          _entries.sort((a, b) => a.timestamp.compareTo(b.timestamp));
        }
      } catch (_) {
        // Corrupt payloads degrade to an empty log; the next write
        // re-serializes whatever is in memory.
      }
    }
    _loaded = true;
  }

  /// Appends one completed-chapter occurrence unless this title+chapter
  /// was already recorded. Prunes to [cap] newest on write.
  Future<void> record(DateTime timestamp, String bookmarkKey,
      String chapterId) async {
    if (!_loaded) await load();
    final dedupeKey = '$bookmarkKey\u0000$chapterId';
    if (_seen.contains(dedupeKey)) return;
    _seen.add(dedupeKey);
    _entries.add(ReadEventEntry(
        timestamp: timestamp, bookmarkKey: bookmarkKey, chapterId: chapterId));
    _entries.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    while (_entries.length > cap) {
      final removed = _entries.removeAt(0);
      _seen.remove('${removed.bookmarkKey}\u0000${removed.chapterId}');
    }
    await _persist();
  }

  /// Appends many occurrences in ONE write.
  ///
  /// A restore replays a whole reading history. Recording those one at a time
  /// re-encoded and rewrote the entire log per row - O(n^2) on a large
  /// library. Duplicates within [events] and against the existing log are
  /// skipped, the list is sorted, pruned to [cap], and persisted once.
  Future<void> recordAll(Iterable<ReadEventEntry> events) async {
    if (!_loaded) await load();
    var changed = false;
    for (final event in events) {
      if (event.bookmarkKey.isEmpty) continue;
      final dedupeKey = '${event.bookmarkKey}\u0000${event.chapterId}';
      if (!_seen.add(dedupeKey)) continue;
      _entries.add(event);
      changed = true;
    }
    if (!changed) return;
    _entries.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    while (_entries.length > cap) {
      final removed = _entries.removeAt(0);
      _seen.remove('${removed.bookmarkKey}\u0000${removed.chapterId}');
    }
    await _persist();
  }

  /// Re-keys the log so events recorded against a legacy document key follow
  /// their bookmark onto its canonical key.
  ///
  /// Idempotent: entries whose key is absent from [keyMap] are skipped, so an
  /// interrupted migration can safely run again.
  Future<void> rekey(Map<String, String> keyMap) async {
    if (keyMap.isEmpty) return;
    if (!_loaded) await load();
    var changed = false;
    for (var i = 0; i < _entries.length; i++) {
      final entry = _entries[i];
      final target = keyMap[entry.bookmarkKey];
      if (target == null || target == entry.bookmarkKey) continue;
      _entries[i] = ReadEventEntry(
        timestamp: entry.timestamp,
        bookmarkKey: target,
        chapterId: entry.chapterId,
      );
      changed = true;
    }
    if (!changed) return;
    _seen
      ..clear()
      ..addAll(_entries.map((e) => '${e.bookmarkKey}\u0000${e.chapterId}'));
    await _persist();
  }

  /// Drops every reading event (replace-mode restore).
  Future<void> clear() async {
    if (!_loaded) await load();
    _entries.clear();
    _seen.clear();
    await _persist();
  }

  Future<void> _persist() async {
    final payload = jsonEncode([
      for (final e in _entries)
        {'ts': e.timestamp.toIso8601String(), 'k': e.bookmarkKey, 'c': e.chapterId},
    ]);
    try {
      if (_useDatabase) {
        await _db.writeString(storageKey, payload, fallbackPrefs: _prefsOverride);
      } else {
        final prefs = await _ensurePrefs();
        await prefs.setString(storageKey, payload);
      }
    } catch (_) {
      // Persistence is best-effort; memory keeps serving this session.
    }
  }
}
