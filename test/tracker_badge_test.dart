import 'package:material_ui/material_ui.dart';
import 'package:koma/widgets/tracker_badge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('renders the AniList logo with a tooltip', (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: Center(child: TrackerBadge()))));
    expect(find.byType(Image), findsOneWidget);
    expect(find.byTooltip('Tracked on AniList'), findsOneWidget);
  });
}
