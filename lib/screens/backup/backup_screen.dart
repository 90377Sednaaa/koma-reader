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

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/bookmark.dart';
import '../../models/reader_mode.dart';
import '../../providers/catalog_provider.dart';
import '../../services/backup/backup_unsupported_resolver.dart';
import '../../services/chapter_source.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/koma_morphing_loader.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/tracker_provider.dart';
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

class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key, this.fileIO, this.autoBackup});

  /// Injectable file seam (tests fake it; production talks to file_picker).
  final BackupFileIO? fileIO;

  /// Injectable automatic local backup service.
  final AutoBackupService? autoBackup;

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  BackupFileIO _fileIO = const BackupFileIO();
  late AutoBackupService _autoBackup;
  ReaderPrefsStore _readerPrefs = ReaderPrefsStore();
  UpdateKnownStore _known = UpdateKnownStore();
  MangaPreferencesStore _mangaPrefs = MangaPreferencesStore();
  ReadEventStore? _ownEvents;
  bool _busy = false;
  String _status = '';
  bool _autoEnabled = true;
  int _autoIntervalHours = AutoBackupService.defaultIntervalHours;
  AutoBackupFormat _autoFormat = AutoBackupFormat.tachibk;
  String? _customBackupDir;
  List<LocalAutoBackupFile> _localSnapshots = const [];

  @override
  void initState() {
    super.initState();
    _fileIO = widget.fileIO ?? const BackupFileIO();
    _autoBackup = widget.autoBackup ?? AutoBackupService.instance;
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
    if (_busy) return;
    try {
      final picked = await _fileIO.pickBackupDirectory();
      if (picked == null || picked.trim().isEmpty) return;
      await _autoBackup.setCustomDirectory(picked);
      final files = await _autoBackup.listBackups();
      if (!mounted) return;
      setState(() {
        _customBackupDir = picked;
        _localSnapshots = files;
        _status = 'Auto-backup folder updated';
      });
    } catch (e) {
      if (mounted) setState(() => _status = 'Could not select folder: $e');
    }
  }

  Future<void> _resetBackupFolder() async {
    if (_busy) return;
    await _autoBackup.setCustomDirectory(null);
    final files = await _autoBackup.listBackups();
    if (!mounted) return;
    setState(() {
      _customBackupDir = null;
      _localSnapshots = files;
      _status = 'Using default app backup folder';
    });
  }

  Future<BackupBuildInput> _collectBackupInput() async {
    final bookmarks = context.read<BookmarkProvider>();
    final saved = bookmarks.all;
    final local = bookmarks.localEntriesForStats;
    final readingEvents =
        bookmarks.readEvents?.entries ?? const <ReadEventEntry>[];
    final trackerMappings = _trackerMappingsOf(bookmarks.items.keys);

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
      mutedUpdates: mutedUpdates,
      libraryDisplayPrefs: displayPrefs.toMap(),
      appVersion: 'koma',
    );
  }

  Future<void> _createBackup({bool jsonFormat = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = '';
    });
    try {
      final input = await _collectBackupInput();
      final backup = buildKomaBackup(input);
      final bytes = jsonFormat
          ? encodeJsonBackupBytes(backup)
          : await encodeBackupFileAsync(backup);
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
        setState(() => _status = savedTo == null
            ? 'Backup created and shared'
            : 'Backup created');
      }
      unawaited(_shareBackup(fileName, bytes));
    } catch (e) {
      if (mounted) setState(() => _status = 'Backup failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runLocalAutoBackupNow() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = '';
    });
    try {
      final file = await _autoBackup.runIfDue(
        buildInput: _collectBackupInput,
        force: true,
      );
      await _loadAutoBackupState();
      if (mounted && file != null) {
        setState(() => _status = 'Saved local snapshot: ${file.fileName}');
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'Auto-backup failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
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
          if (tracker.mappingFor(key) case final mapping?)
            BackupTrackerMapping(
                bookmarkKey: key, anilistMediaId: mapping.trackerMangaId),
      ];
    } on ProviderNotFoundException {
      return const [];
    }
  }

  // ---- Restore (import) ----

  /// Pick -> decode -> preview -> confirm -> apply. Every decode failure
  /// surfaces as a friendly status line, never a stack trace.
  Future<void> _restoreBackup() async {
    if (_busy) return;
    final path = await _fileIO.pickBackupPath();
    if (path == null || !mounted) return;
    await _restoreFromPath(path);
  }

  Future<void> _restoreFromPath(String path) async {
    if (_busy) return;
    try {
      setState(() {
        _busy = true;
        _status = '';
      });
      final bytes = await _fileIO.readBackupFile(path);
      if (bytes == null) {
        if (mounted) {
          setState(() => _status =
              'Backup file is too large (over 100 MB) or unreadable');
        }
        return;
      }
      await _restoreFromBytes(bytes);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreFromBytes(List<int> bytes) async {
    try {
      final decoded = await decodeBackupBytesAsync(bytes);
      KomaBackup? koma;
      if (decoded.komaPayloadJson != null) {
        try {
          koma = komaPayloadFromJson(decoded.komaPayloadJson!);
        } catch (_) {
          koma = null; // Corrupt payload degrades to a Mihon-only import.
        }
      }
      if (!mounted) return;

      CatalogProvider? catalog;
      try {
        catalog = context.read<CatalogProvider>();
      } catch (_) {
        catalog = null;
      }
      final bookmarks = context.read<BookmarkProvider>();
      final sources = catalog?.orderedSources ?? const <ChapterSource>[];

      final initialPlan = _planFor(koma, decoded.mihon, replace: false);
      final extraBookmarks = <Bookmark>[];
      var unresolvedManga =
          List<MihonBackupManga>.from(initialPlan.unsupportedSourceManga);

      final resolver = BackupUnsupportedResolver(
        sources: sources,
        existingBookmarks: bookmarks.items,
      );

      if (sources.isNotEmpty && unresolvedManga.isNotEmpty) {
        setState(() => _status = 'Matching titles on active sources...');
        final autoRes = await resolver.autoResolveAll(
          unsupportedManga: unresolvedManga,
          parent: decoded.mihon,
        );
        extraBookmarks.addAll(autoRes.resolvedBookmarks);
        unresolvedManga = autoRes.unresolvedManga;
        if (!mounted) return;
        setState(() => _status = '');
      }

      setState(() => _busy = false);
      final replace = await _previewAndConfirm(
        koma,
        decoded.mihon,
        extraBookmarks: extraBookmarks,
        unresolvedManga: unresolvedManga,
        resolver: resolver,
      );
      if (replace == null || !mounted) return;
      setState(() => _busy = true);
      final finalPlan = _planFor(
        koma,
        decoded.mihon,
        replace: replace,
        extraBookmarks: extraBookmarks,
      );
      await _applyPlan(finalPlan);
      if (mounted) {
        await _showRestoreSummaryDialog(finalPlan);
      }
    } on BackupFormatException {
      if (mounted) setState(() => _status = 'Not a valid backup file');
    } catch (e) {
      if (mounted) setState(() => _status = 'Restore failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// One re-plannable entry point: the preview builds the merge plan, and
  /// an Apply with Replace re-plans with wipe semantics before applying.
  RestorePlan _planFor(
    KomaBackup? koma,
    MihonBackup mihon, {
    required bool replace,
    List<Bookmark> extraBookmarks = const [],
  }) {
    final bookmarks = context.read<BookmarkProvider>();
    Set<String> installedSourceIds = const {};
    try {
      installedSourceIds =
          context.read<CatalogProvider>().sources.map((s) => s.id).toSet();
    } catch (_) {
      // CatalogProvider may not be mounted in isolated widget tests.
    }
    final plan = planRestore(RestoreInput(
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
    ));

    if (extraBookmarks.isEmpty) return plan;

    final savedWrites = List<Bookmark>.from(plan.savedWrites);
    var added = plan.addedCount;
    var merged = plan.mergedCount;
    var skipped = (plan.skippedCount - extraBookmarks.length).clamp(0, 999999);
    final existingTitles = {
      for (final b in bookmarks.items.values)
        BackupUnsupportedResolver.normalize(b.title): b,
    };

    for (final extra in extraBookmarks) {
      final norm = BackupUnsupportedResolver.normalize(extra.title);
      final inSavedIndex = savedWrites.indexWhere((b) =>
          b.key == extra.key ||
          (norm.isNotEmpty &&
              BackupUnsupportedResolver.normalize(b.title) == norm));
      if (inSavedIndex >= 0) {
        savedWrites[inSavedIndex] =
            mergeBookmarks(savedWrites[inSavedIndex], extra);
        merged++;
      } else {
        final existing = replace
            ? null
            : (bookmarks.items[extra.key] ?? existingTitles[norm]);
        if (existing != null) {
          savedWrites.add(mergeBookmarks(existing, extra));
          merged++;
        } else {
          savedWrites.add(extra);
          added++;
        }
      }
    }

    return RestorePlan(
      savedWrites: savedWrites,
      localWrites: plan.localWrites,
      mergedCount: merged,
      addedCount: added,
      skippedCount: skipped,
      skippedSample: plan.skippedSample,
      readerSeriesModes: plan.readerSeriesModes,
      defaultReaderMode: plan.defaultReaderMode,
      readingEvents: plan.readingEvents,
      mangaPreferencesJson: plan.mangaPreferencesJson,
      updateBaselines: plan.updateBaselines,
      trackerMappings: plan.trackerMappings,
      wipeFirst: plan.wipeFirst,
      categoriesSeen: plan.categoriesSeen,
      schemaSkipped: plan.schemaSkipped,
      unsupportedSourceManga: plan.unsupportedSourceManga,
      mihonMemo: plan.mihonMemo,
      extensionRepos: plan.extensionRepos,
      mutedUpdates: plan.mutedUpdates,
      libraryDisplayPrefs: plan.libraryDisplayPrefs,
    );
  }

  /// Shows the merge-plan preview and returns null (cancel), false (merge),
  /// or true (replace, after the typed confirmation).
  Future<bool?> _previewAndConfirm(
    KomaBackup? koma,
    MihonBackup mihon, {
    List<Bookmark> extraBookmarks = const [],
    List<MihonBackupManga> unresolvedManga = const [],
    BackupUnsupportedResolver? resolver,
  }) {
    return showKomaGlassSheet<String>(
      context: context,
      title: 'Restore backup',
      isScrollControlled: true,
      maxHeightFactor: 0.90,
      builder: (sheetContext) {
        var replace = false;
        return StatefulBuilder(
          builder: (sheetContext2, setSheet) {
            final plan = _planFor(
              koma,
              mihon,
              replace: replace,
              extraBookmarks: extraBookmarks,
            );
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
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
                    '${plan.trackerMappings.length} tracked titles',
                    style: sheetContext2.komaText.bodySmall,
                  ),
                  if (plan.schemaSkipped) ...[
                    const SizedBox(height: 8),
                    Text(
                      'This backup is from a newer Koma - only the '
                      'Mihon-compatible part restores.',
                      style: sheetContext2.komaText.bodySmallStrong.copyWith(
                        color: AppColors.warning,
                      ),
                    ),
                  ],
                  for (final line in plan.skippedSample) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Skipped: $line',
                      style: sheetContext2.komaText.meta,
                    ),
                  ],
                  if (unresolvedManga.isNotEmpty && resolver != null && resolver.sources.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: sheetContext2.komaColors.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: sheetContext2.komaHairline(
                            Theme.of(context).brightness == Brightness.dark
                                ? Colors.white.withValues(alpha: 0.1)
                                : Colors.black.withValues(alpha: 0.08),
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.warning_amber_rounded,
                              color: AppColors.warning, size: 22),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${unresolvedManga.length} unmapped titles',
                                  style: sheetContext2.komaText.bodySmallStrong.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Sources not installed. Tap to match.',
                                  style: sheetContext2.komaText.meta,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonal(
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12)),
                            ),
                            onPressed: () async {
                              await _openUnresolvedSourcesSheet(
                                unresolvedManga: unresolvedManga,
                                parentBackup: mihon,
                                resolver: resolver,
                                onMatched: (manga, bookmark) {
                                  extraBookmarks.add(bookmark);
                                  unresolvedManga.remove(manga);
                                  setSheet(() {});
                                },
                              );
                            },
                            child: Text(
                              'Resolve',
                              style: sheetContext2.komaText.label,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('Merge'),
                        selected: !replace,
                        onSelected: (_) => setSheet(() => replace = false),
                      ),
                      ChoiceChip(
                        label: const Text('Replace library'),
                        selected: replace,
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
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: () => Navigator.pop(
                        sheetContext2, replace ? 'replace' : 'merge'),
                    child: const Text('Apply'),
                  ),
                ],
              ),
            );
          },
        );
      },
    ).then((choice) async {
      if (choice == 'merge') return false;
      if (choice != 'replace') return null;
      final confirmed = await _typedReplaceConfirm();
      return confirmed ? true : null;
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
  Future<void> _applyPlan(RestorePlan plan) async {
    final bookmarks = context.read<BookmarkProvider>();
    if (plan.wipeFirst) {
      await bookmarks.wipeLibraryForRestore();
      await _readerPrefs.clearAll();
    }
    await bookmarks.restoreBookmarks(plan.savedWrites);
    await bookmarks.restoreLocalRows(plan.localWrites);
    for (final entry in plan.readerSeriesModes.entries) {
      final mode = _modeNamed(entry.value);
      if (mode != null) await _readerPrefs.setMode(entry.key, mode);
    }
    if (plan.defaultReaderMode.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('reader_mode', plan.defaultReaderMode);
    }
    final ReadEventStore events;
    if (bookmarks.readEvents != null) {
      events = bookmarks.readEvents!;
    } else {
      events = _ownEvents ??= ReadEventStore();
      await events.load();
    }
    for (final event in plan.readingEvents) {
      await events.record(event.timestamp, event.bookmarkKey, event.chapterId);
    }
    if (plan.mangaPreferencesJson != null) {
      await _mangaPrefs.replaceFromJson(plan.mangaPreferencesJson!);
    }
    for (final entry in plan.updateBaselines.entries) {
      await _known.put(entry.key, entry.value);
    }
    // Extension memo state rides the backup too: seeded entries overwrite
    // same keys (a restore is the device's canonical state) and persist
    // best-effort through the store.
    if (plan.mihonMemo.isNotEmpty) {
      final memoStore = MihonExtensionService.instance.memoStore;
      await memoStore.load();
      memoStore.seedAll(plan.mihonMemo);
    }
    if (plan.extensionRepos.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      final existing =
          prefs.getStringList(MihonPreferences.reposPrefKey) ?? const <String>[];
      final merged = plan.wipeFirst
          ? plan.extensionRepos.toSet().toList()
          : <String>{...existing, ...plan.extensionRepos}.toList();
      await prefs.setStringList(MihonPreferences.reposPrefKey, merged);
    }
    if (plan.mutedUpdates.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      final existing =
          prefs.getStringList(MutedUpdatesStore.storageKey) ?? const <String>[];
      final merged = plan.wipeFirst
          ? plan.mutedUpdates.toSet().toList()
          : <String>{...existing, ...plan.mutedUpdates}.toList();
      await prefs.setStringList(MutedUpdatesStore.storageKey, merged);
    }
    if (plan.libraryDisplayPrefs.isNotEmpty) {
      final restoredPrefs =
          LibraryDisplayPrefs.fromMap(plan.libraryDisplayPrefs);
      await restoredPrefs.save();
    }
    _restoreTrackerMappings(plan);
    if (!mounted) return;
    setState(() => _status =
        '${plan.savedWrites.length} titles restored (${plan.addedCount} new, '
        '${plan.mergedCount} merged'
        '${plan.skippedCount > 0 ? ', ${plan.skippedCount} skipped' : ''})'
        '${plan.mangaPreferencesJson != null ? ' (reading filters fully apply after restart)' : ''}');
  }

  /// Best-effort mapping restore; a tracking-off build simply skips it.
  void _restoreTrackerMappings(RestorePlan plan) {
    if (plan.trackerMappings.isEmpty) return;
    try {
      final tracker = Provider.of<TrackerProvider>(context, listen: false);
      final byKey = {for (final b in plan.savedWrites) b.key: b};
      final mappings = <TrackerMangaMapping>[
        for (final mapping in plan.trackerMappings)
          if (byKey[mapping.bookmarkKey] case final b?)
            TrackerMangaMapping(
              tracker: 'anilist',
              trackerMangaId: mapping.anilistMediaId,
              bookmarkKey: b.key,
              sourceId: b.sourceId,
              sourceKey: b.sourceKey,
              titleSnapshot: b.title,
              coverUrl: b.coverUrl,
            ),
      ];
      unawaited(tracker.restoreMappings(mappings));
    } on ProviderNotFoundException {
      // No tracker on this build/harness: nothing to restore.
    }
  }

  ReaderMode? _modeNamed(String name) {
    for (final mode in ReaderMode.values) {
      if (mode.name == name) return mode;
    }
    return null;
  }

  Future<void> _openUnresolvedSourcesSheet({
    required List<MihonBackupManga> unresolvedManga,
    required MihonBackup parentBackup,
    required BackupUnsupportedResolver resolver,
    required void Function(MihonBackupManga manga, Bookmark bookmark) onMatched,
  }) {
    return showKomaGlassSheet<void>(
      context: context,
      title: 'Resolve Unmapped Titles',
      maxHeightFactor: 0.85,
      builder: (sheetContext) => _UnresolvedSourcesSheetContent(
        unresolvedManga: unresolvedManga,
        parentBackup: parentBackup,
        resolver: resolver,
        onMatched: onMatched,
      ),
    );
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
      // Same plain themed AppBar as the stats screen / Manga Preferences.
      appBar: AppBar(title: const Text('Backup & restore')),
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          20,
          20,
          20,
          MediaQuery.paddingOf(context).bottom + 32,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Your library lives on this device. Export it as a '
              'Mihon-compatible backup, or restore one you made earlier.',
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: colors.textMuted,
              ),
            ),
            const SizedBox(height: 16),
            _ExportCard(
              busy: _busy,
              status: _status,
              onCreate: () => _createBackup(jsonFormat: false),
              onCreateJson: () => _createBackup(jsonFormat: true),
            ),
            const SizedBox(height: 12),
            _ImportCard(onRestore: _restoreBackup),
            const SizedBox(height: 12),
            _AutoBackupCard(
              busy: _busy,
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
              onRestoreSnapshot: (snap) async {
                if (_busy) return;
                setState(() {
                  _busy = true;
                  _status = '';
                });
                try {
                  final bytes = await File(snap.path).readAsBytes();
                  await _restoreFromBytes(bytes);
                } finally {
                  if (mounted) setState(() => _busy = false);
                }
              },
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
  );
  }
}

