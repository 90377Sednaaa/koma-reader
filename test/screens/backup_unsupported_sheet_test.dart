import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/backup/backup_screen.dart';
import 'package:koma/services/backup/backup_codec.dart';
import 'package:koma/services/backup/backup_file_io.dart';
import 'package:koma/services/backup/backup_model.dart';
import 'package:koma/services/backup/backup_sources.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';

class _FakeTestIO implements BackupFileIO {
  _FakeTestIO(this.bytes);
  final List<int> bytes;

  @override
  Future<String?> pickBackupPath() async => '/fake/backup.tachibk';

  @override
  Future<List<int>?> readBackupFile(String path) async => bytes;

  @override
  Future<String?> saveToDevice(String fileName, List<int> bytes) async => null;

  @override
  Future<String?> pickBackupDirectory() async => null;
}

class _MockSearchSource extends ChapterSource {
  _MockSearchSource(this.id, this.entries);
  @override final String id;
  final List<SourceEntry> entries;
  @override String get name => 'SourceAlpha';
  @override String get keyPrefix => 'wc';
  @override Map<String, String> get imageHeaders => const {};
  @override List<String> get knownGenres => const [];

  @override
  Future<List<SourceEntry>> search(String q,
      {Map<String, dynamic> extraParams = const {}}) async {
    return entries
        .where((e) => e.title.toLowerCase().contains(q.toLowerCase()))
        .toList();
  }

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();

  @override
  Future<List<Chapter>> chapters(SourceEntry e) async => const [];

  @override
  Future<List<String>> pages(Chapter c) async => const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'Backup restore keeps a title from an uninstalled source instead of '
      'silently re-pointing it at another source',
      (tester) async {
    SharedPreferences.setMockInitialValues({});

    final mihonBackup = MihonBackup(
      categories: ['Reading'],
      manga: [
        MihonBackupManga(
          source: 999999999, // Unknown source ID
          url: '/manga/unsupported-title',
          title: 'Unsupported Title',
          thumbnailUrl: '',
          viewer: 0,
          chapters: const [],
          categories: const [0],
          history: const [],
        ),
      ],
    );

    final bytes = gzipBackup(
      encodeMihonBackup(mihonBackup, komaPayloadJson: ''),
    );

    final fileIO = _FakeTestIO(bytes);
    final bmProvider = BookmarkProvider(uid: 'u1', store: BookmarkStore.inMemory());
    final catProvider = CatalogProvider(chapterSources: [
      _MockSearchSource('source_alpha', [
        const SourceEntry(
          sourceId: 'source_alpha',
          key: 'matched-wc-key',
          title: 'Unsupported Title',
          coverUrl: 'https://example.com/cover.jpg',
        ),
      ]),
    ]);

    await tester.pumpWidget(MaterialApp(
      home: MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bmProvider),
          ChangeNotifierProvider<CatalogProvider>.value(value: catProvider),
        ],
        child: BackupScreen(fileIO: fileIO),
      ),
    ));
    await tester.pump();

    // Trigger restore
    await tester.tap(find.text('Restore backup'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump();
    // Auto-resolve matches 'Unsupported Title' automatically via matchOnSources!
    await tester.pump(const Duration(milliseconds: 300));

    // Preview bottom sheet opens with 1 title restored (auto-matched!)
    expect(find.textContaining('1 titles'), findsWidgets);
    expect(find.text('Restore backup'), findsWidgets);

    // Apply restore
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Post-restore summary dialog opens with 'Restore Complete'
    expect(find.text('Restore Complete'), findsOneWidget);
    expect(find.text('Added'), findsOneWidget);

    // Dismiss summary dialog
    await tester.tap(find.text('Done'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // The title is in the library under its ORIGINAL source, as a stub.
    final stubKey = Bookmark.keyFor(
      prefix: keyPrefixForSource('mihon_999999999'),
      key: '/manga/unsupported-title',
    );
    expect(bmProvider.items.containsKey(stubKey), isTrue);
    expect(bmProvider.items[stubKey]!.title, 'Unsupported Title');
    // It is NOT silently re-pointed at a different source: that would rewrite
    // the user's title identity to make the restore look complete.
    expect(bmProvider.items.containsKey('wcmatched-wc-key'), isFalse);
  });
}
