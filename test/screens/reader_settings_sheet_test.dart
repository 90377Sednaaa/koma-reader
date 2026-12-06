import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/reader_background_color.dart';
import 'package:koma/models/reader_mode.dart';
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

    expect(find.text('Tap edges to turn pages'), findsOneWidget);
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
    expect(find.text('Tap edges to turn pages'), findsOneWidget);

    // Backwards swipe returns to Display.
    await tester.fling(
        find.text('Tap edges to turn pages'), const Offset(450, 0), 1000);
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
      'changing tap zone layout shows Mihon-style overlay, syncs tapPaging, and fades cleanly',
      (tester) async {
    bool? lastTapPaging;
    ReaderTapZoneLayout? lastLayout;

    await tester.pumpWidget(
      buildTestSheet(
        tapPaging: false,
        onTapPagingChanged: (v) => lastTapPaging = v,
        onTapZoneLayoutChanged: (l) => lastLayout = l,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Navigation'));
    await tester.pumpAndSettle();

    // Selecting L-shaped auto-enables tapPaging and flashes the overlay.
    await tester.tap(find.byKey(const ValueKey('reader_tap_zone_lShaped')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(lastLayout, ReaderTapZoneLayout.lShaped);
    expect(lastTapPaging, isTrue);
    expect(find.byKey(const ValueKey('reader_tap_zone_overlay')), findsOneWidget);
    expect(find.text('L-shaped'), findsWidgets);

    // Toggling Invert tap zones updates the live overlay badge.
    await tester.tap(find.widgetWithText(SwitchListTile, 'Invert tap zones'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('L-shaped • Inverted'), findsOneWidget);

    // Selecting Disabled turns tapPaging back off.
    await tester.tap(find.byKey(const ValueKey('reader_tap_zone_disabled')));
    await tester.pump();
    expect(lastTapPaging, isFalse);
    expect(find.text('Tap zones disabled'), findsOneWidget);

    // After hold + fade duration, the overlay removes itself cleanly.
    await tester.pump(const Duration(milliseconds: 2100));
    expect(find.byKey(const ValueKey('reader_tap_zone_overlay')), findsNothing);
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
}
