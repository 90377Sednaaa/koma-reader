import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../services/koma_image_caches.dart';
import '../services/mihon/mihon_native_image_provider.dart';
import '../theme/app_theme.dart';
import 'skeleton.dart';

/// True when a cover's natural aspect ratio is wide enough (> 1.15) to use a
/// panorama banner layout instead of a portrait side thumbnail.
bool isPanoramaAspectRatio(double width, double height) =>
    width > 0 && height > 0 && (width / height) > 1.15;

/// Optional per-URL HTTP headers resolver for cover images.
///
/// Public builds ship with zero hardcoded third-party site or CDN headers;
/// sources supply their own headers via [ChapterSource.imageHeaders].
Map<String, String>? headersForCoverUrl(String url) => null;

/// Extracts the raw Mihon extension source ID from a catalog source ID
/// (e.g. `'mihon_123456'` -> `'123456'`), or returns `null` for non-Mihon
/// sources.
String? mihonNativeSourceIdFrom(String? sourceId) {
  if (sourceId == null) return null;
  final trimmed = sourceId.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.startsWith('mihon_')) {
    final clean = trimmed.substring(6);
    return clean.isEmpty ? null : clean;
  }
  return null;
}

/// Normalizes a cover URL (trimming whitespace and upgrading protocol-relative
/// `//cdn...` URLs to `https://`).
String normalizeCoverUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.startsWith('//')) return 'https:$trimmed';
  return trimmed;
}

bool _isPublicMetadataCoverHost(String url) {
  final uri = Uri.tryParse(url);
  final host = uri?.host.toLowerCase() ?? '';
  return host == 's4.anilist.co' ||
      host.endsWith('.anilist.co') ||
      host == 'cdn.myanimelist.net';
}

/// Cover art loader with shimmer placeholder and a branded fallback tile.
class CoverImage extends StatelessWidget {
  const CoverImage({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.borderRadius = 14,
    this.fit = BoxFit.cover,
    this.memCacheWidth,
    this.cacheManager,
    this.httpHeaders,
    this.nativeSourceId,
    this.cacheVersion,
  });

  final String url;
  final double? width;
  final double? height;
  final double borderRadius;
  final BoxFit fit;

  /// Decodes the network image at this many pixels wide before caching.
  /// A tiny value (e.g. 24) turns the cover into a smooth color wash when
  /// upscaled - the artifact-free way to build ambient backdrops.
  final int? memCacheWidth;

  /// Optional override (defaults to [KomaImageCaches.covers]).
  final BaseCacheManager? cacheManager;

  /// Optional custom HTTP headers for fetching the cover.
  final Map<String, String>? httpHeaders;

  /// Optional Mihon extension source id (accepts either raw `'12345'` or
  /// prefixed `'mihon_12345'`). When provided on Android and no custom
  /// [cacheManager] is injected, routes cover fetches through the native OkHttp
  /// cover pool (`150 MB` LRU) so extension headers/cookies apply natively.
  final String? nativeSourceId;

  /// Optional version stamp (e.g. `lastModified` timestamp or revision token)
  /// folded into the disk cache key (`"$url;$version"`, Mihon `MangaCoverKeyer`
  /// pattern) so refreshed artwork at the same URL renders immediately without
  /// clearing the entire cover cache.
  final Object? cacheVersion;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final effectiveUrl = normalizeCoverUrl(url);
    final headers = httpHeaders ?? headersForCoverUrl(effectiveUrl);

    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final targetMemWidth = memCacheWidth ??
        (width != null && width!.isFinite && width! > 0
            ? (width! * dpr).round().clamp(100, 600)
            : 400);

    Widget buildPlaceholder() => ShimmerBox(
          width: width,
          height: height,
          borderRadius: 0,
        );

    Widget buildError() => Container(
          width: width,
          height: height,
          color: colors.surfaceHigh,
          alignment: Alignment.center,
          child: Icon(
            Icons.menu_book_rounded,
            color: colors.textMuted.withValues(alpha: 0.6),
            size: 28,
          ),
        );

    if (effectiveUrl.isEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: buildError(),
      );
    }

    final effectiveVersion =
        cacheVersion ?? KomaImageCaches.coverVersionFor(effectiveUrl);
    final cacheKey = effectiveVersion != null
        ? KomaImageCaches.versionedCoverKey(
            effectiveUrl,
            version: effectiveVersion,
          )
        : null;

    Widget buildNetworkImage() => CachedNetworkImage(
          imageUrl: effectiveUrl,
          cacheKey: cacheKey,
          cacheManager: cacheManager ?? KomaImageCaches.covers,
          httpHeaders: headers,
          width: width,
          height: height,
          fit: fit,
          memCacheWidth: targetMemWidth,
          fadeInDuration: const Duration(milliseconds: 260),
          placeholder: (_, _) => buildPlaceholder(),
          errorWidget: (_, _, _) => buildError(),
        );

    final rawNativeId = nativeSourceId?.trim();
    final resolvedNativeId = rawNativeId == null || rawNativeId.isEmpty
        ? null
        : (rawNativeId.startsWith('mihon_')
            ? rawNativeId.substring(6)
            : rawNativeId);

    final Widget image;
    if (cacheManager == null &&
        !_isPublicMetadataCoverHost(effectiveUrl) &&
        canUseNativeMihonImageFetch(resolvedNativeId, effectiveUrl)) {
      image = Image(
        image: MihonNativeImageProvider(
          sourceId: resolvedNativeId!,
          url: effectiveUrl,
          pool: 'cover',
          maxWidth: targetMemWidth,
        ),
        width: width,
        height: height,
        fit: fit,
        gaplessPlayback: true,
        frameBuilder: (_, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) return child;
          return buildPlaceholder();
        },
        // If native OkHttp fails (e.g. uninstalled extension or transient proxy
        // failure), fall back to direct network fetch before showing error icon.
        errorBuilder: (_, _, _) => buildNetworkImage(),
      );
    } else {
      image = buildNetworkImage();
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: image,
    );
  }
}
