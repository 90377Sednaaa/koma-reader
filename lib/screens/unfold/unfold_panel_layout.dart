import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import '../../services/koma_image_caches.dart';
import '../../theme/koma_motion.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'unfold_m3_shapes.dart';

/// Tactile 2:3 manga tankobon book frame with left spine crease, angled studio
/// specular sheen, subtle rim border, optional corner tag, and optional blur.
class UnfoldTankobonFrame extends StatelessWidget {
  const UnfoldTankobonFrame({
    super.key,
    required this.width,
    double? height,
    required this.child,
    this.borderRadius = 10.0,
    this.borderColor,
    this.borderWidth = 1.4,
    this.backgroundColor = const Color(0xFF181C26),
    this.tag = '',
    this.blurSigma = 0.0,
    this.showSpineAndSheen = true,
  }) : height = height ?? width * 1.5;

  final double width;
  final double height;
  final Widget child;
  final double borderRadius;
  final Color? borderColor;
  final double borderWidth;
  final Color backgroundColor;
  final String tag;
  final double blurSigma;
  final bool showSpineAndSheen;

  @override
  Widget build(BuildContext context) {
    final BorderRadius radius = BorderRadius.circular(borderRadius);
    final Color effectiveBorder =
        borderColor ?? Colors.white.withValues(alpha: 0.42);
    final double spineWidth = (width * 0.08).clamp(3.0, 10.0);

    Widget card = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: radius,
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.52),
            blurRadius: (width * 0.22).clamp(8.0, 26.0),
            offset: Offset(0, (width * 0.08).clamp(3.0, 10.0)),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            child,
            if (showSpineAndSheen) ...<Widget>[
              // Subtle book-spine crease on left edge.
              Positioned(
                top: 0,
                bottom: 0,
                left: 0,
                width: spineWidth,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: <Color>[
                          Colors.white.withValues(alpha: 0.28),
                          Colors.black.withValues(alpha: 0.36),
                          Colors.white.withValues(alpha: 0.14),
                          Colors.transparent,
                        ],
                        stops: const <double>[0.0, 0.38, 0.72, 1.0],
                      ),
                    ),
                  ),
                ),
              ),
              // Static angled studio specular sheen across cover.
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: const Alignment(-1.0, -0.8),
                        end: const Alignment(0.8, 1.0),
                        colors: <Color>[
                          Colors.white.withValues(alpha: 0.20),
                          Colors.white.withValues(alpha: 0.05),
                          Colors.transparent,
                        ],
                        stops: const <double>[0.0, 0.34, 0.56],
                      ),
                    ),
                  ),
                ),
              ),
            ],
            if (tag.isNotEmpty)
              Positioned(
                top: (width * 0.065).clamp(4.0, 8.0),
                right: (width * 0.065).clamp(4.0, 8.0),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xDB080A0F),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.28),
                    ),
                  ),
                  child: Text(
                    tag,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.3,
                      height: 1.1,
                    ),
                  ),
                ),
              ),
            // Crisp inner rim border.
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    border: Border.all(
                      color: effectiveBorder,
                      width: borderWidth,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (blurSigma > 0.08) {
      card = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(
          sigmaX: blurSigma,
          sigmaY: blurSigma,
        ),
        child: card,
      );
    }

    return card;
  }
}

/// Normalized stage placement, 3D tilt, depth-of-field blur, z-order, and badge
/// tag for one 2:3 tankobon cover.
@immutable
class UnfoldCoverPlacement {
  const UnfoldCoverPlacement({
    required this.x,
    required this.y,
    this.scale = 1.0,
    this.rotation = 0.0,
    this.opacity = 1.0,
    this.tiltX = 0.0,
    this.tiltY = 0.0,
    this.blurSigma = 0.0,
    this.zOrder = 1,
    this.tag = '',
    this.shape = UnfoldM3Shape.cookie9Sided,
    this.fromShape,
    this.shapeMorphT = 1.0,
  });

