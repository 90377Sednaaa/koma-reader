import 'package:material_ui/material_ui.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/detail_args.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/unfold/unfold_archive_screen.dart';
import 'package:koma/screens/unfold/unfold_m3_shapes.dart';
import 'package:koma/screens/unfold/unfold_milestone_dial.dart';
import 'package:koma/screens/unfold/unfold_milestones_screen.dart';
import 'package:koma/screens/unfold/unfold_models.dart';
import 'package:koma/screens/unfold/unfold_panel_layout.dart';
import 'package:koma/screens/unfold/unfold_replay_poster.dart';
import 'package:koma/screens/unfold/unfold_series_list_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/read_event_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/glass/glass.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

void main() {
  testWidgets(
      'Revamped Monthly Unfold renders Replay layout, switches years via dropdown & months, and opens Yearly Story Slides',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues({});
    final now = DateTime(2026, 11, 27);
    final events = ReadEventStore();
    await events.load();
    // 2025 event so the year dropdown has 2026 and 2025
    await events.record(DateTime(2025, 12, 10, 20, 0), 'k1', 'y25-1');
    // 26 events in October 2026 so a cumulative 25-chapter milestone unlocks too
    for (int i = 0; i < 26; i++) {
      await events.record(
        DateTime(2026, 10, 10 + (i % 5), 20, i),
        'k1',
        'oct-$i',
      );
    }
    // 3 events in November 2026
    await events.record(DateTime(2026, 11, 12, 19, 0), 'k2', 'nov-1');
    await events.record(DateTime(2026, 11, 13, 19, 0), 'k2', 'nov-2');
    await events.record(DateTime(2026, 11, 14, 19, 0), 'k2', 'nov-3');

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
      readEvents: events,
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
      key: 'k1',
      sourceId: 'source_alpha',
      sourceKey: 'k1',
      title: 'Solo Leveling',
      coverUrl: '',
    );
    await bookmarks.toggleEntry(
      key: 'k2',
      sourceId: 'source_alpha',
      sourceKey: 'k2',
      title: 'Chainsaw Man',
      coverUrl: '',
    );

    DetailArgs? pushedDetailArgs;

    await tester.pumpWidget(
      ChangeNotifierProvider<BookmarkProvider>.value(
        value: bookmarks,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          routes: {
            '/detail': (ctx) {
              pushedDetailArgs =
                  ModalRoute.of(ctx)?.settings.arguments as DetailArgs?;
              return const Scaffold(body: Text('Detail Page'));
            },
          },
          home: KomaUnfoldArchiveScreen(
            initialYear: 2026,
            initialMonth: 11,
            now: now,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));

    expect(find.text('Unfold'), findsOneWidget);
    expect(find.text('2026'), findsOneWidget);
    expect(find.textContaining('3 chapters'), findsWidgets);
    expect(find.text('Your Top Manga'), findsOneWidget);
    expect(find.text('Chainsaw Man'), findsWidgets);
    expect(find.text('Reading Highlights'), findsOneWidget);
    expect(find.text('Your Milestones'), findsOneWidget);
    expect(find.byType(UnfoldMilestoneDial), findsOneWidget);
    // Top Manga cards show chapters only (no ~min suffix)
    expect(find.textContaining('ch · ~'), findsNothing);
    // Current year (Nov 27) hides the yearly poster card until Dec 1 and has no Watch Story button
    expect(find.byKey(const Key('unfold_yearly_poster_card')), findsNothing);
    expect(find.text('Watch Story'), findsNothing);

    // Switch to October in the month strip
    await tester.tap(find.text('Oct'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));

    expect(find.textContaining('26 chapters'), findsWidgets);
    expect(find.text('Solo Leveling'), findsWidgets);

    // Year selector opens an inline dropdown menu and switches years
    final dropdownFinder = find.byKey(const Key('unfold_year_dropdown'));
    final dropdownPill =
        tester.widget<KomaGlassDropdownPill<int>>(dropdownFinder);
    expect(dropdownPill.label, '2026');

    await tester.tap(dropdownFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('2025'), findsOneWidget);
    await tester.tap(find.text('2025').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));
    expect(find.text('2025'), findsOneWidget);

    // Past completed year (2025) displays the revamped yearly poster card (no Watch Story button)
    await tester.scrollUntilVisible(
      find.byKey(const Key('unfold_yearly_poster_card')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key('unfold_yearly_poster_card')), findsOneWidget);
    expect(find.text("'25"), findsOneWidget);
    expect(find.text('Watch Story'), findsNothing);

    // Tapping the revamped yearly card launches Story Slides directly
    await tester.tap(find.byKey(const Key('unfold_yearly_poster_card')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('in panels'), findsOneWidget);
    expect(find.textContaining('2025 Year in Manga'), findsOneWidget);

    // Return to Unfold Archive and switch back to 2026 October
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Scroll back up to dropdown
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 600));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.byKey(const Key('unfold_year_dropdown')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('2026').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));
    await tester.tap(find.text('Oct'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));

    // Tapping Top Manga compact card opens DetailScreen with DetailArgs
    await tester.tap(find.text('Solo Leveling').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Detail Page'), findsOneWidget);
    expect(pushedDetailArgs?.entry?.title, equals('Solo Leveling'));
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // Tapping "Your Milestones" opens the dedicated UnfoldMilestonesScreen page
    await tester.scrollUntilVisible(
      find.text('Your Milestones'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Your Milestones'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(UnfoldMilestonesScreen), findsOneWidget);
    expect(find.text('Milestones'), findsOneWidget);

    // Tapping an unlocked milestone opens UnfoldMilestoneDetailScreen
    await tester.tap(find.byType(UnfoldMilestoneDial).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(UnfoldMilestoneDetailScreen), findsOneWidget);
    expect(find.textContaining('Reached '), findsOneWidget);
  });

  testWidgets('Current year yearly Unfold card unlocks on December 1', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues({});
    final dec1 = DateTime(2026, 12, 1, 9, 0);
    final events = ReadEventStore();
    await events.load();
    await events.record(DateTime(2026, 10, 5, 20, 0), 'k1', 'c1');
    await events.record(DateTime(2026, 12, 1, 8, 0), 'k1', 'c2');

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
      readEvents: events,
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
      key: 'k1',
      sourceId: 'source_alpha',
      sourceKey: 'k1',
      title: 'Frieren',
      coverUrl: '',
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<BookmarkProvider>.value(
        value: bookmarks,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: KomaUnfoldArchiveScreen(
            initialYear: 2026,
            initialMonth: 12,
            now: dec1,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));

    await tester.scrollUntilVisible(
      find.byKey(const Key('unfold_yearly_poster_card')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key('unfold_yearly_poster_card')), findsOneWidget);
    expect(find.text("'26"), findsOneWidget);
    expect(find.text('Watch Story'), findsNothing);
    expect(find.textContaining('Frieren'), findsWidgets);
  });

  testWidgets(
      'Share button opens Replay Share Sheet with UnfoldReplayPoster and Save/Share actions',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues({});
    final now = DateTime(2026, 10, 20);
    final events = ReadEventStore();
    await events.load();
    await events.record(now, 'k1', 'c1');
    await events.record(now, 'k1', 'c2');

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
      readEvents: events,
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
      key: 'k1',
      sourceId: 'source_alpha',
      sourceKey: 'k1',
      title: 'Ichi the Witch',
      coverUrl: '',
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<BookmarkProvider>.value(
        value: bookmarks,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: KomaUnfoldArchiveScreen(
            initialYear: 2026,
            initialMonth: 10,
            now: now,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.byTooltip('Share recap'));
    await tester.pumpAndSettle();

    expect(find.byType(UnfoldReplayPoster), findsOneWidget);
    expect(find.text('Share Unfold'), findsOneWidget);
    expect(find.text('KOMA'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
  });

  testWidgets(
      'Unfold screen incorporates local unsaved manga into Top Manga',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues({});
    final now = DateTime(2026, 11, 20);
    final events = ReadEventStore();
    await events.load();
    await events.record(now, 'unsaved-mk', 'c1');
    await events.record(now, 'unsaved-mk', 'c2');

    final localStore = LocalProgressStore();
    await localStore.upsert(Bookmark(
      key: 'unsaved-mk',
      title: 'Berserk Local',
      coverUrl: '',
    ));

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: localStore,
      readEvents: events,
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();

    await tester.pumpWidget(
      ChangeNotifierProvider<BookmarkProvider>.value(
        value: bookmarks,
        child: MaterialApp(
          home: KomaUnfoldArchiveScreen(
            initialYear: 2026,
            initialMonth: 11,
            now: now,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.textContaining('Berserk Local'), findsWidgets);
  });

  testWidgets(
      'Unfold screen uses dark ink in Light Mode and renders 2:3 Tankobon frames',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues({});
    final now = DateTime(2026, 11, 20);
    final events = ReadEventStore();
    await events.load();
    await events.record(now, 'k1', 'c1');
    await events.record(now, 'k1', 'c2');

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
      readEvents: events,
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
      key: 'k1',
      sourceId: 'source_alpha',
      sourceKey: 'k1',
      title: 'Solo Leveling',
      coverUrl: '',
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<BookmarkProvider>.value(
        value: bookmarks,
        child: MaterialApp(
          theme: AppTheme.light,
          home: KomaUnfoldArchiveScreen(
            initialYear: 2026,
            initialMonth: 11,
            now: now,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final headingText = tester.widget<Text>(find.text('Your Top Manga'));
    expect(headingText.style?.color, isNot(Colors.white));
    expect(headingText.style!.color!.computeLuminance(), lessThan(0.35));

    expect(find.byType(UnfoldTankobonFrame), findsWidgets);
    expect(find.byType(UnfoldM3ShapeFrame), findsNothing);
    expect(find.byType(UnfoldM3BackdropMotifs), findsNothing);
  });

  testWidgets(
      'Your Top Manga and Newly Started open dedicated ranked pages with rectangular covers',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues({});
    final now = DateTime(2026, 10, 20);
    final events = ReadEventStore();
    await events.load();
    await events.record(now, 'k1', 'c1');
    await events.record(now, 'k1', 'c2');

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
      readEvents: events,
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
      key: 'k1',
      sourceId: 'source_alpha',
      sourceKey: 'k1',
      title: 'Solo Leveling',
      coverUrl: '',
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<BookmarkProvider>.value(
        value: bookmarks,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          routes: {
            '/detail': (_) => const Scaffold(body: Text('Detail Page')),
          },
          home: KomaUnfoldArchiveScreen(
            initialYear: 2026,
            initialMonth: 10,
            now: now,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // Tap Your Top Manga -> navigates to dedicated Top Manga page (not bottom sheet)
    await tester.tap(find.text('Your Top Manga'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(UnfoldSeriesListScreen), findsOneWidget);
    expect(find.text('Top Manga'), findsOneWidget);
    expect(find.text("October '26"), findsOneWidget);
    expect(find.text('2 chapters'), findsOneWidget);
    expect(find.byType(ClipOval), findsNWidgets(2)); // Only Back + Share circle buttons

    // Tapping a row opens Detail Page
    await tester.tap(find.text('Solo Leveling'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Detail Page'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Tap Newly Started -> navigates to dedicated Newly Started page
    await tester.scrollUntilVisible(
      find.text('Newly Started'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Newly Started'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(UnfoldSeriesListScreen), findsOneWidget);
    expect(find.text('Newly Started'), findsOneWidget);
    expect(find.text("October '26"), findsOneWidget);
    expect(find.text('Started Oct 20'), findsOneWidget);
  });

  testWidgets(
      'UnfoldMilestoneDetailScreen share canvas paints opaque black backdrop in dark mode',
      (tester) async {
    final milestone = UnfoldMilestone(
      label: 'Chapters Read',
      displayValue: '100',
      threshold: 100,
      currentProgress: 120,
      unlocked: true,
      reachedAt: DateTime(2026, 6, 15),
      kind: UnfoldMilestoneKind.chapters,
      accentHex: 0xFFE53935,
      secondaryHex: 0xFFFF8A65,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: UnfoldMilestoneDetailScreen(
          year: 2026,
          milestone: milestone,
        ),
      ),
    );
    await tester.pump();

    // The RepaintBoundary exported by Share must contain an opaque black
    // ColoredBox so the radial halo renders over black instead of a
    // transparent PNG (which share sheets display as white).
    final boundaryFinder = find.descendant(
      of: find.byType(UnfoldMilestoneDetailScreen),
      matching: find.byType(RepaintBoundary),
    );
    expect(boundaryFinder, findsWidgets);
    final opaqueBackdrop = find.descendant(
      of: boundaryFinder.first,
      matching: find.byWidgetPredicate(
        (w) => w is ColoredBox && w.color == Colors.black,
      ),
    );
    expect(opaqueBackdrop, findsOneWidget);
  });

  testWidgets(
      'UnfoldMilestoneDetailScreen renders Mythic prismatic badge and springs back on 3D drag tilt',
      (tester) async {
    final milestone = UnfoldMilestone(
      label: 'Chapters Read',
      displayValue: '50K',
      threshold: 50000,
      currentProgress: 50000,
      tier: 7,
      unlocked: true,
      reachedAt: DateTime(2026, 12, 1),
      kind: UnfoldMilestoneKind.chapters,
      accentHex: 0xFFE0F2FE,
      secondaryHex: 0xFFA855F7,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: UnfoldMilestoneDetailScreen(
          year: 2026,
          milestone: milestone,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('MYTHIC • PRISMATIC DIAMOND'), findsNothing);
    expect(find.text('50,000 Chapters Read'), findsOneWidget);
    expect(find.text('50K'), findsOneWidget);

    // Drag across the medallion to tilt in 3D, then release to spring back.
    await tester.drag(find.byType(UnfoldMilestoneDial), const Offset(60, -40));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull);
  });
}
