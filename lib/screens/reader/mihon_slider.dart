import 'package:material_ui/material_ui.dart';
import '../../theme/app_theme.dart';

/// Material 3 reader page slider with a gapped thick pill track, vertical
/// handle thumb, accent page pill while scrubbing, and bidirectional RTL
/// manga support.
class MihonReaderSlider extends StatelessWidget {
  const MihonReaderSlider({
    super.key,
    required this.pageIndex,
    required this.totalPages,
    required this.onPageChanged,
    this.onChangeStart,
    this.onChangeEnd,
    this.isRtl = false,
    this.accentColor,
  });

  final int pageIndex;
  final int totalPages;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;
  final bool isRtl;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    if (totalPages <= 1) {
      return const SizedBox.shrink();
    }

    final maxVal = (totalPages - 1).toDouble();
    final currentVal = pageIndex.toDouble().clamp(0.0, maxVal);
    final accent = accentColor ?? context.komaColors.primary;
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
        divisions: totalPages > 1 ? totalPages - 1 : null,
        label: '${currentVal.round() + 1}',
        onChangeStart: onChangeStart,
        onChangeEnd: onChangeEnd,
        onChanged: (v) {
          final target = v.round().clamp(0, totalPages - 1);
          if (target != pageIndex) {
            onPageChanged(target);
          }
        },
      ),
    );

    if (isRtl) {
      return Directionality(
        textDirection: TextDirection.rtl,
        child: slider,
      );
    }

    return slider;
  }
}
