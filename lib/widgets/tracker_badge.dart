/// Official brand logos and "tracked on ..." indicators for library/detail surfaces.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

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
  });

  final double size;

  /// Linked tracker services for this title. Defaults to AniList so existing
  /// callers and tests keep the exact single-mark badge.
  final List<TrackerServiceId>? services;

  @override
  Widget build(BuildContext context) {
    final effective = (services == null || services!.isEmpty)
        ? const [TrackerServiceId.anilist]
        : services!;
    final tooltipText =
        'Tracked on ${effective.map((s) => s.displayName).join(', ')}';

    if (effective.length == 1) {
      final only = effective.first;
      return Tooltip(
        message: tooltipText,
        child: Container(
          width: size,
          height: size,
          padding: EdgeInsets.all(only == TrackerServiceId.anilist ? size * 0.08 : 0),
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

    final visible = effective.take(3).toList(growable: false);
    final logoSize = (size * 0.88).clamp(12.0, 22.0);
    return Tooltip(
      message: tooltipText,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1.5),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(size * 0.35),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < visible.length; i++) ...[
              if (i > 0) const SizedBox(width: 2),
              TrackerLogo(
                service: visible[i],
                size: logoSize,
                borderRadius: logoSize * 0.22,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
