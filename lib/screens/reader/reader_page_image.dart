import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../../models/reader_scale_type.dart';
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
  });

  final double? progress;
  final String label;

  @override
  Widget build(BuildContext context) {
    final accent = context.komaColors.primary;
    return ColoredBox(
      key: const ValueKey('reader_page_loading'),
      color: readerPagePlaceholder,
      child: Center(
        child: KomaCircularProgressIndicator(
          value: progress?.clamp(0.0, 1.0),
          wavy: false,
          size: 38,
          strokeWidth: 3.4,
          color: accent,
          trackColor: Colors.white.withValues(alpha: 0.14),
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
    this.colorFilter,
    this.onPageError,
    this.onPageSettled,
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

  @override
  Widget build(BuildContext context) {
    if (urls.isEmpty || (urls.length == 1 && urls.first.isEmpty)) {
      return const _PagePlaceholder();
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
        filterQuality: FilterQuality.medium,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded) {
            onPageSettled?.call();
            return child;
          }
          if (frame != null) {
            onPageSettled?.call();
            return _SmoothImageReveal(child: child);
          }
          return _PagePlaceholder(aspectRatio: knownAspectRatio);
        },
        errorBuilder: (context, error, stack) {
          onPageError?.call();
          onPageSettled?.call();
          return SizedBox(
            width: double.infinity,
            height: 300,
            child: ReaderPageRetryView(
              buttonKey: retryButtonKey,
              containerKey: retryContainerKey,
            ),
          );
        },
      ));
    }
    final url = urls.first;
    final Widget imageWidget;
    if (canUseNativeMihonImageFetch(nativeSourceId, url)) {
      final provider = MihonNativeImageProvider(
        sourceId: nativeSourceId!,
        url: url,
        pool: 'reader',
        generation: generation,
        maxWidth: memCacheWidth,
        fetchTag: fetchTag,
        cacheManager: cacheManager,
      );
      final previewProvider = buildReaderPreviewImageProvider(provider);
      imageWidget = Image(
        key: ValueKey('$url#$generation'),
        image: provider,
        fit: fit,
        filterQuality: FilterQuality.medium,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded) {
            onPageSettled?.call();
            return child;
          }
          if (frame != null) {
            onPageSettled?.call();
            return _SmoothImageReveal(
              previewProvider: previewProvider,
              fit: fit,
              child: child,
            );
          }
          return _VerticalPreviewPlaceholder(
            aspectRatio: knownAspectRatio,
            previewProvider: previewProvider,
            fit: fit,
          );
        },
        errorBuilder: (context, error, stack) {
          onPageError?.call();
          onPageSettled?.call();
          return SizedBox(
            width: double.infinity,
            height: 300,
            child: ReaderPageRetryView(
              buttonKey: retryButtonKey,
              containerKey: retryContainerKey,
            ),
          );
        },
      );
    } else {
      imageWidget = CachedNetworkImage(
        key: ValueKey('$url#$generation'),
        imageUrl: url,
        cacheKey: generation == 0 ? null : '$url#retry$generation',
        httpHeaders: headers,
        cacheManager: cacheManager,
        memCacheWidth: memCacheWidth,
        fit: fit,
        filterQuality: FilterQuality.medium,
        fadeInDuration: kReaderPageRevealDuration,
        fadeInCurve: Curves.easeOut,
        imageBuilder: (_, imageProvider) {
          onPageSettled?.call();
          return Image(
            image: imageProvider,
            fit: fit,
            filterQuality: FilterQuality.medium,
          );
        },
        progressIndicatorBuilder: (_, _, progress) => _PagePlaceholder(
          progress: progress.progress,
          aspectRatio: knownAspectRatio,
        ),
        errorWidget: (_, _, _) {
          onPageError?.call();
          onPageSettled?.call();
          return SizedBox(
            width: double.infinity,
            height: 300,
            child: ReaderPageRetryView(
              buttonKey: retryButtonKey,
              containerKey: retryContainerKey,
            ),
          );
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
  });

  final double? progress;
  final double? aspectRatio;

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
    return SizedBox(
      width: double.infinity,
      height: height,
      child: ColoredBox(
        color: readerPagePlaceholder,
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
                      trackColor: Colors.white.withValues(alpha: 0.14),
                    ),
              if (percent != null) ...[
                const SizedBox(height: 8),
                Text(
                  '$percent%',
                  style: const TextStyle(
                    color: readerMuted,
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

/// Vertical-mode placeholder that paints a fast low-res preview decode under
/// the spinner while the full-resolution page finishes decoding.
class _VerticalPreviewPlaceholder extends StatelessWidget {
  const _VerticalPreviewPlaceholder({
    this.aspectRatio,
    this.previewProvider,
    this.fit = BoxFit.contain,
  });

  final double? aspectRatio;
  final ImageProvider? previewProvider;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final provider = previewProvider;
    if (provider == null) {
      return _PagePlaceholder(aspectRatio: aspectRatio);
    }
    final height = _PagePlaceholder.resolvedHeight(context, aspectRatio);
    return SizedBox(
      width: double.infinity,
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _PagePlaceholder(aspectRatio: aspectRatio),
          Image(
            image: provider,
            fit: fit,
            filterQuality: FilterQuality.low,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

/// One-shot smooth opacity reveal for asynchronously decoded vertical images.
class _SmoothImageReveal extends StatefulWidget {
  const _SmoothImageReveal({
    required this.child,
    this.previewProvider,
    this.fit = BoxFit.contain,
  });

  final Widget child;
  final ImageProvider? previewProvider;
  final BoxFit fit;

  @override
  State<_SmoothImageReveal> createState() => _SmoothImageRevealState();
}

class _SmoothImageRevealState extends State<_SmoothImageReveal> {
  bool _visible = false;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_visible) {
        setState(() => _visible = true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_completed) return widget.child;
    final preview = widget.previewProvider;
    final animated = AnimatedOpacity(
      opacity: _visible ? 1.0 : 0.0,
      duration: kReaderPageRevealDuration,
      curve: Curves.easeOut,
      onEnd: () {
        if (mounted && !_completed) {
          setState(() => _completed = true);
        }
      },
      child: widget.child,
    );
    if (preview == null) return animated;
    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          child: Image(
            image: preview,
            fit: widget.fit,
            filterQuality: FilterQuality.low,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
        animated,
      ],
    );
  }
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
