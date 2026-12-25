import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'package:koma/screens/unfold/unfold_visuals.dart';
import 'package:koma/theme/koma_motion.dart';

/// Per-slide shader algorithm. The order maps 1:1 onto the `uStyleA` /
/// `uStyleB` float selectors in `shaders/unfold_field.frag`:
/// 0 = mesh, 1 = silk, 2 = aurora, 3 = ink.
///
/// A reel deliberately walks through different *algorithms*, not just different
/// palettes, so consecutive slides never read as the same background re-tinted.
const List<UnfoldBackgroundStyle> unfoldSlideStyles = <UnfoldBackgroundStyle>[
  UnfoldBackgroundStyle.grainient, // 0 Intro      - mesh
  UnfoldBackgroundStyle.aurora, // 1 Volume     - aurora
  UnfoldBackgroundStyle.iridescence, // 2 Obsession  - silk
  UnfoldBackgroundStyle.grainient, // 3 New Worlds - mesh (bare)
  UnfoldBackgroundStyle.colorBends, // 4 Top Manga  - ink
  UnfoldBackgroundStyle.aurora, // 5 Persona    - aurora
  UnfoldBackgroundStyle.grainient, // 6 Finale     - mesh
];

/// Slightly different exposure per algorithm so no style blows out to white.
double unfoldFieldGain(UnfoldBackgroundStyle style) {
  switch (style) {
    case UnfoldBackgroundStyle.grainient:
      return 0.95;
    case UnfoldBackgroundStyle.iridescence:
      return 0.90;
    case UnfoldBackgroundStyle.aurora:
      return 0.95;
    case UnfoldBackgroundStyle.colorBends:
      return 0.92;
  }
}

UnfoldBackgroundStyle unfoldSlideStyle(int index) =>
    unfoldSlideStyles[index % unfoldSlideStyles.length];

/// Deterministic per-slide palette. Each slide gets its own harmony set so the
/// reel changes mood as well as technique.
UnfoldPalette unfoldSlidePalette(int seed, int index) =>
    generateUnfoldPalette(seed + index);

/// Float offsets into the flat uniform array of `unfold_field.frag`.
///
/// Flutter's `FragmentShader.setFloat` indexes a flat float array where a `vec2`
/// occupies two slots and a `vec4` occupies four, in declaration order. These
/// constants must stay in sync with the uniform block in the shader.
class UnfoldFieldUniforms {
  const UnfoldFieldUniforms._();

  static const int resolution = 0; // vec2 -> 0, 1
  static const int time = 2;
  static const int a0 = 3; // vec4 -> 3..6
  static const int b0 = 7;
  static const int c0 = 11;
  static const int d0 = 15;
  static const int a1 = 19; // vec4 -> 19..22
  static const int b1 = 23;
  static const int c1 = 27;
  static const int d1 = 31;
  static const int mix = 35;
  static const int mode = 36;
  static const int grain = 37;
  static const int gain0 = 38;
  static const int gain1 = 39;
  static const int styleA = 40;
  static const int styleB = 41;
}

/// Paints the unified field for one frame of a transition.
class UnfoldFieldPainter extends CustomPainter {
  UnfoldFieldPainter({
    required this.program,
    this.shader,
    required this.paletteA,
    required this.paletteB,
    required this.styleA,
    required this.styleB,
    required this.mix,
    required this.mode,
    required this.time,
    required this.grain,
  });

  final ui.FragmentProgram program;
  final ui.FragmentShader? shader;
  final UnfoldPalette paletteA;
  final UnfoldPalette paletteB;
  final UnfoldBackgroundStyle styleA;
  final UnfoldBackgroundStyle styleB;
  final double mix;
  final double mode;
  final double time;
  final double grain;

  static final Paint _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    final shader = this.shader ?? program.fragmentShader();

    shader.setFloat(UnfoldFieldUniforms.resolution, size.width);
    shader.setFloat(UnfoldFieldUniforms.resolution + 1, size.height);
    shader.setFloat(UnfoldFieldUniforms.time, time);

    _setColor(shader, UnfoldFieldUniforms.a0, paletteA.background);
    _setColor(shader, UnfoldFieldUniforms.b0, paletteA.primary);
    _setColor(shader, UnfoldFieldUniforms.c0, paletteA.secondary);
    _setColor(shader, UnfoldFieldUniforms.d0, paletteA.accent);

    _setColor(shader, UnfoldFieldUniforms.a1, paletteB.background);
    _setColor(shader, UnfoldFieldUniforms.b1, paletteB.primary);
    _setColor(shader, UnfoldFieldUniforms.c1, paletteB.secondary);
    _setColor(shader, UnfoldFieldUniforms.d1, paletteB.accent);

    shader.setFloat(UnfoldFieldUniforms.mix, mix.clamp(0.0, 1.0));
    shader.setFloat(UnfoldFieldUniforms.mode, mode);
    shader.setFloat(UnfoldFieldUniforms.grain, grain);
    shader.setFloat(UnfoldFieldUniforms.gain0, unfoldFieldGain(styleA));
    shader.setFloat(UnfoldFieldUniforms.gain1, unfoldFieldGain(styleB));
    shader.setFloat(UnfoldFieldUniforms.styleA, styleA.index.toDouble());
    shader.setFloat(UnfoldFieldUniforms.styleB, styleB.index.toDouble());

