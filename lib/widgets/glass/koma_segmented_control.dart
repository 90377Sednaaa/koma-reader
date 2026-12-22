import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import '../../theme/koma_motion.dart';

/// One option in a [KomaSegmentedControl].
@immutable
class KomaSegment<T> {
  const KomaSegment({required this.value, required this.label, this.icon});

  final T value;
  final String label;

  /// Shown while the segment is unselected. The selected segment shows a check
  /// instead, so the control reads as a single choice rather than a toggle.
  final IconData? icon;
}

/// Glass segmented button group with a spring-driven selection pill.
///
/// This is Koma's answer to the Material 3 Expressive button group: the
/// highlight is one `Positioned` driven by [KomaSprings.expressiveDefaultSpatial],
/// so a tap that lands mid-flight bends the pill toward the new segment
/// instead of restarting a fixed curve. Used by the theme mode selector and
/// available to the chapter view and library filter rows.
class KomaSegmentedControl<T> extends StatefulWidget {
  const KomaSegmentedControl({
    super.key,
    required this.segments,
    required this.value,
    required this.onChanged,
    this.height = 48,
    this.showCheckmark = true,
  });

  final List<KomaSegment<T>> segments;
  final T value;
  final ValueChanged<T> onChanged;
  final double height;
  final bool showCheckmark;

  @override
  State<KomaSegmentedControl<T>> createState() =>
      _KomaSegmentedControlState<T>();
}

class _KomaSegmentedControlState<T> extends State<KomaSegmentedControl<T>>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pill = AnimationController(
    vsync: this,
    value: _indexOf(widget.value).toDouble(),
    upperBound: math.max(1, widget.segments.length - 1).toDouble(),
  );

  int _indexOf(T value) {
    final index = widget.segments.indexWhere(
      (segment) => segment.value == value,
    );
    return index < 0 ? 0 : index;
  }

  @override
  void didUpdateWidget(KomaSegmentedControl<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value ||
        widget.segments.length != oldWidget.segments.length) {
      _pill.springTo(
        _indexOf(widget.value).toDouble(),
        spring: KomaSprings.expressiveDefaultSpatial,
      );
    }
  }

  @override
  void dispose() {
    _pill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isLight = Theme.of(context).brightness == Brightness.light;
    final borderColor = isLight
        ? AppTheme.lightHairline
        : const Color(0x2EFFFFFF);
    final activeBg = isLight
        ? colors.primary.withValues(alpha: 0.15)
        : colors.primary.withValues(alpha: 0.28);
    final radius = widget.height / 2;

    return RepaintBoundary(
      child: Container(
        height: widget.height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: borderColor, width: 1.2),
          color: isLight ? const Color(0x0814161C) : const Color(0x0FFFFFFF),
        ),
        padding: const EdgeInsets.all(4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final slot = constraints.maxWidth / widget.segments.length;
            return Stack(
              children: [
                AnimatedBuilder(
                  animation: _pill,
                  builder: (context, child) {
                    final t = _pill.value.clamp(
                      0.0,
                      widget.segments.length - 1.0,
                    );
                    return Positioned(
                      left: slot * t,
                      top: 0,
                      width: slot,
                      height: constraints.maxHeight,
                      child: child!,
                    );
                  },
                  child: DecoratedBox(
                    key: const Key('koma_segment_pill'),
                    decoration: BoxDecoration(
                      color: activeBg,
                      borderRadius: BorderRadius.circular(radius - 4),
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (final segment in widget.segments)
                      Expanded(
                        child: _buildSegment(
                          context,
                          segment: segment,
                          isSelected: segment.value == widget.value,
                          colors: colors,
                          isLight: isLight,
                        ),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildSegment(
    BuildContext context, {
    required KomaSegment<T> segment,
    required bool isSelected,
    required KomaColors colors,
    required bool isLight,
  }) {
    final foreground = isSelected
        ? (isLight ? colors.primary : Colors.white)
        : colors.textMuted;

    return Semantics(
      button: true,
      selected: isSelected,
      label: segment.label,
      container: true,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: () => widget.onChanged(segment.value),
        behavior: HitTestBehavior.opaque,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isSelected && widget.showCheckmark) ...[
                  Icon(Icons.check, size: 15, color: foreground),
                  const SizedBox(width: 4),
                ] else if (segment.icon != null) ...[
                  Icon(segment.icon, size: 16, color: foreground),
                  const SizedBox(width: 5),
                ],
                Flexible(
                  child: Text(
                    segment.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                      color: foreground,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
