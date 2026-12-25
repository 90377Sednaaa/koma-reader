import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/reader_background_color.dart';
import 'package:koma/models/reader_double_tap_zoom_speed.dart';
import 'package:koma/models/reader_mode.dart';
import 'package:koma/models/reader_page_turn_feel.dart';
import 'package:koma/models/reader_scale_type.dart';
import 'package:koma/models/reader_tap_zone_layout.dart';
import 'package:koma/screens/reader/reader_settings_sheet.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  Widget buildTestSheet({
    ReaderMode mode = ReaderMode.ltr,
    bool hasModeOverride = false,
    ReaderMode? defaultMode,
    ReaderScaleType scaleType = ReaderScaleType.fitScreen,
    ReaderBackgroundColor bgColor = ReaderBackgroundColor.black,
    double dim = 0.0,
    double warmth = 0.0,
    bool showPageNumber = true,
    bool showBattery = false,
    bool showClock = false,
    bool tapPaging = false,
    bool invertTaps = false,
    bool volumePaging = false,
    bool invertVolume = false,
    ReaderTapZoneLayout tapZoneLayout = ReaderTapZoneLayout.rightAndLeft,
    ValueChanged<ReaderMode>? onModeChanged,
    VoidCallback? onResetMode,
    ValueChanged<ReaderScaleType>? onScaleTypeChanged,
    ValueChanged<ReaderBackgroundColor>? onBackgroundColorChanged,
    ValueChanged<double>? onDimChanged,
    ValueChanged<double>? onWarmthChanged,
    ValueChanged<bool>? onShowPageNumberChanged,
    ValueChanged<bool>? onShowBatteryChanged,
    ValueChanged<bool>? onShowClockChanged,
    ValueChanged<bool>? onTapPagingChanged,
    ValueChanged<bool>? onInvertTapsChanged,
    ValueChanged<bool>? onVolumePagingChanged,
    ValueChanged<bool>? onInvertVolumeChanged,
    ValueChanged<ReaderTapZoneLayout>? onTapZoneLayoutChanged,
    VoidCallback? onPreviewTapZones,
    ValueChanged<double>? onControlsTapSensitivityChanged,
    ValueChanged<ReaderDoubleTapZoomSpeed>? onDoubleTapZoomSpeedChanged,
    ValueChanged<ReaderPageTurnFeel>? onPageTurnFeelChanged,
  }) {
    return MaterialApp(
      theme: AppTheme.pureDark,
      home: Scaffold(
        body: ReaderSettingsSheet(
          currentMode: mode,
          hasModeOverride: hasModeOverride,
          defaultMode: defaultMode,
          currentScaleType: scaleType,
          currentBackgroundColor: bgColor,
          dim: dim,
          warmth: warmth,
          showPageNumber: showPageNumber,
          showBattery: showBattery,
          showClock: showClock,
          tapPaging: tapPaging,
          invertTaps: invertTaps,
          volumePaging: volumePaging,
          invertVolume: invertVolume,
          tapZoneLayout: tapZoneLayout,
          onModeChanged: onModeChanged ?? (_) {},
          onResetMode: onResetMode ?? () {},
          onScaleTypeChanged: onScaleTypeChanged ?? (_) {},
          onBackgroundColorChanged: onBackgroundColorChanged ?? (_) {},
          onDimChanged: onDimChanged ?? (_) {},
          onWarmthChanged: onWarmthChanged ?? (_) {},
          onShowPageNumberChanged: onShowPageNumberChanged ?? (_) {},
          onShowBatteryChanged: onShowBatteryChanged ?? (_) {},
          onShowClockChanged: onShowClockChanged ?? (_) {},
          onTapPagingChanged: onTapPagingChanged ?? (_) {},
          onInvertTapsChanged: onInvertTapsChanged ?? (_) {},
          onVolumePagingChanged: onVolumePagingChanged ?? (_) {},
          onInvertVolumeChanged: onInvertVolumeChanged ?? (_) {},
          onTapZoneLayoutChanged: onTapZoneLayoutChanged,
          onPreviewTapZones: onPreviewTapZones,
          onControlsTapSensitivityChanged: onControlsTapSensitivityChanged,
          onDoubleTapZoomSpeedChanged: onDoubleTapZoomSpeedChanged,
          onPageTurnFeelChanged: onPageTurnFeelChanged,
        ),
      ),
    );
  }

  testWidgets('ReaderSettingsSheet displays 3 tabs and switches tabs cleanly',
      (tester) async {
    await tester.pumpWidget(buildTestSheet());
    await tester.pumpAndSettle();

    expect(find.text('Mode'), findsOneWidget);
    expect(find.text('Display'), findsOneWidget);
    expect(find.text('Navigation'), findsOneWidget);

    // Initial tab is Mode
    expect(find.text('Left to right'), findsOneWidget);
    expect(find.text('Fit screen'), findsOneWidget);

    // Switch to Display
    await tester.tap(find.text('Display'));
    await tester.pumpAndSettle();

    expect(find.text('Pitch Black (OLED)'), findsOneWidget);
    expect(find.text('Dim'), findsOneWidget);
    expect(find.text('Page numbers'), findsOneWidget);

    // Switch to Navigation
    await tester.tap(find.text('Navigation'));
    await tester.pumpAndSettle();

    expect(find.text('TAP ZONE LAYOUT'), findsOneWidget);
    expect(find.text('Tap edges to turn pages'), findsNothing);
    expect(find.text('Volume keys turn pages'), findsOneWidget);
  });

  testWidgets('ReaderSettingsSheet swipes between its settings tabs',
      (tester) async {
    await tester.pumpWidget(buildTestSheet());
    await tester.pumpAndSettle();

    expect(find.text('Left to right'), findsOneWidget);

    await tester.fling(find.text('Left to right'), const Offset(-450, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('Pitch Black (OLED)'), findsOneWidget);
    expect(find.text('Left to right'), findsNothing);

    await tester.fling(find.text('Pitch Black (OLED)'), const Offset(-450, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('TAP ZONE LAYOUT'), findsOneWidget);

    // Backwards swipe returns to Display.
    await tester.fling(
        find.text('TAP ZONE LAYOUT'), const Offset(450, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('Page numbers'), findsOneWidget);
  });

  testWidgets('ReaderSettingsSheet triggers callbacks on user interactions',
      (tester) async {
    ReaderMode? pickedMode;
    ReaderScaleType? pickedScale;
    ReaderBackgroundColor? pickedBg;
    bool? toggledBattery;

    await tester.pumpWidget(
      buildTestSheet(
        onModeChanged: (m) => pickedMode = m,
        onScaleTypeChanged: (s) => pickedScale = s,
        onBackgroundColorChanged: (b) => pickedBg = b,
        onShowBatteryChanged: (val) => toggledBattery = val,
      ),
    );
    await tester.pumpAndSettle();

    // Select vertical mode
    await tester.tap(find.text('Vertical scroll'));
    await tester.pump();
    expect(pickedMode, ReaderMode.vertical);

    // Select Fit Width
    await tester.tap(find.text('Fit width'));
    await tester.pump();
    expect(pickedScale, ReaderScaleType.fitWidth);

    // Switch to Display tab
    await tester.tap(find.text('Display'));
    await tester.pumpAndSettle();

    // Tap Sepia background color chip
    await tester.tap(find.text('Sepia'));
    await tester.pump();
    expect(pickedBg, ReaderBackgroundColor.sepia);

    // Toggle battery switch
    final batterySwitch = find.widgetWithText(SwitchListTile, 'Battery status');
    await tester.ensureVisible(batterySwitch);
    await tester.tap(batterySwitch);
    await tester.pump();
    expect(toggledBattery, isTrue);
  });

  testWidgets('ReaderSettingsSheet renders hardware-accelerated drawer surface', (tester) async {
    await tester.pumpWidget(buildTestSheet());
    await tester.pumpAndSettle();

    expect(find.byType(RepaintBoundary), findsWidgets);
  });

  testWidgets(
      'ReaderSettingsSheet preserves Crop page borders toggle across modal drag rebuilds',
      (tester) async {
    await tester.pumpWidget(buildTestSheet());
    await tester.pumpAndSettle();

    final cropSwitch = find.byKey(const ValueKey('reader_crop_borders_switch'));
    await tester.ensureVisible(cropSwitch);
    await tester.pumpAndSettle();

    expect(tester.widget<SwitchListTile>(cropSwitch).value, isFalse);

    await tester.tap(cropSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(cropSwitch).value, isTrue);

    // Simulate showModalBottomSheet rebuilding the sheet during a drag gesture
    // with the same initial captured cropBorders=false parameter.
    await tester.pumpWidget(buildTestSheet());
    await tester.pump();
    expect(
      tester.widget<SwitchListTile>(cropSwitch).value,
      isTrue,
      reason: 'Modal drag rebuild must not flip the toggle back to false',
    );
  });

  testWidgets(
      'selecting tap zone layout auto-syncs tapPaging, toggles Invert visibility, and invokes preview callback',
      (tester) async {
    bool? lastTapPaging;
    ReaderTapZoneLayout? lastLayout;
    var previewCalls = 0;

    await tester.pumpWidget(
      buildTestSheet(
        tapPaging: false,
        onTapPagingChanged: (v) => lastTapPaging = v,
        onTapZoneLayoutChanged: (l) => lastLayout = l,
        onPreviewTapZones: () => previewCalls++,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Navigation'));
    await tester.pumpAndSettle();

    // Redundant toggle is gone and Invert tap zones stays hidden while disabled.
    expect(find.text('Tap edges to turn pages'), findsNothing);
    expect(find.text('Invert tap zones'), findsNothing);

    // Selecting Edge auto-enables tapPaging, reveals Invert tap zones, and previews.
    await tester.tap(find.byKey(const ValueKey('reader_tap_zone_edge')));
    await tester.pumpAndSettle();

    expect(lastLayout, ReaderTapZoneLayout.edge);
    expect(lastTapPaging, isTrue);
    expect(previewCalls, 1);
    expect(find.text('Invert tap zones'), findsOneWidget);

    // Toggling Invert tap zones triggers another preview.
    await tester.tap(find.widgetWithText(SwitchListTile, 'Invert tap zones'));
    await tester.pumpAndSettle();
    expect(previewCalls, 2);

    // Selecting Disabled turns tapPaging back off and hides Invert tap zones.
    await tester.tap(find.byKey(const ValueKey('reader_tap_zone_disabled')));
    await tester.pumpAndSettle();
    expect(lastTapPaging, isFalse);
    expect(previewCalls, 3);
    expect(find.text('Invert tap zones'), findsNothing);
  });

  testWidgets(
      'mode selection reveals Reset to default immediately and restores defaultMode',
      (tester) async {
    var resetCalled = false;

    await tester.pumpWidget(
      buildTestSheet(
        mode: ReaderMode.ltr,
        defaultMode: ReaderMode.ltr,
        hasModeOverride: false,
        onResetMode: () => resetCalled = true,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Reset to default'), findsNothing);

    await tester.tap(find.text('Right to left'));
    await tester.pumpAndSettle();
    expect(find.text('Reset to default'), findsOneWidget);

    await tester.tap(find.text('Reset to default'));
    await tester.pumpAndSettle();
    expect(resetCalled, isTrue);
    expect(find.text('Reset to default'), findsNothing);
  });

  testWidgets('Invert volume keys appears only when Volume keys turn pages is on',
      (tester) async {
    await tester.pumpWidget(buildTestSheet(volumePaging: false));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Navigation'));
    await tester.pumpAndSettle();

    expect(find.text('Invert volume keys'), findsNothing);

    final volSwitch =
        find.widgetWithText(SwitchListTile, 'Volume keys turn pages');
    await tester.ensureVisible(volSwitch);
    await tester.tap(volSwitch);
    await tester.pumpAndSettle();

    expect(find.text('Invert volume keys'), findsOneWidget);
  });

  testWidgets(
      'Navigation tab exposes page turn feel, double-tap zoom speed, and controls sensitivity',
      (tester) async {
    ReaderPageTurnFeel? lastFeel;
    ReaderDoubleTapZoomSpeed? lastSpeed;
    double? lastSensitivity;

    await tester.pumpWidget(
      buildTestSheet(
        onPageTurnFeelChanged: (v) => lastFeel = v,
        onDoubleTapZoomSpeedChanged: (v) => lastSpeed = v,
        onControlsTapSensitivityChanged: (v) => lastSensitivity = v,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Navigation'));
    await tester.pumpAndSettle();

    final balancedBtn =
        find.byKey(const ValueKey('reader_page_turn_feel_balanced'));
    await tester.ensureVisible(balancedBtn);
    await tester.tap(balancedBtn);
    await tester.pumpAndSettle();
    expect(lastFeel, ReaderPageTurnFeel.balanced);

    final feelBtn = find.byKey(const ValueKey('reader_page_turn_feel_snappy'));
    await tester.ensureVisible(feelBtn);
    await tester.tap(feelBtn);
    await tester.pumpAndSettle();
    expect(lastFeel, ReaderPageTurnFeel.snappy);

    final speedBtn = find.byKey(const ValueKey('reader_zoom_speed_none'));
    await tester.ensureVisible(speedBtn);
    await tester.tap(speedBtn);
    await tester.pumpAndSettle();
    expect(lastSpeed, ReaderDoubleTapZoomSpeed.none);

    final sliderFinder =
        find.byKey(const ValueKey('reader_controls_tap_sensitivity_slider'));
    await tester.ensureVisible(sliderFinder);
    final labelRect = tester.getRect(find.text('Bar tap sensitivity'));
    final sliderRect = tester.getRect(sliderFinder);
    expect(labelRect.bottom, lessThanOrEqualTo(sliderRect.top));
    expect(labelRect.width, greaterThan(80));
    final slider = tester.widget<Slider>(sliderFinder);
    slider.onChanged?.call(0.5);
    await tester.pumpAndSettle();
    expect(lastSensitivity, 0.5);
  });
}
