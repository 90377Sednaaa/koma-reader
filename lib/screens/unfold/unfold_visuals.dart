import 'dart:math';
import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';

class UnfoldPalette {
  const UnfoldPalette({
    required this.primary,
    required this.secondary,
    required this.tertiary,
    required this.background,
    required this.accent,
  });

  final Color primary;
  final Color secondary;
  final Color tertiary;
  final Color background;
  final Color accent;
}

/// 4 procedural background visual styles inspired directly by React Bits.
enum UnfoldBackgroundStyle {
  grainient,
  iridescence,
  aurora,
  colorBends,
}

/// Deterministically assigns 1 consistent background style per Unfold period.
UnfoldBackgroundStyle backgroundStyleForSeed(int seed) {
  final index = seed.abs() % UnfoldBackgroundStyle.values.length;
  return UnfoldBackgroundStyle.values[index];
}

/// Registry and cache for native GPU FragmentPrograms for Unfold backgrounds.
class UnfoldShaderStore {
  static final Map<UnfoldBackgroundStyle, ui.FragmentProgram> _cache = {};

  static String assetFor(UnfoldBackgroundStyle style) {
    switch (style) {
      case UnfoldBackgroundStyle.grainient:
        return 'shaders/grainient.frag';
      case UnfoldBackgroundStyle.iridescence:
        return 'shaders/iridescence.frag';
      case UnfoldBackgroundStyle.aurora:
        return 'shaders/aurora.frag';
      case UnfoldBackgroundStyle.colorBends:
        return 'shaders/color_bends.frag';
    }
  }

  static ui.FragmentProgram? get(UnfoldBackgroundStyle style) => _cache[style];

  static Future<ui.FragmentProgram?> load(UnfoldBackgroundStyle style) async {
    if (_cache.containsKey(style)) return _cache[style];
    try {
      final program = await ui.FragmentProgram.fromAsset(assetFor(style));
      _cache[style] = program;
      return program;
    } catch (_) {
      return null;
    }
  }

  static Future<void> preloadAll() async {
    for (final style in UnfoldBackgroundStyle.values) {
      await load(style);
    }
  }
}

/// Renders the compiled GLSL FragmentShader on the GPU across the canvas.
class ShaderBackgroundPainter extends CustomPainter {
  final ui.FragmentProgram program;
  final ui.FragmentShader? shader;
  final UnfoldBackgroundStyle style;
  final UnfoldPalette palette;
  final double time;
  final int slideIndex;

