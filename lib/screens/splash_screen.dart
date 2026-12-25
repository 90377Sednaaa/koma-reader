import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'splash/koma_splash_vectors.dart';

/// Branded animated splash screen shown on app launch while services resolve.
/// Faithfully reconstructs the motion graphics from `koma-animated-splashscreen.svg`
/// with native Flutter hardware acceleration and strict aspect-ratio containment.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  /// Pre-compiles every splash SVG string into [svg.cache] before [runApp] so
  /// Frame 0 renders the logo, clouds, and moon arcs on the very first frame
  /// instead of waiting for background `compute()` isolates.
  static Future<void> precacheVectors() {
    const loaders = <SvgStringLoader>[
      SvgStringLoader(moonArcTopLeftSvg),
      SvgStringLoader(moonArcBottomRightSvg),
      SvgStringLoader(cloudTopRightSvg),
      SvgStringLoader(cloudBottomLeftSvg),
      SvgStringLoader(komaCenterpieceSvg),
      SvgStringLoader(orbitalTopRingSvg),
      SvgStringLoader(orbitalBottomRingSvg),
      SvgStringLoader(sparkleStarSvg),
      SvgStringLoader(finaleStarSvg),
    ];
    return Future.wait<void>([
      for (final loader in loaders)
        loader.loadBytes(null).then((_) {}, onError: (_) {}),
    ]);
  }

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {
  /// Cached SVG layers hoisted out of AnimatedBuilder so 60/120fps frames never
  /// re-instantiate 11 SvgPicture.string widgets per tick.
  static final Widget _moonArcTlSvg = RepaintBoundary(
    child: SvgPicture.string(moonArcTopLeftSvg, fit: BoxFit.fill),
  );
  static final Widget _moonArcBrSvg = RepaintBoundary(
    child: SvgPicture.string(moonArcBottomRightSvg, fit: BoxFit.fill),
  );
  static final Widget _cloudTrSvg = RepaintBoundary(
    child: SvgPicture.string(cloudTopRightSvg, fit: BoxFit.fill),
  );
  static final Widget _cloudBlSvg = RepaintBoundary(
    child: SvgPicture.string(cloudBottomLeftSvg, fit: BoxFit.fill),
  );
  static final Widget _centerpieceSvg = RepaintBoundary(
    child: SvgPicture.string(komaCenterpieceSvg, fit: BoxFit.fill),
  );
  static final Widget _orbitalRingsSvg = RepaintBoundary(
    child: Stack(
      fit: StackFit.expand,
      children: [
        SvgPicture.string(orbitalTopRingSvg, fit: BoxFit.fill),
        SvgPicture.string(orbitalBottomRingSvg, fit: BoxFit.fill),
      ],
    ),
  );
  static final Widget _sparkleStarSvg = RepaintBoundary(
    child: SvgPicture.string(sparkleStarSvg, width: 32, height: 32),
  );
  static final Widget _finaleStarSvg = RepaintBoundary(
    child: SvgPicture.string(finaleStarSvg, fit: BoxFit.fill),
  );

  /// Entrance animation controller (550ms snappy launch duration).
  late final AnimationController _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 550),
  )..forward();

  /// Continuous ambient controller for drift, idle gleam, and star twinkling (7000ms loop).
  late final AnimationController _ambient = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 7000),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      if (_ambient.isAnimating) _ambient.stop();
    } else if (!_ambient.isAnimating) {
      _ambient.repeat();
    }
  }

  // --- Top-Left Moon Arc Curves ---
  late final Animation<Offset> _arcTlSlide = Tween<Offset>(
    begin: const Offset(-110 / 390, -18 / 844),
    end: Offset.zero,
  ).animate(
    CurvedAnimation(
      parent: _entrance,
      curve: const Interval(0.0, 0.95, curve: Cubic(0.22, 1.0, 0.36, 1.0)),
    ),
  );

  late final Animation<double> _arcTlFade = CurvedAnimation(
    parent: _entrance,
    curve: const Interval(0.0, 0.6, curve: Curves.easeIn),
  );

  // --- Bottom-Right Moon Arc Curves ---
  late final Animation<Offset> _arcBrSlide = Tween<Offset>(
    begin: const Offset(110 / 390, 18 / 844),
    end: Offset.zero,
  ).animate(
    CurvedAnimation(
      parent: _entrance,
      curve: const Interval(0.05, 1.0, curve: Cubic(0.22, 1.0, 0.36, 1.0)),
    ),
  );

  late final Animation<double> _arcBrFade = CurvedAnimation(
    parent: _entrance,
    curve: const Interval(0.05, 0.65, curve: Curves.easeIn),
  );

  // --- Clouds Curves ---
  late final Animation<Offset> _cloudTrSlide = Tween<Offset>(
    begin: const Offset(140 / 390, 0.0),
    end: Offset.zero,
  ).animate(
    CurvedAnimation(
      parent: _entrance,
      curve: const Interval(0.08, 0.94, curve: Cubic(0.22, 1.0, 0.36, 1.0)),
    ),
  );

  late final Animation<double> _cloudTrFade = CurvedAnimation(
    parent: _entrance,
    curve: const Interval(0.08, 0.5, curve: Curves.easeIn),
  );

  late final Animation<Offset> _cloudBlSlide = Tween<Offset>(
    begin: const Offset(-140 / 390, 0.0),
    end: Offset.zero,
  ).animate(
    CurvedAnimation(
      parent: _entrance,
      curve: const Interval(0.14, 1.0, curve: Cubic(0.22, 1.0, 0.36, 1.0)),
    ),
  );

  late final Animation<double> _cloudBlFade = CurvedAnimation(
    parent: _entrance,
    curve: const Interval(0.14, 0.55, curve: Curves.easeIn),
  );

  // --- Orbital Swoosh Rings Entrance ---
  late final Animation<double> _ringFade = CurvedAnimation(
    parent: _entrance,
    curve: const Interval(0.18, 0.88, curve: Cubic(0.25, 1.0, 0.35, 1.0)),
  );

  late final Animation<double> _ringScale = Tween<double>(
    begin: 0.94,
    end: 1.0,
  ).animate(
    CurvedAnimation(
      parent: _entrance,
      curve: const Interval(0.18, 0.88, curve: Cubic(0.25, 1.0, 0.35, 1.0)),
    ),
  );

  // --- Finale Accent Star Pop Entrance (0.82s mark) ---
  late final Animation<double> _finaleStarPop = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween<double>(begin: 0.0, end: 1.32)
          .chain(CurveTween(curve: const Cubic(0.34, 1.56, 0.64, 1.0))),
      weight: 62.0,
    ),
    TweenSequenceItem(
      tween: Tween<double>(begin: 1.32, end: 0.92)
          .chain(CurveTween(curve: Curves.easeOut)),
      weight: 20.0,
    ),
    TweenSequenceItem(
      tween: Tween<double>(begin: 0.92, end: 1.0)
          .chain(CurveTween(curve: Curves.easeIn)),
      weight: 18.0,
    ),
  ]).animate(
    CurvedAnimation(
      parent: _entrance,
      curve: const Interval(0.74, 1.0),
    ),
  );

  late final Animation<double> _finaleStarRotation = Tween<double>(
    begin: -65.0 * (math.pi / 180.0),
    end: 0.0,
  ).animate(
    CurvedAnimation(
      parent: _entrance,
      curve: const Interval(0.74, 1.0, curve: Curves.easeOutCubic),
    ),
  );

  @override
  void dispose() {
    _entrance.dispose();
    _ambient.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          alignment: Alignment.center,
          child: SizedBox(
            width: 390,
            height: 844,
            child: AnimatedBuilder(
              animation: Listenable.merge([_entrance, _ambient]),
              builder: (context, _) {
                // Ambient drift offsets
                final double loop = _ambient.value * 2 * math.pi;
                final double driftLeftX = math.sin(loop) * (10 / 390);
                final double driftLeftY = math.cos(loop) * (2 / 844);
                final double driftRightX = -math.sin(loop * 1.1) * (10 / 390);
                final double driftRightY = -math.cos(loop * 1.1) * (2 / 844);

                return Stack(
                  fit: StackFit.expand,
                  children: [
                    // Solid black backing canvas
                    const ColoredBox(color: Colors.black),

                    // LAYER 1: Top-Left Crescent Moon Arc
                    FadeTransition(
                      opacity: _arcTlFade,
                      child: FractionalTranslation(
                        translation: Offset(
                          _arcTlSlide.value.dx + driftLeftX,
                          _arcTlSlide.value.dy + driftLeftY,
                        ),
                        child: _moonArcTlSvg,
                      ),
                    ),

                    // LAYER 1: Bottom-Right Crescent Moon Arc
                    FadeTransition(
                      opacity: _arcBrFade,
                      child: FractionalTranslation(
                        translation: Offset(
                          _arcBrSlide.value.dx + driftRightX,
                          _arcBrSlide.value.dy + driftRightY,
                        ),
                        child: _moonArcBrSvg,
                      ),
                    ),

                    // LAYER 2: Top-Right Traditional Cloud
                    FadeTransition(
                      opacity: _cloudTrFade,
                      child: FractionalTranslation(
                        translation: Offset(
                          _cloudTrSlide.value.dx + driftRightX * 0.8,
                          _cloudTrSlide.value.dy,
                        ),
                        child: _cloudTrSvg,
                      ),
                    ),

                    // LAYER 2: Bottom-Left Traditional Cloud
                    FadeTransition(
                      opacity: _cloudBlFade,
                      child: FractionalTranslation(
                        translation: Offset(
                          _cloudBlSlide.value.dx + driftLeftX * 0.8,
                          _cloudBlSlide.value.dy,
                        ),
                        child: _cloudBlSvg,
                      ),
                    ),

                    // LAYER 3: Blinking Ambient Stars (Loading Loop)
                    _buildTwinklingStar(
                      cx: 65,
                      cy: 232,
                      baseScale: 1.0,
                      phase: 0.0,
                      speedMultiplier: 3.3, // ~2.1s period
                    ),
                    _buildTwinklingStar(
                      cx: 290,
                      cy: 200,
                      baseScale: 0.66,
                      phase: 0.45,
                      speedMultiplier: 3.9, // ~1.8s period
                    ),
                    _buildTwinklingStar(
                      cx: 351,
                      cy: 569,
                      baseScale: 0.84,
                      phase: 0.9,
                      speedMultiplier: 3.0, // ~2.3s period
                    ),
                    _buildTwinklingStar(
                      cx: 97,
                      cy: 652,
                      baseScale: 0.54,
                      phase: 1.35,
                      speedMultiplier: 3.7, // ~1.9s period
                    ),

                    // LAYER 4: Static Centerpiece ("コマ" & "— K O M A —")
                    _centerpieceSvg,

                    // LAYER 5: Animated Orbital Swoosh Rings
                    FadeTransition(
                      opacity: _ringFade,
                      child: Transform.scale(
                        scale: _ringScale.value,
                        alignment: const Alignment(
                          (195 / 390) * 2 - 1,
                          (390 / 844) * 2 - 1,
                        ),
                        child: _orbitalRingsSvg,
                      ),
                    ),

                    // LAYER 6: Finale Accent Star (pops at top-right of logo)
                    _buildFinaleStar(),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// Builds an ambient twinkling star at normalized canvas coordinates.
  Widget _buildTwinklingStar({
    required double cx,
    required double cy,
    required double baseScale,
    required double phase,
    required double speedMultiplier,
  }) {
    final double t = (_ambient.value * speedMultiplier + phase) % 1.0;
    // Sinusoidal oscillation from 0 to 1
    final double wave = 0.5 - 0.5 * math.cos(t * 2 * math.pi);
    final double opacity = (0.16 + wave * (1.0 - 0.16)).clamp(0.0, 1.0);
    final double scale = baseScale * (0.76 + wave * (1.16 - 0.76));

    return Align(
      alignment: FractionalOffset(cx / 390.0, cy / 844.0),
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: Opacity(
          opacity: opacity,
          child: Transform.scale(
            scale: scale,
            child: _sparkleStarSvg,
          ),
        ),
      ),
    );
  }

  /// Builds the white finale accent star at (294, 344) matching the official SVG.
  Widget _buildFinaleStar() {
    if (_entrance.value < 0.74) {
      return const SizedBox.shrink();
    }

    final double entranceScale = _finaleStarPop.value;
    final double entranceRot = _finaleStarRotation.value;

    // Idle gleam when entrance completes
    double gleamScale = 1.0;
    double gleamRot = 0.0;
    if (_entrance.isCompleted) {
      final double idleT = (_ambient.value * 2.2) % 1.0;
      final double idleWave = 0.5 - 0.5 * math.cos(idleT * 2 * math.pi);
      gleamScale = 1.0 + idleWave * 0.12;
      gleamRot = idleWave * (6.0 * math.pi / 180.0);
    }

    return Transform.scale(
      scale: entranceScale * gleamScale,
      alignment: const Alignment(
        (294.0 / 390.0) * 2.0 - 1.0,
        (344.0 / 844.0) * 2.0 - 1.0,
      ),
      child: Transform.rotate(
        angle: entranceRot + gleamRot,
        alignment: const Alignment(
          (294.0 / 390.0) * 2.0 - 1.0,
          (344.0 / 844.0) * 2.0 - 1.0,
        ),
        child: _finaleStarSvg,
      ),
    );
  }
}
