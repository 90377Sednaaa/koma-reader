import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/reader_scale_type.dart';
import '../../services/mihon/mihon_native_image_provider.dart';

/// Default vertical placeholder height for an unmeasured first-read page,
/// shared by both `_PagePlaceholder` and `ReaderScreen._verticalPageExtent` so
/// initial scroll jumps and layout measurements stay in exact lockstep.
///
/// Mirrors Mihon's `WebtoonPageHolder` (`parentHeight`) so loading tall pages
/// causes minimal layout shift compared to a fixed 400px stub.
double defaultVerticalPagePlaceholderHeight(Size? viewportSize) {
  final viewportHeight =
      (viewportSize != null && viewportSize.height > 0)
          ? viewportSize.height
          : 400.0;
  return viewportHeight.clamp(400.0, 1200.0);
}

/// Width in physical pixels for the fast low-resolution preview decode painted
/// underneath the full page while the full-resolution bitmap finishes decoding.
const int kReaderPreviewDecodeWidth = 200;

/// Minimum and maximum decoded pixel width for bounded reader images.
///
/// Bounding the decode width preserves crisp text at typical zoom while
/// preventing 4K–6K scanlation/manhwa panels from spiking GPU texture memory
/// or causing Android low-memory kills during long reading sessions.
///
/// The ceiling is deliberately below the panel's native width. A 1080p phone
/// asks for `1080 * 1.5 = 1620 px`, which decodes to roughly 15.5 MB of RGBA
/// per page instead of the 28 MB a 2160 px decode costs. That difference is
/// what decides whether the 192 MiB `ImageCache` (`main.dart`) holds six pages
/// or eleven: the reader's prefetch window is `current + 1..+5`, one page
/// behind, and a three-page next-chapter head, so six pages is *smaller than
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
  final size = MediaQuery.maybeSizeOf(context);
  if (size == null || size.width <= 0) return null;
  final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
  return readerDecodeWidthForMetrics(
    logicalWidth: size.width,
    devicePixelRatio: dpr,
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

/// Maximum decoded pixel width for on-demand crisp zoom upgrades (when zoomed
/// past [kReaderHighResZoomThreshold]). Mirrors Mihon's tiled sharp-zoom
/// fidelity without inflating the 1.0x `ImageCache` working set.
const int kReaderHighResZoomMaxWidth = 3600;

/// Minimum zoom multiplier at which [MangaPageCanvas] upgrades the settled
/// page to a higher-resolution decode ([kReaderHighResZoomMaxWidth]).
const double kReaderHighResZoomThreshold = 1.75;

/// Derives an on-demand high-resolution [ImageProvider] (bounded at [maxWidth]
/// so ultra-wide scans stay GPU-safe) for a settled zoomed-in page, sharing
/// the exact same disk/network cache entry as [provider].
///
/// Returns `null` when [provider] is already unbounded (`originalSize`),
/// already at or above [maxWidth], or an in-memory placeholder.
ImageProvider? buildReaderHighResZoomProvider(
  ImageProvider provider, {
  int maxWidth = kReaderHighResZoomMaxWidth,
}) {
  if (maxWidth <= 0 || provider is MemoryImage) return null;
  if (provider is MihonNativeImageProvider) {
    final currentMax = provider.maxWidth;
    if (currentMax == null || currentMax >= maxWidth) return null;
    return MihonNativeImageProvider(
      sourceId: provider.sourceId,
      url: provider.url,
      pageUrl: provider.pageUrl,
      pageIndex: provider.pageIndex,
      pool: provider.pool,
      generation: provider.generation,
      maxWidth: maxWidth,
      fetchTag: provider.fetchTag,
      cacheManager: provider.cacheManager,
      service: provider.service,
    );
  }
  if (provider is ResizeImage) {
    final currentWidth = provider.width;
    if (currentWidth == null || currentWidth >= maxWidth) return null;
    final inner = provider.imageProvider;
    if (inner is MemoryImage) return null;
    return ResizeImage.resizeIfNeeded(maxWidth, null, inner);
  }
  return null;
}

/// Derives a tiny `200px`-wide preview [ImageProvider] sharing the exact same
/// disk/network cache entry as [provider] so a page appears almost immediately
/// and sharpens into the full-resolution frame instead of popping from blank.
///
/// Returns `null` for in-memory images, retry generations (to avoid duplicate
/// forced network requests), or providers already at or below preview width.
ImageProvider? buildReaderPreviewImageProvider(ImageProvider provider) {
  if (provider is MemoryImage || provider is FileImage) return null;
  if (provider is MihonNativeImageProvider) {
    if (provider.generation > 0) return null;
    final currentMax = provider.maxWidth;
    if (currentMax != null && currentMax <= kReaderPreviewDecodeWidth) {
      return null;
    }
    return MihonNativeImageProvider(
      sourceId: provider.sourceId,
      url: provider.url,
      pool: provider.pool,
      generation: 0,
      maxWidth: kReaderPreviewDecodeWidth,
      fetchTag: provider.fetchTag,
      cacheManager: provider.cacheManager,
      service: provider.service,
    );
  }
  if (provider is ResizeImage) {
    final w = provider.width;
    if (w != null && w <= kReaderPreviewDecodeWidth) return null;
    final inner = provider.imageProvider;
    if (inner is MemoryImage || inner is FileImage) return null;
    if (inner is CachedNetworkImageProvider && inner.cacheKey != null) {
      return null;
    }
    return ResizeImage.resizeIfNeeded(kReaderPreviewDecodeWidth, null, inner);
  }
  if (provider is CachedNetworkImageProvider) {
    if (provider.cacheKey != null) return null;
    return ResizeImage.resizeIfNeeded(
      kReaderPreviewDecodeWidth,
      null,
      provider,
    );
  }
  return null;
}

/// Bounded, persisted per-URL `height / width` ratio cache so vertical-mode
/// placeholders size accurately on re-reads instead of jumping by 1500+ px
/// when each image finishes decoding.
class ReaderPageAspectRatioCache {
  ReaderPageAspectRatioCache._();

  static const String storageKey = 'reader_page_aspect_ratios_v1';
  static const int _maxEntries = 500;
  static const double _minRatio = 0.25;
  static const double _maxRatio = 12.0;

  static final LinkedHashMap<String, double> _ratios =
      LinkedHashMap<String, double>();
  static bool _loaded = false;
  static Future<void>? _loadFuture;
  static Timer? _saveTimer;

  /// Loads persisted ratios once. Safe to call repeatedly.
  static Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loadFuture ??= _loadInternal();
  }

  static Future<void> _loadInternal() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          decoded.forEach((key, value) {
            if (value is num) {
              final ratio = value.toDouble();
              if (ratio.isFinite && ratio >= _minRatio && ratio <= _maxRatio) {
                _ratios.putIfAbsent(key, () => ratio);
              }
            }
          });
          while (_ratios.length > _maxEntries) {
            _ratios.remove(_ratios.keys.first);
          }
        }
      }
    } catch (_) {
      // Best-effort persistence; headless/mock environments keep memory cache.
    } finally {
      _loaded = true;
      _loadFuture = null;
    }
  }

  static String _cacheKey(String url, {bool cropped = false}) =>
      cropped ? '$url|1' : url;

  /// Returns cached `height / width` ratio for [url], or `null` when unknown.
  /// Cropped and uncropped ratios are stored under distinct keys so toggling
  /// vertical border cropping never jumps list heights.
  static double? peek(String url, {bool cropped = false}) {
    if (url.isEmpty) return null;
    final key = _cacheKey(url, cropped: cropped);
    final ratio = _ratios.remove(key);
    if (ratio != null) {
      _ratios[key] = ratio;
    }
    return ratio;
  }

  /// Records the decoded aspect ratio (`height / width`) for [url] and
  /// schedules a debounced write to [SharedPreferences].
  static void record(
    String url, {
    required double width,
    required double height,
    bool cropped = false,
  }) {
    if (url.isEmpty || width <= 0 || height <= 0) return;
    final ratio = height / width;
    if (!ratio.isFinite || ratio < _minRatio || ratio > _maxRatio) return;
    final rounded = (ratio * 1000).round() / 1000.0;
    final key = _cacheKey(url, cropped: cropped);
    final existing = _ratios[key];
    if (existing != null && (existing - rounded).abs() < 0.01) return;
    _ratios.remove(key);
    _ratios[key] = rounded;
    while (_ratios.length > _maxEntries) {
      _ratios.remove(_ratios.keys.first);
    }
    _schedulePersist();
  }

  static bool _dirty = false;

  static void _schedulePersist() {
    _dirty = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 5000), () {
      _saveTimer = null;
      if (!_dirty) return;
      _dirty = false;
      unawaited(_persistNow());
    });
  }

  /// Cancels any pending debounce timer and flushes dirty ratios immediately.
  /// Call from `ReaderScreen.dispose()` so no timer outlives the screen.
  static void flushPendingPersist() {
    _saveTimer?.cancel();
    _saveTimer = null;
    if (!_dirty) return;
    _dirty = false;
    unawaited(_persistNow());
  }

  static Future<void> _persistNow() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(storageKey, jsonEncode(_ratios));
    } catch (_) {}
  }

  @visibleForTesting
  static void clearForTesting() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _dirty = false;
    _ratios.clear();
    _loaded = false;
    _loadFuture = null;
  }
}
