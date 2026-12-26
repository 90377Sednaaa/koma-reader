import 'package:material_ui/material_ui.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_motion.dart';
import '../../theme/koma_typography.dart';
import '../pressable.dart';

class KomaGlassPill extends StatelessWidget {
  const KomaGlassPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.icon,
    this.leading,
    this.trailing,
    this.semanticLabel,
    this.compact = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final IconData? icon;
  final Widget? leading;

  /// Rendered after the label - a chapter count, a delta, a status glyph.
  final Widget? trailing;

  /// Screen-reader label when the pill carries more than its [label] text.
  final String? semanticLabel;

  /// Renders a denser chip silhouette for high-density filter wraps.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = selected ? colors.onPrimary : colors.textPrimary;
    // Keep fontWeight constant across selected/unselected states so toggling
    // chips inside a Wrap never changes text width or shifts neighboring pills.
    final labelStyle = (compact
            ? context.komaText.label.copyWith(fontSize: 12.5)
            : context.komaText.label)
        .copyWith(
      fontWeight: FontWeight.w600,
      color: fg,
    );

    return PressableScale(
      onTap: onTap,
      onLongPress: onLongPress,
      semanticLabel: semanticLabel ?? label,
      child: AnimatedContainer(
        duration: KomaDurations.short4,
        curve: KomaEasing.emphasizedDecelerate,
        // 48dp minimum tap target by default; compact mode trades height for
        // denser multi-row filter wraps while keeping a crisp 34dp touch band.
        constraints: compact
            ? const BoxConstraints(minHeight: 34)
            : const BoxConstraints(minHeight: 48),
        padding: compact
            ? const EdgeInsets.symmetric(horizontal: 13, vertical: 7)
            : const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
        decoration: BoxDecoration(
          color: selected
              ? colors.primary
              : (isDark
                  ? colors.surfaceHigh.withValues(alpha: 0.72)
                  : colors.surfaceHigh),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? colors.primary
                : context.komaHairline(
                    isDark
                        ? Colors.white.withValues(alpha: 0.10)
                        : Colors.black.withValues(alpha: 0.08),
                  ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leading != null) ...[
              leading!,
              SizedBox(width: compact ? 5 : 6),
            ] else if (icon != null) ...[
              Icon(icon, size: compact ? 13 : 14, color: fg),
              SizedBox(width: compact ? 5 : 6),
            ],
            Text(
              label,
              style: labelStyle,
            ),
            if (trailing != null) ...[
              SizedBox(width: compact ? 5 : 6),
              trailing!,
            ],
          ],
        ),
      ),
    );
  }
}
