import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/widgets/chapter_page_picker_sheet.dart';

void main() {
  testWidgets('ChapterPagePickerSheet renders page ranges and calls onPageSelected', (tester) async {
    int? selectedPage;
    final chapters = List.generate(
      250,
      (i) => Chapter(id: '$i', title: 'Chapter ${i + 1}', number: (i + 1).toDouble()),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChapterPagePickerSheet(
            currentPage: 1,
            totalPages: 3,
            chapters: chapters,
            onPageSelected: (p) => selectedPage = p,
          ),
        ),
      ),
    );

    expect(find.text('Jump to Chapter / Page'), findsOneWidget);
    expect(find.textContaining('Page 1'), findsOneWidget);
    expect(find.textContaining('Page 2'), findsOneWidget);
    expect(find.textContaining('Page 3'), findsOneWidget);

    await tester.tap(find.textContaining('Page 2'));
    await tester.pumpAndSettle();
    expect(selectedPage, 2);
  });

  testWidgets('ChapterPagePickerSheet jumps by chapter number input', (tester) async {
    int? selectedPage;
    final chapters = List.generate(
      250,
      (i) => Chapter(id: '$i', title: 'Chapter ${i + 1}', number: (i + 1).toDouble()),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChapterPagePickerSheet(
            currentPage: 1,
            totalPages: 3,
            chapters: chapters,
            onPageSelected: (p) => selectedPage = p,
          ),
        ),
      ),
    );

    // Enter "150" into chapter input
    await tester.enterText(find.byType(TextField), '150');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    // Since chapters are newest-first (Ch 250..1), Ch 150 is on Page 2 (250..151 on Page 1, 150..51 on Page 2)
    expect(selectedPage, 2);
  });
}