  ShaderBackgroundPainter({
    required this.program,
    this.shader,
    required this.style,
    required this.palette,
    required this.time,
    required this.slideIndex,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final shader = this.shader ?? program.fragmentShader();

    // 0, 1: uResolution
    shader.setFloat(0, size.width);
    shader.setFloat(1, size.height);
    // 2: uTime
    shader.setFloat(2, time);

    switch (style) {
      case UnfoldBackgroundStyle.grainient:
        _setColor(shader, 3, palette.background);
        _setColor(shader, 7, palette.primary);
        _setColor(shader, 11, palette.secondary);
        _setColor(shader, 15, palette.accent);
        break;

      case UnfoldBackgroundStyle.iridescence:
        _setColor(shader, 3, palette.primary);
        _setColor(shader, 7, palette.accent);
        break;

      case UnfoldBackgroundStyle.aurora:
        _setColor(shader, 3, palette.primary);
        _setColor(shader, 7, palette.secondary);
        _setColor(shader, 11, palette.accent);
        break;

      case UnfoldBackgroundStyle.colorBends:
        _setColor(shader, 3, palette.primary);
        _setColor(shader, 7, palette.secondary);
        _setColor(shader, 11, palette.accent);
        break;
    }

    final paint = Paint()..shader = shader;
    canvas.drawRect(Offset.zero & size, paint);
  }

  void _setColor(ui.FragmentShader shader, int index, Color color) {
    shader.setFloat(index, color.r);
    shader.setFloat(index + 1, color.g);
    shader.setFloat(index + 2, color.b);
    shader.setFloat(index + 3, color.a);
  }

  @override
  bool shouldRepaint(covariant ShaderBackgroundPainter oldDelegate) =>
      oldDelegate.time != time ||
      oldDelegate.palette != palette ||
      oldDelegate.slideIndex != slideIndex ||
      oldDelegate.style != style ||
      oldDelegate.shader != shader;
}

const List<UnfoldPalette> _replayPalettes = <UnfoldPalette>[
  // 1. Electric Indigo & Coral
  UnfoldPalette(
    primary: Color(0xFF6366F1),
    secondary: Color(0xFFEC4899),
    tertiary: Color(0xFFFB7185),
    background: Color(0xFF0A081C),
    accent: Color(0xFF38BDF8),
  ),
  // 2. Infrared Rose & Violet
  UnfoldPalette(
    primary: Color(0xFFE11D48),
    secondary: Color(0xFF9333EA),
    tertiary: Color(0xFFFB923C),
    background: Color(0xFF160712),
    accent: Color(0xFFFDA4AF),
  ),
  // 3. Cobalt & Hyper Magenta
  UnfoldPalette(
    primary: Color(0xFF2563EB),
    secondary: Color(0xFFD946EF),
    tertiary: Color(0xFF38BDF8),
    background: Color(0xFF070D1F),
    accent: Color(0xFFC084FC),
  ),
  // 4. Emerald Aurora & Sky
  UnfoldPalette(
    primary: Color(0xFF059669),
    secondary: Color(0xFF0284C7),
    tertiary: Color(0xFF34D399),
    background: Color(0xFF051512),
    accent: Color(0xFF38BDF8),
  ),
  // 5. Solar Tangelo & Plum
  UnfoldPalette(
    primary: Color(0xFFEA580C),
    secondary: Color(0xFF7E22CE),
    tertiary: Color(0xFFF59E0B),
    background: Color(0xFF170A10),
    accent: Color(0xFFFBBF24),
  ),
  // 6. Cyber Teal & Orchid
  UnfoldPalette(
    primary: Color(0xFF0891B2),
    secondary: Color(0xFFC026D3),
    tertiary: Color(0xFF2DD4BF),
    background: Color(0xFF061318),
    accent: Color(0xFF67E8F9),
  ),
  // 7. Ultraviolet & Crimson
  UnfoldPalette(
    primary: Color(0xFF7C3AED),
    secondary: Color(0xFFF43F5E),
    tertiary: Color(0xFFA855F7),
    background: Color(0xFF11081E),
    accent: Color(0xFFF0ABFC),
  ),
  // 8. Midnight Sapphire & Gold
  UnfoldPalette(
    primary: Color(0xFF1D4ED8),
    secondary: Color(0xFFD97706),
    tertiary: Color(0xFF60A5FA),
    background: Color(0xFF080E1D),
    accent: Color(0xFFFDE047),
  ),
];

/// Deterministically selects one of the 8 Apple Replay-inspired saturated palettes.
UnfoldPalette generateUnfoldPalette(int seed) {
  final index = seed.abs() % _replayPalettes.length;
  final base = _replayPalettes[index];

  // Subtle harmonic tweak bounded within eye-safe limits.
  final shift = ((seed.abs() ~/ _replayPalettes.length) % 16) - 8;
  final shiftedAccent = Color.fromARGB(
    255,
    (base.accent.r * 255.0 + shift).round().clamp(0, 255),
    (base.accent.g * 255.0 + shift).round().clamp(0, 255),
    (base.accent.b * 255.0 + shift).round().clamp(0, 255),
  );

  return UnfoldPalette(
    primary: base.primary,
    secondary: base.secondary,
    tertiary: base.tertiary,
    background: base.background,
    accent: shiftedAccent,
  );
}

/// Generates saturated Replay palettes for showcase cards (Home, Profile, Archive).
UnfoldPalette generateVibrantUnfoldPalette(int seed) =>
    generateUnfoldPalette(seed);

/// Per-app-launch random seed so Home & Profile Unfold showcase cards pick
/// a fresh color palette each time Koma launches.
final int kUnfoldSessionLaunchSeed = Random().nextInt(1 << 20);

/// Refined, harmonious showcase palettes designed for Home and Profile Unfold
/// cards: warm-cool tonal pairings that stay rich on `#0E1018` without neon glare.
const List<UnfoldPalette> kUnfoldCardPalettes = <UnfoldPalette>[
  // 1. Velvet Indigo
  UnfoldPalette(
    primary: Color(0xFF5B4FE9),
    secondary: Color(0xFF2E2A6E),
    tertiary: Color(0xFF818CF8),
    background: Color(0xFF0E1018),
    accent: Color(0xFFA599FF),
  ),
  // 2. Amber Dusk
  UnfoldPalette(
    primary: Color(0xFFD97706),
    secondary: Color(0xFF881337),
    tertiary: Color(0xFFF59E0B),
    background: Color(0xFF0E1018),
    accent: Color(0xFFFBBF24),
  ),
  // 3. Crimson Velvet
  UnfoldPalette(
    primary: Color(0xFFBE123C),
    secondary: Color(0xFF4C1D95),
    tertiary: Color(0xFFFB7185),
    background: Color(0xFF0E1018),
    accent: Color(0xFFFDA4AF),
  ),
  // 4. Pine & Seafoam
  UnfoldPalette(
    primary: Color(0xFF0D9488),
    secondary: Color(0xFF1E3A5F),
    tertiary: Color(0xFF2DD4BF),
    background: Color(0xFF0E1018),
    accent: Color(0xFF5EEAD4),
  ),
  // 5. Midnight Plum
  UnfoldPalette(
    primary: Color(0xFF7C3AED),
    secondary: Color(0xFF3B1D5E),
    tertiary: Color(0xFFA78BFA),
    background: Color(0xFF0E1018),
    accent: Color(0xFFC4B5FD),
  ),
  // 6. Cobalt Aurora
  UnfoldPalette(
    primary: Color(0xFF2563EB),
    secondary: Color(0xFF0F766E),
    tertiary: Color(0xFF60A5FA),
    background: Color(0xFF0E1018),
    accent: Color(0xFF67E8F9),
  ),
  // 7. Solar Terracotta
  UnfoldPalette(
    primary: Color(0xFFEA580C),
    secondary: Color(0xFF6B21A8),
    tertiary: Color(0xFFFB923C),
    background: Color(0xFF0E1018),
    accent: Color(0xFFFDE047),
  ),
  // 8. Rose Obsidian
  UnfoldPalette(
    primary: Color(0xFFDB2777),
    secondary: Color(0xFF1E3A8A),
    tertiary: Color(0xFFF472B6),
    background: Color(0xFF0E1018),
    accent: Color(0xFFFBCFE8),
  ),
];

/// Deterministically selects a harmonious showcase card palette for [seed].
UnfoldPalette unfoldCardPaletteForSeed(int seed) =>
    kUnfoldCardPalettes[seed.abs() % kUnfoldCardPalettes.length];


/// Unified procedural background widget isolated in its own RepaintBoundary.
class UnfoldProceduralBackground extends StatefulWidget {
  const UnfoldProceduralBackground({
    super.key,
    required this.palette,
    required this.style,
    this.slideIndex = 0,
    this.isPaused = false,
  });

