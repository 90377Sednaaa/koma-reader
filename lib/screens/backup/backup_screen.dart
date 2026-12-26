// lib/screens/backup/backup_screen.dart
//
// Backup & restore destination. Export builds a Mihon-compatible .tachibk
// through the pure backup builder and hands the bytes to the platform save
// dialog plus the share sheet; import picks a file, decodes it through the
// codec, previews the pure restorer's plan (counts, skipped titles, schema
// notice), and applies it through the provider/store restore paths. Merge
// is the default; Replace wipes the library tier first behind a typed
// RESTORE confirmation. Visual shell mirrors the stats screen: plain themed
// AppBar + scroll column, every block carrying its own 20dp horizontal
// inset from the scroll padding.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/bookmark.dart';
import '../../models/reader_mode.dart';
import '../../providers/catalog_provider.dart';
import '../../models/stub_source.dart';
import '../../services/chapter_store.dart';
import '../../services/koma_database.dart';
import '../../services/stub_source_store.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/koma_morphing_loader.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/tracker_provider.dart';
import '../../providers/updates_provider.dart';
import '../../services/backup/auto_backup_service.dart';
import '../../services/backup/backup_builder.dart';
import '../../services/backup/backup_codec.dart';
import '../../services/backup/backup_file_io.dart';
import '../../services/backup/backup_model.dart';
import '../../services/backup/backup_restorer.dart';
import '../../services/manga_preferences.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../services/mihon/mihon_preferences.dart';
import '../../services/muted_updates_store.dart';
import '../../services/read_event_store.dart';
import '../../services/reader_prefs_store.dart';
import '../../services/update_known_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../tracker/tracker_models.dart';
import '../../widgets/downloaded_manga_sheet.dart';
import '../library/library_pipeline.dart';

/// Offloads gzip/protobuf decode, Koma JSON parse, and initial merge planning
/// into one background isolate so large backups never hitch the UI thread.
/// Kept top-level so the isolate closure never captures `State` / `BuildContext`.
Future<({MihonBackup mihon, KomaBackup? koma, RestorePlan mergePlan})>
    _decodeAndPlanBackupAsync({
  required List<int> bytes,
  required Map<String, Bookmark> currentSaved,
  required Map<String, Bookmark> currentLocal,
  required bool currentMangaPrefsAreDefault,
  required Set<String> installedSourceIds,
}) =>
        Isolate.run(() {
          final decoded = decodeBackupBytes(bytes);
          KomaBackup? koma;
          if (decoded.komaPayloadJson != null) {
            try {
              koma = komaPayloadFromJson(decoded.komaPayloadJson!);
            } catch (_) {
              koma = null; // Corrupt payload degrades to a Mihon-only import.
            }
          }
          final mergePlan = planRestore(RestoreInput(
            koma: koma,
            mihon: decoded.mihon,
            currentSaved: currentSaved,
            currentLocal: currentLocal,
            currentMangaPrefsAreDefault: currentMangaPrefsAreDefault,
            replace: false,
            appSupportsSchemaVersion: kKomaBackupSchemaVersion,
            installedSourceIds: installedSourceIds,
          ));
          return (mihon: decoded.mihon, koma: koma, mergePlan: mergePlan);
        });

/// The single long-running operation that currently owns this screen's
/// loader. The screen has one file picker and one apply pipeline, so a second
/// operation is refused rather than queued - but every operation reports into
/// its OWN card, so a restore never spins the export button.
enum _BackupOp {
  none,
  creatingTachibk,
  creatingJson,
  restoring,
  autoBackup,
  pickingFolder,
}

/// How a status line should read. Colour is derived from the tone, never from
/// the message text, so a failure can never render as a cheerful success.
enum _NoticeTone { info, success, warning, error }

@immutable
class _Notice {
  const _Notice(this.text, [this.tone = _NoticeTone.info]);

  final String text;
  final _NoticeTone tone;
}

