import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/screens/history/reading_history_screen.dart';
import 'package:koma/screens/home_shell.dart';
import 'package:koma/screens/profile/settings_screen.dart';
import 'package:koma/screens/profile/settings_search_screen.dart';
import 'package:koma/screens/reader/reader_image_decode.dart';
import 'package:koma/screens/stats/stats_pipeline.dart';
import 'package:koma/screens/updates/upcoming_calendar_screen.dart';
import 'package:koma/services/app_lock_service.dart';
import 'package:koma/widgets/app_lock_overlay.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/koma_database.dart';
import 'package:koma/services/reader_prefs_store.dart';
import 'package:koma/services/reading_history_store.dart';
import 'package:koma/services/update_error_store.dart';
import 'package:koma/services/update_settings_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/theme/cover_theme_service.dart';
import 'package:koma/widgets/cover_image.dart';

Bookmark _bm(
  String key,
  String title, {
  String sourceId = 'local',
  String status = 'reading',
}) =>
    Bookmark(
      key: key,
      title: title,
      coverUrl: '',
      sourceId: sourceId,
      sourceKey: key,
      status: status,
      updatedAt: DateTime(2026, 2, 1),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CoverThemeService.instance.clear();
  });

  group('P1.#1 Dynamic Cover Theme', () {
    test('extractSeedColorFromBytes finds vibrant cover color and caches it', () async {
      final image = img.Image(width: 64, height: 96);
      img.fill(image, color: img.ColorRgb8(240, 240, 240));
      for (var y = 20; y < 70; y++) {
        for (var x = 10; x < 50; x++) {
          image.setPixelRgb(x, y, 220, 48, 88);
        }
      }
      final png = Uint8List.fromList(img.encodePng(image));
      final argb = extractSeedColorFromBytes(png);
      expect(argb, isNotNull);
      final c = Color(argb!);
      expect((c.r * 255).round(), greaterThan(180));

      final extracted = await CoverThemeService.instance.extractSeedColor('k1', png);
      expect(extracted, isNotNull);
      expect(CoverThemeService.instance.peek('k1'), equals(extracted));
    });

    test('ThemeProvider persists dynamicCoverTheme and coverPaletteStyle', () async {
      final tp = ThemeProvider();
      await tp.load();
      expect(tp.dynamicCoverTheme, isFalse);
      expect(tp.coverPaletteStyle, CoverPaletteStyle.tonalSpot);

      await tp.setDynamicCoverTheme(true);
      await tp.setCoverPaletteStyle(CoverPaletteStyle.vibrant);

      final reloaded = ThemeProvider();
      await reloaded.load();
      expect(reloaded.dynamicCoverTheme, isTrue);
      expect(reloaded.coverPaletteStyle, CoverPaletteStyle.vibrant);
    });
  });

  group('P1.#2 Reading History & Real Duration', () {
    test('ReadingHistoryStore accumulates duration in SQLite v8 and removes cleanly', () async {
      final db = KomaDatabase(
        factory: databaseFactoryFfi,
        pathOverride: inMemoryDatabasePath,
      );
      final store = ReadingHistoryStore(db: db);
      await store.load();

      await store.recordRead(
        bookmarkKey: 'k1',
        chapterId: 'c1',
        title: 'Alpha',
        coverUrl: '',
        sourceId: 'local',
        sourceKey: 'a',
        chapterLabel: 'Ch. 1',
        chapterNumber: 1,
        addedDurationMs: 60000,
        readAt: DateTime(2026, 5, 1, 10),
      );
      await store.recordRead(
        bookmarkKey: 'k1',
        chapterId: 'c1',
        title: 'Alpha',
        coverUrl: '',
        sourceId: 'local',
        sourceKey: 'a',
        chapterLabel: 'Ch. 1',
        chapterNumber: 1,
        addedDurationMs: 45000,
        readAt: DateTime(2026, 5, 2, 11),
      );
      await store.recordRead(
        bookmarkKey: 'k1',
        chapterId: 'c2',
        title: 'Alpha',
        coverUrl: '',
        sourceId: 'local',
        sourceKey: 'a',
        chapterLabel: 'Ch. 2',
        chapterNumber: 2,
        addedDurationMs: 30000,
        readAt: DateTime(2026, 5, 2, 12),
      );

      expect(store.totalDurationMs, 135000);
      final grouped = groupHistoryByDay(store.entries, query: 'alpha');
      expect(grouped.length, 1);
      expect(grouped.first.items.length, 2);

      await store.removeChapter('k1', 'c1');
      expect(store.entries.length, 1);
      await store.removeSeries('k1');
      expect(store.entries, isEmpty);
      await db.close();
    });

    test('resolveReadingDuration prefers recorded duration over 2.5 min/ch estimate', () {
      expect(
        resolveReadingDuration(chaptersRead: 10, recordedDurationMs: 0),
        const Duration(minutes: 25),
      );
      expect(
        resolveReadingDuration(chaptersRead: 10, recordedDurationMs: 90000),
        const Duration(seconds: 90),
      );
    });

    testWidgets('ReadingHistoryScreen renders day groups and search filters', (tester) async {
      final store = ReadingHistoryStore.inMemory();
      await store.recordRead(
        bookmarkKey: 'k1',
        chapterId: 'c1',
        title: 'Solo Leveling',
        coverUrl: '',
        sourceId: 'local',
        sourceKey: 's',
        chapterLabel: 'Ch. 1',
        chapterNumber: 1,
        addedDurationMs: 120000,
      );
      await store.recordRead(
        bookmarkKey: 'k2',
        chapterId: 'c1',
        title: 'Frieren',
        coverUrl: '',
        sourceId: 'local',
        sourceKey: 'f',
        chapterLabel: 'Ch. 4',
        chapterNumber: 4,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(
            preset: AppThemePreset.monochrome,
            brightness: Brightness.dark,
          ),
          home: ReadingHistoryScreen(store: store),
        ),
      );
      await tester.pump();

      expect(find.text('Solo Leveling'), findsOneWidget);
      expect(find.text('Frieren'), findsOneWidget);
      expect(find.text('Clear all'), findsNothing);
      expect(find.byIcon(Icons.delete_sweep_outlined), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('history_search_toggle')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      await tester.enterText(
        find.byKey(const ValueKey('history_search_field')),
        'frieren',
      );
      await tester.pump();
      expect(find.text('Solo Leveling'), findsNothing);
      expect(find.text('Frieren'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('history_search_close')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Solo Leveling'), findsOneWidget);
      expect(find.text('Frieren'), findsOneWidget);
    });
  });

  group('P1.#4 Upcoming Release Calendar', () {
    test('groupUpcomingByDay filters out completed, local, stale, and backoff titles', () async {
      final now = DateTime(2026, 6, 1);
      final ongoing = _bm('k1', 'Weekly Hit', sourceId: 'mihon_1');
      final completed = _bm('k2', 'Finished Series', sourceId: 'mihon_1', status: 'completed');
      final localOnly = _bm('k3', 'Local Archive', sourceId: 'local');
      final dormant = _bm('k4', 'Hiatus Backoff', sourceId: 'mihon_1');
      final settings = UpdateSettingsStore();
      await settings.load();
      await settings.recordConsecutiveMissesBatch({'k4': 2});

      final dueMap = {
        'k1': DateTime(2026, 6, 8),
        'k2': DateTime(2026, 6, 8),
        'k3': DateTime(2026, 6, 8),
        'k4': DateTime(2026, 6, 15),
      };
      final grouped = groupUpcomingByDay(
        [ongoing, completed, localOnly, dormant],
        dueMap,
        settingsStore: settings,
        now: now,
      );
      expect(grouped.length, 1);
      expect(grouped.values.first.single.key, 'k1');
    });

    testWidgets('UpcomingCalendarScreen shows month grid without To be updated chip', (tester) async {
      final bookmarks = BookmarkProvider(store: BookmarkStore.inMemory());
      await bookmarks.restoreBookmarks([
        _bm('k1', 'Weekly Hit', sourceId: 'mihon_1'),
      ]);
      final settings = UpdateSettingsStore();
      await settings.load();
      await settings.recordNextDueBatch({'k1': DateTime(2026, 6, 12)});

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: bookmarks,
          child: MaterialApp(
            theme: AppTheme.buildTheme(
              preset: AppThemePreset.monochrome,
              brightness: Brightness.dark,
            ),
            home: UpcomingCalendarScreen(
              settingsStore: settings,
              initialMonth: DateTime(2026, 6, 1),
              nowOverride: DateTime(2026, 6, 1),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('June 2026'), findsOneWidget);
      expect(find.byKey(const ValueKey('upcoming_to_be_updated_chip')), findsNothing);
      expect(find.text('To be updated'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('upcoming_day_2026_6_12')));
      await tester.pump();
      expect(find.text('Weekly Hit'), findsOneWidget);
      expect(find.text('Chapter history'), findsNothing);
      expect(find.text('MangaUpdates'), findsNothing);
      expect(find.text('Estimated'), findsNothing);
    });
  });

  group('P1.#11 Panorama Covers, Tablet Rail & Two-Pane Settings', () {
    test('isPanoramaAspectRatio detects landscape covers cleanly', () {
      expect(isPanoramaAspectRatio(1600, 900), isTrue);
      expect(isPanoramaAspectRatio(800, 1200), isFalse);
      expect(isPanoramaAspectRatio(0, 100), isFalse);
    });

    testWidgets('HomeShell renders NavigationRail on tablet dimensions', (tester) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final bookmarks = BookmarkProvider(store: BookmarkStore.inMemory());
      final catalog = CatalogProvider();
      final updates = UpdatesProvider(errorStore: UpdateErrorStore.inMemory());
      final tracker = TrackerProvider(
        uid: 'u',
        bookmarks: bookmarks,
      );
      final theme = ThemeProvider();
      await theme.load();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: bookmarks),
            ChangeNotifierProvider.value(value: catalog),
            ChangeNotifierProvider.value(value: updates),
            ChangeNotifierProvider.value(value: tracker),
            ChangeNotifierProvider.value(value: theme),
          ],
          child: MaterialApp(
            theme: AppTheme.buildTheme(
              preset: AppThemePreset.monochrome,
              brightness: Brightness.dark,
            ),
            home: const HomeShell(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byKey(const ValueKey('shell_navigation_rail')), findsOneWidget);
      expect(find.byKey(const ValueKey('shell_pill_nav_bar')), findsNothing);
    });

    testWidgets('SettingsScreen renders two-pane layout on wide screens', (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final bookmarks = BookmarkProvider(store: BookmarkStore.inMemory());
      final catalog = CatalogProvider();
      final tracker = TrackerProvider(uid: 'u', bookmarks: bookmarks);
      final theme = ThemeProvider();
      await theme.load();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: bookmarks),
            ChangeNotifierProvider.value(value: catalog),
            ChangeNotifierProvider.value(value: tracker),
            ChangeNotifierProvider.value(value: theme),
          ],
          child: MaterialApp(
            theme: AppTheme.buildTheme(
              preset: AppThemePreset.monochrome,
              brightness: Brightness.dark,
            ),
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('settings_two_pane')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings_search_button')), findsOneWidget);
    });
  });

  group('P1.#12 Reader prefs & cropped aspect ratio isolation', () {
    test('ReaderPrefsStore persists orientation, wakelock, cutout, and autoScrollSpeed', () async {
      final prefs = ReaderPrefsStore();
      await prefs.load();
      await prefs.setOrientationLock(ReaderOrientationLock.landscape);
      await prefs.setKeepScreenOn(false);
      await prefs.setDisplayCutout(false);
      await prefs.setAutoScrollSpeed(9.9);

      final reloaded = ReaderPrefsStore();
      await reloaded.load();
      expect(reloaded.orientationLock, ReaderOrientationLock.landscape);
      expect(reloaded.keepScreenOn, isFalse);
      expect(reloaded.displayCutout, isFalse);
      expect(reloaded.autoScrollSpeed, ReaderPrefsStore.maxAutoScrollSpeed);
    });

    test('ReaderPageAspectRatioCache isolates cropped and uncropped keys', () {
      const url = 'https://example.test/page_crop.jpg';
      ReaderPageAspectRatioCache.record(url, width: 800, height: 1200, cropped: false);
      ReaderPageAspectRatioCache.record(url, width: 700, height: 1100, cropped: true);
      expect(ReaderPageAspectRatioCache.peek(url, cropped: false), closeTo(1.5, 0.01));
      expect(ReaderPageAspectRatioCache.peek(url, cropped: true), closeTo(1.571, 0.01));
    });
  });

  group('P1.#10 App Lock & Settings Search', () {
    test('AppLockService evaluates idle timeout accurately', () async {
      const channel = MethodChannel('koma/security');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => true);
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final lock = AppLockService(channel: channel);
      await lock.setEnabled(true);
      await lock.setTimeoutMinutes(5);
      final t0 = DateTime(2026, 6, 1, 12, 0);
      expect(
        lock.shouldLockAfterBackground(
          backgroundedAt: t0,
          now: t0.add(const Duration(minutes: 4)),
        ),
        isFalse,
      );
      expect(
        lock.shouldLockAfterBackground(
          backgroundedAt: t0,
          now: t0.add(const Duration(minutes: 5)),
        ),
        isTrue,
      );
      await lock.setTimeoutMinutes(0);
      expect(lock.shouldLockAfterBackground(backgroundedAt: t0, now: t0), isTrue);
    });

    test('AppLockService.load does not re-lock an already unlocked session',
        () async {
      SharedPreferences.setMockInitialValues({
        AppLockService.keyEnabled: true,
        AppLockService.keyTimeoutMinutes: 0,
      });
      const channel = MethodChannel('koma/security');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => true);
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final lock = AppLockService(channel: channel);
      await lock.load();
      expect(lock.isLocked, isTrue);

      final unlocked = await lock.unlockWithBiometrics();
      expect(unlocked, isTrue);
      expect(lock.isLocked, isFalse);

      // Re-invoking load() (e.g. when entering SettingsScreen) must NOT re-lock.
      await lock.load();
      expect(lock.isLocked, isFalse);
      await lock.load(force: true);
      expect(lock.isLocked, isFalse);
    });

    testWidgets(
        'AppLockOverlay shows error and recovery button when device auth is unavailable',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        AppLockService.keyEnabled: true,
      });
      const channel = MethodChannel('koma/security');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'authenticate') return false;
        if (call.method == 'canAuthenticate') return false;
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final lock = AppLockService(channel: channel);
      await lock.load();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: AppLockOverlay(
            service: lock,
            child: const Scaffold(body: Text('Library body')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Koma is locked'), findsOneWidget);
      expect(find.byKey(const ValueKey('app_lock_error_text')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('app_lock_disable_recovery')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('app_lock_disable_recovery')));
      await tester.pumpAndSettle();
      expect(lock.enabled, isFalse);
      expect(lock.isLocked, isFalse);
      expect(find.text('Koma is locked'), findsNothing);
    });

    testWidgets('SettingsSearchScreen filters declarative settings index', (tester) async {
      expect(searchSettingsIndex('biometric lock').single.id, 'security_app_lock');
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(
            preset: AppThemePreset.monochrome,
            brightness: Brightness.dark,
          ),
          home: const SettingsSearchScreen(),
        ),
      );
      await tester.enterText(
        find.byKey(const ValueKey('settings_search_field')),
        'cover',
      );
      await tester.pump();
      expect(find.text('Dynamic cover theme'), findsOneWidget);
    });
  });

  group('P1.#17 SQLite v8 FK cascade, partial index & hot columns', () {
    test('enforces FK cascade on downloads and creates idx_chapters_unread', () async {
      final dbHelper = KomaDatabase(
        factory: databaseFactoryFfi,
        pathOverride: inMemoryDatabasePath,
      );
      final db = await dbHelper.open();
      expect(db, isNotNull);

      final fk = await db!.rawQuery('PRAGMA foreign_keys');
      expect(fk.first.values.first, 1);

      final indexes = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index' AND name = 'idx_chapters_unread'",
      );
      expect(indexes, hasLength(1));

      await db.insert(KomaDatabase.tableDownloadTitles, {
        'bookmark_key': 'dl1',
        'source_id': 's',
        'source_key': 'k',
        'title': 'Cascade Test',
        'cover_url': '',
      });
      await db.insert(KomaDatabase.tableDownloads, {
        'bookmark_key': 'dl1',
        'chapter_id': 'c1',
        'chapter_label': 'Ch. 1',
        'chapter_number': 1.0,
        'pages_json': '[]',
        'bytes': 10,
        'downloaded_at_ms': 100,
      });

      await db.delete(
        KomaDatabase.tableDownloadTitles,
        where: 'bookmark_key = ?',
        whereArgs: ['dl1'],
      );
      final remaining = await db.query(
        KomaDatabase.tableDownloads,
        where: 'bookmark_key = ?',
        whereArgs: ['dl1'],
      );
      expect(remaining, isEmpty);

      final bmCols = await db.rawQuery('PRAGMA table_info(${KomaDatabase.tableBookmarks})');
      final colNames = {for (final r in bmCols) '${r['name']}'};
      expect(colNames, containsAll(['title', 'status', 'source_id', 'date_added_ms']));
      await dbHelper.close();
    });
  });
}
