import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/extensions/extensions_screen.dart';
import 'package:koma/services/mihon/mihon_extension_model.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _BlinkCheckExtensionService extends MihonExtensionService {
  final List<MihonExtension> mockInstalled;
  final List<MihonExtension> mockDiscover;
  int fetchRepoCount = 0;
  bool installCalled = false;

  _BlinkCheckExtensionService({
    required this.mockInstalled,
    required this.mockDiscover,
  });

  @override
  List<MihonExtension> get installed => mockInstalled;

  @override
  Future<MihonRepositoryFetch> fetchRepository({String? repoUrl}) async {
    fetchRepoCount++;
    return MihonRepositoryFetch(extensions: mockDiscover);
  }

  @override
  Future<bool> installFromUrl(
    String apkUrl,
    String pkgName, {
    String? baseUrl,
    void Function(double progress)? onProgress,
  }) async {
    installCalled = true;
    onProgress?.call(1.0);
    mockInstalled.add(
      MihonExtension(
        pkg: pkgName,
        name: 'MangaFire',
        versionName: '1.4.0',
        versionCode: 140,
        isInstalled: true,
      ),
    );
    notifyListeners();
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('installing extension does not call fetchRepository a second time to prevent blackscreen blink', (tester) async {
    SharedPreferences.setMockInitialValues({});

    final service = _BlinkCheckExtensionService(
      mockInstalled: [],
      mockDiscover: [
        const MihonExtension(
          pkg: 'eu.kanade.tachiyomi.extension.all.mangafire',
          name: 'MangaFire',
          versionName: '1.4.0',
          versionCode: 140,
          apk: 'mangafire.apk',
          isInstalled: false,
        ),
      ],
    );

    final catalog = CatalogProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ],
        child: MaterialApp(
          home: ExtensionsScreen(service: service),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Initial fetch for discover tab
    expect(service.fetchRepoCount, 1);

    // Switch to Discover tab
    await tester.tap(find.text('Discover'));
    await tester.pumpAndSettle();

    // Tap Install -> opens confirmation dialog -> confirm Install
    expect(find.text('Install'), findsOneWidget);
    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();

    expect(find.text('Install extension?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Install'));
    await tester.pumpAndSettle();

    expect(service.installCalled, isTrue);
    // After install, fetchRepository should NOT have been called again (which used to blink the screen black)
    expect(service.fetchRepoCount, 1);
  });
}
