import 'dart:ui';

/// Tap-zone navigation layouts modeled after Mihon's `ViewerNavigation`.
enum ReaderTapZoneLayout {
  rightAndLeft,
  lShaped,
  kindlish,
  edge,
  disabled,
}

/// High-level reader action resolved from a tap position.
enum TapZoneAction {
  prev,
  next,
  menu,
}

extension ReaderTapZoneLayoutX on ReaderTapZoneLayout {
  String get label => switch (this) {
        ReaderTapZoneLayout.rightAndLeft => 'Default',
        ReaderTapZoneLayout.lShaped => 'L-shaped',
        ReaderTapZoneLayout.kindlish => 'Kindlish',
        ReaderTapZoneLayout.edge => 'Edge',
        ReaderTapZoneLayout.disabled => 'Disabled',
      };
}

ReaderTapZoneLayout readerTapZoneLayoutFromName(String? name) {
  if (name == null || name.isEmpty) return ReaderTapZoneLayout.rightAndLeft;
  for (final value in ReaderTapZoneLayout.values) {
    if (value.name == name) return value;
  }
  return ReaderTapZoneLayout.rightAndLeft;
}

/// Minimum and maximum values for the reader controls tap sensitivity slider.
///
/// - `1.0` (100%, default): Full screen when tap-paging is off/vertical, and
///   the standard center third (`34%`) menu band when tap-paging is enabled.
/// - `0.2` (20%, strictest): Narrow center box so accidental edge touches
///   never pop open the top and bottom reader bars.
const double kMinControlsTapSensitivity = 0.2;
const double kMaxControlsTapSensitivity = 1.0;
const double kDefaultControlsTapSensitivity = 1.0;

/// Returns whether a normalized tap point (`dx`, `dy` in `[0.0, 1.0]`) falls
/// inside the centered controls-toggle region for [sensitivity] when tap-paging
/// is off or in vertical scroll mode.
bool isWithinControlsTapZone({
  required Offset normalized,
  double sensitivity = kDefaultControlsTapSensitivity,
}) {
  final clamped = sensitivity.clamp(
    kMinControlsTapSensitivity,
    kMaxControlsTapSensitivity,
  );
  if (clamped >= 0.999) return true;
  final halfSpan = clamped * 0.5;
  final minEdge = 0.5 - halfSpan;
  final maxEdge = 0.5 + halfSpan;
  final x = normalized.dx.clamp(0.0, 1.0);
  final y = normalized.dy.clamp(0.0, 1.0);
  return x >= minEdge && x <= maxEdge && y >= minEdge && y <= maxEdge;
}

/// Resolves a normalized tap point (`dx` and `dy` in `[0.0, 1.0]`) to a
/// [TapZoneAction] according to [layout], reading direction [isRtl],
/// [invertTaps], and [controlsTapSensitivity].
TapZoneAction resolveTapZoneAction({
  required ReaderTapZoneLayout layout,
  required Offset normalized,
  required bool isRtl,
  required bool invertTaps,
  double controlsTapSensitivity = kDefaultControlsTapSensitivity,
}) {
  if (layout == ReaderTapZoneLayout.disabled) {
    return TapZoneAction.menu;
  }

  final x = normalized.dx.clamp(0.0, 1.0);
  final y = normalized.dy.clamp(0.0, 1.0);
  final sensitivity = controlsTapSensitivity.clamp(
    kMinControlsTapSensitivity,
    kMaxControlsTapSensitivity,
  );
  // At sensitivity == 1.0, center menu width is 0.34 -> edges at 0.33 / 0.67.
  // Lower sensitivity shrinks the menu band symmetrically toward screen center.
  final menuBand = 0.34 * sensitivity;
  final lowEdge = (1.0 - menuBand) * 0.5;
  final highEdge = 1.0 - lowEdge;
  final kindlishTopEdge = 0.33 * sensitivity;

  TapZoneAction raw;
  switch (layout) {
    case ReaderTapZoneLayout.rightAndLeft:
      if (x < lowEdge) {
        raw = isRtl ? TapZoneAction.next : TapZoneAction.prev;
      } else if (x > highEdge) {
        raw = isRtl ? TapZoneAction.prev : TapZoneAction.next;
      } else {
        raw = TapZoneAction.menu;
      }
    case ReaderTapZoneLayout.lShaped:
      if (y < lowEdge) {
        raw = TapZoneAction.prev;
      } else if (y > highEdge) {
        raw = TapZoneAction.next;
      } else if (x < lowEdge) {
        raw = TapZoneAction.prev;
      } else if (x > highEdge) {
        raw = TapZoneAction.next;
      } else {
        raw = TapZoneAction.menu;
      }
    case ReaderTapZoneLayout.kindlish:
      if (y < kindlishTopEdge) {
        raw = TapZoneAction.menu;
      } else if (x < 0.33) {
        raw = TapZoneAction.prev;
      } else {
        raw = TapZoneAction.next;
      }
    case ReaderTapZoneLayout.edge:
      if (x < lowEdge || x > highEdge) {
        raw = TapZoneAction.next;
      } else if (y > highEdge) {
        raw = TapZoneAction.prev;
      } else {
        raw = TapZoneAction.menu;
      }
    case ReaderTapZoneLayout.disabled:
      raw = TapZoneAction.menu;
  }

  if (!invertTaps || raw == TapZoneAction.menu) return raw;
  return raw == TapZoneAction.next ? TapZoneAction.prev : TapZoneAction.next;
}
