import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/reader_background_color.dart';
import 'package:koma/screens/reader/reader_manga_loader.dart';
import 'package:koma/screens/reader/reader_page_image.dart';
import 'package:koma/services/reader_prefs_store.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  tearDown(() {
    ReaderPrefsStore.lastKnownBackgroundColor = null;
  });

  test('ReaderBackgroundColor has all 4 colors with hex and labels', () {
    expect(ReaderBackgroundColor.values.length, 4);
    expect(ReaderBackgroundColor.black.color, const Color(0xFF000000));
    expect(ReaderBackgroundColor.charcoal.color, const Color(0xFF1E1E22));
    expect(ReaderBackgroundColor.sepia.color, const Color(0xFF2A241F));
    expect(ReaderBackgroundColor.white.color, const Color(0xFFF5F5F7));

    expect(ReaderBackgroundColor.black.label, 'Pitch Black (OLED)');
    expect(ReaderBackgroundColor.charcoal.label, 'Charcoal');
    expect(ReaderBackgroundColor.sepia.label, 'Sepia');
    expect(ReaderBackgroundColor.white.label, 'White');
  });

  test('readerBackgroundColorFromName maps correctly with default fallback', () {
    expect(readerBackgroundColorFromName('black'), ReaderBackgroundColor.black);
    expect(readerBackgroundColorFromName('charcoal'), ReaderBackgroundColor.charcoal);
    expect(readerBackgroundColorFromName('sepia'), ReaderBackgroundColor.sepia);
    expect(readerBackgroundColorFromName('white'), ReaderBackgroundColor.white);
    expect(readerBackgroundColorFromName('unknown'), ReaderBackgroundColor.black);
    expect(readerBackgroundColorFromName(null), ReaderBackgroundColor.black);
  });

  test('ReaderPrefsStore caches lastKnownBackgroundColor on load and save',
      () async {
    SharedPreferences.setMockInitialValues({
      ReaderPrefsStore.keyBackgroundColor: ReaderBackgroundColor.white.name,
    });
    final store = ReaderPrefsStore();
    await store.load();
    expect(
      ReaderPrefsStore.lastKnownBackgroundColor,
      ReaderBackgroundColor.white,
    );

    await store.setBackgroundColor(ReaderBackgroundColor.sepia);
    expect(
      ReaderPrefsStore.lastKnownBackgroundColor,
      ReaderBackgroundColor.sepia,
    );
  });

  testWidgets(
      'ReaderPageLoading, ReaderPageImage placeholder, and ReaderMangaLoader honor chosen backgroundColor',
      (tester) async {
    final white = ReaderBackgroundColor.white.color;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(
          preset: AppThemePreset.values.first,
          brightness: Brightness.dark,
        ),
        home: Column(
          children: [
            Expanded(child: ReaderPageLoading(backgroundColor: white)),
            Expanded(
              child: ReaderPageImage(
                urls: const [],
                backgroundColor: white,
                retryButtonKey: const Key('retry'),
              ),
            ),
            Expanded(child: ReaderMangaLoader(backgroundColor: white)),
          ],
        ),
      ),
    );

    final coloredBoxes = tester
        .widgetList<ColoredBox>(find.byType(ColoredBox))
        .where((box) => box.color == white)
        .toList();
    expect(coloredBoxes.length, greaterThanOrEqualTo(3));
  });
}