class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key, this.fileIO, this.autoBackup, this.chapterStore, this.stubSources});

  /// Injectable file seam (tests fake it; production talks to file_picker).
  final BackupFileIO? fileIO;

  /// Injectable automatic local backup service.
  final AutoBackupService? autoBackup;

  /// Injectable per-chapter store; tests hand in one backed by real SQLite.
  final ChapterStore? chapterStore;

  /// Injectable stub-source registry (tests seed it with mock prefs).
  final StubSourceStore? stubSources;

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  BackupFileIO _fileIO = const BackupFileIO();
  late AutoBackupService _autoBackup;
  late ChapterStore _chapters;
  late StubSourceStore _stubSources;
  ReaderPrefsStore _readerPrefs = ReaderPrefsStore();
  UpdateKnownStore _known = UpdateKnownStore();
  MangaPreferencesStore _mangaPrefs = MangaPreferencesStore();
  ReadEventStore? _ownEvents;

  /// Exactly one operation owns the loader at a time; each surface keeps its
  /// own last notice so an export result never bleeds into the import card.
  _BackupOp _activeOp = _BackupOp.none;
  _Notice? _exportNotice;
  _Notice? _importNotice;
  _Notice? _autoNotice;

  bool _autoEnabled = true;
  int _autoIntervalHours = AutoBackupService.defaultIntervalHours;
  AutoBackupFormat _autoFormat = AutoBackupFormat.tachibk;
  String? _customBackupDir;
  List<LocalAutoBackupFile> _localSnapshots = const [];
  BackupSelection _exportSelection = const BackupSelection();

  bool get _isBusy => _activeOp != _BackupOp.none;
  bool get _creatingTachibk => _activeOp == _BackupOp.creatingTachibk;
  bool get _creatingJson => _activeOp == _BackupOp.creatingJson;

  /// A surface is blocked when another surface owns the loader. Blocked
  /// controls stay visible but inert, and say why.
  bool get _exportBlocked =>
      _isBusy && !_creatingTachibk && !_creatingJson;
  bool get _importBlocked => _isBusy && _activeOp != _BackupOp.restoring;
  bool get _autoBlocked =>
      _isBusy &&
      _activeOp != _BackupOp.autoBackup &&
      _activeOp != _BackupOp.pickingFolder;

  @override
  void initState() {
    super.initState();
    _fileIO = widget.fileIO ?? const BackupFileIO();
    _autoBackup = widget.autoBackup ?? AutoBackupService.instance;
    _chapters = widget.chapterStore ?? ChapterStore();
    _stubSources = widget.stubSources ?? StubSourceStore();
    _readerPrefs = ReaderPrefsStore()..load();
    _known = UpdateKnownStore()..load();
    _mangaPrefs = MangaPreferencesStore()..load();
    unawaited(_loadAutoBackupState());
  }

  Future<void> _loadAutoBackupState() async {
    try {
      final enabled = await _autoBackup.isEnabled();
      final hours = await _autoBackup.intervalHours();
      final format = await _autoBackup.format();
      final customDir = await _autoBackup.customDirectory();
      final files = await _autoBackup.listBackups();
      if (!mounted) return;
      setState(() {
        _autoEnabled = enabled;
        _autoIntervalHours = hours;
        _autoFormat = format;
        _customBackupDir = customDir;
        _localSnapshots = files;
      });
    } catch (_) {}
  }

  Future<void> _pickBackupFolder() async {
    if (_isBusy) return;
    setState(() {
      _activeOp = _BackupOp.pickingFolder;
      _autoNotice = null;
    });
    try {
      final picked = await _fileIO.pickBackupDirectory();
      if (picked == null || picked.trim().isEmpty) return;
      await _autoBackup.setCustomDirectory(picked);
      final files = await _autoBackup.listBackups();
      if (!mounted) return;
      setState(() {
        _customBackupDir = picked;
        _localSnapshots = files;
        _autoNotice = const _Notice(
          'Auto-backup folder updated',
          _NoticeTone.success,
        );
      });
    } catch (e) {
      if (mounted) {
        setState(() => _autoNotice =
            _Notice('Could not select folder: $e', _NoticeTone.error));
      }
    } finally {
      if (mounted) setState(() => _activeOp = _BackupOp.none);
    }
  }

  Future<void> _resetBackupFolder() async {
    if (_isBusy) return;
    setState(() {
      _activeOp = _BackupOp.pickingFolder;
      _autoNotice = null;
    });
    try {
      await _autoBackup.setCustomDirectory(null);
      final files = await _autoBackup.listBackups();
      if (!mounted) return;
      setState(() {
        _customBackupDir = null;
        _localSnapshots = files;
        _autoNotice = const _Notice(
          'Using default app backup folder',
          _NoticeTone.success,
        );
      });
    } catch (e) {
      if (mounted) {
        setState(() => _autoNotice =
            _Notice('Could not reset folder: $e', _NoticeTone.error));
      }
    } finally {
      if (mounted) setState(() => _activeOp = _BackupOp.none);
    }
  }

  Future<BackupBuildInput> _collectBackupInput({
    BackupSelection selection = const BackupSelection(),
  }) async {
    final bookmarks = context.read<BookmarkProvider>();
    final saved = bookmarks.all;
    final local = selection.includeLocalProgress
        ? bookmarks.localEntriesForStats
        : const <Bookmark>[];
    final readingEvents = selection.includeHistory
        ? (bookmarks.readEvents?.entries ?? const <ReadEventEntry>[])
        : const <ReadEventEntry>[];
    final trackerMappings = selection.includeTrackers
        ? _trackerMappingsOf(bookmarks.items.keys)
        : const <BackupTrackerMapping>[];

    await _readerPrefs.load();
    await _known.load();
    final modes = <String, String>{
      for (final entry in _readerPrefs.allOverrides().entries)
        entry.key: entry.value.name,
    };
    final baselines = <String, int>{
      for (final key in bookmarks.items.keys)
        if (_known.get(key) case final int value) key: value,
    };
    final prefs = await SharedPreferences.getInstance();
    final memoStore = MihonExtensionService.instance.memoStore;
    await memoStore.load();
    final extensionRepos =
        prefs.getStringList(MihonPreferences.reposPrefKey) ?? const <String>[];
    final extSvc = MihonExtensionService.instance;
    final extensionSettings = <String, dynamic>{
      if (extSvc.disabledSources.isNotEmpty)
        'disabledSources': extSvc.disabledSources.toList(),
      if (extSvc.incognitoExtensions.isNotEmpty)
        'incognitoExtensions': extSvc.incognitoExtensions.toList(),
      if (extSvc.excludedFromGlobalSearch.isNotEmpty)
        'excludedFromGlobalSearch': extSvc.excludedFromGlobalSearch.toList(),
      if (extSvc.enabledLanguages.isNotEmpty)
        'enabledLanguages': extSvc.enabledLanguages.toList(),
      if (extSvc.installed.isNotEmpty)
        'installedExtensions': [
          for (final e in extSvc.installed)
            {
              'pkg': e.pkg,
              'name': e.displayName,
              'versionCode': e.versionCode,
              if (extSvc.pinnedRepoOriginFor(e.pkg) != null)
                'pinnedRepoOrigin': extSvc.pinnedRepoOriginFor(e.pkg),
            },
        ],
    };
    final mutedUpdates =
        prefs.getStringList(MutedUpdatesStore.storageKey) ?? const <String>[];
    final displayPrefs = await LibraryDisplayPrefs.load();

    return BackupBuildInput(
      saved: saved,
      local: local,
      readerSeriesModes: modes,
      defaultReaderMode: prefs.getString('reader_mode') ?? '',
      readingEvents: readingEvents,
      mangaPreferencesJson: prefs.getString('manga_preferences') ?? '',
      updateBaselines: baselines,
      trackerMappings: trackerMappings,
      mihonMemo: memoStore.exportAll(),
      extensionRepos: extensionRepos,
      extensionSettings: extensionSettings,
      mutedUpdates: mutedUpdates,
      libraryDisplayPrefs: displayPrefs.toMap(),
      chaptersByKey: await _chapters.forBookmarks(saved.map((b) => b.key)),
      sourcePreferences: selection.includeSourcePrefs
          ? await _collectSourcePreferences()
          : const {},
      appVersion: 'koma',
    );
  }

  /// Reads every installed extension's settings, `sourceId -> {key: value}`.
  ///
  /// Mihon keeps these in `SharedPreferences("source_<id>")`, outside the
  /// `.tachibk` format, so a plain Mihon backup never carried them - which is
  /// why a restore used to drop every per-extension setting silently.
  ///
  /// One channel call per source (each builds a PreferenceScreen natively), so
  /// this is the slowest part of an export. A source that throws is skipped:
  /// one broken extension must not fail the whole backup.
  Future<Map<String, Map<String, Object?>>> _collectSourcePreferences() async {
    final CatalogProvider catalog;
    try {
      catalog = context.read<CatalogProvider>();
    } catch (_) {
      return const {};
    }
    final service = MihonExtensionService.instance;
    final out = <String, Map<String, Object?>>{};
    for (final source in catalog.sources) {
      if (!source.id.startsWith('mihon_')) continue;
      try {
        final defs = await service.getSourcePreferences(source.id);
        final values = <String, Object?>{};
        for (final pref in defs) {
          final key = pref['key'];
          if (key is! String || key.isEmpty) continue;
          final value = sourcePreferenceValue(pref);
          if (value == null) continue;
          values[key] = value;
        }
        if (values.isNotEmpty) out[source.id] = values;
      } catch (_) {
        continue;
      }
    }
    return out;
  }

  /// Pushes restored settings back into each installed extension.
  ///
  /// Best-effort and per key: the native setter also fires the extension's own
  /// `onPreferenceChangeListener`, so an extension that re-authenticates on a
  /// setting change still behaves correctly. Sources that are not installed
  /// (stubs) cannot accept writes and are skipped.
  Future<void> _applySourcePreferences(
    Map<String, Map<String, Object?>> preferences,
  ) async {
    if (preferences.isEmpty) return;
    final Set<String> installed;
    try {
      installed = {
        for (final s in context.read<CatalogProvider>().sources) s.id,
      };
    } catch (_) {
      return;
    }
    final service = MihonExtensionService.instance;
    for (final entry in preferences.entries) {
      if (!installed.contains(entry.key)) continue;
      for (final pref in entry.value.entries) {
        try {
          await service.setSourcePreference(entry.key, pref.key, pref.value);
        } catch (_) {
          // A rejected value must not abort the rest of the restore.
        }
      }
    }
  }

  Future<void> _createBackup({bool jsonFormat = false}) async {
    if (_isBusy) return;
    setState(() {
      _activeOp =
          jsonFormat ? _BackupOp.creatingJson : _BackupOp.creatingTachibk;
      _exportNotice = null;
    });
    try {
      final input = await _collectBackupInput(selection: _exportSelection);
      final backup = buildKomaBackup(input);
      final bytes = jsonFormat
          ? await encodeJsonBackupBytesAsync(backup)
          : await encodeBackupFileAsync(
              backup,
              chaptersByKey: input.chaptersByKey,
            );
      final stamp = DateTime.now();
      String two(int n) => n.toString().padLeft(2, '0');
      final ext = jsonFormat ? 'json' : 'tachibk';
      final fileName =
          'koma-backup-${stamp.year}${two(stamp.month)}${two(stamp.day)}-'
          '${two(stamp.hour)}${two(stamp.minute)}.$ext';
      final savedTo = await _fileIO.saveToDevice(fileName, bytes);

      // The artifact exists - the export itself is done, so the status
      // lands here and the share sheet follows as a post-step.
      if (mounted) {
        setState(() => _exportNotice = _Notice(
              savedTo == null ? 'Backup created and shared' : 'Backup created',
              _NoticeTone.success,
            ));
      }
      unawaited(_shareBackup(fileName, bytes));
    } catch (e) {
      if (mounted) {
        setState(() =>
            _exportNotice = _Notice('Backup failed: $e', _NoticeTone.error));
      }
    } finally {
      if (mounted) setState(() => _activeOp = _BackupOp.none);
    }
  }

  Future<void> _runLocalAutoBackupNow() async {
    if (_isBusy) return;
    setState(() {
      _activeOp = _BackupOp.autoBackup;
      _autoNotice = null;
    });
    try {
      final file = await _autoBackup.runIfDue(
        buildInput: _collectBackupInput,
        force: true,
      );
      await _loadAutoBackupState();
      if (mounted && file != null) {
        setState(() => _autoNotice = _Notice(
              'Saved local snapshot: ${file.fileName}',
              _NoticeTone.success,
            ));
      }
    } catch (e) {
      if (mounted) {
        setState(() =>
            _autoNotice = _Notice('Auto-backup failed: $e', _NoticeTone.error));
      }
    } finally {
      if (mounted) setState(() => _activeOp = _BackupOp.none);
    }
  }

  /// The share sheet is the mobile export path (the platform save dialog
  /// above is the desktop one). Fire-and-forget with its own guard so a
  /// missing platform channel (tests, or a device without a share target)
  /// can never fail or stall the export itself.
  Future<void> _shareBackup(String fileName, List<int> bytes) async {
    try {
      final dir = await getTemporaryDirectory();
      final tmp = File('${dir.path}/$fileName');
      await tmp.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(files: [XFile(tmp.path)], text: 'Koma library backup'),
      );
      Future.delayed(const Duration(seconds: 30), () async {
        try {
          if (await tmp.exists()) await tmp.delete();
        } catch (_) {}
      });
    } catch (_) {
      // Share unavailable: the saved artifact already stands on its own.
    }
  }

  /// TrackerProvider is optional on this screen (its harnesses and the
  /// tracking-off build both omit it): a missing provider means no
  /// mappings travel into the payload, never a failed export.
  List<BackupTrackerMapping> _trackerMappingsOf(Iterable<String> keys) {
    try {
      final tracker = Provider.of<TrackerProvider>(context, listen: false);
      return [
        for (final key in keys)
          for (final mapping in tracker.mappingsForBookmark(key))
            BackupTrackerMapping(
              bookmarkKey: key,
              tracker: mapping.tracker,
              remoteId: mapping.trackerMangaId,
              remoteEntryId: mapping.remoteEntryId,
            ),
      ];
    } on ProviderNotFoundException {
      return const [];
    }
  }

  // ---- Restore (import) ----

  /// Pick -> decode -> preview -> confirm -> apply. Every decode failure
  /// surfaces as a friendly status line, never a stack trace.
  Future<void> _restoreBackup() async {
    if (_isBusy) return;
    final path = await _fileIO.pickBackupPath();
    if (path == null || !mounted) return;
    await _restoreFromPath(path);
  }

  Future<void> _restoreSnapshotFile(LocalAutoBackupFile snap) async {
    if (_isBusy) return;
    setState(() {
      _activeOp = _BackupOp.restoring;
      _importNotice = null;
    });
    try {
      final bytes = await File(snap.path).readAsBytes();
      await _restoreFromBytes(bytes);
    } catch (e) {
      if (mounted) {
        setState(() => _importNotice =
            _Notice('Restore failed: $e', _NoticeTone.error));
      }
    } finally {
      if (mounted) setState(() => _activeOp = _BackupOp.none);
    }
  }

  Future<void> _restoreFromPath(String path) async {
    if (_isBusy) return;
    setState(() {
      _activeOp = _BackupOp.restoring;
      _importNotice = null;
    });
    try {
      final bytes = await _fileIO.readBackupFile(path);
      if (bytes == null) {
        if (mounted) {
          setState(() => _importNotice = const _Notice(
                'Backup file is too large (over 100 MB) or unreadable',
                _NoticeTone.error,
              ));
        }
        return;
      }
      await _restoreFromBytes(bytes);
    } finally {
      if (mounted) setState(() => _activeOp = _BackupOp.none);
    }
  }

  Future<void> _restoreFromBytes(List<int> bytes) async {
    try {
      final bookmarks = context.read<BookmarkProvider>();
      Set<String> installedSourceIds = const {};
      try {
        installedSourceIds =
            context.read<CatalogProvider>().sources.map((s) => s.id).toSet();
      } catch (_) {
        // CatalogProvider may not be mounted in isolated widget tests.
      }

      // Decode gzip/protobuf, parse Koma JSON, AND compute the initial merge
      // plan in a single top-level background isolate (never captures `this`).
      final parsed = await _decodeAndPlanBackupAsync(
        bytes: bytes,
        currentSaved: Map<String, Bookmark>.of(bookmarks.items),
        currentLocal: {
          for (final b in bookmarks.localEntriesForStats) b.key: b,
        },
        currentMangaPrefsAreDefault: _mangaPrefs.isDefault,
        installedSourceIds: installedSourceIds,
      );
      _assertPlanCounts(parsed.mergePlan);
      if (!mounted) return;

      // A restore never drops a title for a missing extension: it keeps a stub
      // (see RestorePlan.stubSources) and the library annotates it. Matching a
      // title to a different source is a deliberate, on-demand action from the
      // detail screen, never something a restore does silently.
      // The preview sheet is interactive: hand the loader back before it
      // opens, then take it again for the apply pass.
      setState(() => _activeOp = _BackupOp.none);
      final choice = await _previewAndConfirm(
        parsed.koma,
        parsed.mihon,
        initialMergePlan: parsed.mergePlan,
      );
      if (choice == null || !mounted) return;
      setState(() => _activeOp = _BackupOp.restoring);
      await _applyPlan(choice.plan, selection: choice.selection);
      if (mounted) {
        await _showRestoreSummaryDialog(choice.plan);
      }
    } on BackupFormatException {
      if (mounted) {
        setState(() =>
            _importNotice = const _Notice('Not a valid backup file', _NoticeTone.error));
      }
    } catch (e) {
      if (mounted) {
        setState(() =>
            _importNotice = _Notice('Restore failed: $e', _NoticeTone.error));
      }
    } finally {
      if (mounted) setState(() => _activeOp = _BackupOp.none);
    }
  }

  RestoreInput _buildRestoreInput(
    KomaBackup? koma,
    MihonBackup mihon, {
    required bool replace,
  }) {
    final bookmarks = context.read<BookmarkProvider>();
    Set<String> installedSourceIds = const {};
    try {
      installedSourceIds =
          context.read<CatalogProvider>().sources.map((s) => s.id).toSet();
    } catch (_) {
      // CatalogProvider may not be mounted in isolated widget tests.
    }
    return RestoreInput(
      koma: koma,
      mihon: mihon,
      currentSaved: Map.of(bookmarks.items),
      currentLocal: {
        for (final b in bookmarks.localEntriesForStats) b.key: b,
      },
      currentMangaPrefsAreDefault: _mangaPrefs.isDefault,
      replace: replace,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
      installedSourceIds: installedSourceIds,
    );
  }

  void _assertPlanCounts(RestorePlan plan) {
    // Every planned write is counted exactly once by planRestore. There is no
    // post-processing step that appends or re-counts rows, which is what used
    // to let added + merged exceed the number of writes.
    assert(
      plan.addedCount + plan.mergedCount == plan.savedWrites.length,
      'restore counts must match the writes: '
      '${plan.addedCount} added + ${plan.mergedCount} merged '
      '!= ${plan.savedWrites.length} writes',
    );
  }

  /// Synchronous fallback used when lazily switching to Replace mode once in
  /// the preview sheet (cached immediately so subsequent chip taps are O(1)).
  RestorePlan _planFor(
    KomaBackup? koma,
    MihonBackup mihon, {
    required bool replace,
  }) {
    final plan = planRestore(_buildRestoreInput(koma, mihon, replace: replace));
    _assertPlanCounts(plan);
    return plan;
  }

  /// Shows the merge-plan preview and returns null (cancel), or the chosen
  /// plan + selective tier flags (after the typed confirmation for replace).
  Future<({RestorePlan plan, BackupSelection selection})?> _previewAndConfirm(
    KomaBackup? koma,
    MihonBackup mihon, {
    required RestorePlan initialMergePlan,
  }) {
    return showKomaGlassSheet<({RestorePlan plan, BackupSelection selection})>(
      context: context,
      title: 'Restore backup',
      isScrollControlled: true,
      maxHeightFactor: 0.90,
      builder: (sheetContext) {
        var replace = false;
        var selection = const BackupSelection();
        RestorePlan? cachedReplacePlan;
        final cachedMergeMissing = groupedMissingSources(initialMergePlan);
        List<GroupedMissingSource>? cachedReplaceMissing;
        return StatefulBuilder(
          builder: (sheetContext2, setSheet) {
            final colors = sheetContext2.komaColors;
            final plan = replace
                ? (cachedReplacePlan ??= _planFor(koma, mihon, replace: true))
                : initialMergePlan;
            final missingGroups = replace
                ? (cachedReplaceMissing ??= groupedMissingSources(plan))
                : cachedMergeMissing;
            final hasKomaPayload = koma != null && !plan.schemaSkipped;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                  Text(
                    '${plan.savedWrites.length} titles - '
                    '${plan.addedCount} new, ${plan.mergedCount} merged'
                    '${plan.skippedCount > 0 ? ', ${plan.skippedCount} skipped' : ''}',
                    style: sheetContext2.komaText.bodySmallStrong,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${plan.categoriesSeen.length} categories - '
                    '${selection.includeTrackers ? plan.trackerMappings.length : 0} tracked titles',
                    style: sheetContext2.komaText.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  // Scope banner: plain statement of what crosses the boundary
                  // before the user commits.
                  Container(
                    key: const ValueKey('backup_scope_banner'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.surfaceHigh,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: sheetContext2.komaHairline(const Color(0x1AFFFFFF)),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              size: 15,
                              color: colors.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                hasKomaPayload
                                    ? 'Koma backup: restores library, per-chapter progress, categories, and selected tiers below.'
                                    : 'Mihon backup: restores library, chapters, categories, history, and tracker links. Koma-only display preferences stay unchanged.',
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.35,
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (plan.sourcePreferences.isNotEmpty &&
                            !replace &&
                            selection.includeSourcePrefs) ...[
                          const SizedBox(height: 6),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.tune_rounded,
                                size: 15,
                                color: AppColors.warning,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Extension settings overwrite existing values even in Merge mode.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    height: 1.35,
                                    color: colors.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('Merge'),
                        selected: !replace,
                        showCheckmark: false,
                        onSelected: (_) => setSheet(() => replace = false),
                      ),
                      ChoiceChip(
                        label: const Text('Replace library'),
                        selected: replace,
                        showCheckmark: false,
                        selectedColor: AppColors.danger,
                        side: replace
                            ? const BorderSide(color: AppColors.danger)
                            : null,
                        labelStyle: TextStyle(
                          color: replace ? Colors.white : colors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                        onSelected: (_) => setSheet(() => replace = true),
                      ),
                    ],
                  ),
                  if (replace) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Replace deletes every saved title and local reading '
                      'position on this device first, then restores the '
                      'file. Downloads are kept.',
                      style: sheetContext2.komaText.bodySmall,
                    ),
                  ],
                  if (missingGroups.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      key: const ValueKey('backup_missing_sources_group'),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colors.surfaceHigh,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: sheetContext2.komaHairline(const Color(0x1AFFFFFF)),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.extension_off_rounded,
                                size: 15,
                                color: AppColors.warning,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${missingGroups.length} missing ${missingGroups.length == 1 ? 'extension' : 'extensions'}',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: colors.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          for (final group in missingGroups.take(6))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 2),
                              child: Text(
                                '${group.name} · ${group.titleCount} ${group.titleCount == 1 ? 'title' : 'titles'}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                          if (missingGroups.length > 6)
                            Text(
                              '+${missingGroups.length - 6} more extensions',
                              style: sheetContext2.komaText.meta,
                            ),
                          const SizedBox(height: 4),
                          Text(
                            'Titles still restore and can be matched to another source later.',
                            style: sheetContext2.komaText.meta,
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (plan.schemaSkipped) ...[
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.warning_amber_rounded,
                          size: 15,
                          color: AppColors.warning,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'This backup is from a newer Koma - only the '
                            'Mihon-compatible part restores.',
                            style: sheetContext2.komaText.bodySmallStrong,
                          ),
                        ),
                      ],
                    ),
                  ],
                  for (final line in plan.skippedSample) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Skipped: $line',
                      style: sheetContext2.komaText.meta,
                    ),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    'Include in restore',
                    style: sheetContext2.komaText.meta,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      FilterChip(
                        label: const Text('Local progress'),
                        selected: selection.includeLocalProgress,
                        onSelected: (v) => setSheet(() => selection =
                            selection.copyWith(includeLocalProgress: v)),
                      ),
                      FilterChip(
                        label: const Text('History'),
                        selected: selection.includeHistory,
                        onSelected: (v) => setSheet(() =>
                            selection = selection.copyWith(includeHistory: v)),
                      ),
                      FilterChip(
                        label: const Text('Trackers'),
                        selected: selection.includeTrackers,
                        onSelected: (v) => setSheet(() =>
                            selection = selection.copyWith(includeTrackers: v)),
                      ),
                      FilterChip(
                        label: const Text('Extension settings'),
                        selected: selection.includeSourcePrefs,
                        onSelected: (v) => setSheet(() => selection =
                            selection.copyWith(includeSourcePrefs: v)),
                      ),
                    ],
                  ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: FilledButton(
                    style: replace
                        ? FilledButton.styleFrom(
                            backgroundColor: AppColors.danger,
                            foregroundColor: Colors.white,
                          )
                        : null,
                    onPressed: () => Navigator.pop(
                      sheetContext2,
                      (plan: plan, selection: selection),
                    ),
                    child: const Text('Apply'),
                  ),
                ),
              ],
            );
          },
        );
      },
    ).then((choice) async {
      if (choice == null) return null;
      if (!choice.plan.wipeFirst) return choice;
      final confirmed = await _typedReplaceConfirm();
      return confirmed ? choice : null;
    });
  }

  /// Replace-mode gate: Apply stays disabled until the literal word RESTORE
  /// is typed. Declining cancels the whole restore.
  Future<bool> _typedReplaceConfirm() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => const _TypedReplaceDialog(),
    );
    return result == true;
  }

  /// Applies the plan through the provider and the device-local stores.
  /// Wipe strictly precedes the writes; the accepted residual race is a
  /// single in-flight write re-landing after the batch delete.
  Future<void> _applyPlan(
    RestorePlan plan, {
    BackupSelection selection = const BackupSelection(),
  }) async {
    final bookmarks = context.read<BookmarkProvider>();
    UpdatesProvider? updates;
    try {
      updates = Provider.of<UpdatesProvider>(context, listen: false);
    } on ProviderNotFoundException {
      // No updates provider on this harness.
    }
    TrackerProvider? tracker;
    try {
      tracker = Provider.of<TrackerProvider>(context, listen: false);
    } on ProviderNotFoundException {
      // No tracker on this build/harness.
    }
    final ReadEventStore events;
    if (bookmarks.readEvents != null) {
      events = bookmarks.readEvents!;
    } else {
      events = _ownEvents ??= ReadEventStore();
      await events.load();
    }
    if (plan.wipeFirst) {
      final savedSnapshot = bookmarks.items.values.toList(growable: false);
      try {
        await KomaDatabase.instance.runInTransaction(() async {
          await bookmarks.wipeLibraryForRestore();
          // Chapters hang off bookmark keys, so a replace has to clear them too -
          // otherwise rows for titles that no longer exist linger in the table.
          await _chapters.deleteAll();
          await events.clear();
          await bookmarks.restoreBookmarks(plan.savedWrites);
          await _chapters.upsertAll(plan.chapters);
          if (selection.includeHistory) {
            await events.recordAll([
              for (final event in plan.readingEvents)
                ReadEventEntry(
                  timestamp: event.timestamp,
                  bookmarkKey: event.bookmarkKey,
                  chapterId: event.chapterId,
                ),
            ]);
          }
        });
      } catch (_) {
        // SQLite rolled back cleanly; re-sync the in-memory bookmark mirror
        // without wiping any SharedPreferences stores.
        await bookmarks.restoreBookmarks(savedSnapshot);
        rethrow;
      }
      // Only wipe SharedPreferences-backed stores AFTER the SQLite restore
      // transaction has committed.
      await _readerPrefs.clearAll();
      await _known.clearAll();
      await _stubSources.clear();
      await MihonExtensionService.instance.memoStore.clear();
      await tracker?.clearMappings();
    } else {
      await bookmarks.restoreBookmarks(plan.savedWrites);
      if (plan.obsoleteKeys.isNotEmpty) {
        await bookmarks.deleteKeysForRestore(plan.obsoleteKeys);
      }
      // Per-chapter tier: written after the bookmarks so a chapter row can never
      // reference a title that is not in the library yet.
      await _chapters.upsertAll(plan.chapters);
      // Same reason: the log is one JSON blob, so a per-event record re-encoded
      // it once per row.
      if (selection.includeHistory) {
        await events.recordAll([
          for (final event in plan.readingEvents)
            ReadEventEntry(
              timestamp: event.timestamp,
              bookmarkKey: event.bookmarkKey,
              chapterId: event.chapterId,
            ),
        ]);
      }
    }
    if (plan.categoriesSeen.isNotEmpty || plan.wipeFirst) {
      await bookmarks.restoreCategories(
        plan.categoriesSeen,
        replace: plan.wipeFirst,
      );
    }
    // Remember which extensions the restored titles need, so the library can
    // name them instead of showing a raw `mihon_8123456`.
    if (plan.stubSources.isNotEmpty) {
      await _stubSources.recordAll([
        for (final source in plan.stubSources)
          StubSource(
            sourceId: 'mihon_${source.sourceId}',
            name: source.name,
          ),
      ]);
    }
    if (selection.includeLocalProgress) {
      await bookmarks.restoreLocalRows(plan.localWrites);
    }
    // One write for every override: persisting per title rewrote the whole
    // JSON map once per row.
    final modes = <String, ReaderMode>{};
    for (final entry in plan.readerSeriesModes.entries) {
      final mode = _modeNamed(entry.value);
      if (mode != null) modes[entry.key] = mode;
    }
    await _readerPrefs.setModes(modes);
    if (plan.defaultReaderMode.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('reader_mode', plan.defaultReaderMode);
    }
    if (plan.mangaPreferencesJson != null) {
      await _mangaPrefs.replaceFromJson(plan.mangaPreferencesJson!);
    }
    // putAll is monotonic by design: restoring an older backup must never
    // lower a baseline and re-announce chapters the user already saw.
    await _known.putAll(plan.updateBaselines);
    // Extension memo state rides the backup too: seeded entries overwrite
    // same keys (a restore is the device's canonical state) and persist
    // best-effort through the store.
    if (plan.mihonMemo.isNotEmpty) {
      final memoStore = MihonExtensionService.instance.memoStore;
      await memoStore.load();
      memoStore.seedAll(plan.mihonMemo);
    }
    if (selection.includeSourcePrefs) {
      await _applySourcePreferences(plan.sourcePreferences);
    }
    if (plan.extensionRepos.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      final existing =
          prefs.getStringList(MihonPreferences.reposPrefKey) ?? const <String>[];
      final merged = plan.wipeFirst
          ? plan.extensionRepos.toSet().toList()
          : <String>{...existing, ...plan.extensionRepos}.toList();
      await prefs.setStringList(MihonPreferences.reposPrefKey, merged);
      await MihonExtensionService.instance.reloadRepositories();
    }
    if (plan.extensionSettings.isNotEmpty) {
      await _applyExtensionSettings(plan.extensionSettings, replace: plan.wipeFirst);
    }
    if (plan.mutedUpdates.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      final existing =
          prefs.getStringList(MutedUpdatesStore.storageKey) ?? const <String>[];
      final merged = plan.wipeFirst
          ? plan.mutedUpdates.toSet().toList()
          : <String>{...existing, ...plan.mutedUpdates}.toList();
      await prefs.setStringList(MutedUpdatesStore.storageKey, merged);
      await updates?.reloadFromDisk();
    }
    if (plan.libraryDisplayPrefs.isNotEmpty) {
      final restoredPrefs =
          LibraryDisplayPrefs.fromMap(plan.libraryDisplayPrefs);
      await restoredPrefs.save();
    }
    if (selection.includeTrackers) {
      await _restoreTrackerMappings(plan, tracker);
    }
    if (!mounted) return;
    setState(() => _importNotice = _Notice(
          '${plan.savedWrites.length} titles restored (${plan.addedCount} new, '
          '${plan.mergedCount} merged'
          '${plan.skippedCount > 0 ? ', ${plan.skippedCount} skipped' : ''})'
          '${plan.mangaPreferencesJson != null ? ' (reading filters fully apply after restart)' : ''}',
          _NoticeTone.success,
        ));
  }

  Future<void> _applyExtensionSettings(
    Map<String, dynamic> settings, {
    required bool replace,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    Future<void> mergeList(String prefKey, String mapKey) async {
      final raw = settings[mapKey];
      if (raw is! List) return;
      final incoming = [
        for (final item in raw)
          if (item is String && item.trim().isNotEmpty) item.trim(),
      ];
      if (incoming.isEmpty && !replace) return;
      final existing = prefs.getStringList(prefKey) ?? const <String>[];
      final merged =
          replace ? incoming.toSet().toList() : <String>{...existing, ...incoming}.toList();
      await prefs.setStringList(prefKey, merged);
    }

    await mergeList(MihonPreferences.disabledSourcesPrefKey, 'disabledSources');
    await mergeList(
      MihonPreferences.incognitoExtensionsPrefKey,
      'incognitoExtensions',
    );
    await mergeList(
      MihonPreferences.excludedFromGlobalSearchPrefKey,
      'excludedFromGlobalSearch',
    );
    await mergeList(
      MihonPreferences.enabledLanguagesPrefKey,
      'enabledLanguages',
    );
  }

  /// Best-effort mapping restore; a tracking-off build simply skips it.
  Future<void> _restoreTrackerMappings(
    RestorePlan plan,
    TrackerProvider? tracker,
  ) async {
    if (plan.trackerMappings.isEmpty || tracker == null) return;
    final byKey = {for (final b in plan.savedWrites) b.key: b};
    final mappings = <TrackerMangaMapping>[
      for (final mapping in plan.trackerMappings)
        if (byKey[mapping.bookmarkKey] case final b?)
          TrackerMangaMapping(
            tracker: mapping.tracker,
            trackerMangaId: mapping.remoteId,
            bookmarkKey: b.key,
            sourceId: b.sourceId,
            sourceKey: b.sourceKey,
            titleSnapshot: b.title,
            coverUrl: b.coverUrl,
            remoteEntryId: mapping.remoteEntryId,
          ),
    ];
    await tracker.restoreMappings(mappings);
  }

  ReaderMode? _modeNamed(String name) {
    for (final mode in ReaderMode.values) {
      if (mode.name == name) return mode;
    }
    return null;
  }

  Future<void> _showRestoreSummaryDialog(RestorePlan plan) {
    final colors = context.komaColors;
    return showKomaGlassDialog<void>(
      context: context,
      title: 'Restore Complete',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Your library was successfully restored.',
            style: TextStyle(
              fontSize: 14,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              _summaryStatCard(
                label: 'Added',
                count: plan.addedCount,
                color: colors.primary,
              ),
              const SizedBox(width: 8),
              _summaryStatCard(
                label: 'Merged',
                count: plan.mergedCount,
                color: colors.textPrimary,
              ),
              if (plan.skippedCount > 0) ...[
                const SizedBox(width: 8),
                _summaryStatCard(
                  label: 'Skipped',
                  count: plan.skippedCount,
                  color: colors.textMuted,
                ),
              ],
            ],
          ),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    );
  }

  Widget _summaryStatCard({
    required String label,
    required int count,
    required Color color,
  }) {
    final colors = context.komaColors;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: context.komaHairline(
              Theme.of(context).brightness == Brightness.dark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.08),
            ),
          ),
        ),
        child: Column(
          children: [
            Text(
              '$count',
              style: TextStyle(
                color: color,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(color: colors.textMuted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return RepaintBoundary(
      child: Scaffold(
        backgroundColor: colors.background,
        body: KomaFrostedPageLayout(
          topBar: const AppTopBar(
            title: 'Backup & restore',
            plainBack: true,
          ),
          bodyBuilder: (context, topInset) => SingleChildScrollView(
            clipBehavior: Clip.none,
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              20,
              topInset + 14,
              20,
              MediaQuery.paddingOf(context).bottom + 32,
            ),
            child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Your library lives on this device. Export it as a '
              'Mihon-compatible backup, or restore one you made earlier.',
              style: context.komaText.bodySmall,
            ),
            const SizedBox(height: 16),
            _ExportCard(
              busyTachibk: _creatingTachibk,
              busyJson: _creatingJson,
              blocked: _exportBlocked,
              notice: _exportNotice,
              selection: _exportSelection,
              onSelectionChanged: (next) =>
                  setState(() => _exportSelection = next),
              onCreate: () => _createBackup(jsonFormat: false),
              onCreateJson: () => _createBackup(jsonFormat: true),
            ),
            const SizedBox(height: 12),
            _ImportCard(
              busy: _activeOp == _BackupOp.restoring,
              blocked: _importBlocked,
              notice: _importNotice,
              latestSnapshot:
                  _localSnapshots.isEmpty ? null : _localSnapshots.first,
              onRestore: _restoreBackup,
              onRestoreLatestSnapshot: _localSnapshots.isEmpty
                  ? null
                  : () => _restoreSnapshotFile(_localSnapshots.first),
            ),
            const SizedBox(height: 12),
            _AutoBackupCard(
              blocked: _autoBlocked,
              backupNowBusy: _activeOp == _BackupOp.autoBackup,
              folderBusy: _activeOp == _BackupOp.pickingFolder,
              notice: _autoNotice,
              enabled: _autoEnabled,
              intervalHours: _autoIntervalHours,
              format: _autoFormat,
              customDirectory: _customBackupDir,
              snapshots: _localSnapshots,
              onToggleEnabled: (v) async {
                setState(() => _autoEnabled = v);
                await _autoBackup.setEnabled(v);
              },
              onSelectInterval: (hours) async {
                setState(() => _autoIntervalHours = hours);
                await _autoBackup.setIntervalHours(hours);
              },
              onSelectFormat: (fmt) async {
                setState(() => _autoFormat = fmt);
                await _autoBackup.setFormat(fmt);
              },
              onPickFolder: _pickBackupFolder,
              onResetFolder: _resetBackupFolder,
              onBackupNow: _runLocalAutoBackupNow,
              onRestoreSnapshot: _restoreSnapshotFile,
              onShareSnapshot: (snap) async {
                try {
                  final bytes = await File(snap.path).readAsBytes();
                  await _shareBackup(snap.fileName, bytes);
                } catch (_) {}
              },
            ),
          ],
        ),
          ),
        ),
      ),
    );
  }
}

