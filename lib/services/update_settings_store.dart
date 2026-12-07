import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/chapter.dart';
import 'background_update_scheduler.dart';

/// Automatic background/lifecycle chapter update cadence.
enum AutoUpdateInterval {
  never,
  onLaunch,
  every6Hours,
  every12Hours,
  daily,
  every2Days;

  String get label => switch (this) {
        AutoUpdateInterval.never => 'Never',
        AutoUpdateInterval.onLaunch => 'Every launch',
        AutoUpdateInterval.every6Hours => 'Every 6 hours',
        AutoUpdateInterval.every12Hours => 'Every 12 hours',
        AutoUpdateInterval.daily => 'Every 24 hours',
        AutoUpdateInterval.every2Days => 'Every 2 days',
      };

  Duration? get duration => switch (this) {
        AutoUpdateInterval.never => null,
        AutoUpdateInterval.onLaunch => Duration.zero,
        AutoUpdateInterval.every6Hours => const Duration(hours: 6),
        AutoUpdateInterval.every12Hours => const Duration(hours: 12),
        AutoUpdateInterval.daily => const Duration(hours: 24),
        AutoUpdateInterval.every2Days => const Duration(hours: 48),
      };
}

/// Library reading statuses that can individually be included in or excluded
/// from automatic chapter update sweeps.
enum UpdateEligibleStatus {
  reading,
  planToRead,
  onHold,
  completed,
  dropped,
  unset;

  String get label => switch (this) {
        UpdateEligibleStatus.reading => 'Reading',
        UpdateEligibleStatus.planToRead => 'Plan to Read',
        UpdateEligibleStatus.onHold => 'On Hold',
        UpdateEligibleStatus.completed => 'Completed',
        UpdateEligibleStatus.dropped => 'Dropped',
        UpdateEligibleStatus.unset => 'No status',
      };

  String get description => switch (this) {
        UpdateEligibleStatus.reading => 'Series you are actively reading',
        UpdateEligibleStatus.planToRead => 'Saved series queued to read later',
        UpdateEligibleStatus.onHold => 'Series temporarily paused',
        UpdateEligibleStatus.completed =>
          'Titles marked Completed in your library',
        UpdateEligibleStatus.dropped => 'Titles marked Dropped in your library',
        UpdateEligibleStatus.unset => 'Saved titles without a reading status',
      };

  static const Set<UpdateEligibleStatus> defaultIncluded = {
    UpdateEligibleStatus.reading,
    UpdateEligibleStatus.planToRead,
    UpdateEligibleStatus.unset,
  };

  /// Maps a [Bookmark.status] string (case-insensitive) to its enum value.
  static UpdateEligibleStatus fromBookmarkStatus(String raw) {
    return switch (raw.trim().toLowerCase()) {
      'reading' => UpdateEligibleStatus.reading,
      'plantoread' || 'plan_to_read' => UpdateEligibleStatus.planToRead,
      'onhold' || 'on_hold' => UpdateEligibleStatus.onHold,
      'completed' => UpdateEligibleStatus.completed,
      'dropped' => UpdateEligibleStatus.dropped,
      _ => UpdateEligibleStatus.unset,
    };
  }
}

