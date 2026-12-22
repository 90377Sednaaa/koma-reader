import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/chapter_record.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/catalog_provider.dart';
import '../../providers/tracker_provider.dart';
import '../../screens/library/library_pipeline.dart';
import '../chapter_store.dart';
import '../mihon/mihon_extension_service.dart';
import '../mihon/mihon_preferences.dart';
import '../muted_updates_store.dart';
import '../read_event_store.dart';
import '../reader_prefs_store.dart';
import '../update_known_store.dart';
import 'backup_builder.dart';
import 'backup_codec.dart';
import 'backup_model.dart';

/// Metadata for a locally stored automatic backup file.
class LocalAutoBackupFile {
  const LocalAutoBackupFile({
    required this.path,
    required this.fileName,
    required this.modifiedAt,
    required this.bytes,
  });

  final String path;
  final String fileName;
  final DateTime modifiedAt;
  final int bytes;
}

/// Output format for scheduled local automatic backups.
enum AutoBackupFormat {
  tachibk,
  json;

  String get extension => this == AutoBackupFormat.tachibk ? 'tachibk' : 'json';

  static AutoBackupFormat fromStored(String? raw) =>
      raw == 'json' ? AutoBackupFormat.json : AutoBackupFormat.tachibk;
}

/// Manages scheduled local `.tachibk` or `.json` backups stored in a user-selected
/// folder or `<appDocs>/backups/` with atomic writes and bounded file retention.
class AutoBackupService {
  AutoBackupService({
    Future<Directory> Function()? directoryResolver,
    SharedPreferences? prefs,
  })  : _resolveDir = directoryResolver,
        _prefsOverride = prefs;

  static final AutoBackupService instance = AutoBackupService();

  static const String keyEnabled = 'auto_backup_enabled';
  static const String keyIntervalHours = 'auto_backup_interval_hours';
  static const String keyMaxCopies = 'auto_backup_max_copies';
  static const String keyLastRunMs = 'auto_backup_last_run_ms';
  static const String keyFormat = 'auto_backup_format';
  static const String keyCustomDirectory = 'auto_backup_custom_dir';
  static const MethodChannel _jobChannel = MethodChannel('koma/auto_backup');

  static const int defaultIntervalHours = 24;
  static const int defaultMaxCopies = 5;

  final Future<Directory> Function()? _resolveDir;
  final SharedPreferences? _prefsOverride;
  SharedPreferences? _prefs;

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  Future<AutoBackupFormat> format() async {
    final prefs = await _ensurePrefs();
    return AutoBackupFormat.fromStored(prefs.getString(keyFormat));
  }

  Future<void> setFormat(AutoBackupFormat format) async {
    final prefs = await _ensurePrefs();
    await prefs.setString(keyFormat, format.name);
  }

  Future<String?> customDirectory() async {
    final prefs = await _ensurePrefs();
    final raw = prefs.getString(keyCustomDirectory)?.trim();
    return (raw == null || raw.isEmpty) ? null : raw;
  }

  Future<void> setCustomDirectory(String? path) async {
    final prefs = await _ensurePrefs();
    final cleaned = path?.trim();
    if (cleaned == null || cleaned.isEmpty) {
      await prefs.remove(keyCustomDirectory);
    } else {
      await prefs.setString(keyCustomDirectory, cleaned);
    }
  }

  Future<Directory> resolveBackupDirectory() async {
    if (_resolveDir != null) {
      final base = await _resolveDir();
      if (!await base.exists()) {
        await base.create(recursive: true);
      }
      return base;
    }
    final custom = await customDirectory();
    if (custom != null) {
      try {
        final dir = Directory(custom);
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        return dir;
      } catch (_) {
        // Fall back to app-private backups folder if custom path is unavailable.
      }
    }
    final base =
        Directory('${(await getApplicationDocumentsDirectory()).path}/backups');
    if (!await base.exists()) {
      await base.create(recursive: true);
    }
    return base;
  }

  Future<bool> isEnabled() async {
    final prefs = await _ensurePrefs();
    return prefs.getBool(keyEnabled) ?? true;
  }

  Future<void> setEnabled(bool enabled) async {
    final prefs = await _ensurePrefs();
    await prefs.setBool(keyEnabled, enabled);
    await _syncNativeSchedule(enabled: enabled, hours: await intervalHours());
  }

  Future<int> intervalHours() async {
    final prefs = await _ensurePrefs();
    return (prefs.getInt(keyIntervalHours) ?? defaultIntervalHours)
        .clamp(6, 24 * 30);
  }