  final UnfoldPalette palette;
  final UnfoldBackgroundStyle style;
  final int slideIndex;
  final bool isPaused;

  @override
  State<UnfoldProceduralBackground> createState() =>
      _UnfoldProceduralBackgroundState();
}

class _UnfoldProceduralBackgroundState extends State<UnfoldProceduralBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  ui.FragmentProgram? _program;
  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 15),
    );
    if (!widget.isPaused) {
      _controller.repeat();
    }
    _syncProgram(UnfoldShaderStore.get(widget.style));
    if (_program == null) {
      _loadShader();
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

  void _loadShader() {
    UnfoldShaderStore.load(widget.style).then((prog) {
      if (mounted && prog != null) {
        setState(() {
          _syncProgram(prog);
        });
      }
    });
  }

  @override
  void didUpdateWidget(covariant UnfoldProceduralBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPaused != oldWidget.isPaused) {
      if (widget.isPaused) {
        _controller.stop();
      } else {
        _controller.repeat();
      }
    }
    if (widget.style != oldWidget.style) {
      _syncProgram(UnfoldShaderStore.get(widget.style));
      if (_program == null) {
        _loadShader();
      }
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    _controller.dispose();
    super.dispose();
  }

  CustomPainter _buildFallbackPainter(double progress) {
    switch (widget.style) {
      case UnfoldBackgroundStyle.grainient:
        return GrainientPainter(
          palette: widget.palette,
          progress: progress,
          slideIndex: widget.slideIndex,
        );
      case UnfoldBackgroundStyle.iridescence:
        return IridescencePainter(
          palette: widget.palette,
          progress: progress,
          slideIndex: widget.slideIndex,
        );
      case UnfoldBackgroundStyle.aurora:
        return AuroraPainter(
          palette: widget.palette,
          progress: progress,
          slideIndex: widget.slideIndex,
        );
      case UnfoldBackgroundStyle.colorBends:
        return ColorBendsPainter(
          palette: widget.palette,
          progress: progress,
          slideIndex: widget.slideIndex,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final progress = _controller.value;
          final time = progress * 15.0;
          final program = _program ?? UnfoldShaderStore.get(widget.style);
          if (program != null && !identical(_program, program)) {
            _syncProgram(program);
          }

          final painter = (program != null && _shader != null)
              ? ShaderBackgroundPainter(
                  program: program,
                  shader: _shader,
                  style: widget.style,
                  palette: widget.palette,
                  time: time,
                  slideIndex: widget.slideIndex,
                )
              : _buildFallbackPainter(progress);

          return CustomPaint(
            size: Size.infinite,
            painter: painter,
          );
        },
      ),
    );
  }
}

