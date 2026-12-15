import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import 'reader_image_decode.dart';

/// Renders several images as ONE page by stacking them vertically.
///
/// external source uploads a page taller than 1500px as several stacked
/// chunks (a cap-tall head plus the remainder) and the site lists every
/// chunk as its own image. Rendering that list one image per page makes
/// the reader alternate between a whole page and a cropped sliver, so the
/// chunks are stacked back into the original page here.
///
/// Every chunk is resolved through [CachedNetworkImageProvider], so the
/// app's cache manager (including the offline download registry) and the
/// source's CDN headers keep working unchanged - and a page that is only
/// one image is served by that provider directly, with no stacking at all.
class StackedPageImageProvider extends ImageProvider<StackedPageImageProvider> {
  const StackedPageImageProvider({
    required this.urls,
    this.headers,
    this.cacheManager,
    this.generation = 0,
    this.maxWidth,
    this.maxHeight = kReaderMaxStackedHeight,
  });

  /// The chunk urls of the page, stacked top to bottom.
  final List<String> urls;

  /// CDN headers sent with every chunk request.
  final Map<String, String>? headers;

  /// The manager every chunk request goes through.
  final BaseCacheManager? cacheManager;

  /// Reload count of the page. A retry bumps it, which changes the
  /// provider's identity, so the image is resolved again.
  final int generation;

  /// Optional bounded decode width applied to every chunk and the merged page.
  final int? maxWidth;

  /// Maximum output texture height to stay within mobile GPU limits.
  final int maxHeight;

  @override
  Future<StackedPageImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) =>
      SynchronousFuture<StackedPageImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    StackedPageImageProvider key,
    ImageDecoderCallback decode,
  ) {
    final completer = _StackedPageCompleter();
    unawaited(_load(key, completer));
    return completer;
  }

  Future<void> _load(
    StackedPageImageProvider key,
    _StackedPageCompleter completer,
  ) async {
    final resolvedChunks = <ui.Image>[];
    try {
      final chunks = await Future.wait([
        for (final url in key.urls)
          _resolveImage(
            wrapReaderImageProvider(
              CachedNetworkImageProvider(
                url,
                headers: key.headers,
                cacheManager: key.cacheManager,
                cacheKey: key.generation == 0
                    ? null
                    : '$url#retry${key.generation}',
              ),
              maxWidth: key.maxWidth,
            ),
          ).then((img) {
            resolvedChunks.add(img);
            return img;
          }),
      ]);
      final merged = await stackImages(
        chunks,
        maxWidth: key.maxWidth,
        maxHeight: key.maxHeight,
      );
      completer.succeed(merged);
    } catch (error, stack) {
      completer.reportError(exception: error, stack: stack);
    } finally {
      // The listener owns the image it receives, so every resolved chunk is
      // ours to release once drawn — or if a sibling chunk failed.
      for (final chunk in resolvedChunks) {
        chunk.dispose();
      }
    }
  }

  /// Resolves one chunk to its decoded image.
  static Future<ui.Image> _resolveImage(ImageProvider provider) {
    final completer = Completer<ui.Image>();
    final stream = provider.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (ImageInfo info, bool synchronousCall) {
        stream.removeListener(listener);
        if (!completer.isCompleted) completer.complete(info.image);
      },
      onError: (Object error, StackTrace? stack) {
        stream.removeListener(listener);
        if (!completer.isCompleted) completer.completeError(error, stack);
      },
    );
    stream.addListener(listener);
    return completer.future;
  }

  @override
  bool operator ==(Object other) =>
      other is StackedPageImageProvider &&
      other.generation == generation &&
      other.maxWidth == maxWidth &&
      other.maxHeight == maxHeight &&
      other.cacheManager == cacheManager &&
      listEquals(other.urls, urls) &&
      mapEquals(other.headers, headers);

  @override
  int get hashCode => Object.hash(
        generation,
        maxWidth,
        maxHeight,
        cacheManager,
        Object.hashAll(urls),
        Object.hashAllUnordered(
          (headers ?? const <String, String>{}).entries
              .map((e) => Object.hash(e.key, e.value)),
        ),
      );

  @override
  String toString() =>
      '${objectRuntimeType(this, 'StackedPageImageProvider')}($urls)';
}

/// Stacks [images] vertically into a single image.
///
/// The result is as wide as the widest chunk and as tall as the sum of all
/// chunk heights - scaled proportionally if needed to stay within [maxWidth]
/// and [maxHeight].
Future<ui.Image> stackImages(
  List<ui.Image> images, {
  int? maxWidth,
  int? maxHeight,
}) async {
  if (images.isEmpty) {
    throw ArgumentError('stackImages needs at least one image');
  }
  var width = 0;
  var height = 0;
  for (final image in images) {
    if (image.width > width) width = image.width;
    height += image.height;
  }

  var scale = 1.0;
  if (maxWidth != null && maxWidth > 0 && width > maxWidth) {
    scale = maxWidth / width;
  }
  if (maxHeight != null && maxHeight > 0 && height * scale > maxHeight) {
    final hScale = maxHeight / height;
    if (hScale < scale) scale = hScale;
  }
  final targetWidth = (width * scale).round().clamp(1, width);
  final targetHeight = (height * scale).round().clamp(1, height);

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  var y = 0.0;
  for (final image in images) {
    final source = ui.Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    final dstW = image.width * scale;
    final dstH = image.height * scale;
    canvas.drawImageRect(
      image,
      source,
      ui.Rect.fromLTWH(0, y, dstW, dstH),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    y += dstH;
  }

  final picture = recorder.endRecording();
  try {
    return await picture.toImage(targetWidth, targetHeight);
  } finally {
    picture.dispose();
  }
}

/// Completer that publishes the merged page to the image stream.
class _StackedPageCompleter extends ImageStreamCompleter {
  /// Publishes the merged page.
  void succeed(ui.Image image) => setImage(ImageInfo(image: image, scale: 1.0));
}