/// Persisted Mihon-style Smart Update rules, automatic check cadence,
/// user-configurable eligible reading statuses, global category exclusions,
/// notification preferences, and per-title release cadence + hiatus backoff.
class UpdateSettingsStore extends ChangeNotifier {
  UpdateSettingsStore({
    SharedPreferences? prefs,
    AutoUpdateInterval interval = AutoUpdateInterval.never,
    bool skipCompletedOrDropped = true,
    bool skipOnHold = true,
    bool skipWithUnread = true,
    bool skipNotStarted = true,
    bool useReleaseCadence = true,
    bool backgroundWifiOnly = true,
    bool backgroundChargingOnly = false,
    bool notifyOnNewChapters = true,
    bool hideNotificationContent = false,
    Set<UpdateEligibleStatus>? includedStatuses,
    Set<String> excludedCategories = const {},
    BackgroundUpdateScheduler? backgroundScheduler,
  })  : _prefsOverride = prefs,
        // ignore: prefer_initializing_formals
        _backgroundScheduler = backgroundScheduler,
        // ignore: prefer_initializing_formals
        _interval = interval,
        // ignore: prefer_initializing_formals
        _skipCompletedOrDropped = skipCompletedOrDropped,
        // ignore: prefer_initializing_formals
        _skipOnHold = skipOnHold,
        // ignore: prefer_initializing_formals
        _skipWithUnread = skipWithUnread,
        // ignore: prefer_initializing_formals
        _skipNotStarted = skipNotStarted,
        // ignore: prefer_initializing_formals
        _useReleaseCadence = useReleaseCadence,
        // ignore: prefer_initializing_formals
        _backgroundWifiOnly = backgroundWifiOnly,
        // ignore: prefer_initializing_formals
        _backgroundChargingOnly = backgroundChargingOnly,
        // ignore: prefer_initializing_formals
        _notifyOnNewChapters = notifyOnNewChapters,
        // ignore: prefer_initializing_formals
        _hideNotificationContent = hideNotificationContent,
        _includedStatuses = Set<UpdateEligibleStatus>.from(
          includedStatuses ??
              _deriveIncludedStatuses(
                skipOnHold: skipOnHold,
                skipCompletedOrDropped: skipCompletedOrDropped,
              ),
        ),
        _excludedCategories = Set<String>.from(excludedCategories);

  /// App-wide shared update settings instance.
  static final UpdateSettingsStore instance = UpdateSettingsStore();

  /// Maximum hiatus backoff interval (28 days, matching Mihon's cap).
  static const Duration maxBackoffInterval = Duration(days: 28);

  static const String _intervalKey = 'update_auto_interval';
  static const String _legacyAlertsKey = 'update_alerts';
  static const String _skipCompletedKey = 'update_skip_completed';
  static const String _skipOnHoldKey = 'update_skip_on_hold';
  static const String _skipUnreadKey = 'update_skip_unread';
  static const String _skipNotStartedKey = 'update_skip_not_started';
  static const String _useCadenceKey = 'update_use_cadence';
  static const String _bgWifiOnlyKey = 'update_bg_wifi_only';
  static const String _bgChargingOnlyKey = 'update_bg_charging_only';
  static const String _notifyNewChaptersKey = 'update_notify_new_chapters';
  static const String _hideNotificationContentKey =
      'update_hide_notification_content';
  static const String _includedStatusesKey = 'update_included_statuses_v1';
  static const String _excludedCategoriesKey = 'update_excluded_categories';
  static const String _nextDueMapKey = 'update_next_due_map';
  static const String _consecutiveMissesKey = 'update_consecutive_misses_v1';

  final SharedPreferences? _prefsOverride;
  final BackgroundUpdateScheduler? _backgroundScheduler;
  SharedPreferences? _prefs;
  bool _loaded = false;
  Future<void>? _loading;
  final Set<String> _dirtyKeys = {};

  AutoUpdateInterval _interval;
  bool _skipCompletedOrDropped;
  bool _skipOnHold;
  bool _skipWithUnread;
  bool _skipNotStarted;
  bool _useReleaseCadence;
  bool _backgroundWifiOnly;
  bool _backgroundChargingOnly;
  bool _notifyOnNewChapters;
  bool _hideNotificationContent;
  final Set<UpdateEligibleStatus> _includedStatuses;
  final Set<String> _excludedCategories;
  final Map<String, DateTime> _nextDueAt = {};
  final Map<String, int> _consecutiveMisses = {};

