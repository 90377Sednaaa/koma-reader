import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  testWidgets('Title details status row displays status and active source name without chapter count',
      (tester) async {
    const manga = Manga(
      id: 1,
      title: 'Solo Leveling',
      coverUrl: '',
      status: 'Ongoing',
      chapters: 200,
      volumes: 12,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: const Scaffold(
          body: TitleBlockTestWidget(
            manga: manga,
            activeSourceName: 'MangaFire',
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    // Verify status and source name appear with bullet separator and white text
    final metaFinder = find.text('Ongoing  •  MangaFire  •  12 vol.');
    expect(metaFinder, findsOneWidget);
    expect(tester.widget<Text>(metaFinder).style?.color, Colors.white);
    // Verify comic title text is white for readability over cover backdrop
    final titleWidget = tester.widget<Text>(find.text('Solo Leveling'));
    expect(titleWidget.style?.color, Colors.white);
    // Verify number of chapters is NOT included in the status row
    expect(find.textContaining('200 ch.'), findsNothing);
  });

  testWidgets('OriginBadge renders not bold with unbolded bullet and neutral muted color',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: const Scaffold(
          body: OriginBadgeTestWidget(
            label: 'Official',
            official: true,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final bullet = tester.widget<Text>(find.text('•'));
    expect(bullet.style?.fontWeight, FontWeight.w400);
    final text = tester.widget<Text>(find.text('Official'));
    expect(text.style?.fontWeight, FontWeight.w500);
    // Neutral muted text color (not bold, no accent/gradient)
    expect(text.style?.color, const Color(0xFF9AA0A6));
  });
}
