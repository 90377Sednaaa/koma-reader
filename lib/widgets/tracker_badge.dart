/// Tiny "tracked on AniList" indicator for library/detail surfaces.
library;

import 'package:flutter/material.dart';

/// The AniList brand mark ships with the app (assets/logo/ANILIST.png).
const String anilistLogoAsset = 'assets/logo/ANILIST.png';

class TrackerBadge extends StatelessWidget {
  const TrackerBadge({super.key, this.size = 16});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Tracked on AniList',
      child: Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * 0.08),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(size * 0.25),
        ),
        child: Image.asset(
          anilistLogoAsset,
          fit: BoxFit.contain,
        ),
      ),
    );
  }
}
