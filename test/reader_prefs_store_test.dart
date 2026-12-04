import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/reader_mode.dart';
import 'package:koma/models/reader_scale_type.dart';
import 'package:koma/models/reader_background_color.dart';
import 'package:koma/services/reader_prefs_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('round-trips a per-series mode override', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ReaderPrefsStore();
    await store.load();

    expect(store.modeFor('mdS1'), isNull);
    await store.setMode('mdS1', ReaderMode.vertical);
    expect(store.modeFor('mdS1'), ReaderMode.vertical);
    expect(store.hasOverride('mdS1'), isTrue);
  });

  test('clear removes the override; clearing an absent key is a no-op',
      () async {
    SharedPreferences.setMockInitialValues({});
    final store = ReaderPrefsStore();
    await store.load();

    await store.setMode('mdS1', ReaderMode.vertical);
    await store.clear('mdS1');
    expect(store.modeFor('mdS1'), isNull);
    expect(store.hasOverride('mdS1'), isFalse);

    await store.clear('mdS1');
    expect(store.hasOverride('mdS1'), isFalse);
  });

  test('overrides persist across store instances', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ReaderPrefsStore();
    await store.load();
    await store.setMode('mdU1', ReaderMode.rtl);

    final revived = ReaderPrefsStore();
    await revived.load();
    expect(revived.modeFor('mdU1'), ReaderMode.rtl);
  });

  test('keys are per-series: one override never leaks to another key',
      () async {
    SharedPreferences.setMockInitialValues({});
    final store = ReaderPrefsStore();
    await store.load();

    await store.setMode('mdS1', ReaderMode.vertical);
    expect(store.modeFor('wcS1'), isNull);
  });

  test('unknown stored mode names are dropped, valid ones survive', () async {
    SharedPreferences.setMockInitialValues({
      'reader_series_modes': '{"mdS1":"webtoon","mdU1":"rtl"}',
    });
    final store = ReaderPrefsStore();
    await store.load();

    expect(store.modeFor('mdS1'), isNull);
    expect(store.modeFor('mdU1'), ReaderMode.rtl);
  });

  test('corrupt payload degrades to empty and stays writable', () async {
    SharedPreferences.setMockInitialValues({
      'reader_series_modes': 'not-json',
    });
    final store = ReaderPrefsStore();
    await store.load();

    expect(store.modeFor('mdS1'), isNull);
    await store.setMode('mdS1', ReaderMode.ltr);
    expect(store.modeFor('mdS1'), ReaderMode.ltr);
  });

  test('a non-map JSON payload degrades to empty too', () async {
    SharedPreferences.setMockInitialValues({
      'reader_series_modes': '["vertical"]',
    });
    final store = ReaderPrefsStore();
    await store.load();

    expect(store.modeFor('mdS1'), isNull);
  });

  test('setMode without an explicit load keeps persisted rows', () async {
    SharedPreferences.setMockInitialValues({
      'reader_series_modes': '{"mdS1":"rtl"}',
    });
    final store = ReaderPrefsStore();
    // No load() - the write must load first, never wipe the stored map.
    await store.setMode('mdU1', ReaderMode.vertical);

    final revived = ReaderPrefsStore();
    await revived.load();
    expect(revived.modeFor('mdS1'), ReaderMode.rtl);
    expect(revived.modeFor('mdU1'), ReaderMode.vertical);
  });

  test('manages scale type and background color preferences', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ReaderPrefsStore();
    await store.load();

    expect(store.scaleType, ReaderScaleType.fitScreen);
    expect(store.backgroundColor, ReaderBackgroundColor.black);

    await store.setScaleType(ReaderScaleType.fitWidth);
    await store.setBackgroundColor(ReaderBackgroundColor.sepia);

    expect(store.scaleType, ReaderScaleType.fitWidth);
    expect(store.backgroundColor, ReaderBackgroundColor.sepia);

    final revived = ReaderPrefsStore();
    await revived.load();
    expect(revived.scaleType, ReaderScaleType.fitWidth);
    expect(revived.backgroundColor, ReaderBackgroundColor.sepia);
  });

  test('manages reading HUD toggles with proper defaults', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ReaderPrefsStore();
    await store.load();

    // Defaults: page number ON, battery OFF, clock OFF
    expect(store.showPageNumber, isTrue);
    expect(store.showBattery, isFalse);
    expect(store.showClock, isFalse);

    await store.setShowPageNumber(false);
    await store.setShowBattery(true);
    await store.setShowClock(true);

    expect(store.showPageNumber, isFalse);
    expect(store.showBattery, isTrue);
    expect(store.showClock, isTrue);

    final revived = ReaderPrefsStore();
    await revived.load();
    expect(revived.showPageNumber, isFalse);
    expect(revived.showBattery, isTrue);
    expect(revived.showClock, isTrue);
  });

  test('manages navigation inversion toggles with proper defaults', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ReaderPrefsStore();
    await store.load();

    expect(store.invertTaps, isFalse);
    expect(store.invertVolume, isFalse);

    await store.setInvertTaps(true);
    await store.setInvertVolume(true);

    expect(store.invertTaps, isTrue);
    expect(store.invertVolume, isTrue);

    final revived = ReaderPrefsStore();
    await revived.load();
    expect(revived.invertTaps, isTrue);
    expect(revived.invertVolume, isTrue);
  });

  test('setModes stores every override in one write', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ReaderPrefsStore();
    await store.load();

    await store.setModes({
      'k1': ReaderMode.vertical,
      'k2': ReaderMode.ltr,
    });

    expect(store.modeFor('k1'), ReaderMode.vertical);
    expect(store.modeFor('k2'), ReaderMode.ltr);

    final revived = ReaderPrefsStore();
    await revived.load();
    expect(revived.modeFor('k1'), ReaderMode.vertical);
    expect(revived.modeFor('k2'), ReaderMode.ltr);
  });
}
