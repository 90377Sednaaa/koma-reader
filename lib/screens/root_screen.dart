import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../theme/koma_motion.dart';
import 'home_shell.dart';
import 'splash_screen.dart';

/// Decides what the user sees first:
///  - [SplashScreen] on initial app launch until startup completes
///  - [HomeShell] immediately afterwards (100% local-first, zero login wall)
class RootScreen extends StatefulWidget {
  const RootScreen({
    super.key,
    this.splashDuration = const Duration(milliseconds: 1000),
    this.ready = true,
  });

  /// Minimum duration to display the animated splash screen on initial launch.
  /// Defaults to 1 second so the full entrance and finale gleam complete
  /// smoothly before dissolving into [HomeShell].
  final Duration splashDuration;

  /// Whether startup bootstrap has completed its critical boot gate.
  final bool ready;

  @override
  State<RootScreen> createState() => _RootScreenState();
}

class _RootScreenState extends State<RootScreen> {
  bool _splashComplete = false;
  Timer? _splashTimer;

  @override
  void initState() {
    super.initState();
    if (widget.splashDuration == Duration.zero) {
      _splashComplete = true;
    } else {
      _splashTimer = Timer(widget.splashDuration, () {
        if (mounted) {
          setState(() => _splashComplete = true);
        }
      });
    }
  }

  @override
  void dispose() {
    _splashTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showSplash = !widget.ready || !_splashComplete;

    final Widget child = showSplash
        ? const SplashScreen(key: ValueKey('splash-screen'))
        : const HomeShell(key: ValueKey('home-shell'));

    return ColoredBox(
      color: Colors.black,
      child: AnimatedSwitcher(
        duration: KomaDurations.medium3,
        switchInCurve: KomaEasing.emphasizedDecelerate,
        switchOutCurve: KomaEasing.emphasizedAccelerate,
        transitionBuilder: (child, animation) {
          if (child.key == const ValueKey('splash-screen')) {
            return FadeTransition(opacity: animation, child: child);
          }
          return FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.97, end: 1.0).animate(animation),
              child: child,
            ),
          );
        },
        child: child,
      ),
    );
  }
}
