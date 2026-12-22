import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'koma_database.dart';

/// Supported rail types in the unified multi-source Feed view.
enum FeedKind {
  popular,
  latest,
  savedSearch;

  String get label => switch (this) {
        FeedKind.popular => 'Popular',
        FeedKind.latest => 'Latest',
        FeedKind.savedSearch => 'Saved search',
      };

  static FeedKind fromName(String? raw) {
    for (final kind in FeedKind.values) {
      if (kind.name == raw) return kind;
    }
    return FeedKind.popular;
  }
}

/// One pinned rail configuration in the unified Feed tab.
@immutable
class FeedEntryConfig {
  const FeedEntryConfig({
    required this.id,
    required this.sourceId,
    required this.kind,
    required this.label,
    this.savedSearchId,
  });

  final String id;
  final String sourceId;
  final FeedKind kind;
  final String? savedSearchId;
  final String label;

  bool sameTargetAs(FeedEntryConfig other) =>
      sourceId == other.sourceId &&
      kind == other.kind &&
      savedSearchId == other.savedSearchId;

  Map<String, dynamic> toJson() => {
        'id': id,
        'sourceId': sourceId,
        'kind': kind.name,
        if (savedSearchId != null) 'savedSearchId': savedSearchId,
        'label': label,
      };

  static FeedEntryConfig? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString().trim() ?? '';
    final sourceId = raw['sourceId']?.toString().trim() ?? '';
    final label = raw['label']?.toString().trim() ?? '';
    if (id.isEmpty || sourceId.isEmpty) return null;
    final kind = FeedKind.fromName(raw['kind']?.toString());
    final savedSearchId = raw['savedSearchId']?.toString().trim();
    return FeedEntryConfig(
      id: id,
      sourceId: sourceId,
      kind: kind,
      savedSearchId:
          (savedSearchId == null || savedSearchId.isEmpty) ? null : savedSearchId,
      label: label.isEmpty ? kind.label : label,
    );
  }
}

/// Local persistence store for the user's ordered multi-source Feed rails
/// (hard-capped at [maxFeeds] = 20 to keep memory and network traffic calm).
class FeedConfigStore extends ChangeNotifier {
  FeedConfigStore({
    KomaDatabase? db,
    SharedPreferences? prefs,
  })  : _dbOverride = db,
        _prefsOverride = prefs;

  static final FeedConfigStore instance = FeedConfigStore();

  static const String storageKey = 'koma_unified_feed_config_v1';
  static const int maxFeeds = 20;

  final KomaDatabase? _dbOverride;
  final SharedPreferences? _prefsOverride;
  KomaDatabase get _db => _dbOverride ?? KomaDatabase.instance;

  final List<FeedEntryConfig> _items = [];
  bool _loaded = false;
  Future<void>? _loading;

  bool get loaded => _loaded;
  bool get canAdd => _items.length < maxFeeds;
  List<FeedEntryConfig> get items => List.unmodifiable(_items);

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
            final parsed = FeedEntryConfig.fromJson(entry);
            if (parsed != null && _items.length < maxFeeds) {
              _items.add(parsed);
            }
          }
        }
      }
    } catch (e) {
      debugPrint('FeedConfigStore load failed: $e');
    }
    _loaded = true;
    notifyListeners();
  }

  /// Adds [item] if not already pinned and under the [maxFeeds] cap.
  /// Returns `true` when added, `false` when duplicate or at capacity.
  Future<bool> add(FeedEntryConfig item) async {
    await load();
    if (_items.any((e) => e.sameTargetAs(item))) return false;
    if (_items.length >= maxFeeds) return false;
    _items.add(item);
    notifyListeners();
    await _persist();
    return true;
  }

  Future<void> remove(String id) async {
    await load();
    final before = _items.length;
    _items.removeWhere((e) => e.id == id);
    if (_items.length == before) return;
    notifyListeners();
    await _persist();
  }

  Future<void> removeBySavedSearchId(String savedSearchId) async {
    await load();
    final before = _items.length;
    _items.removeWhere((e) => e.savedSearchId == savedSearchId);
    if (_items.length == before) return;
    notifyListeners();
    await _persist();
  }

  Future<void> reorder(
    int oldIndex,
    int newIndex, {
    bool adjustIndex = true,
  }) async {
    await load();
    if (oldIndex < 0 || oldIndex >= _items.length) return;
    if (adjustIndex && newIndex > oldIndex) newIndex--;
    if (newIndex < 0 || newIndex >= _items.length || oldIndex == newIndex) {
      return;
    }
    final moved = _items.removeAt(oldIndex);
    _items.insert(newIndex, moved);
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
      debugPrint('FeedConfigStore persist failed: $e');
    }
  }
}
