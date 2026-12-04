import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/koma_mark.dart';
import 'package:koma/widgets/koma_vector_logo.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the mark is bundled and is valid SVG with the expected viewBox',
      () async {
    final data = await rootBundle.load(KomaMark.asset);
    final text = utf8.decode(data.buffer.asUint8List());

    expect(text, startsWith('<svg'));
    expect(text, contains('viewBox="86 308 226 158"'));
    // No baked-in background: the whole point of moving off the raster.
    expect(text, isNot(contains('<rect')));
    expect(text, contains('<title>Koma</title>'));
  });

  testWidgets('renders on a dark preset and a light one', (tester) async {
    for (final brightness in Brightness.values) {
      final theme = AppTheme.buildTheme(
        preset: AppThemePreset.defaultViolet,
        brightness: brightness,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const Scaffold(
            body: Center(child: KomaMark(height: 22)),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(KomaMark), findsOneWidget);
      expect(find.byType(KomaVectorLogo), findsOneWidget);
      expect(find.byType(SvgPicture), findsOneWidget);
      // The mark must reserve its real aspect ratio, not a square tile.
      final box = tester.getSize(find.byType(KomaMark));
      expect(box.height, closeTo(22, 0.01));
      expect(box.width, closeTo(22 * KomaMark.aspectRatio, 0.5));
      expect(tester.takeException(), isNull);
    }
  });
}