  final double x;
  final double y;
  final double scale;
  final double rotation;
  final double opacity;
  final double tiltX;
  final double tiltY;
  final double blurSigma;
  final int zOrder;
  final String tag;
  final UnfoldM3Shape shape;
  final UnfoldM3Shape? fromShape;
  final double shapeMorphT;

  static UnfoldCoverPlacement lerp(
    UnfoldCoverPlacement a,
    UnfoldCoverPlacement b,
    double t,
  ) {
    final double k = t.clamp(0.0, 1.0);
    return UnfoldCoverPlacement(
      x: a.x + (b.x - a.x) * k,
      y: a.y + (b.y - a.y) * k,
      scale: a.scale + (b.scale - a.scale) * k,
      rotation: a.rotation + (b.rotation - a.rotation) * k,
      opacity: (a.opacity + (b.opacity - a.opacity) * k).clamp(0.0, 1.0),
      tiltX: a.tiltX + (b.tiltX - a.tiltX) * k,
      tiltY: a.tiltY + (b.tiltY - a.tiltY) * k,
      blurSigma: (a.blurSigma + (b.blurSigma - a.blurSigma) * k).clamp(0.0, 12.0),
      zOrder: k >= 0.45 ? b.zOrder : a.zOrder,
      tag: k >= 0.45 ? b.tag : a.tag,
      shape: b.shape,
      fromShape: a.shape,
      shapeMorphT: k,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UnfoldCoverPlacement &&
          other.x == x &&
          other.y == y &&
          other.scale == scale &&
          other.rotation == rotation &&
          other.opacity == opacity &&
          other.tiltX == tiltX &&
          other.tiltY == tiltY &&
          other.blurSigma == blurSigma &&
          other.zOrder == zOrder &&
          other.tag == tag &&
          other.shape == shape &&
          other.fromShape == fromShape &&
          other.shapeMorphT == shapeMorphT;

  @override
  int get hashCode => Object.hash(
        x,
        y,
        scale,
        rotation,
        opacity,
        tiltX,
        tiltY,
        blurSigma,
        zOrder,
        tag,
        shape,
        fromShape,
        shapeMorphT,
      );
}

/// Slide-by-slide 2:3 Tankobon cover choreography matching the v4 prototype.
///
/// Slides `0..5` transform the physical role of the 5 volumes on stage;
/// Slide `6` (Finale) returns `null` so the deck folds away behind the poster.
@immutable
class UnfoldPanelLayout {
  const UnfoldPanelLayout(this.placements);

  final List<UnfoldCoverPlacement> placements;

  /// Slide 0 (Intro): balanced peripheral halo framing the centered headline.
  static const UnfoldPanelLayout introHalo = UnfoldPanelLayout(
    <UnfoldCoverPlacement>[
      UnfoldCoverPlacement(
        x: 0.13,
        y: 0.21,
        scale: 0.62,
        rotation: -14,
        opacity: 0.78,
        tiltX: 0.12,
        tiltY: 0.24,
        blurSigma: 0.4,
        zOrder: 4,
      ),
      UnfoldCoverPlacement(
        x: 0.87,
        y: 0.21,
        scale: 0.62,
        rotation: 14,
        opacity: 0.78,
        tiltX: 0.12,
        tiltY: -0.24,
        blurSigma: 0.4,
        zOrder: 5,
      ),
      UnfoldCoverPlacement(
        x: 0.50,
        y: 0.13,
        scale: 0.54,
        rotation: 0,
        opacity: 0.46,
        tiltX: 0.14,
        tiltY: 0.0,
        blurSigma: 1.2,
        zOrder: 1,
      ),
      UnfoldCoverPlacement(
        x: 0.14,
        y: 0.79,
        scale: 0.62,
        rotation: 12,
        opacity: 0.74,
        tiltX: -0.12,
        tiltY: 0.22,
        blurSigma: 0.4,
        zOrder: 2,
      ),
      UnfoldCoverPlacement(
        x: 0.86,
        y: 0.79,
        scale: 0.62,
        rotation: -12,
        opacity: 0.74,
        tiltX: -0.12,
        tiltY: -0.22,
        blurSigma: 0.4,
        zOrder: 3,
      ),
    ],
  );

  /// Slide 1 (Volume): symmetric soft depth-of-field outer horizon keeping center 100% clean.
  static const UnfoldPanelLayout volumeRing = UnfoldPanelLayout(
    <UnfoldCoverPlacement>[
      UnfoldCoverPlacement(
        x: 0.10,
        y: 0.20,
        scale: 0.55,
        rotation: -15,
        opacity: 0.32,
        tiltX: 0.16,
        tiltY: 0.30,
        blurSigma: 2.6,
        zOrder: 4,
      ),
      UnfoldCoverPlacement(
        x: 0.90,
        y: 0.20,
        scale: 0.55,
        rotation: 15,
        opacity: 0.32,
        tiltX: 0.16,
        tiltY: -0.30,
        blurSigma: 2.6,
        zOrder: 3,
      ),
      UnfoldCoverPlacement(
        x: 0.10,
        y: 0.80,
        scale: 0.53,
        rotation: 14,
        opacity: 0.28,
        tiltX: -0.14,
        tiltY: 0.28,
        blurSigma: 3.0,
        zOrder: 2,
      ),
      UnfoldCoverPlacement(
        x: 0.90,
        y: 0.80,
        scale: 0.53,
        rotation: -14,
        opacity: 0.28,
        tiltX: -0.14,
        tiltY: -0.28,
        blurSigma: 3.0,
        zOrder: 1,
      ),
      UnfoldCoverPlacement(
        x: 0.50,
        y: 0.12,
        scale: 0.45,
        rotation: 0,
        opacity: 0.0,
        tiltX: 0.20,
        tiltY: 0.0,
        blurSigma: 4.0,
        zOrder: 0,
      ),
    ],
  );

  /// Slide 2 (Obsession): centered #1 hero tankobon in upper-middle stage + 4 symmetric blurred orbiters.
  static const UnfoldPanelLayout obsessionAccents = UnfoldPanelLayout(
    <UnfoldCoverPlacement>[
      UnfoldCoverPlacement(
        x: 0.50,
        y: 0.32,
        scale: 1.15,
        rotation: -2.5,
        opacity: 1.0,
        tiltX: 0.08,
        tiltY: -0.10,
        blurSigma: 0.0,
        zOrder: 5,
        tag: '#1',
      ),
      UnfoldCoverPlacement(
        x: 0.13,
        y: 0.28,
        scale: 0.48,
        rotation: -14,
        opacity: 0.36,
        tiltX: 0.12,
        tiltY: 0.28,
        blurSigma: 2.2,
        zOrder: 3,
      ),
      UnfoldCoverPlacement(
        x: 0.87,
        y: 0.28,
        scale: 0.48,
        rotation: 14,
        opacity: 0.36,
        tiltX: 0.12,
        tiltY: -0.28,
        blurSigma: 2.2,
        zOrder: 4,
      ),
      UnfoldCoverPlacement(
        x: 0.14,
        y: 0.54,
        scale: 0.44,
        rotation: 12,
        opacity: 0.24,
        tiltX: 0.10,
        tiltY: 0.26,
        blurSigma: 2.6,
        zOrder: 1,
      ),
      UnfoldCoverPlacement(
        x: 0.86,
        y: 0.54,
        scale: 0.44,
        rotation: -12,
        opacity: 0.24,
        tiltX: 0.10,
        tiltY: -0.26,
        blurSigma: 2.6,
        zOrder: 2,
      ),
    ],
  );

  /// Slide 3 (New Worlds): deck tucks away so the 5 collector binder cards own the stage.
  static const UnfoldPanelLayout newWorldsAccents = UnfoldPanelLayout(
    <UnfoldCoverPlacement>[
      UnfoldCoverPlacement(
        x: 0.15,
        y: 0.14,
        scale: 0.38,
        rotation: -20,
        opacity: 0.0,
        tiltX: 0.24,
        tiltY: 0.0,
        blurSigma: 4.0,
        zOrder: 1,
      ),
      UnfoldCoverPlacement(
        x: 0.32,
        y: 0.14,
        scale: 0.38,
        rotation: -10,
        opacity: 0.0,
        tiltX: 0.24,
        tiltY: 0.0,
        blurSigma: 4.0,
        zOrder: 2,
      ),
      UnfoldCoverPlacement(
        x: 0.50,
        y: 0.14,
        scale: 0.38,
        rotation: 0,
        opacity: 0.0,
        tiltX: 0.24,
        tiltY: 0.0,
        blurSigma: 4.0,
        zOrder: 3,
      ),
      UnfoldCoverPlacement(
        x: 0.68,
        y: 0.14,
        scale: 0.38,
        rotation: 10,
        opacity: 0.0,
        tiltX: 0.24,
        tiltY: 0.0,
        blurSigma: 4.0,
        zOrder: 4,
      ),
      UnfoldCoverPlacement(
        x: 0.85,
        y: 0.14,
        scale: 0.38,
        rotation: 20,
        opacity: 0.0,
        tiltX: 0.24,
        tiltY: 0.0,
        blurSigma: 4.0,
        zOrder: 5,
      ),
    ],
  );

  /// Slide 4 (Top Manga): symmetric 3D podium trio in upper stage (#1 center, #2 left, #3 right).
  static const UnfoldPanelLayout topMangaAccents = UnfoldPanelLayout(
    <UnfoldCoverPlacement>[
      UnfoldCoverPlacement(
        x: 0.50,
        y: 0.23,
        scale: 0.78,
        rotation: 0.0,
        opacity: 1.0,
        tiltX: 0.06,
        tiltY: 0.0,
        blurSigma: 0.0,
        zOrder: 5,
        tag: '#1',
      ),
      UnfoldCoverPlacement(
        x: 0.25,
        y: 0.255,
        scale: 0.65,
        rotation: -8,
        opacity: 0.92,
        tiltX: 0.07,
        tiltY: 0.16,
        blurSigma: 0.0,
        zOrder: 3,
        tag: '#2',
      ),
      UnfoldCoverPlacement(
        x: 0.75,
        y: 0.255,
        scale: 0.65,
        rotation: 8,
        opacity: 0.92,
        tiltX: 0.07,
        tiltY: -0.16,
        blurSigma: 0.0,
        zOrder: 2,
        tag: '#3',
      ),
      UnfoldCoverPlacement(
        x: 0.12,
        y: 0.27,
        scale: 0.48,
        rotation: -16,
        opacity: 0.0,
        tiltX: 0.12,
        tiltY: 0.24,
        blurSigma: 2.0,
        zOrder: 1,
      ),
      UnfoldCoverPlacement(
        x: 0.88,
        y: 0.27,
        scale: 0.48,
        rotation: 16,
        opacity: 0.0,
        tiltX: 0.12,
        tiltY: -0.24,
        blurSigma: 2.0,
        zOrder: 0,
      ),
    ],
  );

  /// Slide 5 (Persona): symmetric 5-volume gallery arc in upper-middle stage (zero TOP 1 badges,
  /// explicit zOrder layering so cards never slice/clip through one another).
  static const UnfoldPanelLayout personaCollage = UnfoldPanelLayout(
    <UnfoldCoverPlacement>[
      UnfoldCoverPlacement(
        x: 0.50,
        y: 0.29,
        scale: 0.84,
        rotation: 0.0,
        opacity: 1.0,
        tiltX: 0.07,
        tiltY: 0.0,
        blurSigma: 0.0,
        zOrder: 5,
      ),
      UnfoldCoverPlacement(
        x: 0.24,
        y: 0.315,
        scale: 0.68,
        rotation: -9,
        opacity: 0.88,
        tiltX: 0.09,
        tiltY: 0.16,
        blurSigma: 0.0,
        zOrder: 4,
      ),
      UnfoldCoverPlacement(
        x: 0.76,
        y: 0.315,
        scale: 0.68,
        rotation: 9,
        opacity: 0.88,
        tiltX: 0.09,
        tiltY: -0.16,
        blurSigma: 0.0,
        zOrder: 3,
      ),
      UnfoldCoverPlacement(
        x: 0.09,
        y: 0.365,
        scale: 0.52,
        rotation: -16,
        opacity: 0.46,
        tiltX: 0.11,
        tiltY: 0.22,
        blurSigma: 1.0,
        zOrder: 2,
      ),
      UnfoldCoverPlacement(
        x: 0.91,
        y: 0.365,
        scale: 0.52,
        rotation: 16,
        opacity: 0.46,
        tiltX: 0.11,
        tiltY: -0.22,
        blurSigma: 1.0,
        zOrder: 1,
      ),
    ],
  );

  static UnfoldPanelLayout? forSlide(int index) {
    switch (index) {
      case 0:
        return introHalo;
      case 1:
        return volumeRing;
      case 2:
        return obsessionAccents;
      case 3:
        return newWorldsAccents;
      case 4:
        return topMangaAccents;
      case 5:
        return personaCollage;
      default:
        return null;
    }
  }

  static const Cubic _springCurve = Cubic(0.22, 1.25, 0.36, 1.0);

  /// Interpolates two choreographies using a staggered spring flight.
  static UnfoldPanelLayout? lerp(
    UnfoldPanelLayout? from,
    UnfoldPanelLayout? to,
    double t,
  ) {
    if (from == null && to == null) return null;
    if (t <= 0.0) return from ?? _collapsed(to!);
    if (t >= 1.0) return to ?? _collapsed(from!);

    final UnfoldPanelLayout a = from ?? _collapsed(to!);
    final UnfoldPanelLayout b = to ?? _collapsed(from!);
    final int count = math.min(a.placements.length, b.placements.length);

    const double staggerDelay = 0.055;

    return UnfoldPanelLayout(
      List<UnfoldCoverPlacement>.generate(
        count,
        (int i) {
          final double delay = i * staggerDelay;
          final double localT = ((t - delay) / (1.0 - delay)).clamp(0.0, 1.0);
          final double curvedT = _springCurve.transform(localT);
          final double opacityT = Curves.easeOut.transform(localT);
          final double morphT = Curves.easeInOutCubic.transform(localT);

          final UnfoldCoverPlacement pA = a.placements[i];
          final UnfoldCoverPlacement pB = b.placements[i];

          return UnfoldCoverPlacement(
            x: pA.x + (pB.x - pA.x) * curvedT,
            y: pA.y + (pB.y - pA.y) * curvedT,
            scale: pA.scale + (pB.scale - pA.scale) * curvedT,
            rotation: pA.rotation + (pB.rotation - pA.rotation) * curvedT,
            opacity: (pA.opacity + (pB.opacity - pA.opacity) * opacityT)
                .clamp(0.0, 1.0),
            tiltX: pA.tiltX + (pB.tiltX - pA.tiltX) * curvedT,
            tiltY: pA.tiltY + (pB.tiltY - pA.tiltY) * curvedT,
            blurSigma: (pA.blurSigma + (pB.blurSigma - pA.blurSigma) * opacityT)
                .clamp(0.0, 12.0),
            zOrder: localT >= 0.42 ? pB.zOrder : pA.zOrder,
            tag: localT >= 0.42 ? pB.tag : pA.tag,
            shape: pB.shape,
            fromShape: pA.shape,
            shapeMorphT: morphT,
          );
        },
      ),
    );
  }

  /// Pulls a layout toward center and to zero opacity when transitioning to/from Finale.
  static UnfoldPanelLayout _collapsed(UnfoldPanelLayout layout) {
    return UnfoldPanelLayout(
      layout.placements
          .map(
            (UnfoldCoverPlacement p) => UnfoldCoverPlacement(
              x: p.x + (0.5 - p.x) * 0.45,
              y: p.y + (0.5 - p.y) * 0.45,
              scale: p.scale * 0.40,
              rotation: p.rotation,
              opacity: 0.0,
              tiltX: 0.0,
              tiltY: 0.0,
              blurSigma: 5.0,
              zOrder: p.zOrder,
              shape: p.shape,
            ),
          )
          .toList(growable: false),
    );
  }
}

/// Renders tactile 2:3 Tankobon manga volumes across story slides with
/// explicit z-order sorting so cards never intersect or clip through each other.
class UnfoldCoverCollage extends StatefulWidget {
  const UnfoldCoverCollage({
    super.key,
    required this.layout,
    required this.coverUrls,
    this.baseFactor = 0.30,
    this.maxCovers = 5,
    this.enableFloaty = true,
    this.isPaused = false,
    this.accentColor,
    this.stageInsets = EdgeInsets.zero,
  });

  final UnfoldPanelLayout layout;
  final List<String> coverUrls;
  final double baseFactor;
  final int maxCovers;
  final bool enableFloaty;
  final bool isPaused;
  final Color? accentColor;
  final EdgeInsets stageInsets;

  @override
  State<UnfoldCoverCollage> createState() => _UnfoldCoverCollageState();
}

class _UnfoldCoverCollageState extends State<UnfoldCoverCollage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _floatController;
  late List<Widget> _coverTiles;

  @override
  void initState() {
    super.initState();
    _floatController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    );
    _coverTiles = _buildCoverTiles();
    _syncFloatTicker();
  }

