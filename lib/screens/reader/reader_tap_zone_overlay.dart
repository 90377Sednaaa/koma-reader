import 'package:material_ui/material_ui.dart';

import '../../models/reader_tap_zone_layout.dart';

/// Mihon-style visual overlay showing active tap zones (`Next` in green,
/// `Prev` in orange, `Menu` clear) inside `ReaderScreen`'s stack so it renders
/// beneath the Reader Settings bottom sheet and fades out only after the sheet
/// is closed.
class ReaderTapZoneOverlay extends StatelessWidget {
  const ReaderTapZoneOverlay({
    super.key,
    required this.layout,
    required this.isRtl,
    required this.invertTaps,
    required this.visible,
    this.isVerticalMode = false,
    this.controlsTapSensitivity = kDefaultControlsTapSensitivity,
  });

  final ReaderTapZoneLayout layout;
  final bool isRtl;
  final bool invertTaps;
  final bool visible;
  final bool isVerticalMode;
  final double controlsTapSensitivity;

  static const Color nextColor = Color(0xFF4CAF50);
  static const Color prevColor = Color(0xFFFF6D00);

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
                  controlsTapSensitivity: controlsTapSensitivity,
                ),
              ),
              SafeArea(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 66),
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
    required this.controlsTapSensitivity,
  });

  final ReaderTapZoneLayout layout;
  final bool isRtl;
  final bool invertTaps;
  final double controlsTapSensitivity;

  TapZoneAction _actionAt(double nx, double ny) => resolveTapZoneAction(
        layout: layout,
        normalized: Offset(nx, ny),
        isRtl: isRtl,
        invertTaps: invertTaps,
        controlsTapSensitivity: controlsTapSensitivity,
      );

  Color _fillFor(TapZoneAction action) => switch (action) {
        TapZoneAction.next =>
          ReaderTapZoneOverlay.nextColor.withValues(alpha: 0.42),
        TapZoneAction.prev =>
          ReaderTapZoneOverlay.prevColor.withValues(alpha: 0.48),
        TapZoneAction.menu => Colors.transparent,
      };

  String _labelFor(TapZoneAction action) => switch (action) {
        TapZoneAction.prev => 'Prev',
        TapZoneAction.next => 'Next',
        TapZoneAction.menu => '',
      };

  List<_ZoneRegion> _buildRegions(Size size) {
    final w = size.width;
    final h = size.height;
    final sensitivity = controlsTapSensitivity.clamp(
      kMinControlsTapSensitivity,
      kMaxControlsTapSensitivity,
    );
    final menuBand = 0.34 * sensitivity;
    final lowEdge = (1.0 - menuBand) * 0.5;
    final highEdge = 1.0 - lowEdge;
    final x1 = w * lowEdge;
    final x2 = w * highEdge;
    final y1 = h * lowEdge;
    final y2 = h * highEdge;
    final kindlishY1 = h * (0.33 * sensitivity);
    final kindlishX1 = w * 0.33;

    Path rectPath(double left, double top, double right, double bottom) =>
        Path()..addRect(Rect.fromLTRB(left, top, right, bottom));

    switch (layout) {
      case ReaderTapZoneLayout.rightAndLeft:
        return [
          _ZoneRegion(
            action: _actionAt(0.16, 0.5),
            path: rectPath(0, 0, x1, h),
            labelCenter: Offset(x1 * 0.5, h * 0.5),
          ),
          _ZoneRegion(
            action: _actionAt(0.84, 0.5),
            path: rectPath(x2, 0, w, h),
            labelCenter: Offset(x2 + (w - x2) * 0.5, h * 0.5),
          ),
        ];

      case ReaderTapZoneLayout.lShaped:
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
            labelCenter: Offset(w * 0.5, y1 * 0.52),
          ),
          _ZoneRegion(
            action: _actionAt(0.5, 0.84),
            path: bottomRightL,
            labelCenter: Offset(w * 0.5, y2 + (h - y2) * 0.48),
          ),
        ];

      case ReaderTapZoneLayout.kindlish:
        return [
          _ZoneRegion(
            action: _actionAt(0.16, 0.66),
            path: rectPath(0, kindlishY1, kindlishX1, h),
            labelCenter: Offset(
              kindlishX1 * 0.5,
              kindlishY1 + (h - kindlishY1) * 0.45,
            ),
          ),
          _ZoneRegion(
            action: _actionAt(0.66, 0.66),
            path: rectPath(kindlishX1, kindlishY1, w, h),
            labelCenter: Offset(
              kindlishX1 + (w - kindlishX1) * 0.5,
              kindlishY1 + (h - kindlishY1) * 0.45,
            ),
          ),
        ];

      case ReaderTapZoneLayout.edge:
        // Exact Mihon Edge layout: left & right thirds = Next (full height),
        // center bottom third = Prev, center top two-thirds = clear Menu.
        return [
          _ZoneRegion(
            action: _actionAt(0.16, 0.5),
            path: rectPath(0, 0, x1, h),
            labelCenter: Offset(x1 * 0.5, h * 0.5),
          ),
          _ZoneRegion(
            action: _actionAt(0.84, 0.5),
            path: rectPath(x2, 0, w, h),
            labelCenter: Offset(x2 + (w - x2) * 0.5, h * 0.5),
          ),
          _ZoneRegion(
            action: _actionAt(0.5, 0.84),
            path: rectPath(x1, y2, x2, h),
            labelCenter: Offset(w * 0.5, y2 + (h - y2) * 0.5),
          ),
        ];

      case ReaderTapZoneLayout.disabled:
        return const [];
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final regions = _buildRegions(size);

    for (final region in regions) {
      final fillColor = _fillFor(region.action);
      if (fillColor.a > 0) {
        final fillPaint = Paint()
          ..style = PaintingStyle.fill
          ..color = fillColor;
        canvas.drawPath(region.path, fillPaint);
      }

      final label = _labelFor(region.action);
      if (label.isEmpty) continue;
      final strokeTp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.3,
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3.2
              ..color = Colors.black.withValues(alpha: 0.78),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final fillTp = TextPainter(
        text: TextSpan(
          text: label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.3,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      final pos = region.labelCenter - Offset(fillTp.width / 2, fillTp.height / 2);
      strokeTp.paint(canvas, pos);
      fillTp.paint(canvas, pos);
    }
  }

  @override
  bool shouldRepaint(covariant _TapZonePainter oldDelegate) =>
      oldDelegate.layout != layout ||
      oldDelegate.isRtl != isRtl ||
      oldDelegate.invertTaps != invertTaps ||
      oldDelegate.controlsTapSensitivity != controlsTapSensitivity;
}
