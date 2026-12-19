import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../tracker/tracker_service_id.dart';

/// Persisted selection of which metadata databases power Koma's Suggestions.
///
/// Users can enable any combination of AniList, MyAnimeList (Jikan v4), and
/// Kitsu side by side, or narrow down to a single source. At least one source
/// always stays enabled.
class SuggestionsPreferences extends ChangeNotifier {
  SuggestionsPreferences({SharedPreferences? prefs}) : _prefsOverride = prefs;

  static SuggestionsPreferences? _instance;
  static SuggestionsPreferences get instance =>
      _instance ??= SuggestionsPreferences();

  @visibleForTesting
  static set instanceForTesting(SuggestionsPreferences? value) {
    _instance = value;
  }

  static const String storageKey = 'koma_suggestion_providers_v1';

  static final Set<TrackerServiceId> _defaultProviders =
      Set<TrackerServiceId>.unmodifiable(const {
    TrackerServiceId.anilist,
    TrackerServiceId.mal,
    TrackerServiceId.kitsu,
    TrackerServiceId.mangaupdates,
  });

  final SharedPreferences? _prefsOverride;
  SharedPreferences? _prefs;
  bool _loaded = false;
  Future<void>? _loadInFlight;

  Set<TrackerServiceId> _enabled = {
    TrackerServiceId.anilist,
    TrackerServiceId.mal,
    TrackerServiceId.kitsu,
    TrackerServiceId.mangaupdates,
  };

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  /// Canonical ordered list of enabled suggestion providers.
  List<TrackerServiceId> get orderedEnabledProviders => [
        for (final id in TrackerServiceId.values)
          if (_enabled.contains(id)) id,
      ];

  /// Unmodifiable view of enabled providers in canonical enum order.
  Set<TrackerServiceId> get enabledProviders =>
      UnmodifiableSetView<TrackerServiceId>(
        Set<TrackerServiceId>.from(orderedEnabledProviders),
      );

  bool isEnabled(TrackerServiceId id) => _enabled.contains(id);

  /// Deterministic sorted comma-joined key for caches and invalidation checks.
  String get cacheSignature {
    final ids = [for (final p in _enabled) p.id]..sort();
    return ids.join(',');
  }

  /// Human-readable summary used on settings rows.
  ///
  /// Single-provider mode uses `<Name> only` so it never duplicates bare
  /// tracker card headers such as `'AniList'`.
  String get summaryLabel {
    final ordered = orderedEnabledProviders;
    if (ordered.isEmpty) {
      return 'AniList only';
    }
    if (ordered.length == 1) {
      return '${ordered.first.displayName} only';
    }
    return [for (final p in ordered) p.shortLabel].join(' · ');
  }

  /// Idempotent load from [SharedPreferences].
  Future<void> load() {
    if (_loaded) return Future<void>.value();
    return _loadInFlight ??=
        _loadInternal().whenComplete(() => _loadInFlight = null);
  }

  Future<void> _loadInternal() async {
    try {
      final prefs = await _ensurePrefs();
      final rawList = prefs.getStringList(storageKey);
      if (rawList != null && rawList.isNotEmpty) {
        final parsed = <TrackerServiceId>{};
        for (final raw in rawList) {
          final id = TrackerServiceId.tryParse(raw);
          if (id != null && id.supportsSuggestions) {
            parsed.add(id);
          }
        }
        if (parsed.isNotEmpty) {
          _enabled = parsed;
        } else {
          _enabled = Set<TrackerServiceId>.from(_defaultProviders);
        }
      }
      _loaded = true;
      notifyListeners();
    } catch (_) {
      _loaded = true;
    }
  }

  /// Enables or disables [id]. Refuses to disable the last remaining provider
  /// and returns `false` without mutating state.
  Future<bool> setEnabled(TrackerServiceId id, bool enabled) async {
    if (!id.supportsSuggestions) return false;
    if (enabled) {
      if (_enabled.contains(id)) return true;
      _enabled = {..._enabled, id};
    } else {
      if (!_enabled.contains(id)) return true;
      if (_enabled.length <= 1) return false;
      _enabled = {
        for (final existing in _enabled)
          if (existing != id) existing,
      };
    }
    _loaded = true;
    notifyListeners();
    await _persist();
    return true;
  }

  /// Replaces the enabled provider set. Ignores empty sets and returns `false`.
  Future<bool> setEnabledProviders(Set<TrackerServiceId> providers) async {
    final valid = {
      for (final p in providers)
        if (p.supportsSuggestions) p,
    };
    if (valid.isEmpty) return false;
    if (setEquals(_enabled, valid)) return true;
    _enabled = valid;
    _loaded = true;
    notifyListeners();
    await _persist();
    return true;
  }

  Future<void> _persist() async {
    try {
      final prefs = await _ensurePrefs();
      await prefs.setStringList(
        storageKey,
        [for (final p in orderedEnabledProviders) p.id],
      );
    } catch (_) {
      // Persistence is best-effort; memory keeps serving this session.
    }
  }
}
