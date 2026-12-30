import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:image/image.dart' as img;

import 'reader_image_decode.dart';
import '../../services/download_cache_manager.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../services/mihon/mihon_native_image_provider.dart';

/// Height threshold above which a vertical webtoon strip is sliced into
/// GPU-safe tiles (Android GPUs typically cap texture height at 4096–8192px).
const int kTallStripMaxHeight = 4096;

/// Target pixel height of each sliced vertical tile.
const int kTallStripTileHeight = 2048;

const MethodChannel _kImageRegionChannel = MethodChannel('koma/image_region');

/// Uses Android's native `BitmapRegionDecoder` via `koma/image_region` to slice
/// a local image file taller than [maxHeight] into cached disk tile paths.
///
/// Returns `null` when the image fits within [maxHeight], on non-Android hosts,
/// or if the native decoder cannot handle the file format (callers fall back to
/// [splitTallStripBytesAsync]).
Future<List<String>?> sliceTallImageNative(
  String path, {
  int maxHeight = kTallStripMaxHeight,
  int tileHeight = kTallStripTileHeight,
  String? requestId,
  MethodChannel? channel,
}) async {
  if (path.isEmpty || maxHeight <= 0 || tileHeight <= 0) return null;
  if (!MihonExtensionService.isNativeAndroidHost) {
    return null;
  }
  try {
    final args = <String, dynamic>{
      'path': path,
      'maxHeight': maxHeight,
      'tileHeight': tileHeight,
      'requestId': ?requestId,
    };
    final result = await (channel ?? _kImageRegionChannel)
        .invokeListMethod<String>('sliceTallImage', args);
    if (result == null || result.isEmpty) return null;
    return result;
  } catch (_) {
    return null;
  }
}

