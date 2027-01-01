import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/stats/stats_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/read_event_store.dart';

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
  testWidgets('renders totals, streak, activity and top titles from '
      'tiers + event log', (tester) async {
    final now = DateTime(2026, 11, 26, 15);
    SharedPreferences.setMockInitialValues({});
    final events = ReadEventStore();
    await events.load();
    // Three chapters today, one yesterday: streak of 2.
    await events.record(now, 'locA', 'today-1');
    await events.record(now, 'locA', 'today-2');
    await events.record(now, 'extB', 'today-3');
    await events.record(now.subtract(const Duration(days: 1)), 'locA', 'y-1');

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
        key: 'locA', sourceId: 'local', sourceKey: 'a',
        title: 'Berserk', coverUrl: '');
    await bookmarks.setChaptersRead(
        key: 'locA',
        chapterIds: ['c1', 'c2', 'c3'],
        read: true);
    await bookmarks.toggleEntry(
        key: 'extB', sourceId: 'mihon_100', sourceKey: 'b',
        title: 'One Piece', coverUrl: '');
    await bookmarks.setChaptersRead(key: 'extB', chapterIds: ['c1'], read: true);

    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(home: StatsScreen(readEvents: events, now: now)),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    // Totals: 4 chapters across 2 saved titles. Stat cards are located
    // by label (bare '4' collides with other numbers on screen).
    String valueBeside(String label) {
      final labelFinder = find.text(label);
      final card = find.ancestor(
        of: labelFinder,
        matching: find.byType(Container),
      ).first;
      final text = tester
          .widgetList<Text>(find.descendant(
            of: card,
            matching: find.byType(Text),
          ))
          .map((t) => t.data)
          .whereType<String>();
      // The card renders value first, label second.
      return text.firstWhere((v) => v != label);
    }

    expect(valueBeside('Chapters read'), '4');
    expect(valueBeside('Titles read'), '2');
    expect(valueBeside('Active days'), '2');
    expect(valueBeside('Last 30 days'), '4');

    // Dropdown defaults to the current calendar year.
    expect(find.byKey(const Key('stats_period_dropdown')), findsOneWidget);
    expect(find.text('${now.year}'), findsOneWidget);

    // Streak card now renders three metrics.
    expect(find.text('Current'), findsOneWidget);
    expect(find.text('Longest'), findsOneWidget);
    expect(find.text('Best day'), findsOneWidget);

    // Top titles list both saved titles, most-read first.
    expect(find.text('Berserk'), findsOneWidget);
    expect(find.text('One Piece'), findsOneWidget);

    // Breakdown labels cover both sources.
    expect(find.text('By source'), findsOneWidget);
    expect(find.text('Local source'), findsOneWidget);
    expect(find.text('Community source'), findsOneWidget);
    expect(find.text('Unset'), findsOneWidget);

    // Activity heatmap: weekday gutter, month anchors and legend.
    expect(find.text('Activity'), findsOneWidget);
    expect(find.text('Less'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);
    // Weekday initials (S M T ... - semantics carry full names).
    expect(find.text('S'), findsWidgets);
    expect(find.text('M'), findsWidgets);
    expect(find.text('W'), findsWidgets);
  });

  testWidgets('period dropdown switches between current year, past year, and Overall',
      (tester) async {
    final fixedNow = DateTime(2026, 11, 26, 15);
    SharedPreferences.setMockInitialValues({});
    final events = ReadEventStore();
    await events.load();
    await events.record(DateTime(2025, 5, 10, 12), 'mdA', 'y25-1');
    await events.record(DateTime(2025, 5, 11, 12), 'mdA', 'y25-2');
    await events.record(DateTime(2026, 11, 25, 12), 'mdB', 'y26-1');

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
        key: 'mdA', sourceId: 'source_alpha', sourceKey: 'a',
        title: 'Berserk', coverUrl: '');
    await bookmarks.setChaptersRead(
        key: 'mdA', chapterIds: ['old', 'y25-1', 'y25-2'], read: true);
    await bookmarks.toggleEntry(
        key: 'mdB', sourceId: 'source_beta', sourceKey: 'b',
        title: 'One Piece', coverUrl: '');
    await bookmarks.setChaptersRead(
        key: 'mdB', chapterIds: ['y26-1'], read: true);

    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(home: StatsScreen(readEvents: events, now: fixedNow)),
    ));
    await tester.pumpAndSettle();

    // Default: 2026 (only One Piece read in 2026).
    expect(find.text('2026'), findsOneWidget);
    expect(find.text('One Piece'), findsOneWidget);
    expect(find.text('Berserk'), findsNothing);
    expect(find.textContaining('Jan–Dec 2026'), findsOneWidget);

    // Switch to 2025 via dropdown.
    await tester.tap(find.byKey(const Key('stats_period_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2025'));
    await tester.pumpAndSettle();

    expect(find.text('Berserk'), findsOneWidget);
    expect(find.text('One Piece'), findsNothing);
    expect(find.textContaining('Jan–Dec 2025'), findsOneWidget);

    // Switch to Overall via dropdown (shows undated + all-time totals).
    await tester.tap(find.byKey(const Key('stats_period_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Overall'));
    await tester.pumpAndSettle();

    expect(find.text('Titles saved'), findsOneWidget);
    expect(find.text('Berserk'), findsOneWidget);
    expect(find.text('One Piece'), findsOneWidget);
  });

  testWidgets('bento grid does not overflow on a small 320dp phone', (tester) async {
    final now = DateTime.now();
    SharedPreferences.setMockInitialValues({});
    final events = ReadEventStore();
    await events.load();
    for (var i = 0; i < 12; i++) {
      await events.record(now, 'mdA', 'c$i');
    }
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
        key: 'mdA', sourceId: 'source_alpha', sourceKey: 'a',
        title: 'Berserk', coverUrl: '');
    await bookmarks.setChaptersRead(
        key: 'mdA', chapterIds: List.generate(12, (i) => 'c$i'), read: true);

    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(home: StatsScreen(readEvents: events)),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    expect(find.text('Chapters read'), findsOneWidget);
    expect(find.text('12'), findsWidgets);
  });

  testWidgets('an empty library renders zeroed stats without crashing',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final events = ReadEventStore();
    await events.load();
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);

    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(home: StatsScreen(readEvents: events)),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Chapters read'), findsOneWidget);
    expect(find.text('0'), findsWidgets);
    expect(find.text('Most read'), findsNothing);
    expect(find.text('By source'), findsNothing);
  });

  testWidgets('By source never shows a raw mihon_<id> for a community source',
      (tester) async {
    final now = DateTime.now();
    SharedPreferences.setMockInitialValues({});
    final events = ReadEventStore();
    await events.load();
    await events.record(now, 'mihon_8123456:series', 'c1');
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
      key: 'mihon_8123456:series',
      sourceId: 'mihon_8123456',
      sourceKey: 'series',
      title: 'Community Series',
      coverUrl: '',
    );
    await bookmarks.setChaptersRead(
      key: 'mihon_8123456:series',
      chapterIds: ['c1'],
      read: true,
    );

    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(home: StatsScreen(readEvents: events)),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('By source'), findsOneWidget);
    // No extension is installed in the test, so the generic label wins -
    // but the meaningless numeric id is never shown to the reader.
    expect(find.text('Community source'), findsOneWidget);
    expect(find.textContaining('mihon_8123456'), findsNothing);
  });
}
