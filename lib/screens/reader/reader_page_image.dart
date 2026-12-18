import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../../models/reader_scale_type.dart';
import '../../services/download_cache_manager.dart';
import '../../services/mihon/mihon_native_image_provider.dart';
import '../../theme/app_theme.dart';
import '../../widgets/koma_expressive_progress.dart';
import 'reader_image_decode.dart';
import 'stacked_page_provider.dart';
import 'tall_strip_splitter.dart';

/// Fixed on-canvas tones shared by the reader's page renderer. The reader
/// stays a pinned-dark environment in every theme - pages sit on a black
/// canvas - so these keep literal colors rather than palette lookups that
/// would go near-black-on-black in Light mode.
const Color readerMuted = Color(0xFF9AA0A6);
const Color readerPagePlaceholder = Color(0xFF1A1C23);

/// A 1x1 transparent PNG.
///
/// Used as the image provider for a page whose URLs have not arrived yet.
/// `CachedNetworkImageProvider('')` is an invalid provider that fails
/// immediately, and photo_view's ImageWrapper can then rebuild with a null
/// image size and throw. A real (if invisible) image never takes that path.
final Uint8List kTransparentPixel = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

/// Byte progress as a 0..1 fraction, or null when the total size is unknown.
///
/// Shared by both reader modes so a 40%-downloaded page reads the same in
/// the paged gallery and in the vertical strip. A CDN that omits
/// Content-Length reports a null total; that is an unknown, not zero.
double? readerLoadProgress(int loaded, int? total) {
  if (total == null || total <= 0) return null;
  final value = loaded / total;
  if (!value.isFinite) return null;
  return value.clamp(0.0, 1.0);
}

/// Expressive circular loading affordance for the paged reader.
///
/// Uses the standard (non-wavy) [KomaCircularProgressIndicator] centered on the
/// dark page placeholder. The reader is the one surface where the indicator
/// animates next to a decoding page, so it stays on the flat arc: one ticker
/// and a single `drawArc` instead of a second wave ticker and a 100+ point
/// path, and it matches the flat variant every other Koma screen uses.
class ReaderPageLoading extends StatelessWidget {
  const ReaderPageLoading({
    super.key,
    this.progress,
    this.label = '',
    this.backgroundColor,
  });

  final double? progress;
  final String label;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final accent = context.komaColors.primary;
    final bg = backgroundColor ?? readerPagePlaceholder;
    final isLight = bg.computeLuminance() > 0.5;
    return ColoredBox(
      key: const ValueKey('reader_page_loading'),
      color: bg,
      child: Center(
        child: KomaCircularProgressIndicator(
          value: progress?.clamp(0.0, 1.0),
          wavy: false,
          size: 38,
          strokeWidth: 3.4,
          color: accent,
          trackColor: (isLight ? Colors.black : Colors.white)
              .withValues(alpha: 0.14),
        ),
      ),
    );
  }
}

/// One chapter page image with the failure affordance built in.
///
/// [generation] is the page's reload count: every retry tap bumps it, which
/// changes the provider's cache identity (`cacheKey ?? url` is what the
/// image cache and photo_view compare) so the load is re-attempted even
/// though the url itself is unchanged.
class ReaderPageImage extends StatelessWidget {
  const ReaderPageImage({
    super.key,
    required this.urls,
    this.headers,
    this.cacheManager,
    this.nativeSourceId,
    this.fetchTag,
    this.generation = 0,
    this.fit = BoxFit.contain,
    this.scaleType = ReaderScaleType.fitScreen,
    this.splitTallStrips = false,
    this.backgroundColor,
    this.colorFilter,
    this.onPageError,
    this.onPageSettled,
    this.suppressError = false,
    required this.retryButtonKey,
    this.retryContainerKey,
  });

  /// The image chunks of the page, stacked top to bottom.
  ///
  /// A page is normally one image. Some sources upload a page as several
  /// stacked chunks - external source's uploader splits anything taller than
  /// 1500px - and those chunks are joined back into the original page
  /// before they are drawn.
  final List<String> urls;

  final Map<String, String>? headers;
  final BaseCacheManager? cacheManager;

  /// When non-null on Android, routes image downloads through the extension's
  /// native OkHttp disk-file proxy ([MihonNativeImageProvider]).
  final String? nativeSourceId;

  /// Optional cancellation tag forwarded to the native OkHttp proxy.
  final String? fetchTag;

  final int generation;
  final BoxFit fit;
  final ReaderScaleType scaleType;
  final bool splitTallStrips;
  final Color? backgroundColor;

  /// Optional per-page color filter applied directly to this page's image
  /// subtree instead of wrapping the entire vertical strip in a saveLayer.
  final ColorFilter? colorFilter;

  /// Called when the page renders its failure state. Invoked during build,
  /// so receivers must only do un-notified bookkeeping (the reader's tap
  /// catcher reads that state at tap time to route the retry).
  final VoidCallback? onPageError;

  /// Called once the page image either finishes decoding or fails, allowing
  /// Chunk-1 prefetch priority to release background slots.
  final VoidCallback? onPageSettled;

