import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/unfold/unfold_m3_shapes.dart';
import 'package:koma/screens/unfold/unfold_milestone_dial.dart';
import 'package:koma/screens/unfold/unfold_models.dart';
import 'package:koma/screens/unfold/unfold_panel_layout.dart';
import 'package:koma/screens/unfold/unfold_share_card.dart';
import 'package:koma/screens/unfold/unfold_story_milestones_slide.dart';
import 'package:koma/screens/unfold/unfold_story_screen.dart';
import 'package:koma/screens/unfold/unfold_story_shapes.dart';

void main() {
  final sampleData = KomaUnfoldData(
    period: UnfoldPeriod.monthly(year: 2026, month: 10),
    totalChapters: 42,
    activeDays: 14,
    estimatedMinutes: 105,
    topTitle: const TopMangaEntry(
      key: 'k1',
      title: 'Chainsaw Man',
      coverUrl: '',
      sourceId: 'source_alpha',
      chaptersRead: 25,
    ),
    top5: const [
      TopMangaEntry(
        key: 'k1',
        title: 'Chainsaw Man',
        coverUrl: '',
        sourceId: 'source_alpha',
        chaptersRead: 25,
      ),
      TopMangaEntry(
        key: 'k2',
        title: 'DanDaDan',
        coverUrl: '',
        sourceId: 'source_alpha',
        chaptersRead: 10,
      ),
    ],
    persona: const ReadingPersona(
      type: PersonaType.theDevotee,
      title: 'The Devotee',
      badgeGlyph: '⚡',
      tagline: 'Loyal to the plot',
      description: 'You dedicated over 60% of your reading to one series.',
    ),
    peakDay: DateTime(2026, 10, 10),
    peakDayChapters: 12,
    proceduralSeed: 1024,
  );

  testWidgets(
      'Story screen navigates slides on tap right and tap left with parallax opening and rotating X',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: KomaUnfoldStoryScreen(data: sampleData),
      ),
    );
    await tester.pump();

    // Slide 0 (Opening) — no floating background covers, has rotating X + Begin
    expect(find.textContaining('in panels'), findsOneWidget);
    expect(find.text('October 2026'), findsOneWidget);
    expect(find.text('Begin'), findsOneWidget);
    expect(find.text('コマ'), findsNothing);
    expect(find.byType(UnfoldRotatingCross), findsOneWidget);
    expect(find.byType(UnfoldCoverCollage), findsNothing);
    expect(find.byType(UnfoldM3ShapeFrame), findsNothing);

    // Tap right half (x = 600) to advance to Slide 1 (Volume)
    await tester.tapAt(const Offset(600, 500));
    await settleSlideChange(tester);
    expect(find.textContaining('42'), findsOneWidget);
    expect(find.text('CHAPTERS READ'), findsOneWidget);
    expect(find.text('PEAK DAY'), findsOneWidget);

    // Tap left third (x = 100) to return to Slide 0
    await tester.tapAt(const Offset(100, 500));
    await settleSlideChange(tester);
    expect(find.textContaining('in panels'), findsOneWidget);
  });

  testWidgets('Story screen advances through all slides with distinct per-slide centerpieces',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: KomaUnfoldStoryScreen(data: sampleData),
      ),
    );
    await tester.pump();

    // Slide 0: Opening
    expect(find.textContaining('in panels'), findsOneWidget);

    // Advance -> Slide 1: Volume
    await tester.tapAt(const Offset(600, 500));
    await settleSlideChange(tester);
    expect(find.textContaining('42'), findsOneWidget);
    expect(find.byType(UnfoldM3GraphicShape), findsWidgets);

    // Advance -> Slide 2: #1 Obsession (3D Spotlight Cover)
    await tester.tapAt(const Offset(600, 500));
    await settleSlideChange(tester);
    expect(find.text('Chainsaw Man'), findsOneWidget);
    expect(find.byType(UnfoldSpotlightCover3D), findsOneWidget);

    // Advance -> Slide 3: Fresh Horizons (empty -> DEEP FOCUS)
    await tester.tapAt(const Offset(600, 500));
    await settleSlideChange(tester);
    expect(find.textContaining('DEEP FOCUS'), findsOneWidget);

    // Advance -> Slide 4: Top 5
    await tester.tapAt(const Offset(600, 500));
    await settleSlideChange(tester);
    expect(find.text('TOP 5'), findsOneWidget);
    expect(find.text('DanDaDan'), findsOneWidget);
    expect(find.byType(UnfoldTankobonFrame), findsWidgets);

    // Advance -> Slide 5: Persona (Harmonized M3 Crest, no raw emoji / white Obi)
    await tester.tapAt(const Offset(600, 500));
    await settleSlideChange(tester);
    expect(find.text('THE DEVOTEE'), findsOneWidget);
    expect(find.text('READER ARCHETYPE'), findsOneWidget);
    expect(find.byType(UnfoldPersonaCrest), findsOneWidget);
    expect(find.text('⚡'), findsNothing);
    expect(find.text('深夜の読者'), findsNothing);

    // Advance -> Slide 6: Finale
    await tester.tapAt(const Offset(600, 500));
    await settleSlideChange(tester);
    expect(find.byType(UnfoldShareCard), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Remix'), findsOneWidget);
  });

  testWidgets('Slide 3 Fresh Horizons displays staggered newly started Tankobon covers',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final dataWithNew = KomaUnfoldData(
      period: UnfoldPeriod.monthly(year: 2026, month: 10),
      totalChapters: 30,
      activeDays: 10,
      estimatedMinutes: 75,
      topTitle: const TopMangaEntry(
        key: 'k1',
        title: 'Chainsaw Man',
        coverUrl: '',
        sourceId: 'source_alpha',
        chaptersRead: 20,
      ),
      top5: const [],
      persona: const ReadingPersona(
        type: PersonaType.theExplorer,
        title: 'The Explorer',
        badgeGlyph: '🧭',
        tagline: 'Always wandering',
        description: 'You love exploring new manga.',
      ),
      proceduralSeed: 555,
      newlyStarted: [
        NewMangaEntry(
          key: 'k-new',
          title: 'Sakamoto Days',
          coverUrl: '',
          sourceId: 'source_alpha',
          startedAt: DateTime(2026, 10, 4),
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: KomaUnfoldStoryScreen(data: dataWithNew),
      ),
    );
    await tester.pump();

    // Advance to Slide 3 (Opening -> Volume -> Obsession -> Fresh Horizons)
    await tester.tapAt(const Offset(600, 500));
    await settleSlideChange(tester);
    await tester.tapAt(const Offset(600, 500));
    await settleSlideChange(tester);
    await tester.tapAt(const Offset(600, 500));
    await settleSlideChange(tester);

    expect(find.text('FRESH HORIZONS'), findsOneWidget);
    expect(find.text('Sakamoto Days'), findsOneWidget);
    expect(find.byType(UnfoldTankobonFrame), findsOneWidget);
    expect(find.byType(UnfoldM3ShapeFrame), findsNothing);
  });

  testWidgets('Close button pops the story screen', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final observer = _TestNavigatorObserver();
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        home: const Scaffold(body: Text('Root')),
      ),
    );
    await tester.pump();

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(
      MaterialPageRoute(builder: (_) => KomaUnfoldStoryScreen(data: sampleData)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final closeBtn = find.byIcon(Icons.close);
    expect(closeBtn, findsOneWidget);
    await tester.tap(closeBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(observer.didPopRoute, isTrue);
  });

  testWidgets('Long press pauses story advancement', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: KomaUnfoldStoryScreen(data: sampleData),
      ),
    );
    await tester.pump();

    final gesture = await tester.startGesture(const Offset(400, 500));
    await tester.pump(const Duration(seconds: 1));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.textContaining('in panels'), findsOneWidget);
  });

  testWidgets('Horizontal swipe navigates forward and backward between slides',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: KomaUnfoldStoryScreen(data: sampleData),
      ),
    );
    await tester.pump();
    expect(find.textContaining('in panels'), findsOneWidget);

    await tester.fling(
      find.byType(KomaUnfoldStoryScreen),
      const Offset(-300, 0),
      1000,
    );
    await settleSlideChange(tester);
    expect(find.textContaining('42'), findsOneWidget);

    await tester.fling(
      find.byType(KomaUnfoldStoryScreen),
      const Offset(300, 0),
      1000,
    );
    await settleSlideChange(tester);
    expect(find.textContaining('in panels'), findsOneWidget);
  });

  testWidgets('Tapping Begin pill advances cleanly to Slide 1', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: KomaUnfoldStoryScreen(data: sampleData),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Begin'));
    await settleSlideChange(tester);
    expect(find.textContaining('42'), findsOneWidget);
    expect(find.text('CHAPTERS READ'), findsOneWidget);
  });

  testWidgets(
      'Finale Remix cycles UnfoldShareCard rapidly with zero GlobalKey errors',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: KomaUnfoldStoryScreen(data: sampleData),
      ),
    );
    await tester.pump();

    for (int i = 0; i < 6; i++) {
      await tester.tapAt(const Offset(600, 500));
      await settleSlideChange(tester);
    }

    final remixBtn = find.text('Remix');
    expect(remixBtn, findsOneWidget);

    for (int tap = 0; tap < 3; tap++) {
      await tester.tap(remixBtn);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(seconds: 1));

    expect(tester.takeException(), isNull);
    final card = tester.widget<UnfoldShareCard>(find.byType(UnfoldShareCard));
    expect(card.remixIndex, equals(3));
  });

  testWidgets('All 7 slides including Finale fit 320x568 with zero overflow',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: KomaUnfoldStoryScreen(data: sampleData),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    for (int slide = 1; slide < 7; slide++) {
      await tester.tapAt(const Offset(240, 280));
      await settleSlideChange(tester);
      expect(tester.takeException(), isNull, reason: 'overflow on slide $slide');
    }
    expect(find.byType(UnfoldShareCard), findsOneWidget);
  });

  testWidgets(
      'Yearly Unfold with full extended stats renders on 320x568 with zero overflow',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final richYearlyData = KomaUnfoldData(
      period: UnfoldPeriod.yearly(year: 2025),
      totalChapters: 420,
      activeDays: 98,
      estimatedMinutes: 1050,
      topTitle: sampleData.topTitle,
      top5: sampleData.top5,
      persona: sampleData.persona,
      peakDay: DateTime(2025, 11, 15),
      peakDayChapters: 24,
      proceduralSeed: 2025,
      longestStreak: 19,
      uniqueSeriesRead: 14,
      favoriteWeekday: 'Saturday',
      peakReadingWindow: 'Evening',
      peakMonth: 'November',
      peakMonthChapters: 88,
      newlyStarted: [
        NewMangaEntry(
          key: 'n1',
          title: 'Dandadan',
          coverUrl: '',
          sourceId: 'source_alpha',
          startedAt: DateTime(2025, 2, 10),
        ),
        NewMangaEntry(
          key: 'n2',
          title: 'Blue Lock',
          coverUrl: '',
          sourceId: 'source_alpha',
          startedAt: DateTime(2025, 5, 18),
        ),
        NewMangaEntry(
          key: 'n3',
          title: 'Jujutsu Kaisen',
          coverUrl: '',
          sourceId: 'source_alpha',
          startedAt: DateTime(2025, 8, 22),
        ),
        NewMangaEntry(
          key: 'n4',
          title: 'Sakamoto Days',
          coverUrl: '',
          sourceId: 'source_alpha',
          startedAt: DateTime(2025, 10, 1),
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: KomaUnfoldStoryScreen(data: richYearlyData),
      ),
    );
    await tester.pump();

    // Slide 1: Volume — check Best Streak, Time Read, and Peak Month
    await tester.tapAt(const Offset(240, 280));
    await settleSlideChange(tester);
    expect(find.text('TIME READ'), findsOneWidget);
    expect(find.text('BEST STREAK'), findsOneWidget);
    expect(find.text('19d'), findsOneWidget);
    expect(find.text('NOV'), findsOneWidget);
    expect(find.text('88 chapters'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Advance through Slides 2..5 (Obsession, Fresh Horizons with +1 overflow, Top 5, Persona)
    for (int slide = 2; slide <= 5; slide++) {
      await tester.tapAt(const Offset(240, 280));
      await settleSlideChange(tester);
      expect(tester.takeException(), isNull, reason: 'overflow on slide $slide');
    }
    expect(find.text('Evening'), findsOneWidget);
    expect(find.text('Sat'), findsOneWidget);
    expect(find.byType(UnfoldPersonaCrest), findsOneWidget);
  });

  testWidgets('Yearly story includes animated Milestones slide before Finale',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final yearlyWithMilestones = KomaUnfoldData(
      period: UnfoldPeriod.yearly(year: 2026),
      totalChapters: 1200,
      activeDays: 180,
      estimatedMinutes: 3000,
      topTitle: sampleData.topTitle,
      top5: sampleData.top5,
      persona: sampleData.persona,
      proceduralSeed: 4096,
      milestones: [
        UnfoldMilestone(
          kind: UnfoldMilestoneKind.chapters,
          threshold: 50000,
          displayValue: '50K',
          label: 'Chapters Read',
          reachedAt: DateTime(2026, 11, 20),
          accentHex: 0xFFE0F2FE,
          secondaryHex: 0xFFA855F7,
          tier: 7,
        ),
        UnfoldMilestone(
          kind: UnfoldMilestoneKind.streak,
          threshold: 365,
          displayValue: '1y',
          label: 'Year Streak',
          reachedAt: DateTime(2026, 10, 12),
          accentHex: 0xFFFB7185,
          secondaryHex: 0xFFDC2626,
          tier: 6,
        ),
        UnfoldMilestone(
          kind: UnfoldMilestoneKind.minutes,
          threshold: 1000,
          displayValue: '1K',
          label: 'Minutes Read',
          reachedAt: DateTime(2026, 5, 3),
          accentHex: 0xFF38BDF8,
          secondaryHex: 0xFF06B6D4,
          tier: 2,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: KomaUnfoldStoryScreen(data: yearlyWithMilestones),
      ),
    );
    await tester.pump();

    // Advance 6 times: Slide 0 -> 1 -> 2 -> 3 -> 4 -> 5 -> 6 (Milestones)
    for (int i = 0; i < 6; i++) {
      await tester.tapAt(const Offset(320, 450));
      await settleSlideChange(tester);
    }

    expect(find.byType(UnfoldStoryMilestonesSlide), findsOneWidget);
    expect(find.text('MILESTONES UNLOCKED • 2026'), findsOneWidget);
    expect(find.text('50,000 Chapters Read'), findsOneWidget);
    expect(find.text('MYTHIC • PRISMATIC DIAMOND'), findsNothing);
    expect(find.byType(UnfoldMilestoneDial), findsNWidgets(3));
    expect(tester.takeException(), isNull);

    // Advance once more -> Slide 7 (Grand Finale poster)
    await tester.tapAt(const Offset(320, 450));
    await settleSlideChange(tester);
    expect(find.byType(UnfoldShareCard), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _TestNavigatorObserver extends NavigatorObserver {
  bool didPopRoute = false;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    didPopRoute = true;
    super.didPop(route, previousRoute);
  }
}

/// Advances past the 940ms field dissolve, the content swap at 55%, and the
/// rolling counters' own 300ms run.
Future<void> settleSlideChange(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}
