import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:koma/screens/unfold/unfold_visuals.dart';

/// Visual mode for [UnfoldAmbientGlow].
enum UnfoldGlowStyle {
  /// Subtle top-right atmospheric corner glow used on the Unfold archive header.
  ambient,

  /// Optimized ReactBits-inspired liquid Iridescence shader with dynamic
  /// [UnfoldPalette] colors used on Home and Profile Unfold cards.
  iridescence,
}

/// Loads and caches lightweight Unfold card and header shaders.
class UnfoldAmbientGlowStore {
  UnfoldAmbientGlowStore._();

  static ui.FragmentProgram? _program;
  static Future<ui.FragmentProgram?>? _loading;

  static ui.FragmentProgram? _iridescenceProgram;
  static Future<ui.FragmentProgram?>? _loadingIridescence;

  static ui.FragmentProgram? get program => _program;
  static ui.FragmentProgram? get iridescenceProgram => _iridescenceProgram;

  static Future<ui.FragmentProgram?> preload() {
    if (_program != null) {
      return Future<ui.FragmentProgram?>.value(_program);
    }
    return _loading ??= _loadAmbient();
  }

  static Future<ui.FragmentProgram?> preloadIridescence() {
    if (_iridescenceProgram != null) {
      return Future<ui.FragmentProgram?>.value(_iridescenceProgram);
    }
    return _loadingIridescence ??= _loadIridescence();
  }

  static Future<ui.FragmentProgram?> _loadAmbient() async {
    try {
      final program =
          await ui.FragmentProgram.fromAsset('shaders/unfold_ambient_glow.frag');
      _program = program;
      return program;
    } catch (_) {
      _loading = null;
      return null;
    }
  }

  static Future<ui.FragmentProgram?> _loadIridescence() async {
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/unfold_card_iridescence.frag',
      );
      _iridescenceProgram = program;
      return program;
    } catch (_) {
      _loadingIridescence = null;
      return null;
    }
  }
}

/// GPU-light animated background aura for Unfold headers and cards.
///
/// Designed for zero-jank scrolling:
/// - Isolated in its own [RepaintBoundary].
/// - Evaluates loop-free analytical GLSL shaders (`ambient` or `iridescence`).
/// - Respects [isPaused] (e.g. when offstage or TickerMode disabled)
///   and system reduce-motion settings so it consumes 0 GPU frames while idle.
class UnfoldAmbientGlow extends StatefulWidget {
  const UnfoldAmbientGlow({
    super.key,
    required this.palette,
    this.intensity = 0.85,
    this.motionScale = 1.0,
    this.style = UnfoldGlowStyle.ambient,
    this.isPaused = false,
  });

  final UnfoldPalette palette;
  final double intensity;

  /// Controls how far the gradient lobes travel in [UnfoldGlowStyle.ambient].
  final double motionScale;

  /// Shader algorithm used for the backdrop.
  final UnfoldGlowStyle style;

  final bool isPaused;

  @override
  State<UnfoldAmbientGlow> createState() => _UnfoldAmbientGlowState();
}

