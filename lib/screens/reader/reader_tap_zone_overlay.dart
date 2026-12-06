import 'package:flutter/material.dart';

import '../../models/reader_tap_zone_layout.dart';

/// Mihon-style full-screen visual overlay showing active tap zones (`Prev`,
/// `Next`, `Menu`) whenever the user changes Tap Zone Layout or Invert Taps.
///
/// Always wrapped in [IgnorePointer] so the user can keep tapping layout chips
/// inside the settings sheet underneath without interruption.
class ReaderTapZoneOverlay extends StatelessWidget {
  const ReaderTapZoneOverlay({
    super.key,
    required this.layout,
    required this.isRtl,
    required this.invertTaps,
    required this.visible,
    this.isVerticalMode = false,
  });

  final ReaderTapZoneLayout layout;
  final bool isRtl;
  final bool invertTaps;
  final bool visible;
  final bool isVerticalMode;

  static const Color prevColor = Color(0xFF1E88E5);
  static const Color nextColor = Color(0xFF43A047);
  static const Color menuColor = Color(0xFF263238);

  @override
  Widget build(BuildContext context) {
    final badgeText = layout == ReaderTapZoneLayout.disabled
        ? 'Tap zones disabled'
        : '${layout.label}${invertTaps ? ' • Inverted' : ''}'
            '${isVerticalMode ? ' • Paged modes only' : ''}';

    return IgnorePointer(
      child: AnimatedOpacity(
        key: const ValueKey('reader_tap_zone_overlay'),
        opacity: visible ? 1.0 : 0.0,
        duration: visible
            ? const Duration(milliseconds: 160)
            : const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(
                painter: _TapZonePainter(
                  layout: layout,
                  isRtl: isRtl,
                  invertTaps: invertTaps,
                ),
              ),
              SafeArea(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Container(
                      key: const ValueKey('reader_tap_zone_overlay_badge'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.18),
                        ),
                      ),
                      child: Text(
                        badgeText,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.2,
                        ),
                      ),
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
}

class _ZoneRegion {
  const _ZoneRegion({
    required this.action,
    required this.path,
    required this.labelCenter,
  });

  final TapZoneAction action;
  final Path path;
  final Offset labelCenter;
}

class _TapZonePainter extends CustomPainter {
  const _TapZonePainter({
    required this.layout,
    required this.isRtl,
    required this.invertTaps,
  });

  final ReaderTapZoneLayout layout;
  final bool isRtl;
  final bool invertTaps;

  TapZoneAction _actionAt(double nx, double ny) => resolveTapZoneAction(
        layout: layout,
        normalized: Offset(nx, ny),
        isRtl: isRtl,
        invertTaps: invertTaps,
      );

  Color _fillFor(TapZoneAction action) => switch (action) {
        TapZoneAction.prev =>
          ReaderTapZoneOverlay.prevColor.withValues(alpha: 0.36),
        TapZoneAction.next =>
          ReaderTapZoneOverlay.nextColor.withValues(alpha: 0.36),
        TapZoneAction.menu =>
          ReaderTapZoneOverlay.menuColor.withValues(alpha: 0.34),
      };

  String _labelFor(TapZoneAction action) => switch (action) {
        TapZoneAction.prev => 'Prev',
        TapZoneAction.next => 'Next',
        TapZoneAction.menu => 'Menu',
      };

  List<_ZoneRegion> _buildRegions(Size size) {
    final w = size.width;
    final h = size.height;
    final x1 = w * 0.33;
    final x2 = w * 0.67;
    final y1 = h * 0.33;
    final y2 = h * 0.67;

    Path rectPath(double left, double top, double right, double bottom) =>
        Path()..addRect(Rect.fromLTRB(left, top, right, bottom));

    switch (layout) {
      case ReaderTapZoneLayout.rightAndLeft:
        return [
          _ZoneRegion(
            action: _actionAt(0.16, 0.5),
            path: rectPath(0, 0, x1, h),
            labelCenter: Offset(x1 * 0.5, h * 0.36),
          ),
          _ZoneRegion(
            action: TapZoneAction.menu,
            path: rectPath(x1, 0, x2, h),
            labelCenter: Offset(w * 0.5, h * 0.36),
          ),
          _ZoneRegion(
            action: _actionAt(0.84, 0.5),
            path: rectPath(x2, 0, w, h),
            labelCenter: Offset(x2 + (w - x2) * 0.5, h * 0.36),
          ),
        ];

      case ReaderTapZoneLayout.lShaped:
        // Top band + middle-left forms one clean L-shaped polygon;
        // middle-right + bottom band forms the complementary inverted-L.
        final topLeftL = Path()
          ..moveTo(0, 0)
          ..lineTo(w, 0)
          ..lineTo(w, y1)
          ..lineTo(x1, y1)
          ..lineTo(x1, y2)
          ..lineTo(0, y2)
          ..close();
        final bottomRightL = Path()
          ..moveTo(x2, y1)
          ..lineTo(w, y1)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..lineTo(0, y2)
          ..lineTo(x2, y2)
          ..close();
        return [
          _ZoneRegion(
            action: _actionAt(0.5, 0.16),
            path: topLeftL,
            labelCenter: Offset(w * 0.5, y1 * 0.55),
          ),
          _ZoneRegion(
            action: TapZoneAction.menu,
            path: rectPath(x1, y1, x2, y2),
            labelCenter: Offset(w * 0.5, h * 0.5),
          ),
          _ZoneRegion(
            action: _actionAt(0.5, 0.84),
            path: bottomRightL,
            labelCenter: Offset(w * 0.5, y2 + (h - y2) * 0.45),
          ),
        ];

      case ReaderTapZoneLayout.kindlish:
        return [
          _ZoneRegion(
            action: TapZoneAction.menu,
            path: rectPath(0, 0, w, y1),
            labelCenter: Offset(w * 0.5, y1 * 0.55),
          ),
          _ZoneRegion(
            action: _actionAt(0.16, 0.66),
            path: rectPath(0, y1, x1, h),
            labelCenter: Offset(x1 * 0.5, y1 + (h - y1) * 0.35),
          ),
          _ZoneRegion(
            action: _actionAt(0.66, 0.66),
            path: rectPath(x1, y1, w, h),
            labelCenter: Offset(x1 + (w - x1) * 0.5, y1 + (h - y1) * 0.35),
          ),
        ];

      case ReaderTapZoneLayout.edge:
        // Outer U-shaped edge wraps left, right, and bottom around top-center
        // Prev and center Menu.
        final outerU = Path()
          ..moveTo(0, 0)
          ..lineTo(x1, 0)
          ..lineTo(x1, y2)
          ..lineTo(x2, y2)
          ..lineTo(x2, 0)
          ..lineTo(w, 0)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close();
        return [
          _ZoneRegion(
            action: _actionAt(0.5, 0.16),
            path: rectPath(x1, 0, x2, y1),
            labelCenter: Offset(w * 0.5, y1 * 0.55),
          ),
          _ZoneRegion(
            action: TapZoneAction.menu,
            path: rectPath(x1, y1, x2, y2),
            labelCenter: Offset(w * 0.5, h * 0.5),
          ),
          _ZoneRegion(
            action: _actionAt(0.5, 0.84),
            path: outerU,
            labelCenter: Offset(w * 0.5, y2 + (h - y2) * 0.45),
          ),
        ];

      case ReaderTapZoneLayout.disabled:
        return [
          _ZoneRegion(
            action: TapZoneAction.menu,
            path: rectPath(0, 0, w, h),
            labelCenter: Offset(w * 0.5, h * 0.36),
          ),
        ];
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final regions = _buildRegions(size);
    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..color = Colors.white.withValues(alpha: 0.55)
      ..strokeWidth = 1.5;

    for (final region in regions) {
      final fillPaint = Paint()
        ..style = PaintingStyle.fill
        ..color = _fillFor(region.action);
      canvas.drawPath(region.path, fillPaint);
      canvas.drawPath(region.path, borderPaint);

      final label = layout == ReaderTapZoneLayout.disabled
          ? 'Menu'
          : _labelFor(region.action);
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.4,
            shadows: [
              Shadow(
                color: Color(0xAA000000),
                blurRadius: 8,
                offset: Offset(0, 1),
              ),
            ],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        region.labelCenter - Offset(tp.width / 2, tp.height / 2),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TapZonePainter oldDelegate) =>
      oldDelegate.layout != layout ||
      oldDelegate.isRtl != isRtl ||
      oldDelegate.invertTaps != invertTaps;
}
