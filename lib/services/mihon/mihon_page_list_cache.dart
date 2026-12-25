import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../koma_database.dart';

/// How long a cached page list stays valid.
///
/// Page URLs are stable for the life of a chapter; the realistic change is a
/// re-upload that adds or replaces pages, which is rare and usually still
/// serves the old URLs. Twelve hours covers "read it yesterday, resumed
/// today" while keeping a stale re-upload from sticking around for long.
const Duration kMihonPageListTtl = Duration(hours: 12);

/// How many chapters' page lists are kept.
///
/// A reader holds one or two chapters at a time, so this is sized for
/// "the chapter I am reading plus the one I just left plus the neighbour I
/// pre-warmed", not for a whole library.
const int kMihonPageListMaxEntries = 24;

/// Cache key for one chapter's page list: `<sourceId>:<chapterUrl>`.
///
/// A leading `mihon_` adapter prefix is stripped so the key matches the
/// native host's own source-id normalization, exactly like
/// [mihonMemoKey]. The two layers must agree on identity or a cached list
/// written by one build would never be found by the next.
String mihonPageListKey(String sourceId, String chapterUrl) {
  final clean = sourceId.startsWith('mihon_') ? sourceId.substring(6) : sourceId;
  return '$clean:$chapterUrl';
}

/// Disk-backed cache of resolved page-image URLs, keyed per chapter.
///
/// Why this exists: `getPages` on a deferred-URL extension can spend tens of
/// seconds resolving every page's real image URL before it answers. That cost
/// is paid again on every reopen - resuming a chapter, stepping back into it,
/// or relaunching the app. The page list itself almost never changes, so the
/// second visit should not pay it at all.
///
/// Shape follows [MihonMemoStore]: reads are synchronous against an in-memory
/// map, so a cache hit adds no await to the reader's path; [load] is
/// single-flight; writes are best-effort and never throw into a read path.
/// The backing store is `KomaDatabase` rather than `SharedPreferences`
/// because a page list is far too big to rewrite the prefs XML for.
class MihonPageListCache {
  MihonPageListCache({
    KomaDatabase? db,
    DateTime Function()? clock,
    this.ttl = kMihonPageListTtl,
    this.maxEntries = kMihonPageListMaxEntries,
  })  : _dbOverride = db,
        _clock = clock ?? DateTime.now;

  /// Shared instance used by every [MihonSourceAdapter] that is not given
  /// its own (tests inject a private one so cases cannot leak into each
  /// other).
  static MihonPageListCache instance = MihonPageListCache();

  /// `kv_store` key backing the whole map.
  static const String storageKey = 'mihon_page_lists';

  final KomaDatabase? _dbOverride;
  final DateTime Function() _clock;
  final Duration ttl;
  final int maxEntries;

  KomaDatabase get _db => _dbOverride ?? KomaDatabase.instance;

  /// Insertion-ordered: the first key is the eviction candidate. A re-write
  /// refreshes recency by remove-then-insert.
  final Map<String, _PageListEntry> _entries = {};

  Future<void>? _loading;
  bool _loaded = false;
  Future<void>? _persistInFlight;
  bool _persistDirty = false;
  bool _clearedDuringPersist = false;

