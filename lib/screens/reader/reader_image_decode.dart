import 'package:flutter/widgets.dart';

import '../../models/reader_scale_type.dart';

/// Minimum and maximum decoded pixel width for bounded reader images.
///
/// Bounding the decode width preserves crisp text at typical 2× zoom while
/// preventing 4K–6K scanlation/manhwa panels from spiking GPU texture memory
/// or causing Android low-memory kills during long reading sessions.
const int kReaderMinDecodeWidth = 1080;
const int kReaderMaxDecodeWidth = 2400;

/// Maximum GPU texture height for merged multi-chunk stacked pages.
const int kReaderMaxStackedHeight = 8192;

/// Computes the target decoded pixel width for reader page images.
///
/// Returns `null` when [scaleType] is [ReaderScaleType.originalSize] (where
/// the user explicitly opted into full native pixel dimensions) or when no
/// valid viewport width is available.
int? readerDecodeWidth(
  BuildContext context, {
  ReaderScaleType scaleType = ReaderScaleType.fitScreen,
  double zoomHeadroom = 2.0,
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
  double zoomHeadroom = 2.0,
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
