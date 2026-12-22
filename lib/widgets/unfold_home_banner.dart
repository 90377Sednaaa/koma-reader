import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:koma/screens/unfold/unfold_ambient_glow.dart';
import 'package:koma/screens/unfold/unfold_models.dart';
import 'package:koma/screens/unfold/unfold_visuals.dart';
import 'package:koma/services/koma_image_caches.dart';

/// Celebratory banner appearing on the Home feed when a monthly or yearly recap is available.
class UnfoldHomeBanner extends StatelessWidget {
  final UnfoldPeriod period;
  final KomaUnfoldData? data;
  final VoidCallback onWatch;
  final VoidCallback onDismiss;

  /// Freezes the animated shader background while the tab is offstage.
  final bool isPaused;

  const UnfoldHomeBanner({
    super.key,
    required this.period,
    this.data,
    required this.onWatch,
    required this.onDismiss,
    this.isPaused = false,
  });

  @override
  Widget build(BuildContext context) {
    final seed =
        kUnfoldSessionLaunchSeed ^ (data?.proceduralSeed ?? period.hashCode);
    final palette = unfoldCardPaletteForSeed(seed);

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16.0),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.14),
          width: 1,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: ColoredBox(
          color: palette.background,
          child: Stack(
            children: [
              // Optimized dynamic-color Iridescence shader (clipped by outer ClipRRect)
              Positioned.fill(
                child: IgnorePointer(
                  child: UnfoldAmbientGlow(
                    palette: palette,
                    intensity: 0.82,
                    motionScale: 2.6,
                    style: UnfoldGlowStyle.iridescence,
                    isPaused: isPaused,
                  ),
                ),
              ),

          // Soft dark vignette for crisp text readability across all palettes
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.black.withValues(alpha: 0.12),
                      Colors.black.withValues(alpha: 0.30),
                    ],
                  ),
                ),
              ),
            ),
          ),

          Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: onWatch,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Top bar: Expanded extrabold headline on left, Close button on right
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'KOMA UNFOLD',
                            style: TextStyle(
                              fontFamily: 'Poppins',
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 2.0,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(
                            Icons.close,
                            color: Colors.white70,
                            size: 18,
                          ),
                          onPressed: onDismiss,
                          splashRadius: 18,
                          padding: const EdgeInsets.all(4),
                          constraints: const BoxConstraints(
                            minWidth: 28,
                            minHeight: 28,
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 8),

                    // Content Row: Cover + Text column + Watch Story Button
                    Row(
                      children: [
                        // Cover thumbnail or Koma logo badge
                        if (data != null && data!.topTitle.coverUrl.isNotEmpty)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              width: 44,
                              height: 58,
                              decoration: BoxDecoration(
                                color: Colors.black38,
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.2),
                                  width: 1.0,
                                ),
                              ),
                              child: CachedNetworkImage(
                                imageUrl: data!.topTitle.coverUrl,
                                cacheManager: KomaImageCaches.covers,
                                memCacheWidth: 160,
                                fit: BoxFit.cover,
                                errorWidget: (context, error, stackTrace) =>
                                    _buildFallbackBadge(),
                              ),
                            ),
                          )
                        else
                          _buildFallbackBadge(),

                        const SizedBox(width: 12),

                        // Text Content - full breathing room
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                period.shortTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontFamily: 'Poppins',
                                  color: Colors.white,
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -0.2,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                data != null && data!.totalChapters > 0
                                    ? '${data!.totalChapters} chapters completed'
                                    : 'Your story is ready to explore',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
        ),
      ),
    );
  }

  Widget _buildFallbackBadge() {
    return Container(
      width: 44,
      height: 44,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.18),
          width: 1,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(7),
        child: Image.asset('assets/logo/Koma.png', fit: BoxFit.contain),
      ),
    );
  }
}
