import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// Dedicated disk cache managers separating cover art from reader page images.
///
/// `flutter_cache_manager`'s `DefaultCacheManager` caps total files at 200,
/// which meant reading 4–5 chapters (~200 pages) evicted every cached Library
/// and Home cover from disk. Keeping separate pools lets covers stay warm for
/// months while reader pages rotate cleanly on a shorter budget.
class KomaImageCaches {
  KomaImageCaches._();

  static const String coverCacheKey = 'koma_cover_cache';
  static const String readerCacheKey = 'koma_reader_cache';

  static CacheManager? _covers;
  static CacheManager? _readerPages;

  /// Long-lived cover art cache (1,000 objects, 60-day stale period).
  static CacheManager get covers => _covers ??= CacheManager(
        Config(
          coverCacheKey,
          stalePeriod: const Duration(days: 60),
          maxNrOfCacheObjects: 1000,
        ),
      );

  /// Rolling reader page cache (400 objects, 7-day stale period).
  static CacheManager get readerPages => _readerPages ??= CacheManager(
        Config(
          readerCacheKey,
          stalePeriod: const Duration(days: 7),
          maxNrOfCacheObjects: 400,
        ),
      );
}