ButtonStyle _backupPrimaryButtonStyle(KomaColors colors) =>
    FilledButton.styleFrom(
      backgroundColor: colors.primary,
      // Readable on bright preset accents (Catppuccin lavender, Monochrome
      // silver) where hardcoded white dropped to ~1.5:1.
      foregroundColor: colors.onPrimary,
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      textStyle: KomaText.bodyStrong,
    );

ButtonStyle _backupSecondaryButtonStyle(BuildContext context, KomaColors colors) =>
    FilledButton.styleFrom(
      backgroundColor: colors.surfaceHigh,
      foregroundColor: colors.textPrimary,
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: context.komaHairline(const Color(0x1FFFFFFF)),
        ),
      ),
      textStyle: KomaText.bodyStrong,
    );

ButtonStyle _backupInlineTextButtonStyle(KomaColors colors) =>
    TextButton.styleFrom(
      foregroundColor: colors.primary,
      textStyle: KomaText.bodySmallStrong,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      minimumSize: const Size(0, 36),
    );

String _formatBackupTimestamp(DateTime dt) {
  final local = dt.toLocal();
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final minute = local.minute.toString().padLeft(2, '0');
  final period = local.hour >= 12 ? 'PM' : 'AM';
  return '${months[local.month - 1]} ${local.day}, $hour12:$minute $period';
}

