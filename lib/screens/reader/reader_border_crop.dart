import 'dart:collection';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

import '../../services/mihon/mihon_extension_service.dart';

/// Minimum width / height aspect ratio to classify a page as a double-page spread.
const double kDoublePageSpreadAspectRatio = 1.15;

/// Maximum fraction of each edge that auto border cropping is allowed to trim.
const double kMaxBorderTrimFraction = 0.18;

/// Returns true when [imageSize] has landscape dimensions typical of a 2-page spread.
bool isDoublePageSpread(Size? imageSize) {
  if (imageSize == null || imageSize.width <= 0 || imageSize.height <= 0) {
    return false;
  }
  return (imageSize.width / imageSize.height) >= kDoublePageSpreadAspectRatio;
}

/// Normalized border crop fractions (`0.0..kMaxBorderTrimFraction`) on each edge.
class BorderCropInsets {
  const BorderCropInsets({
    this.left = 0.0,
    this.top = 0.0,
    this.right = 0.0,
    this.bottom = 0.0,
  });

  static const BorderCropInsets zero = BorderCropInsets();

  final double left;
  final double top;
  final double right;
  final double bottom;

  bool get isZero =>
      left <= 0.001 && top <= 0.001 && right <= 0.001 && bottom <= 0.001;

  /// Normalized source sub-rect in `[0..1] × [0..1]`.
  Rect toNormalizedRect() => Rect.fromLTRB(
        left.clamp(0.0, kMaxBorderTrimFraction),
        top.clamp(0.0, kMaxBorderTrimFraction),
        (1.0 - right.clamp(0.0, kMaxBorderTrimFraction)).clamp(0.5, 1.0),
        (1.0 - bottom.clamp(0.0, kMaxBorderTrimFraction)).clamp(0.5, 1.0),
      );

  @override
  bool operator ==(Object other) =>
      other is BorderCropInsets &&
      other.left == left &&
      other.top == top &&
      other.right == right &&
      other.bottom == bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);
}

/// Computes the combined normalized source sub-rect for optional border
/// cropping and optional 2-page spread half-splitting (`halfIndex` 0 or 1).
Rect computeNormalizedPageCropRect({
  BorderCropInsets borders = BorderCropInsets.zero,
  bool splitSpread = false,
  int halfIndex = 0,
  bool isRtl = false,
}) {
  final base = borders.toNormalizedRect();
  if (!splitSpread) return base;
  final midX = (base.left + base.right) * 0.5;
  final showRightHalf = isRtl ? (halfIndex == 0) : (halfIndex == 1);
  return showRightHalf
      ? Rect.fromLTRB(midX, base.top, base.right, base.bottom)
      : Rect.fromLTRB(base.left, base.top, midX, base.bottom);
}

/// Pure scanline margin detector over raw RGBA bytes (`4 * width * height`).
///
/// Trims uniform near-white (`luma >= 235`) or near-black (`luma <= 20`)
/// borders up to [maxTrimFraction] per side, stopping immediately at the
/// first scanline where more than 4% of pixels deviate from the margin tone.
BorderCropInsets analyzeRgbaBorders(
  Uint8List rgba,
  int width,
  int height, {
  double maxTrimFraction = kMaxBorderTrimFraction,
}) {
  if (width < 8 || height < 8 || rgba.length < width * height * 4) {
    return BorderCropInsets.zero;
  }

  int lumaAt(int x, int y) {
    final i = (y * width + x) * 4;
    final r = rgba[i];
    final g = rgba[i + 1];
    final b = rgba[i + 2];
    return ((r * 77 + g * 150 + b * 29) >> 8);
  }

  bool isMarginPixel(int luma, bool bright) =>
      bright ? luma >= 235 : luma <= 20;

  final stepX = width > 1200 ? 2 : 1;
  final stepY = height > 1200 ? 2 : 1;

  bool isRowMargin(int y, bool bright) {
    var nonMargin = 0;
    final sampled = (width + stepX - 1) ~/ stepX;
    final allowed = (sampled * 0.04).floor();
    for (var x = 0; x < width; x += stepX) {
      if (!isMarginPixel(lumaAt(x, y), bright)) {
        nonMargin++;
        if (nonMargin > allowed) return false;
      }
    }
    return true;
  }

  bool isColMargin(int x, int yStart, int yEnd, bool bright) {
    final span = yEnd - yStart;
    if (span <= 0) return false;
    var nonMargin = 0;
    final sampled = (span + stepY - 1) ~/ stepY;
    final allowed = (sampled * 0.04).floor();
    for (var y = yStart; y < yEnd; y += stepY) {
      if (!isMarginPixel(lumaAt(x, y), bright)) {
        nonMargin++;
        if (nonMargin > allowed) return false;
      }
    }
    return true;
  }

  // Classify corner luminance to decide whether the page has a white or black margin.
  final corners = [
    lumaAt(0, 0),
    lumaAt(width - 1, 0),
    lumaAt(0, height - 1),
    lumaAt(width - 1, height - 1),
  ];
  final brightCorners = corners.where((l) => l >= 235).length;
  final darkCorners = corners.where((l) => l <= 20).length;
  if (brightCorners < 2 && darkCorners < 2) {
    return BorderCropInsets.zero;
  }
  final bright = brightCorners >= darkCorners;

  final maxTop = (height * maxTrimFraction).floor();
  final maxLeft = (width * maxTrimFraction).floor();

  var topPx = 0;
  while (topPx < maxTop && isRowMargin(topPx, bright)) {
    topPx++;
  }
  var bottomPx = 0;
  while (bottomPx < maxTop && isRowMargin(height - 1 - bottomPx, bright)) {
    bottomPx++;
  }
  final yStart = topPx;
  final yEnd = height - bottomPx;
  var leftPx = 0;
  while (leftPx < maxLeft && isColMargin(leftPx, yStart, yEnd, bright)) {
    leftPx++;
  }
  var rightPx = 0;
  while (rightPx < maxLeft &&
      isColMargin(width - 1 - rightPx, yStart, yEnd, bright)) {
    rightPx++;
  }

  // Ignore tiny 1-2% noise trims so panels don't jitter imperceptibly.
  double clean(int px, int dim) {
    final frac = px / dim;
    return frac < 0.02 ? 0.0 : frac.clamp(0.0, maxTrimFraction);
  }

  return BorderCropInsets(
    left: clean(leftPx, width),
    top: clean(topPx, height),
    right: clean(rightPx, width),
    bottom: clean(bottomPx, height),
  );
}

