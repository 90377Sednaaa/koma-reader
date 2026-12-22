import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/screens/extensions/extension_info_screen.dart';
import 'package:koma/services/mihon/mihon_extension_model.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('ExtensionInfoScreen renders metadata, incognito switch, and sources', (tester) async {
    final service = MihonExtensionService();
    const ext = MihonExtension(
      pkg: 'eu.kanade.tachiyomi.extension.en.comix',
      name: 'Comix',
      versionName: '1.6.58',
      versionCode: 58,
      lang: 'en',
      isNsfw: true,
      nsfw: 2,
      sources: [
        MihonSourceInfo(
          id: '9901',
          name: 'Comix English',
          lang: 'en',
          baseUrl: 'https://comix.example.com',
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionInfoScreen(
          extension: ext,
          service: service,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Extension info'), findsOneWidget);
    expect(find.text('Comix'), findsOneWidget);
    expect(find.text('eu.kanade.tachiyomi.extension.en.comix'), findsOneWidget);
    expect(find.text('1.6.58'), findsOneWidget);
    expect(find.text('EN'), findsOneWidget);
    expect(find.text('Mixed'), findsOneWidget);
    expect(find.text('Uninstall'), findsOneWidget);
    expect(find.text('App info'), findsOneWidget);
    expect(find.text('Incognito mode'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);

    // 1 incognito + 1 global search + 1 source
    expect(find.byType(Switch), findsNWidgets(3));

    await tester.tap(find.byKey(const ValueKey('extension_incognito_switch')));
    await tester.pumpAndSettle();
    expect(service.isExtensionIncognito(ext.pkg), isTrue);

    await tester.tap(find.byKey(const ValueKey('extension_global_search_switch')));
    await tester.pumpAndSettle();
    expect(service.isIncludedInGlobalSearch('9901'), isFalse);
    await tester.tap(find.byKey(const ValueKey('extension_global_search_switch')));
    await tester.pumpAndSettle();
    expect(service.isIncludedInGlobalSearch('9901'), isTrue);

    // Toggle source enabled. The source list sits below the 600px test
    // viewport, so scroll it into view before tapping.
    final sourceSwitch =
        find.byKey(const ValueKey('extension_source_switch_9901'));
    await tester.ensureVisible(sourceSwitch);
    await tester.pumpAndSettle();
    await tester.tap(sourceSwitch);
    await tester.pumpAndSettle();
    expect(service.isSourceEnabled('9901'), isFalse);
  });

  testWidgets('ExtensionInfoScreen shows actual provider name instead of Community Extension',
      (tester) async {
    const meta = MihonRepoMetadata(
      name: 'Keiyoushi Extensions',
      shortName: 'Keiyoushi',
    );
    expect(meta.providerName, 'Keiyoushi');
    expect(
      MihonRepoMetadata.deriveProviderNameFromUrl(
        'https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.min.json',
      ),
      'Keiyoushi',
    );

    final service = MihonExtensionService();
    const ext = MihonExtension(
      pkg: 'eu.kanade.tachiyomi.extension.en.sample',
      name: 'Sample',
      versionName: '1.0.0',
      versionCode: 1,
      lang: 'en',
      apk: 'https://raw.githubusercontent.com/keiyoushi/extensions/repo/apk/sample.apk',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionInfoScreen(
          extension: ext,
          service: service,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Keiyoushi'), findsOneWidget);
    expect(find.text('Community Extension'), findsNothing);
  });
}
