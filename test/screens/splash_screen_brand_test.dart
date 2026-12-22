import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/splash_screen.dart';
import 'package:koma/widgets/app_loader.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  testWidgets('SplashScreen renders animated vector splash in bounded aspect ratio without loader', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: const SplashScreen(),
      ),
    );
    await tester.pump();

    // Verify edge-to-edge fitted container
    final coverFinder = find.byWidgetPredicate(
      (widget) => widget is FittedBox && widget.fit == BoxFit.cover,
    );
    expect(coverFinder, findsOneWidget);
    expect(find.byType(SvgPicture), findsWidgets);

    // Verify legacy raster image is replaced by vector art
    final legacyImageFinder = find.byWidgetPredicate(
      (widget) =>
          widget is Image &&
          widget.image is AssetImage &&
          (widget.image as AssetImage).assetName == 'assets/logo/Koma_Splashscreen.jpg',
    );
    expect(legacyImageFinder, findsNothing);

    // Verify loading indicator is removed as requested
    expect(find.byType(DotsLoader), findsNothing);
  });
}