/// 1. React Bits Grainient inspired painter:
/// Organic silk fluid drift with harmonic currents and subtle filmic grain.
class GrainientPainter extends CustomPainter {
  GrainientPainter({
    required this.palette,
    required this.progress,
    required this.slideIndex,
  });

  final UnfoldPalette palette;
  final double progress;
  final int slideIndex;

  static final Paint _bgPaint = Paint();
  static final Paint _grainPaint = Paint()..style = PaintingStyle.fill;
  static final Paint _silkPaint = Paint()
    ..style = PaintingStyle.fill
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 42);

  @override
  void paint(Canvas canvas, Size size) {
    _bgPaint.color = palette.background;
    canvas.drawRect(Offset.zero & size, _bgPaint);

    final angle = progress * 2 * pi;

    // Silk convection layers
    _drawSilkStream(canvas, size, angle, 0.35, palette.primary.withValues(alpha: 0.28));
    _drawSilkStream(canvas, size, angle * 1.2 + pi / 3, 0.65, palette.secondary.withValues(alpha: 0.22));
    _drawSilkStream(canvas, size, angle * 0.8 + pi, 0.50, palette.tertiary.withValues(alpha: 0.18));

    // Filmic noise grain dots
    _drawGrain(canvas, size, angle);
  }

  void _drawSilkStream(Canvas canvas, Size size, double angle, double yRatio, Color color) {
    final path = Path();
    final yBase = size.height * (yRatio + sin(angle * 0.7) * 0.06);
    path.moveTo(0, yBase);

    final steps = 6;
    final dx = size.width / steps;
    for (int i = 0; i <= steps; i++) {
      final x = i * dx;
      final y = yBase +
          sin(x / size.width * 2 * pi + angle) * 32 +
          cos(x / size.width * 3 * pi - angle * 0.5) * 16;
      path.lineTo(x, y);
    }
    path.lineTo(size.width, size.height);
    path.lineTo(0, size.height);
    path.close();

    _silkPaint.color = color;
    canvas.drawPath(path, _silkPaint);
  }

  void _drawGrain(Canvas canvas, Size size, double angle) {
    for (int i = 0; i < 24; i++) {
      final seed = i * 1.73;
      final gx = (sin(seed * 43.12 + angle * 0.2) * 0.5 + 0.5) * size.width;
      final gy = (cos(seed * 27.81 + angle * 0.15) * 0.5 + 0.5) * size.height;
      final r = 1.0 + (sin(seed + angle) * 0.5 + 0.5) * 1.5;
      final alpha = (0.04 + (cos(seed * 2 + angle) * 0.5 + 0.5) * 0.08).clamp(0.02, 0.15);

      _grainPaint.color = Colors.white.withValues(alpha: alpha);
      canvas.drawCircle(Offset(gx, gy), r, _grainPaint);
    }
  }

  @override
  bool shouldRepaint(covariant GrainientPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.palette != palette ||
      oldDelegate.slideIndex != slideIndex;
}