  bool _reducedMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = KomaMotion.reducedOf(context);
    _syncFloatTicker();
  }

  void _syncFloatTicker() {
    final bool shouldAnimate =
        widget.enableFloaty && !widget.isPaused && !_reducedMotion;
    if (shouldAnimate) {
      if (!_floatController.isAnimating) {
        _floatController.repeat();
      }
    } else {
      _floatController.stop();
      if (!widget.enableFloaty) {
        _floatController.value = 0.0;
      }
    }
  }

  List<Widget> _buildCoverTiles() {
    final int cap = math.min(widget.coverUrls.length, widget.maxCovers);
    return List<Widget>.generate(cap, (int i) {
      final String url = widget.coverUrls[i];
      return RepaintBoundary(
        child: url.isNotEmpty
            ? CachedNetworkImage(
                imageUrl: url,
                cacheManager: KomaImageCaches.covers,
                memCacheWidth: 240,
                fit: BoxFit.cover,
                fadeInDuration: const Duration(milliseconds: 180),
                errorWidget: (BuildContext context, String _, Object? _) =>
                    _fallbackTile(),
                placeholder: (BuildContext context, String _) => _fallbackTile(),
              )
            : _fallbackTile(),
      );
    }, growable: false);
  }

  Widget _fallbackTile() {
    return Container(
      color: const Color(0xFF1C212E),
      child: const Center(
        child: Icon(
          Icons.menu_book_rounded,
          color: Colors.white24,
          size: 28,
        ),
      ),
    );
  }

  @override
  void didUpdateWidget(covariant UnfoldCoverCollage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(widget.coverUrls, oldWidget.coverUrls) ||
        widget.maxCovers != oldWidget.maxCovers) {
      _coverTiles = _buildCoverTiles();
    }
    if (widget.enableFloaty != oldWidget.enableFloaty ||
        widget.isPaused != oldWidget.isPaused) {
      _syncFloatTicker();
    }
  }

  @override
  void dispose() {
    _floatController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_coverTiles.isEmpty) return const SizedBox.shrink();

    return IgnorePointer(
      child: RepaintBoundary(
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final double stageLeft = widget.stageInsets.left;
            final double stageTop = widget.stageInsets.top;
            final double w = math.max(
              1.0,
              constraints.maxWidth - widget.stageInsets.horizontal,
            );
            final double h = math.max(
              1.0,
              constraints.maxHeight - widget.stageInsets.vertical,
            );
            final double baseWidth = w * widget.baseFactor;
            final int count = math.min(
              widget.layout.placements.length,
              _coverTiles.length,
            );

            // Sort indices by zOrder ascending so higher zOrder paints in front.
            final List<int> orderedIndices =
                List<int>.generate(count, (int i) => i)
                  ..sort((int a, int b) {
                    final int zCmp = widget.layout.placements[a].zOrder
                        .compareTo(widget.layout.placements[b].zOrder);
                    return zCmp != 0 ? zCmp : b.compareTo(a);
                  });

            return AnimatedBuilder(
              animation: _floatController,
              builder: (BuildContext context, Widget? _) {
                final double animTime = _floatController.value * 12.0;

                return Stack(
                  clipBehavior: Clip.none,
                  children: orderedIndices.map((int i) {
                    final UnfoldCoverPlacement p = widget.layout.placements[i];
                    final double cardWidth = baseWidth * p.scale;
                    final double cardHeight = cardWidth * 1.5;

                    double floatY = 0.0;
                    double floatRot = 0.0;
                    double floatTilt = 0.0;
                    if (widget.enableFloaty) {
                      final double period = 4.8 + (i % 5) * 0.55;
                      final double phase = -i * 1.1;
                      final double arg =
                          (animTime + phase) * 2 * math.pi / period;
                      floatY = math.sin(arg) * 5.2;
                      floatRot = math.sin(arg) * 0.9;
                      floatTilt = math.cos(arg) * 0.025;
                    }

                    final double rotRad =
                        (p.rotation + floatRot) * math.pi / 180;
                    final Matrix4 transform = Matrix4.identity()
                      ..setEntry(3, 2, 0.0011)
                      ..rotateX(p.tiltX + floatTilt)
                      ..rotateY(p.tiltY - floatTilt * 0.7)
                      ..rotateZ(rotRad);

                    final Color borderColor =
                        (i == 0 && widget.accentColor != null)
                            ? Color.lerp(
                                Colors.white.withValues(alpha: 0.72),
                                widget.accentColor!,
                                0.35,
                              )!
                            : Colors.white.withValues(alpha: 0.44);

                    return Positioned(
                      key: ValueKey<int>(i),
                      left: stageLeft + p.x * w - cardWidth / 2,
                      top: stageTop + (p.y * h - cardHeight / 2) + floatY,
                      width: cardWidth,
                      height: cardHeight,
                      child: Opacity(
                        opacity: p.opacity.clamp(0.0, 1.0),
                        child: Transform(
                          alignment: Alignment.center,
                          transform: transform,
                          child: UnfoldTankobonFrame(
                            width: cardWidth,
                            height: cardHeight,
                            borderRadius: (cardWidth * 0.095).clamp(6.0, 14.0),
                            borderColor: borderColor,
                            borderWidth: p.scale >= 0.78 ? 1.8 : 1.3,
                            tag: p.tag,
                            blurSigma: p.blurSigma,
                            child: _coverTiles[i],
                          ),
                        ),
                      ),
                    );
                  }).toList(growable: false),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

/// A single hero cover rendered as a 2:3 Tankobon volume (or M3 shape if explicitly requested).
class UnfoldCoverMedallion extends StatelessWidget {
  const UnfoldCoverMedallion({
    super.key,
    required this.coverUrl,
    this.diameter = 150,
    this.ringWidth = 2,
    this.shape,
  });

  final String coverUrl;
  final double diameter;
  final double ringWidth;
  final UnfoldM3Shape? shape;

  @override
  Widget build(BuildContext context) {
    final Widget imageContent = coverUrl.isNotEmpty
        ? CachedNetworkImage(
            imageUrl: coverUrl,
            cacheManager: KomaImageCaches.covers,
            memCacheWidth: 240,
            fit: BoxFit.cover,
            fadeInDuration: const Duration(milliseconds: 180),
            errorWidget: (BuildContext context, String url, Object? error) =>
                _fallback(),
            placeholder: (BuildContext context, String url) => _fallback(),
          )
        : _fallback();

    return UnfoldTankobonFrame(
      width: diameter * 0.76,
      height: diameter * 1.14,
      borderWidth: ringWidth,
      child: imageContent,
    );
  }

  Widget _fallback() {
    return Container(
      color: Colors.white12,
      child: Icon(
        Icons.menu_book_rounded,
        color: Colors.white30,
        size: diameter * 0.3,
      ),
    );
  }
}