  /// While true the failure body is replaced by the loading placeholder.
  ///
  /// `Image` keeps its last error until a new frame decodes, so a retried page
  /// would otherwise keep showing "Page failed to load" for the whole reload -
  /// the retry tap looking like it did nothing. The reader sets this for pages
  /// whose retry is in flight.
  final bool suppressError;

  final Key retryButtonKey;
  final GlobalKey? retryContainerKey;

  Widget _applyColorFilter(Widget child) {
    final filter = colorFilter;
    if (filter == null) return child;
    return ColorFiltered(
      key: const ValueKey('reader_color_filter_layer'),
      colorFilter: filter,
      child: child,
    );
  }

  /// The body shown when the image fails - or the loader, while a retry the
  /// reader just asked for is still in flight.
  Widget _failureBody(double? aspectRatio) {
    if (suppressError) {
      return _PagePlaceholder(
        aspectRatio: aspectRatio,
        backgroundColor: backgroundColor,
      );
    }
    return SizedBox(
      width: double.infinity,
      height: 300,
      child: ReaderPageRetryView(
        buttonKey: retryButtonKey,
        containerKey: retryContainerKey,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (urls.isEmpty || (urls.length == 1 && urls.first.isEmpty)) {
      return _PagePlaceholder(backgroundColor: backgroundColor);
    }
    final primaryUrl = urls.first;
    final knownAspectRatio = ReaderPageAspectRatioCache.peek(primaryUrl);
    final memCacheWidth = readerDecodeWidth(context, scaleType: scaleType);
    if (urls.length > 1) {
      return _applyColorFilter(Image(
        image: StackedPageImageProvider(
          urls: urls,
          headers: headers,
          cacheManager: cacheManager,
          generation: generation,
          maxWidth: memCacheWidth,
        ),
        fit: fit,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) {
            onPageSettled?.call();
            return child;
          }
          return _PagePlaceholder(
            aspectRatio: knownAspectRatio,
            backgroundColor: backgroundColor,
          );
        },
        errorBuilder: (context, error, stack) {
          onPageError?.call();
          onPageSettled?.call();
          return _failureBody(knownAspectRatio);
        },
      ));
    }
    final url = urls.first;
    final File? localFile = _resolveLocalFile(url, cacheManager);
    final Widget imageWidget;
    if (localFile != null) {
      // Offline / downloaded page: decode directly from disk via FileImage
      // without triggering network providers, preview double-decodes, or a
      // loading spinner.
      final provider = wrapReaderImageProvider(
        FileImage(localFile),
        maxWidth: memCacheWidth,
      );
      imageWidget = Image(
        key: ValueKey('$url#$generation'),
        image: provider,
        fit: fit,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) {
            onPageSettled?.call();
            return child;
          }
          return SizedBox(
            width: double.infinity,
            height: _PagePlaceholder.resolvedHeight(context, knownAspectRatio),
          );
        },
        errorBuilder: (context, error, stack) {
          onPageError?.call();
          onPageSettled?.call();
          return _failureBody(knownAspectRatio);
        },
      );
    } else if (canUseNativeMihonImageFetch(nativeSourceId, url)) {
      final provider = MihonNativeImageProvider(
        sourceId: nativeSourceId!,
        url: url,
        pool: 'reader',
        generation: generation,
        maxWidth: memCacheWidth,
        fetchTag: fetchTag,
        cacheManager: cacheManager,
      );
      imageWidget = Image(
        key: ValueKey('$url#$generation'),
        image: provider,
        fit: fit,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) {
            onPageSettled?.call();
            return child;
          }
          return _PagePlaceholder(
            aspectRatio: knownAspectRatio,
            backgroundColor: backgroundColor,
          );
        },
        errorBuilder: (context, error, stack) {
          onPageError?.call();
          onPageSettled?.call();
          return _failureBody(knownAspectRatio);
        },
      );
    } else {
      // Decode directly via CachedNetworkImageProvider wrapped in ResizeImage
      // so the page decodes ONCE at bounded resolution and shares the exact
      // same ImageCache key with prefetched images (passing imageBuilder to
      // CachedNetworkImage discarded OctoImage's ResizeImage and re-decoded
      // the raw image at full native resolution).
      final provider = wrapReaderImageProvider(
        CachedNetworkImageProvider(
          url,
          cacheKey: generation == 0 ? null : '$url#retry$generation',
          headers: headers,
          cacheManager: cacheManager,
        ),
        maxWidth: memCacheWidth,
      );
      imageWidget = Image(
        key: ValueKey('$url#$generation'),
        image: provider,
        fit: fit,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) {
            onPageSettled?.call();
            return child;
          }
          return _PagePlaceholder(
            aspectRatio: knownAspectRatio,
            backgroundColor: backgroundColor,
          );
        },
        loadingBuilder: (context, child, loadingProgress) {
          if (loadingProgress == null) return child;
          final expected = loadingProgress.expectedTotalBytes;
          final progress = expected != null && expected > 0
              ? loadingProgress.cumulativeBytesLoaded / expected
              : null;
          return _PagePlaceholder(
            progress: progress,
            aspectRatio: knownAspectRatio,
            backgroundColor: backgroundColor,
          );
        },
        errorBuilder: (_, _, _) {
          onPageError?.call();
          onPageSettled?.call();
          return _failureBody(knownAspectRatio);
        },
      );
    }
    if (!splitTallStrips || url.isEmpty) {
      return _applyColorFilter(imageWidget);
    }
    return _applyColorFilter(TallStripAwareImage(
      url: url,
      cacheManager: cacheManager,
      headers: headers,
      nativeSourceId: nativeSourceId,
      fetchTag: fetchTag,
      fallback: imageWidget,
    ));
  }
}

