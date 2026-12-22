import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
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

  group('README logo', () {
    // The README cannot use koma_mark.svg: that asset is transparent by design
    // and its ink is off-white, so it would vanish on a light page. The README
    // variant is the same mark with the background baked in.
    final markSvg = File(KomaMark.asset).readAsStringSync();
    final readmeSvg = File('assets/logo/koma_logo.svg').readAsStringSync();

    test('the README points at the vector logo, not the raster one', () {
      final readme = File('README.md').readAsStringSync();
      expect(readme, contains('src="assets/logo/koma_logo.svg"'));
      expect(readme, isNot(contains('src="assets/logo/Koma.png"')));
    });

    test('the vector logo keeps the background that makes it visible', () {
      expect(readmeSvg, startsWith('<svg'));
      expect(readmeSvg, contains('<title>Koma</title>'));
      expect(readmeSvg, contains('<rect'));
      expect(readmeSvg, contains('fill="#050505"'));
    });

    test('the two SVGs draw the same mark, so they cannot drift apart', () {
      Set<String> pathsOf(String svg) => RegExp(r'd="([^"]+)"')
          .allMatches(svg)
          .map((m) => m.group(1)!)
          .toSet();

      final markPaths = pathsOf(markSvg);
      expect(markPaths, isNotEmpty);
      expect(pathsOf(readmeSvg), containsAll(markPaths));
    });
  });
}
