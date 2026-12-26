import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/integrations/integrations_screen.dart';
import 'package:koma/services/metadata/suggestions_preferences.dart';
import 'package:koma/tracker/anilist/anilist_models.dart';
import 'package:koma/tracker/sync/sync_engine.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_service_id.dart';
import 'package:koma/tracker/tracker_settings_store.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// In-memory TrackerRepository - plumbing copied from the sync-engine
/// suites; [account] is a plain field so widget tests can stage a
/// connection state before the first paint.
class _MemRepo implements TrackerRepository {
  final accounts = <String, TrackerAccount>{};
  final mappings = <String, TrackerMangaMapping>{};

  TrackerAccount? get account => accounts['anilist'];
  set account(TrackerAccount? value) {
    if (value == null) {
      accounts.remove('anilist');
    } else {
      accounts[value.trackerId] = value;
    }
  }

  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async {
    await Future<void>.delayed(Duration.zero);
    return accounts[trackerId];
  }

  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();

  @override
  Future<void> saveAccount(String uid, TrackerAccount value) async =>
      accounts[value.trackerId] = value;

  @override
  Future<void> deleteAccount(String uid, String trackerId) async =>
      accounts.remove(trackerId);

  @override
  Stream<List<TrackerMangaMapping>> watchMappings(
          String uid, String trackerId) =>
      const Stream.empty();

  @override
  Future<List<TrackerMangaMapping>> fetchMappings(
      String uid, String trackerId) async {
    await Future<void>.delayed(Duration.zero);
    return [
      ...mappings.values.where((m) => m.tracker == trackerId),
    ];
  }

  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async =>
      mappings[mapping.documentId] = mapping;

  @override
  Future<void> deleteMapping(
          String uid, String trackerId, int trackerMangaId) async =>
      mappings.remove('$trackerId:$trackerMangaId');
}

TrackerTokenStore _tokensWith(Map<String, String> backing) =>
    TrackerTokenStore(
      read: (k) async => backing[k],
      write: (k, v) async =>
          v == null ? backing.remove(k) : backing[k] = v,
      delete: (k) async => backing.remove(k),
    );

/// Forces the "a sync cycle is running" UI state regardless of the real
/// in-flight flag.
class _SyncingTracker extends TrackerProvider {
  _SyncingTracker({
    required super.uid,
    required super.repository,
    required super.tokenStore,
  }) : super(settings: (TrackerSettingsStore()..load()));

  @override
  bool get syncing => true;
}

/// Surfaces a canned [SyncReport] so the summary pills render without
/// running a real sync cycle.
class _ReportingTracker extends TrackerProvider {
  _ReportingTracker({
    required super.uid,
    required super.repository,
    required super.tokenStore,
    required this.report,
  }) : super(settings: (TrackerSettingsStore()..load()));

  final SyncReport report;

  @override
  SyncReport? get lastReport => report;
}

class _PushableTracker extends TrackerProvider {
  _PushableTracker({
    required super.uid,
    required super.repository,
    required super.tokenStore,
    required this.unlinkedByService,
  }) : super(settings: (TrackerSettingsStore()..load()));

  final Map<TrackerServiceId, int> unlinkedByService;
  final List<TrackerServiceId> pushedServices = [];

  @override
  int unlinkedLibraryCount(TrackerServiceId service) =>
      unlinkedByService[service] ?? 0;

  @override
  Future<LibraryPushProgress> syncLibraryToTracker(
    TrackerServiceId service,
  ) async {
    pushedServices.add(service);
    final total = unlinkedByService[service] ?? 0;
    unlinkedByService[service] = 0;
    notifyListeners();
    return LibraryPushProgress(
      service: service,
      total: total,
      processed: total,
      linked: total,
      skipped: 0,
    );
  }
}

/// Canned report with one title in every detail category.
SyncReport _detailReport() => SyncReport(
      syncedCount: 3,
      updatedCount: 1,
      unmatchedCount: 1,
      orphanedCount: 1,
      positionAppliedCount: 0,
      syncedTitles: const [
        'One Piece',
        'Berserk of Gluttony',
        'Hikikomari Kyoukai no Mononoke-hime',
      ],
      updatedTitles: const ['One Piece'],
      orphanedTitles: const ['Vanished Title'],
      unmatched: [
        AniListMediaListEntry(
          id: 42,
          media: const AniListMedia(
            id: 42,
            totalChapters: null,
            totalVolumes: null,
            titleRomaji: 'Unmatched Romaji',
            titleEnglish: 'Unmatched English',
            titleNative: 'Unmatched Native',
            titleUserPreferred: 'Unmatched Title',
            synonyms: [],
            coverUrl: '',
          ),
          statusRaw: 'CURRENT',
          progress: 3,
          progressVolumes: 0,
          score100: 0,
          notes: '',
          startedAt: null,
          completedAt: null,
          // DateTime is not const-constructible.
          remoteUpdatedAt: DateTime.fromMillisecondsSinceEpoch(0),
        ),
      ],
      errors: const [],
    );

