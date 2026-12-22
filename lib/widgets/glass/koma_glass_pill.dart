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
    final labelStyle = (compact
            ? context.komaText.label.copyWith(fontSize: 12.5)
            : context.komaText.label)
        .copyWith(
      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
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
        // denser multi-row filter wraps.
        constraints: compact ? null : const BoxConstraints(minHeight: 48),
        padding: compact
            ? const EdgeInsets.symmetric(horizontal: 11, vertical: 6)
            : const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? colors.primary : colors.surfaceHigh,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? (isDark
                    ? Colors.white.withValues(alpha: 0.20)
                    : Colors.white.withValues(alpha: 0.40))
                : context.komaHairline(
                    isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : Colors.black.withValues(alpha: 0.06),
                  ),
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: colors.primary.withValues(alpha: isDark ? 0.35 : 0.22),
                    blurRadius: compact ? 8 : 10,
                    offset: Offset(0, compact ? 2 : 3),
                  ),
                ]
              : null,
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
