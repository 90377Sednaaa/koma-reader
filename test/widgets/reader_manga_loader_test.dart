import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/reader/reader_manga_loader.dart';

void main() {
  testWidgets('ReaderMangaLoader renders loading_manga mascot on black canvas', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ReaderMangaLoader(),
        ),
      ),
    );

    expect(find.byType(Image), findsOneWidget);
    expect(find.byType(ColoredBox), findsWidgets);
  });
}
