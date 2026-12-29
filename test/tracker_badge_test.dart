import 'package:material_ui/material_ui.dart';
import 'package:koma/tracker/tracker_service_id.dart';
import 'package:koma/widgets/tracker_badge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('renders the AniList logo with a tooltip', (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: Center(child: TrackerBadge()))));
    expect(find.byType(Image), findsOneWidget);
    expect(find.byTooltip('Tracked on AniList'), findsOneWidget);
  });

  testWidgets('renders overlapping stacked card when multiple trackers are linked',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: TrackerBadge(
              services: [
                TrackerServiceId.anilist,
                TrackerServiceId.mal,
                TrackerServiceId.kitsu,
                TrackerServiceId.anilist, // duplicate ignored
              ],
              onCover: true,
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('tracker_badge_stack')), findsOneWidget);
    expect(find.byType(TrackerLogo), findsNWidgets(3));
    expect(
      find.byTooltip('Tracked on AniList, MyAnimeList, Kitsu'),
      findsOneWidget,
    );

    // Cards overlap horizontally: 2nd card starts inside the 1st card's width.
    final logos = tester.widgetList<TrackerLogo>(find.byType(TrackerLogo)).toList();
    expect(logos.length, 3);
    final firstRect = tester.getRect(find.byType(TrackerLogo).at(0));
    final secondRect = tester.getRect(find.byType(TrackerLogo).at(1));
    final thirdRect = tester.getRect(find.byType(TrackerLogo).at(2));
    expect(secondRect.left, greaterThan(firstRect.left));
    expect(secondRect.left, lessThan(firstRect.right));
    expect(thirdRect.left, greaterThan(secondRect.left));
    expect(thirdRect.left, lessThan(secondRect.right));
  });
}
