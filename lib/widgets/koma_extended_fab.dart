import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../theme/koma_motion.dart';
import '../theme/koma_typography.dart';

/// Shared spring-morphing extended floating action button used by Title Details
/// and Categories.
///
/// Morphs smoothly between a 56dp square-rounded icon button and an extended
/// pill-rectangle with a label, driven by a spring simulation so mid-flight
/// scroll reversals bend naturally without restarting. Uses [KomaColors.primary]
/// with luminance-derived [KomaColors.onPrimary] foreground.
class KomaExtendedFab extends StatefulWidget {
  const KomaExtendedFab({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.expanded = true,
    this.enabled = true,
    this.enter,
    this.tooltip,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool expanded;
  final bool enabled;

  /// Optional screen entrance animation (0 -> 1). Defaults to already-complete.
  final Animation<double>? enter;

  final String? tooltip;

  @override
  State<KomaExtendedFab> createState() => _KomaExtendedFabState();
}

class _KomaExtendedFabState extends State<KomaExtendedFab>
    with SingleTickerProviderStateMixin {
  static const _side = 56.0;
  static const _iconSize = 26.0;
  static const _iconPad = 15.0;
  static const _gap = 8.0;
  static const _labelEndPad = 20.0;
  static const _labelFontSize = KomaText.sizeBody;

  static final SpringDescription _fabSpring =
      SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 420.0,
    ratio: 0.72,
  );

  late final AnimationController _morph = AnimationController.unbounded(
    vsync: this,
    value: widget.expanded ? 1.0 : 0.0,
  );

  double get _morphT {
    if (_morph.isAnimating) return _morph.value;
    return widget.expanded ? 1.0 : 0.0;
  }

  late final Animation<double>? _enter = widget.enter != null
      ? CurveTween(
          curve: const Interval(0.35, 1.0, curve: Curves.easeOutBack),
        ).animate(widget.enter!)
      : null;

  String? _measuredLabel;
  String? _measuredFamily;
  double _measuredWidth = 0;

  @override
  void didUpdateWidget(covariant KomaExtendedFab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expanded != oldWidget.expanded) {
      _animateMorph();
    }
  }

  void _animateMorph() {
    _morph
        .springTo(
          widget.expanded ? 1.0 : 0.0,
          spring: _fabSpring,
        )
        .whenCompleteOrCancel(() {
      if (!mounted || _morph.isAnimating) return;
      _morph.value = widget.expanded ? 1.0 : 0.0;
    });
  }

  @override
  void dispose() {
    _morph.dispose();
    super.dispose();
  }

  double _measureLabel(BuildContext context, String label, TextStyle style) {
    if (_measuredLabel == label && _measuredFamily == style.fontFamily) {
      return _measuredWidth;
    }
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    _measuredLabel = label;
    _measuredFamily = style.fontFamily;
    return _measuredWidth = painter.width;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final background = widget.enabled ? colors.primary : Colors.grey.shade700;
    final foreground = widget.enabled ? colors.onPrimary : Colors.white;

    final labelStyle = TextStyle(
      inherit: false,
      fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
      fontSize: _labelFontSize,
      fontWeight: FontWeight.w700,
      color: foreground,
    );

    Widget content = AnimatedBuilder(
      animation: _morph,
      builder: (context, _) {
        final rawT = _morphT;
        final t = rawT.clamp(0.0, 1.0);
        final overshoot = rawT - t;
        final springScale = (1.0 + overshoot * 0.14).clamp(0.96, 1.04);
        final labelWidth = _measureLabel(context, widget.label, labelStyle) + 2;
        final maxScreenWidth = MediaQuery.sizeOf(context).width - 32;
        final expandedWidth = math.min(
          _iconPad + _iconSize + _gap + labelWidth + _labelEndPad,
          MediaQuery.sizeOf(context).width - 40,
        );
        final labelBoxWidth = math.max(
          0.0,
          expandedWidth - _iconPad - _iconSize - _gap - _labelEndPad,
        );
        final width = (_side + (expandedWidth - _side) * rawT)
            .clamp(_side * 0.92, maxScreenWidth);

        return Transform.scale(
          scale: springScale,
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: width,
            height: _side,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: background.withValues(alpha: 0.35),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.30),
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Material(
                color: background,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: widget.enabled ? widget.onPressed : null,
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      Positioned(
                        left: _iconPad,
                        child: Icon(
                          widget.icon,
                          size: _iconSize,
                          color: foreground,
                        ),
                      ),
                      Positioned(
                        left: _iconPad + _iconSize + _gap,
                        top: 0,
                        bottom: 0,
                        child: ClipRect(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            widthFactor: t,
                            child: Opacity(
                              opacity: t,
                              child: FractionalTranslation(
                                translation: Offset(0.35 * (1.0 - t), 0),
                                child: SizedBox(
                                  width: labelBoxWidth,
                                  child: Text(
                                    widget.label,
                                    style: labelStyle,
                                    maxLines: 1,
                                    softWrap: false,
                                    overflow: TextOverflow.ellipsis,
                                  ),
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
            ),
          ),
        );
      },
    );

    if (widget.tooltip != null) {
      content = Tooltip(message: widget.tooltip!, child: content);
    }

    if (_enter != null) {
      return FadeTransition(
        opacity: _enter,
        child: ScaleTransition(
          scale: _enter,
          child: content,
        ),
      );
    }
    return content;
  }
}