class _UnfoldAmbientGlowState extends State<UnfoldAmbientGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  ui.FragmentProgram? _program;
  ui.FragmentShader? _shader;

  bool get _shouldAnimate {
    if (widget.isPaused) return false;
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return !disableAnimations;
  }

  ui.FragmentProgram? get _cachedProgramForStyle =>
      widget.style == UnfoldGlowStyle.iridescence
          ? UnfoldAmbientGlowStore.iridescenceProgram
          : UnfoldAmbientGlowStore.program;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 18),
    );
    _ensureProgramLoaded();
  }

  void _ensureProgramLoaded() {
    _syncProgram(_cachedProgramForStyle);
    if (_program == null) {
      final loader = widget.style == UnfoldGlowStyle.iridescence
          ? UnfoldAmbientGlowStore.preloadIridescence()
          : UnfoldAmbientGlowStore.preload();
      loader.then((prog) {
        if (mounted && prog != null) {
          setState(() => _syncProgram(prog));
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant UnfoldAmbientGlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.style != oldWidget.style) {
      _ensureProgramLoaded();
    }
    if (widget.isPaused != oldWidget.isPaused) {
      _syncTicker();
    }
  }

  void _syncTicker() {
    if (_shouldAnimate) {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    } else if (_controller.isAnimating) {
      _controller.stop();
    }
  }

  void _syncProgram(ui.FragmentProgram? prog) {
    if (identical(_program, prog) && _shader != null) return;
    _shader?.dispose();
    _shader = null;
    _program = prog;
    if (prog != null) {
      _shader = prog.fragmentShader();
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final time = _controller.value * 18.0;
          final program = _program ?? _cachedProgramForStyle;
          if (program != null && !identical(_program, program)) {
            _syncProgram(program);
          }

          final CustomPainter painter;
          if (widget.style == UnfoldGlowStyle.iridescence) {
            painter = (program != null && _shader != null)
                ? _IridescenceCardShaderPainter(
                    shader: _shader!,
                    palette: widget.palette,
                    time: time,
                    intensity: widget.intensity,
                  )
                : _IridescenceFallbackPainter(
                    palette: widget.palette,
                    progress: _controller.value,
                    intensity: widget.intensity,
                  );
          } else {
            painter = (program != null && _shader != null)
                ? _AmbientGlowShaderPainter(
                    shader: _shader!,
                    palette: widget.palette,
                    time: time,
                    intensity: widget.intensity,
                    motionScale: widget.motionScale,
                  )
                : _AmbientGlowFallbackPainter(
                    palette: widget.palette,
                    progress: _controller.value,
                    intensity: widget.intensity,
                    motionScale: widget.motionScale,
                  );
          }

          return CustomPaint(
            size: Size.infinite,
            painter: painter,
          );
        },
      ),
    );
  }
}

void _setShaderColor(ui.FragmentShader s, int index, Color c) {
  s.setFloat(index, c.r);
  s.setFloat(index + 1, c.g);
  s.setFloat(index + 2, c.b);
  s.setFloat(index + 3, c.a);
}

class _IridescenceCardShaderPainter extends CustomPainter {
  _IridescenceCardShaderPainter({
    required this.shader,
    required this.palette,
    required this.time,
    required this.intensity,
  });

  final ui.FragmentShader shader;
  final UnfoldPalette palette;
  final double time;
  final double intensity;

  static final Paint _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    shader.setFloat(0, size.width);
    shader.setFloat(1, size.height);
    shader.setFloat(2, time);
    _setShaderColor(shader, 3, palette.background);
    _setShaderColor(shader, 7, palette.primary);
    _setShaderColor(shader, 11, palette.secondary);
    _setShaderColor(shader, 15, palette.accent);
    shader.setFloat(19, intensity.clamp(0.0, 1.0));

    _paint.shader = shader;
    canvas.drawRect(Offset.zero & size, _paint);
  }

  @override
  bool shouldRepaint(covariant _IridescenceCardShaderPainter oldDelegate) =>
      oldDelegate.time != time ||
      oldDelegate.palette != palette ||
      oldDelegate.intensity != intensity ||
      oldDelegate.shader != shader;
}

class _IridescenceFallbackPainter extends CustomPainter {
  _IridescenceFallbackPainter({
    required this.palette,
    required this.progress,
    required this.intensity,
  });

  final UnfoldPalette palette;
  final double progress;
  final double intensity;

  static final Paint _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final angle = progress * math.pi * 2;
    _paint.shader = ui.Gradient.linear(
      Offset(
        size.width * (0.2 + 0.25 * math.sin(angle)),
        0,
      ),
      Offset(
        size.width * (0.8 + 0.2 * math.cos(angle)),
        size.height,
      ),
      <Color>[
        palette.background,
        Color.lerp(palette.background, palette.primary, 0.65 * intensity)!,
        Color.lerp(palette.background, palette.secondary, 0.55 * intensity)!,
        Color.lerp(palette.background, palette.accent, 0.40 * intensity)!,
      ],
      const <double>[0.0, 0.38, 0.72, 1.0],
    );
    canvas.drawRect(Offset.zero & size, _paint);
    _paint.shader = null;
  }

  @override
  bool shouldRepaint(covariant _IridescenceFallbackPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.palette != palette ||
      oldDelegate.intensity != intensity;
}

