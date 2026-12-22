import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/reader/reader_page_image.dart';

void main() {
  group('ReaderPageImage', () {
    testWidgets('renders single Image backed by ResizeImage<CachedNetworkImageProvider> with custom fit', (tester) async {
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

      expect(find.byType(CachedNetworkImage), findsNothing);
      final imageFinder = find.byType(Image);
      expect(imageFinder, findsOneWidget);

      final image = tester.widget<Image>(imageFinder);
      expect(image.fit, BoxFit.fitWidth);
      final provider = image.image is ResizeImage
          ? (image.image as ResizeImage).imageProvider
          : image.image;
      expect(provider, isA<CachedNetworkImageProvider>());
      expect((provider as CachedNetworkImageProvider).url, 'https://example.com/test.jpg');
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
