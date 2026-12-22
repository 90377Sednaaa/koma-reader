import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../theme/app_theme.dart';
import '../theme/koma_motion.dart';
import '../theme/koma_typography.dart';

OverlayEntry? _currentSnackbarEntry;
Timer? _currentSnackbarTimer;

/// The floating PillNavBar is 70dp tall plus 10dp of bottom padding (80dp
/// above the safe-area inset). A 16dp gap on top of that makes the snackbar
/// read as its own floating element instead of a crowded extension of the
/// nav capsule - the old 76 value actually overlapped the bar by 4dp.
const double _kBottomNavClearance = 96;

/// Pushed screens (Updates, Detail, ...) have no nav bar. Without this the
/// snackbar floats over a sea of empty space - hug the gesture inset instead.
const double _kPlainBottomClearance = 16;

/// Displays a guaranteed auto-dismissing floating frosted glass snackbar at the
/// bottom of the screen with an optional action button (e.g. "Undo").
///
/// [message] is the brief status ("Marked as read"). [subtitle], when present,
/// is a muted single-line name of the affected item - keeping a long manga
/// title out of the primary line prevents a transient confirmation from
/// wrapping into a three-line wall.
void showKomaSnackbar(
  BuildContext context, {
  required String message,
  String? subtitle,
  String? actionLabel,
  VoidCallback? onAction,
  Duration duration = const Duration(seconds: 3),
  IconData? icon,
}) {
  _currentSnackbarTimer?.cancel();
  _currentSnackbarTimer = null;
  if (_currentSnackbarEntry != null) {
    try {
      _currentSnackbarEntry?.remove();
    } catch (_) {}
    _currentSnackbarEntry = null;
  }

  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  // Resolve this at call time: the OverlayEntry builder is a separate tree and
  // has no Scaffold ancestor that reflects the screen making the request.
  final bottomClearance =
      (Scaffold.maybeOf(context)?.widget.bottomNavigationBar != null)
          ? _kBottomNavClearance
          : _kPlainBottomClearance;

  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => _BottomSnackbarWidget(
      message: message,
      subtitle: subtitle,
      actionLabel: actionLabel,
      onAction: onAction,
      icon: icon,
      duration: duration,
      bottomClearance: bottomClearance,
      onDismissed: () {
        if (_currentSnackbarEntry == entry) {
          _currentSnackbarEntry = null;
        }
        try {
          if (entry.mounted) {
            entry.remove();
          }
        } catch (_) {}
      },
    ),
  );

  _currentSnackbarEntry = entry;
  overlay.insert(entry);
}

class _BottomSnackbarWidget extends StatefulWidget {
  const _BottomSnackbarWidget({
    required this.message,
    this.subtitle,
    this.actionLabel,
    this.onAction,
    this.icon,
    required this.duration,
    required this.bottomClearance,
    required this.onDismissed,
  });

  final String message;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final IconData? icon;
  final Duration duration;
  final double bottomClearance;
  final VoidCallback onDismissed;

  @override
  State<_BottomSnackbarWidget> createState() => _BottomSnackbarWidgetState();
}

class _BottomSnackbarWidgetState extends State<_BottomSnackbarWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    reverseDuration: const Duration(milliseconds: 220),
  );

  late final Animation<Offset> _slideAnimation = Tween<Offset>(
    begin: const Offset(0, 1.2),
    end: Offset.zero,
  ).animate(CurvedAnimation(
    parent: _controller,
    curve: KomaEasing.emphasizedDecelerate,
    reverseCurve: KomaEasing.emphasizedAccelerate,
  ));

  late final Animation<double> _fadeAnimation = CurvedAnimation(
    parent: _controller,
    curve: KomaEasing.standardDecelerate,
    reverseCurve: KomaEasing.standardAccelerate,
  );

  Timer? _dismissTimer;

  @override
  void initState() {
    super.initState();
    _controller.forward();
    _dismissTimer = Timer(widget.duration, _dismiss);
  }

  void _dismiss() {
    _dismissTimer?.cancel();
    _dismissTimer = null;
    if (!mounted) return;
    _controller.reverse().then((_) {
      if (mounted) widget.onDismissed();
    });
  }

  void _dismissImmediate() {
    _dismissTimer?.cancel();
    _dismissTimer = null;
    if (mounted) widget.onDismissed();
  }

  @override
  void dispose() {
    _dismissTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isLight = Theme.of(context).brightness == Brightness.light;
    final actionColor = isLight ? colors.primary : colors.secondary;
    final bottomInset =
        MediaQuery.paddingOf(context).bottom + widget.bottomClearance;

    return Positioned(
      bottom: bottomInset,
      left: 16,
      right: 16,
      child: SlideTransition(
        position: _slideAnimation,
        child: FadeTransition(
          opacity: _fadeAnimation,
          child: Dismissible(
            key: UniqueKey(),
            direction: DismissDirection.horizontal,
            onDismissed: (_) => _dismissImmediate(),
            child: Material(
              color: Colors.transparent,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: colors.surfaceHigh.withValues(alpha: 0.96),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.12),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.32),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(
                      widget.icon ?? Icons.check_circle_outline_rounded,
                      size: 18,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.message,
                              // The status is the headline. Cap it so a long
                              // string can never dwarf this transient surface.
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: context.komaText.bodyStrong,
                            ),
                            if (widget.subtitle != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                widget.subtitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.komaText.bodySmall,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (widget.actionLabel != null) ...[
                      const SizedBox(width: 8),
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          // 48dp minimum: Undo must be a reliable target,
                          // not a thin text sliver.
                          minimumSize: const Size(48, 48),
                          tapTargetSize: MaterialTapTargetSize.padded,
                          foregroundColor: actionColor,
                        ),
                        onPressed: () {
                          _dismiss();
                          widget.onAction?.call();
                        },
                        child: Text(
                          widget.actionLabel!,
                          style: context.komaText.label.copyWith(
                            fontWeight: FontWeight.w700,
                            color: actionColor,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