class _AmbientGlowShaderPainter extends CustomPainter {
  _AmbientGlowShaderPainter({
    required this.shader,
    required this.palette,
    required this.time,
    required this.intensity,
    required this.motionScale,
  });

  final ui.FragmentShader shader;
  final UnfoldPalette palette;
  final double time;
  final double intensity;
  final double motionScale;

  static final Paint _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    shader.setFloat(0, size.width);
    shader.setFloat(1, size.height);
    shader.setFloat(2, time);
    _setShaderColor(shader, 3, palette.primary);
    _setShaderColor(shader, 7, palette.secondary);
    _setShaderColor(shader, 11, palette.accent);
    shader.setFloat(15, intensity.clamp(0.0, 1.0));
    shader.setFloat(16, motionScale.clamp(0.0, 4.0));

    _paint.shader = shader;
    canvas.drawRect(Offset.zero & size, _paint);
  }

  @override
  bool shouldRepaint(covariant _AmbientGlowShaderPainter oldDelegate) =>
      oldDelegate.time != time ||
      oldDelegate.palette != palette ||
      oldDelegate.intensity != intensity ||
      oldDelegate.motionScale != motionScale ||
      oldDelegate.shader != shader;
}

class _AmbientGlowFallbackPainter extends CustomPainter {
  _AmbientGlowFallbackPainter({
    required this.palette,
    required this.progress,
    required this.intensity,
    required this.motionScale,
  });

  final UnfoldPalette palette;
  final double progress;
  final double intensity;
  final double motionScale;

  static final Paint _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final angle = progress * math.pi * 2;
    final cardBlend = ((motionScale - 1.0) / 1.6).clamp(0.0, 1.0);
    final spanX = 0.065 + 0.175 * cardBlend;
    final spanY = 0.055 + 0.135 * cardBlend;
    final dx = math.sin(angle) * size.width * spanX;
    final dy = math.cos(angle) * size.height * spanY;
    final breathe = 1.0 + 0.08 * math.sin(angle + 0.4);

    final primaryCenter = Offset(
      size.width * (0.98 - 0.26 * cardBlend) + dx,
      size.height * (0.30 + 0.04 * cardBlend) + dy,
    );
    final primaryRadius = size.width * (0.56 + 0.24 * cardBlend) * breathe;
    _paint.shader = ui.Gradient.radial(
      primaryCenter,
      primaryRadius,
      <Color>[
        palette.primary.withValues(alpha: 0.60 * intensity),
        palette.secondary.withValues(alpha: 0.28 * intensity),
        Colors.transparent,
      ],
      const <double>[0.0, 0.50, 1.0],
    );
    canvas.drawRect(Offset.zero & size, _paint);

    final secondaryCenter = Offset(
      size.width * (0.60 - 0.25 * cardBlend) - dx * 0.9,
      size.height * (0.28 + 0.34 * cardBlend) - dy * 0.8,
    );
    _paint.shader = ui.Gradient.radial(
      secondaryCenter,
      size.width * (0.50 + 0.18 * cardBlend),
      <Color>[
        palette.secondary.withValues(alpha: 0.42 * intensity),
        Colors.transparent,
      ],
      const <double>[0.0, 1.0],
    );
    canvas.drawRect(Offset.zero & size, _paint);

    final accentCenter = Offset(
      size.width * 0.92 +
          math.sin(angle * 2) * size.width * (0.04 + 0.08 * cardBlend),
      size.height * 0.10 + math.cos(angle) * size.height * 0.08,
    );
    _paint.shader = ui.Gradient.radial(
      accentCenter,
      size.width * 0.44,
      <Color>[
        palette.accent.withValues(alpha: 0.36 * intensity),
        Colors.transparent,
      ],
      const <double>[0.0, 1.0],
    );
    canvas.drawRect(Offset.zero & size, _paint);
    _paint.shader = null;
  }

  @override
  bool shouldRepaint(covariant _AmbientGlowFallbackPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.palette != palette ||
      oldDelegate.intensity != intensity ||
      oldDelegate.motionScale != motionScale;
}
