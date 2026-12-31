import 'dart:collection';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../download_cache_manager.dart';
import 'mihon_extension_service.dart';

/// Whether [url] for a Mihon extension [sourceId] should be fetched through
/// the native Android OkHttp disk-file image proxy rather than Dart HTTP.
bool canUseNativeMihonImageFetch(String? sourceId, String url) {
  if (sourceId == null || sourceId.isEmpty) return false;
  if (!MihonExtensionService.isNativeAndroidHost) {
    return false;
  }
  return url.startsWith('http://') || url.startsWith('https://');
}

/// [ImageProvider] that serves Mihon extension images via the native Android
/// `OkHttp` disk-file proxy ([MihonExtensionService.fetchImageToFile]),
/// checking offline [DownloadAwareCacheManager] files first so downloaded
/// chapters remain 100% offline with zero native channel overhead.
///
/// Running image downloads through the extension's own `OkHttpClient` gives
/// HTTP/2 multiplexing, DoH, `CloudflareInterceptor` cookie sync, and custom
/// extension image-descrambling interceptors natively, while handing Dart a
/// local file path decoded directly via [ui.ImmutableBuffer.fromFilePath].
class MihonNativeImageProvider
    extends ImageProvider<MihonNativeImageProvider> {
  const MihonNativeImageProvider({
    required this.sourceId,
    required this.url,
    this.pageUrl,
    this.pageIndex = 0,
    this.pool = 'reader',
    this.generation = 0,
    this.maxWidth,
    this.fetchTag,
    this.cacheManager,
    this.service,
  });

  final String sourceId;
  final String url;

  /// Original chapter-page HTML URL (when known), forwarded to `HttpSource.imageRequest`.
  final String? pageUrl;

  /// Original 0-based page index, forwarded to `HttpSource.imageRequest`.
  final int pageIndex;

  /// Cache pool on the native side: `'reader'` (250 MB) or `'cover'` (150 MB).
  final String pool;

  /// Reload generation bumped on user retry taps. Any value `> 0` bypasses
  /// cached files (`forceRefresh: true`) and changes Flutter's `ImageCache`
  /// identity so the image re-downloads cleanly.
  final int generation;

  static const int _maxTrackedPaths = 256;
  static final LinkedHashMap<String, String> _resolvedPaths =
      LinkedHashMap<String, String>();
  static final LinkedHashMap<String, ui.Size> _intrinsicSizes =
      LinkedHashMap<String, ui.Size>();

  /// Returns the most recently resolved on-disk cache path for [provider], if
  /// known, so native helpers (e.g. border-crop thumbnail scanning) can read
  /// the disk file directly without a GPU texture readback.
  static String? resolvedFilePathFor(MihonNativeImageProvider provider) =>
      _resolvedPaths['${provider.sourceId}|${provider.pool}|${provider.url}'];

  /// Returns the cached disk path for ([sourceId], [pool], [url]) if already
  /// resolved in this session, avoiding duplicate `fetchImageToFile` IPCs.
  static String? resolvedFilePathForUrl(
    String sourceId,
    String url, {
    String pool = 'reader',
  }) =>
      _resolvedPaths['$sourceId|$pool|$url'];

  /// Returns the decoded intrinsic image dimensions for [url] if observed
  /// during codec initialization (`getTargetSize`), allowing vertical strip
  /// handling to skip native `BitmapRegionDecoder` probes for standard pages.
  static ui.Size? intrinsicSizeForUrl(String url) => _intrinsicSizes[url];

  @visibleForTesting
  static void recordIntrinsicSizeForTesting(String url, ui.Size size) {
    _rememberIntrinsicSize(url, size);
  }

  static void _rememberIntrinsicSize(String url, ui.Size size) {
    if (url.isEmpty || size.width <= 0 || size.height <= 0) return;
    _intrinsicSizes.remove(url);
    _intrinsicSizes[url] = size;
    while (_intrinsicSizes.length > _maxTrackedPaths) {
      _intrinsicSizes.remove(_intrinsicSizes.keys.first);
    }
  }

  /// Records a native disk cache [path] for ([sourceId], [pool], [url]) so
  /// subsequent decodes (e.g. after disk-only prefetching) open the file
  /// directly via [ui.ImmutableBuffer.fromFilePath] with zero MethodChannel IPC.
  static void rememberResolvedPathForUrl(
    String sourceId,
    String url,
    String path, {
    String pool = 'reader',
  }) {
    if (sourceId.isEmpty || url.isEmpty || path.isEmpty) return;
    final k = '$sourceId|$pool|$url';
    _resolvedPaths.remove(k);
    _resolvedPaths[k] = path;
    while (_resolvedPaths.length > _maxTrackedPaths) {
      _resolvedPaths.remove(_resolvedPaths.keys.first);
    }
  }

  /// Drops a single tracked disk path after a file-not-found or retry.
  static void forgetResolvedPathForUrl(
    String sourceId,
    String url, {
    String pool = 'reader',
  }) {
    _resolvedPaths.remove('$sourceId|$pool|$url');
  }

  static void _rememberResolvedPath(MihonNativeImageProvider key, String path) {
    rememberResolvedPathForUrl(
      key.sourceId,
      key.url,
      path,
      pool: key.pool,
    );
  }

  /// Drops tracked disk paths (all pools when [pool] is null, or a single pool
  /// such as `'cover'` / `'reader'`) whenever native cache files are cleared.
  static void clearResolvedPaths({String? pool}) {
    if (pool == null) {
      _resolvedPaths.clear();
      _intrinsicSizes.clear();
      return;
    }
    final marker = '|$pool|';
    _resolvedPaths.removeWhere((k, _) => k.contains(marker));
    if (pool == 'reader') {
      _intrinsicSizes.clear();
    }
  }

  /// Optional maximum decoded width in physical pixels.
  final int? maxWidth;

  /// Optional cancellation tag (e.g. chapter key) forwarded to native OkHttp.
  /// Excluded from [operator ==] and [hashCode] so cache identity stays stable.
  final String? fetchTag;

  /// Optional cache manager checked for offline downloaded files before
  /// hitting the native network proxy.
  final BaseCacheManager? cacheManager;

  /// Optional service override for unit/widget tests.
  final MihonExtensionService? service;

  @override
  Future<MihonNativeImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) =>
      SynchronousFuture<MihonNativeImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    MihonNativeImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, decode),
      scale: 1.0,
      debugLabel: key.url,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<MihonNativeImageProvider>('Image key', key),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(
    MihonNativeImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    File? file;
    DownloadAwareCacheManager? localManager;
    var fromDownloadStore = false;
    var fromResolvedPathCache = false;
    if (key.generation == 0) {
      final manager = key.cacheManager ?? DownloadAwareCacheManager.instance;
      if (manager is DownloadAwareCacheManager) {
        localManager = manager;
        file = await manager.localFileForUrlAsync(key.url);
        fromDownloadStore = file != null;
      }
      if (file == null) {
        final cachedPath = resolvedFilePathForUrl(
          key.sourceId,
          key.url,
          pool: key.pool,
        );
        if (cachedPath != null && cachedPath.isNotEmpty) {
          file = File(cachedPath);
          fromResolvedPathCache = true;
        }
      }
    }

    Future<File> fetchFromNative({bool forceRefresh = false}) async {
      final extService = key.service ?? MihonExtensionService.instance;
      final path = await extService.fetchImageToFile(
        sourceId: key.sourceId,
        url: key.url,
        pageUrl: key.pageUrl,
        pageIndex: key.pageIndex,
        pool: key.pool,
        forceRefresh: forceRefresh || key.generation > 0,
        tag: key.fetchTag,
      );
      if (path == null || path.isEmpty) {
        throw StateError('Native image proxy returned no file for ${key.url}');
      }
      return File(path);
    }

    file ??= await fetchFromNative();

    ui.ImmutableBuffer buffer;
    try {
      buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
    } catch (_) {
      if (fromDownloadStore && localManager != null) {
        // The cached local path vanished from disk; drop the stale verified
        // entry and fall back to fetching from the native source.
        localManager.invalidateVerifiedPath(file.path);
      }
      if (fromResolvedPathCache) {
        forgetResolvedPathForUrl(key.sourceId, key.url, pool: key.pool);
      }
      // Also handles the race where async NativeImageCache LRU trimming
      // evicted the returned file right before ImmutableBuffer opened it.
      file = await fetchFromNative(
        forceRefresh: !fromDownloadStore && !fromResolvedPathCache,
      );
      try {
        buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
      } catch (e2) {
        throw StateError(
          'Native image file does not exist: ${file.path} ($e2)',
        );
      }
    }
    if (buffer.length == 0) {
      buffer.dispose();
      if (fromResolvedPathCache) {
        forgetResolvedPathForUrl(key.sourceId, key.url, pool: key.pool);
      }
      throw StateError('Native image file is empty: ${file.path}');
    }
    _rememberResolvedPath(key, file.path);
    final targetWidth = key.maxWidth;
    return decode(
      buffer,
      getTargetSize: (int intrinsicWidth, int intrinsicHeight) {
        if (intrinsicWidth > 0 && intrinsicHeight > 0) {
          _rememberIntrinsicSize(
            key.url,
            ui.Size(intrinsicWidth.toDouble(), intrinsicHeight.toDouble()),
          );
        }
        // Bound both width (targetWidth when set) and GPU-safe height (8192px)
        // so tall narrow strips cannot allocate multi-dozen-MB textures or
        // overflow mobile GL_MAX_TEXTURE_SIZE.
        const maxDecodeHeight = 8192;
        final hasTargetWidth = targetWidth != null && targetWidth > 0;
        final exceedsWidth = hasTargetWidth && intrinsicWidth > targetWidth;
        final exceedsHeight = intrinsicHeight > maxDecodeHeight;
        if (!exceedsWidth && !exceedsHeight) {
          return const ui.TargetImageSize();
        }
        final scaleW = exceedsWidth ? targetWidth / intrinsicWidth : 1.0;
        final scaleH = exceedsHeight ? maxDecodeHeight / intrinsicHeight : 1.0;
        if (scaleH < scaleW) {
          return const ui.TargetImageSize(height: maxDecodeHeight);
        }
        return ui.TargetImageSize(width: targetWidth);
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MihonNativeImageProvider &&
      other.sourceId == sourceId &&
      other.url == url &&
      other.pool == pool &&
      other.generation == generation &&
      other.maxWidth == maxWidth &&
      other.cacheManager == cacheManager &&
      other.service == service;

  @override
  int get hashCode => Object.hash(
        sourceId,
        url,
        pool,
        generation,
        maxWidth,
        cacheManager,
        service,
      );

  @override
  String toString() =>
      '${objectRuntimeType(this, 'MihonNativeImageProvider')}($sourceId, $url, gen=$generation)';
}
