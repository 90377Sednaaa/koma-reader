import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/extensions/extensions_screen.dart';
import 'package:koma/services/mihon/mihon_extension_model.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeMihonExtensionService extends MihonExtensionService {
  final List<MihonExtension> mockInstalled;
  final List<MihonExtension> mockDiscover;

  /// Paths handed to [installFromFile], in call order.
  final List<String> installedPaths = [];

  /// Result [installFromFile] reports.
  bool installResult = true;

  FakeMihonExtensionService({
    List<MihonExtension>? mockInstalled,
    this.mockDiscover = const [],
  }) : mockInstalled = mockInstalled ?? [];

  @override
  List<MihonExtension> get installed => mockInstalled;

  @override
  Future<MihonRepositoryFetch> fetchRepository({String? repoUrl}) async {
    return MihonRepositoryFetch(extensions: mockDiscover);
  }

  // The real method short-circuits off-Android, so tests drive the outcome
  // through this override instead of a platform channel.
  @override
  Future<bool> installFromFile(
    String filePath, {
    String? expectedPkg,
    String? expectedSignature,
  }) async {
    installedPaths.add(filePath);
    return installResult;
  }

  @override
  Future<bool> uninstall(String pkg) async {
    mockInstalled.removeWhere((e) => e.pkg == pkg);
    notifyListeners();
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('ExtensionsScreen renders installed and discover tabs with extensions', (tester) async {
    SharedPreferences.setMockInitialValues({});

    final fakeService = FakeMihonExtensionService(
      mockInstalled: [
        const MihonExtension(
          pkg: 'eu.kanade.tachiyomi.extension.en.asurascans',
          name: 'Asura Scans',
          versionName: '1.4.35',
          versionCode: 35,
          lang: 'en',
          isInstalled: true,
          sources: [
            MihonSourceInfo(id: 'asura_1', name: 'Asura Scans', lang: 'en', baseUrl: 'https://asuracomic.net'),
          ],
        ),
      ],
      mockDiscover: [
        const MihonExtension(
          pkg: 'eu.kanade.tachiyomi.extension.en.flamecomics',
          name: 'Flame Comics',
          versionName: '1.2.1',
          versionCode: 21,
          lang: 'en',
          sources: [
            MihonSourceInfo(id: 'flame_1', name: 'Flame Comics', lang: 'en'),
          ],
        ),
        const MihonExtension(
          pkg: 'eu.kanade.tachiyomi.extension.es.tumanga',
          name: 'TuMangaOnline',
          versionName: '2.0.0',
          versionCode: 40,
          lang: 'es',
          sources: [
            MihonSourceInfo(id: 'tmo_1', name: 'TuMangaOnline', lang: 'es'),
          ],
        ),
      ],
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => CatalogProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: ExtensionsScreen(service: fakeService),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Verify Installed tab has no in-tab TextField
    expect(find.text('Extensions'), findsOneWidget);
    expect(find.text('Installed (1)'), findsOneWidget);
    expect(find.text('Discover'), findsOneWidget);
    expect(find.text('Asura Scans'), findsOneWidget);
    expect(find.textContaining('1.4.35'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    // Verify 3 app bar icons (Search, Filter, 3-dot menu)
    expect(find.byKey(const Key('extensions_search_button')), findsOneWidget);
    expect(find.byKey(const Key('extensions_filter_button')), findsOneWidget);
    expect(find.byKey(const Key('extensions_more_menu')), findsOneWidget);

    // Switch to Discover tab — no in-tab search box or language chip row
    await tester.tap(find.text('Discover'));
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsNothing);
    expect(find.text('English'), findsNothing);
    expect(find.text('Flame Comics'), findsOneWidget);
    expect(find.text('TuMangaOnline'), findsOneWidget);

    // Open App Bar search — clean borderless TextField
    await tester.tap(find.byKey(const Key('extensions_search_button')));
    await tester.pumpAndSettle();

    final searchFieldFinder =
        find.byKey(const Key('extensions_appbar_search_field'));
    expect(searchFieldFinder, findsOneWidget);
    final searchField = tester.widget<TextField>(searchFieldFinder);
    expect(searchField.decoration?.filled, isFalse);
    expect(searchField.decoration?.border, InputBorder.none);
    expect(searchField.decoration?.enabledBorder, InputBorder.none);
    expect(searchField.decoration?.focusedBorder, InputBorder.none);

    // Filter by App Bar search query
    await tester.enterText(searchFieldFinder, 'Flame');
    await tester.pumpAndSettle();

    expect(find.text('Flame Comics'), findsOneWidget);
    expect(find.text('TuMangaOnline'), findsNothing);

    // Close App Bar search
    await tester.tap(find.byKey(const Key('extensions_search_close_button')));
    await tester.pumpAndSettle();
    expect(find.text('Flame Comics'), findsOneWidget);
    expect(find.text('TuMangaOnline'), findsOneWidget);

    // Open dedicated Language Filter page and enable English only
    await tester.tap(find.byKey(const Key('extensions_filter_button')));
    await tester.pumpAndSettle();

    expect(find.text('Enabled languages'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    expect(find.text('Multi'), findsOneWidget);

    await tester.tap(find.byKey(const Key('language_toggle_en')));
    await tester.pumpAndSettle();

    // Navigate back to Discover and confirm reactive language filtering
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();

    expect(find.text('Flame Comics'), findsOneWidget);
    expect(find.text('TuMangaOnline'), findsNothing);
  });

  testWidgets('ExtensionsScreen dialogs use KomaGlassDialog', (tester) async {
    SharedPreferences.setMockInitialValues({});

    final fakeService = FakeMihonExtensionService(
      mockInstalled: [
        const MihonExtension(
          pkg: 'eu.kanade.tachiyomi.extension.en.asurascans',
          name: 'Asura Scans',
          versionName: '1.4.35',
          versionCode: 35,
          lang: 'en',
          isInstalled: true,
          sources: [
            MihonSourceInfo(id: 'asura_1', name: 'Asura Scans', lang: 'en'),
          ],
        ),
      ],
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => CatalogProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: ExtensionsScreen(service: fakeService),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Open 3-dot menu and tap Manage Repositories
    await tester.tap(find.byKey(const Key('extensions_more_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage Repositories'));
    await tester.pumpAndSettle();

    // Verify Extension store page opens with Extension Repositories card
    expect(find.text('Extension store'), findsOneWidget);
    expect(find.text('Extension Repositories'), findsOneWidget);
    expect(find.text('Add'), findsOneWidget);

    // Navigate back
    Navigator.of(tester.element(find.text('Extension Repositories'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Extension Repositories'), findsNothing);

    // Tap installed extension to open ExtensionInfoScreen
    await tester.tap(find.text('Asura Scans'));
    await tester.pumpAndSettle();

    // Verify ExtensionInfoScreen opened and tap Uninstall button
    expect(find.text('Uninstall'), findsOneWidget);
    await tester.tap(find.text('Uninstall'));
    await tester.pumpAndSettle();

    // Verify KomaGlassDialog appears for Uninstall
    expect(find.text('Uninstall extension?'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);

    // Dismiss dialog
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Uninstall extension?'), findsNothing);
  });

  testWidgets('empty Installed tab offers both Discover and local APK import', (tester) async {
    SharedPreferences.setMockInitialValues({});

    final fakeService = FakeMihonExtensionService();
    var pickCalls = 0;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => CatalogProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: ExtensionsScreen(
            service: fakeService,
            pickApkPath: () async {
              pickCalls++;
              return r'C:\downloads\extension.apk';
            },
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('No Extensions Installed'), findsOneWidget);
    expect(find.text('Explore Community Sources'), findsOneWidget);
    expect(find.text('Install .apk'), findsOneWidget);

    await tester.tap(find.text('Install .apk'));
    await tester.pumpAndSettle();

    expect(find.text('Install local APK?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Install'));
    await tester.pumpAndSettle();

    expect(pickCalls, 1);
    expect(fakeService.installedPaths, [r'C:\downloads\extension.apk']);
    expect(find.text('Extension installed successfully'), findsOneWidget);
  });

  testWidgets('cancelling the APK picker reports an outcome instead of silence',
      (tester) async {
    SharedPreferences.setMockInitialValues({});

    final fakeService = FakeMihonExtensionService();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => CatalogProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: ExtensionsScreen(
            service: fakeService,
            pickApkPath: () async => null,
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    await tester.tap(find.text('Install .apk'));
    await tester.pumpAndSettle();

    expect(fakeService.installedPaths, isEmpty);
    expect(find.text('No APK selected'), findsOneWidget);
  });

  testWidgets('a failed install names the file instead of a generic message',
      (tester) async {
    SharedPreferences.setMockInitialValues({});

    final fakeService = FakeMihonExtensionService()..installResult = false;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => CatalogProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: ExtensionsScreen(
            service: fakeService,
            pickApkPath: () async => '/sdcard/Download/not-an-extension.txt',
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    await tester.tap(find.text('Install .apk'));
    await tester.pumpAndSettle();

    expect(find.text('Install local APK?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Install'));
    await tester.pumpAndSettle();

    expect(find.text('Failed to install not-an-extension.txt'), findsOneWidget);
  });

  test('MihonExtension defaultIconUrl returns empty string when repo supplies no icon', () {
    const ext = MihonExtension(
      pkg: 'eu.kanade.tachiyomi.extension.en.sampleext',
      name: 'Sample Ext',
      versionName: '1.4.35',
      versionCode: 35,
      lang: 'en',
    );
    expect(ext.defaultIconUrl, isEmpty);
  });

  testWidgets('Discover tab action button reflects live installed state and updates to Install when uninstalled', (tester) async {
    SharedPreferences.setMockInitialValues({});

    final fakeService = FakeMihonExtensionService(
      mockInstalled: [
        const MihonExtension(
          pkg: 'eu.kanade.tachiyomi.extension.en.comicfury',
          name: 'Comic Fury',
          versionName: '1.4.0',
          versionCode: 1,
          lang: 'en',
          isInstalled: true,
          sources: [
            MihonSourceInfo(id: 'cf_1', name: 'Comic Fury', lang: 'en'),
          ],
        ),
      ],
      mockDiscover: [
        const MihonExtension(
          pkg: 'eu.kanade.tachiyomi.extension.en.comicfury',
          name: 'Comic Fury',
          versionName: '1.4.0',
          versionCode: 1,
          lang: 'en',
          isInstalled: true,
          sources: [
            MihonSourceInfo(id: 'cf_1', name: 'Comic Fury', lang: 'en'),
          ],
        ),
      ],
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => CatalogProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: ExtensionsScreen(service: fakeService),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Switch to Discover tab
    await tester.tap(find.text('Discover'));
    await tester.pumpAndSettle();

    // Button should display 'Installed'
    expect(find.text('Installed'), findsOneWidget);

    // Uninstall via the service
    await fakeService.uninstall('eu.kanade.tachiyomi.extension.en.comicfury');
    await tester.pumpAndSettle();

    // Button in Discover tab should now display 'Install'
    expect(find.text('Install'), findsOneWidget);
    expect(find.text('Installed'), findsNothing);
  });

  testWidgets('strips "Tachiyomi: " prefix on Installed, Discover, and Info screens', (tester) async {
    SharedPreferences.setMockInitialValues({});

    final fakeService = FakeMihonExtensionService(
      mockInstalled: [
        const MihonExtension(
          pkg: 'eu.kanade.tachiyomi.extension.en.asurascans',
          name: 'Tachiyomi: Asura Scans',
          versionName: '1.4.35',
          versionCode: 35,
          lang: 'en',
          isInstalled: true,
          sources: [
            MihonSourceInfo(id: 'asura_1', name: 'Asura Scans', lang: 'en'),
          ],
        ),
      ],
      mockDiscover: [
        const MihonExtension(
          pkg: 'eu.kanade.tachiyomi.extension.en.flamecomics',
          name: 'Tachiyomi: Flame Comics',
          versionName: '1.2.1',
          versionCode: 21,
          lang: 'en',
        ),
      ],
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => CatalogProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: ExtensionsScreen(service: fakeService),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Asura Scans'), findsOneWidget);
    expect(find.textContaining('Tachiyomi:'), findsNothing);

    await tester.tap(find.text('Discover'));
    await tester.pumpAndSettle();

    expect(find.text('Flame Comics'), findsOneWidget);
    expect(find.textContaining('Tachiyomi:'), findsNothing);

    await tester.tap(find.text('Installed (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Asura Scans'));
    await tester.pumpAndSettle();

    expect(find.text('Asura Scans'), findsOneWidget);
    expect(find.textContaining('Tachiyomi:'), findsNothing);
  });

  testWidgets('Discover install prompts user and Cancel aborts install', (tester) async {
    SharedPreferences.setMockInitialValues({});
    var urlCalls = 0;

    final fakeService = _CountingInstallService(
      onInstallUrl: () => urlCalls++,
      mockDiscover: [
        const MihonExtension(
          pkg: 'eu.kanade.tachiyomi.extension.en.flamecomics',
          name: 'Flame Comics',
          versionName: '1.2.1',
          versionCode: 21,
          apk: 'https://example.org/flame.apk',
          lang: 'en',
        ),
      ],
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => CatalogProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: ExtensionsScreen(service: fakeService),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Discover'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();
    expect(find.text('Install extension?'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(urlCalls, 0);

    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Install'));
    await tester.pumpAndSettle();
    expect(urlCalls, 1);
  });

  testWidgets('Cancelling local APK confirmation dialog skips installFromFile', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final fakeService = FakeMihonExtensionService();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => CatalogProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: ExtensionsScreen(
            service: fakeService,
            pickApkPath: () async => '/sdcard/Download/sample.apk',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Install .apk'));
    await tester.pumpAndSettle();
    expect(find.text('Install local APK?'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(fakeService.installedPaths, isEmpty);
  });

  testWidgets('Manage Repositories sheet reports invalid and duplicate URLs inline',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final fakeService = FakeMihonExtensionService();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => CatalogProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: ExtensionsScreen(service: fakeService),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('extensions_more_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage Repositories'));
    await tester.pumpAndSettle();

    // Invalid URL renders an inline error directly on the page.
    await tester.enterText(find.byType(TextField).last, 'javascript:alert(1)');
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid http(s) repository URL.'), findsOneWidget);
    expect(fakeService.repositories, isEmpty);

    // Editing clears the error; adding a valid URL succeeds and clears input.
    const repoUrl = 'https://example.com/repo/index.pb';
    await tester.enterText(find.byType(TextField).last, '$repoUrl/');
    await tester.pump();
    expect(find.text('Enter a valid http(s) repository URL.'), findsNothing);

    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(fakeService.repositories, [repoUrl]);

    // Adding the same repository again shows the inline duplicate error.
    await tester.enterText(find.byType(TextField).last, repoUrl);
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('That repository is already added.'), findsOneWidget);
  });

  testWidgets(
      'ExtensionsScreen top bar has Search, Filter, and 3-dot menu without Global Incognito',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final fakeService = FakeMihonExtensionService();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => CatalogProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: ExtensionsScreen(service: fakeService),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.visibility_rounded), findsNothing);
    expect(find.byIcon(Icons.visibility_off_rounded), findsNothing);
    expect(find.byKey(const Key('extensions_search_button')), findsOneWidget);
    expect(find.byKey(const Key('extensions_filter_button')), findsOneWidget);
    expect(find.byKey(const Key('extensions_more_menu')), findsOneWidget);

    await tester.tap(find.byKey(const Key('extensions_more_menu')));
    await tester.pumpAndSettle();
    expect(find.text('Manage Repositories'), findsOneWidget);
    expect(find.text('Install from .apk'), findsOneWidget);
    expect(find.text('Filter languages'), findsOneWidget);
  });

  testWidgets('Discover filters Multi extensions when Multi toggle is turned off',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final fakeService = FakeMihonExtensionService(
      mockDiscover: [
        const MihonExtension(
          pkg: 'eu.kanade.tachiyomi.extension.en.flamecomics',
          name: 'Flame Comics',
          versionName: '1.2.1',
          versionCode: 21,
          lang: 'en',
        ),
        const MihonExtension(
          pkg: 'eu.kanade.tachiyomi.extension.all.mangadex',
          name: 'Multi Source',
          versionName: '1.0.0',
          versionCode: 10,
          lang: 'all',
        ),
      ],
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => CatalogProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: ExtensionsScreen(service: fakeService, initialTab: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Flame Comics'), findsOneWidget);
    expect(find.text('Multi Source'), findsOneWidget);

    await tester.tap(find.byKey(const Key('extensions_filter_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('language_toggle_multi')));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();

    expect(find.text('Flame Comics'), findsOneWidget);
    expect(find.text('Multi Source'), findsNothing);
  });

  testWidgets('ExtensionsScreen shows update notification banner, inline badge, and Update All button',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    var installCalls = 0;

    final fakeService = _CountingInstallService(
      onInstallUrl: () => installCalls++,
      mockInstalled: [
        const MihonExtension(
          pkg: 'eu.kanade.tachiyomi.extension.en.exta',
          name: 'Ext A',
          versionName: '1.0',
          versionCode: 1,
          lang: 'en',
          isInstalled: true,
          hasUpdate: true,
          apk: 'https://example.org/exta-v2.apk',
        ),
        const MihonExtension(
          pkg: 'eu.kanade.tachiyomi.extension.en.extb',
          name: 'Ext B',
          versionName: '1.0',
          versionCode: 1,
          lang: 'en',
          isInstalled: true,
          hasUpdate: true,
          apk: 'https://example.org/extb-v2.apk',
        ),
        const MihonExtension(
          pkg: 'eu.kanade.tachiyomi.extension.en.extc',
          name: 'Ext C',
          versionName: '1.0',
          versionCode: 1,
          lang: 'en',
          isInstalled: true,
          hasUpdate: false,
        ),
      ],
      mockDiscover: [
        const MihonExtension(
          pkg: 'eu.kanade.tachiyomi.extension.en.exta',
          name: 'Ext A',
          versionName: '2.0',
          versionCode: 2,
          lang: 'en',
          apk: 'https://example.org/exta-v2.apk',
        ),
        const MihonExtension(
          pkg: 'eu.kanade.tachiyomi.extension.en.extb',
          name: 'Ext B',
          versionName: '2.0',
          versionCode: 2,
          lang: 'en',
          apk: 'https://example.org/extb-v2.apk',
        ),
      ],
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => CatalogProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: ExtensionsScreen(service: fakeService),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('extensions_installed_update_badge')), findsOneWidget);
    expect(find.byKey(const Key('extensions_update_notification_banner')), findsOneWidget);
    expect(find.byKey(const Key('extensions_update_all_button')), findsOneWidget);
    expect(find.text('UPDATES AVAILABLE'), findsOneWidget);
    expect(find.text('INSTALLED'), findsOneWidget);

    await tester.tap(find.byKey(const Key('extensions_update_all_button')));
    await tester.pumpAndSettle();

    expect(installCalls, 2);
  });
}

class _CountingInstallService extends FakeMihonExtensionService {
  _CountingInstallService({
    required this.onInstallUrl,
    super.mockInstalled,
    super.mockDiscover,
  });

  final VoidCallback onInstallUrl;

  @override
  Future<bool> installFromUrl(
    String apkFilename,
    String pkgName, {
    String? baseUrl,
    void Function(double progress)? onProgress,
  }) async {
    onInstallUrl();
    return true;
  }
}
