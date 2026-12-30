import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/reader_page_turn_feel.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/manga_paged_viewer.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/local_progress_store.dart';

/// Pins the reader's tuned page-turn feel so it cannot drift by accident.
///
/// Every number here was matched against AndroidX `ViewPager` /
/// Mihon `DirectionalViewPager` on purpose. If a future change needs a
/// different value, this file must be updated in the same commit - that is the
/// point: the feel becomes a reviewed decision instead of a silent regression.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Feel contract: tuned constants', () {
    test('fling commit gate stays at ViewPager values', () {
      expect(FastPageScrollPhysics.minFlingCommitVelocity, 400.0);
      expect(FastPageScrollPhysics.minFlingCommitDistance, 25.0);
    });

    test('settle timing stays within tuned bounds per feel', () {
      expect(FastPageScrollPhysics.maxSettleDurationMs, 600.0);
      expect(FastPageScrollPhysics.smoothMinSettleDurationMs, 120.0);
      expect(FastPageScrollPhysics.balancedMinSettleDurationMs, 100.0);
      expect(FastPageScrollPhysics.snappyMinSettleDurationMs, 75.0);
    });

    test('settle duration is continuous with zero cliff from v=0 to v=5 and strictly ordered across feels', () {
      for (final distance in <double>[40, 150, 200, 300, 400]) {
        for (final feel in ReaderPageTurnFeel.values) {
          final atZero = FastPageScrollPhysics.computeSettleDurationSeconds(
            distancePixels: distance,
            viewportDimension: 400.0,
            velocity: 0.0,
            feel: feel,
          );
          final atFive = FastPageScrollPhysics.computeSettleDurationSeconds(
            distancePixels: distance,
            viewportDimension: 400.0,
            velocity: 5.0,
            feel: feel,
          );
          // Zero discontinuity cliff between dead-stop release and gentle tremor.
          expect((atZero - atFive).abs(), lessThan(0.005));
        }

        // Strict ordering snappy < balanced < smooth across every velocity.
        for (final velocity in <double>[0, 5, 200, 500, 1000, 1500, 2500, 4500, 8000]) {
          final snappy = FastPageScrollPhysics.computeSettleDurationSeconds(
            distancePixels: distance,
            viewportDimension: 400.0,
            velocity: velocity,
            feel: ReaderPageTurnFeel.snappy,
          );
          final balanced = FastPageScrollPhysics.computeSettleDurationSeconds(
            distancePixels: distance,
            viewportDimension: 400.0,
            velocity: velocity,
            feel: ReaderPageTurnFeel.balanced,
          );
          final smooth = FastPageScrollPhysics.computeSettleDurationSeconds(
            distancePixels: distance,
            viewportDimension: 400.0,
            velocity: velocity,
            feel: ReaderPageTurnFeel.smooth,
          );
          expect(snappy, lessThan(balanced),
              reason: 'snappy must be faster than balanced at dx=$distance v=$velocity');
          expect(balanced, lessThan(smooth),
              reason: 'balanced must be faster than smooth at dx=$distance v=$velocity');
          expect(snappy, greaterThanOrEqualTo(0.075 - 1e-9));
          expect(snappy, lessThanOrEqualTo(0.210 + 1e-9));
        }
      }
    });

    test('smooth settle matches exact Mihon ViewPager 4*distance/v across [120ms, 600ms]', () {
      for (final distance in <double>[1, 40, 200, 400]) {
        for (final velocity in <double>[0, 120, 900, 6000]) {
          final seconds = FastPageScrollPhysics.computeSettleDurationSeconds(
            distancePixels: distance,
            viewportDimension: 400.0,
            velocity: velocity,
            feel: ReaderPageTurnFeel.smooth,
          );
          expect(seconds, greaterThanOrEqualTo(0.120 - 1e-9));
          expect(seconds, lessThanOrEqualTo(0.600 + 1e-9));
        }
      }
      // Verify wide, responsive Mihon velocity dynamic range (gentle flick vs fast flick).
      final gentle = FastPageScrollPhysics.computeSettleDurationSeconds(
        distancePixels: 340.0,
        viewportDimension: 400.0,
        velocity: 1000.0,
        feel: ReaderPageTurnFeel.smooth,
      );
      final normal = FastPageScrollPhysics.computeSettleDurationSeconds(
        distancePixels: 340.0,
        viewportDimension: 400.0,
        velocity: 2000.0,
        feel: ReaderPageTurnFeel.smooth,
      );
      final fast = FastPageScrollPhysics.computeSettleDurationSeconds(
        distancePixels: 340.0,
        viewportDimension: 400.0,
        velocity: 6000.0,
        feel: ReaderPageTurnFeel.smooth,
      );
      expect(gentle, closeTo(0.600, 1e-6));
      expect(normal, closeTo(0.466, 0.005));
      expect(fast, closeTo(0.155, 0.005));
      expect(gentle / fast, greaterThan(3.5),
          reason: 'Mihon Smooth must have wide velocity dynamic range, never flat/samey');
    });

    test('balanced settle stays in [100ms, 380ms] with distinct quartic curve between snappy and smooth', () {
      expect(readerPageTurnFeelFromName('balanced'), ReaderPageTurnFeel.balanced);
      expect(ReaderPageTurnFeel.smooth.curveExponent, 5);
      expect(ReaderPageTurnFeel.balanced.curveExponent, 4);
      expect(ReaderPageTurnFeel.snappy.curveExponent, 3);
      expect(
        ReaderPageTurnFeel.smooth.tapTurnDuration,
        const Duration(milliseconds: 220),
      );
      expect(
        ReaderPageTurnFeel.balanced.tapTurnDuration,
        const Duration(milliseconds: 175),
      );
      expect(
        ReaderPageTurnFeel.snappy.tapTurnDuration,
        const Duration(milliseconds: 115),
      );
      // Distinct tap curves matching each preset's polynomial exponent.
      expect(ReaderPageTurnFeel.smooth.tapTurnCurve.transform(0.5),
          closeTo(1.0 - 0.03125, 1e-9));
      expect(ReaderPageTurnFeel.balanced.tapTurnCurve.transform(0.5),
          closeTo(1.0 - 0.0625, 1e-9));
      expect(ReaderPageTurnFeel.snappy.tapTurnCurve.transform(0.5),
          closeTo(1.0 - 0.125, 1e-9));
      for (final distance in <double>[1, 40, 200, 400]) {
        for (final velocity in <double>[0, 120, 900, 6000]) {
          final seconds = FastPageScrollPhysics.computeSettleDurationSeconds(
            distancePixels: distance,
            viewportDimension: 400.0,
            velocity: velocity,
            feel: ReaderPageTurnFeel.balanced,
          );
          expect(seconds, greaterThanOrEqualTo(0.100 - 1e-9));
          expect(seconds, lessThanOrEqualTo(0.380 + 1e-9));
        }
      }
      final smoothMid = FastPageScrollPhysics.computeSettleDurationSeconds(
        distancePixels: 300.0,
        viewportDimension: 400.0,
        velocity: 1800.0,
        feel: ReaderPageTurnFeel.smooth,
      );
      final balancedMid = FastPageScrollPhysics.computeSettleDurationSeconds(
        distancePixels: 300.0,
        viewportDimension: 400.0,
        velocity: 1800.0,
        feel: ReaderPageTurnFeel.balanced,
      );
      expect(balancedMid, lessThan(smoothMid));

      final snappyZero = FastPageScrollPhysics.computeSettleDurationSeconds(
        distancePixels: 400.0,
        viewportDimension: 400.0,
        velocity: 0.0,
        feel: ReaderPageTurnFeel.snappy,
      );
      final balancedZero = FastPageScrollPhysics.computeSettleDurationSeconds(
        distancePixels: 400.0,
        viewportDimension: 400.0,
        velocity: 0.0,
        feel: ReaderPageTurnFeel.balanced,
      );
      final smoothZero = FastPageScrollPhysics.computeSettleDurationSeconds(
        distancePixels: 400.0,
        viewportDimension: 400.0,
        velocity: 0.0,
        feel: ReaderPageTurnFeel.smooth,
      );
      expect(snappyZero, lessThan(balancedZero));
      expect(balancedZero, lessThan(smoothZero));
      expect(
        ReaderPageTurnFeel.snappy.tapTurnDuration,
        lessThan(ReaderPageTurnFeel.balanced.tapTurnDuration),
      );
      expect(
        ReaderPageTurnFeel.balanced.tapTurnDuration,
        lessThan(ReaderPageTurnFeel.smooth.tapTurnDuration),
      );
    });

    test('all feels decelerate strictly monotonically with zero mid-flight braking and zero landing jerk', () {
      for (final feel in ReaderPageTurnFeel.values) {
        for (final velocity in <double>[0, 200, 600, 1500, 2500, 4500, 7000]) {
          final duration = FastPageScrollPhysics.computeSettleDurationSeconds(
            distancePixels: 340.0,
            viewportDimension: 400.0,
            velocity: velocity,
            feel: feel,
          );
          // Test both pure preset simulation (used by FastPageScrollPhysics)
          // and velocity-matched power simulation.
          for (final vOpt in <double?>[null, velocity]) {
            final sim = ViewPagerQuinticSimulation(
              start: 60.0,
              end: 400.0,
              durationSeconds: duration,
              exponent: feel.curveExponent,
              initialVelocity: vOpt,
            );
            const steps = 40;
            final dt = duration / steps;
            var prevSpeed = sim.dx(0.0);
            var prevPos = sim.x(0.0);
            var prevDecel = double.infinity;
            for (var i = 1; i <= steps; i++) {
              final t = dt * i;
              final pos = sim.x(t);
              final speed = sim.dx(t);
              final decel = prevSpeed - speed; // positive when decelerating
              expect(pos, greaterThanOrEqualTo(prevPos - 1e-6),
                  reason: '$feel v=$velocity vOpt=$vOpt must be monotonic');
              expect(pos, lessThanOrEqualTo(400.0 + 1e-6),
                  reason: '$feel v=$velocity vOpt=$vOpt must never overshoot');
              expect(speed, lessThanOrEqualTo(prevSpeed + 1e-6),
                  reason: '$feel v=$velocity vOpt=$vOpt must never accelerate after liftoff');
              expect(decel, lessThanOrEqualTo(prevDecel + 1e-4),
                  reason: '$feel v=$velocity vOpt=$vOpt deceleration must taper smoothly without mid-screen braking or wall-slam');
              prevPos = pos;
              prevSpeed = speed;
              prevDecel = decel;
            }
          }
        }
      }

      // Verify FastPageScrollPhysics produces exact undistorted Mihon quintic
      // `(t - 1)^5 + 1` on Smooth (not flattened to slope 2.75).
      final metrics = FixedScrollMetrics(
        minScrollExtent: 0.0,
        maxScrollExtent: 1200.0,
        pixels: 60.0,
        viewportDimension: 400.0,
        axisDirection: AxisDirection.right,
        devicePixelRatio: 3.0,
      );
      final smoothSim = const FastPageScrollPhysics(
        feel: ReaderPageTurnFeel.smooth,
      ).createBallisticSimulation(metrics, 1800.0)!
          as ViewPagerQuinticSimulation;
      expect(smoothSim.end, closeTo(400.0, 1e-6));
      // At u = 0.25 of Mihon quintic: 1 - 0.75^5 = 0.7626953125
      final atQuarter = smoothSim.x(smoothSim.durationSeconds * 0.25);
      expect((atQuarter - 60.0) / 340.0, closeTo(1.0 - 0.2373046875, 1e-6));
      // At u = 0.50 of Mihon quintic: 1 - 0.5^5 = 0.96875
      final atHalf = smoothSim.x(smoothSim.durationSeconds * 0.50);
      expect((atHalf - 60.0) / 340.0, closeTo(1.0 - 0.03125, 1e-6));

      // Verify opposing-velocity snap-back returns crisply (~120-165ms) instead
      // of crawling for 600ms after a sub-threshold forward drag.
      final snapBackPhysics = FastPageScrollPhysics(
        feel: ReaderPageTurnFeel.smooth,
        dragStartPageProvider: () => 0,
        dragStartPixelsProvider: () => 0.0,
        dragPointerTravelProvider: () => 40.0,
      );
      final snapBackMetrics = FixedScrollMetrics(
        minScrollExtent: 0.0,
        maxScrollExtent: 1200.0,
        pixels: 40.0,
        viewportDimension: 400.0,
        axisDirection: AxisDirection.right,
        devicePixelRatio: 3.0,
      );
      final snapBack = snapBackPhysics.createBallisticSimulation(
        snapBackMetrics,
        350.0, // below 400dp/s forward -> snaps BACK to 0.0
      )! as ViewPagerQuinticSimulation;
      expect(snapBack.end, closeTo(0.0, 1e-6));
      expect(snapBack.durationSeconds, lessThan(0.200),
          reason: 'Opposing-velocity snap-back must return crisply, never crawl for 600ms');
    });
  });

  group('Feel contract: quintic glide', () {
    test('curve is the exact (t-1)^5 + 1 quintic', () {
      const curve = MihonViewPagerCurve();
      expect(curve.transform(0.0), closeTo(0.0, 1e-9));
      expect(curve.transform(0.5), closeTo(1.0 - 0.03125, 1e-9));
      expect(curve.transform(1.0), closeTo(1.0, 1e-9));
      var previous = -1.0;
      for (var i = 0; i <= 20; i++) {
        final value = curve.transform(i / 20);
        expect(value, greaterThanOrEqualTo(previous));
        previous = value;
      }
    });

    test('simulation enters at full velocity and stops exactly on target', () {
      final sim = ViewPagerQuinticSimulation(
        start: 100.0,
        end: 500.0,
        durationSeconds: 0.4,
      );
      expect(sim.x(0.0), 100.0);
      expect(sim.x(0.4), 500.0);
      expect(sim.x(0.2), greaterThan(100.0));
      expect(sim.x(0.2), lessThan(500.0));
      // No spring: velocity is maximal at release and zero at the end.
      expect(sim.dx(0.0), greaterThan(sim.dx(0.2)));
      expect(sim.dx(0.4), 0.0);
      expect(sim.isDone(0.4), isTrue);
      expect(sim.isDone(0.39), isFalse);
    });
  });

  group('Feel contract: viewer structure', () {
    Widget viewer(PageController controller, ScrollPhysics physics) {
      return MaterialApp(
        home: Scaffold(
          body: MangaPagedViewer(
            itemCount: 4,
            pageController: controller,
            scrollPhysics: physics,
            itemBuilder: (_, i) => ColoredBox(
              color: i.isEven ? Colors.grey : Colors.blueGrey,
              child: Center(child: Text('page $i')),
            ),
          ),
        ),
      );
    }

    testWidgets('pageSnapping stays off and implicit scrolling stays on',
        (tester) async {
      final controller = PageController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(viewer(
        controller,
        const FastPageScrollPhysics(parent: ClampingScrollPhysics()),
      ));
      await tester.pump();

      final pageView = tester.widget<PageView>(find.byType(PageView));
      // `pageSnapping: true` would wrap the physics in Flutter's stock spring
      // and silently bypass FastPageScrollPhysics.
      expect(pageView.pageSnapping, isFalse);
      // Mihon's offscreenPageLimit = 1: the next page must be built first.
      expect(pageView.allowImplicitScrolling, isTrue);
    });

    testWidgets('physics object identity survives a parent rebuild',
        (tester) async {
      final controller = PageController();
      addTearDown(controller.dispose);
      const physics = FastPageScrollPhysics(parent: ClampingScrollPhysics());
      await tester.pumpWidget(viewer(controller, physics));
      await tester.pump();
      final first = tester.widget<PageView>(find.byType(PageView)).physics;

      // A rebuild with the same ScrollPhysics instance must not hand the
      // Scrollable a new physics object: that would recreate its
      // ScrollPosition and drop an in-flight drag.
      await tester.pumpWidget(viewer(controller, physics));
      await tester.pump();
      final second = tester.widget<PageView>(find.byType(PageView)).physics;

      expect(identical(first, second), isTrue);
    });

    testWidgets('prebuilds N-1 and N+1 at rest without mounting N+2 on Frame 1 of drag',
        (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final built = <int>{};
      final controller = PageController(initialPage: 2);
      addTearDown(controller.dispose);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: MangaPagedViewer(
            itemCount: 8,
            pageController: controller,
            scrollPhysics:
                const FastPageScrollPhysics(parent: ClampingScrollPhysics()),
            itemBuilder: (_, i) {
              built.add(i);
              return ColoredBox(
                color: i.isEven ? Colors.grey : Colors.blueGrey,
                child: Center(child: Text('page $i')),
              );
            },
          ),
        ),
      ));
      await tester.pump();

      // At rest on page 2, Mihon offscreenPageLimit = 1: pages 1, 2, 3 are built; 4 is not.
      expect(built.containsAll(<int>{1, 2, 3}), isTrue);
      expect(built.contains(4), isFalse);

      // Drag 15% toward page 3 (60dp): page 4 (N+2) MUST NOT mount on Frame 1!
      final gesture = await tester.startGesture(const Offset(300, 400));
      await gesture.moveBy(const Offset(-60, 0));
      await tester.pump();
      expect(built.contains(4), isFalse,
          reason: 'Page N+2 must not build/decode during initial drag frames');
      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('live smooth, balanced, and snappy presets produce distinct glide trajectories',
        (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Future<double> sampleAt(ReaderPageTurnFeel feel, int ms) async {
        final controller = PageController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(viewer(
          controller,
          FastPageScrollPhysics(
            parent: const ClampingScrollPhysics(),
            feel: feel,
          ),
        ));
        await tester.pump();
        await tester.fling(find.byType(PageView), const Offset(-100, 0), 1800);
        await tester.pump(Duration(milliseconds: ms));
        return controller.position.pixels;
      }

      // At 120ms after an identical 1800px/s flick, Snappy has progressed
      // noticeably further than Balanced, which is noticeably ahead of Smooth.
      final smoothPos = await sampleAt(ReaderPageTurnFeel.smooth, 120);
      final balancedPos = await sampleAt(ReaderPageTurnFeel.balanced, 120);
      final snappyPos = await sampleAt(ReaderPageTurnFeel.snappy, 120);
      expect(smoothPos, lessThan(balancedPos));
      expect(balancedPos, lessThan(snappyPos));
    });
  });

  group('Feel contract: no remount under a finger', () {
    testWidgets('dragging never bumps the chapter mount generation',
        (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({'reader_mode': 'ltr'});
      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeStore(),
        localProgress: LocalProgressStore(),
      );
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ],
        child: MaterialApp(
          home: ReaderScreen(
            entry: const SourceEntry(
              sourceId: 'feel_contract',
              key: 'title-1',
              title: 'Test Title',
              coverUrl: '',
            ),
            source: _FourPageSource(),
          ),
        ),
      ));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }

      final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
      final generation = state.debugChapterMountGen;

      final gesture = await tester.startGesture(const Offset(200, 400));
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await gesture.moveBy(const Offset(-40, 0));
        await tester.pump(const Duration(milliseconds: 16));
        // The pager must never be rebuilt or re-keyed while a drag is live.
        expect(state.debugChapterMountGen, generation);
      }
      await gesture.up();
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(state.debugChapterMountGen, generation);
    });
  });
}

class _FakeStore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _FourPageSource extends ChapterSource {
  @override
  String get id => 'feel_contract';
  @override
  String get name => id;
  @override
  String get keyPrefix => 'md';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        Chapter(id: 'c1', number: 1.0, title: 'Chapter 1'),
        Chapter(id: 'c2', number: 2.0, title: 'Chapter 2'),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async => [
        for (var i = 0; i < 4; i++)
          'https://example.com/${chapter.id}_p$i.jpg',
      ];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];
  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();
}
