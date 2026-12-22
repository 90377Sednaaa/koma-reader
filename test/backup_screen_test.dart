import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/backup/backup_screen.dart';
import 'package:koma/services/backup/backup_builder.dart';
import 'package:koma/services/backup/backup_codec.dart';
import 'package:koma/services/backup/backup_file_io.dart';
import 'package:koma/services/backup/backup_model.dart';
import 'package:koma/services/backup/backup_sources.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/widgets/koma_morphing_loader.dart';

const _extSourceId = 'mihon_12345';
const _extSourceKey = '/series/one-piece';

/// Canonical key - exactly what the app stores for this title. The old fixture
/// used the raw `'mihon_12345:/series/one-piece'` form, i.e. the bug itself.
final _extKey = Bookmark.keyFor(
  prefix: keyPrefixForSource(_extSourceId),
  key: _extSourceKey,
);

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

  /// When set, `readBackupFile` parks until the test completes it - the only
  /// way to observe the in-flight restore state without racing the isolate.
  Completer<void>? readGate;

  @override
  Future<String?> pickBackupPath() async => pickPath;

  @override
  Future<String?> pickBackupDirectory() async => pickDirectory;

  // Real file IO never runs in widget tests (FakeAsync cannot resume
  // dart:io futures) - the picked file's bytes are injected directly.
  @override
  Future<List<int>?> readBackupFile(String path) async {
    final gate = readGate;
    if (gate != null) await gate.future;
    return pickedBytes;
  }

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
        key: _extKey,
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
          key: _extKey,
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

    expect(provider.items.containsKey(_extKey), isTrue);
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
          key: _extKey,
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
    expect(provider.items.containsKey(_extKey), isTrue);
    expect(provider.items.containsKey('extOLD'), isFalse);
  });

  testWidgets('restore owns the import loader; export stays inert',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final provider = BookmarkProvider(uid: 'u1', store: _RecordingFirestore());
    final backup = buildKomaBackup(BackupBuildInput(
      saved: [
        Bookmark(
          key: _extKey,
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
    final gate = Completer<void>();
    final fileIO = _FakeFileIO()
      ..pickPath = '/fake/koma.tachibk'
      ..pickedBytes = encodeBackupFile(backup)
      ..readGate = gate;

    await tester.pumpWidget(MaterialApp(
      home: ChangeNotifierProvider<BookmarkProvider>.value(
        value: provider,
        child: BackupScreen(fileIO: fileIO),
      ),
    ));
    await tester.pump();

    await tester.tap(find.text('Restore backup'));
    await tester.pump();
    await tester.pump();

    // The restore owns the spinner, and it lives on the Import button.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('backup_restore_button')),
        matching: find.byType(KomaMorphingLoader),
      ),
      findsOneWidget,
    );
    // Regression: the Export button used to spin for every restore and print
    // the restore's status line inside the Export card. Asserted by widget
    // type, not by the new key, so the check also holds against the old code.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('backup_create_button')),
        matching: find.byType(KomaMorphingLoader),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('backup_export_json_button')),
        matching: find.byType(KomaMorphingLoader),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('auto_backup_now_button')),
        matching: find.byType(KomaMorphingLoader),
      ),
      findsNothing,
    );

    // Export is inert rather than silently swallowing the tap, and says why.
    final create = tester.widget<FilledButton>(
      find.byKey(const ValueKey('backup_create_button')),
    );
    expect(create.onPressed, isNull);
    // Export and Automatic local backups both explain themselves.
    expect(
      find.textContaining('Available when the current task finishes'),
      findsNWidgets(2),
    );
    // Nothing from the restore has leaked into the Export card.
    expect(find.textContaining('Matching titles'), findsNothing);

    gate.complete();
    await _settleIsolate(tester);

    // Decode finished: the loader is released and the preview sheet is up.
    expect(find.byKey(const ValueKey('backup_restore_loader')), findsNothing);
    expect(find.textContaining('1 titles'), findsWidgets);

    Navigator.of(tester.element(find.textContaining('1 titles').first)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets(
      'preview shows scope banner, grouped missing extensions, and selective chips',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final provider = BookmarkProvider(uid: 'u1', store: _RecordingFirestore());
    final rawMihon = gzipBackup(encodeMihonBackup(
      MihonBackup(
        manga: [
          MihonBackupManga(source: 1001, url: '/a', title: 'Alpha'),
          MihonBackupManga(source: 1001, url: '/b', title: 'Beta'),
        ],
        sources: [
          MihonBackupSource(sourceId: 1001, name: 'MangaDex'),
        ],
      ),
      komaPayloadJson: '',
    ));
    final fileIO = _FakeFileIO()
      ..pickPath = '/fake/mihon.tachibk'
      ..pickedBytes = rawMihon;

    await tester.pumpWidget(MaterialApp(
      home: ChangeNotifierProvider<BookmarkProvider>.value(
        value: provider,
        child: BackupScreen(fileIO: fileIO),
      ),
    ));
    await tester.pump();

    // Export selective chips are rendered.
    expect(find.byKey(const ValueKey('backup_export_selection')), findsOneWidget);

    await tester.tap(find.text('Restore backup'));
    await _settleIsolate(tester);

    // Scope banner and grouped missing extension row appear in preview.
    expect(find.byKey(const ValueKey('backup_scope_banner')), findsOneWidget);
    expect(find.textContaining('Mihon backup:'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('backup_missing_sources_group')),
      findsOneWidget,
    );
    expect(find.text('MangaDex · 2 titles'), findsOneWidget);
    expect(find.text('Include in restore'), findsOneWidget);

    Navigator.of(tester.element(find.text('MangaDex · 2 titles'))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets(
    'export checklist uses checkboxes (not FilterChips) and auto-backup uses segmented controls',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final provider = BookmarkProvider(uid: 'u1', store: _RecordingFirestore());

      await tester.pumpWidget(MaterialApp(
        home: ChangeNotifierProvider<BookmarkProvider>.value(
          value: provider,
          child: BackupScreen(fileIO: _FakeFileIO()),
        ),
      ));
      await tester.pump();

      expect(find.byType(FilterChip), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('backup_export_selection')),
          matching: find.byType(Checkbox),
        ),
        findsNWidgets(4),
      );
      expect(find.text('Frequency'), findsOneWidget);
      expect(find.text('Format'), findsOneWidget);
      expect(find.byKey(const ValueKey('auto_backup_format_tachibk')), findsOneWidget);
      expect(find.byKey(const ValueKey('auto_backup_format_json')), findsOneWidget);
    },
  );
}
