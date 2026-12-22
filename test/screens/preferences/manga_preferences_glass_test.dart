import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/preferences/manga_preferences_screen.dart';
import 'package:koma/services/manga_preferences.dart';
import 'package:koma/widgets/glass/koma_glass_card.dart';
import 'package:koma/widgets/glass/koma_glass_pill.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('MangaPreferencesScreen renders KomaGlassCard and KomaGlassPill chips', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = MangaPreferencesStore();
    await store.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: MangaPreferencesScreen(store: store),
      ),
    );
    await tester.pumpAndSettle();

    // Verify KomaGlassCard containers for sections
    expect(find.byType(KomaGlassCard), findsWidgets);

    // Verify KomaGlassPill chips for format & genre filtering
    expect(find.byType(KomaGlassPill), findsWidgets);
  });
}
