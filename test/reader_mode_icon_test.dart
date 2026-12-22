import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/models/reader_mode.dart';
import 'package:koma/widgets/reader_mode_icon.dart';

Widget _wrap(Widget child) => MaterialApp(
      theme: ThemeData(brightness: Brightness.dark),
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  testWidgets('each mode maps to its own SVG asset', (tester) async {
    final paths = <ReaderMode, String?>{};
    for (final mode in ReaderMode.values) {
      await tester.pumpWidget(
          _wrap(ReaderModeIcon(mode: mode, size: 24, color: Colors.white)));
      await tester.pump();
      final svg = find.byType(SvgPicture);
      expect(svg, findsOneWidget, reason: 'mode $mode must render an SVG');
      paths[mode] =
          (tester.widget<SvgPicture>(svg).bytesLoader as SvgAssetLoader)
              .assetName;
    }
    // One distinct asset per mode, correctly named.
    expect(paths[ReaderMode.ltr], 'assets/logo/SVG_ICONS/LeftToRight.svg');
    expect(paths[ReaderMode.rtl], 'assets/logo/SVG_ICONS/RightToLeft.svg');
    expect(paths[ReaderMode.vertical], 'assets/logo/SVG_ICONS/Vertical.svg');
    expect(paths.values.toSet().length, 3);
  });

  testWidgets('applies the requested tint color', (tester) async {
    await tester.pumpWidget(_wrap(ReaderModeIcon(
        mode: ReaderMode.ltr, size: 24, color: const Color(0xFFABCDEF))));
    await tester.pump();

    final svg = tester.widget<SvgPicture>(find.byType(SvgPicture));
    expect(svg.colorFilter, isNotNull);
  });

  testWidgets('sizes itself to the requested box', (tester) async {
    await tester.pumpWidget(
        _wrap(ReaderModeIcon(mode: ReaderMode.vertical, size: 30, color: Colors.white)));
    await tester.pump();

    expect(
      tester.getSize(find.byType(SvgPicture)),
      const Size(30, 30),
    );
  });
}
