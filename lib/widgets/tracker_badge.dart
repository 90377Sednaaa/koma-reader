/// Official brand logos and "tracked on ..." indicators for library/detail surfaces.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/app_theme.dart';
import '../tracker/tracker_service_id.dart';

/// Official bundled brand marks shipped under `assets/logo/`.
const String anilistLogoAsset = 'assets/logo/ANILIST.png';
const String malLogoAsset = 'assets/logo/MAL.svg';
const String kitsuLogoAsset = 'assets/logo/KITSU.svg';
const String mangaUpdatesLogoAsset = 'assets/logo/MANGAUPDATES.svg';

String trackerLogoAssetFor(TrackerServiceId service) => switch (service) {
      TrackerServiceId.anilist => anilistLogoAsset,
      TrackerServiceId.mal => malLogoAsset,
      TrackerServiceId.kitsu => kitsuLogoAsset,
      TrackerServiceId.mangaupdates => mangaUpdatesLogoAsset,
    };

/// Renders the official brand logo for [service] clipped to a clean rounded
/// square with zero glowing borders or colored icon wells.
class TrackerLogo extends StatelessWidget {
  const TrackerLogo({
    super.key,
    required this.service,
    this.size = 40,
    this.borderRadius,
  });

  final TrackerServiceId service;
  final double size;
  final double? borderRadius;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(borderRadius ?? size * 0.25);
    final asset = trackerLogoAssetFor(service);
    final Widget image = asset.endsWith('.svg')
        ? SvgPicture.asset(
            asset,
            width: size,
            height: size,
            fit: BoxFit.cover,
          )
        : Image.asset(
            asset,
            width: size,
            height: size,
            fit: BoxFit.contain,
          );

    return ClipRRect(
      borderRadius: radius,
      child: SizedBox(
        width: size,
        height: size,
        child: image,
      ),
    );
  }
}

class TrackerBadge extends StatelessWidget {
  const TrackerBadge({
    super.key,
    this.size = 16,
    this.services,
    this.onCover = false,
  });

  final double size;

  /// Linked tracker services for this title. Defaults to AniList so existing
  /// callers and tests keep the exact single-mark badge.
  final List<TrackerServiceId>? services;

  /// When true (overlaid on manga cover art), frames each stacked logo card
  /// with a contrast-safe dark bezel so cards stay distinct over both light
  /// and dark covers.
  final bool onCover;

  @override
  Widget build(BuildContext context) {
    final deduped = <TrackerServiceId>[];
    final seen = <TrackerServiceId>{};
    if (services != null && services!.isNotEmpty) {
      for (final s in services!) {
        if (seen.add(s)) deduped.add(s);
      }
    }
    final effective =
        deduped.isEmpty ? const [TrackerServiceId.anilist] : deduped;
    final tooltipText =
        'Tracked on ${effective.map((s) => s.displayName).join(', ')}';

    if (effective.length == 1) {
      final only = effective.first;
      return Tooltip(
        message: tooltipText,
        child: Container(
          width: size,
          height: size,
          padding: EdgeInsets.all(
            only == TrackerServiceId.anilist ? size * 0.08 : 0,
          ),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(size * 0.25),
          ),
          child: TrackerLogo(
            service: only,
            size: size,
            borderRadius: size * 0.22,
          ),
        ),
      );
    }

    final visible = effective.take(4).toList(growable: false);
    final double cardSize = (size + 2).clamp(16.0, 24.0);
    final double step = (cardSize * 0.6).roundToDouble();
    final double stackWidth = cardSize + (visible.length - 1) * step;
    final double frameRadius = (cardSize * 0.30).clamp(4.5, 7.0);
    final double innerRadius = (frameRadius - 1.5).clamp(3.0, 5.5);

    final koma = Theme.of(context).extension<KomaColors>();
    final frameColor = onCover
        ? const Color(0xEB141418)
        : (koma?.surfaceHigh ??
            Theme.of(context).colorScheme.surfaceContainerHighest);
    final hairlineColor = onCover
        ? Colors.white.withValues(alpha: 0.14)
        : (Theme.of(context).brightness == Brightness.dark
            ? Colors.white.withValues(alpha: 0.10)
            : Colors.black.withValues(alpha: 0.08));

    return Tooltip(
      message: tooltipText,
      child: SizedBox(
        width: stackWidth,
        height: cardSize,
        child: Stack(
          key: const ValueKey('tracker_badge_stack'),
          clipBehavior: Clip.none,
          children: [
            for (var i = 0; i < visible.length; i++)
              Positioned(
                left: i * step,
                child: Container(
                  width: cardSize,
                  height: cardSize,
                  padding: const EdgeInsets.all(1.5),
                  decoration: BoxDecoration(
                    color: frameColor,
                    borderRadius: BorderRadius.circular(frameRadius),
                    border: Border.all(color: hairlineColor, width: 0.5),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: onCover ? 0.42 : 0.22,
                        ),
                        blurRadius: 3,
                        offset: const Offset(0, 1.5),
                      ),
                    ],
                  ),
                  child: TrackerLogo(
                    service: visible[i],
                    size: cardSize - 3,
                    borderRadius: innerRadius,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
