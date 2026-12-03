import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/reader/edge_slots.dart';
import 'package:koma/screens/reader/edge_transition.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  testWidgets('EdgeTransition finishedInfo renders ending_page_1 and black background', (tester) async {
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
  });

  testWidgets('EdgeTransition prevInfo renders PREVIOUS, previous chapter, and Current without swipe hint', (tester) async {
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
  });

  testWidgets('EdgeTransition dead-end forward renders ending_page_2 and Back to Details', (tester) async {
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

    await tester.tap(find.text('Back to Details'));
    expect(popped, isTrue);
  });

  testWidgets('EdgeTransition dead-end backward renders starting_page and start of book', (tester) async {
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

    await tester.tap(find.text('Back to Details'));
    expect(popped, isTrue);
  });
}