/// 2. React Bits Iridescence inspired painter:
/// Shifting liquid folds with sweeping cosine color waves and chromatic sheen.
class IridescencePainter extends CustomPainter {
  IridescencePainter({
    required this.palette,
    required this.progress,
    required this.slideIndex,
  });

  final UnfoldPalette palette;
  final double progress;
  final int slideIndex;

  static final Paint _bgPaint = Paint();
  static final Paint _wavePaint = Paint()
    ..style = PaintingStyle.fill
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 36);

  @override
  void paint(Canvas canvas, Size size) {
    _bgPaint.color = palette.background;
    canvas.drawRect(Offset.zero & size, _bgPaint);

    final angle = progress * 2 * pi;

    // Diagonal shifting liquid folds
    for (int i = 0; i < 4; i++) {
      final phase = angle + (i * pi / 2);
      final foldColor = i % 2 == 0
          ? palette.primary.withValues(alpha: 0.26)
          : palette.secondary.withValues(alpha: 0.20);

      final path = Path();
      final startY = size.height * (0.2 + i * 0.22 + sin(phase * 0.8) * 0.08);
      path.moveTo(0, startY);

      final steps = 5;
      final stepW = size.width / steps;
      for (int s = 0; s <= steps; s++) {
        final x = s * stepW;
        final y = startY +
            cos(x / size.width * pi + phase) * 45 +
            sin(x / size.width * 2 * pi - phase * 0.6) * 22;
        path.lineTo(x, y);
      }
      path.lineTo(size.width, size.height);
      path.lineTo(0, size.height);
      path.close();

      _wavePaint.color = foldColor;
      canvas.drawPath(path, _wavePaint);
    }

    // Specular sheen sweep
    final sheenPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment(-1.0 + sin(angle) * 0.5, -1.0),
        end: Alignment(1.0 + cos(angle) * 0.5, 1.0),
        colors: [
          Colors.transparent,
          palette.accent.withValues(alpha: 0.12),
          Colors.transparent,
        ],
        stops: const [0.2, 0.5, 0.8],
      ).createShader(Offset.zero & size)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 50);

    canvas.drawRect(Offset.zero & size, sheenPaint);
  }

  @override
  bool shouldRepaint(covariant IridescencePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.palette != palette ||
      oldDelegate.slideIndex != slideIndex;
}

/// 3. React Bits Aurora inspired painter:
/// Silky luminous vertical wave curtains that undulate horizontally.
class AuroraPainter extends CustomPainter {
  AuroraPainter({
    required this.palette,
    required this.progress,
    required this.slideIndex,
  });

