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
    this.pool = 'reader',
    this.generation = 0,
    this.maxWidth,
    this.fetchTag,
    this.cacheManager,
    this.service,
  });

  final String sourceId;
  final String url;

  /// Cache pool on the native side: `'reader'` (250 MB) or `'cover'` (150 MB).
  final String pool;

  /// Reload generation bumped on user retry taps. Any value `> 0` bypasses
  /// cached files (`forceRefresh: true`) and changes Flutter's `ImageCache`
  /// identity so the image re-downloads cleanly.
  final int generation;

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
    if (key.generation == 0) {
      final manager = key.cacheManager ?? DownloadAwareCacheManager.instance;
      if (manager is DownloadAwareCacheManager) {
        file = await manager.localFileForUrlAsync(key.url);
      }
    }

    if (file == null) {
      final extService = key.service ?? MihonExtensionService.instance;
      final path = await extService.fetchImageToFile(
        sourceId: key.sourceId,
        url: key.url,
        pool: key.pool,
        forceRefresh: key.generation > 0,
        tag: key.fetchTag,
      );
      if (path == null || path.isEmpty) {
        throw StateError('Native image proxy returned no file for ${key.url}');
      }
      file = File(path);
    }

    if (!await file.exists()) {
      throw StateError('Native image file does not exist: ${file.path}');
    }
    final length = await file.length();
    if (length == 0) {
      throw StateError('Native image file is empty: ${file.path}');
    }

    final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
    final targetWidth = key.maxWidth;
    if (targetWidth == null || targetWidth <= 0) {
      return decode(buffer);
    }
    return decode(
      buffer,
      getTargetSize: (int intrinsicWidth, int intrinsicHeight) {
        if (intrinsicWidth <= targetWidth) {
          return const ui.TargetImageSize();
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
