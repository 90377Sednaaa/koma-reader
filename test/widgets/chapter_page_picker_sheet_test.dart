import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/widgets/chapter_page_picker_sheet.dart';

void main() {
  testWidgets(
    'ChapterPagePickerSheet renders page ranges without search bar and calls onPageSelected',
    (tester) async {
      int? selectedPage;
      final chapters = List.generate(
        75,
        (i) => Chapter(
          id: '$i',
          title: 'Chapter ${i + 1}',
          number: (i + 1).toDouble(),
        ),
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

      expect(find.text('Jump to Page'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.textContaining('Page 1'), findsOneWidget);
      expect(find.textContaining('Page 2'), findsOneWidget);
      expect(find.textContaining('Page 3'), findsOneWidget);

      await tester.tap(find.textContaining('Page 2'));
      await tester.pumpAndSettle();
      expect(selectedPage, 2);
    },
  );
}
