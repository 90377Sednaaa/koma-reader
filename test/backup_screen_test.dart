import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/backup/backup_screen.dart';
import 'package:koma/services/backup/backup_builder.dart';
import 'package:koma/services/backup/backup_codec.dart';
import 'package:koma/services/backup/backup_file_io.dart';
import 'package:koma/services/bookmark_store.dart';

class _RecordingFirestore extends BookmarkStore {
  final List<Bookmark> upserted = [];
  final List<String> deleted = [];

  @override
  Future<void> upsertBookmarks(List<Bookmark> bookmarks) async {
    upserted.addAll(bookmarks);
  }

  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {
    upserted.add(bookmark);
  }

  @override
  Future<void> deleteAllBookmarks(Iterable<String> keys) async {
    deleted.addAll(keys);
  }

  @override
  Stream<List<Bookmark>> streamBookmarks() => const Stream.empty();
}

class _FakeFileIO implements BackupFileIO {
  final List<String> savedNames = [];
  final List<List<int>> savedBytes = [];
  String? pickPath;
  String? pickDirectory;
  List<int>? pickedBytes;

  @override
  Future<String?> pickBackupPath() async => pickPath;

  @override
  Future<String?> pickBackupDirectory() async => pickDirectory;

  // Real file IO never runs in widget tests (FakeAsync cannot resume
  // dart:io futures) - the picked file's bytes are injected directly.
  @override
  Future<List<int>?> readBackupFile(String path) async => pickedBytes;

  @override
  Future<String?> saveToDevice(String fileName, List<int> bytes) async {
    savedNames.add(fileName);
    savedBytes.add(bytes);
    return '/tmp/$fileName';
  }
}

Future<void> _settleIsolate(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
  }
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('export builds a decodable tachibk and saves via fileIO',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final service = _RecordingFirestore();
    final provider = BookmarkProvider(uid: 'u1', store: service);
    await provider.restoreBookmarks([
      Bookmark(
        key: 'mihon_12345:/series/one-piece',
        title: 'One Piece',
        sourceId: 'mihon_12345',
        sourceKey: '/series/one-piece',
        completedChapterIds: const ['/chapters/01JC1'],
        updatedAt: DateTime.utc(2026, 10, 23),
      ),
    ]);
    final fileIO = _FakeFileIO();

    // The provider tree IS the harness: BackupScreen reads BookmarkProvider
    // through context like every other screen.
    await tester.pumpWidget(MaterialApp(
      home: ChangeNotifierProvider<BookmarkProvider>.value(
        value: provider,
        child: BackupScreen(fileIO: fileIO),
      ),
    ));
    await tester.pump();

    await tester.tap(find.text('Create backup'));
    await _settleIsolate(tester);

    expect(fileIO.savedNames.single, startsWith('koma-backup-'));
    expect(fileIO.savedNames.single, endsWith('.tachibk'));
    expect(fileIO.savedBytes.single[0], 0x1f); // gzip magic
    final decoded = decodeBackupBytes(fileIO.savedBytes.single);
    expect(decoded.mihon.manga.single.title, 'One Piece');
    expect(find.textContaining('Backup created'), findsOneWidget);
  });

  testWidgets('invalid backup file shows a friendly error', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final provider =
        BookmarkProvider(uid: 'u1', store: _RecordingFirestore());
    final fileIO = _FakeFileIO()
      ..pickPath = '/fake/bad.tachibk'
      ..pickedBytes = [1, 2, 3, 0xff];

    await tester.pumpWidget(MaterialApp(
      home: ChangeNotifierProvider<BookmarkProvider>.value(
        value: provider,
        child: BackupScreen(fileIO: fileIO),
      ),
    ));
    await tester.pump();

    await tester.tap(find.text('Restore backup'));
    await _settleIsolate(tester);

    expect(find.textContaining('Not a valid backup file'), findsOneWidget);
  });

  testWidgets('merge import previews counts and applies', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final provider =
        BookmarkProvider(uid: 'u1', store: _RecordingFirestore());
    final backup = buildKomaBackup(BackupBuildInput(
      saved: [
        Bookmark(
          key: 'mihon_12345:/series/one-piece',
          title: 'One Piece',
          sourceId: 'mihon_12345',
          sourceKey: '/series/one-piece',
          completedChapterIds: const ['/chapters/01JC1'],
          categories: const ['Reading'],
          updatedAt: DateTime.utc(2026, 10, 23),
        ),
      ],
      local: const [],
      readerSeriesModes: const {},
      defaultReaderMode: '',
      readingEvents: const [],
      mangaPreferencesJson: '',
      updateBaselines: const {},
      trackerMappings: const [],
      appVersion: 'koma',
    ));
    final fileIO = _FakeFileIO()
      ..pickPath = '/fake/koma.tachibk'
      ..pickedBytes = encodeBackupFile(backup);

    await tester.pumpWidget(MaterialApp(
      home: ChangeNotifierProvider<BookmarkProvider>.value(
        value: provider,
        child: BackupScreen(fileIO: fileIO),
      ),
    ));
    await tester.pump();

    await tester.tap(find.text('Restore backup'));
    await _settleIsolate(tester);

    // Preview sheet: counts visible, Merge preselected.
    expect(find.textContaining('1 titles'), findsWidgets);
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(provider.items.containsKey('mihon_12345:/series/one-piece'), isTrue);
    expect(find.textContaining('titles restored'), findsOneWidget);
  });

  testWidgets('replace requires typing RESTORE and wipes first',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final service = _RecordingFirestore();
    final provider = BookmarkProvider(uid: 'u1', store: service);
    await provider.restoreBookmarks([
      Bookmark(key: 'extOLD', title: 'Old', updatedAt: DateTime.utc(2026, 10, 1)),
    ]);
    final backup = buildKomaBackup(BackupBuildInput(
      saved: [
        Bookmark(
          key: 'mihon_12345:/series/one-piece',
          title: 'One Piece',
          sourceId: 'mihon_12345',
          sourceKey: '/series/one-piece',
          updatedAt: DateTime.utc(2026, 10, 23),
        ),
      ],
      local: const [],
      readerSeriesModes: const {},
      defaultReaderMode: '',
      readingEvents: const [],
      mangaPreferencesJson: '',
      updateBaselines: const {},
      trackerMappings: const [],
      appVersion: 'koma',
    ));
    final fileIO = _FakeFileIO()
      ..pickPath = '/fake/koma.tachibk'
      ..pickedBytes = encodeBackupFile(backup);

    await tester.pumpWidget(MaterialApp(
      home: ChangeNotifierProvider<BookmarkProvider>.value(
        value: provider,
        child: BackupScreen(fileIO: fileIO),
      ),
    ));
    await tester.pump();

    await tester.tap(find.text('Restore backup'));
    await _settleIsolate(tester);
    await tester.tap(find.text('Replace library'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Typed confirmation gate: Apply stays disabled until the exact word.
    final dialogApply = find.widgetWithText(FilledButton, 'Apply');
    expect((tester.widget<FilledButton>(dialogApply)).onPressed, isNull);
    await tester.enterText(find.byType(TextField), 'RESTORE');
    await tester.pump();
    expect((tester.widget<FilledButton>(dialogApply)).onPressed, isNotNull);
    await tester.tap(dialogApply);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(service.deleted, contains('extOLD'));
    expect(provider.items.containsKey('mihon_12345:/series/one-piece'), isTrue);
    expect(provider.items.containsKey('extOLD'), isFalse);
  });
}