  AutoUpdateInterval get interval => _interval;
  bool get skipCompletedOrDropped => _skipCompletedOrDropped;
  bool get skipOnHold => !_includedStatuses.contains(UpdateEligibleStatus.onHold);
  bool get skipWithUnread => _skipWithUnread;
  bool get skipNotStarted => _skipNotStarted;
  bool get useReleaseCadence => _useReleaseCadence;
  bool get backgroundWifiOnly => _backgroundWifiOnly;
  bool get backgroundChargingOnly => _backgroundChargingOnly;
  bool get notifyOnNewChapters => _notifyOnNewChapters;
  bool get hideNotificationContent => _hideNotificationContent;
  Set<UpdateEligibleStatus> get includedStatuses =>
      Set.unmodifiable(_includedStatuses);
  Set<String> get excludedCategories => Set.unmodifiable(_excludedCategories);
  bool get loaded => _loaded;

  static Set<UpdateEligibleStatus> _deriveIncludedStatuses({
    required bool skipOnHold,
    required bool skipCompletedOrDropped,
  }) {
    return {
      UpdateEligibleStatus.reading,
      UpdateEligibleStatus.planToRead,
      UpdateEligibleStatus.unset,
      if (!skipOnHold) UpdateEligibleStatus.onHold,
      if (!skipCompletedOrDropped) UpdateEligibleStatus.completed,
      if (!skipCompletedOrDropped) UpdateEligibleStatus.dropped,
    };
  }

  /// True when a bookmark with [rawStatus] is allowed to be updated by the
  /// user's configured reading-status selection.
  bool isStatusIncluded(String rawStatus) =>
      _includedStatuses.contains(UpdateEligibleStatus.fromBookmarkStatus(rawStatus));

  /// Concise summary of the user's selected reading statuses for Settings UI.
  String get includedStatusesSummary {
    if (_includedStatuses.isEmpty) return 'None (all statuses skipped)';
    if (_includedStatuses.length == UpdateEligibleStatus.values.length) {
      return 'All statuses';
    }
    final ordered = [
      for (final status in UpdateEligibleStatus.values)
        if (_includedStatuses.contains(status)) status.label,
    ];
    return ordered.join(', ');
  }

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  Future<void> load() =>
      _loading ??= _loadInternal().whenComplete(() => _loading = null);

