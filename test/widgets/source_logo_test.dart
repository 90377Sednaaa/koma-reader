import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/widgets/source_logo.dart';

void main() {
  testWidgets('SourceLogo renders folder badge for local source without bundled scraper assets', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SourceLogo(sourceId: 'local', size: 24),
        ),
      ),
    );
    expect(find.byType(SourceLogo), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.folder_outlined), findsOneWidget);
  });

  testWidgets('SourceLogo falls back gracefully for unknown source', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SourceLogo(sourceId: 'unknown_source', size: 24),
        ),
      ),
    );
    expect(find.byType(SourceLogo), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });
}
