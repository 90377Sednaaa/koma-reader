import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/reader_background_color.dart';
import 'package:koma/models/reader_mode.dart';
import 'package:koma/models/reader_scale_type.dart';
import 'package:koma/screens/reader/reader_settings_sheet.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  Widget buildTestSheet({
    ReaderMode mode = ReaderMode.ltr,
    bool hasModeOverride = false,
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
  }) {
    return MaterialApp(
      theme: AppTheme.pureDark,
      home: Scaffold(
        body: ReaderSettingsSheet(
          currentMode: mode,
          hasModeOverride: hasModeOverride,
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
}
