import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/chapter.dart';
import 'cbz_packager.dart';
import 'chapter_source.dart';

/// Mihon-compatible Local Source (`ChapterSource`) that reads manga directly
/// from a local directory structure:
///
/// ```
/// <rootDir>/
///   <Series Title>/
///     cover.jpg              (optional cover image)
///     Chapter 01.cbz         (.cbz / .zip archive)
///     Chapter 02/            (or folder of image files)
///       001.jpg
///       002.png
/// ```
class LocalSource extends ChapterSource {
  LocalSource({
    Directory? rootDir,
    this.cacheDir,
  }) : _rootDirOverride = rootDir;

  static const String sourceId = 'local';
  static const String dirPrefKey = 'koma_local_manga_dir_v1';

  final Directory? _rootDirOverride;
  final Directory? cacheDir;

  Directory? _resolvedRoot;

  /// Explicitly supplied directory (when constructed with a concrete `rootDir`).
  Directory? get rootDir => _rootDirOverride ?? _resolvedRoot;

  Future<Directory?> _resolveRootDir() async {
    if (_rootDirOverride != null) return _rootDirOverride;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(dirPrefKey);
      if (saved != null && saved.trim().isNotEmpty) {
        _resolvedRoot = Directory(saved);
        return _resolvedRoot;
      }
      final docs = await getApplicationDocumentsDirectory();
      _resolvedRoot = Directory(p.join(docs.path, 'local_manga'));
      return _resolvedRoot;
    } catch (_) {
      return null;
    }
  }

  @override
  String get id => sourceId;

  @override
  String get name => 'Local source';

  @override
  String get keyPrefix => 'local:';

  @override
  int get updateConcurrency => 4;

  @override
  Duration get updateRequestDelay => Duration.zero;

  Future<List<SourceEntry>> _scanSeries() async {
    final dirRoot = await _resolveRootDir();
    if (dirRoot == null || !await dirRoot.exists()) return const [];
    final entities = await dirRoot.list().toList();
    final dirs = entities
        .whereType<Directory>()
        .where((d) => !p.basename(d.path).startsWith('.'))
        .toList()
      ..sort((a, b) => CbzPackager.compareNatural(
            p.basename(a.path),
            p.basename(b.path),
          ));

    final out = <SourceEntry>[];
    for (final dir in dirs) {
      out.add(SourceEntry(
        sourceId: id,
        key: p.basename(dir.path),
        title: p.basename(dir.path),
        coverUrl: await _findCoverUri(dir) ?? '',
      ));
    }
    return out;
  }

  Future<String?> _findCoverUri(Directory seriesDir) async {
    await for (final entity in seriesDir.list()) {
      if (entity is! File) continue;
      final base = p.basenameWithoutExtension(entity.path).toLowerCase();
      if (base == 'cover' && CbzPackager.isImageFileName(entity.path)) {
        return entity.uri.toString();
      }
    }
    return null;
  }

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async {
    if (page > 1) return const SourceFeedPage.empty();
    return SourceFeedPage(entries: await _scanSeries(), hasMore: false);
  }

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async {
    final q = query.trim().toLowerCase();
    final all = await _scanSeries();
    if (q.isEmpty) return all;
    return all.where((e) => e.title.toLowerCase().contains(q)).toList();
  }

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    final dirRoot = await _resolveRootDir();
    if (dirRoot == null) return const [];
    final seriesDir = Directory(p.join(dirRoot.path, entry.key));
    if (!await seriesDir.exists()) return const [];

    final candidates = <FileSystemEntity>[];
    await for (final entity in seriesDir.list()) {
      final name = p.basename(entity.path);
      if (name.startsWith('.')) continue;
      if (entity is Directory) {
        candidates.add(entity);
      } else if (entity is File) {
        final ext = p.extension(name).toLowerCase();
        if (ext == '.cbz' || ext == '.zip') {
          candidates.add(entity);
        }
      }
    }

    candidates.sort((a, b) => CbzPackager.compareNatural(
          p.basename(a.path),
          p.basename(b.path),
        ));

    final out = <Chapter>[];
    for (var i = 0; i < candidates.length; i++) {
      final entity = candidates[i];
      final rawName = p.basename(entity.path);
      final label = entity is File ? p.basenameWithoutExtension(rawName) : rawName;
      final number = _extractChapterNumber(label) ?? (i + 1).toDouble();
      out.add(Chapter(
        id: entity.path,
        number: number,
        title: label,
      ));
    }
    return out;
  }

  @override
  Future<List<String>> pages(Chapter chapter) async {
    final targetPath = chapter.id;
    final dir = Directory(targetPath);
    if (await dir.exists()) {
      final entities = await dir.list().toList();
      final files = entities
          .whereType<File>()
          .where((f) => CbzPackager.isImageFileName(f.path))
          .toList()
        ..sort((a, b) => CbzPackager.compareNatural(
              p.basename(a.path),
              p.basename(b.path),
            ));
      return [for (final f in files) f.uri.toString()];
    }

    final file = File(targetPath);
    if (await file.exists()) {
      final ext = p.extension(file.path).toLowerCase();
      if (ext == '.cbz' || ext == '.zip') {
        final cacheRoot = cacheDir ?? Directory.systemTemp;
        final keyHash = targetPath.hashCode.toRadixString(16);
        final extractDir = Directory(
          p.join(cacheRoot.path, 'koma_local_cbz_$keyHash'),
        );
        final extracted = await CbzPackager.extractCbzPages(
          cbzFile: file,
          destinationDir: extractDir,
        );
        return [for (final path in extracted) File(path).uri.toString()];
      }
    }
    return const [];
  }

  static double? _extractChapterNumber(String name) {
    final match = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(name);
    if (match == null) return null;
    return double.tryParse(match.group(1)!);
  }
}