  final UnfoldPalette palette;
  final double progress;
  final int slideIndex;

  static final Paint _bgPaint = Paint();
  static final Paint _curtainPaint = Paint()
    ..style = PaintingStyle.fill
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 48);

  @override
  void paint(Canvas canvas, Size size) {
    _bgPaint.color = palette.background;
    canvas.drawRect(Offset.zero & size, _bgPaint);

    final angle = progress * 2 * pi;

    // 3 luminous curtains
    final curtains = [
      (palette.primary.withValues(alpha: 0.32), 0.30, 1.0),
      (palette.secondary.withValues(alpha: 0.28), 0.48, 1.3),
      (palette.accent.withValues(alpha: 0.18), 0.65, 0.7),
    ];

    for (final c in curtains) {
      final color = c.$1;
      final yCenter = size.height * (c.$2 + sin(angle * 0.5) * 0.05);
      final freq = c.$3;

      final path = Path();
      path.moveTo(0, yCenter - 100);

      final steps = 6;
      final stepW = size.width / steps;
      for (int i = 0; i <= steps; i++) {
        final x = i * stepW;
        final wave = sin(x / size.width * 3 * pi + angle * freq) * 40 +
            cos(x / size.width * pi - angle * 0.6) * 20;
        path.lineTo(x, yCenter + wave);
      }
      path.lineTo(size.width, yCenter + 120);
      path.lineTo(0, yCenter + 120);
      path.close();

      _curtainPaint.color = color;
      canvas.drawPath(path, _curtainPaint);
    }
  }

  @override
  bool shouldRepaint(covariant AuroraPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.palette != palette ||
      oldDelegate.slideIndex != slideIndex;
}

/// 4. React Bits Color Bends inspired painter:
/// Chromatic warped contour bands with radial wave interference.
class ColorBendsPainter extends CustomPainter {
  ColorBendsPainter({
    required this.palette,
    required this.progress,
    required this.slideIndex,
  });

  final UnfoldPalette palette;
  final double progress;
  final int slideIndex;

  static final Paint _bgPaint = Paint();
  static final Paint _contourPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 24;

