import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/reader/reader_page_image.dart';

void main() {
  group('ReaderPageImage', () {
    testWidgets('renders CachedNetworkImage with custom fit', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ReaderPageImage(
              urls: ['https://example.com/test.jpg'],
              fit: BoxFit.fitWidth,
              retryButtonKey: Key('test_retry'),
            ),
          ),
        ),
      );

      final imageFinder = find.byType(CachedNetworkImage);
      expect(imageFinder, findsOneWidget);

      final cachedImage = tester.widget<CachedNetworkImage>(imageFinder);
      expect(cachedImage.fit, BoxFit.fitWidth);
      expect(cachedImage.imageUrl, 'https://example.com/test.jpg');
    });

    testWidgets('renders ReaderPageRetryView on error', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReaderPageRetryView(
              buttonKey: const Key('retry_button'),
            ),
          ),
        ),
      );

      expect(find.text('Page failed to load'), findsOneWidget);
      expect(find.byKey(const Key('retry_button')), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });
  });
}
