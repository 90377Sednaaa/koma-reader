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
      expect(FastPageScrollPhysics.smoothMinSettleDurationMs, 320.0);
      expect(FastPageScrollPhysics.balancedMinSettleDurationMs, 220.0);
      expect(FastPageScrollPhysics.snappyMinSettleDurationMs, 150.0);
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
          expect(snappy, greaterThanOrEqualTo(0.150 - 1e-9));
          expect(snappy, lessThanOrEqualTo(0.260 + 1e-9));
        }
      }
    });

    test('smooth settle stays within [320ms, 560ms]', () {
      for (final distance in <double>[1, 40, 200, 400]) {
        for (final velocity in <double>[0, 120, 900, 6000]) {
          final seconds = FastPageScrollPhysics.computeSettleDurationSeconds(
            distancePixels: distance,
            viewportDimension: 400.0,
            velocity: velocity,
            feel: ReaderPageTurnFeel.smooth,
          );
          expect(seconds, greaterThanOrEqualTo(0.320 - 1e-9));
          expect(seconds, lessThanOrEqualTo(0.560 + 1e-9));
        }
      }
    });

    test('balanced settle stays in [220ms, 400ms] and sits between snappy and smooth', () {
      expect(readerPageTurnFeelFromName('balanced'), ReaderPageTurnFeel.balanced);
      expect(
        ReaderPageTurnFeel.balanced.tapTurnDuration,
        const Duration(milliseconds: 260),
      );
      for (final distance in <double>[1, 40, 200, 400]) {
        for (final velocity in <double>[0, 120, 900, 6000]) {
          final seconds = FastPageScrollPhysics.computeSettleDurationSeconds(
            distancePixels: distance,
            viewportDimension: 400.0,
            velocity: velocity,
            feel: ReaderPageTurnFeel.balanced,
          );
          expect(seconds, greaterThanOrEqualTo(0.220 - 1e-9));
          expect(seconds, lessThanOrEqualTo(0.400 + 1e-9));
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
