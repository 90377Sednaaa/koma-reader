import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/appearance_settings.dart';
import 'package:koma/models/reader_mode.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/screens/home_shell.dart';
import 'package:koma/screens/onboarding/onboarding_screen.dart';
import 'package:koma/screens/root_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/onboarding_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_settings_store.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemTrackerRepo implements TrackerRepository {
  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async =>
      null;

  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();

  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async {}

  @override
  Future<void> deleteAccount(String uid, String trackerId) async {}

  @override
  Stream<List<TrackerMangaMapping>> watchMappings(
    String uid,
    String trackerId,
  ) =>
      const Stream.empty();

  @override
  Future<List<TrackerMangaMapping>> fetchMappings(
    String uid,
    String trackerId,
  ) async =>
      const [];

  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async {}

  @override
  Future<void> deleteMapping(
    String uid,
    String trackerId,
    int trackerMangaId,
  ) async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    OnboardingStore.resetInstanceForTesting();
  });

  Widget wrapWithProviders({
    required Widget child,
    ThemeProvider? theme,
  }) {
    final t = theme ?? ThemeProvider();
    final bookmarks = BookmarkProvider(
      store: BookmarkStore.inMemory(),
      localProgress: LocalProgressStore(),
    );
    final catalog = CatalogProvider();
    final downloads = DownloadService(
      store: DownloadStore(),
      root: Directory.systemTemp,
      deferInit: true,
    );
    final updates = UpdatesProvider();
    final tracker = TrackerProvider(
      uid: 'u1',
      catalog: catalog,
      bookmarks: bookmarks,
      repository: _MemTrackerRepo(),
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
      settings: TrackerSettingsStore(),
    );

    return MultiProvider(
      providers: [
        ChangeNotifierProvider<ThemeProvider>.value(value: t),
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ChangeNotifierProvider<DownloadService>.value(value: downloads),
        ChangeNotifierProvider<UpdatesProvider>.value(value: updates),
        ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
      ],
      child: Consumer<ThemeProvider>(
        builder: (_, themeProv, _) => MaterialApp(
          theme: AppTheme.buildTheme(
            preset: themeProv.preset,
            brightness: Brightness.light,
          ),
          darkTheme: AppTheme.buildTheme(
            preset: themeProv.preset,
            brightness: Brightness.dark,
            pureBlack: themeProv.pureBlack,
          ),
          themeMode: themeProv.themeMode,
          home: child,
        ),
      ),
    );
  }

  testWidgets(
      'OnboardingScreen walks through all 5 steps cleanly on 360x640, updates theme/reader prefs, and calls onComplete',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final theme = ThemeProvider();
    var completed = false;

    await tester.pumpWidget(
      wrapWithProviders(
        theme: theme,
        child: OnboardingScreen(
          onComplete: () => completed = true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Step 1: Welcome
    expect(find.text('Welcome to Koma'), findsOneWidget);
    expect(find.byKey(const Key('onboarding_welcome_restore_btn')),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding_primary_cta')));
    await tester.pumpAndSettle();

    // Step 2: Appearance
    expect(find.text('Make it yours'), findsOneWidget);
    final secondPreset = AppThemePreset.values[1];
    await tester.tap(find.byKey(Key('onboarding_theme_${secondPreset.name}')));
    await tester.pumpAndSettle();
    expect(theme.preset, secondPreset);

    // Back button steps back to Welcome and forward again.
    await tester.tap(find.byKey(const Key('onboarding_back_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Welcome to Koma'), findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding_primary_cta')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('onboarding_primary_cta')));
    await tester.pumpAndSettle();

    // Step 3: Reading style
    expect(find.text('How do you read?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding_reader_mode_rtl')));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('reader_mode'), ReaderMode.rtl.name);
    await tester.ensureVisible(find.text('Large'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Large'));
    await tester.pumpAndSettle();
    expect(theme.fontSize, AppFontSize.large);

    await tester.tap(find.byKey(const Key('onboarding_primary_cta')));
    await tester.pumpAndSettle();

    // Step 4: Sources & Backup
    expect(find.text('Add your manga'), findsOneWidget);
    expect(find.byKey(const Key('onboarding_source_local')), findsOneWidget);
    expect(
        find.byKey(const Key('onboarding_source_extensions')), findsOneWidget);
    expect(find.byKey(const Key('onboarding_source_backup')), findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding_primary_cta')));
    await tester.pumpAndSettle();

    // Step 5: Trackers
    expect(find.text('Sync your progress'), findsOneWidget);
    expect(find.byKey(const Key('onboarding_tracker_anilist')), findsOneWidget);
    expect(find.byKey(const Key('onboarding_tracker_mal')), findsOneWidget);
    expect(find.byKey(const Key('onboarding_tracker_kitsu')), findsOneWidget);
    expect(
      find.byKey(const Key('onboarding_tracker_mangaupdates')),
      findsOneWidget,
    );
    expect(find.text('Finish setup'), findsOneWidget);

    await tester.tap(find.byKey(const Key('onboarding_primary_cta')));
    await tester.pumpAndSettle();
    expect(completed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('RootScreen shows OnboardingScreen when needsOnboarding is true and transitions to HomeShell on Skip',
      (tester) async {
    var markedComplete = false;
    await tester.pumpWidget(
      wrapWithProviders(
        child: RootScreen(
          splashDuration: Duration.zero,
          ready: true,
          needsOnboarding: true,
          onOnboardingCompleted: () => markedComplete = true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(OnboardingScreen), findsOneWidget);
    expect(find.byType(HomeShell), findsNothing);

    await tester.tap(find.byKey(const Key('onboarding_skip_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(markedComplete, isTrue);
    expect(find.byType(OnboardingScreen), findsNothing);
    expect(find.byType(HomeShell), findsOneWidget);
  });
}
