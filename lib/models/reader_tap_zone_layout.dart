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

/// Resolves a normalized tap point (`dx` and `dy` in `[0.0, 1.0]`) to a
/// [TapZoneAction] according to [layout], reading direction [isRtl], and
/// [invertTaps].
TapZoneAction resolveTapZoneAction({
  required ReaderTapZoneLayout layout,
  required Offset normalized,
  required bool isRtl,
  required bool invertTaps,
}) {
  if (layout == ReaderTapZoneLayout.disabled) {
    return TapZoneAction.menu;
  }

  final x = normalized.dx.clamp(0.0, 1.0);
  final y = normalized.dy.clamp(0.0, 1.0);

  TapZoneAction raw;
  switch (layout) {
    case ReaderTapZoneLayout.rightAndLeft:
      if (x < 0.33) {
        raw = isRtl ? TapZoneAction.next : TapZoneAction.prev;
      } else if (x > 0.67) {
        raw = isRtl ? TapZoneAction.prev : TapZoneAction.next;
      } else {
        raw = TapZoneAction.menu;
      }
    case ReaderTapZoneLayout.lShaped:
      if (y < 0.33) {
        raw = TapZoneAction.prev;
      } else if (y > 0.67) {
        raw = TapZoneAction.next;
      } else if (x < 0.33) {
        raw = TapZoneAction.prev;
      } else if (x > 0.67) {
        raw = TapZoneAction.next;
      } else {
        raw = TapZoneAction.menu;
      }
    case ReaderTapZoneLayout.kindlish:
      if (y < 0.33) {
        raw = TapZoneAction.menu;
      } else if (x < 0.33) {
        raw = TapZoneAction.prev;
      } else {
        raw = TapZoneAction.next;
      }
    case ReaderTapZoneLayout.edge:
      if (y > 0.67 || x < 0.33 || x > 0.67) {
        raw = TapZoneAction.next;
      } else if (y < 0.33) {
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