  @override
  void paint(Canvas canvas, Size size) {
    _bgPaint.color = palette.background;
    canvas.drawRect(Offset.zero & size, _bgPaint);

    final angle = progress * 2 * pi;
    final center = Offset(size.width * 0.5, size.height * 0.48);

    // Multiple chromatic contour ellipses
    for (int i = 1; i <= 4; i++) {
      final radius = size.width * (0.22 * i);
      final color = i % 2 == 0
          ? palette.primary.withValues(alpha: 0.28)
          : palette.secondary.withValues(alpha: 0.22);

      final path = Path();
      const pointsCount = 8;
      for (int p = 0; p <= pointsCount; p++) {
        final theta = (p / pointsCount) * 2 * pi;
        final warp = sin(theta * 3 + angle + i) * 25 + cos(theta * 2 - angle * 0.8) * 15;
        final r = radius + warp;
        final x = center.dx + cos(theta) * r;
        final y = center.dy + sin(theta) * (r * 1.15);

        if (p == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      path.close();

      _contourPaint.color = color;
      canvas.drawPath(path, _contourPaint);
    }
  }

  @override
  bool shouldRepaint(covariant ColorBendsPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.palette != palette ||
      oldDelegate.slideIndex != slideIndex;
}

/// Backwards-compatible LiquidPaintBackground delegating to UnfoldProceduralBackground.
class LiquidPaintBackground extends StatelessWidget {
  const LiquidPaintBackground({
    super.key,
    required this.palette,
    this.slideIndex = 0,
    this.isPaused = false,
  });

  final UnfoldPalette palette;
  final int slideIndex;
  final bool isPaused;

  @override
  Widget build(BuildContext context) {
    return UnfoldProceduralBackground(
      palette: palette,
      style: UnfoldBackgroundStyle.grainient,
      slideIndex: slideIndex,
      isPaused: isPaused,
    );
  }
}

/// Backwards-compatible LiquidPaintPainter.
class LiquidPaintPainter extends GrainientPainter {
  LiquidPaintPainter({
    required super.palette,
    required super.progress,
    required super.slideIndex,
  });
}

/// Backwards-compatible wrapper delegating to UnfoldProceduralBackground.
class UnfoldGradientMesh extends StatelessWidget {
  const UnfoldGradientMesh({
    super.key,
    required this.palette,
    this.isPaused = false,
  });

  final UnfoldPalette palette;
  final bool isPaused;

  @override
  Widget build(BuildContext context) {
    return UnfoldProceduralBackground(
      palette: palette,
      style: UnfoldBackgroundStyle.grainient,
      slideIndex: 0,
      isPaused: isPaused,
    );
  }
}

/// Floating particles/sparkles layer drifting gently upwards.
class UnfoldParticleLayer extends StatefulWidget {
  const UnfoldParticleLayer({
    super.key,
    this.isPaused = false,
    this.particleCount = 24,
  });

  final bool isPaused;
  final int particleCount;

  @override
  State<UnfoldParticleLayer> createState() => _UnfoldParticleLayerState();
}

class _Particle {
  _Particle({
    required this.initialX,
    required this.initialY,
    required this.size,
    required this.speed,
    required this.phase,
    required this.isStar,
  });

  final double initialX;
  final double initialY;
  final double size;
  final double speed;
  final double phase;
  final bool isStar;
}

class _UnfoldParticleLayerState extends State<UnfoldParticleLayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final List<_Particle> _particles;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 15),
    )..repeat();

    final rng = Random(8888);
    _particles = List.generate(widget.particleCount, (i) {
      return _Particle(
        initialX: rng.nextDouble(),
        initialY: rng.nextDouble(),
        size: 1.5 + rng.nextDouble() * 3.5,
        speed: 0.3 + rng.nextDouble() * 0.7,
        phase: rng.nextDouble() * 2 * pi,
        isStar: rng.nextDouble() > 0.65,
      );
    });
  }

  @override
  void didUpdateWidget(covariant UnfoldParticleLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPaused != oldWidget.isPaused) {
      if (widget.isPaused) {
        _controller.stop();
      } else {
        _controller.repeat();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return CustomPaint(
            size: Size.infinite,
            painter: _ParticlePainter(
              particles: _particles,
              progress: _controller.value,
            ),
          );
        },
      ),
    );
  }
}

class _ParticlePainter extends CustomPainter {
  _ParticlePainter({required this.particles, required this.progress});

  final List<_Particle> particles;
  final double progress;

  static final Paint _paint = Paint()..color = Colors.white;

  @override
  void paint(Canvas canvas, Size size) {
    for (final p in particles) {
      final y = (p.initialY - (progress * p.speed)) % 1.0 * size.height;
      final x = (p.initialX * size.width) +
          sin((progress * 2 * pi) + p.phase) * (size.width * 0.04);

      final alpha =
          ((sin((progress * 2 * pi * p.speed) + p.phase) + 1.0) / 2.0 * 0.55 +
                  0.2)
              .clamp(0.0, 1.0);

      _paint.color = Colors.white.withValues(alpha: alpha);

      if (p.isStar) {
        final path = Path();
        final s = p.size * 1.5;
        path.moveTo(x, y - s);
        path.quadraticBezierTo(x, y, x + s, y);
        path.quadraticBezierTo(x, y, x, y + s);
        path.quadraticBezierTo(x, y, x - s, y);
        path.quadraticBezierTo(x, y, x, y - s);
        canvas.drawPath(path, _paint);
      } else {
        canvas.drawCircle(Offset(x, y), p.size / 2, _paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ParticlePainter oldDelegate) => true;
}
