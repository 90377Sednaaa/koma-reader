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

  /// Bounded in-memory cache of local file paths already verified to exist on
  /// disk so repeated page builds avoid synchronous `File.existsSync()` syscalls
  /// on the UI isolate.
  final Set<String> _verifiedLocalPaths = <String>{};

  FileInfo _wrapLocalFile(File ioFile, String url) {
    // FileInfo's File type is the `file` package's interface, not
    // dart:io's - wrap the local path so consumers stay type-consistent.
    final pkg_file.File wrapped = _fs.file(ioFile.path);
    return FileInfo(wrapped, FileSource.Cache,
        DateTime.now().add(_farFuture), url);
  }

  Future<FileInfo?> _localInfoAsync(String url) async {
    final ioFile = await localFileForUrlAsync(url);
    if (ioFile == null) return null;
    return _wrapLocalFile(ioFile, url);
  }

  /// Resolves [url] to a downloaded local file on disk without blocking the UI
  /// thread on a synchronous `stat()` call.
  Future<File?> localFileForUrlAsync(String url) async {
    final dir = root;
    if (dir == null) return null;
    final relative = store.pathForUrl(url);
    if (relative == null) return null;
    final fullPath = '${dir.path}/$relative';
    final ioFile = File(fullPath);
    if (_verifiedLocalPaths.contains(fullPath)) return ioFile;
    if (!await ioFile.exists()) return null;
    if (_verifiedLocalPaths.length > 2000) _verifiedLocalPaths.clear();
    _verifiedLocalPaths.add(fullPath);
    return ioFile;
  }

  /// Synchronously resolves [url] to a downloaded local file on disk, or null
  /// when the URL is not part of an offline download.
  ///
  /// Uses [_verifiedLocalPaths] so once a file's existence is confirmed,
  /// subsequent builds perform zero synchronous disk I/O.
  File? localFileForUrl(String url) {
    final dir = root;
    if (dir == null) return null;
    final relative = store.pathForUrl(url);
    if (relative == null) return null;
    final fullPath = '${dir.path}/$relative';
    final ioFile = File(fullPath);
    if (_verifiedLocalPaths.contains(fullPath)) return ioFile;
    if (!ioFile.existsSync()) return null;
    if (_verifiedLocalPaths.length > 2000) _verifiedLocalPaths.clear();
    _verifiedLocalPaths.add(fullPath);
    return ioFile;
  }

  /// Evicts a path from the verified-existence cache if a file read fails
  /// (e.g. deleted externally or by download cleanup).
  void invalidateVerifiedPath(String path) {
    _verifiedLocalPaths.remove(path);
  }

  @override
  Future<FileInfo?> getFileFromCache(String key,
          {bool ignoreMemCache = false}) async =>
      await _localInfoAsync(key) ??
      await _fallback.getFileFromCache(key, ignoreMemCache: ignoreMemCache);

  @override
  Future<FileInfo?> getFileFromMemory(String key) async =>
      await _localInfoAsync(key) ?? await _fallback.getFileFromMemory(key);

  @override
  Stream<FileInfo> getFile(
    String url, {
    String? key,
    Map<String, String>? headers,
  }) async* {
    final local = await _localInfoAsync(url);
    if (local != null) {
      yield local;
      return;
    }
    yield* _fallback
        .getFileStream(
          url,
          key: key,
          headers: headers,
          withProgress: false,
        )
        .cast<FileInfo>();
  }

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) async* {
    final local = await _localInfoAsync(url);
    if (local != null) {
      yield local;
      return;
    }
    yield* _fallback.getFileStream(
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
    final local = await _localInfoAsync(url);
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
