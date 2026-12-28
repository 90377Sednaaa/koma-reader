import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../models/chapter.dart';
import '../models/unified_manga_metadata.dart';
import 'chapter_source.dart';
import 'koma_database.dart';

/// Device-local registry of downloaded chapters, keyed by bookmark key.
///
/// The store is the single source of truth for what is on disk: the
/// download service writes files under `<root>/<key>/<chapterId>/<idx>.ext`
/// and records the chapter here only after ALL of its pages are on disk.
/// The stored page-url list is also what lets the reader resolve a
/// downloaded chapter with no network at all.
///
/// Everything lives under one SharedPreferences string key holding a
/// JSON-encoded map (LocalProgressStore idiom); every write re-encodes the
/// whole map - fine at personal-library scale. An in-memory url -> relative
/// path index is rebuilt on load and on every mutation so the download-
/// aware cache manager can resolve image urls to files synchronously.
class DownloadStore {
  DownloadStore({SharedPreferences? prefs, KomaDatabase? db})
      : _prefsOverride = prefs,
        _dbOverride = db;

  /// Storage key backing the whole registry.
  static const String storageKey = 'downloads';

  static final RegExp _sanitizeRe = RegExp(r'[^A-Za-z0-9._-]');
  static final RegExp _extRe = RegExp(r'^[a-z0-9]+$');

  /// Path segment sanitizer ensuring directory names are filesystem-safe.
  static String sanitize(String s) => s.replaceAll(_sanitizeRe, '_');

  final SharedPreferences? _prefsOverride;
  final KomaDatabase? _dbOverride;
  SharedPreferences? _prefs;
  bool _loaded = false;
  Future<void>? _loading;

  Map<String, Map<String, dynamic>> _titles = {};
  final Map<String, String> _urlPaths = {};

