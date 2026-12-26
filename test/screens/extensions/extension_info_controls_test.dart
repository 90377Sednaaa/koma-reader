import 'package:flutter_test/flutter_test.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/extensions/extension_info_screen.dart';
import 'package:koma/services/mihon/mihon_extension_model.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'ExtensionInfoScreen renders equal-width Enable all / Disable all buttons with accurate disabled states',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final service = MihonExtensionService();
      await service.initialize();

      const ext = MihonExtension(
        pkg: 'eu.kanade.tachiyomi.extension.all.multi',
        name: 'Multi Source',
        versionName: '1.4.0',
        versionCode: 40,
        lang: 'all',
        isInstalled: true,
        sources: [
          MihonSourceInfo(id: '101', name: 'Multi Source', lang: 'en'),
          MihonSourceInfo(id: '102', name: 'Multi Source', lang: 'es'),
          MihonSourceInfo(id: '103', name: 'Multi Source', lang: 'fr'),
        ],
      );

      final catalog = CatalogProvider();
      addTearDown(catalog.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: catalog),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: ExtensionInfoScreen(extension: ext, service: service),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final enableFinder =
          find.byKey(const ValueKey('extension_enable_all_button'));
      final disableFinder =
          find.byKey(const ValueKey('extension_disable_all_button'));

      expect(enableFinder, findsOneWidget);
      expect(disableFinder, findsOneWidget);
      expect(find.text('3 / 3 active'), findsOneWidget);

      // Equal width and height for a balanced two-button bar.
      final enableSize = tester.getSize(enableFinder);
      final disableSize = tester.getSize(disableFinder);
      expect(enableSize.width, closeTo(disableSize.width, 0.5));
      expect(enableSize.height, closeTo(disableSize.height, 0.5));

      // All sources enabled initially -> Enable all is disabled, Disable all is enabled.
      expect(tester.widget<OutlinedButton>(enableFinder).onPressed, isNull);
      expect(
        tester.widget<OutlinedButton>(disableFinder).onPressed,
        isNotNull,
      );

      // Tap Disable all -> 0 / 3 active, Disable all becomes disabled, Enable all activates.
      await tester.ensureVisible(disableFinder);
      await tester.tap(disableFinder);
      await tester.pumpAndSettle();

      expect(find.text('0 / 3 active'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(disableFinder).onPressed, isNull);
      expect(tester.widget<OutlinedButton>(enableFinder).onPressed, isNotNull);

      // Tap Enable all -> back to 3 / 3 active.
      await tester.tap(enableFinder);
      await tester.pumpAndSettle();

      expect(find.text('3 / 3 active'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(enableFinder).onPressed, isNull);
    },
  );
}
