import 'package:material_ui/material_ui.dart';
import '../../theme/app_theme.dart';

/// Material 3 reader page slider with a gapped thick pill track, vertical
/// handle thumb, accent page pill while scrubbing, and bidirectional RTL
/// manga support.
class MihonReaderSlider extends StatefulWidget {
  const MihonReaderSlider({
    super.key,
    required this.pageIndex,
    required this.totalPages,
    required this.onPageChanged,
    this.onPreviewChanged,
    this.onChangeStart,
    this.onChangeEnd,
    this.isRtl = false,
    this.accentColor,
  });

  final int pageIndex;
  final int totalPages;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<int?>? onPreviewChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;
  final bool isRtl;
  final Color? accentColor;

  @override
  State<MihonReaderSlider> createState() => _MihonReaderSliderState();
}

class _MihonReaderSliderState extends State<MihonReaderSlider> {
  double? _dragValue;

  @override
  void didUpdateWidget(covariant MihonReaderSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.totalPages != widget.totalPages || widget.totalPages <= 1) {
      _dragValue = null;
    }
  }

  int _roundPage(double value) => value.round().clamp(0, widget.totalPages - 1);

  @override
  Widget build(BuildContext context) {
    if (widget.totalPages <= 1) {
      return const SizedBox.shrink();
    }

    final maxVal = (widget.totalPages - 1).toDouble();
    final currentVal =
        (_dragValue ?? widget.pageIndex.toDouble()).clamp(0.0, maxVal);
    final accent = widget.accentColor ?? context.komaColors.primary;
    final onAccent = accent.computeLuminance() > 0.5
        ? const Color(0xFF101216)
        : Colors.white;

    final slider = SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 10.0,
        trackShape: const GappedSliderTrackShape(),
        thumbShape: const HandleThumbShape(),
        thumbSize: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed) ||
              states.contains(WidgetState.focused) ||
              states.contains(WidgetState.dragged)) {
            return const Size(2.0, 26.0);
          }
          return const Size(4.0, 26.0);
        }),
        trackGap: 6.0,
        tickMarkShape: const RoundSliderTickMarkShape(tickMarkRadius: 1.5),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 12.0),
        overlayColor: Colors.transparent,
        valueIndicatorShape: const RoundedRectSliderValueIndicatorShape(),
        valueIndicatorColor: accent,
        valueIndicatorTextStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: onAccent,
        ),
        showValueIndicator: ShowValueIndicator.onDrag,
        inactiveTrackColor: Colors.white.withValues(alpha: 0.20),
        activeTrackColor: accent,
        thumbColor: accent,
        activeTickMarkColor: onAccent.withValues(alpha: 0.55),
        inactiveTickMarkColor: Colors.white.withValues(alpha: 0.55),
      ),
      child: Slider(
        value: currentVal,
        min: 0.0,
        max: maxVal,
        divisions: widget.totalPages > 1 ? widget.totalPages - 1 : null,
        label: '${currentVal.round() + 1}',
        onChangeStart: (v) {
          setState(() => _dragValue = v);
          widget.onPreviewChanged?.call(_roundPage(v));
          widget.onChangeStart?.call(v);
        },
        onChanged: (v) {
          setState(() => _dragValue = v);
          widget.onPreviewChanged?.call(_roundPage(v));
        },
        onChangeEnd: (v) {
          final target = _roundPage(v);
          setState(() => _dragValue = null);
          widget.onPreviewChanged?.call(null);
          if (target != widget.pageIndex) {
            widget.onPageChanged(target);
          }
          widget.onChangeEnd?.call(v);
        },
      ),
    );

    if (widget.isRtl) {
      return Directionality(
        textDirection: TextDirection.rtl,
        child: slider,
      );
    }

    return slider;
  }
}