  bool get _useDatabase => _dbOverride != null || _prefsOverride == null;
  KomaDatabase get _db => _dbOverride ?? KomaDatabase.instance;

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  Future<Database?> _openSqlDb() async {
    if (!_useDatabase) return null;
    return _db.open();
  }

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    await load();
  }

  void _parseLegacyPayload(String raw, [Map<String, Map<String, dynamic>>? target]) {
    final dest = target ?? _titles;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      decoded.forEach((key, value) {
        if (value is Map<String, dynamic>) dest[key] = value;
      });
    } catch (_) {
      // Corrupt payloads degrade to an empty registry rather than crashing.
    }
  }

  /// Decodes persisted rows into memory. Safe to call repeatedly.
  Future<void> load() {
    if (_loaded) return Future<void>.value();
    final inflight = _loading;
    if (inflight != null) return inflight;
    final future = _loadInternal();
    _loading = future;
    return future.whenComplete(() {
      if (identical(_loading, future)) _loading = null;
    });
  }

  Future<void> _loadInternal() async {
    final nextTitles = <String, Map<String, dynamic>>{};

    final sqlDb = await _openSqlDb();
    if (sqlDb != null) {
      final titleRows = await sqlDb.query(KomaDatabase.tableDownloadTitles);
      for (final row in titleRows) {
        final key = row['bookmark_key'] as String? ?? '';
        if (key.isEmpty) continue;
        final record = <String, dynamic>{
          'sourceId': row['source_id'] as String? ?? '',
          'sourceKey': row['source_key'] as String? ?? '',
          'title': row['title'] as String? ?? '',
          'coverUrl': row['cover_url'] as String? ?? '',
          'chapters': <String, dynamic>{},
        };
        final metaJson = row['metadata_json'] as String?;
        if (metaJson != null && metaJson.isNotEmpty) {
          try {
            record['metadata'] = jsonDecode(metaJson);
          } catch (_) {}
        }
        final entryMetaJson = row['entry_meta_json'] as String?;
        if (entryMetaJson != null && entryMetaJson.isNotEmpty) {
          try {
            record['entryMeta'] = jsonDecode(entryMetaJson);
          } catch (_) {}
        }
        final allChaptersJson = row['all_chapters_json'] as String?;
        if (allChaptersJson != null && allChaptersJson.isNotEmpty) {
          try {
            record['allChapters'] = jsonDecode(allChaptersJson);
          } catch (_) {}
        }
        nextTitles[key] = record;
      }

      final chapterRows = await sqlDb.query(KomaDatabase.tableDownloads);
      for (final row in chapterRows) {
        final key = row['bookmark_key'] as String? ?? '';
        final chId = row['chapter_id'] as String? ?? '';
        if (key.isEmpty || chId.isEmpty) continue;
        final title = nextTitles.putIfAbsent(
          key,
          () => <String, dynamic>{
            'sourceId': '',
            'sourceKey': '',
            'title': '',
            'coverUrl': '',
            'chapters': <String, dynamic>{},
          },
        );
        List<dynamic> pages = const [];
        final pagesJson = row['pages_json'] as String?;
        if (pagesJson != null && pagesJson.isNotEmpty) {
          try {
            final decoded = jsonDecode(pagesJson);
            if (decoded is List) pages = decoded;
          } catch (_) {}
        }
        List<dynamic>? groups;
        final groupsJson = row['groups_json'] as String?;
        if (groupsJson != null && groupsJson.isNotEmpty) {
          try {
            final decoded = jsonDecode(groupsJson);
            if (decoded is List) groups = decoded;
          } catch (_) {}
        }
        (title['chapters'] as Map<String, dynamic>)[chId] = <String, dynamic>{
          'label': row['chapter_label'] as String? ?? '',
          'number': (row['chapter_number'] as num?)?.toDouble() ?? 0.0,
          'pages': pages,
          'groups': ?groups,
          'bytes': (row['bytes'] as num?)?.toInt() ?? 0,
          'downloadedAt': (row['downloaded_at_ms'] as num?)?.toInt() ?? 0,
        };
      }

      if (nextTitles.isEmpty) {
        // One-time migration for any unmigrated SharedPreferences/kv_store blob.
        final legacyRaw =
            await _db.readString(storageKey, legacyPrefs: _prefsOverride);
        if (legacyRaw != null && legacyRaw.isNotEmpty) {
          _parseLegacyPayload(legacyRaw, nextTitles);
          if (nextTitles.isNotEmpty) {
            await _writeAllSql(sqlDb, nextTitles);
          }
          await _db.remove(storageKey);
        }
      }

      _titles = nextTitles;
      _rebuildIndex();
      _loaded = true;
      return;
    }

    final String? raw;
    if (_useDatabase) {
      raw = await _db.readString(storageKey, legacyPrefs: _prefsOverride);
    } else {
      final prefs = await _ensurePrefs();
      raw = prefs.getString(storageKey);
    }
    if (raw != null && raw.isNotEmpty) {
      _parseLegacyPayload(raw, nextTitles);
    }
    _titles = nextTitles;
    _rebuildIndex();
    _loaded = true;
  }

  void _rebuildIndex() {
    _urlPaths.clear();
    _titles.forEach((key, title) {
      final chapters = title['chapters'];
      if (chapters is! Map<String, dynamic>) return;
      final safeKey = sanitize(key);
      chapters.forEach((chapterId, raw) {
        if (raw is! Map<String, dynamic>) return;
        final pages = raw['pages'];
        if (pages is! List) return;
        final safeChapterId = sanitize(chapterId);
        for (var i = 0; i < pages.length; i++) {
          _urlPaths['${pages[i]}'] = '$safeKey/$safeChapterId/$i${_extOf(pages[i])}';
        }
      });
    });
  }

  static String _extOf(Object url) {
    final clean = '$url'.split('?').first.split('#').first;
    final dot = clean.lastIndexOf('.');
    final slash = clean.lastIndexOf('/');
    if (dot > slash && dot >= 0) {
      final ext = clean.substring(dot + 1).toLowerCase();
      if (ext.length <= 5 && _extRe.hasMatch(ext)) {
        return '.$ext';
      }
    }
    return '.jpg';
  }

  Future<void> _persistLegacy() async {
    _rebuildIndex();
    final encoded = jsonEncode(_titles);
    if (_useDatabase) {
      await _db.writeString(storageKey, encoded, fallbackPrefs: _prefsOverride);
    } else {
      final prefs = await _ensurePrefs();
      await prefs.setString(storageKey, encoded);
    }
  }

  static Map<String, Object?> _titleToSqlRow(
    String key,
    Map<String, dynamic> record,
  ) =>
      {
        'bookmark_key': key,
        'source_id': '${record['sourceId'] ?? ''}',
        'source_key': '${record['sourceKey'] ?? ''}',
        'title': '${record['title'] ?? ''}',
        'cover_url': '${record['coverUrl'] ?? ''}',
        'metadata_json':
            record['metadata'] != null ? jsonEncode(record['metadata']) : null,
        'entry_meta_json': record['entryMeta'] != null
            ? jsonEncode(record['entryMeta'])
            : null,
        'all_chapters_json': record['allChapters'] != null
            ? jsonEncode(record['allChapters'])
            : null,
      };

  static Map<String, Object?> _chapterToSqlRow(
    String key,
    String chapterId,
    Map<String, dynamic> ch,
  ) =>
      {
        'bookmark_key': key,
        'chapter_id': chapterId,
        'chapter_label': '${ch['label'] ?? ''}',
        'chapter_number': (ch['number'] as num?)?.toDouble() ?? 0.0,
        'pages_json': jsonEncode(ch['pages'] ?? const []),
        'groups_json': ch['groups'] != null ? jsonEncode(ch['groups']) : null,
        'bytes': (ch['bytes'] as num?)?.toInt() ?? 0,
        'downloaded_at_ms': (ch['downloadedAt'] as num?)?.toInt() ?? 0,
      };

  static Future<void> _writeAllSql(
    Database db,
    Map<String, Map<String, dynamic>> titles,
  ) async {
    await db.transaction((txn) async {
      final batch = txn.batch();
      titles.forEach((key, record) {
        batch.insert(
          KomaDatabase.tableDownloadTitles,
          _titleToSqlRow(key, record),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        final chapters = record['chapters'];
        if (chapters is Map) {
          chapters.forEach((chId, chVal) {
            if (chId is String && chVal is Map<String, dynamic>) {
              batch.insert(
                KomaDatabase.tableDownloads,
                _chapterToSqlRow(key, chId, chVal),
                conflictAlgorithm: ConflictAlgorithm.replace,
              );
            }
          });
        }
      });
      await batch.commit(noResult: true);
    });
  }

  // ------------------------------------------------------------- queries

  /// Whether [chapterId] of [key] is fully downloaded.
  bool isDownloaded(String key, String chapterId) =>
      _titles[key]?['chapters']?[chapterId] != null;

  /// The stored page-url list for a downloaded chapter, else null. This is
  /// what the reader resolves offline instead of hitting the source.
  List<String>? pagesFor(String key, String chapterId) {
    final raw = _titles[key]?['chapters']?[chapterId]?['pages'];
    if (raw is! List) return null;
    return [for (final p in raw) '$p'];
  }

  /// The stored page GROUPS for a downloaded chapter, else null.
  ///
  /// A group is the list of image urls that make up ONE page. Sources that
  /// upload a page as several stacked chunks record more
  /// than one url per page; downloads recorded before that grouping existed
  /// fall back to one url per page.
  List<List<String>>? pageGroupsFor(String key, String chapterId) {
    final chapter = _titles[key]?['chapters']?[chapterId];
    if (chapter is! Map<String, dynamic>) return null;
    final groups = chapter['groups'];
    if (groups is List) {
      final parsed = <List<String>>[];
      for (final group in groups) {
        if (group is List) {
          parsed.add([for (final url in group) '$url']);
        }
      }
      if (parsed.isNotEmpty) return parsed;
    }
    final pages = pagesFor(key, chapterId);
    if (pages == null) return null;
    return [for (final url in pages) [url]];
  }

  /// The local file path (relative to the downloads root) serving [url],
  /// or null when the url is not part of any downloaded chapter.
  String? pathForUrl(String url) => _urlPaths[url];

  int chapterCount(String key) =>
      (_titles[key]?['chapters'] as Map<String, dynamic>? ?? const {}).length;

  int bytesFor(String key) {
    final chapters = _titles[key]?['chapters'] as Map<String, dynamic>?;
    if (chapters == null) return 0;
    var sum = 0;
    for (final raw in chapters.values) {
      if (raw is Map<String, dynamic>) {
        sum += (raw['bytes'] as num?)?.toInt() ?? 0;
      }
    }
    return sum;
  }

  /// Byte size stored for a single downloaded chapter, or `0` if absent.
  int bytesForChapter(String key, String chapterId) {
    final chapters = _titles[key]?['chapters'] as Map<String, dynamic>?;
    final raw = chapters?[chapterId];
    if (raw is Map<String, dynamic>) {
      return (raw['bytes'] as num?)?.toInt() ?? 0;
    }
    return 0;
  }

  /// Downloaded chapter IDs recorded under [key].
  List<String> chapterIdsFor(String key) {
    final chapters = _titles[key]?['chapters'] as Map<String, dynamic>?;
    if (chapters == null || chapters.isEmpty) return const [];
    return List<String>.unmodifiable(chapters.keys);
  }

  int get totalChapterCount {
    var sum = 0;
    _titles.forEach((key, _) => sum += chapterCount(key));
    return sum;
  }

  int get totalBytes {
    var sum = 0;
    _titles.forEach((key, _) => sum += bytesFor(key));
    return sum;
  }

  /// Title-level record (sourceId/title/coverUrl/chapters), or null.
  Map<String, dynamic>? titleOf(String key) => _titles[key];

  /// Unmodifiable view for UI consumers (Profile storage row).
  Map<String, Map<String, dynamic>> get titles =>
      Map.unmodifiable(_titles);

  /// Returns reconstructed Chapters for [key] from downloaded data, oldest first.
  List<Chapter> chaptersFor(String key) {
    final chaptersMap = _titles[key]?['chapters'] as Map<String, dynamic>?;
    if (chaptersMap == null || chaptersMap.isEmpty) return const [];
    final list = <Chapter>[];
    chaptersMap.forEach((chapterId, raw) {
      if (raw is! Map<String, dynamic>) return;
      final number = (raw['number'] as num?)?.toDouble() ?? 0.0;
      final label = raw['label'] as String?;
      final pages = raw['pages'] as List?;
      final downloadedAt = raw['downloadedAt'] as int?;
      list.add(Chapter(
        id: chapterId,
        number: number,
        title: label,
        pageCount: pages?.length ?? 0,
        publishedAt: downloadedAt != null
            ? DateTime.fromMillisecondsSinceEpoch(downloadedAt)
            : null,
      ));
    });
    list.sort((a, b) => a.number.compareTo(b.number));
    return list;
  }

  /// Returns the full cached chapter catalog for [key] (all chapters known
  /// when last synced online, merged with any downloaded chapters), oldest
  /// first. Falls back to [chaptersFor] for downloads created before catalog
  /// caching existed.
  List<Chapter> catalogChaptersFor(String key) {
    final downloaded = chaptersFor(key);
    final rawCatalog = _titles[key]?['allChapters'];
    if (rawCatalog is! List || rawCatalog.isEmpty) {
      return downloaded;
    }
    final byId = <String, Chapter>{};
    final ordered = <Chapter>[];
    for (final raw in rawCatalog) {
      if (raw is! Map) continue;
      final id = raw['id'] as String? ?? '';
      if (id.isEmpty) continue;
      final number = (raw['number'] as num?)?.toDouble() ?? 0.0;
      final title = raw['title'] as String?;
      final publishedAtMs = (raw['publishedAt'] as num?)?.toInt();
      final scanlator = raw['scanlator'] as String?;
      final official = raw['official'] is bool ? raw['official'] as bool : null;
      final pageCount = (raw['pageCount'] as num?)?.toInt() ?? 0;
      final ch = Chapter(
        id: id,
        number: number,
        title: title,
        publishedAt: publishedAtMs != null
            ? DateTime.fromMillisecondsSinceEpoch(publishedAtMs)
            : null,
        scanlator: scanlator,
        official: official,
        pageCount: pageCount,
      );
      byId[id] = ch;
      ordered.add(ch);
    }
    for (final dl in downloaded) {
      if (!byId.containsKey(dl.id)) {
        ordered.add(dl);
      }
    }
    return ordered;
  }

  /// Cached canonical metadata (tags, authors, synopsis, status, score, etc.)
  /// for a downloaded title, or null when none has been cached yet.
  UnifiedMangaMetadata? metadataFor(String key) {
    final raw = _titles[key]?['metadata'];
    if (raw is Map) {
      try {
        return UnifiedMangaMetadata.fromJson(Map<String, dynamic>.from(raw));
      } catch (_) {}
    }
    final entry = sourceEntryFor(key);
    if (entry != null &&
        (entry.genres.isNotEmpty ||
            entry.authors.isNotEmpty ||
            (entry.description?.trim().isNotEmpty ?? false))) {
      return UnifiedMangaMetadata.fromSourceEntry(entry);
    }
    return null;
  }

  /// Reconstructed SourceEntry for [key] from downloaded data, or null.
  SourceEntry? sourceEntryFor(String key) {
    final title = _titles[key];
    if (title == null) return null;
    final sourceId = title['sourceId'] as String? ?? '';
    final titleName = title['title'] as String? ?? '';
    final coverUrl = title['coverUrl'] as String? ?? '';
    var sourceKey = title['sourceKey'] as String? ?? '';
    if (sourceKey.isEmpty) {
      if (key.contains(':')) {
        sourceKey = key.substring(key.indexOf(':') + 1);
      } else {
        sourceKey = key;
      }
    }
    final entryMeta = title['entryMeta'] is Map
        ? Map<String, dynamic>.from(title['entryMeta'] as Map)
        : null;
    final metaJson = title['metadata'] is Map
        ? Map<String, dynamic>.from(title['metadata'] as Map)
        : null;
    final description = (entryMeta?['description'] as String?) ??
        (metaJson?['description'] as String?);
    final status = (entryMeta?['status'] as String?) ??
        (metaJson?['status'] as String?);
    final format = (entryMeta?['format'] as String?) ??
        (metaJson?['format'] as String?);
    final authors = ((entryMeta?['authors'] ?? metaJson?['authors']) as List?)
            ?.map((e) => '$e')
            .toList() ??
        const <String>[];
    final genres = ((entryMeta?['genres'] ?? metaJson?['genres']) as List?)
            ?.map((e) => '$e')
            .toList() ??
        const <String>[];

    return SourceEntry(
      sourceId: sourceId,
      key: sourceKey,
      title: titleName,
      coverUrl: coverUrl,
      description:
          description != null && description.isNotEmpty ? description : null,
      authors: authors,
      genres: genres,
      status: status != null && status.isNotEmpty ? status : null,
      format: format != null && format.isNotEmpty ? format : null,
    );
  }

  /// Finds the first downloaded title key matching [title] case-insensitively,
  /// or null if not found.
  String? findKeyByTitle(String title) {
    final needle = title.trim().toLowerCase();
    if (needle.isEmpty) return null;
    for (final entry in _titles.entries) {
      final t = (entry.value['title'] as String?)?.trim().toLowerCase() ?? '';
      if (t == needle) return entry.key;
    }
    return null;
  }

  // ------------------------------------------------------------- mutations

  /// Creates or refreshes the title-level record (keeps chapters & cached
  /// offline metadata/catalog).
  Future<void> recordTitle(
    String key, {
    required String sourceId,
    required String title,
    required String coverUrl,
    String? sourceKey,
  }) async {
    await _ensureLoaded();
    final existing = _titles[key];
    final effectiveCoverUrl = coverUrl.trim().isNotEmpty
        ? coverUrl.trim()
        : (existing?['coverUrl'] as String? ?? '');
    _titles[key] = {
      'sourceId': sourceId,
      'title': title,
      'coverUrl': effectiveCoverUrl,
      'sourceKey': sourceKey ?? existing?['sourceKey'] ?? '',
      'chapters': existing?['chapters'] ?? <String, dynamic>{},
      if (existing?['metadata'] != null) 'metadata': existing!['metadata'],
      if (existing?['entryMeta'] != null) 'entryMeta': existing!['entryMeta'],
      if (existing?['allChapters'] != null)
        'allChapters': existing!['allChapters'],
    };
    final sqlDb = await _openSqlDb();
    if (sqlDb != null) {
      await _upsertTitleSql(sqlDb, key, _titles[key]!);
      return;
    }
    await _persistLegacy();
  }

  /// Caches full manga metadata (tags, authors, synopsis, status, score) and
  /// the full chapter catalog for an already-downloaded title so Title Details
  /// renders completely offline.
  Future<void> recordTitleMetadata(
    String key, {
    UnifiedMangaMetadata? metadata,
    SourceEntry? entry,
    List<Chapter>? allChapters,
  }) async {
    await _ensureLoaded();
    final record = _titles[key];
    if (record == null) return;
    var changed = false;

    if (metadata != null) {
      record['metadata'] = metadata.toJson();
      changed = true;
    }
    if (entry != null &&
        (entry.genres.isNotEmpty ||
            entry.authors.isNotEmpty ||
            (entry.description?.trim().isNotEmpty ?? false) ||
            (entry.status?.trim().isNotEmpty ?? false))) {
      record['entryMeta'] = {
        if (entry.description != null) 'description': entry.description,
        if (entry.authors.isNotEmpty) 'authors': entry.authors,
        if (entry.genres.isNotEmpty) 'genres': entry.genres,
        if (entry.status != null) 'status': entry.status,
        if (entry.format != null) 'format': entry.format,
      };
      changed = true;
    }
    if (allChapters != null && allChapters.isNotEmpty) {
      record['allChapters'] = [
        for (final ch in allChapters)
          {
            'id': ch.id,
            'number': ch.number,
            if (ch.title != null) 'title': ch.title,
            if (ch.publishedAt != null)
              'publishedAt': ch.publishedAt!.millisecondsSinceEpoch,
            if (ch.scanlator != null) 'scanlator': ch.scanlator,
            if (ch.official != null) 'official': ch.official,
            if (ch.pageCount > 0) 'pageCount': ch.pageCount,
          },
      ];
      changed = true;
    }
    if (changed) {
      final sqlDb = await _openSqlDb();
      if (sqlDb != null) {
        await _upsertTitleSql(sqlDb, key, record);
        return;
      }
      await _persistLegacy();
    }
  }

  Future<void> _upsertTitleSql(
    DatabaseExecutor db,
    String key,
    Map<String, dynamic> record,
  ) async {
    final row = _titleToSqlRow(key, record);
    await db.rawInsert(
      '''
      INSERT INTO ${KomaDatabase.tableDownloadTitles} (
        bookmark_key, source_id, source_key, title, cover_url,
        metadata_json, entry_meta_json, all_chapters_json
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(bookmark_key) DO UPDATE SET
        source_id = excluded.source_id,
        source_key = excluded.source_key,
        title = excluded.title,
        cover_url = excluded.cover_url,
        metadata_json = excluded.metadata_json,
        entry_meta_json = excluded.entry_meta_json,
        all_chapters_json = excluded.all_chapters_json
      ''',
      [
        row['bookmark_key'],
        row['source_id'],
        row['source_key'],
        row['title'],
        row['cover_url'],
        row['metadata_json'],
        row['entry_meta_json'],
        row['all_chapters_json'],
      ],
    );
  }

  /// Marks [chapterId] fully downloaded (replaces any previous record).
  ///
  /// [pages] is the flat list of every image url of the chapter and
  /// [groups] the pages they make up - a source may upload one page as
  /// several stacked chunks, and only the grouping tells the reader which
  /// urls belong to the same page.
  Future<void> recordChapter(
    String key,
    String chapterId, {
    required String label,
    required double number,
    required List<String> pages,
    List<List<String>>? groups,
    required int bytes,
  }) async {
    await _ensureLoaded();
    final title = _titles[key];
    if (title == null) {
      throw StateError('recordTitle must run before recordChapter for $key');
    }
    final chapterMap = <String, dynamic>{
      'label': label,
      'number': number,
      'pages': List<String>.from(pages),
      if (groups != null)
        'groups': [for (final group in groups) List<String>.from(group)],
      'bytes': bytes,
      'downloadedAt': DateTime.now().millisecondsSinceEpoch,
    };
    (title['chapters'] as Map<String, dynamic>)[chapterId] = chapterMap;
    final safeKey = sanitize(key);
    final safeChapterId = sanitize(chapterId);
    for (var i = 0; i < pages.length; i++) {
      _urlPaths[pages[i]] = '$safeKey/$safeChapterId/$i${_extOf(pages[i])}';
    }
    final sqlDb = await _openSqlDb();
    if (sqlDb != null) {
      await sqlDb.insert(
        KomaDatabase.tableDownloads,
        _chapterToSqlRow(key, chapterId, chapterMap),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return;
    }
    await _persistLegacy();
  }

  Future<void> removeChapters(String key, Iterable<String> chapterIds) async {
    await _ensureLoaded();
    final chapters = _titles[key]?['chapters'] as Map<String, dynamic>?;
    if (chapters == null) return;
    final removed = <String>[];
    for (final chapterId in chapterIds) {
      if (chapters.remove(chapterId) != null) removed.add(chapterId);
    }
    if (removed.isEmpty) return;
    _rebuildIndex();
    final sqlDb = await _openSqlDb();
    if (sqlDb != null) {
      await sqlDb.transaction((txn) async {
        final batch = txn.batch();
        for (final chapterId in removed) {
          batch.delete(
            KomaDatabase.tableDownloads,
            where: 'bookmark_key = ? AND chapter_id = ?',
            whereArgs: [key, chapterId],
          );
        }
        await batch.commit(noResult: true);
      });
      return;
    }
    await _persistLegacy();
  }

  Future<void> removeChapter(String key, String chapterId) async {
    await removeChapters(key, [chapterId]);
  }

  Future<void> removeTitle(String key) async {
    await _ensureLoaded();
    if (_titles.remove(key) == null) return;
    _rebuildIndex();
    final sqlDb = await _openSqlDb();
    if (sqlDb != null) {
      await sqlDb.transaction((txn) async {
        await txn.delete(
          KomaDatabase.tableDownloads,
          where: 'bookmark_key = ?',
          whereArgs: [key],
        );
        await txn.delete(
          KomaDatabase.tableDownloadTitles,
          where: 'bookmark_key = ?',
          whereArgs: [key],
        );
      });
      return;
    }
    await _persistLegacy();
  }

  /// Moves registry entries recorded against a legacy document key onto the
  /// bookmark's canonical key.
  ///
  /// Registry only: the caller renames the on-disk directory, because this
  /// store does not know the download root. Idempotent - a key already absent
  /// is skipped. When both keys exist (a title downloaded before *and* after
  /// the duplicate), the chapter maps are unioned and the surviving record
  /// keeps the target's cached metadata.
  Future<void> rekey(Map<String, String> keyMap) async {
    if (keyMap.isEmpty) return;
    await _ensureLoaded();
    final removedOldKeys = <String>{};
    final updatedNewKeys = <String>{};
    var changed = false;
    for (final entry in keyMap.entries) {
      if (entry.key == entry.value) continue;
      final record = _titles.remove(entry.key);
      if (record == null) continue;
      final existing = _titles[entry.value];
      _titles[entry.value] =
          existing == null ? record : _mergeTitleRecords(existing, record);
      removedOldKeys.add(entry.key);
      updatedNewKeys.add(entry.value);
      changed = true;
    }
    if (!changed) return;
    _rebuildIndex();
    final sqlDb = await _openSqlDb();
    if (sqlDb != null) {
      await sqlDb.transaction((txn) async {
        final batch = txn.batch();
        for (final oldKey in removedOldKeys) {
          batch.delete(
            KomaDatabase.tableDownloads,
            where: 'bookmark_key = ?',
            whereArgs: [oldKey],
          );
          batch.delete(
            KomaDatabase.tableDownloadTitles,
            where: 'bookmark_key = ?',
            whereArgs: [oldKey],
          );
        }
        for (final newKey in updatedNewKeys) {
          final merged = _titles[newKey];
          if (merged == null) continue;
          batch.insert(
            KomaDatabase.tableDownloadTitles,
            _titleToSqlRow(newKey, merged),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          final chapters = merged['chapters'];
          if (chapters is Map) {
            chapters.forEach((chId, chVal) {
              if (chId is String && chVal is Map<String, dynamic>) {
                batch.insert(
                  KomaDatabase.tableDownloads,
                  _chapterToSqlRow(newKey, chId, chVal),
                  conflictAlgorithm: ConflictAlgorithm.replace,
                );
              }
            });
          }
        }
        await batch.commit(noResult: true);
      });
      return;
    }
    await _persistLegacy();
  }

  /// Target record wins; only the gaps it lacks are filled from [incoming].
  static Map<String, dynamic> _mergeTitleRecords(
    Map<String, dynamic> existing,
    Map<String, dynamic> incoming,
  ) {
    final merged = <String, dynamic>{...existing};
    for (final field in const ['sourceId', 'title', 'coverUrl', 'sourceKey']) {
      final value = merged[field];
      if ((value == null || '$value'.isEmpty) && incoming[field] != null) {
        merged[field] = incoming[field];
      }
    }
    for (final field in const ['metadata', 'entryMeta', 'allChapters']) {
      if (merged[field] == null && incoming[field] != null) {
        merged[field] = incoming[field];
      }
    }
    merged['chapters'] = <String, dynamic>{
      ...(incoming['chapters'] as Map<String, dynamic>? ?? const {}),
      // Existing entries already resolve against the target directory.
      ...(existing['chapters'] as Map<String, dynamic>? ?? const {}),
    };
    return merged;
  }

  Future<void> clearAll() async {
    await _ensureLoaded();
    _titles.clear();
    _urlPaths.clear();
    final sqlDb = await _openSqlDb();
    if (sqlDb != null) {
      await sqlDb.transaction((txn) async {
        await txn.delete(KomaDatabase.tableDownloads);
        await txn.delete(KomaDatabase.tableDownloadTitles);
      });
      await _db.remove(storageKey);
      return;
    }
    await _persistLegacy();
  }
}
