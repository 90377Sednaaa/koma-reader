import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/screens/detail/cover_viewer_screen.dart';
import 'package:koma/screens/reader/manga_page_canvas.dart';

void main() {
  testWidgets(
      'CoverViewerScreen displays zoomable cover with Share, Save, and Close controls',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const CoverViewerScreen(
          coverUrl: 'https://example.com/cover.jpg',
          title: 'Vagabond',
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(MangaPageCanvas), findsOneWidget);
    expect(find.text('Vagabond'), findsOneWidget);
    expect(find.byKey(const ValueKey('cover_viewer_close')), findsOneWidget);
    expect(find.byKey(const ValueKey('cover_viewer_share')), findsOneWidget);
    expect(find.byKey(const ValueKey('cover_viewer_download')), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);

    // Tapping the canvas toggles chrome visibility cleanly.
    final center = tester.getCenter(find.byType(MangaPageCanvas));
    await tester.tapAt(center);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final opacities = tester
        .widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity))
        .map((w) => w.opacity)
        .toList();
    expect(opacities, everyElement(0.0));
  });
}