  Future<void> setIntervalHours(int hours) async {
    final prefs = await _ensurePrefs();
    final clamped = hours.clamp(6, 24 * 30);
    await prefs.setInt(keyIntervalHours, clamped);
    if (await isEnabled()) {
      await _syncNativeSchedule(enabled: true, hours: clamped);
    }
  }

  Future<int?> consumePendingNativeTrigger() async {
    try {
      return await _jobChannel.invokeMethod<int>('consumePendingTrigger');
    } catch (_) {
      return null;
    }
  }

  Future<void> _syncNativeSchedule({
    required bool enabled,
    required int hours,
  }) async {
    try {
      if (!enabled) {
        await _jobChannel.invokeMethod<bool>('cancel');
      } else {
        await _jobChannel.invokeMethod<bool>(
          'schedule',
          <String, Object>{'intervalHours': hours},
        );
      }
    } catch (_) {}
  }

  Future<int> maxCopies() async {
    final prefs = await _ensurePrefs();
    return (prefs.getInt(keyMaxCopies) ?? defaultMaxCopies).clamp(1, 20);
  }

  Future<void> setMaxCopies(int count) async {
    final prefs = await _ensurePrefs();
    await prefs.setInt(keyMaxCopies, count.clamp(1, 20));
  }

  Future<DateTime?> lastRunAt() async {
    final prefs = await _ensurePrefs();
    final ms = prefs.getInt(keyLastRunMs);
    if (ms == null || ms <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// Writes a timestamped `.json` backup into the local backup folder if
  /// automatic backups are enabled and at least [intervalHours] has elapsed
  /// since the last run (or immediately when [force] is `true`).
  Future<LocalAutoBackupFile?> runIfDue({
    required Future<BackupBuildInput> Function() buildInput,
    bool force = false,
    DateTime? now,
  }) async {
    final prefs = await _ensurePrefs();
    if (!force && !(prefs.getBool(keyEnabled) ?? true)) {
      return null;
    }
    final clock = now ?? DateTime.now();
    if (!force) {
      final lastMs = prefs.getInt(keyLastRunMs);
      final hours = (prefs.getInt(keyIntervalHours) ?? defaultIntervalHours)
          .clamp(6, 24 * 30);
      if (lastMs != null && lastMs > 0) {
        final elapsed = clock.difference(
          DateTime.fromMillisecondsSinceEpoch(lastMs),
        );
        if (elapsed < Duration(hours: hours)) {
          return null;
        }
      }
    }

    final input = await buildInput();
    final backup = buildKomaBackup(input);
    final file = await writeSnapshot(
      backup,
      now: clock,
      chaptersByKey: input.chaptersByKey,
    );
    await prefs.setInt(keyLastRunMs, clock.millisecondsSinceEpoch);
    await _pruneOldBackups();
    return file;
  }

  bool _startupCheckStarted = false;

  /// One-shot startup helper invoked once [bookmarks] delivers saved items.
  /// No-ops inside `flutter test` and never throws.
  Future<void> runStartupBackupIfDue(
    BookmarkProvider bookmarks, {
    TrackerProvider? tracker,
    CatalogProvider? catalog,
  }) async {
    if (_startupCheckStarted || Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    if (bookmarks.all.isEmpty) return;
    _startupCheckStarted = true;
    try {
      // Give cold start and initial Home browsing a calm buffer before reading
      // chapters or inflating extension PreferenceScreens on Android's Looper.
      await Future<void>.delayed(const Duration(seconds: 4));
      await runIfDue(
        buildInput: () async {
          final prefs = await _ensurePrefs();
          final readerPrefs = ReaderPrefsStore(prefs: prefs);
          await readerPrefs.load();
          final known = UpdateKnownStore(prefs: prefs);
          await known.load();
          final memoStore = MihonExtensionService.instance.memoStore;
          await memoStore.load();
          final displayPrefs = await LibraryDisplayPrefs.load();
          final chaptersByKey = await ChapterStore()
              .forBookmarks(bookmarks.all.map((b) => b.key));
          final sourcePreferences = await _collectSourcePreferences(catalog);
          return BackupBuildInput(
            saved: bookmarks.all,
            local: bookmarks.localEntriesForStats,
            readerSeriesModes: {
              for (final e in readerPrefs.allOverrides().entries)
                e.key: e.value.name,
            },
            defaultReaderMode: prefs.getString('reader_mode') ?? '',
            readingEvents:
                bookmarks.readEvents?.entries ?? const <ReadEventEntry>[],
            mangaPreferencesJson: prefs.getString('manga_preferences') ?? '',
            updateBaselines: {
              for (final key in bookmarks.items.keys)
                if (known.get(key) case final int v) key: v,
            },
            trackerMappings: [
              if (tracker != null)
                for (final key in bookmarks.items.keys)
                  for (final m in tracker.mappingsForBookmark(key))
                    BackupTrackerMapping(
                      bookmarkKey: key,
                      tracker: m.tracker,
                      remoteId: m.trackerMangaId,
                      remoteEntryId: m.remoteEntryId,
                    ),
            ],
            mihonMemo: memoStore.exportAll(),
            extensionRepos:
                prefs.getStringList(MihonPreferences.reposPrefKey) ??
                    const <String>[],
            mutedUpdates: prefs.getStringList(MutedUpdatesStore.storageKey) ??
                const <String>[],
            libraryDisplayPrefs: displayPrefs.toMap(),
            chaptersByKey: chaptersByKey,
            sourcePreferences: sourcePreferences,
            appVersion: 'koma',
          );
        },
      );
    } catch (_) {}
  }

  Future<Map<String, Map<String, Object?>>> _collectSourcePreferences(
    CatalogProvider? catalog,
  ) async {
    if (catalog == null) return const {};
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

  /// Atomically writes [backup] as a `.tachibk` (Mihon-compatible) or `.json`
  /// file inside the configured backup folder.
  Future<LocalAutoBackupFile> writeSnapshot(
    KomaBackup backup, {
    DateTime? now,
    AutoBackupFormat? format,
    Map<String, List<ChapterRecord>> chaptersByKey = const {},
  }) async {
    final dir = await resolveBackupDirectory();
    final activeFormat = format ?? await this.format();
    final stamp = now ?? DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final fileName =
        'koma-auto-${stamp.year}${two(stamp.month)}${two(stamp.day)}-'
        '${two(stamp.hour)}${two(stamp.minute)}${two(stamp.second)}.${activeFormat.extension}';
    final target = File('${dir.path}/$fileName');
    final tmp = File('${dir.path}/.$fileName.tmp');
    final bytes = activeFormat == AutoBackupFormat.tachibk
        ? await encodeBackupFileAsync(backup, chaptersByKey: chaptersByKey)
        : await encodeJsonBackupBytesAsync(backup);
    await tmp.writeAsBytes(bytes, flush: true);
    try {
      await verifyWrittenBackupFile(tmp, format: activeFormat);
    } catch (_) {
      if (await tmp.exists()) {
        await tmp.delete();
      }
      rethrow;
    }
    if (await target.exists()) {
      await target.delete();
    }
    await tmp.rename(target.path);
    return LocalAutoBackupFile(
      path: target.path,
      fileName: fileName,
      modifiedAt: stamp,
      bytes: bytes.length,
    );
  }

  /// Verifies that a written backup artifact exists, is non-empty, and decodes
  /// cleanly under the expected container format.
  static Future<void> verifyWrittenBackupFile(
    File file, {
    required AutoBackupFormat format,
  }) async {
    if (!await file.exists()) {
      throw const BackupFormatException('Backup file missing after write');
    }
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      throw const BackupFormatException('Backup file is empty after write');
    }
    if (format == AutoBackupFormat.tachibk) {
      decodeBackupBytes(bytes);
    } else {
      decodeBackupBytes(bytes);
    }
  }

  /// Lists all local `.json` and `.tachibk` snapshots in the backup folder,
  /// newest first.
  Future<List<LocalAutoBackupFile>> listBackups() async {
    try {
      final dir = await resolveBackupDirectory();
      final out = <LocalAutoBackupFile>[];
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isEmpty
            ? entity.path
            : entity.uri.pathSegments.last;
        if (name.startsWith('.')) continue;
        if (!name.endsWith('.json') && !name.endsWith('.tachibk')) continue;
        final stat = await entity.stat();
        out.add(LocalAutoBackupFile(
          path: entity.path,
          fileName: name,
          modifiedAt: stat.modified,
          bytes: stat.size,
        ));
      }
      out.sort((a, b) {
        final cmp = b.modifiedAt.compareTo(a.modifiedAt);
        return cmp != 0 ? cmp : b.fileName.compareTo(a.fileName);
      });
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> deleteBackup(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  Future<void> _pruneOldBackups() async {
    final limit = await maxCopies();
    final existing = await listBackups();
    if (existing.length <= limit) return;
    for (final stale in existing.skip(limit)) {
      await deleteBackup(stale.path);
    }
  }
}
