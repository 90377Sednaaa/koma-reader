import 'dart:io';
import 'dart:typed_data';

import 'package:file/file.dart' as pkg_file;
import 'package:file/local.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import 'download_store.dart';
import 'koma_image_caches.dart';

/// Cache manager that serves downloaded chapters from disk BEFORE hitting
/// the network.
///
/// The reader hands every image request to a [BaseCacheManager]; this
/// wrapper resolves registry-backed urls ([DownloadStore.pathForUrl]) to
/// their local files and returns a real [FileInfo] with a far-future
/// validity, so downloaded pages render with zero network even in
/// airplane mode. Every other request (and every mutation) delegates to
/// the package-default manager.
///
/// Discovery: [instance] is set once in main.dart. ReaderScreen falls back
/// to it only when it was not given an explicit pageCacheManager, so
/// widget tests that inject stubs (or use the package default) keep
/// today's exact behavior.
class DownloadAwareCacheManager implements BaseCacheManager {
  DownloadAwareCacheManager({
    required this.store,
    Directory? root,
    Directory? Function()? rootProvider,
    BaseCacheManager? fallback,
  })  : assert(root != null || rootProvider != null,
            'Provide either an eager root or a rootProvider'),
        _root = root,
        _rootProvider = rootProvider,
        _fallback = fallback ?? KomaImageCaches.readerPages;

  /// The app-wide manager, wired in main.dart. Null in tests that never
  /// opt in.
  static DownloadAwareCacheManager? instance;

  final DownloadStore store;
  final Directory? _root;
  final Directory? Function()? _rootProvider;
  final BaseCacheManager _fallback;

  Directory? get root => _root ?? _rootProvider?.call();

  static const _farFuture = Duration(days: 3650);
  static const _fs = LocalFileSystem();

  FileInfo? _localInfo(String url) {
    final ioFile = localFileForUrl(url);
    if (ioFile == null) return null;
    // FileInfo's File type is the `file` package's interface, not
    // dart:io's - wrap the local path so consumers stay type-consistent.
    final pkg_file.File wrapped = _fs.file(ioFile.path);
    return FileInfo(wrapped, FileSource.Cache,
        DateTime.now().add(_farFuture), url);
  }

  /// Synchronously resolves [url] to a downloaded local file on disk, or null
  /// when the URL is not part of an offline download.
  File? localFileForUrl(String url) {
    final dir = root;
    if (dir == null) return null;
    final relative = store.pathForUrl(url);
    if (relative == null) return null;
    final ioFile = File('${dir.path}/$relative');
    if (!ioFile.existsSync()) return null;
    return ioFile;
  }

  @override
  Future<FileInfo?> getFileFromCache(String key,
          {bool ignoreMemCache = false}) async =>
      _localInfo(key) ??
      _fallback.getFileFromCache(key, ignoreMemCache: ignoreMemCache);

  @override
  Future<FileInfo?> getFileFromMemory(String key) async =>
      _localInfo(key) ?? _fallback.getFileFromMemory(key);

  @override
  Stream<FileInfo> getFile(
    String url, {
    String? key,
    Map<String, String>? headers,
  }) {
    final local = _localInfo(url);
    if (local != null) return Stream<FileInfo>.value(local);
    return _fallback.getFileStream(
      url,
      key: key,
      headers: headers,
      withProgress: false,
    ).cast<FileInfo>();
  }

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) {
    final local = _localInfo(url);
    if (local != null) return Stream<FileResponse>.value(local);
    return _fallback.getFileStream(
      url,
      key: key,
      headers: headers,
      withProgress: withProgress,
    );
  }

  @override
  Future<pkg_file.File> getSingleFile(
    String url, {
    String? key,
    Map<String, String>? headers,
  }) async {
    final local = _localInfo(url);
    if (local != null) return local.file;
    return _fallback.getSingleFile(
      url,
      key: key ?? url,
      headers: headers ?? const {},
    );
  }

  @override
  Future<FileInfo> downloadFile(
    String url, {
    String? key,
    Map<String, String>? authHeaders,
    bool force = false,
  }) =>
      _fallback.downloadFile(url,
          key: key, authHeaders: authHeaders, force: force);

  @override
  Future<pkg_file.File> putFile(
    String url,
    Uint8List fileBytes, {
    String? key,
    String? eTag,
    Duration maxAge = const Duration(days: 30),
    String fileExtension = 'file',
  }) =>
      _fallback.putFile(
        url,
        fileBytes,
        key: key,
        eTag: eTag,
        maxAge: maxAge,
        fileExtension: fileExtension,
      );

  @override
  Future<pkg_file.File> putFileStream(
    String url,
    Stream<List<int>> source, {
    String? key,
    String? eTag,
    Duration maxAge = const Duration(days: 30),
    String fileExtension = 'file',
  }) =>
      _fallback.putFileStream(
        url,
        source,
        key: key,
        eTag: eTag,
        maxAge: maxAge,
        fileExtension: fileExtension,
      );

  @override
  Future<void> removeFile(String key) => _fallback.removeFile(key);

  @override
  Future<void> emptyCache() => _fallback.emptyCache();

  @override
  Future<void> dispose() => _fallback.dispose();
}