class _ExportChecklistTile extends StatelessWidget {
  const _ExportChecklistTile({
    required this.title,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String title;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return InkWell(
      onTap: enabled ? () => onChanged(!value) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: context.komaText.bodySmallStrong.copyWith(
                  color: enabled ? colors.textPrimary : colors.textMuted,
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: value,
                activeColor: colors.primary,
                checkColor: colors.onPrimary,
                side: BorderSide(color: colors.textMuted, width: 1.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(5),
                ),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onChanged: enabled ? (v) => onChanged(v ?? false) : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BackupSegmentOption<T> {
  const _BackupSegmentOption({
    required this.value,
    required this.label,
    this.key,
  });

  final T value;
  final String label;
  final Key? key;
}

class _BackupSegmentedControl<T> extends StatelessWidget {
  const _BackupSegmentedControl({
    required this.options,
    required this.selected,
    required this.onSelected,
    this.enabled = true,
  });

  final List<_BackupSegmentOption<T>> options;
  final T selected;
  final ValueChanged<T> onSelected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colors.surfaceHigh,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: context.komaHairline(const Color(0x14FFFFFF)),
        ),
      ),
      child: Row(
        children: [
          for (final option in options)
            Expanded(
              child: _BackupSegmentCell(
                key: option.key,
                label: option.label,
                selected: option.value == selected,
                enabled: enabled,
                onTap: () => onSelected(option.value),
              ),
            ),
        ],
      ),
    );
  }
}

class _BackupSegmentCell extends StatelessWidget {
  const _BackupSegmentCell({
    super.key,
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: enabled ? onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          height: 38,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: selected ? colors.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.komaText.bodySmallStrong.copyWith(
              color: selected ? colors.onPrimary : colors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _ExportCard extends StatelessWidget {
  const _ExportCard({
    required this.busyTachibk,
    required this.busyJson,
    required this.blocked,
    required this.notice,
    required this.selection,
    required this.onSelectionChanged,
    required this.onCreate,
    required this.onCreateJson,
  });

  /// This card's own export is running: only the matching button spins.
  final bool busyTachibk;
  final bool busyJson;

  /// A different surface owns the loader. Actions stay visible but inert, and
  /// the hint below says why - a dead tap is worse than a disabled button.
  final bool blocked;
  final _Notice? notice;
  final BackupSelection selection;
  final ValueChanged<BackupSelection> onSelectionChanged;
  final VoidCallback onCreate;
  final VoidCallback onCreateJson;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final disabled = blocked || busyTachibk || busyJson;
    final divider = Divider(
      height: 1,
      thickness: 1,
      color: context.komaHairline(const Color(0x12FFFFFF)),
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.komaHairline(const Color(0x1AFFFFFF))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.ios_share_rounded, size: 18, color: colors.textMuted),
              const SizedBox(width: 8),
              Text(
                'Export',
                style: context.komaText.subtitle,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Saves every title, reading position, category, repo URL and '
            'preference into a .tachibk (Mihon-compatible) or readable .json file.',
            style: context.komaText.bodySmall,
          ),
          const SizedBox(height: 12),
          Container(
            key: const ValueKey('backup_export_selection'),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: colors.surfaceHigh,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: context.komaHairline(const Color(0x14FFFFFF)),
              ),
            ),
            child: Column(
              children: [
                _ExportChecklistTile(
                  title: 'Local progress',
                  value: selection.includeLocalProgress,
                  enabled: !disabled,
                  onChanged: (v) => onSelectionChanged(
                    selection.copyWith(includeLocalProgress: v),
                  ),
                ),
                divider,
                _ExportChecklistTile(
                  title: 'History',
                  value: selection.includeHistory,
                  enabled: !disabled,
                  onChanged: (v) => onSelectionChanged(
                    selection.copyWith(includeHistory: v),
                  ),
                ),
                divider,
                _ExportChecklistTile(
                  title: 'Trackers',
                  value: selection.includeTrackers,
                  enabled: !disabled,
                  onChanged: (v) => onSelectionChanged(
                    selection.copyWith(includeTrackers: v),
                  ),
                ),
                divider,
                _ExportChecklistTile(
                  title: 'Extension settings',
                  value: selection.includeSourcePrefs,
                  enabled: !disabled,
                  onChanged: (v) => onSelectionChanged(
                    selection.copyWith(includeSourcePrefs: v),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: SizedBox(
                  height: 44,
                  child: FilledButton.icon(
                    key: const ValueKey('backup_create_button'),
                    style: _backupPrimaryButtonStyle(colors),
                    onPressed: disabled ? null : onCreate,
                    icon: busyTachibk
                        ? KomaMorphingLoader(
                            key: const ValueKey('backup_create_loader'),
                            size: 16,
                            color: colors.onPrimary,
                          )
                        : const Icon(Icons.save_alt_rounded, size: 17),
                    label: const Text(
                      'Create backup',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: SizedBox(
                  height: 44,
                  child: FilledButton.tonalIcon(
                    key: const ValueKey('backup_export_json_button'),
                    style: _backupSecondaryButtonStyle(context, colors),
                    onPressed: disabled ? null : onCreateJson,
                    icon: busyJson
                        ? KomaMorphingLoader(
                            key: const ValueKey('backup_json_loader'),
                            size: 16,
                            color: colors.textPrimary,
                          )
                        : const Icon(Icons.data_object_rounded, size: 17),
                    label: const Text(
                      'JSON',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
            ],
          ),
          _NoticeLine(
            notice: notice,
            blockedHint: blocked ? 'Available when the current task finishes.' : null,
          ),
        ],
      ),
    );
  }
}

class _ImportCard extends StatelessWidget {
  const _ImportCard({
    required this.busy,
    required this.blocked,
    required this.notice,
    required this.onRestore,
    this.latestSnapshot,
    this.onRestoreLatestSnapshot,
  });

  /// A restore owns the loader: the spinner and every progress line land
  /// here, never on the export card above.
  final bool busy;

  /// Another surface owns the loader; the action is inert, not silently
  /// ignored.
  final bool blocked;
  final _Notice? notice;
  final VoidCallback onRestore;
  final LocalAutoBackupFile? latestSnapshot;
  final VoidCallback? onRestoreLatestSnapshot;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final disabled = busy || blocked;
    return Container(
      key: const ValueKey('backup_import_card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.komaHairline(const Color(0x1AFFFFFF))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.restore_rounded, size: 18, color: colors.textMuted),
              const SizedBox(width: 8),
              Text(
                'Import',
                style: context.komaText.subtitle,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Restore a Koma or Mihon backup file into this device.',
            style: context.komaText.bodySmall,
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: FilledButton.icon(
              key: const ValueKey('backup_restore_button'),
              style: _backupPrimaryButtonStyle(colors),
              onPressed: disabled ? null : onRestore,
              icon: busy
                  ? KomaMorphingLoader(
                      key: const ValueKey('backup_restore_loader'),
                      size: 16,
                      color: colors.onPrimary,
                    )
                  : const Icon(Icons.file_open_rounded, size: 17),
              label: const Text(
                'Restore backup',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          if (latestSnapshot != null && onRestoreLatestSnapshot != null) ...[
            const SizedBox(height: 10),
            Material(
              color: colors.surfaceHigh,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: context.komaHairline(const Color(0x1FFFFFFF)),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const ValueKey('backup_restore_latest_button'),
                onTap: disabled ? null : onRestoreLatestSnapshot,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.history_rounded,
                        size: 18,
                        color: colors.textMuted,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Restore latest snapshot',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.komaText.bodySmallStrong.copyWith(
                                color: disabled
                                    ? colors.textMuted
                                    : colors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              '${_formatBackupTimestamp(latestSnapshot!.modifiedAt)} · ${formatDownloadBytes(latestSnapshot!.bytes)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.komaText.meta,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: colors.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
          _NoticeLine(
            notice: notice,
            blockedHint: blocked ? 'Available when the current task finishes.' : null,
          ),
        ],
      ),
    );
  }
}

/// One status line for a card: a tone-coloured icon plus text in the normal
/// reading colour. The icon carries the severity so the label stays above
/// 4.5:1 on every preset instead of relying on a green or amber that fails
/// on light surfaces.
class _NoticeLine extends StatelessWidget {
  const _NoticeLine({this.notice, this.blockedHint});

  final _Notice? notice;

  /// Shown in the info tone when there is no notice but the surface is
  /// blocked, so a disabled control always explains itself.
  final String? blockedHint;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final notice = this.notice;
    final hint = blockedHint;
    final String text;
    final _NoticeTone tone;
    if (notice != null && notice.text.isNotEmpty) {
      text = notice.text;
      tone = notice.tone;
    } else if (hint != null) {
      text = hint;
      tone = _NoticeTone.info;
    } else {
      return const SizedBox.shrink();
    }
    final (Color accent, IconData icon) = switch (tone) {
      _NoticeTone.success => (AppColors.success, Icons.check_circle_rounded),
      _NoticeTone.warning => (AppColors.warning, Icons.warning_amber_rounded),
      _NoticeTone.error => (AppColors.danger, Icons.error_outline_rounded),
      _NoticeTone.info => (colors.textMuted, Icons.info_outline_rounded),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 15, color: accent),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TypedReplaceDialog extends StatefulWidget {
  const _TypedReplaceDialog();

  @override
  State<_TypedReplaceDialog> createState() => _TypedReplaceDialogState();
}

class _TypedReplaceDialogState extends State<_TypedReplaceDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return KomaGlassDialog(
      title: 'Replace library?',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Every saved title and local reading position on this '
            'device will be deleted first, then the backup restores. '
            'Downloads are kept. Type RESTORE to confirm.',
            style: TextStyle(
              fontSize: 13.5,
              height: 1.4,
              color: context.komaColors.textMuted,
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _controller,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            cursorColor: context.komaColors.primary,
            style: TextStyle(color: context.komaColors.textPrimary),
            decoration: InputDecoration(
              hintText: 'RESTORE',
              hintStyle: TextStyle(color: context.komaColors.textMuted),
              isDense: true,
              filled: true,
              fillColor: context.komaColors.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('Cancel', style: TextStyle(color: context.komaColors.textMuted)),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.danger,
            foregroundColor: Colors.white,
          ),
          onPressed: _controller.text == 'RESTORE'
              ? () => Navigator.pop(context, true)
              : null,
          child: const Text('Apply'),
        ),
      ],
    );
  }
}




class _AutoBackupCard extends StatelessWidget {
  const _AutoBackupCard({
    required this.blocked,
    required this.backupNowBusy,
    required this.folderBusy,
    required this.notice,
    required this.enabled,
    required this.intervalHours,
    required this.format,
    required this.customDirectory,
    required this.snapshots,
    required this.onToggleEnabled,
    required this.onSelectInterval,
    required this.onSelectFormat,
    required this.onPickFolder,
    required this.onResetFolder,
    required this.onBackupNow,
    required this.onRestoreSnapshot,
    required this.onShareSnapshot,
  });

  /// A different surface owns the loader.
  final bool blocked;

  /// "Back up now" / "Change folder" own the loader; each spins its own
  /// control instead of freezing the whole card.
  final bool backupNowBusy;
  final bool folderBusy;
  final _Notice? notice;
  final bool enabled;
  final int intervalHours;
  final AutoBackupFormat format;
  final String? customDirectory;
  final List<LocalAutoBackupFile> snapshots;
  final ValueChanged<bool> onToggleEnabled;
  final ValueChanged<int> onSelectInterval;
  final ValueChanged<AutoBackupFormat> onSelectFormat;
  final VoidCallback onPickFolder;
  final VoidCallback onResetFolder;
  final VoidCallback onBackupNow;
  final ValueChanged<LocalAutoBackupFile> onRestoreSnapshot;
  final ValueChanged<LocalAutoBackupFile> onShareSnapshot;

  static const _intervals = <(String, int)>[
    ('Daily', 24),
    ('3 days', 72),
    ('Weekly', 168),
  ];

  String _displayFolderLabel() {
    final raw = customDirectory;
    if (raw == null || raw.isEmpty) return 'App folder (default)';
    final normalized = raw.replaceAll('\\', '/');
    final parts = normalized.split('/').where((s) => s.isNotEmpty).toList();
    if (parts.length <= 2) return raw;
    return '…/${parts[parts.length - 2]}/${parts.last}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final formatLabel = format == AutoBackupFormat.tachibk ? '.tachibk' : 'JSON';
    final disabled = blocked || backupNowBusy || folderBusy;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.komaHairline(const Color(0x1AFFFFFF))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.schedule_rounded, size: 18, color: colors.textMuted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Automatic local backups',
                  style: context.komaText.subtitle,
                ),
              ),
              Switch.adaptive(
                key: const ValueKey('auto_backup_enabled_switch'),
                value: enabled,
                onChanged: disabled ? null : onToggleEnabled,
              ),
            ],
          ),
          Text(
            'Periodically saves up to 5 $formatLabel snapshots in your backup folder.',
            style: context.komaText.bodySmall,
          ),
          const SizedBox(height: 14),
          Text('Frequency', style: context.komaText.meta),
          const SizedBox(height: 6),
          _BackupSegmentedControl<int>(
            options: [
              for (final option in _intervals)
                _BackupSegmentOption(value: option.$2, label: option.$1),
            ],
            selected: intervalHours,
            enabled: !disabled,
            onSelected: onSelectInterval,
          ),
          const SizedBox(height: 12),
          Text('Format', style: context.komaText.meta),
          const SizedBox(height: 6),
          _BackupSegmentedControl<AutoBackupFormat>(
            options: const [
              _BackupSegmentOption(
                key: ValueKey('auto_backup_format_tachibk'),
                value: AutoBackupFormat.tachibk,
                label: '.tachibk (Mihon)',
              ),
              _BackupSegmentOption(
                key: ValueKey('auto_backup_format_json'),
                value: AutoBackupFormat.json,
                label: 'JSON',
              ),
            ],
            selected: format,
            enabled: !disabled,
            onSelected: onSelectFormat,
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: colors.surfaceHigh,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: context.komaHairline(const Color(0x14FFFFFF)),
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.folder_outlined, size: 18, color: colors.textMuted),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Backup folder',
                        style: context.komaText.meta,
                      ),
                      Text(
                        _displayFolderLabel(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.komaText.bodySmallStrong,
                      ),
                    ],
                  ),
                ),
                if (customDirectory != null && customDirectory!.isNotEmpty)
                  IconButton(
                    key: const ValueKey('auto_backup_reset_folder'),
                    icon: Icon(
                      Icons.restart_alt_rounded,
                      size: 18,
                      color: colors.textMuted,
                    ),
                    tooltip: 'Use default folder',
                    onPressed: disabled ? null : onResetFolder,
                  ),
                TextButton(
                  key: const ValueKey('auto_backup_pick_folder'),
                  style: _backupInlineTextButtonStyle(colors),
                  onPressed: disabled ? null : onPickFolder,
                  child: folderBusy
                      ? KomaMorphingLoader(
                          key: const ValueKey('auto_backup_folder_loader'),
                          size: 14,
                          color: colors.textMuted,
                        )
                      : const Text('Change'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: FilledButton.tonalIcon(
              key: const ValueKey('auto_backup_now_button'),
              style: _backupSecondaryButtonStyle(context, colors),
              onPressed: disabled ? null : onBackupNow,
              icon: backupNowBusy
                  ? KomaMorphingLoader(
                      key: const ValueKey('auto_backup_now_loader'),
                      size: 16,
                      color: colors.textPrimary,
                    )
                  : const Icon(Icons.backup_rounded, size: 17),
              label: const Text(
                'Back up now',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          _NoticeLine(
            notice: notice,
            blockedHint: blocked ? 'Available when the current task finishes.' : null,
          ),
          if (snapshots.isNotEmpty) ...[
            const SizedBox(height: 12),
            Divider(
              height: 1,
              thickness: 1,
              color: context.komaHairline(const Color(0x14FFFFFF)),
            ),
            const SizedBox(height: 6),
            for (final snap in snapshots.take(5))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _formatBackupTimestamp(snap.modifiedAt),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.komaText.bodySmallStrong,
                          ),
                          Text(
                            '${formatDownloadBytes(snap.bytes)} · ${snap.fileName.endsWith('.json') ? 'JSON' : '.tachibk'}',
                            style: context.komaText.meta,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.ios_share_rounded,
                        size: 18,
                        color: colors.textMuted,
                      ),
                      tooltip: 'Share snapshot',
                      onPressed:
                          disabled ? null : () => onShareSnapshot(snap),
                    ),
                    TextButton(
                      style: _backupInlineTextButtonStyle(colors),
                      onPressed:
                          disabled ? null : () => onRestoreSnapshot(snap),
                      child: const Text('Restore'),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
