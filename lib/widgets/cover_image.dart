import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../services/koma_image_caches.dart';
import '../theme/app_theme.dart';
import 'skeleton.dart';

/// Optional per-URL HTTP headers resolver for cover images.
///
/// Public builds ship with zero hardcoded third-party site or CDN headers;
/// sources supply their own headers via [ChapterSource.imageHeaders].
Map<String, String>? headersForCoverUrl(String url) => null;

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

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final headers = httpHeaders ?? headersForCoverUrl(url);

    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final targetMemWidth = memCacheWidth ??
        (width != null && width!.isFinite && width! > 0
            ? (width! * dpr).round().clamp(100, 600)
            : 400);

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: CachedNetworkImage(
        imageUrl: url,
        cacheManager: cacheManager ?? KomaImageCaches.covers,
        httpHeaders: headers,
        width: width,
        height: height,
        fit: fit,
        memCacheWidth: targetMemWidth,
        fadeInDuration: const Duration(milliseconds: 260),
        placeholder: (_, _) => ShimmerBox(
          width: width,
          height: height,
          borderRadius: 0,
        ),
        errorWidget: (_, _, _) => Container(
          width: width,
          height: height,
          color: colors.surfaceHigh,
          alignment: Alignment.center,
          child: Icon(
            Icons.menu_book_rounded,
            color: colors.textMuted.withValues(alpha: 0.6),
            size: 28,
          ),
        ),
      ),
    );
  }
}
