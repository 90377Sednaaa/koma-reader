import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'koma_database.dart';

/// Persisted per-source search query and serialized filter state.
@immutable
class SavedSearch {
  const SavedSearch({
    required this.id,
    required this.sourceId,
    required this.name,
    this.query = '',
    this.filters = const [],
    this.createdAtMs = 0,
  });

  final String id;
  final String sourceId;
  final String name;
  final String query;
  final List<Map<String, dynamic>> filters;
  final int createdAtMs;

  Map<String, dynamic> toJson() => {
        'id': id,
        'sourceId': sourceId,
        'name': name,
        'query': query,
        'filters': filters,
        'createdAtMs': createdAtMs,
      };

  static SavedSearch? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString().trim() ?? '';
    final sourceId = raw['sourceId']?.toString().trim() ?? '';
    final name = raw['name']?.toString().trim() ?? '';
    if (id.isEmpty || sourceId.isEmpty || name.isEmpty) return null;
    final rawFilters = raw['filters'];
    final filters = <Map<String, dynamic>>[];
    if (rawFilters is List) {
      for (final item in rawFilters) {
        if (item is Map) {
          filters.add(Map<String, dynamic>.from(item));
        }
      }
    }
    return SavedSearch(
      id: id,
      sourceId: sourceId,
      name: name,
      query: raw['query']?.toString() ?? '',
      filters: List.unmodifiable(filters),
      createdAtMs: (raw['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Local persistence store for per-source saved searches.
class SavedSearchStore extends ChangeNotifier {
  SavedSearchStore({
    KomaDatabase? db,
    SharedPreferences? prefs,
  })  : _dbOverride = db,
        _prefsOverride = prefs;

  static final SavedSearchStore instance = SavedSearchStore();

  static const String storageKey = 'koma_saved_searches_v1';

  final KomaDatabase? _dbOverride;
  final SharedPreferences? _prefsOverride;
  KomaDatabase get _db => _dbOverride ?? KomaDatabase.instance;

  final List<SavedSearch> _items = [];
  bool _loaded = false;
  Future<void>? _loading;

  bool get loaded => _loaded;
  List<SavedSearch> get all => List.unmodifiable(_items);

  Future<void> load({bool force = false}) {
    if (_loaded && !force) return Future<void>.value();
    return _loading ??= _loadInternal().whenComplete(() => _loading = null);
  }

  Future<void> _loadInternal() async {
    try {
      final raw = await _db.readString(
        storageKey,
        legacyPrefs: _prefsOverride,
      );
      _items.clear();
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final entry in decoded) {
            final parsed = SavedSearch.fromJson(entry);
            if (parsed != null) _items.add(parsed);
          }
        }
      }
      _items.sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
    } catch (e) {
      debugPrint('SavedSearchStore load failed: $e');
    }
    _loaded = true;
    notifyListeners();
  }

  List<SavedSearch> forSource(String sourceId) => List.unmodifiable(
        _items.where((s) => s.sourceId == sourceId),
      );

  SavedSearch? byId(String id) {
    for (final item in _items) {
      if (item.id == id) return item;
    }
    return null;
  }

  Future<void> save(SavedSearch item) async {
    await load();
    final idx = _items.indexWhere((e) => e.id == item.id);
    if (idx >= 0) {
      _items[idx] = item;
    } else {
      _items.insert(0, item);
    }
    _items.sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
    notifyListeners();
    await _persist();
  }

  Future<void> delete(String id) async {
    await load();
    final before = _items.length;
    _items.removeWhere((e) => e.id == id);
    if (_items.length == before) return;
    notifyListeners();
    await _persist();
  }

  Future<void> _persist() async {
    try {
      final encoded = jsonEncode([for (final item in _items) item.toJson()]);
      await _db.writeString(
        storageKey,
        encoded,
        fallbackPrefs: _prefsOverride,
      );
    } catch (e) {
      debugPrint('SavedSearchStore persist failed: $e');
    }
  }
}