  /// Loads the persisted map. Idempotent and single-flight; entries written
  /// while the read is in flight win over disk (merge-under-memory), so an
  /// early write can never be clobbered by the load. Never throws.
  Future<void> load() {
    if (_loaded) return Future<void>.value();
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  Future<void> _load() async {
    if (_loaded) return;
    try {
      final raw = await _db.readString(storageKey);
      final disk = _decode(raw);
      if (disk.isNotEmpty) {
        // Place valid disk entries first, then overlay any in-memory entries
        // written before load completed so they both win and remain MRU.
        final inMemory = Map<String, _PageListEntry>.of(_entries);
        _entries
          ..clear()
          ..addEntries(disk.entries.where((e) => !_isExpired(e.value)))
          ..addAll(inMemory);
        _trimToLimit();
      }
      _loaded = true;
    } catch (_) {
      // A failed disk read leaves the in-memory layer in charge without
      // marking `_loaded = true`, so a transient read error won't let the next
      // write overwrite previously persisted entries.
    }
  }

  /// The cached page URLs for [chapterUrl], or null on a miss or an expired
  /// entry.
  ///
  /// Synchronous by design: the reader calls this on its page-loading path,
  /// and an await there would be a real cost on every chapter open.
  List<String>? read(String sourceId, String chapterUrl) {
    final key = mihonPageListKey(sourceId, chapterUrl);
    final entry = _entries[key];
    if (entry == null) return null;
    if (_isExpired(entry)) {
      // Drop it from memory; the next write persists the map without it.
      _entries.remove(key);
      return null;
    }
    // Refresh recency so the chapter being re-read is not the first evicted.
    _entries.remove(key);
    _entries[key] = entry;
    return List<String>.unmodifiable(entry.urls);
  }

  /// Records [urls] for one chapter and persists the map.
  ///
  /// An empty list is ignored: that is what a failed fetch returns, and
  /// caching it would make the failure sticky for [ttl].
  Future<void> write(
    String sourceId,
    String chapterUrl,
    List<String> urls,
  ) async {
    if (urls.isEmpty) return;
    final key = mihonPageListKey(sourceId, chapterUrl);
    final entry = _PageListEntry(
      timestampMs: _clock().millisecondsSinceEpoch,
      urls: List<String>.of(urls),
    );
    // Update memory immediately so synchronous reads hit even while an initial
    // load is still in flight, then wait for load() before persisting so disk
    // entries are merged rather than overwritten with a single row.
    _entries.remove(key);
    _entries[key] = entry;
    _trimToLimit();
    if (!_loaded) {
      await load();
    }
    await _persist();
  }

  /// Removes a single chapter's cached page list from memory and disk.
  Future<void> invalidate(String sourceId, String chapterUrl) async {
    if (!_loaded) await load();
    final key = mihonPageListKey(sourceId, chapterUrl);
    if (_entries.remove(key) == null) return;
    await _persist();
  }

  /// Drops every cached page list belonging to [sourceId] (e.g. after
  /// changing extension preferences or upgrading an extension).
  Future<void> invalidateSource(String sourceId) async {
    if (!_loaded) await load();
    final clean =
        sourceId.startsWith('mihon_') ? sourceId.substring(6) : sourceId;
    final prefix = '$clean:';
    final before = _entries.length;
    _entries.removeWhere((k, _) => k.startsWith(prefix));
    if (_entries.length == before) return;
    await _persist();
  }

  /// Drops every cached page list, in memory and on disk.
  Future<void> clear() async {
    await load();
    _entries.clear();
    _persistDirty = false;
    _clearedDuringPersist = true;
    final inFlight = _persistInFlight;
    if (inFlight != null) {
      await inFlight;
    }
    // A write that arrived while draining the previous persist owns disk now.
    if (_entries.isNotEmpty) return;
    try {
      await _db.remove(storageKey);
    } catch (_) {
      // Persistence is best-effort; memory governs this session.
    }
  }

  void _trimToLimit() {
    if (_entries.length <= maxEntries) return;
    _entries.removeWhere((_, entry) => _isExpired(entry));
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  bool _isExpired(_PageListEntry entry) {
    final written = DateTime.fromMillisecondsSinceEpoch(entry.timestampMs);
    return _clock().difference(written) > ttl;
  }

  Future<void> _persist() {
    _clearedDuringPersist = false;
    _persistDirty = true;
    final inFlight = _persistInFlight;
    if (inFlight != null) return inFlight;
    final future = _drainPersist();
    _persistInFlight = future;
    return future;
  }

  Future<void> _drainPersist() async {
    try {
      while (_persistDirty) {
        _persistDirty = false;
        if (_clearedDuringPersist) break;
        await _db.writeString(storageKey, jsonEncode(_encode()));
      }
    } catch (_) {
      // Persistence is best-effort; the in-memory map still serves this
      // session.
    } finally {
      _persistInFlight = null;
    }
  }

  Map<String, dynamic> _encode() => {
        for (final entry in _entries.entries)
          entry.key: {
            't': entry.value.timestampMs,
            'u': entry.value.urls,
          },
      };

  /// Decodes the persisted map, skipping malformed rows and empty url lists.
  /// A corrupt payload reads as empty - never a throw.
  Map<String, _PageListEntry> _decode(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      final out = <String, _PageListEntry>{};
      decoded.forEach((key, value) {
        if (value is! Map) return;
        final timestamp = value['t'];
        final rawUrls = value['u'];
        if (timestamp is! num || rawUrls is! List) return;
        final urls = <String>[
          for (final url in rawUrls)
            if (url is String && url.isNotEmpty) url,
        ];
        if (urls.isEmpty) return;
        out[key.toString()] = _PageListEntry(
          timestampMs: timestamp.toInt(),
          urls: urls,
        );
      });
      return out;
    } catch (_) {
      return const {};
    }
  }
}

@immutable
class _PageListEntry {
  const _PageListEntry({required this.timestampMs, required this.urls});

  final int timestampMs;
  final List<String> urls;
}
