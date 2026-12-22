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
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: busy ? null : onPressed,
        borderRadius: BorderRadius.circular(28),
        child: Ink(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.lerp(colors.primary, Colors.white, 0.15)!,
                colors.primary,
                Color.lerp(colors.primary, Colors.black, 0.20)!,
              ],
            ),
          ),
          child: Center(
            // widthFactor 1 keeps the compact variant hugging its content;
            // without it Center expands to the full available width.
            widthFactor: expanded ? null : 1,
            child: busy
                ? KomaMorphingLoader(size: 20, color: colors.onPrimary)
                : Row(
                    mainAxisSize:
                        expanded ? MainAxisSize.max : MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (icon != null) ...[
                        Icon(icon, size: 19, color: colors.onPrimary),
                        const SizedBox(width: 8),
                      ],
                      Text(
                        label,
                        style: KomaText.button.copyWith(
                          letterSpacing: 0.2,
                          color: colors.onPrimary,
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
