import 'dart:async';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../services/koma_image_caches.dart';
import '../services/mihon/mihon_extension_model.dart';
import '../services/mihon/mihon_extension_service.dart';
import '../theme/app_theme.dart';

/// Renders the icon for a chapter source (`LocalSource` or an installed
/// community extension icon) backed by persistent disk & in-memory caching so
/// Home, Feed rails, and the Sources & feeds sheet stay instant and flicker-free.
class SourceLogo extends StatelessWidget {
  const SourceLogo({
    super.key,
    required this.sourceId,
    this.size = 18,
    this.borderRadius = 4,
    this.fit = BoxFit.contain,
  });

  final String sourceId;
  final double size;
  final double borderRadius;
  final BoxFit fit;

  /// Bounded cache of stable `MemoryImage` instances keyed by
  /// `pkg:versionCode` so repeated builds share the exact same `ImageProvider`
  /// and hit Flutter's `ImageCache` synchronously on Frame 0.
  static final Map<String, ({Uint8List bytes, MemoryImage provider})>
      _memoryProviders = {};
  static const int _maxCachedProviders = 200;

  /// Returns a bundled asset path for [sourceId], or `null` when none exists.
  static String? assetForSource(String sourceId) => null;

  @visibleForTesting
  static void clearMemoryProviderCacheForTesting() => _memoryProviders.clear();

  static MemoryImage _providerFor(
    String cacheKey,
    Uint8List bytes,
  ) {
    final existing = _memoryProviders[cacheKey];
    if (existing != null &&
        existing.bytes.length == bytes.length &&
        identical(existing.bytes, bytes)) {
      return existing.provider;
    }
    if (_memoryProviders.length >= _maxCachedProviders) {
      _memoryProviders.remove(_memoryProviders.keys.first);
    }
    final provider = MemoryImage(bytes);
    _memoryProviders[cacheKey] = (bytes: bytes, provider: provider);
    return provider;
  }

  MihonExtension? _findExtensionFor(String extId) {
    final service = MihonExtensionService.instance;
    for (final ext in service.installed) {
      if (ext.sources.any((s) => s.id == extId)) return ext;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (sourceId == 'local') {
      final colors = context.komaColors;
      return Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.surfaceHigh,
          borderRadius: BorderRadius.circular(borderRadius),
        ),
        child: Icon(
          Icons.folder_outlined,
          size: size * 0.65,
          color: colors.textMuted,
        ),
      );
    }

    if (sourceId.startsWith('mihon_')) {
      final extId = sourceId.replaceFirst('mihon_', '');
      return ListenableBuilder(
        listenable: MihonExtensionService.instance,
        builder: (context, _) {
          final service = MihonExtensionService.instance;
          final ext = _findExtensionFor(extId);
          if (ext != null) {
            final bytes = (ext.iconBytes != null && ext.iconBytes!.isNotEmpty)
                ? ext.iconBytes!
                : service.cachedIconBytesFor(ext.pkg);

            if (bytes != null && bytes.isNotEmpty) {
              final pixelRatio =
                  MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
              final cachePx = (size * pixelRatio).round();
              final provider =
                  _providerFor('${ext.pkg}:${ext.versionCode}', bytes);
              final imageProvider = cachePx > 0
                  ? ResizeImage.resizeIfNeeded(cachePx, null, provider)
                  : provider;
              return RepaintBoundary(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(borderRadius),
                  child: Image(
                    image: imageProvider,
                    width: size,
                    height: size,
                    fit: fit,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => _buildFallback(context),
                  ),
                ),
              );
            }

            // Lazily warm the icon from disk/native once (single-flight) so
            // Home source logos cache permanently even if Extensions wasn't opened.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              unawaited(service.ensureIconLoaded(ext.pkg));
            });

            if (ext.defaultIconUrl.isNotEmpty) {
              final pixelRatio =
                  MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
              final cachePx = (size * pixelRatio).round();
              return RepaintBoundary(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(borderRadius),
                  child: CachedNetworkImage(
                    imageUrl: ext.defaultIconUrl,
                    cacheManager: KomaImageCaches.covers,
                    width: size,
                    height: size,
                    memCacheWidth: cachePx > 0 ? cachePx : null,
                    memCacheHeight: cachePx > 0 ? cachePx : null,
                    fadeInDuration: Duration.zero,
                    fadeOutDuration: Duration.zero,
                    fit: fit,
                    placeholder: (_, _) => _buildFallback(context),
                    errorWidget: (_, _, _) => _buildFallback(context),
                  ),
                ),
              );
            }
          }
          return _buildFallback(context);
        },
      );
    }

    return _buildFallback(context);
  }

  Widget _buildFallback(BuildContext context) {
    final colors = context.komaColors;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.surfaceHigh,
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: Icon(
        Icons.public_rounded,
        size: size * 0.65,
        color: colors.textMuted,
      ),
    );
  }
}
