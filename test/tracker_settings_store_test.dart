import 'package:koma/tracker/tracker_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('defaults match the spec', () async {
    SharedPreferences.setMockInitialValues({});
    final store = TrackerSettingsStore();
    await store.load();
    expect(store.autoSyncProgress, isTrue);
    expect(store.autoImportNew, isFalse);
    expect(store.syncStatus, isTrue);
    expect(store.syncRatings, isFalse);
    expect(store.preferredSourceId, '');
    expect(store.frequency, TrackerSyncFrequency.onAppOpen);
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
}
