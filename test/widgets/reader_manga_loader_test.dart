import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/screens/reader/reader_manga_loader.dart';
import 'package:koma/services/koma_expressions.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('ReaderMangaLoader renders a random static expression', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ReaderMangaLoader())),
    );

    final image = tester.widget<Image>(
      find.byKey(const Key('reader_loading_expression')),
    );
    expect(
      KomaExpressions.loadingAssets,
      contains((image.image as AssetImage).assetName),
    );

    // Expressions are static: no breathing/scale animation widgets inside
    // the loader (MaterialApp's route transition sits outside it).
    final loader = find.byType(ReaderMangaLoader);
    expect(
      find.descendant(of: loader, matching: find.byType(ScaleTransition)),
      findsNothing,
    );
    expect(
      find.descendant(of: loader, matching: find.byType(FadeTransition)),
      findsNothing,
    );
    expect(
      find.descendant(of: loader, matching: find.byType(AnimatedBuilder)),
      findsNothing,
    );
  });

  testWidgets('ReaderMangaLoader hides artwork when Koma expressions are off', (
    tester,
  ) async {
    final theme = ThemeProvider();
    await theme.load();
    await theme.setKomaExpressionsEnabled(false);

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>.value(
        value: theme,
        child: const MaterialApp(home: Scaffold(body: ReaderMangaLoader())),
      ),
    );

    expect(find.byKey(const Key('reader_loading_expression')), findsNothing);
    expect(find.byType(ColoredBox), findsWidgets);
  });
}