void main() {
  late _MemRepo repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SuggestionsPreferences.instanceForTesting = null;
    repo = _MemRepo();
  });

  // Starts listening BEFORE pumping so _hydrate() pulls repo.account and
  // settles before the first frame asserts against it. An optional
  // [provider] replaces the default one (canned-report subclasses).
  Future<TrackerProvider> pump(
    WidgetTester tester, [
    TrackerProvider? provider,
    bool? isAniListConfiguredOverride,
    bool? isMalConfiguredOverride,
  ]) async {
    if (provider == null) {
      final settings = TrackerSettingsStore();
      await settings.load();
      provider = TrackerProvider(
        uid: 'u',
        repository: repo,
        tokenStore: _tokensWith({}),
        settings: settings,
      );
    }
    provider.startListening();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: provider),
          // The settings group lists source names from the catalog.
          ChangeNotifierProvider(create: (_) => CatalogProvider()),
        ],
        child: MaterialApp(
          home: IntegrationsScreen(
            isAniListConfiguredOverride: isAniListConfiguredOverride,
            isMalConfiguredOverride: isMalConfiguredOverride,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return provider;
  }

  testWidgets('disconnected state offers Connect card per tracker', (tester) async {
    await pump(tester);
    expect(find.byKey(const Key('tracker_card_anilist')), findsOneWidget);
    expect(find.byKey(const Key('tracker_card_mal')), findsOneWidget);
    expect(find.byKey(const Key('tracker_card_kitsu')), findsOneWidget);
    expect(find.byKey(const Key('tracker_card_mangaupdates')), findsOneWidget);
    expect(find.byKey(const Key('connect_tracker_anilist')), findsOneWidget);
    expect(find.byKey(const Key('connect_tracker_mal')), findsOneWidget);
    expect(find.byKey(const Key('connect_tracker_kitsu')), findsOneWidget);
    expect(find.byKey(const Key('connect_tracker_mangaupdates')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('integrations_auto_track_on_save_switch')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('auto_track_tracker_anilist')), findsOneWidget);
    expect(find.byKey(const ValueKey('auto_track_tracker_mal')), findsOneWidget);
  });

  testWidgets('Connect fails fast with a clear notice when the build lacks '
      'the public client ID', (tester) async {
    await pump(tester, null, false);

    await tester.tap(find.byKey(const Key('connect_tracker_anilist')));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('OAuth is not configured in this build'),
      findsOneWidget,
    );
    expect(find.textContaining('ANILIST_CLIENT_ID'), findsOneWidget);
    expect(find.textContaining('no client secret needed'), findsOneWidget);
  });

  testWidgets('connected state shows username, Sync Now, Import Manga, and overflow menu', (tester) async {
    repo.account = const TrackerAccount(
        trackerId: 'anilist',
        username: 'KomaReader',
        trackerUserId: 845211,
        avatarUrl: '');
    await pump(tester);
    expect(find.text('KomaReader'), findsOneWidget);
    expect(find.text('Sync Now'), findsOneWidget);
    expect(find.text('Import Manga'), findsOneWidget);
    expect(find.byKey(const Key('tracker_menu_anilist')), findsOneWidget);

    await tester.tap(find.byKey(const Key('tracker_menu_anilist')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('disconnect_tracker_anilist')), findsOneWidget);
    expect(find.byKey(const Key('set_profile_tracker_anilist')), findsOneWidget);
  });

  testWidgets('reconnectNeeded shows the amber banner', (tester) async {
    repo.account = const TrackerAccount(
        trackerId: 'anilist',
        username: 'KomaReader',
        trackerUserId: 845211,
        avatarUrl: '',
        connectionState: TrackerConnectionState.reconnectNeeded);
    await pump(tester);
    expect(find.textContaining('Reconnect'), findsWidgets);
  });

  testWidgets('syncing shows the spinning sync arrow, not a progress ring',
      (tester) async {
    repo.account = const TrackerAccount(
        trackerId: 'anilist',
        username: 'KomaReader',
        trackerUserId: 845211,
        avatarUrl: '');
    final provider = _SyncingTracker(
        uid: 'u', repository: repo, tokenStore: _tokensWith({}));
    provider.startListening();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<TrackerProvider>.value(value: provider),
          // The settings group lists source names from the catalog.
          ChangeNotifierProvider(create: (_) => CatalogProvider()),
        ],
        child: const MaterialApp(home: IntegrationsScreen()),
      ),
    );
    // The spinner animates forever, so bounded pumps instead of
    // pumpAndSettle (which would time out on the looping controller).
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Syncing...'), findsOneWidget);
    expect(find.byIcon(Icons.sync_rounded), findsOneWidget,
        reason: 'the sync arrow itself spins while a cycle runs');
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('compact action buttons fit a small phone without overflow',
      (tester) async {
    repo.account = const TrackerAccount(
        trackerId: 'anilist',
        username: 'KomaReader',
        trackerUserId: 845211,
        avatarUrl: '');
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester);

    expect(tester.takeException(), isNull,
        reason: 'no RenderFlex/overflow exceptions on a compact screen');
    expect(find.text('Sync Now'), findsOneWidget);
    expect(find.text('Import Manga'), findsOneWidget);
    expect(find.byKey(const Key('tracker_menu_anilist')), findsOneWidget);

    // Sync Now and Import Manga share one balanced horizontal row.
    final syncRect = tester.getRect(find.text('Sync Now'));
    final importRect = tester.getRect(find.text('Import Manga'));
    expect((syncRect.center.dy - importRect.center.dy).abs(), lessThan(4.0));
  });

  testWidgets('frequency selector switches with KomaSegmentedControl and updates hint',
      (tester) async {
    final provider = await pump(tester);
    await tester.ensureVisible(find.byKey(const Key('sync_frequency_selector')));
    await tester.pumpAndSettle();

    expect(find.text('Once each time the app opens'), findsOneWidget);

    await tester.tap(find.text('Hourly'));
    await tester.pumpAndSettle();

    expect(provider.settings.frequency, TrackerSyncFrequency.onAppOpenHourly);
    expect(find.text('App open, then hourly while reading'), findsOneWidget);

    await tester.tap(find.text('Manual'));
    await tester.pumpAndSettle();

    expect(provider.settings.frequency, TrackerSyncFrequency.manual);
    expect(find.text('Only when you tap Sync Now'), findsOneWidget);
  });

  testWidgets('last sync label formats hours before falling back to calendar date',
      (tester) async {
    repo.account = TrackerAccount(
      trackerId: 'anilist',
      username: 'KomaReader',
      trackerUserId: 845211,
      avatarUrl: '',
      lastSyncAt: DateTime.now().subtract(const Duration(hours: 3, minutes: 5)),
    );
    await pump(tester);
    expect(find.text('Last sync: 3h ago'), findsOneWidget);
  });

  group('sync summary details', () {
    Future<void> pumpReporting(WidgetTester tester, SyncReport report) =>
        pump(
          tester,
          _ReportingTracker(
            uid: 'u',
            repository: repo,
            tokenStore: _tokensWith({}),
            report: report,
          ),
        );

    testWidgets('renders one compact results card with tappable stats',
        (tester) async {
      await pumpReporting(tester, _detailReport());

      expect(find.text('Sync results'), findsOneWidget);
      expect(find.text('Tap a number for titles'), findsNothing);
      expect(find.byKey(const Key('sync_stat_synced')), findsOneWidget);
      expect(find.byKey(const Key('sync_stat_updated')), findsOneWidget);
      expect(find.byKey(const Key('sync_stat_unmatched')), findsOneWidget);
      expect(find.byKey(const Key('sync_stat_orphaned')), findsOneWidget);
      // No colored status dots inside the stat cells.
      expect(
        find.descendant(
          of: find.byKey(const Key('sync_stat_synced')),
          matching: find.byType(Container),
        ),
        findsNothing,
      );
    });

    testWidgets('hides the tap hint when no stat carries title data',
        (tester) async {
      const report = SyncReport(
        syncedCount: 0,
        updatedCount: 0,
        unmatchedCount: 0,
        orphanedCount: 0,
        positionAppliedCount: 0,
        unmatched: [],
        errors: [],
      );
      await pumpReporting(tester, report);

      expect(find.text('Sync results'), findsOneWidget);
      expect(find.text('Tap a number for titles'), findsNothing);
      expect(find.byKey(const Key('sync_stat_unmatched')), findsNothing);
      expect(find.byKey(const Key('sync_stat_orphaned')), findsNothing);
      // The two always-present counters stay so the card never collapses
      // into an empty shell after a quiet sync.
      expect(find.text('Synced'), findsOneWidget);
      expect(find.text('Updated'), findsOneWidget);
      expect(find.text('0'), findsNWidgets(2));
    });

    testWidgets('results card fits the smallest phone with four-digit counts',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      const report = SyncReport(
        syncedCount: 1234,
        updatedCount: 567,
        unmatchedCount: 89,
        orphanedCount: 7,
        positionAppliedCount: 0,
        syncedTitles: ['A'],
        updatedTitles: ['B'],
        orphanedTitles: ['C'],
        unmatched: [],
        errors: [],
      );
      await pumpReporting(tester, report);

      expect(tester.takeException(), isNull);
      expect(find.text('1234'), findsOneWidget);
      expect(find.byKey(const Key('sync_stat_orphaned')), findsOneWidget);
    });

    testWidgets('synced stat lists every title in the library batch',
        (tester) async {
      await pumpReporting(tester, _detailReport());

      await tester.tap(find.byKey(const Key('sync_stat_synced')));
      await tester.pumpAndSettle();

      expect(find.text('3 synced this sync'), findsOneWidget);
      expect(find.text('One Piece'), findsOneWidget);
      expect(find.text('Berserk of Gluttony'), findsOneWidget);
      expect(find.text('Hikikomari Kyoukai no Mononoke-hime'), findsOneWidget);
    });

    testWidgets('updated stat lists the titles whose cache changed',
        (tester) async {
      await pumpReporting(tester, _detailReport());

      await tester.tap(find.byKey(const Key('sync_stat_updated')));
      await tester.pumpAndSettle();

      expect(find.text('1 updated this sync'), findsOneWidget);
      expect(find.text('One Piece'), findsOneWidget);
      expect(find.text('Berserk of Gluttony'), findsNothing);
    });

    testWidgets('unmatched stat lists the AniList titles with no mapping',
        (tester) async {
      await pumpReporting(tester, _detailReport());

      await tester.tap(find.byKey(const Key('sync_stat_unmatched')));
      await tester.pumpAndSettle();

      expect(find.text('1 unmatched this sync'), findsOneWidget);
      expect(find.text('Unmatched Title'), findsOneWidget);
    });

    testWidgets('orphaned stat lists the vanished mappings', (tester) async {
      await pumpReporting(tester, _detailReport());

      await tester.tap(find.byKey(const Key('sync_stat_orphaned')));
      await tester.pumpAndSettle();

      expect(find.text('1 orphaned this sync'), findsOneWidget);
      expect(find.text('Vanished Title'), findsOneWidget);
    });

    testWidgets('long-pressing a title in the detail sheet copies it',
        (tester) async {
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      await pumpReporting(tester, _detailReport());

      await tester.tap(find.byKey(const Key('sync_stat_synced')));
      await tester.pumpAndSettle();

      await tester.longPress(find.text('Berserk of Gluttony'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(copiedText, equals('Berserk of Gluttony'));
      expect(
        find.text('Copied "Berserk of Gluttony" to clipboard'),
        findsOneWidget,
      );
      // Let the toast timer dismiss cleanly before test teardown.
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('a stat whose category carries no titles stays inert',
        (tester) async {
      const report = SyncReport(
        syncedCount: 0,
        updatedCount: 0,
        unmatchedCount: 0,
        orphanedCount: 1,
        positionAppliedCount: 0,
        orphanedTitles: [],
        unmatched: [],
        errors: [],
      );
      await pumpReporting(tester, report);

      await tester.tap(find.byKey(const Key('sync_stat_orphaned')));
      await tester.pumpAndSettle();

      expect(find.text('1 orphaned this sync'), findsNothing,
          reason: 'no detail data -> no empty sheet');
    });
  });

  group('multi-tracker & discovery', () {
    testWidgets(
        'renders equal per-tracker cards with Sync/Import and Sync all when multiple connected, without overflow on 360x640',
        (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      repo.accounts['anilist'] = const TrackerAccount(
        trackerId: 'anilist',
        username: '90377Sednaaa',
        trackerUserId: 1,
        avatarUrl: '',
      );
      repo.accounts['mal'] = const TrackerAccount(
        trackerId: 'mal',
        username: 'LongMalUsername',
        trackerUserId: 2,
        avatarUrl: '',
      );

      final provider = await pump(tester);

      expect(find.byKey(const Key('sync_all_trackers_button')), findsOneWidget);
      expect(find.byKey(const Key('tracker_card_anilist')), findsOneWidget);
      expect(find.byKey(const Key('tracker_card_mal')), findsOneWidget);
      expect(find.text('Connected'), findsNothing);
      expect(find.byKey(const Key('sync_tracker_anilist')), findsOneWidget);
      expect(find.byKey(const Key('import_tracker_anilist')), findsOneWidget);
      expect(find.byKey(const Key('sync_tracker_mal')), findsOneWidget);
      expect(find.byKey(const Key('import_tracker_mal')), findsOneWidget);
      expect(find.text('LongMalUsername'), findsOneWidget);

      // Switch profile identity to MyAnimeList via overflow menu.
      await tester.tap(find.byKey(const Key('tracker_menu_mal')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('set_profile_tracker_mal')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(provider.effectiveProfileTracker, TrackerServiceId.mal);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      final kitsuCard = find.byKey(const Key('tracker_card_kitsu'));
      await tester.scrollUntilVisible(
        kitsuCard,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(kitsuCard, findsOneWidget);
      expect(find.byKey(const Key('tracker_card_mangaupdates')), findsOneWidget);

      final tile = find.byKey(const Key('integrations_suggestion_sources_tile'));
      await tester.scrollUntilVisible(
        tile,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(tile, findsOneWidget);
      expect(find.text('AniList · MAL · Kitsu · MU'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'MyAnimeList Connect reports missing public MAL_CLIENT_ID without needing a secret',
        (tester) async {
      await pump(tester, null, null, false);

      final malBtn = find.byKey(const Key('connect_tracker_mal'));
      await tester.scrollUntilVisible(
        malBtn,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(malBtn);
      await tester.pump();

      await tester.scrollUntilVisible(
        find.textContaining('MAL_CLIENT_ID'),
        -250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('MAL_CLIENT_ID'), findsOneWidget);
    });

    testWidgets(
        'Kitsu Connect opens credential login sheet with privacy notice',
        (tester) async {
      await pump(tester);

      final kitsuBtn = find.byKey(const Key('connect_tracker_kitsu'));
      await tester.scrollUntilVisible(
        kitsuBtn,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(kitsuBtn);
      await tester.pumpAndSettle();

      expect(find.text('Connect Kitsu'), findsOneWidget);
      expect(find.byKey(const Key('credential_username_kitsu')), findsOneWidget);
      expect(find.byKey(const Key('credential_password_kitsu')), findsOneWidget);
      expect(
        find.textContaining('never stored on this device'),
        findsOneWidget,
      );
    });

    testWidgets(
        'tapping Suggestion sources opens sheet and updates summary label live',
        (tester) async {
      await pump(tester);

      final tile = find.byKey(const Key('integrations_suggestion_sources_tile'));
      await tester.scrollUntilVisible(
        tile,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      await tester.tap(tile);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('suggestion_source_switch_mal')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('suggestion_source_switch_kitsu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('suggestion_source_switch_mangaupdates')));
      await tester.pumpAndSettle();

      expect(
        SuggestionsPreferences.instance.orderedEnabledProviders,
        [TrackerServiceId.anilist],
      );

      Navigator.of(tester.element(find.byKey(const Key('suggestion_source_switch_anilist')))).pop();
      await tester.pumpAndSettle();

      expect(find.text('AniList only'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('AniList'),
        -250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('AniList'), findsOneWidget);
    });

    testWidgets(
        'connected tracker with 0 linked titles shows Push library prompt and runs bulk push on confirm',
        (tester) async {
      repo.accounts['mal'] = const TrackerAccount(
        trackerId: 'mal',
        username: 'Lelean2004',
        trackerUserId: 9,
        avatarUrl: '',
      );
      final provider = _PushableTracker(
        uid: 'u1',
        repository: repo,
        tokenStore: _tokensWith({}),
        unlinkedByService: {TrackerServiceId.mal: 12},
      );
      await pump(tester, provider);

      final prompt = find.byKey(const Key('push_library_prompt_mal'));
      expect(prompt, findsOneWidget);
      expect(find.text('Push 12 library titles'), findsOneWidget);

      await tester.tap(prompt);
      await tester.pumpAndSettle();

      expect(find.text('Push library to MyAnimeList?'), findsOneWidget);
      await tester.tap(find.text('Push All'));
      await tester.pumpAndSettle();

      expect(provider.pushedServices, [TrackerServiceId.mal]);
      expect(find.byKey(const Key('push_library_prompt_mal')), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });
  });
}
