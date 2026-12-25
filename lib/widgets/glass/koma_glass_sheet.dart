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
    enableDrag: true,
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
          // Non-scrollable opaque header hit target so dragging down anywhere
          // across the drag handle or title bar drives BottomSheet's native
          // swipe-to-dismiss smoothly.
          ColoredBox(
            color: Colors.transparent,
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

    return _SheetOverscrollDismiss(
      child: RepaintBoundary(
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
      ),
    );
  }
}

/// Bridges downward drags at the top of a scrollable child (`pixels <= 0`) into
/// a smooth swipe-to-dismiss gesture for [KomaGlassSheet], so long sheets can
/// be dismissed by swiping down anywhere—not only on the top handle strip.
class _SheetOverscrollDismiss extends StatefulWidget {
  const _SheetOverscrollDismiss({required this.child});

  final Widget child;

  @override
  State<_SheetOverscrollDismiss> createState() =>
      _SheetOverscrollDismissState();
}

class _SheetOverscrollDismissState extends State<_SheetOverscrollDismiss> {
  double _dragOffset = 0.0;
  bool _dismissed = false;

  void _releaseDrag() {
    if (_dismissed || _dragOffset <= 0) return;
    if (_dragOffset >= 72.0) {
      _dismissed = true;
      Navigator.of(context).maybePop();
    } else {
      setState(() => _dragOffset = 0.0);
    }
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (_dismissed || notification.metrics.axis != Axis.vertical) return false;
    if (notification is OverscrollNotification &&
        notification.dragDetails != null &&
        notification.overscroll < 0 &&
        notification.metrics.pixels <= notification.metrics.minScrollExtent) {
      setState(() {
        _dragOffset = (_dragOffset - notification.overscroll).clamp(0.0, 260.0);
      });
    } else if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null &&
        _dragOffset > 0 &&
        (notification.scrollDelta ?? 0) > 0) {
      // Pulling back upward cancels the pending dismiss drag.
      setState(() {
        _dragOffset =
            (_dragOffset - notification.scrollDelta!).clamp(0.0, 260.0);
      });
    } else if (notification is ScrollEndNotification && _dragOffset > 0) {
      _releaseDrag();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: _onScrollNotification,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: _dragOffset),
        duration: _dragOffset == 0
            ? const Duration(milliseconds: 180)
            : Duration.zero,
        curve: Curves.easeOutCubic,
        builder: (context, offset, child) => Transform.translate(
          offset: Offset(0, offset),
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}
