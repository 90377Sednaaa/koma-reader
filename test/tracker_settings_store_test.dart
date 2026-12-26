import 'package:koma/tracker/tracker_service_id.dart';
import 'package:koma/tracker/tracker_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('defaults match the spec', () async {
    SharedPreferences.setMockInitialValues({});
    final store = TrackerSettingsStore();
    await store.load();
    expect(store.autoSyncProgress, isTrue);
    expect(store.autoTrackOnSave, isTrue);
    expect(store.autoTrackTrackers, {TrackerServiceId.anilist});
    expect(store.isAutoTrackEnabledFor(TrackerServiceId.anilist), isTrue);
    expect(store.isAutoTrackEnabledFor(TrackerServiceId.mal), isFalse);
    expect(store.autoImportNew, isFalse);
    expect(store.syncStatus, isTrue);
    expect(store.syncRatings, isFalse);
    expect(store.preferredSourceId, '');
    expect(store.frequency, TrackerSyncFrequency.onAppOpen);
    expect(store.profileDisplayTracker, '');
  });

  test('profileDisplayTracker persists across instances', () async {
    SharedPreferences.setMockInitialValues({});
    final store = TrackerSettingsStore();
    await store.load();
    store.profileDisplayTracker = 'mal';

    final reloaded = TrackerSettingsStore();
    await reloaded.load();
    expect(reloaded.profileDisplayTracker, 'mal');

    reloaded.profileDisplayTracker = 'local';
    final reloadedLocal = TrackerSettingsStore();
    await reloadedLocal.load();
    expect(reloadedLocal.profileDisplayTracker, 'local');
  });

  test('setters persist across instances', () async {
    SharedPreferences.setMockInitialValues({});
    final store = TrackerSettingsStore();
    await store.load();
    store.autoImportNew = true;
    store.syncRatings = true;
    store.preferredSourceId = 'source_beta';
    store.frequency = TrackerSyncFrequency.manual;

    final reloaded = TrackerSettingsStore();
    await reloaded.load();
    expect(reloaded.autoImportNew, isTrue);
    expect(reloaded.syncRatings, isTrue);
    expect(reloaded.preferredSourceId, 'source_beta');
    expect(reloaded.frequency, TrackerSyncFrequency.manual);
  });

  test('auto-track on save and per-tracker choices persist across instances',
      () async {
    SharedPreferences.setMockInitialValues({});
    final store = TrackerSettingsStore();
    await store.load();

    store.setAutoTrackTracker(TrackerServiceId.anilist, false);
    store.setAutoTrackTracker(TrackerServiceId.mal, true);
    store.setAutoTrackTracker(TrackerServiceId.kitsu, true);

    final reloaded = TrackerSettingsStore();
    await reloaded.load();
    expect(reloaded.autoTrackOnSave, isTrue);
    expect(
      reloaded.autoTrackTrackers,
      {TrackerServiceId.mal, TrackerServiceId.kitsu},
    );
    expect(reloaded.isAutoTrackEnabledFor(TrackerServiceId.anilist), isFalse);
    expect(reloaded.isAutoTrackEnabledFor(TrackerServiceId.mal), isTrue);

    reloaded.autoTrackOnSave = false;
    expect(reloaded.isAutoTrackEnabledFor(TrackerServiceId.mal), isFalse);

    final reloadedOff = TrackerSettingsStore();
    await reloadedOff.load();
    expect(reloadedOff.autoTrackOnSave, isFalse);
  });

  test('explicitly clearing all auto-track trackers stays empty after reload',
      () async {
    SharedPreferences.setMockInitialValues({});
    final store = TrackerSettingsStore();
    await store.load();
    store.setAutoTrackTracker(TrackerServiceId.anilist, false);

    final reloaded = TrackerSettingsStore();
    await reloaded.load();
    expect(reloaded.autoTrackTrackers, isEmpty);
  });
}