    _paint.shader = shader;
    canvas.drawRect(Offset.zero & size, _paint);
  }

  void _setColor(ui.FragmentShader shader, int index, Color color) {
    shader.setFloat(index, color.r);
    shader.setFloat(index + 1, color.g);
    shader.setFloat(index + 2, color.b);
    shader.setFloat(index + 3, color.a);
  }

  @override
  bool shouldRepaint(covariant UnfoldFieldPainter oldDelegate) =>
      oldDelegate.time != time ||
      oldDelegate.mix != mix ||
      oldDelegate.mode != mode ||
      oldDelegate.grain != grain ||
      oldDelegate.styleA != styleA ||
      oldDelegate.styleB != styleB ||
      oldDelegate.paletteA != paletteA ||
      oldDelegate.paletteB != paletteB ||
      oldDelegate.shader != shader;
}

/// Loads and caches the unified field program.
class UnfoldFieldStore {
  UnfoldFieldStore._();

  static ui.FragmentProgram? _program;
  static Future<ui.FragmentProgram?>? _loading;

  static ui.FragmentProgram? get program => _program;

  static Future<ui.FragmentProgram?> preload() {
    if (_program != null) {
      return Future<ui.FragmentProgram?>.value(_program);
    }
    return _loading ??= _load();
  }

  static Future<ui.FragmentProgram?> _load() async {
    try {
      final ui.FragmentProgram program =
          await ui.FragmentProgram.fromAsset('shaders/unfold_field.frag');
      _program = program;
      return program;
    } catch (_) {
      // Tests and unsupported devices have no shader compiler; the widget
      // falls back to the CPU painters.
      _loading = null;
      return null;
    }
  }
}

/// Full-bleed background that crossfades between two field algorithms.
///
/// [mix] is supplied by the caller's transition controller so the shader
/// dissolve and the cover choreography stay on one timeline.
class UnfoldFieldBackground extends StatefulWidget {
  const UnfoldFieldBackground({
    super.key,
    required this.paletteA,
    required this.paletteB,
    required this.styleA,
    required this.styleB,
    this.mix = 0.0,
    this.mode = 1.0,
    this.isPaused = false,
    this.fixedTime,
  });

  final UnfoldPalette paletteA;
  final UnfoldPalette paletteB;
  final UnfoldBackgroundStyle styleA;
  final UnfoldBackgroundStyle styleB;
  final double mix;
  final double mode;
  final bool isPaused;

  /// When set, the field is evaluated at this exact time instead of animating.
  /// Used by the poster export so the PNG is deterministic.
  final double? fixedTime;

  @override
  State<UnfoldFieldBackground> createState() => _UnfoldFieldBackgroundState();
}

class _UnfoldFieldBackgroundState extends State<UnfoldFieldBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  ui.FragmentProgram? _program;
  ui.FragmentShader? _shader;

  bool _reducedMotion = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 15),
    );
    _syncProgram(UnfoldFieldStore.program);
    if (_program == null) {
      UnfoldFieldStore.preload().then((ui.FragmentProgram? program) {
        if (mounted && program != null) {
          setState(() => _syncProgram(program));
        }
      });
    }
  }

  void _syncTicker() {
    final shouldRun =
        widget.fixedTime == null && !widget.isPaused && !_reducedMotion;
    if (shouldRun) {
      if (!_controller.isAnimating) _controller.repeat();
    } else if (_controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = KomaMotion.reducedOf(context);
    _syncTicker();
  }

  void _syncProgram(ui.FragmentProgram? program) {
    if (identical(_program, program) && _shader != null) return;
    _shader?.dispose();
    _shader = null;
    _program = program;
    if (program != null) {
      _shader = program.fragmentShader();
    }
  }

  @override
  void didUpdateWidget(covariant UnfoldFieldBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.fixedTime != oldWidget.fixedTime ||
        widget.isPaused != oldWidget.isPaused) {
      _syncTicker();
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    _controller.dispose();
    super.dispose();
  }

  CustomPainter _fallbackPainter(double progress) {
    // Without a shader compiler there is nothing to dissolve, so fall back to
    // the CPU painter of whichever side of the transition is dominant.
    final style =
        widget.mix < 0.5 ? widget.styleA : widget.styleB;
    final palette =
        widget.mix < 0.5 ? widget.paletteA : widget.paletteB;
    switch (style) {
      case UnfoldBackgroundStyle.grainient:
        return GrainientPainter(
            palette: palette, progress: progress, slideIndex: 0);
      case UnfoldBackgroundStyle.iridescence:
        return IridescencePainter(
            palette: palette, progress: progress, slideIndex: 0);
      case UnfoldBackgroundStyle.aurora:
        return AuroraPainter(
            palette: palette, progress: progress, slideIndex: 0);
      case UnfoldBackgroundStyle.colorBends:
        return ColorBendsPainter(
            palette: palette, progress: progress, slideIndex: 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (BuildContext context, Widget? _) {
          final double progress = _controller.value;
          final double time = widget.fixedTime ?? progress * 15.0;
          final ui.FragmentProgram? program =
              _program ?? UnfoldFieldStore.program;
          if (program != null && !identical(_program, program)) {
            _syncProgram(program);
          }

          final CustomPainter painter = (program != null && _shader != null)
              ? UnfoldFieldPainter(
                  program: program,
                  shader: _shader,
                  paletteA: widget.paletteA,
                  paletteB: widget.paletteB,
                  styleA: widget.styleA,
                  styleB: widget.styleB,
                  mix: widget.mix,
                  mode: widget.mode,
                  time: time,
                  grain: widget.isPaused ? 0.0 : 1.0,
                )
              : _fallbackPainter(progress);

          return CustomPaint(size: Size.infinite, painter: painter);
        },
      ),
    );
  }
}
