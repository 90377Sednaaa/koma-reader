import 'package:flutter/animation.dart';

/// Animation speed for double-tap zooming in the manga reader.
///
/// - [none]: Snaps straight to the target zoom level with zero animation.
/// - [normal]: Very smooth, deliberate glide (`380ms`, `Curves.easeOutQuart`).
/// - [fast]: Default snappy-smooth zoom (`240ms`, `Curves.easeOutCubic`).
enum ReaderDoubleTapZoomSpeed {
  none,
  normal,
  fast,
}

extension ReaderDoubleTapZoomSpeedX on ReaderDoubleTapZoomSpeed {
  String get label => switch (this) {
        ReaderDoubleTapZoomSpeed.none => 'No animation',
        ReaderDoubleTapZoomSpeed.normal => 'Normal',
        ReaderDoubleTapZoomSpeed.fast => 'Fast',
      };

  Duration get duration => switch (this) {
        ReaderDoubleTapZoomSpeed.none => Duration.zero,
        ReaderDoubleTapZoomSpeed.normal => const Duration(milliseconds: 380),
        ReaderDoubleTapZoomSpeed.fast => const Duration(milliseconds: 240),
      };

  Curve get curve => switch (this) {
        ReaderDoubleTapZoomSpeed.none => Curves.linear,
        ReaderDoubleTapZoomSpeed.normal => Curves.easeOutQuart,
        ReaderDoubleTapZoomSpeed.fast => Curves.easeOutCubic,
      };
}

ReaderDoubleTapZoomSpeed readerDoubleTapZoomSpeedFromName(String? name) {
  if (name == null || name.isEmpty) return ReaderDoubleTapZoomSpeed.fast;
  for (final value in ReaderDoubleTapZoomSpeed.values) {
    if (value.name == name) return value;
  }
  return ReaderDoubleTapZoomSpeed.fast;
}
