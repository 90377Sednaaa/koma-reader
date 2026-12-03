import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/reader_scale_type.dart';
import 'package:koma/models/reader_spread_mode.dart';
import 'package:koma/screens/reader/manga_page_controller.dart';
import 'package:koma/screens/reader/reader_border_crop.dart';
import 'package:koma/services/reader_prefs_store.dart';

Uint8List _makeRgba({
  required int width,
  required int height,
  required int marginL,
  required int marginT,
  required int marginR,
  required int marginB,
  int borderValue = 255,
  int contentValue = 60,
}) {
  final bytes = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final isBorder = x < marginL ||
          x >= width - marginR ||
          y < marginT ||
          y >= height - marginB;
      final v = isBorder ? borderValue : contentValue;
      final idx = (y * width + x) * 4;
      bytes[idx] = v;
      bytes[idx + 1] = v;
      bytes[idx + 2] = v;
      bytes[idx + 3] = 255;
    }
  }
  return bytes;
}

void main() {
  group('analyzeRgbaBorders', () {
    test('detects uniform white margins and clamps to maxTrimFraction', () {
      final rgba = _makeRgba(
        width: 100,
        height: 100,
        marginL: 10,
        marginT: 8,
        marginR: 12,
        marginB: 25, // exceeds 18% clamp
        borderValue: 252,
        contentValue: 40,
      );

      final insets = analyzeRgbaBorders(rgba, 100, 100);
      expect(insets.left, closeTo(0.10, 0.01));
      expect(insets.top, closeTo(0.08, 0.01));
      expect(insets.right, closeTo(0.12, 0.01));
      expect(insets.bottom, closeTo(kMaxBorderTrimFraction, 0.001));
    });

    test('detects uniform black margins as well', () {
      final rgba = _makeRgba(
        width: 80,
        height: 80,
        marginL: 8,
        marginT: 8,
        marginR: 8,
        marginB: 8,
        borderValue: 5,
        contentValue: 180,
      );
      final insets = analyzeRgbaBorders(rgba, 80, 80);
      expect(insets.left, closeTo(0.10, 0.01));
      expect(insets.right, closeTo(0.10, 0.01));
    });

    test('leaves full-bleed non-uniform pages untouched', () {
      final rgba = _makeRgba(
        width: 80,
        height: 80,
        marginL: 0,
        marginT: 0,
        marginR: 0,
        marginB: 0,
        borderValue: 128,
        contentValue: 128,
      );
      final insets = analyzeRgbaBorders(rgba, 80, 80);
      expect(insets.isZero, isTrue);
    });
  });

  group('Double-page spread detection, Smart Pan, and Split Halves', () {
    test('isDoublePageSpread classifies landscape spreads vs portrait pages', () {
      expect(isDoublePageSpread(const Size(1600, 1100)), isTrue);
      expect(isDoublePageSpread(const Size(800, 1200)), isFalse);
      expect(isDoublePageSpread(const Size(1000, 1000)), isFalse);
    });

    test('computeNormalizedPageCropRect splits right-first in RTL and left-first in LTR', () {
      final rtlFirst = computeNormalizedPageCropRect(
        splitSpread: true,
        halfIndex: 0,
        isRtl: true,
      );
      final rtlSecond = computeNormalizedPageCropRect(
        splitSpread: true,
        halfIndex: 1,
        isRtl: true,
      );
      expect(rtlFirst, const Rect.fromLTRB(0.5, 0.0, 1.0, 1.0));
      expect(rtlSecond, const Rect.fromLTRB(0.0, 0.0, 0.5, 1.0));

      final ltrFirst = computeNormalizedPageCropRect(
        splitSpread: true,
        halfIndex: 0,
        isRtl: false,
      );
      final ltrSecond = computeNormalizedPageCropRect(
        splitSpread: true,
        halfIndex: 1,
        isRtl: false,
      );
      expect(ltrFirst, const Rect.fromLTRB(0.0, 0.0, 0.5, 1.0));
      expect(ltrSecond, const Rect.fromLTRB(0.5, 0.0, 1.0, 1.0));
    });

    test('MangaPageController Smart Pan aligns RTL to right edge and LTR to left edge', () {
      final rtlCtrl = MangaPageController()
        ..setImageGeometry(const Size(1600, 1000), ReaderScaleType.fitScreen);
      addTearDown(rtlCtrl.dispose);
      rtlCtrl.applySmartSpreadPan(const Size(400, 800), isRtl: true);
      expect(rtlCtrl.isZoomed, isTrue);
      expect(rtlCtrl.offset.dx, lessThan(0));

      final ltrCtrl = MangaPageController()
        ..setImageGeometry(const Size(1600, 1000), ReaderScaleType.fitScreen);
      addTearDown(ltrCtrl.dispose);
      ltrCtrl.applySmartSpreadPan(const Size(400, 800), isRtl: false);
      expect(ltrCtrl.isZoomed, isTrue);
      expect(ltrCtrl.offset.dx, greaterThanOrEqualTo(0));
      expect(ltrCtrl.offset.dx, greaterThan(rtlCtrl.offset.dx));
    });

    test('MangaPageController stepSpreadHalf toggles 0 <-> 1 and returns false at edges', () {
      final ctrl = MangaPageController()..setSplitSpread(true);
      addTearDown(ctrl.dispose);

      expect(ctrl.spreadHalf, 0);
      expect(ctrl.stepSpreadHalf(-1), isFalse);
      expect(ctrl.stepSpreadHalf(1), isTrue);
      expect(ctrl.spreadHalf, 1);
      expect(ctrl.stepSpreadHalf(1), isFalse);
      expect(ctrl.stepSpreadHalf(-1), isTrue);
      expect(ctrl.spreadHalf, 0);
    });

    test('ReaderPrefsStore persists cropBorders and spreadMode', () async {
      SharedPreferences.setMockInitialValues({});
      final store = ReaderPrefsStore();
      await store.load();
      expect(store.cropBorders, isFalse);
      expect(store.spreadMode, ReaderSpreadMode.smartPan);

      await store.setCropBorders(true);
      await store.setSpreadMode(ReaderSpreadMode.splitHalves);

      final reloaded = ReaderPrefsStore();
      await reloaded.load();
      expect(reloaded.cropBorders, isTrue);
      expect(reloaded.spreadMode, ReaderSpreadMode.splitHalves);
    });
  });
}
