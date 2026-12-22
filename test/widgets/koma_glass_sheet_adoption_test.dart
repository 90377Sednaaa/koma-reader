import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/reader_background_color.dart';
import 'package:koma/models/reader_mode.dart';
import 'package:koma/models/reader_scale_type.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/migration/migration_sheet.dart';
import 'package:koma/screens/profile/primary_source_sheet.dart';
import 'package:koma/screens/reader/reader_settings_sheet.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/chapter_page_picker_sheet.dart';
import 'package:koma/widgets/downloaded_manga_sheet.dart';
import 'package:koma/widgets/glass/koma_glass_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory root;
  late DownloadStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('glass_sheet_test');
    store = DownloadStore();
    await store.load();
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  testWidgets('showDownloadedMangaSheet opens inside KomaGlassSheet without close button or shrinkWrap', (tester) async {
    final downloads = DownloadService(
      store: store,
      root: root,
      sources: const <ChapterSource>[],
      fetcher: (url, headers) async => Uint8List(0),
    );
    await store.recordTitle(
      'wc_test',
      sourceId: 'source_alpha',
      title: 'Test Series',
      coverUrl: '',
    );
    await store.recordChapter(
      'wc_test',
      'ch1',
      label: 'Ch. 1',
      number: 1,
      pages: ['https://example.com/p0.jpg'],
      bytes: 1024,
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<DownloadService>.value(
        value: downloads,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showDownloadedMangaSheet(context),
                child: const Text('Open Downloads'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Downloads'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byType(KomaGlassSheet), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    final listView = tester.widget<ListView>(find.byType(ListView));
    expect(listView.shrinkWrap, isFalse);
  });

  testWidgets('showReaderSettingsSheet opens inside one KomaGlassSheet', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showReaderSettingsSheet(
                context: context,
                currentMode: ReaderMode.ltr,
                hasModeOverride: false,
                scaleType: ReaderScaleType.fitScreen,
                backgroundColor: ReaderBackgroundColor.black,
                dim: 0.0,
                warmth: 0.0,
                showPageNumber: true,
                showBattery: false,
                showClock: false,
                tapPaging: false,
                invertTaps: false,
                volumePaging: false,
                invertVolume: false,
                onModeSelected: (_) {},
                onResetMode: () {},
                onScaleSelected: (_) {},
                onBackgroundColorChanged: (_) {},
                onDimChanged: (_) {},
                onWarmthChanged: (_) {},
                onShowPageNumberChanged: (_) {},
                onShowBatteryChanged: (_) {},
                onShowClockChanged: (_) {},
                onTapPagingChanged: (_) {},
                onInvertTapsChanged: (_) {},
                onVolumePagingChanged: (_) {},
                onInvertVolumeChanged: (_) {},
              ),
              child: const Text('Open Reader Settings'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Reader Settings'));
    await tester.pumpAndSettle();

    expect(find.byType(KomaGlassSheet), findsOneWidget);
    expect(find.text('Reader settings'), findsOneWidget);
  });

  testWidgets('ChapterPagePickerSheet uses KomaGlassSheet, onPrimary badge text, and non-shrinkWrap ListView', (tester) async {
    final chapters = List.generate(
      120,
      (i) => Chapter(id: '$i', title: 'Chapter ${i + 1}', number: (i + 1).toDouble()),
    );
    final catppuccinLight = AppTheme.buildTheme(
      preset: AppThemePreset.catppuccin,
      brightness: Brightness.light,
    );
    final colors = catppuccinLight.extension<KomaColors>()!;

    await tester.pumpWidget(
      MaterialApp(
        theme: catppuccinLight,
        home: Scaffold(
          body: ChapterPagePickerSheet(
            currentPage: 1,
            totalPages: 2,
            chapters: chapters,
            onPageSelected: (_) {},
          ),
        ),
      ),
    );

    expect(find.byType(KomaGlassSheet), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    final listView = tester.widget<ListView>(find.byType(ListView));
    expect(listView.shrinkWrap, isFalse);

    final badgeText = tester.widget<Text>(find.text('1'));
    expect(badgeText.style?.color, colors.onPrimary);
  });

  testWidgets('PrimarySourceSheet uses KomaGlassSheet and non-shrinkWrap ListView', (tester) async {
    final catalog = CatalogProvider(chapterSources: const []);

    await tester.pumpWidget(
      ChangeNotifierProvider<CatalogProvider>.value(
        value: catalog,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showKomaGlassSheet<void>(
                  context: context,
                  title: 'Primary source',
                  builder: (_) => PrimarySourceSheet(onSelected: (_) {}),
                ),
                child: const Text('Open Sources'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Sources'));
    await tester.pumpAndSettle();

    expect(find.byType(KomaGlassSheet), findsOneWidget);
    final listView = tester.widget<ListView>(find.byType(ListView));
    expect(listView.shrinkWrap, isFalse);
  });

  testWidgets('showMigrationSheet opens inside KomaGlassSheet without close button', (tester) async {
    final catalog = CatalogProvider(chapterSources: const []);

    await tester.pumpWidget(
      ChangeNotifierProvider<CatalogProvider>.value(
        value: catalog,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showMigrationSheet(
                  context: context,
                  originEntry: const SourceEntry(
                    sourceId: 'source_alpha',
                    key: 'k1',
                    title: 'Origin Series',
                    coverUrl: '',
                  ),
                ),
                child: const Text('Open Migration'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Migration'));
    await tester.pumpAndSettle();

    expect(find.byType(KomaGlassSheet), findsOneWidget);
    expect(find.text('Migrate source'), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
  });
}