ButtonStyle _backupPrimaryButtonStyle(KomaColors colors) =>
    FilledButton.styleFrom(
      backgroundColor: colors.primary,
      foregroundColor: Colors.white,
      minimumSize: const Size(0, 46),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
    );

ButtonStyle _backupSecondaryButtonStyle(BuildContext context, KomaColors colors) =>
    FilledButton.styleFrom(
      backgroundColor: colors.surfaceHigh,
      foregroundColor: colors.textPrimary,
      minimumSize: const Size(0, 46),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: context.komaHairline(const Color(0x1FFFFFFF)),
        ),
      ),
      textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
    );

class _ExportCard extends StatelessWidget {
  const _ExportCard({
    required this.busy,
    required this.status,
    required this.onCreate,
    required this.onCreateJson,
  });

  final bool busy;
  final String status;
  final VoidCallback onCreate;
  final VoidCallback onCreateJson;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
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
              Icon(Icons.ios_share_rounded, size: 18, color: colors.primary),
              const SizedBox(width: 8),
              const Text(
                'Export',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Saves every title, reading position, category, repo URL and '
            'preference into a .tachibk (Mihon-compatible) or readable .json file.',
            style: TextStyle(fontSize: 12, height: 1.3, color: colors.textMuted),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: SizedBox(
                  height: 46,
                  child: FilledButton.icon(
                    key: const ValueKey('backup_create_button'),
                    style: _backupPrimaryButtonStyle(colors),
                    onPressed: busy ? null : onCreate,
                    icon: busy
                        ? const KomaMorphingLoader(size: 16, color: Colors.white)
                        : const Icon(Icons.save_alt_rounded, size: 18),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Create backup',
                        maxLines: 1,
                        softWrap: false,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: SizedBox(
                  height: 46,
                  child: FilledButton.tonalIcon(
                    key: const ValueKey('backup_export_json_button'),
                    style: _backupSecondaryButtonStyle(context, colors),
                    onPressed: busy ? null : onCreateJson,
                    icon: const Icon(Icons.data_object_rounded, size: 18),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'JSON',
                        maxLines: 1,
                        softWrap: false,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (status.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              status,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ImportCard extends StatelessWidget {
  const _ImportCard({required this.onRestore});

  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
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
              Icon(Icons.restore_rounded, size: 18, color: colors.textPrimary),
              const SizedBox(width: 8),
              const Text(
                'Import',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Restore a Koma or Mihon backup file into this device.',
            style: TextStyle(fontSize: 12, height: 1.3, color: colors.textMuted),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton.tonalIcon(
              key: const ValueKey('backup_restore_button'),
              style: _backupPrimaryButtonStyle(colors),
              onPressed: onRestore,
              icon: const Icon(Icons.file_open_rounded, size: 18),
              label: const FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  'Restore backup',
                  maxLines: 1,
                  softWrap: false,
                ),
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


class _UnresolvedSourcesSheetContent extends StatefulWidget {
  const _UnresolvedSourcesSheetContent({
    required this.unresolvedManga,
    required this.parentBackup,
    required this.resolver,
    required this.onMatched,
  });

  final List<MihonBackupManga> unresolvedManga;
  final MihonBackup parentBackup;
  final BackupUnsupportedResolver resolver;
  final void Function(MihonBackupManga manga, Bookmark bookmark) onMatched;

  @override
  State<_UnresolvedSourcesSheetContent> createState() =>
      _UnresolvedSourcesSheetContentState();
}

class _UnresolvedSourcesSheetContentState
    extends State<_UnresolvedSourcesSheetContent> {
  final Map<int, List<SourceEntry>> _searchResults = {};
  final Set<int> _searching = {};
  final Map<int, TextEditingController> _controllers = {};

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFor(MihonBackupManga manga) {
    return _controllers.putIfAbsent(
      manga.url.hashCode,
      () => TextEditingController(
          text: manga.title.isNotEmpty ? manga.title : manga.url),
    );
  }

  Future<void> _searchFor(MihonBackupManga manga) async {
    final key = manga.url.hashCode;
    final query = _controllerFor(manga).text.trim();
    if (query.isEmpty) return;
    setState(() => _searching.add(key));

    final results = <SourceEntry>[];
    for (final source in widget.resolver.sources) {
      try {
        final matches = await source.search(query);
        results.addAll(matches);
      } catch (_) {}
    }

    if (mounted) {
      setState(() {
        _searching.remove(key);
        _searchResults[key] = results;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final unresolved = widget.unresolvedManga;

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.75,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            child: Text(
              'Search active sources to match and link unmapped titles into your library.',
              style: TextStyle(color: colors.textMuted, fontSize: 13),
            ),
          ),
          const SizedBox(height: 8),
          if (unresolved.isEmpty)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    'All unmapped titles have been resolved!',
                    style: TextStyle(
                      color: colors.primary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            )
          else
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                itemCount: unresolved.length,
                itemBuilder: (context, i) {
                  final manga = unresolved[i];
                  final key = manga.url.hashCode;
                  final results = _searchResults[key];
                  final isSearching = _searching.contains(key);
                  final controller = _controllerFor(manga);

                  return Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: context.komaHairline(
                          Theme.of(context).brightness == Brightness.dark
                              ? Colors.white.withValues(alpha: 0.08)
                              : Colors.black.withValues(alpha: 0.06),
                        ),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          manga.title.isNotEmpty ? manga.title : manga.url,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: colors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: controller,
                                style: const TextStyle(fontSize: 13),
                                decoration: InputDecoration(
                                  isDense: true,
                                  hintText: 'Search title...',
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 8),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                onSubmitted: (_) => _searchFor(manga),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.tonal(
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 8),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed:
                                  isSearching ? null : () => _searchFor(manga),
                              child: isSearching
                                  ? KomaMorphingLoader(
                                      size: 14,
                                      color: colors.primary,
                                    )
                                  : const Text('Search',
                                      style: TextStyle(fontSize: 12)),
                            ),
                          ],
                        ),
                        if (results != null) ...[
                          const SizedBox(height: 8),
                          if (results.isEmpty)
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(
                                'No matching titles found.',
                                style: TextStyle(
                                    color: colors.textMuted, fontSize: 12),
                              ),
                            )
                          else
                            Column(
                              children: [
                                for (final r in results.take(3))
                                  ListTile(
                                    dense: true,
                                    contentPadding:
                                        const EdgeInsets.symmetric(horizontal: 4),
                                    title: Text(
                                      r.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: colors.textPrimary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: Text(
                                      r.sourceId,
                                      style: TextStyle(
                                          color: colors.textMuted, fontSize: 11),
                                    ),
                                    trailing: FilledButton(
                                      style: FilledButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10, vertical: 4),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                      ),
                                      onPressed: () {
                                        final source =
                                            widget.resolver.sources.firstWhere(
                                          (s) => s.id == r.sourceId,
                                          orElse: () =>
                                              widget.resolver.sources.first,
                                        );
                                        final bookmark = widget.resolver
                                            .resolveToBookmark(
                                          manga: manga,
                                          parent: widget.parentBackup,
                                          matchedEntry: r,
                                          matchedSource: source,
                                        );
                                        widget.onMatched(manga, bookmark);
                                      },
                                      child: const Text('Link',
                                          style: TextStyle(fontSize: 11)),
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}


class _AutoBackupCard extends StatelessWidget {
  const _AutoBackupCard({
    required this.busy,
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

  final bool busy;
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
              Icon(Icons.schedule_rounded, size: 18, color: colors.primary),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Automatic local backups',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
              ),
              Switch.adaptive(
                key: const ValueKey('auto_backup_enabled_switch'),
                value: enabled,
                onChanged: onToggleEnabled,
              ),
            ],
          ),
          Text(
            'Periodically saves up to 5 $formatLabel snapshots in your backup folder.',
            style: TextStyle(fontSize: 12, height: 1.3, color: colors.textMuted),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in _intervals)
                KomaGlassPill(
                  label: option.$1,
                  selected: intervalHours == option.$2,
                  onTap: () => onSelectInterval(option.$2),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              KomaGlassPill(
                key: const ValueKey('auto_backup_format_tachibk'),
                label: '.tachibk (Mihon)',
                selected: format == AutoBackupFormat.tachibk,
                onTap: () => onSelectFormat(AutoBackupFormat.tachibk),
              ),
              KomaGlassPill(
                key: const ValueKey('auto_backup_format_json'),
                label: 'JSON',
                selected: format == AutoBackupFormat.json,
                onTap: () => onSelectFormat(AutoBackupFormat.json),
              ),
            ],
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
                        style: TextStyle(
                          fontSize: 11,
                          color: colors.textMuted,
                        ),
                      ),
                      Text(
                        _displayFolderLabel(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: colors.textPrimary,
                        ),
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
                    onPressed: busy ? null : onResetFolder,
                  ),
                TextButton(
                  key: const ValueKey('auto_backup_pick_folder'),
                  onPressed: busy ? null : onPickFolder,
                  child: const Text('Change'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton.tonalIcon(
              key: const ValueKey('auto_backup_now_button'),
              style: _backupSecondaryButtonStyle(context, colors),
              onPressed: busy ? null : onBackupNow,
              icon: const Icon(Icons.backup_rounded, size: 18),
              label: const FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  'Back up now',
                  maxLines: 1,
                  softWrap: false,
                ),
              ),
            ),
          ),
          if (snapshots.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Divider(height: 1, thickness: 0.5, color: Colors.white12),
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
                            snap.fileName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: colors.textPrimary,
                            ),
                          ),
                          Text(
                            formatDownloadBytes(snap.bytes),
                            style: TextStyle(
                              fontSize: 11,
                              color: colors.textMuted,
                            ),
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
                      onPressed: busy ? null : () => onShareSnapshot(snap),
                    ),
                    TextButton(
                      onPressed: busy ? null : () => onRestoreSnapshot(snap),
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