/// The in-flight loader shown while a page image downloads.
class _PageSpinner extends StatelessWidget {
  const _PageSpinner();

  @override
  Widget build(BuildContext context) {
    return KomaCircularProgressIndicator(
      wavy: false,
      size: 28,
      strokeWidth: 2.8,
      color: context.komaColors.primary,
    );
  }
}

/// In-flight placeholder for a vertical page tile.
///
/// Sizes itself from the persisted per-URL [aspectRatio] on re-reads so the
/// vertical list does not jump when images decode, or falls back to the
/// viewport height on first reads (matching Mihon's `WebtoonPageHolder`
/// `parentHeight`) rather than a cramped 400px stub.
class _PagePlaceholder extends StatelessWidget {
  const _PagePlaceholder({
    this.progress,
    this.aspectRatio,
    this.backgroundColor,
  });

  final double? progress;
  final double? aspectRatio;
  final Color? backgroundColor;

  static double resolvedHeight(BuildContext context, double? aspectRatio) {
    final size = MediaQuery.maybeSizeOf(context);
    final fallbackHeight = defaultVerticalPagePlaceholderHeight(size);
    if (aspectRatio != null &&
        aspectRatio.isFinite &&
        aspectRatio > 0 &&
        size != null &&
        size.width > 0) {
      return (size.width * aspectRatio).clamp(240.0, fallbackHeight * 3.0);
    }
    return fallbackHeight;
  }

  @override
  Widget build(BuildContext context) {
    final value = progress?.clamp(0.0, 1.0);
    final percent = value == null ? null : (value * 100).round();
    final height = resolvedHeight(context, aspectRatio);
    final bg = backgroundColor ?? readerPagePlaceholder;
    final isLight = bg.computeLuminance() > 0.5;
    return SizedBox(
      width: double.infinity,
      height: height,
      child: ColoredBox(
        color: bg,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              value == null
                  ? const _PageSpinner()
                  : KomaCircularProgressIndicator(
                      value: value,
                      wavy: false,
                      size: 28,
                      strokeWidth: 2.5,
                      color: context.komaColors.primary,
                      trackColor: (isLight ? Colors.black : Colors.white)
                          .withValues(alpha: 0.14),
                    ),
              if (percent != null) ...[
                const SizedBox(height: 8),
                Text(
                  '$percent%',
                  style: TextStyle(
                    color: isLight ? Colors.black54 : readerMuted,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

File? _resolveLocalFile(String url, BaseCacheManager? cacheManager) {
  if (url.startsWith('file://')) {
    try {
      final file = File.fromUri(Uri.parse(url));
      return file;
    } catch (_) {
      return null;
    }
  }
  final manager = cacheManager ?? DownloadAwareCacheManager.instance;
  if (manager is DownloadAwareCacheManager) {
    return manager.localFileForUrl(url);
  }
  return null;
}

/// Shared failed-page body: icon, message and the Retry pill (both reader
/// modes render this). The pill is deliberately NOT a real button - the
/// reader's full-screen tap catcher sits above the page body and wins the
/// gesture arena, so IT performs the retry on tap (see `_onCanvasTap` in
/// reader_screen.dart); the pill is the visible affordance for that.
class ReaderPageRetryView extends StatelessWidget {
  const ReaderPageRetryView({
    super.key,
    required this.buttonKey,
    this.containerKey,
  });

  final Key buttonKey;
  final GlobalKey? containerKey;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: containerKey,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.broken_image_rounded,
              size: 42, color: readerMuted),
          const SizedBox(height: 10),
          const Text(
            'Page failed to load',
            style: TextStyle(color: readerMuted, fontSize: 12.5),
          ),
          const SizedBox(height: 14),
          ReaderRetryPill(key: buttonKey),
        ],
      ),
    );
  }
}

/// Pill-styled Retry affordance (reader's GlowButton rhythm). Tap handling
/// lives in the reader's tap catcher, not here.
class ReaderRetryPill extends StatelessWidget {
  const ReaderRetryPill({super.key});

  @override
  Widget build(BuildContext context) {
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
      decoration: BoxDecoration(
        color: context.komaColors.primary,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.refresh_rounded, size: 17, color: onPrimary),
          const SizedBox(width: 8),
          Text(
            'Retry',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: onPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
