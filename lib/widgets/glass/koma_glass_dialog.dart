import 'package:material_ui/material_ui.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_motion.dart';
import '../../theme/koma_typography.dart';

Future<T?> showKomaGlassDialog<T>({
  required BuildContext context,
  required String title,
  required Widget content,
  List<Widget>? actions,
  bool barrierDismissible = true,
  bool useRootNavigator = true,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final reduced = KomaMotion.reducedOf(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    useRootNavigator: useRootNavigator,
    // Deep dimmed scrim separates the borderless dialog cleanly across
    // Pure Dark, AMOLED Black, and Daylight themes without outline borders.
    barrierColor: Colors.black.withValues(alpha: isDark ? 0.68 : 0.44),
    transitionDuration: reduced ? KomaDurations.short1 : KomaDurations.short3,
    pageBuilder: (ctx, animation, secondaryAnimation) => KomaGlassDialog(
      title: title,
      content: content,
      actions: actions,
    ),
    transitionBuilder: (ctx, animation, secondaryAnimation, child) {
      final fade = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOut,
        reverseCurve: Curves.easeIn,
      );
      if (reduced) {
        return FadeTransition(opacity: fade, child: child);
      }
      final scale = Tween<double>(begin: 0.97, end: 1.0).animate(
        CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        ),
      );
      return FadeTransition(
        opacity: fade,
        child: ScaleTransition(
          scale: scale,
          child: child,
        ),
      );
    },
  );
}

class KomaGlassDialog extends StatelessWidget {
  const KomaGlassDialog({
    super.key,
    required this.title,
    required this.content,
    this.actions,
  });

  final String title;
  final Widget content;
  final List<Widget>? actions;

  static ButtonStyle _actionButtonStyle(
    ButtonStyle? base, {
    required OutlinedBorder shape,
    double horizontalPadding = 16,
    WidgetStateProperty<Color?>? backgroundColor,
    WidgetStateProperty<Color?>? foregroundColor,
    WidgetStateProperty<BorderSide?>? side,
  }) {
    return (base ?? const ButtonStyle()).copyWith(
      minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: horizontalPadding, vertical: 10),
      ),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      elevation: const WidgetStatePropertyAll(0),
      shadowColor: const WidgetStatePropertyAll(Colors.transparent),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      shape: WidgetStatePropertyAll(shape),
      textStyle: const WidgetStatePropertyAll(KomaText.bodySmallStrong),
      backgroundColor: backgroundColor,
      foregroundColor: foregroundColor,
      side: side,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.komaColors;
    final actionShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );
    final inputShape = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide.none,
    );

    final dialogTheme = theme.copyWith(
      inputDecorationTheme: theme.inputDecorationTheme.copyWith(
        filled: true,
        fillColor: colors.surface,
        border: inputShape,
        enabledBorder: inputShape,
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: colors.primary.withValues(alpha: 0.7),
            width: 1.5,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: _actionButtonStyle(
          theme.filledButtonTheme.style,
          shape: actionShape,
          horizontalPadding: 18,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: _actionButtonStyle(
          theme.outlinedButtonTheme.style,
          shape: actionShape,
          horizontalPadding: 16,
          backgroundColor: WidgetStatePropertyAll(colors.surface),
          foregroundColor: WidgetStatePropertyAll(colors.textPrimary),
          side: const WidgetStatePropertyAll(BorderSide.none),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: _actionButtonStyle(
          theme.textButtonTheme.style,
          shape: actionShape,
          horizontalPadding: 14,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: _actionButtonStyle(
          theme.elevatedButtonTheme.style,
          shape: actionShape,
          horizontalPadding: 16,
          backgroundColor: WidgetStatePropertyAll(colors.surface),
          foregroundColor: WidgetStatePropertyAll(colors.textPrimary),
        ),
      ),
    );

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: RepaintBoundary(
        // A full-bleed dialog looks broken on tablets and foldables.
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: colors.surfaceHigh,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 22, 24, 20),
                child: Theme(
                  data: dialogTheme,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        title,
                        style: context.komaText.title,
                      ),
                      const SizedBox(height: 12),
                      Flexible(
                        fit: FlexFit.loose,
                        child: content,
                      ),
                      if (actions != null && actions!.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          runSpacing: 8,
                          children: actions!,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
