import 'dart:collection';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:image/image.dart' as img;

/// Height threshold above which a vertical webtoon strip is sliced into
/// GPU-safe tiles (Android GPUs typically cap texture height at 4096–8192px).
const int kTallStripMaxHeight = 4096;

/// Target pixel height of each sliced vertical tile.
const int kTallStripTileHeight = 2048;

/// Inspects [bytes] on a worker isolate and slices the image into seamless
/// vertical tiles when its height exceeds [maxHeight].
///
/// Returns `null` when the image is already within GPU texture limits
/// (`height <= maxHeight`) or cannot be decoded, avoiding unnecessary work
/// on standard manga pages.
Future<List<Uint8List>?> splitTallStripBytesAsync(
  Uint8List bytes, {
  int maxHeight = kTallStripMaxHeight,
  int tileHeight = kTallStripTileHeight,
}) {
  return Isolate.run(() => splitTallStripBytes(
        bytes,
        maxHeight: maxHeight,
        tileHeight: tileHeight,
      ));
}

/// Synchronous core used inside [splitTallStripBytesAsync] and unit tests.
List<Uint8List>? splitTallStripBytes(
  Uint8List bytes, {
  int maxHeight = kTallStripMaxHeight,
  int tileHeight = kTallStripTileHeight,
}) {
  if (bytes.isEmpty || maxHeight <= 0 || tileHeight <= 0) return null;

  final decoder = img.findDecoderForData(bytes);
  if (decoder == null) return null;
  final info = decoder.startDecode(bytes);
  if (info == null || info.height <= maxHeight || info.width <= 0) {
    return null;
  }

  final decoded = decoder.decodeFrame(0);
  if (decoded == null || decoded.height <= maxHeight) return null;

  final tiles = <Uint8List>[];
  var y = 0;
  while (y < decoded.height) {
    final sliceH = (y + tileHeight <= decoded.height)
        ? tileHeight
        : (decoded.height - y);
    final cropped = img.copyCrop(
      decoded,
      x: 0,
      y: y,
      width: decoded.width,
      height: sliceH,
    );
    tiles.add(Uint8List.fromList(img.encodeJpg(cropped, quality: 92)));
    y += sliceH;
  }
  return tiles;
}

/// Bounded in-memory LRU cache of sliced tall-strip tiles keyed by image URL.
class TallStripCache {
  TallStripCache._();

  static const int _maxEntries = 16;
  static final LinkedHashMap<String, List<Uint8List>?> _cache =
      LinkedHashMap<String, List<Uint8List>?>();

  static bool contains(String key) => _cache.containsKey(key);
  static List<Uint8List>? peek(String key) => _cache[key];

  static void put(String key, List<Uint8List>? tiles) {
    _cache.remove(key);
    _cache[key] = tiles;
    while (_cache.length > _maxEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  static void clear() => _cache.clear();
}

/// Renders [fallback] for standard images, and automatically upgrades to a
/// seamless vertical column of GPU-safe tiles when the cached image file
/// exceeds [kTallStripMaxHeight] pixels tall.
class TallStripAwareImage extends StatefulWidget {
  const TallStripAwareImage({
    super.key,
    required this.url,
    required this.cacheManager,
    required this.headers,
    required this.fallback,
  });

  final String url;
  final BaseCacheManager? cacheManager;
  final Map<String, String>? headers;
  final Widget fallback;

  @override
  State<TallStripAwareImage> createState() => _TallStripAwareImageState();
}

class _TallStripAwareImageState extends State<TallStripAwareImage> {
  List<Uint8List>? _tiles;
  bool _probing = false;

  @override
  void initState() {
    super.initState();
    _syncFromCacheOrProbe();
  }

  @override
  void didUpdateWidget(covariant TallStripAwareImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _tiles = null;
      _probing = false;
      _syncFromCacheOrProbe();
    }
  }

  void _syncFromCacheOrProbe() {
    if (widget.url.isEmpty) return;
    if (TallStripCache.contains(widget.url)) {
      _tiles = TallStripCache.peek(widget.url);
      return;
    }
    _probeAsync();
  }

  Future<void> _probeAsync() async {
    if (_probing || widget.url.isEmpty) return;
    final manager = widget.cacheManager;
    if (manager == null) return;
    _probing = true;
    try {
      final fileInfo = await manager.getFileFromCache(widget.url);
      if (!mounted || fileInfo == null) return;
      final bytes = await fileInfo.file.readAsBytes();
      if (!mounted) return;
      final tiles = await splitTallStripBytesAsync(bytes);
      TallStripCache.put(widget.url, tiles);
      if (mounted && tiles != null && tiles.isNotEmpty) {
        setState(() => _tiles = tiles);
      }
    } catch (_) {
      // Best-effort upgrade; fallback continues rendering normally.
    } finally {
      _probing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tiles = _tiles;
    if (tiles == null || tiles.isEmpty) {
      return widget.fallback;
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < tiles.length; i++)
          Image.memory(
            tiles[i],
            key: ValueKey('${widget.url}#tile$i'),
            fit: BoxFit.fitWidth,
            width: double.infinity,
            gaplessPlayback: true,
            filterQuality: FilterQuality.high,
          ),
      ],
    );
  }
}
