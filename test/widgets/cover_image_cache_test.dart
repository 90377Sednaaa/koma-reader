import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/cover_image.dart';

void main() {
  testWidgets('CoverImage downsamples in memory when memCacheWidth is omitted',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: const Scaffold(
          body: CoverImage(
            url: 'https://example.com/cover.jpg',
            width: 140,
            height: 200,
          ),
        ),
      ),
    );

    final imageFinder = find.byType(CachedNetworkImage);
    expect(imageFinder, findsOneWidget);

    final imageWidget = tester.widget<CachedNetworkImage>(imageFinder);
    expect(imageWidget.memCacheWidth, isNotNull,
        reason: 'Omitted memCacheWidth should be computed to avoid full resolution decodes');
    // At default test DPR (typically 1.0 or 3.0), 140 clamped between 100 and 600
    expect(imageWidget.memCacheWidth! >= 100 && imageWidget.memCacheWidth! <= 600,
        isTrue);
  });

  testWidgets('CoverImage respects explicit memCacheWidth override',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: const Scaffold(
          body: CoverImage(
            url: 'https://example.com/cover.jpg',
            width: 140,
            height: 200,
            memCacheWidth: 24,
          ),
        ),
      ),
    );

    final imageFinder = find.byType(CachedNetworkImage);
    expect(imageFinder, findsOneWidget);

    final imageWidget = tester.widget<CachedNetworkImage>(imageFinder);
    expect(imageWidget.memCacheWidth, 24,
        reason: 'Explicit memCacheWidth should be preserved');
  });
}
