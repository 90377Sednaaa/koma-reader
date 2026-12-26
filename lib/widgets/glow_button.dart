import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import 'koma_morphing_loader.dart';

/// Brand CTA: violet gradient pill with press feedback.
class GlowButton extends StatelessWidget {
  const GlowButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.busy = false,
    this.expanded = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool busy;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final button = FilledButton(
      onPressed: busy ? null : onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: colors.primary,
        foregroundColor: colors.onPrimary,
        minimumSize: Size(expanded ? double.infinity : 0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
        shape: const StadiumBorder(),
      ),
      child: busy
          ? KomaMorphingLoader(size: 18, color: colors.onPrimary)
          : Row(
              mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 18, color: colors.onPrimary),
                  const SizedBox(width: 8),
                ],
                Text(
                  label,
                  style: KomaText.button.copyWith(color: colors.onPrimary),
                ),
              ],
            ),
    );
    return expanded ? SizedBox(width: double.infinity, child: button) : button;
  }
}