/// Runs [analyzeRgbaBorders] on a worker isolate so raw RGBA scanline work
/// never stalls UI frames.
Future<BorderCropInsets> analyzeRgbaBordersAsync(
  Uint8List rgba,
  int width,
  int height, {
  double maxTrimFraction = kMaxBorderTrimFraction,
}) {
  return Isolate.run(
    () => analyzeRgbaBorders(
      rgba,
      width,
      height,
      maxTrimFraction: maxTrimFraction,
    ),
  );
}

const MethodChannel _kBorderRegionChannel = MethodChannel('koma/image_region');

/// Uses Android's native `koma/image_region` channel (`detectBorders`) to scan
/// a downsampled `RGB_565` thumbnail directly on `Dispatchers.IO`, avoiding
/// GPU-to-CPU `toByteData()` readbacks.
///
/// Returns `null` on non-Android hosts or if the file cannot be decoded natively.
Future<BorderCropInsets?> detectBordersNative(
  String path, {
  double maxTrimFraction = kMaxBorderTrimFraction,
  MethodChannel? channel,
}) async {
  if (path.isEmpty || !MihonExtensionService.isNativeAndroidHost) {
    return null;
  }
  try {
    final raw = await (channel ?? _kBorderRegionChannel)
        .invokeListMethod<num>('detectBorders', <String, dynamic>{
      'path': path,
      'maxTrimFraction': maxTrimFraction,
    });
    if (raw == null || raw.length < 4) return null;
    return BorderCropInsets(
      left: raw[0].toDouble().clamp(0.0, maxTrimFraction),
      top: raw[1].toDouble().clamp(0.0, maxTrimFraction),
      right: raw[2].toDouble().clamp(0.0, maxTrimFraction),
      bottom: raw[3].toDouble().clamp(0.0, maxTrimFraction),
    );
  } catch (_) {
    return null;
  }
}

/// LRU-cached asynchronous border analyzer for decoded [ui.Image] pages.
///
/// On Android with a known on-disk [filePath], delegates to [detectBordersNative]
/// so no GPU-to-CPU texture readback occurs. Otherwise falls back to downscaling
/// the decoded [ui.Image] to at most 96px on the long edge and scanning RGBA on
/// a worker isolate.
class ReaderBorderCropCache {
  ReaderBorderCropCache._();

  static const int _maxEntries = 128;
  static final LinkedHashMap<Object, BorderCropInsets> _cache =
      LinkedHashMap<Object, BorderCropInsets>();

  static BorderCropInsets? peek(Object key) => _cache[key];

  static void clear() => _cache.clear();

  static void _store(Object cacheKey, BorderCropInsets insets) {
    _cache.remove(cacheKey);
    _cache[cacheKey] = insets;
    while (_cache.length > _maxEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  static Future<BorderCropInsets> analyze(
    ui.Image image, {
    required Object cacheKey,
    String? filePath,
  }) async {
    final existing = _cache[cacheKey];
    if (existing != null) return existing;

    if (filePath != null && filePath.isNotEmpty) {
      final nativeInsets = await detectBordersNative(filePath);
      if (nativeInsets != null) {
        _store(cacheKey, nativeInsets);
        return nativeInsets;
      }
    }

    final maxDim = math.max(image.width, image.height);
    if (maxDim <= 0) return BorderCropInsets.zero;
    final scale = maxDim > 96 ? 96.0 / maxDim : 1.0;
    final sampleW = (image.width * scale).round().clamp(8, 96);
    final sampleH = (image.height * scale).round().clamp(8, 96);

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Rect.fromLTWH(0, 0, sampleW.toDouble(), sampleH.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.low,
    );
    final picture = recorder.endRecording();
    ui.Image? sample;
    try {
      sample = await picture.toImage(sampleW, sampleH);
      final data = await sample.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return BorderCropInsets.zero;
      final insets = await analyzeRgbaBordersAsync(
        data.buffer.asUint8List(),
        sampleW,
        sampleH,
      );
      _store(cacheKey, insets);
      return insets;
    } catch (_) {
      return BorderCropInsets.zero;
    } finally {
      sample?.dispose();
      picture.dispose();
    }
  }
}
