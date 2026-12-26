import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/extensions/extensions_screen.dart';
import 'package:koma/services/backup/backup_model.dart';
import 'package:koma/services/mihon/mihon_extension_model.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_memo_store.dart';
import 'package:koma/services/mihon/mihon_repo_parser.dart';
import 'package:koma/services/mihon/mihon_repo_url.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeDiscoverService extends MihonExtensionService {
  _FakeDiscoverService(this._discover);

  final List<MihonExtension> _discover;

  @override
  Future<List<MihonExtension>> loadInstalled({bool includeIcons = true}) async =>
      const [];

  @override
  Future<MihonRepositoryFetch> fetchRepository({String? repoUrl}) async =>
      MihonRepositoryFetch(extensions: _discover, errors: const {});
}

void main() {
  test('tempApkFileName sanitizes path traversal characters', () {
    final name = MihonExtensionService.tempApkFileName(
      '../../evil/pkg',
      micros: 123,
      random: 7,
    );
    expect(name.contains('/'), isFalse);
    expect(name.contains('\\'), isFalse);
    expect(name.startsWith('temp_'), isTrue);
    expect(name.endsWith('.apk'), isTrue);
  });

  test('normalizeRepoOrigin preserves non-default ports and dotted directories', () {
    expect(
      MihonExtensionService.normalizeRepoOrigin(
        'https://repo.example.com:8443/v1.0/index.pb',
      ),
      'https://repo.example.com:8443/v1.0',
    );
    expect(
      normalizeRepoUrl('https://github.com/org/repo/raw/main/index.pb'),
      'https://raw.githubusercontent.com/org/repo/main/index.pb',
    );
  });

  test('MihonRepoParser rejects malformed negative-length varint safely', () {
    // Field 1, wire type 2 (0x0A), followed by 10-byte varint with sign bit.
    final bad = Uint8List.fromList([
      0x0A,
      0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01,
    ]);
    final index = MihonRepoParser.parseIndex(bad);
    expect(index.extensions, isEmpty);
  });

  test('MihonMemoStore preserves persisted memos on pre-load record and refreshes LRU', () async {
    SharedPreferences.setMockInitialValues({
      MihonMemoStore.storageKey: '{"1:manga:/old":"{\\"k\\":1}"}',
    });
    final store = MihonMemoStore();
    // Record before calling load() — flush must await load() first.
    store.recordMemo(
      sourceId: '1',
      kind: 'manga',
      url: '/new',
      memo: '{"k":2}',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(store.memoFor(sourceId: '1', kind: 'manga', url: '/old'), '{"k":1}');
    expect(store.memoFor(sourceId: '1', kind: 'manga', url: '/new'), '{"k":2}');
  });

  test('KomaBackup round-trips additive extensionSettings and omits when empty', () {
    final empty = KomaBackup(
      schemaVersion: kKomaBackupSchemaVersion,
      appVersion: '1.1.3',
      createdAt: DateTime.utc(2026, 12, 25),
      saved: const [],
      local: const [],
      readerSeriesModes: const {},
      defaultReaderMode: '',
      readingEvents: const [],
      mangaPreferencesJson: '',
      updateBaselines: const {},
      trackerMappings: const [],
    );
    expect(komaPayloadToMap(empty).containsKey('extensionSettings'), isFalse);

    final withSettings = KomaBackup(
      schemaVersion: kKomaBackupSchemaVersion,
      appVersion: '1.1.3',
      createdAt: DateTime.utc(2026, 12, 25),
      saved: const [],
      local: const [],
      readerSeriesModes: const {},
      defaultReaderMode: '',
      readingEvents: const [],
      mangaPreferencesJson: '',
      updateBaselines: const {},
      trackerMappings: const [],
      extensionSettings: const {
        'disabledSources': ['101'],
        'enabledLanguages': ['en', 'ja'],
      },
    );
    final decoded = komaPayloadFromJson(komaPayloadToJson(withSettings));
    expect(decoded.extensionSettings['disabledSources'], ['101']);
    expect(decoded.extensionSettings['enabledLanguages'], ['en', 'ja']);
  });

  testWidgets('ExtensionsScreen Discover search does not bypass NSFW gate', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final service = _FakeDiscoverService([
      const MihonExtension(
        pkg: 'eu.kanade.tachiyomi.extension.en.safe',
        name: 'Safe Manga',
        versionName: '1.0',
        versionCode: 1,
        lang: 'en',
        isNsfw: false,
      ),
      const MihonExtension(
        pkg: 'eu.kanade.tachiyomi.extension.en.adult',
        name: 'Adult Secret',
        versionName: '1.0',
        versionCode: 1,
        lang: 'en',
        isNsfw: true,
        nsfw: 3,
      ),
    ]);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: ExtensionsScreen(service: service, initialTab: 1),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Safe Manga'), findsOneWidget);
    expect(find.text('Adult Secret'), findsNothing);

    await tester.tap(find.byKey(const Key('extensions_search_button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('extensions_appbar_search_field')),
      'Adult',
    );
    await tester.pumpAndSettle();
    // Must stay hidden while Show NSFW is off.
    expect(find.text('Adult Secret'), findsNothing);
  });
}
