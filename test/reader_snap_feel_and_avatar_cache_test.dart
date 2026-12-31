import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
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
    test('Smooth preset matches Mihon quintic glide and differs distinctly from Snappy',
        () {
      // Zero-velocity 40% snap: Smooth scales cleanly around ~190ms with zero cliff.
      final smoothZeroVel = FastPageScrollPhysics.computeSettleDurationSeconds(
        distancePixels: 160.0,
        viewportDimension: 400.0,
        velocity: 0.0,
        feel: ReaderPageTurnFeel.smooth,
      );
      expect(smoothZeroVel, greaterThanOrEqualTo(0.180));
      expect(smoothZeroVel, lessThanOrEqualTo(0.280));

      // Ultra-fast flick: Smooth floors at 120ms (~7 frames @ 60Hz / 14 @ 120Hz)
      // while gentle flicks glide up to 600ms (Mihon ViewPager dynamic range).
      final smoothFastFlick = FastPageScrollPhysics.computeSettleDurationSeconds(
        distancePixels: 300.0,
        viewportDimension: 400.0,
        velocity: 8000.0,
        feel: ReaderPageTurnFeel.smooth,
      );
      expect(smoothFastFlick, closeTo(0.120, 1e-6));

      // Smooth uses a softer critically-damped spring while Snappy uses a
      // stiffer spring that settles noticeably faster at the same release speed.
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
      ).createBallisticSimulation(metrics, 0.0)! as PageSnapSpringSimulation;
      expect(smoothSim.spring.stiffness, ReaderPageTurnFeel.smooth.springStiffness);
      expect(smoothSim.end, closeTo(0.0, 1e-6));

      final snappySim = const FastPageScrollPhysics(
        feel: ReaderPageTurnFeel.snappy,
      ).createBallisticSimulation(metrics, 0.0)! as PageSnapSpringSimulation;
      expect(snappySim.spring.stiffness, ReaderPageTurnFeel.snappy.springStiffness);
      expect(snappySim.x(0.10), lessThan(smoothSim.x(0.10)));
    });

    testWidgets(
      'live MangaPagedViewer disables PageView.pageSnapping so FastPageScrollPhysics actually runs Smooth vs Snappy',
      (tester) async {
        Future<double> measurePositionAfterFling(
          ReaderPageTurnFeel feel,
          Duration sampleAfter,
        ) async {
          final controller = PageController();
          addTearDown(controller.dispose);
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 400,
                  height: 800,
                  child: MangaPagedViewer(
                    itemCount: 5,
                    pageController: controller,
                    scrollPhysics: FastPageScrollPhysics(
                      parent: const ClampingScrollPhysics(),
                      feel: feel,
                    ),
                    itemBuilder: (_, i) => Center(child: Text('Page $i')),
                  ),
                ),
              ),
            ),
          );
          final pageView = tester.widget<PageView>(find.byType(PageView));
          expect(pageView.pageSnapping, isFalse);

          await tester.fling(
            find.byType(PageView),
            const Offset(-120, 0),
            2000,
          );
          await tester.pump(sampleAfter);
          return controller.position.pixels;
        }

        // At 150ms after a brisk fling, Snappy has nearly finished settling
        // while Smooth is still mid-glide through its longer 340–600ms tail.
        final smoothAt150 = await measurePositionAfterFling(
          ReaderPageTurnFeel.smooth,
          const Duration(milliseconds: 150),
        );
        final snappyAt150 = await measurePositionAfterFling(
          ReaderPageTurnFeel.snappy,
          const Duration(milliseconds: 150),
        );
        expect(smoothAt150, lessThan(400.0));
        expect(snappyAt150, greaterThan(smoothAt150));
      },
    );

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

      await store.setPageTurnFeel(ReaderPageTurnFeel.balanced);
      final reloadedBalanced = ReaderPrefsStore();
      await reloadedBalanced.load();
      expect(reloadedBalanced.pageTurnFeel, ReaderPageTurnFeel.balanced);
    });

    testWidgets(
      'Profile ReaderSettingsScreen selects and persists balanced feel pill',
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
          find.byKey(const ValueKey('profile_reader_page_turn_feel_balanced')),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('profile_reader_page_turn_feel_balanced')),
        );
        await tester.pumpAndSettle();
        expect(store.pageTurnFeel, ReaderPageTurnFeel.balanced);
      },
    );

    testWidgets(
      'Page snap feel toggle lives in Profile ReaderSettingsScreen and Page turn feel lives in ReaderSettingsSheet Navigation tab',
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
        // Verify flush-left alignment with the sibling toggle row above it.
        final toggleLeft =
            tester.getTopLeft(find.text('Animate page transitions')).dx;
        final snapFeelLeft = tester.getTopLeft(find.text('Page snap feel')).dx;
        expect(snapFeelLeft, closeTo(toggleLeft, 1.0));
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

        await tester.tap(find.text('Navigation'));
        await tester.pumpAndSettle();

        expect(find.text('Page turn feel'), findsOneWidget);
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
