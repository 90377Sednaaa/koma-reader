import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/screens/profile/update_settings_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/muted_updates_store.dart';
import 'package:koma/services/notification_read_store.dart';
import 'package:koma/services/update_known_store.dart';
import 'package:koma/services/update_notification_service.dart';
import 'package:koma/services/update_settings_store.dart';
import 'package:koma/services/updates_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DynamicUpdatesSource extends ChapterSource {
  _DynamicUpdatesSource(this.chaptersByKey);

  final Map<String, List<Chapter>> chaptersByKey;

  @override
  String get id => 'stub_src';

  @override
  String get name => 'Stub Source';

  @override
  String get keyPrefix => 'stub_';

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async =>
      chaptersByKey[entry.key] ?? const [];

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('User-configurable reading status filter', () {
    test('allows any combination of statuses and persists across reload',
        () async {
      SharedPreferences.setMockInitialValues({});
      final store = UpdateSettingsStore();
      await store.load();

      // Default includes Reading, Plan to Read, No status; excludes On Hold/Completed/Dropped.
      expect(store.isStatusIncluded('reading'), isTrue);
      expect(store.isStatusIncluded('planToRead'), isTrue);
      expect(store.isStatusIncluded(''), isTrue);
      expect(store.isStatusIncluded('onHold'), isFalse);
      expect(store.isStatusIncluded('completed'), isFalse);
      expect(store.isStatusIncluded('dropped'), isFalse);

      // User decides to update ONLY Completed and On Hold, excluding Reading.
      await store.setIncludedStatuses({
        UpdateEligibleStatus.completed,
        UpdateEligibleStatus.onHold,
      });

      final provider = UpdatesProvider(
        readStore: NotificationReadStore(),
        knownStore: UpdateKnownStore(),
        mutedStore: MutedUpdatesStore(),
        updatesStore: InMemoryUpdatesStore(),
        settingsStore: store,
      );

      Bookmark bm(String key, String status) => Bookmark(
            key: key,
            title: key,
            coverUrl: '',
            sourceId: 'stub_src',
            sourceKey: key,
            status: status,
            lastChapterId: 'c1',
            completedChapterIds: const ['c1'],
            updatedAt: DateTime(2026, 12, 7),
          );

      expect(provider.isEligibleForUpdate(bm('a', 'completed')), isTrue);
      expect(provider.isEligibleForUpdate(bm('b', 'onHold')), isTrue);
      expect(provider.isEligibleForUpdate(bm('c', 'reading')), isFalse);
      expect(provider.isEligibleForUpdate(bm('d', 'dropped')), isFalse);
      expect(provider.isEligibleForUpdate(bm('e', 'planToRead')), isFalse);

      final reloaded = UpdateSettingsStore();
      await reloaded.load();
      expect(reloaded.includedStatuses, {
        UpdateEligibleStatus.completed,
        UpdateEligibleStatus.onHold,
      });
      expect(reloaded.skipOnHold, isFalse);
    });

    testWidgets(
      'UpdateSettingsScreen opens status checklist sheet and updates store',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final store = UpdateSettingsStore();
        await store.load();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.buildTheme(
              preset: AppThemePreset.values.first,
              brightness: Brightness.dark,
            ),
            home: UpdateSettingsScreen(settingsStore: store),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Statuses included in updates'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Statuses included in updates'), findsOneWidget);
        await tester.tap(find.text('Statuses included in updates'));
        await tester.pumpAndSettle();

        // Toggle Completed ON and Reading OFF inside the sheet.
        await tester.tap(find.text('Completed'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Reading'));
        await tester.pumpAndSettle();

        expect(
          store.includedStatuses.contains(UpdateEligibleStatus.completed),
          isTrue,
        );
        expect(
          store.includedStatuses.contains(UpdateEligibleStatus.reading),
          isFalse,
        );
      },
    );
  });

  group('Hiatus backoff (§3.4 / §6.1) & due-map pruning (§6.2)', () {
    test('estimateNextDueAt backs off exponentially up to 28d on consecutive misses',
        () {
      final now = DateTime(2026, 12, 7, 12, 0);
      // Weekly series whose last chapter dropped 6 months ago.
      final dormant = [
        Chapter(id: 'c1', number: 1, publishedAt: DateTime(2026, 5, 1, 12, 0)),
        Chapter(id: 'c2', number: 2, publishedAt: DateTime(2026, 5, 8, 12, 0)),
        Chapter(id: 'c3', number: 3, publishedAt: DateTime(2026, 5, 15, 12, 0)),
      ];

      // 0 misses -> overdue 6h floor
      expect(
        UpdateSettingsStore.estimateNextDueAt(dormant, now: now),
        now.add(const Duration(hours: 6)),
      );
      // 1 miss on a 7-day cadence -> 14 days
      expect(
        UpdateSettingsStore.estimateNextDueAt(
          dormant,
          now: now,
          consecutiveMisses: 1,
        ),
        now.add(const Duration(days: 14)),
      );
      // 2+ misses -> capped at 28 days
      expect(
        UpdateSettingsStore.estimateNextDueAt(
          dormant,
          now: now,
          consecutiveMisses: 3,
        ),
        now.add(const Duration(days: 28)),
      );

      // Hourly/unknown cadence (6h base): 3 misses -> 6h * 8 = 48h.
      final unknownDates = const [
        Chapter(id: 'u1', number: 1),
        Chapter(id: 'u2', number: 2),
      ];
      expect(
        UpdateSettingsStore.estimateNextDueAt(
          unknownDates,
          now: now,
          consecutiveMisses: 3,
        ),
        now.add(const Duration(hours: 48)),
      );
    });

    test('empty sweeps increment misses, new chapter resets misses, and delete/prune clears state',
        () async {
      SharedPreferences.setMockInitialValues({});
      final settings = UpdateSettingsStore();
      await settings.load();
      await settings.setSkipNotStarted(false);
      await settings.setSkipWithUnread(false);
      await settings.setUseReleaseCadence(true);

      final chaptersByKey = <String, List<Chapter>>{
        's1': [
          Chapter(id: 'c1', number: 1, publishedAt: DateTime(2026, 1, 1)),
          Chapter(id: 'c2', number: 2, publishedAt: DateTime(2026, 1, 2)),
        ],
      };
      final source = _DynamicUpdatesSource(chaptersByKey);
      final bookmark = Bookmark(
        key: 'stub_s1',
        title: 'Dormant Series',
        coverUrl: '',
        sourceId: 'stub_src',
        sourceKey: 's1',
        status: 'reading',
        updatedAt: DateTime(2026, 12, 7),
      );

      final provider = UpdatesProvider(
        readStore: NotificationReadStore(),
        knownStore: UpdateKnownStore(),
        mutedStore: MutedUpdatesStore(),
        updatesStore: InMemoryUpdatesStore(),
        settingsStore: settings,
        requestDelayOverride: Duration.zero,
      );

      // Sweep 1: silent first-sight baseline -> consecutiveMisses stays 0.
      await provider.refresh([bookmark], sources: [source], force: true);
      expect(settings.consecutiveMissesFor('stub_s1'), 0);

      // Sweeps 2 & 3: no new chapters -> misses rise to 1, then 2.
      await provider.refresh([bookmark], sources: [source], force: true);
      expect(settings.consecutiveMissesFor('stub_s1'), 1);
      await provider.refresh([bookmark], sources: [source], force: true);
      expect(settings.consecutiveMissesFor('stub_s1'), 2);
      expect(settings.nextDueAtFor('stub_s1'), isNotNull);

      // Sweep 4: new chapter drops -> misses reset to 0!
      chaptersByKey['s1'] = [
        ...chaptersByKey['s1']!,
        Chapter(id: 'c3', number: 3, publishedAt: DateTime.now()),
      ];
      await provider.refresh([bookmark], sources: [source], force: true);
      expect(settings.consecutiveMissesFor('stub_s1'), 0);

      // Deleting the title clears both nextDueAt and misses.
      await settings.recordConsecutiveMissesBatch({'stub_s1': 3});
      await provider.removeByKey('stub_s1');
      expect(settings.nextDueAtFor('stub_s1'), isNull);
      expect(settings.consecutiveMissesFor('stub_s1'), 0);

      // Pruning removes keys no longer in the library.
      await settings.recordNextDueBatch({
        'keep': DateTime(2026, 12, 10),
        'stale': DateTime(2026, 12, 10),
      });
      await settings.recordConsecutiveMissesBatch({'keep': 1, 'stale': 4});
      await settings.pruneTrackingMaps({'keep'});
      expect(settings.nextDueAtFor('keep'), isNotNull);
      expect(settings.nextDueAtFor('stale'), isNull);
      expect(settings.consecutiveMissesFor('stale'), 0);
    });
  });

  group('Grouped OS new-chapter notifications (§2)', () {
    test('posts one grouped alert for unmuted new chapters, respects privacy & mute, skips first-sight',
        () async {
      SharedPreferences.setMockInitialValues({});
      const testChannel = MethodChannel('koma/test_update_notifications');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(testChannel, null);
      });

      final notifService = UpdateNotificationService(channel: testChannel)
        ..debugForceAndroid = true;

      final settings = UpdateSettingsStore();
      await settings.load();
      await settings.setSkipNotStarted(false);
      await settings.setSkipWithUnread(false);
      await settings.setNotifyOnNewChapters(true);
      await settings.setHideNotificationContent(false);

      final chaptersByKey = <String, List<Chapter>>{
        'a': const [Chapter(id: 'a1', number: 1)],
        'b': const [Chapter(id: 'b1', number: 1)],
        'muted': const [Chapter(id: 'm1', number: 1)],
      };
      final source = _DynamicUpdatesSource(chaptersByKey);
      Bookmark bm(String k, String title) => Bookmark(
            key: 'stub_$k',
            title: title,
            coverUrl: '',
            sourceId: 'stub_src',
            sourceKey: k,
            status: 'reading',
            updatedAt: DateTime(2026, 12, 7),
          );
      final bookmarks = [
        bm('a', 'Alpha Series'),
        bm('b', 'Beta Series'),
        bm('muted', 'Muted Series'),
      ];

      final provider = UpdatesProvider(
        readStore: NotificationReadStore(),
        knownStore: UpdateKnownStore(),
        mutedStore: MutedUpdatesStore(),
        updatesStore: InMemoryUpdatesStore(),
        notificationService: notifService,
        settingsStore: settings,
        requestDelayOverride: Duration.zero,
      );
      provider.setMuted('stub_muted', true);

      // Sweep 1: first-sight baseline -> MUST NOT post any OS notification.
      await provider.refresh(bookmarks, sources: [source], force: true);
      expect(calls, isEmpty);

      // Publish new chapters on all 3 titles (muted one must stay silent).
      chaptersByKey['a'] = const [
        Chapter(id: 'a1', number: 1),
        Chapter(id: 'a2', number: 2),
        Chapter(id: 'a3', number: 3),
      ];
      chaptersByKey['b'] = const [
        Chapter(id: 'b1', number: 1),
        Chapter(id: 'b2', number: 2),
      ];
      chaptersByKey['muted'] = const [
        Chapter(id: 'm1', number: 1),
        Chapter(id: 'm2', number: 2),
      ];

      await provider.refresh(bookmarks, sources: [source], force: true);
      expect(calls, hasLength(1));
      expect(calls.single.method, 'showNewChapters');
      final args = Map<String, dynamic>.from(calls.single.arguments as Map);
      expect(args['titles'], containsAll(['Alpha Series', 'Beta Series']));
      expect(args['titles'], isNot(contains('Muted Series')));
      expect(args['totalNewChapters'], 3);
      expect(args['hideContent'], isFalse);

      // Mark all read cancels the OS notification.
      await provider.markAllRead();
      expect(calls.last.method, 'cancel');

      // Enabling privacy mode passes hideContent=true; disabling notifications suppresses alerts.
      await settings.setHideNotificationContent(true);
      chaptersByKey['a'] = [
        ...chaptersByKey['a']!,
        const Chapter(id: 'a4', number: 4),
      ];
      await provider.refresh(bookmarks, sources: [source], force: true);
      expect(calls.last.method, 'showNewChapters');
      expect((calls.last.arguments as Map)['hideContent'], isTrue);

      final beforeDisabled = calls.length;
      await settings.setNotifyOnNewChapters(false);
      chaptersByKey['a'] = [
        ...chaptersByKey['a']!,
        const Chapter(id: 'a5', number: 5),
      ];
      await provider.refresh(bookmarks, sources: [source], force: true);
      expect(calls.length, beforeDisabled);
    });
  });

  group('UpdateSettingsScreen consolidated rules & last-updated indicator', () {
    testWidgets(
      'shows Last updated row, removes redundant Skip On-Hold toggle, and decouples publication status',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final store = UpdateSettingsStore();
        await store.load();

        // Toggling publication-status filter must not overwrite included reading statuses.
        await store.toggleIncludedStatus(UpdateEligibleStatus.completed, true);
        await store.setSkipCompletedOrDropped(true);
        expect(
          store.includedStatuses.contains(UpdateEligibleStatus.completed),
          isTrue,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.buildTheme(
              preset: AppThemePreset.values.first,
              brightness: Brightness.dark,
            ),
            home: UpdateSettingsScreen(
              settingsStore: store,
              lastCheckedAtOverride: DateTime(2026, 12, 8, 11, 5),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('update_last_checked_row')), findsOneWidget);
        expect(find.text('Last updated'), findsOneWidget);
        expect(find.textContaining('11:05 AM'), findsOneWidget);
        expect(find.text('Skip On-Hold titles'), findsNothing);
        expect(find.text('Skip finished or cancelled series'), findsOneWidget);
      },
    );
  });
}
