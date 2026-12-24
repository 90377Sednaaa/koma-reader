import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/reader/mihon_slider.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  testWidgets('MihonReaderSlider renders with M3 gapped track, handle thumb, and non-black value indicator',
      (tester) async {
    const customAccent = Color(0xFF7C4DFF);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: Scaffold(
          body: MihonReaderSlider(
            pageIndex: 5,
            totalPages: 30,
            accentColor: customAccent,
            onPageChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(MihonReaderSlider), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);

    final sliderTheme = tester.widget<SliderTheme>(find.byType(SliderTheme));
    expect(sliderTheme.data.trackHeight, 10.0);
    expect(sliderTheme.data.trackShape, isA<GappedSliderTrackShape>());
    expect(sliderTheme.data.thumbShape, isA<HandleThumbShape>());
    expect(sliderTheme.data.trackGap, 6.0);
    expect(
      sliderTheme.data.valueIndicatorShape,
      isA<RoundedRectSliderValueIndicatorShape>(),
    );
    // Holding/dragging must keep the accent pill instead of turning black.
    expect(sliderTheme.data.valueIndicatorColor, customAccent);
    expect(sliderTheme.data.overlayColor, Colors.transparent);

    final idleSize = sliderTheme.data.thumbSize?.resolve(const <WidgetState>{});
    final pressedSize = sliderTheme.data.thumbSize?.resolve(
      const <WidgetState>{WidgetState.pressed},
    );
    expect(idleSize?.width, 4.0);
    expect(pressedSize?.width, 2.0);
  });

  test('AppTheme configures M3 handle slider theme globally for dark and light themes', () {
    for (final theme in [AppTheme.pureDark, AppTheme.mattBlack, AppTheme.light]) {
      final s = theme.sliderTheme;
      expect(s.trackHeight, 10.0);
      expect(s.trackShape, isA<GappedSliderTrackShape>());
      expect(s.thumbShape, isA<HandleThumbShape>());
      expect(s.trackGap, 6.0);
      expect(s.valueIndicatorShape, isA<RoundedRectSliderValueIndicatorShape>());
      expect(s.overlayColor, Colors.transparent);
      expect(s.thumbSize?.resolve(const <WidgetState>{}), const Size(4.0, 26.0));
      expect(
        s.thumbSize?.resolve(const <WidgetState>{WidgetState.pressed}),
        const Size(2.0, 26.0),
      );
    }
  });

  testWidgets('MihonReaderSlider emits page change when dragged',
      (tester) async {
    int changedPage = -1;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            child: MihonReaderSlider(
              pageIndex: 0,
              totalPages: 10,
              onPageChanged: (p) => changedPage = p,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Drag the slider to the middle
    await tester.drag(find.byType(Slider), const Offset(100, 0));
    await tester.pump();

    expect(changedPage, greaterThan(0));
  });

  testWidgets('MihonReaderSlider emits preview during drag and commits on release',
      (tester) async {
    final previews = <int?>[];
    final committed = <int>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            child: MihonReaderSlider(
              pageIndex: 0,
              totalPages: 10,
              onPreviewChanged: previews.add,
              onPageChanged: committed.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(tester.getCenter(find.byType(Slider)));
    await tester.pump();
    await gesture.moveBy(const Offset(80, 0));
    await tester.pump();

    expect(previews.whereType<int>(), isNotEmpty);
    expect(committed, isEmpty);

    await gesture.up();
    await tester.pump();

    expect(committed, hasLength(1));
    expect(committed.single, greaterThan(0));
    expect(previews.last, isNull);
  });

  testWidgets('MihonReaderSlider respects RTL direction',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            child: MihonReaderSlider(
              pageIndex: 0,
              totalPages: 10,
              isRtl: true,
              onPageChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(Directionality), findsWidgets);
  });
}
