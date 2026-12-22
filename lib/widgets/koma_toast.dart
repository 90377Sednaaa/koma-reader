import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../theme/app_theme.dart';
import '../theme/koma_motion.dart';
import '../theme/koma_typography.dart';

OverlayEntry? _currentToastEntry;
Timer? _currentToastTimer;

/// Displays a modern floating HUD notification (capsule pill) at the top of
/// the screen that animates smoothly from top to bottom on entrance, and
/// from bottom to top on exit.
void showKomaToast(
  BuildContext context, {
  required String message,
  IconData? icon,
  bool isError = false,
  Duration? duration,
}) {
  // Errors (and the only Undo affordance) need more than a blink. Callers
  // can still override with an explicit duration (tests do).
  final effectiveDuration = duration ??
      (isError
          ? const Duration(seconds: 4)
          : const Duration(milliseconds: 2600));
  _currentToastTimer?.cancel();
  _currentToastTimer = null;
  if (_currentToastEntry != null) {
    try {
      _currentToastEntry?.remove();
    } catch (_) {}
    _currentToastEntry = null;
  }

  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => _TopToastWidget(
      message: message,
      icon: icon,
      isError: isError,
      duration: effectiveDuration,
      onDismissed: () {
        if (_currentToastEntry == entry) {
          _currentToastEntry = null;
        }
        try {
          if (entry.mounted) {
            entry.remove();
          }
        } catch (_) {}
      },
    ),
  );

  _currentToastEntry = entry;
  overlay.insert(entry);
}

class _TopToastWidget extends StatefulWidget {
  const _TopToastWidget({
    required this.message,
    this.icon,
    this.isError = false,
    required this.duration,
    required this.onDismissed,
  });

  final String message;
  final IconData? icon;
  final bool isError;
  final Duration duration;
  final VoidCallback onDismissed;

  @override
  State<_TopToastWidget> createState() => _TopToastWidgetState();
}

class _TopToastWidgetState extends State<_TopToastWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    reverseDuration: const Duration(milliseconds: 220),
  );

  late final Animation<Offset> _slideAnimation = Tween<Offset>(
    begin: const Offset(0, -1.2),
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

  @override
  void dispose() {
    _dismissTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final topPadding = MediaQuery.paddingOf(context).top + 12;

    return Positioned(
      top: topPadding,
      left: 20,
      right: 20,
      child: SlideTransition(
        position: _slideAnimation,
        child: FadeTransition(
          opacity: _fadeAnimation,
          child: GestureDetector(
            onVerticalDragEnd: (details) {
              if ((details.primaryVelocity ?? 0) < -100) {
                _dismiss();
              }
            },
            child: Center(
              child: Material(
                color: Colors.transparent,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  decoration: BoxDecoration(
                    color: colors.surfaceHigh.withValues(alpha: 0.96),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: widget.isError
                          ? AppColors.danger.withValues(alpha: 0.35)
                          : Colors.white.withValues(alpha: 0.12),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.28),
                        blurRadius: 14,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.icon != null) ...[
                        Icon(
                          widget.icon,
                          size: 19,
                          color: widget.isError ? AppColors.danger : colors.primary,
                        ),
                        const SizedBox(width: 9),
                      ],
                      Flexible(
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            widget.message,
                            maxLines: widget.isError ? 4 : 2,
                            overflow: TextOverflow.ellipsis,
                            style: context.komaText.bodyStrong.copyWith(
                              letterSpacing: -0.1,
                            ),
                          ),
                        ),
                      ),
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