  Future<void> _loadInternal() async {
    if (_loaded) return;
    final prefs = await _ensurePrefs();

    if (!_dirtyKeys.contains(_intervalKey)) {
      final rawInterval = prefs.getString(_intervalKey);
      if (rawInterval != null) {
        _interval = AutoUpdateInterval.values.firstWhere(
          (v) => v.name == rawInterval,
          orElse: () => AutoUpdateInterval.never,
        );
      } else {
        // One-time migration from legacy `update_alerts`: genuine fresh installs
        // default to `Never` like Mihon, while existing installs that used
        // update alerts migrate once to `Every 12 hours`.
        final legacyAlerts = prefs.getBool(_legacyAlertsKey);
        final hasLegacyUpdateState =
            prefs.containsKey('last_updates_check') ||
            prefs.containsKey('persisted_updates') ||
            prefs.containsKey('known_latest_chapter');
        final shouldMigrateEnabled =
            legacyAlerts == true || (legacyAlerts == null && hasLegacyUpdateState);
        _interval = shouldMigrateEnabled
            ? AutoUpdateInterval.every12Hours
            : AutoUpdateInterval.never;
        try {
          await prefs.setString(_intervalKey, _interval.name);
        } catch (_) {}
      }
    }

    if (!_dirtyKeys.contains(_skipCompletedKey)) {
      _skipCompletedOrDropped = prefs.getBool(_skipCompletedKey) ?? true;
    }
    if (!_dirtyKeys.contains(_skipOnHoldKey)) {
      _skipOnHold = prefs.getBool(_skipOnHoldKey) ?? true;
    }
    if (!_dirtyKeys.contains(_skipUnreadKey)) {
      _skipWithUnread = prefs.getBool(_skipUnreadKey) ?? true;
    }
    if (!_dirtyKeys.contains(_skipNotStartedKey)) {
      _skipNotStarted = prefs.getBool(_skipNotStartedKey) ?? true;
    }
    if (!_dirtyKeys.contains(_useCadenceKey)) {
      _useReleaseCadence = prefs.getBool(_useCadenceKey) ?? true;
    }
    if (!_dirtyKeys.contains(_bgWifiOnlyKey)) {
      _backgroundWifiOnly = prefs.getBool(_bgWifiOnlyKey) ?? true;
    }
    if (!_dirtyKeys.contains(_bgChargingOnlyKey)) {
      _backgroundChargingOnly = prefs.getBool(_bgChargingOnlyKey) ?? false;
    }
    if (!_dirtyKeys.contains(_notifyNewChaptersKey)) {
      _notifyOnNewChapters = prefs.getBool(_notifyNewChaptersKey) ?? true;
    }
    if (!_dirtyKeys.contains(_hideNotificationContentKey)) {
      _hideNotificationContent =
          prefs.getBool(_hideNotificationContentKey) ?? false;
    }

    if (!_dirtyKeys.contains(_includedStatusesKey)) {
      final rawStatuses = prefs.getStringList(_includedStatusesKey);
      if (rawStatuses != null) {
        final parsed = <UpdateEligibleStatus>{};
        for (final name in rawStatuses) {
          for (final status in UpdateEligibleStatus.values) {
            if (status.name == name) {
              parsed.add(status);
              break;
            }
          }
        }
        _includedStatuses
          ..clear()
          ..addAll(parsed);
        _skipOnHold = !_includedStatuses.contains(UpdateEligibleStatus.onHold);
      } else {
        // Derive from legacy skip flags so existing installs preserve exact behavior.
        _includedStatuses
          ..clear()
          ..addAll(
            _deriveIncludedStatuses(
              skipOnHold: _skipOnHold,
              skipCompletedOrDropped: _skipCompletedOrDropped,
            ),
          );
      }
    }

    if (!_dirtyKeys.contains(_excludedCategoriesKey)) {
      final excluded = prefs.getStringList(_excludedCategoriesKey);
      _excludedCategories
        ..clear()
        ..addAll(excluded ?? const []);
    }

    final rawDue = prefs.getString(_nextDueMapKey);
    if (rawDue != null && rawDue.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawDue) as Map<String, dynamic>;
        for (final entry in decoded.entries) {
          final parsed = DateTime.tryParse(entry.value.toString());
          if (parsed != null) {
            _nextDueAt.putIfAbsent(entry.key, () => parsed);
          }
        }
      } catch (_) {}
    }

    final rawMisses = prefs.getString(_consecutiveMissesKey);
    if (rawMisses != null && rawMisses.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawMisses) as Map<String, dynamic>;
        for (final entry in decoded.entries) {
          final count = (entry.value as num?)?.toInt() ?? 0;
          if (count > 0) {
            _consecutiveMisses.putIfAbsent(entry.key, () => count);
          }
        }
      } catch (_) {}
    }

    _loaded = true;
    notifyListeners();
    unawaited(_syncBackgroundSchedule());
  }

  Future<void> _syncBackgroundSchedule() async {
    final scheduler =
        _backgroundScheduler ?? BackgroundUpdateScheduler.instance;
    await scheduler.syncSchedule(
      interval: _interval,
      wifiOnly: _backgroundWifiOnly,
      chargingOnly: _backgroundChargingOnly,
    );
  }

  /// True when an automatic update check should run given [lastCheck].
  bool shouldRunAutomaticUpdate({DateTime? lastCheck, DateTime? now}) {
    if (_interval == AutoUpdateInterval.onLaunch) return true;
    final cadence = _interval.duration;
    if (cadence == null) return false;
    if (lastCheck == null) return true;
    return (now ?? DateTime.now()).difference(lastCheck) >= cadence;
  }

  DateTime? nextDueAtFor(String bookmarkKey) => _nextDueAt[bookmarkKey];

  /// Consecutive update sweeps for [bookmarkKey] that returned no new chapters.
  int consecutiveMissesFor(String bookmarkKey) =>
      _consecutiveMisses[bookmarkKey] ?? 0;

  /// Estimates the next expected release cooldown from recent chapter dates,
  /// clamped between 6 hours and 7 days (defaults to 6 hours if timestamps are
  /// unavailable).
  static Duration estimateReleaseInterval(List<Chapter> chapters) {
    final dated = chapters
        .where((c) => c.publishedAt != null)
        .map((c) => c.publishedAt!)
        .toList()
      ..sort();
    if (dated.length < 2) return const Duration(hours: 6);

    final start = max(0, dated.length - 6);
    final recent = dated.sublist(start);
    final gaps = <int>[];
    for (var i = 1; i < recent.length; i++) {
      final hours = recent[i].difference(recent[i - 1]).inHours;
      if (hours > 0) gaps.add(hours);
    }
    if (gaps.isEmpty) return const Duration(hours: 6);
    gaps.sort();
    final medianHours = gaps[gaps.length ~/ 2];
    final clampedHours = medianHours.clamp(6, 24 * 7);
    return Duration(hours: clampedHours);
  }

  /// Computes the next automatic check time for a series, anchored to the
  /// latest chapter's publish timestamp when available so checking late in a
  /// release cycle never pushes the next check past the upcoming release.
  ///
  /// When [consecutiveMisses] > 0 (a dormant/hiatus title whose checks keep
  /// finding nothing), applies exponential backoff (`baseInterval * 2^min(misses, 4)`,
  /// capped at [maxBackoffInterval] = 28 days) so stopped titles do not poll
  /// every 6 hours forever.
  static DateTime estimateNextDueAt(
    List<Chapter> chapters, {
    DateTime? now,
    int consecutiveMisses = 0,
  }) {
    final current = now ?? DateTime.now();
    final interval = estimateReleaseInterval(chapters);

    if (consecutiveMisses > 0) {
      final exponent = consecutiveMisses.clamp(1, 4);
      final factor = 1 << exponent; // 2x, 4x, 8x, 16x
      final backedOffHours =
          (interval.inHours * factor).clamp(6, maxBackoffInterval.inHours);
      return current.add(Duration(hours: backedOffHours));
    }

    DateTime? latestPublished;
    for (final c in chapters) {
      final ts = c.publishedAt;
      if (ts != null && (latestPublished == null || ts.isAfter(latestPublished))) {
        latestPublished = ts;
      }
    }
    if (latestPublished == null || latestPublished.isAfter(current)) {
      return current.add(interval);
    }
    final predicted = latestPublished.add(interval);
    final minDue = current.add(const Duration(hours: 6));
    final maxDue = current.add(const Duration(days: 7));
    if (predicted.isBefore(minDue)) return minDue;
    if (predicted.isAfter(maxDue)) return maxDue;
    return predicted;
  }

  /// Stores predicted next check timestamps for a batch of checked titles.
  Future<void> recordNextDueBatch(Map<String, DateTime> nextDueUpdates) async {
    if (nextDueUpdates.isEmpty) return;
    _nextDueAt.addAll(nextDueUpdates);
    await _persistNextDueMap();
  }

  /// Stores updated consecutive empty-check counts for a batch of titles
  /// (values `<= 0` reset and clear the backoff counter).
  Future<void> recordConsecutiveMissesBatch(Map<String, int> missUpdates) async {
    if (missUpdates.isEmpty) return;
    var changed = false;
    for (final entry in missUpdates.entries) {
      if (entry.value <= 0) {
        if (_consecutiveMisses.remove(entry.key) != null) {
          changed = true;
        }
      } else {
        if (_consecutiveMisses[entry.key] != entry.value) {
          _consecutiveMisses[entry.key] = entry.value;
          changed = true;
        }
      }
    }
    if (changed) {
      await _persistConsecutiveMissesMap();
    }
  }

  /// Clears stored next-due and hiatus-backoff state for [bookmarkKey] (e.g.
  /// when a title is removed from Library so re-adding it never inherits a
  /// stale future cooldown).
  Future<void> clearNextDueFor(String bookmarkKey) async {
    final removedDue = _nextDueAt.remove(bookmarkKey) != null;
    final removedMisses = _consecutiveMisses.remove(bookmarkKey) != null;
    if (removedDue) {
      await _persistNextDueMap();
    }
    if (removedMisses) {
      await _persistConsecutiveMissesMap();
    }
  }

  /// Prunes stale entries from `_nextDueAt` and `_consecutiveMisses` that no
  /// longer belong to [validKeys].
  Future<void> pruneTrackingMaps(Set<String> validKeys) async {
    final dueBefore = _nextDueAt.length;
    _nextDueAt.removeWhere((k, _) => !validKeys.contains(k));
    final missesBefore = _consecutiveMisses.length;
    _consecutiveMisses.removeWhere((k, _) => !validKeys.contains(k));

    if (_nextDueAt.length != dueBefore) {
      await _persistNextDueMap();
    }
    if (_consecutiveMisses.length != missesBefore) {
      await _persistConsecutiveMissesMap();
    }
  }

  Future<void> _persistNextDueMap() async {
    try {
      final prefs = await _ensurePrefs();
      final encoded = {
        for (final entry in _nextDueAt.entries)
          entry.key: entry.value.toIso8601String(),
      };
      await prefs.setString(_nextDueMapKey, jsonEncode(encoded));
    } catch (_) {}
  }

  Future<void> _persistConsecutiveMissesMap() async {
    try {
      final prefs = await _ensurePrefs();
      await prefs.setString(
        _consecutiveMissesKey,
        jsonEncode(_consecutiveMisses),
      );
    } catch (_) {}
  }

  Future<void> _persistIncludedStatuses() async {
    try {
      final prefs = await _ensurePrefs();
      await prefs.setStringList(
        _includedStatusesKey,
        _includedStatuses.map((s) => s.name).toList()..sort(),
      );
    } catch (_) {}
  }

  Future<void> setInterval(AutoUpdateInterval value) async {
    if (_loaded && _interval == value) return;
    _dirtyKeys.add(_intervalKey);
    _interval = value;
    notifyListeners();
    try {
      final prefs = await _ensurePrefs();
      await prefs.setString(_intervalKey, value.name);
      await prefs.setBool(_legacyAlertsKey, value != AutoUpdateInterval.never);
    } catch (_) {}
    await _syncBackgroundSchedule();
  }

  Future<void> setBackgroundWifiOnly(bool value) async {
    if (_loaded && _backgroundWifiOnly == value) return;
    _dirtyKeys.add(_bgWifiOnlyKey);
    _backgroundWifiOnly = value;
    notifyListeners();
    await _saveBool(_bgWifiOnlyKey, value);
    await _syncBackgroundSchedule();
  }

  Future<void> setBackgroundChargingOnly(bool value) async {
    if (_loaded && _backgroundChargingOnly == value) return;
    _dirtyKeys.add(_bgChargingOnlyKey);
    _backgroundChargingOnly = value;
    notifyListeners();
    await _saveBool(_bgChargingOnlyKey, value);
    await _syncBackgroundSchedule();
  }

  Future<void> setNotifyOnNewChapters(bool value) async {
    if (_loaded && _notifyOnNewChapters == value) return;
    _dirtyKeys.add(_notifyNewChaptersKey);
    _notifyOnNewChapters = value;
    notifyListeners();
    await _saveBool(_notifyNewChaptersKey, value);
  }

  Future<void> setHideNotificationContent(bool value) async {
    if (_loaded && _hideNotificationContent == value) return;
    _dirtyKeys.add(_hideNotificationContentKey);
    _hideNotificationContent = value;
    notifyListeners();
    await _saveBool(_hideNotificationContentKey, value);
  }

  /// Includes or excludes an individual reading [status] from automatic
  /// chapter update checks.
  Future<void> toggleIncludedStatus(
    UpdateEligibleStatus status,
    bool included,
  ) async {
    final changed = included
        ? _includedStatuses.add(status)
        : _includedStatuses.remove(status);
    if (!changed && _dirtyKeys.contains(_includedStatusesKey)) return;
    _dirtyKeys.add(_includedStatusesKey);
    if (status == UpdateEligibleStatus.onHold) {
      _dirtyKeys.add(_skipOnHoldKey);
      _skipOnHold = !included;
    }
    notifyListeners();
    await _persistIncludedStatuses();
    if (status == UpdateEligibleStatus.onHold) {
      await _saveBool(_skipOnHoldKey, _skipOnHold);
    }
  }

  /// Replaces the full set of included reading statuses at once.
  Future<void> setIncludedStatuses(Set<UpdateEligibleStatus> statuses) async {
    _dirtyKeys.add(_includedStatusesKey);
    _dirtyKeys.add(_skipOnHoldKey);
    _includedStatuses
      ..clear()
      ..addAll(statuses);
    _skipOnHold = !_includedStatuses.contains(UpdateEligibleStatus.onHold);
    notifyListeners();
    await _persistIncludedStatuses();
    await _saveBool(_skipOnHoldKey, _skipOnHold);
  }

  Future<void> setSkipCompletedOrDropped(bool value) async {
    if (_loaded && _skipCompletedOrDropped == value) return;
    _dirtyKeys.add(_skipCompletedKey);
    _dirtyKeys.add(_includedStatusesKey);
    _skipCompletedOrDropped = value;
    if (value) {
      _includedStatuses
        ..remove(UpdateEligibleStatus.completed)
        ..remove(UpdateEligibleStatus.dropped);
    } else {
      _includedStatuses
        ..add(UpdateEligibleStatus.completed)
        ..add(UpdateEligibleStatus.dropped);
    }
    notifyListeners();
    await _saveBool(_skipCompletedKey, value);
    await _persistIncludedStatuses();
  }

  Future<void> setSkipOnHold(bool value) async {
    if (_loaded && skipOnHold == value) return;
    _dirtyKeys.add(_skipOnHoldKey);
    _dirtyKeys.add(_includedStatusesKey);
    _skipOnHold = value;
    if (value) {
      _includedStatuses.remove(UpdateEligibleStatus.onHold);
    } else {
      _includedStatuses.add(UpdateEligibleStatus.onHold);
    }
    notifyListeners();
    await _saveBool(_skipOnHoldKey, value);
    await _persistIncludedStatuses();
  }

  Future<void> setSkipWithUnread(bool value) async {
    if (_loaded && _skipWithUnread == value) return;
    _dirtyKeys.add(_skipUnreadKey);
    _skipWithUnread = value;
    notifyListeners();
    await _saveBool(_skipUnreadKey, value);
  }

  Future<void> setSkipNotStarted(bool value) async {
    if (_loaded && _skipNotStarted == value) return;
    _dirtyKeys.add(_skipNotStartedKey);
    _skipNotStarted = value;
    notifyListeners();
    await _saveBool(_skipNotStartedKey, value);
  }

  Future<void> setUseReleaseCadence(bool value) async {
    if (_loaded && _useReleaseCadence == value) return;
    _dirtyKeys.add(_useCadenceKey);
    _useReleaseCadence = value;
    notifyListeners();
    await _saveBool(_useCadenceKey, value);
  }

  Future<void> toggleCategoryExcluded(String category, bool excluded) async {
    final changed = excluded
        ? _excludedCategories.add(category)
        : _excludedCategories.remove(category);
    if (!changed) return;
    _dirtyKeys.add(_excludedCategoriesKey);
    notifyListeners();
    try {
      final prefs = await _ensurePrefs();
      await prefs.setStringList(
        _excludedCategoriesKey,
        _excludedCategories.toList()..sort(),
      );
    } catch (_) {}
  }

  Future<void> _saveBool(String key, bool value) async {
    try {
      final prefs = await _ensurePrefs();
      await prefs.setBool(key, value);
    } catch (_) {}
  }
}
