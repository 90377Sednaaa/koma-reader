import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import '../../theme/koma_motion.dart';
import '../../theme/koma_typography.dart';

/// Shared M3 Expressive entrance/exit motion for every modal sheet in Koma.
const AnimationStyle kKomaSheetAnimationStyle = AnimationStyle(
  curve: KomaSpringCurves.expressiveDefaultSpatial,
  reverseCurve: KomaEasing.emphasizedAccelerate,
  duration: KomaDurations.expressiveSheetEnter, // matches durationSeconds: 0.46
  reverseDuration: KomaDurations.short4,
);

/// Opens a modal bottom sheet with Koma's shared animation and scrim style.
///
/// Stateful sheets whose header trailing action or pinned footer depend on
/// internal state return [KomaGlassSheet] directly inside [builder] via this
/// helper so every sheet shares one modal configuration without nesting shells.
Future<T?> showKomaSheetModal<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  Color? barrierColor,
}) {
  final screenWidth = MediaQuery.sizeOf(context).width;
  final sheetWidth =
      screenWidth < 600 ? screenWidth : math.min(screenWidth, 560.0);

  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: barrierColor,
    constraints: BoxConstraints(
      minWidth: sheetWidth,
      maxWidth: sheetWidth,
    ),
    sheetAnimationStyle: kKomaSheetAnimationStyle,
    builder: builder,
  );
}

/// Opens [builder] inside a [KomaGlassSheet] modal bottom sheet.
Future<T?> showKomaGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  String? title,
  String? subtitle,
  Widget? trailingAction,
  Widget? footer,
  bool isScrollControlled = true,
  double maxHeightFactor = 0.85,
  bool avoidKeyboard = false,
  Key? handleKey,
}) {
  return showKomaSheetModal<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    builder: (ctx) => KomaGlassSheet(
      title: title,
      subtitle: subtitle,
      trailingAction: trailingAction,
      footer: footer,
      maxHeight: MediaQuery.sizeOf(ctx).height * maxHeightFactor,
      avoidKeyboard: avoidKeyboard,
      handleKey: handleKey,
      child: builder(ctx),
    ),
  );
}

/// Defers [onSettled] until the hosting route's entrance transition finishes.
///
/// When there is no animating route transition (already settled or mounted in
/// a test without a route animation), schedules [onSettled] for the next
/// post-frame callback. Returns a cancel callback to invoke in `dispose`.
VoidCallback whenSheetTransitionSettled(
  BuildContext context,
  VoidCallback onSettled,
) {
  var cancelled = false;
  var fired = false;

  void fire() {
    if (cancelled || fired) return;
    fired = true;
    onSettled();
  }

  final anim = ModalRoute.of(context)?.animation;
  if (anim == null ||
      anim.status == AnimationStatus.completed ||
      anim.status == AnimationStatus.dismissed) {
    WidgetsBinding.instance.addPostFrameCallback((_) => fire());
    return () {
      cancelled = true;
    };
  }

  void listener(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      anim.removeStatusListener(listener);
      fire();
    }
  }

  anim.addStatusListener(listener);
  return () {
    cancelled = true;
    anim.removeStatusListener(listener);
  };
}

class KomaGlassSheet extends StatelessWidget {
  const KomaGlassSheet({
    super.key,
    required this.child,
    this.title,
    this.subtitle,
    this.trailingAction,
    this.footer,
    this.maxHeight,
    this.avoidKeyboard = false,
    this.handleKey,
  });

  final Widget child;
  final String? title;
  final String? subtitle;
  final Widget? trailingAction;
  final Widget? footer;
  final double? maxHeight;
  final bool avoidKeyboard;
  final Key? handleKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.08);

    Widget body = SafeArea(
      top: false,
      left: false,
      right: false,
      bottom: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              key: handleKey ?? const ValueKey('koma_sheet_handle'),
              margin: const EdgeInsets.only(top: 10, bottom: 8),
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: colors.textMuted.withValues(alpha: 0.30),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          if (title != null || subtitle != null || trailingAction != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 16, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (title != null)
                          Text(
                            title!,
                            style: context.komaText.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (subtitle != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle!,
                            style: context.komaText.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (trailingAction != null) ...[
                    const SizedBox(width: 8),
                    trailingAction!,
                  ],
                ],
              ),
            ),
          Flexible(child: child),
          if (footer != null)
            Container(
              decoration: BoxDecoration(
                color: colors.surfaceHigh,
                border: Border(
                  top: BorderSide(
                    color: context.komaHairline(
                      Colors.white.withValues(alpha: 0.06),
                    ),
                  ),
                ),
              ),
              child: footer!,
            ),
        ],
      ),
    );

    if (avoidKeyboard) {
      body = Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: body,
      );
    }

    return RepaintBoundary(
      child: Container(
        width: double.infinity,
        constraints:
            maxHeight != null ? BoxConstraints(maxHeight: maxHeight!) : null,
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(
            top: BorderSide(color: borderColor, width: 1),
          ),
        ),
        child: Material(
          color: colors.surfaceHigh,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          clipBehavior: Clip.antiAlias,
          child: body,
        ),
      ),
    );
  }
}
