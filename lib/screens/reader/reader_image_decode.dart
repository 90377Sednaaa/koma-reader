import 'package:flutter/widgets.dart';

import '../../models/reader_scale_type.dart';

/// Minimum and maximum decoded pixel width for bounded reader images.
///
/// Bounding the decode width preserves crisp text at typical zoom while
/// preventing 4K–6K scanlation/manhwa panels from spiking GPU texture memory
/// or causing Android low-memory kills during long reading sessions.
///
/// The ceiling is deliberately below the panel's native width. A 1080p phone
/// asks for `1080 * 1.5 = 1620 px`, which decodes to roughly 15.5 MB of RGBA
/// per page instead of the 28 MB a 2160 px decode costs. That difference is
/// what decides whether the 180 MB `ImageCache` (`main.dart`) holds six pages
/// or eleven: the reader's prefetch window is `current + 1..+5`, one page
/// behind, and a four-page next-chapter head, so six pages is *smaller than
/// the working set* and every prefetch evicts the page the reader is about to
/// swipe to. Eleven pages fits the window with room to spare, and the cost is
/// only visible past ~1.5x zoom, where manga line art is already being
/// resampled by the display.
const int kReaderMinDecodeWidth = 1080;
const int kReaderMaxDecodeWidth = 1800;

/// Maximum GPU texture height for merged multi-chunk stacked pages.
const int kReaderMaxStackedHeight = 8192;

/// How many device pixels of source image to keep per logical pixel of
/// viewport width.
///
/// `1.5` leaves real pixels for a 1.5x pinch (panel inspection) while keeping
/// a page inside the memory budget that lets the prefetch window stay warm.
/// Raising this trades cache capacity for deep-zoom sharpness almost linearly:
/// every extra 0.1 of headroom costs about 2 MB per page and roughly half a
/// page of cache capacity.
const double kReaderDecodeZoomHeadroom = 1.5;

/// Computes the target decoded pixel width for reader page images.
///
/// Returns `null` when [scaleType] is [ReaderScaleType.originalSize] (where
/// the user explicitly opted into full native pixel dimensions) or when no
/// valid viewport width is available.
int? readerDecodeWidth(
  BuildContext context, {
  ReaderScaleType scaleType = ReaderScaleType.fitScreen,
  double zoomHeadroom = kReaderDecodeZoomHeadroom,
}) {
  if (scaleType == ReaderScaleType.originalSize) return null;
  final mq = MediaQuery.maybeOf(context);
  if (mq == null || mq.size.width <= 0) return null;
  return readerDecodeWidthForMetrics(
    logicalWidth: mq.size.width,
    devicePixelRatio: mq.devicePixelRatio,
    scaleType: scaleType,
    zoomHeadroom: zoomHeadroom,
  );
}

/// Pure, widget-free variant of [readerDecodeWidth] for deterministic tests
/// and stacked-page calculations.
int? readerDecodeWidthForMetrics({
  required double logicalWidth,
  required double devicePixelRatio,
  ReaderScaleType scaleType = ReaderScaleType.fitScreen,
  double zoomHeadroom = kReaderDecodeZoomHeadroom,
}) {
  if (scaleType == ReaderScaleType.originalSize) return null;
  if (logicalWidth <= 0 || devicePixelRatio <= 0) return null;
  return (logicalWidth * devicePixelRatio * zoomHeadroom)
      .round()
      .clamp(kReaderMinDecodeWidth, kReaderMaxDecodeWidth);
}

/// Wraps [provider] in [ResizeImage.resizeIfNeeded] using [maxWidth] so that
/// prefetched pages, horizontal paged views, and vertical strips share the
/// exact same [ImageCache] key and bounded decode resolution.
///
/// Leaves [MemoryImage] (e.g. 1×1 transparent placeholder) unwrapped.
ImageProvider wrapReaderImageProvider(
  ImageProvider provider, {
  int? maxWidth,
}) {
  if (maxWidth == null || maxWidth <= 0 || provider is MemoryImage) {
    return provider;
  }
  return ResizeImage.resizeIfNeeded(maxWidth, null, provider);
}
