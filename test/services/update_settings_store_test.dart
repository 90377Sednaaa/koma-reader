import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/chapter.dart';
import 'package:koma/services/update_settings_store.dart';

void main() {
  test('fresh install defaults to Never with Mihon Smart Update defaults', () async {
    SharedPreferences.setMockInitialValues({});
    final store = UpdateSettingsStore();
    await store.load();

    expect(store.interval, AutoUpdateInterval.never);
    expect(store.skipCompletedOrDropped, isTrue);
    expect(store.skipOnHold, isTrue);
    expect(store.skipWithUnread, isTrue);
    expect(store.skipNotStarted, isTrue);
    expect(store.useReleaseCadence, isTrue);
    expect(store.excludedCategories, isEmpty);
    expect(store.shouldRunAutomaticUpdate(lastCheck: null), isFalse);
  });

  test('migrates legacy update_alerts=true installs once to every12Hours', () async {
    SharedPreferences.setMockInitialValues({
      'update_alerts': true,
    });
    final store = UpdateSettingsStore();
    await store.load();

    expect(store.interval, AutoUpdateInterval.every12Hours);
    expect(store.shouldRunAutomaticUpdate(lastCheck: null), isTrue);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('update_auto_interval'), 'every12Hours');
  });

  test('migrates existing installs with persisted update state to every12Hours', () async {
    SharedPreferences.setMockInitialValues({
      'last_updates_check': DateTime(2026, 1, 1).toIso8601String(),
    });
    final store = UpdateSettingsStore();
    await store.load();

    expect(store.interval, AutoUpdateInterval.every12Hours);
  });

  test('legacy update_alerts=false stays Never', () async {
    SharedPreferences.setMockInitialValues({
      'update_alerts': false,
      'last_updates_check': DateTime(2026, 1, 1).toIso8601String(),
    });
    final store = UpdateSettingsStore();
    await store.load();

    expect(store.interval, AutoUpdateInterval.never);
  });

  test('shouldRunAutomaticUpdate respects interval duration', () async {
    SharedPreferences.setMockInitialValues({});
    final store = UpdateSettingsStore();
    await store.load();
    await store.setInterval(AutoUpdateInterval.every6Hours);

    final now = DateTime(2026, 11, 28, 12, 0);
    expect(
      store.shouldRunAutomaticUpdate(
        lastCheck: now.subtract(const Duration(hours: 5)),
        now: now,
      ),
      isFalse,
    );
    expect(
      store.shouldRunAutomaticUpdate(
        lastCheck: now.subtract(const Duration(hours: 6)),
        now: now,
      ),
      isTrue,
    );
  });

  test('persists smart update toggles, excluded categories, and next-due timestamps', () async {
    SharedPreferences.setMockInitialValues({});
    final store = UpdateSettingsStore();
    await store.load();

    await store.setInterval(AutoUpdateInterval.daily);
    await store.setSkipOnHold(false);
    await store.setSkipWithUnread(false);
    await store.setSkipNotStarted(false);
    await store.setSkipCompletedOrDropped(false);
    await store.setUseReleaseCadence(false);
    await store.toggleCategoryExcluded('On Hold', true);
    await store.toggleCategoryExcluded('Completed', true);
    await store.toggleCategoryExcluded('Completed', false);
    final due = DateTime(2026, 11, 29, 8, 0);
    await store.recordNextDueBatch({'wc:one': due});

    final reloaded = UpdateSettingsStore();
    await reloaded.load();
    expect(reloaded.interval, AutoUpdateInterval.daily);
    expect(reloaded.skipOnHold, isFalse);
    expect(reloaded.skipWithUnread, isFalse);
    expect(reloaded.skipNotStarted, isFalse);
    expect(reloaded.skipCompletedOrDropped, isFalse);
    expect(reloaded.useReleaseCadence, isFalse);
    expect(reloaded.excludedCategories, {'On Hold'});
    expect(reloaded.nextDueAtFor('wc:one'), due);
  });

  test('estimateReleaseInterval infers median cadence clamped between 6h and 7d', () {
    expect(
      UpdateSettingsStore.estimateReleaseInterval(const []),
      const Duration(hours: 6),
    );

    final weekly = List.generate(
      4,
      (i) => Chapter(
        id: 'c$i',
        number: i + 1,
        publishedAt: DateTime(2026, 1, 1).add(Duration(days: i * 7)),
      ),
    );
    expect(
      UpdateSettingsStore.estimateReleaseInterval(weekly),
      const Duration(days: 7),
    );

    final monthly = List.generate(
      3,
      (i) => Chapter(
        id: 'm$i',
        number: i + 1,
        publishedAt: DateTime(2026, 1, 1).add(Duration(days: i * 30)),
      ),
    );
    expect(
      UpdateSettingsStore.estimateReleaseInterval(monthly),
      const Duration(days: 7),
    );
  });

  test('estimateNextDueAt anchors to latest chapter publish date with 6h overdue floor', () {
    final now = DateTime(2026, 1, 28, 12, 0);
    // Weekly series whose latest chapter dropped 6 days ago -> due tomorrow!
    final weekly = [
      Chapter(id: 'c1', number: 1, publishedAt: DateTime(2026, 1, 8, 12, 0)),
      Chapter(id: 'c2', number: 2, publishedAt: DateTime(2026, 1, 15, 12, 0)),
      Chapter(id: 'c3', number: 3, publishedAt: DateTime(2026, 1, 22, 12, 0)),
    ];
    expect(
      UpdateSettingsStore.estimateNextDueAt(weekly, now: now),
      DateTime(2026, 1, 29, 12, 0),
    );

    // Overdue weekly series (last chapter 10 days ago) -> re-check in 6h, not 7d.
    final overdueNow = DateTime(2026, 2, 1, 12, 0);
    expect(
      UpdateSettingsStore.estimateNextDueAt(weekly, now: overdueNow),
      overdueNow.add(const Duration(hours: 6)),
    );
  });

  test('AutoUpdateInterval.onLaunch persists and always runs automatic check',
      () async {
    SharedPreferences.setMockInitialValues({});
    final store = UpdateSettingsStore();
    await store.load();
    await store.setInterval(AutoUpdateInterval.onLaunch);

    expect(store.interval.label, 'Every launch');
    final now = DateTime(2026, 11, 30, 15, 0);
    expect(
      store.shouldRunAutomaticUpdate(
        lastCheck: now.subtract(const Duration(minutes: 2)),
        now: now,
      ),
      isTrue,
    );

    final reloaded = UpdateSettingsStore();
    await reloaded.load();
    expect(reloaded.interval, AutoUpdateInterval.onLaunch);
  });

  test('settings changed before load() finishes are not overwritten by stale prefs',
      () async {
    SharedPreferences.setMockInitialValues({
      'update_auto_interval': 'every12Hours',
      'update_skip_on_hold': true,
      'update_skip_unread': false,
      'update_excluded_categories': ['Dropped'],
    });
    final store = UpdateSettingsStore();

    // Start load() without awaiting, then immediately mutate settings while
    // SharedPreferences hydration is in flight.
    final loading = store.load();
    final setIntervalFuture = store.setInterval(AutoUpdateInterval.never);
    final setOnHoldFuture = store.setSkipOnHold(false);
    final setUnreadFuture = store.setSkipWithUnread(true);
    final setCatFuture = store.toggleCategoryExcluded('On Hold', true);

    await Future.wait([
      loading,
      setIntervalFuture,
      setOnHoldFuture,
      setUnreadFuture,
      setCatFuture,
    ]);

    expect(store.interval, AutoUpdateInterval.never);
    expect(store.skipOnHold, isFalse);
    expect(store.skipWithUnread, isTrue);
    expect(store.excludedCategories, {'On Hold'});
  });
}
