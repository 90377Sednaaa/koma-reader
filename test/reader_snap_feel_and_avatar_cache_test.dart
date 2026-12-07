import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/reader_background_color.dart';
import 'package:koma/models/reader_color_filter.dart';
import 'package:koma/models/reader_mode.dart';
import 'package:koma/models/reader_page_turn_feel.dart';
import 'package:koma/models/reader_scale_type.dart';
import 'package:koma/models/reader_spread_mode.dart';
import 'package:koma/models/reader_tap_zone_layout.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/profile/profile_screen.dart';
import 'package:koma/screens/profile/reader_settings_screen.dart';
import 'package:koma/screens/reader/manga_paged_viewer.dart';
import 'package:koma/screens/reader/reader_settings_sheet.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/koma_image_caches.dart';
import 'package:koma/services/reader_prefs_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/widgets/koma_vector_logo.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SeededTrackerRepo extends LocalTrackerRepository {
  _SeededTrackerRepo(this._account);

  final TrackerAccount _account;

  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async =>
      _account;

  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      Stream<TrackerAccount?>.value(_account);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ReaderPageTurnFeel — Smooth (60Hz) vs Snappy', () {
    test('Smooth preset eliminates the 135ms zero-velocity cliff and uses cubic ease-out',
        () {
      // Zero-velocity 40% snap: Smooth stays >= 260ms instead of dropping to 140ms.
      final smoothZeroVel = FastPageScrollPhysics.computeSettleDurationSeconds(
        distancePixels: 160.0,
        viewportDimension: 400.0,
        velocity: 0.0,
        feel: ReaderPageTurnFeel.smooth,
      );
      expect(smoothZeroVel, greaterThanOrEqualTo(0.260));
      expect(smoothZeroVel, lessThanOrEqualTo(0.400));

      // Brisk flick: Smooth floors at 260ms so frames glide evenly on 60Hz.
      final smoothFastFlick = FastPageScrollPhysics.computeSettleDurationSeconds(
        distancePixels: 300.0,
        viewportDimension: 400.0,
        velocity: 8000.0,
        feel: ReaderPageTurnFeel.smooth,
      );
      expect(smoothFastFlick, closeTo(0.260, 1e-6));

      // Simulation exponent is 3 (cubic) for Smooth and 5 (quintic) for Snappy.
      final metrics = FixedScrollMetrics(
        minScrollExtent: 0.0,
        maxScrollExtent: 1200.0,
        pixels: 150.0,
        viewportDimension: 400.0,
        axisDirection: AxisDirection.right,
        devicePixelRatio: 3.0,
      );
      final smoothSim = const FastPageScrollPhysics(
        feel: ReaderPageTurnFeel.smooth,
      ).createBallisticSimulation(metrics, 0.0)! as ViewPagerQuinticSimulation;
      expect(smoothSim.exponent, 3);
      expect(smoothSim.durationSeconds, greaterThanOrEqualTo(0.260));

      final snappySim = const FastPageScrollPhysics(
        feel: ReaderPageTurnFeel.snappy,
      ).createBallisticSimulation(metrics, 0.0)! as ViewPagerQuinticSimulation;
      expect(snappySim.exponent, 5);
    });

    test('ReaderPrefsStore defaults to Smooth and persists pageTurnFeel',
        () async {
      SharedPreferences.setMockInitialValues({});
      final store = ReaderPrefsStore();
      await store.load();
      expect(store.pageTurnFeel, ReaderPageTurnFeel.smooth);

      await store.setPageTurnFeel(ReaderPageTurnFeel.snappy);
      final reloaded = ReaderPrefsStore();
      await reloaded.load();
      expect(reloaded.pageTurnFeel, ReaderPageTurnFeel.snappy);
    });

    testWidgets(
      'Page snap feel toggle lives in Profile ReaderSettingsScreen and NOT in ReaderSettingsSheet',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final store = ReaderPrefsStore();
        await store.load();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.buildTheme(
              preset: AppThemePreset.values.first,
              brightness: Brightness.dark,
            ),
            home: ReaderSettingsScreen(readerPrefsStore: store),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Page snap feel'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(find.text('Page snap feel'), findsOneWidget);
        final snappyPill = find.byKey(
          const ValueKey('profile_reader_page_turn_feel_snappy'),
        );
        expect(snappyPill, findsOneWidget);
        await tester.tap(snappyPill);
        await tester.pumpAndSettle();
        expect(store.pageTurnFeel, ReaderPageTurnFeel.snappy);

        // Verify in-reader bottom sheet does NOT show Page snap feel.
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.buildTheme(
              preset: AppThemePreset.values.first,
              brightness: Brightness.dark,
            ),
            home: Scaffold(
              body: ReaderSettingsSheet(
                currentMode: ReaderMode.ltr,
                hasModeOverride: false,
                onModeChanged: (_) {},
                onResetMode: () {},
                currentScaleType: ReaderScaleType.fitScreen,
                onScaleTypeChanged: (_) {},
                currentBackgroundColor: ReaderBackgroundColor.black,
                onBackgroundColorChanged: (_) {},
                dim: 0,
                onDimChanged: (_) {},
                warmth: 0,
                onWarmthChanged: (_) {},
                colorFilter: ReaderColorFilter.none,
                onColorFilterChanged: (_) {},
                showPageNumber: true,
                onShowPageNumberChanged: (_) {},
                showBattery: false,
                onShowBatteryChanged: (_) {},
                showClock: false,
                onShowClockChanged: (_) {},
                tapPaging: false,
                onTapPagingChanged: (_) {},
                tapZoneLayout: ReaderTapZoneLayout.rightAndLeft,
                onTapZoneLayoutChanged: (_) {},
                invertTaps: false,
                onInvertTapsChanged: (_) {},
                volumePaging: false,
                onVolumePagingChanged: (_) {},
                invertVolume: false,
                onInvertVolumeChanged: (_) {},
                doubleTapZoom: 2.0,
                onDoubleTapZoomChanged: (_) {},
                verticalPageGap: 0.0,
                onVerticalPageGapChanged: (_) {},
                cropBorders: false,
                onCropBordersChanged: (_) {},
                spreadMode: ReaderSpreadMode.smartPan,
                onSpreadModeChanged: (_) {},
                autoDownloadNext: false,
                onAutoDownloadNextChanged: (_) {},
                autoDownloadWifiOnly: true,
                onAutoDownloadWifiOnlyChanged: (_) {},
                pageTransitions: true,
                onPageTransitionsChanged: (_) {},
                alwaysShowChapterTransition: true,
                onAlwaysShowChapterTransitionChanged: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Page snap feel'), findsNothing);
      },
    );
  });

  group('Cached AniList avatar on ProfileScreen', () {
    late Directory tempCacheDir;

    setUp(() async {
      tempCacheDir = await Directory.systemTemp.createTemp('koma_avatar_test_');
      const pathProviderChannel =
          MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, (call) async {
        return tempCacheDir.path;
      });
    });

    tearDown(() async {
      const pathProviderChannel =
          MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, null);
      if (tempCacheDir.existsSync()) {
        try {
          await tempCacheDir.delete(recursive: true);
        } catch (_) {}
      }
    });

    test('avatarImageProvider uses KomaImageCaches.covers with 256px decode bounds',
        () {
      final provider = KomaImageCaches.avatarImageProvider(
        'https://s4.anilist.co/file/anilistcdn/user/avatar/large/b1-test.png',
      );
      expect(provider, isA<CachedNetworkImageProvider>());
      expect(provider.cacheManager, same(KomaImageCaches.covers));
      expect(provider.maxWidth, KomaImageCaches.avatarDecodeSize);
      expect(provider.maxHeight, KomaImageCaches.avatarDecodeSize);
    });

    testWidgets(
      'ProfileScreen renders gapless cached Image for AniList avatar without Koma logo flash',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final bookmarks = BookmarkProvider(store: BookmarkStore.inMemory())
          ..startListening();
        addTearDown(bookmarks.dispose);

        final repo = _SeededTrackerRepo(
          TrackerAccount(
            trackerId: 'anilist',
            username: 'Sedna',
            trackerUserId: 123,
            avatarUrl:
                'https://s4.anilist.co/file/anilistcdn/user/avatar/large/b123.png',
            connectionState: TrackerConnectionState.connected,
            connectedAt: DateTime(2026, 12, 7),
          ),
        );
        final tracker = TrackerProvider(repository: repo)..startListening();
        addTearDown(tracker.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
              ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
            ],
            child: MaterialApp(
              theme: AppTheme.buildTheme(
                preset: AppThemePreset.values.first,
                brightness: Brightness.dark,
              ),
              home: const ProfileScreen(),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Sedna'), findsOneWidget);
        // Should render a gapless Image backed by KomaImageCaches.covers —
        // never flashing KomaVectorLogo as a loading placeholder.
        final images = tester.widgetList<Image>(find.byType(Image)).where(
              (img) =>
                  img.image is CachedNetworkImageProvider &&
                  (img.image as CachedNetworkImageProvider).url ==
                      'https://s4.anilist.co/file/anilistcdn/user/avatar/large/b123.png',
            );
        expect(images, hasLength(1));
        final avatarImg = images.single;
        expect(avatarImg.gaplessPlayback, isTrue);
        expect(
          (avatarImg.image as CachedNetworkImageProvider).cacheManager,
          same(KomaImageCaches.covers),
        );
        // While frame is loading (before network error fallback), KomaVectorLogo is NOT shown.
        expect(find.byType(KomaVectorLogo), findsNothing);
      },
    );
  });
}
