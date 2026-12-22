import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/widgets/brand_logo.dart';

void main() {
  testWidgets('BrandLogo renders with default 72dp size and image asset', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: BrandLogo(),
        ),
      ),
    );

    expect(find.byType(BrandLogo), findsOneWidget);
    final imageFinder = find.byType(Image);
    expect(imageFinder, findsOneWidget);
    final image = tester.widget<Image>(imageFinder);
    expect((image.image as AssetImage).assetName, 'assets/logo/Koma.png');

    final containerFinder = find.descendant(
      of: find.byType(BrandLogo),
      matching: find.byType(Container),
    );
    expect(containerFinder, findsOneWidget);
    final container = tester.widget<Container>(containerFinder.first);
    final constraints = container.constraints;
    expect(constraints?.maxWidth ?? 72.0, 72.0);
    expect(constraints?.maxHeight ?? 72.0, 72.0);
  });
}