/// Cancels an in-flight native tall-strip slice request by [requestId].
/// Safe to call even if the request already completed or ran on a non-Android
/// host.
Future<void> cancelSliceImageNative(
  String requestId, {
  MethodChannel? channel,
}) async {
  if (requestId.isEmpty || !MihonExtensionService.isNativeAndroidHost) return;
  try {
    await (channel ?? _kImageRegionChannel).invokeMethod<void>(
      'cancelSlice',
      <String, dynamic>{'requestId': requestId},
    );
  } catch (_) {
    // Best-effort cancellation.
  }
}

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

  static const int _maxEntries = 64;
  static final LinkedHashMap<String, List<Uint8List>?> _cache =
      LinkedHashMap<String, List<Uint8List>?>();
  static final LinkedHashMap<String, List<String>?> _fileCache =
      LinkedHashMap<String, List<String>?>();

  static bool contains(String key) => _cache.containsKey(key);
  static List<Uint8List>? peek(String key) => _cache[key];

  static bool containsFiles(String key) => _fileCache.containsKey(key);
  static List<String>? peekFiles(String key) => _fileCache[key];

  static void put(String key, List<Uint8List>? tiles) {
    _cache.remove(key);
    _cache[key] = tiles;
    while (_cache.length > _maxEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  static void putFiles(String key, List<String>? tilePaths) {
    _fileCache.remove(key);
    _fileCache[key] = tilePaths;
    while (_fileCache.length > _maxEntries) {
      _fileCache.remove(_fileCache.keys.first);
    }
  }

  /// Removes any cached slice paths (or negative-cache entry) for [key] so
  /// the next mount re-probes cleanly.
  static void removeFiles(String key) {
    _fileCache.remove(key);
  }

  static void clear() {
    _cache.clear();
    _fileCache.clear();
  }
}

/// Renders [fallback] for standard images, and automatically upgrades to a
/// seamless vertical column of GPU-safe tiles when the cached image file
/// exceeds [kTallStripMaxHeight] pixels tall.
///
/// On Android, prefers the native `BitmapRegionDecoder` disk-file path
/// ([sliceTallImageNative]) to avoid decoding the whole strip into Dart RAM;
/// falls back to the pure-Dart [splitTallStripBytesAsync] worker isolate on
/// non-Android hosts or when native slicing is unavailable.
class TallStripAwareImage extends StatefulWidget {
  const TallStripAwareImage({
    super.key,
    required this.url,
    required this.cacheManager,
    required this.headers,
    required this.fallback,
    this.nativeSourceId,
    this.fetchTag,
    this.probeTrigger,
  });

  final String url;
  final BaseCacheManager? cacheManager;
  final Map<String, String>? headers;
  final Widget fallback;
  final String? nativeSourceId;
  final String? fetchTag;

  /// Optional signal fired once [fallback] finishes decoding its primary
  /// native image. When provided, probing waits for that signal (unless the
  /// file or intrinsic dimensions are already known), eliminating duplicate
  /// `fetchImageToFile` IPCs and skipping `sliceTallImage` completely for
  /// normal-height pages (`<= kTallStripMaxHeight`).
  final Listenable? probeTrigger;

  @override
  State<TallStripAwareImage> createState() => _TallStripAwareImageState();
}

class _TallStripAwareImageState extends State<TallStripAwareImage> {
  List<Uint8List>? _tiles;
  List<String>? _tileFiles;
  List<Uint8List>? _pendingTiles;
  List<String>? _pendingTileFiles;
  bool _probing = false;
  int _probeGeneration = 0;
  String? _activeSliceRequestId;
  ScrollPosition? _scrollPosition;

  /// Guards the purge-recovery path so a column of failing tiles schedules
  /// exactly one re-probe.
  bool _recoveringMissingTiles = false;

  @override
  void initState() {
    super.initState();
    widget.probeTrigger?.addListener(_onProbeTriggered);
    _syncFromCacheOrProbe();
  }

  @override
  void dispose() {
    widget.probeTrigger?.removeListener(_onProbeTriggered);
    _probeGeneration++;
    _cancelActiveSlice();
    _detachScrollListener();
    super.dispose();
  }

  void _onProbeTriggered() {
    if (!mounted) return;
    _syncFromCacheOrProbe(fromTrigger: true);
  }

  void _cancelActiveSlice() {
    final requestId = _activeSliceRequestId;
    _activeSliceRequestId = null;
    if (requestId != null) {
      unawaited(cancelSliceImageNative(requestId));
    }
  }

  void _detachScrollListener() {
    _scrollPosition?.isScrollingNotifier.removeListener(_onScrollActivityChanged);
    _scrollPosition = null;
  }

  void _onScrollActivityChanged() {
    final pos = _scrollPosition;
    if (pos == null || pos.isScrollingNotifier.value) return;
    _detachScrollListener();
    if (!mounted) return;
    final pendingFiles = _pendingTileFiles;
    final pendingBytes = _pendingTiles;
    _pendingTileFiles = null;
    _pendingTiles = null;
    if (pendingFiles != null || pendingBytes != null) {
      setState(() {
        if (pendingFiles != null) _tileFiles = pendingFiles;
        if (pendingBytes != null) _tiles = pendingBytes;
      });
    }
  }

  void _applyOrDeferTiles({
    List<String>? tileFiles,
    List<Uint8List>? tiles,
  }) {
    if (!mounted) return;
    final scrollPos = Scrollable.maybeOf(context)?.position;
    final isScrolling = scrollPos?.isScrollingNotifier.value ?? false;
    final defer = isScrolling || Scrollable.recommendDeferredLoadingForContext(context);
    if (defer && scrollPos != null && isScrolling) {
      _pendingTileFiles = tileFiles;
      _pendingTiles = tiles;
      if (_scrollPosition != scrollPos) {
        _detachScrollListener();
        _scrollPosition = scrollPos;
        scrollPos.isScrollingNotifier.addListener(_onScrollActivityChanged);
      }
      return;
    }
    _pendingTileFiles = null;
    _pendingTiles = null;
    _detachScrollListener();
    setState(() {
      if (tileFiles != null) _tileFiles = tileFiles;
      if (tiles != null) _tiles = tiles;
    });
  }

  @override
  void didUpdateWidget(covariant TallStripAwareImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.probeTrigger != widget.probeTrigger) {
      oldWidget.probeTrigger?.removeListener(_onProbeTriggered);
      widget.probeTrigger?.addListener(_onProbeTriggered);
    }
    if (oldWidget.url != widget.url ||
        oldWidget.nativeSourceId != widget.nativeSourceId) {
      _cancelActiveSlice();
      _detachScrollListener();
      _probeGeneration++;
      _tiles = null;
      _tileFiles = null;
      _pendingTiles = null;
      _pendingTileFiles = null;
      _probing = false;
      _recoveringMissingTiles = false;
      _syncFromCacheOrProbe();
    }
  }

  /// Drops a slice-file cache entry whose files no longer exist and rebuilds
  /// from the unsplit page.
  ///
  /// Reached from `Image.file`'s `errorBuilder`, i.e. during build, so the
  /// state change is deferred to the next frame.
  void _handleMissingTileFiles() {
    if (_recoveringMissingTiles) return;
    _recoveringMissingTiles = true;
    TallStripCache.removeFiles(widget.url);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _tileFiles = null;
        _tiles = null;
        _probing = false;
      });
      _syncFromCacheOrProbe();
      _recoveringMissingTiles = false;
    });
  }

  void _syncFromCacheOrProbe({bool fromTrigger = false}) {
    if (widget.url.isEmpty) return;
    if (TallStripCache.containsFiles(widget.url)) {
      // Trust the cache entry (including null negative-cache entries for
      // non-tall pages). Verifying files with `File.existsSync()` runs a
      // POSIX stat per tile on the UI thread every time a tile scrolls into
      // the cache extent. If Android ever purges a cached slice file, the
      // tile's `errorBuilder` removes the entry via [_handleMissingTileFiles]
      // and re-probes once against a clean slate.
      _tileFiles = TallStripCache.peekFiles(widget.url);
      return;
    }
    if (TallStripCache.contains(widget.url)) {
      _tiles = TallStripCache.peek(widget.url);
      return;
    }
    // Fast-path skip: if MihonNativeImageProvider already observed this page's
    // intrinsic dimensions and it fits within GPU limits, negative-cache
    // immediately without firing a native MethodChannel / BitmapFactory call.
    final intrinsic = MihonNativeImageProvider.intrinsicSizeForUrl(widget.url);
    if (intrinsic != null && intrinsic.height <= kTallStripMaxHeight) {
      TallStripCache.putFiles(widget.url, null);
      return;
    }
    // When a native fallback owns the initial download, wait for it to finish
    // before probing unless the disk file is already known — avoids sending a
    // duplicate `fetchImageToFile` IPC for every vertical page.
    if (!fromTrigger &&
        widget.probeTrigger != null &&
        canUseNativeMihonImageFetch(widget.nativeSourceId, widget.url) &&
        MihonNativeImageProvider.resolvedFilePathForUrl(
              widget.nativeSourceId!,
              widget.url,
            ) ==
            null) {
      return;
    }
    _probeAsync();
  }

  Future<String?> _resolveLocalFilePath() async {
    final manager = widget.cacheManager ?? DownloadAwareCacheManager.instance;
    if (manager is DownloadAwareCacheManager) {
      final offline = await manager.localFileForUrlAsync(widget.url);
      if (offline != null) {
        return offline.path;
      }
    }
    if (canUseNativeMihonImageFetch(widget.nativeSourceId, widget.url)) {
      final knownPath = MihonNativeImageProvider.resolvedFilePathForUrl(
        widget.nativeSourceId!,
        widget.url,
      );
      if (knownPath != null && knownPath.isNotEmpty) {
        return knownPath;
      }
      try {
        final nativePath = await MihonExtensionService.instance.fetchImageToFile(
          sourceId: widget.nativeSourceId!,
          url: widget.url,
          pool: 'reader',
          tag: widget.fetchTag,
        );
        if (nativePath != null && nativePath.isNotEmpty) {
          return nativePath;
        }
      } catch (_) {
        // Best-effort; fall through to Flutter cache manager lookup.
      }
    }
    if (widget.cacheManager != null) {
      final fileInfo = await widget.cacheManager!.getFileFromCache(widget.url);
      if (fileInfo != null) {
        return fileInfo.file.path;
      }
    }
    return null;
  }

  Future<void> _probeAsync() async {
    if (_probing || widget.url.isEmpty) return;
    _probing = true;
    final gen = _probeGeneration;
    final probeUrl = widget.url;
    final requestId = '${identityHashCode(this)}_${gen}_${probeUrl.hashCode}';
    try {
      final useNative = MihonExtensionService.isNativeAndroidHost;
      if (useNative) {
        final localPath = await _resolveLocalFilePath();
        if (!mounted || gen != _probeGeneration || widget.url != probeUrl || localPath == null) {
          return;
        }
        _activeSliceRequestId = requestId;
        final nativeTiles = await sliceTallImageNative(
          localPath,
          requestId: requestId,
        );
        if (_activeSliceRequestId == requestId) {
          _activeSliceRequestId = null;
        }
        if (!mounted || gen != _probeGeneration || widget.url != probeUrl) {
          return;
        }
        TallStripCache.putFiles(probeUrl, nativeTiles);
        if (nativeTiles != null && nativeTiles.isNotEmpty) {
          _applyOrDeferTiles(tileFiles: nativeTiles);
        }
        return;
      }

      final manager = widget.cacheManager;
      if (manager == null) return;
      final fileInfo = await manager.getFileFromCache(probeUrl);
      if (!mounted || gen != _probeGeneration || widget.url != probeUrl || fileInfo == null) {
        return;
      }
      final bytes = await fileInfo.file.readAsBytes();
      if (!mounted || gen != _probeGeneration || widget.url != probeUrl) {
        return;
      }
      final tiles = await splitTallStripBytesAsync(bytes);
      if (!mounted || gen != _probeGeneration || widget.url != probeUrl) {
        return;
      }
      TallStripCache.put(probeUrl, tiles);
      if (tiles != null && tiles.isNotEmpty) {
        _applyOrDeferTiles(tiles: tiles);
      }
    } catch (_) {
      // Best-effort upgrade; fallback continues rendering normally.
    } finally {
      if (_activeSliceRequestId == requestId) {
        _activeSliceRequestId = null;
      }
      if (gen == _probeGeneration) {
        _probing = false;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final decodeWidth = readerDecodeWidth(context);
    final tileFiles = _tileFiles;
    if (tileFiles != null && tileFiles.isNotEmpty) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < tileFiles.length; i++)
            Image.file(
              File(tileFiles[i]),
              key: ValueKey('${widget.url}#filetile$i'),
              cacheWidth: decodeWidth,
              fit: BoxFit.fitWidth,
              width: double.infinity,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              errorBuilder: (context, error, stack) {
                // The slice file is gone (Android purged cacheDir). Drop the
                // stale entry and re-probe once; the unsplit page renders in
                // the meantime instead of a column of broken tiles.
                _handleMissingTileFiles();
                return i == 0 ? widget.fallback : const SizedBox.shrink();
              },
            ),
        ],
      );
    }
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
            cacheWidth: decodeWidth,
            fit: BoxFit.fitWidth,
            width: double.infinity,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
          ),
      ],
    );
  }
}
