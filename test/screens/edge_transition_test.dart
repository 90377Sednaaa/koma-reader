import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/screens/reader/edge_slots.dart';
import 'package:koma/screens/reader/edge_transition.dart';
import 'package:koma/services/koma_expressions.dart';
import 'package:koma/theme/app_theme.dart';

String _mascotAsset(WidgetTester tester) {
  final image = tester.widget<Image>(
    find.byKey(const Key('koma_expression_mascot')),
  );
  final provider = image.image is ResizeImage
      ? (image.image as ResizeImage).imageProvider
      : image.image;
  return (provider as AssetImage).assetName;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'EdgeTransition finishedInfo renders finishing chapter expression and black background',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            body: EdgeTransition(
              slot: const EdgeSlot(EdgeSlotKind.finishedInfo, 'Chapter 2'),
              onBackToDetails: () {},
              chapterLabel: 'Chapter 1',
              seriesTitle: 'Test Manga',
            ),
          ),
        ),
      );

      expect(find.text('FINISHED'), findsOneWidget);
      expect(find.text('Chapter 1'), findsOneWidget);
      expect(find.text('Next: Chapter 2'), findsOneWidget);
      expect(find.text('Swipe to read next chapter'), findsNothing);
      expect(find.byType(Image), findsOneWidget);
      expect(_mascotAsset(tester), KomaExpressions.finishedChapterAsset);
    },
  );

  testWidgets(
    'EdgeTransition prevInfo renders previous chapter expression without swipe hint',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            body: EdgeTransition(
              slot: const EdgeSlot(EdgeSlotKind.prevInfo, 'Ch. 113'),
              onBackToDetails: () {},
              chapterLabel: 'Ch. 114 - The Arrival',
              seriesTitle: 'Test Manga',
            ),
          ),
        ),
      );

      expect(find.text('PREVIOUS'), findsOneWidget);
      expect(find.text('Ch. 113'), findsOneWidget);
      expect(find.text('Current: Ch. 114 - The Arrival'), findsOneWidget);
      expect(find.text('Swipe to read previous chapter'), findsNothing);
      expect(find.byType(Image), findsOneWidget);
      expect(_mascotAsset(tester), KomaExpressions.previousChapterAsset);
    },
  );

  testWidgets(
    'EdgeTransition dead-end forward renders its expression and Back to Details',
    (tester) async {
      var popped = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            body: EdgeTransition(
              slot: const EdgeSlot(EdgeSlotKind.deadEnd, null),
              onBackToDetails: () => popped = true,
              deadEndHeading: 'NO MORE CHAPTERS',
              chapterLabel: 'Ch. 50',
              seriesTitle: 'Frieren',
            ),
          ),
        ),
      );

      expect(find.text('NO MORE CHAPTERS'), findsOneWidget);
      expect(find.text('Back to Details'), findsOneWidget);
      expect(find.text('Frieren'), findsOneWidget);
      expect(find.text('Completed Ch. 50'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      expect(_mascotAsset(tester), KomaExpressions.forwardDeadEndAsset);

      await tester.tap(find.text('Back to Details'));
      expect(popped, isTrue);
    },
  );

  testWidgets(
    'EdgeTransition dead-end backward renders its expression and start of book',
    (tester) async {
      var popped = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            body: EdgeTransition(
              slot: const EdgeSlot(EdgeSlotKind.deadEnd, null),
              onBackToDetails: () => popped = true,
              deadEndHeading: 'START OF BOOK',
              chapterLabel: 'Ch. 1',
              seriesTitle: 'Frieren',
            ),
          ),
        ),
      );

      expect(find.text('START OF BOOK'), findsOneWidget);
      expect(find.text('Back to Details'), findsOneWidget);
      expect(find.text('You are at the beginning'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      expect(_mascotAsset(tester), KomaExpressions.backwardDeadEndAsset);

      await tester.tap(find.text('Back to Details'));
      expect(popped, isTrue);
    },
  );

  testWidgets('EdgeTransition hides expression art when the setting is off', (
    tester,
  ) async {
    final theme = ThemeProvider();
    await theme.load();
    await theme.setKomaExpressionsEnabled(false);

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>.value(
        value: theme,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            body: EdgeTransition(
              slot: const EdgeSlot(EdgeSlotKind.finishedInfo, 'Chapter 2'),
              onBackToDetails: () {},
              chapterLabel: 'Chapter 1',
              seriesTitle: 'Test Manga',
            ),
          ),
        ),
      ),
    );

    expect(find.byType(Image), findsNothing);
    expect(find.text('FINISHED'), findsOneWidget);
    expect(find.text('Next: Chapter 2'), findsOneWidget);
  });
}
