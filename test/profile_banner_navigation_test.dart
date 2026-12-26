import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/integrations/integrations_screen.dart';
import 'package:koma/screens/profile/profile_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/local_source.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_service_id.dart';
import 'package:koma/tracker/tracker_settings_store.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:koma/widgets/koma_vector_logo.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemTrackerRepo implements TrackerRepository {
  final accounts = <String, TrackerAccount>{};

  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async =>
      accounts[trackerId];

  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();

  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async =>
      accounts[account.trackerId] = account;

  @override
  Future<void> deleteAccount(String uid, String trackerId) async =>
      accounts.remove(trackerId);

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
  });

  testWidgets('Profile banner renders centered identity + stats and navigates to IntegrationsScreen on tap', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>(
            create: (_) => BookmarkProvider(
              store: BookmarkStore.inMemory(),
              localProgress: LocalProgressStore(),
            ),
          ),
          ChangeNotifierProvider<CatalogProvider>(
            create: (_) => CatalogProvider(chapterSources: [LocalSource()]),
          ),
          ChangeNotifierProvider<ThemeProvider>(
            create: (_) => ThemeProvider(),
          ),
          ChangeNotifierProvider<TrackerProvider>(
            create: (_) => TrackerProvider(),
          ),
        ],
        child: const MaterialApp(home: ProfileScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final banner = find.byKey(const ValueKey('profile_identity_banner'));
    expect(banner, findsOneWidget);
    expect(find.byType(KomaVectorLogo), findsOneWidget);
    expect(find.byKey(const ValueKey('profile_switch_identity_pill')), findsNothing);
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('In progress'), findsOneWidget);

    await tester.tap(banner);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byType(IntegrationsScreen), findsOneWidget);
  });

  testWidgets('Profile identity switcher switches between connected trackers and Local library', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final repo = _MemTrackerRepo();
    repo.accounts['anilist'] = const TrackerAccount(
      trackerId: 'anilist',
      username: 'AniListReader',
      trackerUserId: 1,
      avatarUrl: '',
    );
    repo.accounts['mal'] = const TrackerAccount(
      trackerId: 'mal',
      username: 'MalReader',
      trackerUserId: 2,
      avatarUrl: '',
    );
    final settings = TrackerSettingsStore();
    await settings.load();
    final tracker = TrackerProvider(
      uid: 'u',
      repository: repo,
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
      settings: settings,
    );
    tracker.startListening();
    addTearDown(tracker.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>(
            create: (_) => BookmarkProvider(
              store: BookmarkStore.inMemory(),
              localProgress: LocalProgressStore(),
            ),
          ),
          ChangeNotifierProvider<CatalogProvider>(
            create: (_) => CatalogProvider(chapterSources: [LocalSource()]),
          ),
          ChangeNotifierProvider<ThemeProvider>(
            create: (_) => ThemeProvider(),
          ),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
        ],
        child: const MaterialApp(home: ProfileScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    // Defaults to first connected tracker (AniList).
    expect(find.text('AniListReader'), findsOneWidget);
    final pill = find.byKey(const ValueKey('profile_switch_identity_pill'));
    expect(pill, findsOneWidget);

    // Open Profile display sheet and switch to MyAnimeList.
    await tester.tap(pill);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Profile display'), findsOneWidget);
    await tester.tap(find.byKey(const Key('profile_display_option_mal')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(tracker.effectiveProfileTracker, TrackerServiceId.mal);
    expect(find.text('MalReader'), findsOneWidget);
    expect(find.text('AniListReader'), findsNothing);

    // Switch to Local library (default Koma mark).
    await tester.tap(pill);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.byKey(const Key('profile_display_option_local')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(tracker.effectiveProfileTracker, isNull);
    expect(find.byType(KomaVectorLogo), findsOneWidget);
    expect(find.text('MalReader'), findsNothing);
  });
}
