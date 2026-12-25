import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import '../../services/koma_image_caches.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:koma/screens/unfold/unfold_field.dart';
import 'package:koma/screens/unfold/unfold_models.dart';
import 'package:koma/screens/unfold/unfold_panel_layout.dart';
import 'package:koma/screens/unfold/unfold_poster_spec.dart';
import 'package:koma/screens/unfold/unfold_share_card.dart';
import 'package:koma/screens/unfold/unfold_slide_entrance.dart';
import 'package:koma/screens/unfold/unfold_story_milestones_slide.dart';
import 'package:koma/screens/unfold/unfold_story_shapes.dart';
import 'package:koma/screens/unfold/unfold_text_animations.dart';
import 'package:koma/screens/unfold/unfold_visuals.dart';
import 'package:koma/theme/koma_motion.dart';

const List<String> _kShortMonths = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// Full-screen interactive editorial story carousel for Koma Unfold.
///
/// Each slide uses its own bespoke visual centerpiece and distinct solid-colored
/// M3 Expressive / neo-brutalist graphic system over Koma's live GPU shader
/// backdrop (`UnfoldFieldBackground`).
class KomaUnfoldStoryScreen extends StatefulWidget {
  final KomaUnfoldData data;

  const KomaUnfoldStoryScreen({
    super.key,
    required this.data,
  });

  @override
  State<KomaUnfoldStoryScreen> createState() => _KomaUnfoldStoryScreenState();
}

class _KomaUnfoldStoryScreenState extends State<KomaUnfoldStoryScreen>
    with TickerProviderStateMixin {
  static const Duration _slideDuration = Duration(seconds: 6);
  static const Duration _transitionDuration = Duration(milliseconds: 940);

  /// Fraction of the field dissolve at which the center content swaps.
  static const double _contentSwapPoint = 0.55;

  static const Color _darkInk = Color(0xFF090B12);
  static const Color _warmCream = Color(0xFFF5F2EA);
  static const List<FontFeature> _tabular = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  bool get _hasMilestonesSlide =>
      widget.data.period.isYearly && widget.data.milestones.isNotEmpty;

  int get _totalSlides => _hasMilestonesSlide ? 8 : 7;

  int get _finaleIndex => _totalSlides - 1;

  int get _milestonesIndex => _hasMilestonesSlide ? 6 : -1;

  final Map<int, GlobalKey> _shareCardKeys = <int, GlobalKey>{0: GlobalKey()};
  int _remixIndex = 0;

  int _currentIndex = 0;
  int _fromIndex = 0;
  int _targetIndex = 0;
  bool _swapped = false;
  bool _isPaused = false;
  bool _movingForward = true;

  UnfoldPalette? _fromPaletteOverride;
  UnfoldBackgroundStyle? _fromStyleOverride;

  late final AnimationController _progressController;
  late final AnimationController _transition;
  late final AnimationController _ambientDrift;

  int get _seed => widget.data.proceduralSeed;

  GlobalKey get _activeShareCardKey =>
      _shareCardKeys.putIfAbsent(_remixIndex, GlobalKey.new);

  UnfoldPosterSpec get _posterSpec =>
      UnfoldPosterSpec.fromSeed(_seed, remixIndex: _remixIndex);

  UnfoldPalette get _palette => _currentIndex == _finaleIndex && _remixIndex > 0
      ? _posterSpec.palette
      : unfoldSlidePalette(_seed, _currentIndex);

  UnfoldPalette get _paletteA =>
      _fromPaletteOverride ??
      (_fromIndex == _finaleIndex && _remixIndex > 0
          ? _posterSpec.palette
          : unfoldSlidePalette(_seed, _fromIndex));

  UnfoldPalette get _paletteB => _targetIndex == _finaleIndex && _remixIndex > 0
      ? _posterSpec.palette
      : unfoldSlidePalette(_seed, _targetIndex);

  UnfoldBackgroundStyle get _styleA =>
      _fromStyleOverride ??
      (_fromIndex == _finaleIndex && _remixIndex > 0
          ? _posterSpec.backgroundStyle
          : unfoldSlideStyle(_fromIndex));

  UnfoldBackgroundStyle get _styleB =>
      _targetIndex == _finaleIndex && _remixIndex > 0
          ? _posterSpec.backgroundStyle
          : unfoldSlideStyle(_targetIndex);

  @override
  void initState() {
    super.initState();
    UnfoldFieldStore.preload();

    _progressController = AnimationController(
      vsync: this,
      duration: _slideDuration,
    )..addStatusListener((AnimationStatus status) {
        if (status == AnimationStatus.completed) {
          if (_currentIndex < _totalSlides - 1) {
            _nextSlide();
          } else {
            _progressController.stop();
          }
        }
      });

    _transition = AnimationController(
      vsync: this,
      duration: _transitionDuration,
    )..addListener(_onTransitionTick);

    _ambientDrift = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 7600),
    );

    _progressController.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (KomaMotion.reducedOf(context)) {
      if (_ambientDrift.isAnimating) _ambientDrift.stop();
    } else if (!_ambientDrift.isAnimating) {
      _ambientDrift.repeat();
    }
  }

  void _onTransitionTick() {
    if (!_swapped && _transition.value >= _contentSwapPoint) {
      _swapped = true;
      setState(() {
        _currentIndex = _targetIndex;
      });
    }
    if (_transition.isCompleted &&
        (_fromIndex != _targetIndex || _fromPaletteOverride != null)) {
      setState(() {
        _fromIndex = _targetIndex;
        _fromPaletteOverride = null;
        _fromStyleOverride = null;
      });
    }
  }

  @override
  void dispose() {
    _ambientDrift.dispose();
    _transition.dispose();
    _progressController.dispose();
    super.dispose();
  }

  void _goTo(int index) {
    if (index < 0 || index >= _totalSlides) return;

    if (index == _currentIndex && !_transition.isAnimating) {
      _progressController.reset();
      _progressController.forward();
      return;
    }

    HapticFeedback.selectionClick();
    final UnfoldPalette? leavingPalette =
        (_currentIndex == _finaleIndex && _remixIndex > 0)
            ? _posterSpec.palette
            : null;
    final UnfoldBackgroundStyle? leavingStyle =
        (_currentIndex == _finaleIndex && _remixIndex > 0)
            ? _posterSpec.backgroundStyle
            : null;

    setState(() {
      _movingForward = index >= _currentIndex;
      _fromPaletteOverride = leavingPalette;
      _fromStyleOverride = leavingStyle;
      _fromIndex = _currentIndex;
      _targetIndex = index;
      _swapped = false;
    });
    _transition.forward(from: 0);
    _progressController.reset();
    _progressController.forward();
  }

  void _nextSlide() {
    if (_currentIndex < _totalSlides - 1) {
      _goTo(_currentIndex + 1);
    }
  }

  void _prevSlide() {
    if (_currentIndex > 0) {
      _goTo(_currentIndex - 1);
    } else {
      _progressController.reset();
      _progressController.forward();
    }
  }

  void _triggerRemix() {
    HapticFeedback.selectionClick();
    final UnfoldPalette prevPalette = _remixIndex == 0
        ? unfoldSlidePalette(_seed, _finaleIndex)
        : _posterSpec.palette;
    final UnfoldBackgroundStyle prevStyle = _remixIndex == 0
        ? unfoldSlideStyle(_finaleIndex)
        : _posterSpec.backgroundStyle;

    setState(() {
      _fromPaletteOverride = prevPalette;
      _fromStyleOverride = prevStyle;
      _fromIndex = _finaleIndex;
      _targetIndex = _finaleIndex;
      _swapped = true;
      _remixIndex++;
    });
    _transition.forward(from: 0);
  }

  void _setPaused(bool paused) {
    if (_isPaused == paused) return;
    setState(() {
      _isPaused = paused;
    });
    if (paused) {
      _progressController.stop();
      _ambientDrift.stop();
    } else {
      _progressController.forward();
      _ambientDrift.repeat();
    }
  }

  void _onTapUp(TapUpDetails details) {
    final double width = MediaQuery.sizeOf(context).width;
    if (details.globalPosition.dx < width * 0.3) {
      _prevSlide();
    } else {
      _nextSlide();
    }
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    final double v = details.primaryVelocity ?? 0.0;
    if (v < -220.0) {
      _nextSlide();
    } else if (v > 220.0) {
      _prevSlide();
    }
  }

  String _formatHours(int mins) {
    final double h = mins / 60.0;
    if (h >= 100 || h == h.roundToDouble()) return '${h.round()}h';
    return '${h.toStringAsFixed(1)}h';
  }

  String _formatStreak(int days) {
    if (days >= 365 && days % 365 == 0) return '${days ~/ 365}y';
    if (days >= 365) return '${(days / 365.0).toStringAsFixed(1)}y';
    return '${days}d';
  }

  int get _seriesCount {
    if (widget.data.uniqueSeriesRead > 0) return widget.data.uniqueSeriesRead;
    if (widget.data.top5.isNotEmpty) return widget.data.top5.length;
    return widget.data.topTitle.title.isNotEmpty ? 1 : 0;
  }

  @override
  Widget build(BuildContext context) {
    final bool reduced = KomaMotion.reducedOf(context);
    return Scaffold(
      backgroundColor: _palette.background,
      body: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          // Live GPU shader field smoothly morphing between slides
          AnimatedBuilder(
            animation: _transition,
            builder: (BuildContext context, Widget? _) {
              return UnfoldFieldBackground(
                paletteA: _paletteA,
                paletteB: _paletteB,
                styleA: _styleA,
                styleB: _styleB,
                mix: _transition.value,
                isPaused: _isPaused,
              );
            },
          ),
          // Soft cinema vignette preserving top/bottom contrast
          const Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      Color(0x6B05070D),
                      Color(0x1205070D),
                      Color(0x3605070D),
                      Color(0xDC05070D),
                    ],
                    stops: <double>[0.0, 0.24, 0.68, 1.0],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: _onTapUp,
              onHorizontalDragEnd: _onHorizontalDragEnd,
              onLongPressStart: (_) => _setPaused(true),
              onLongPressEnd: (_) => _setPaused(false),
              onLongPressCancel: () => _setPaused(false),
              child: Column(
                children: <Widget>[
                  _buildTopBar(),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(22, 6, 22, 14),
                      child: AnimatedSwitcher(
                        duration: reduced
                            ? Duration.zero
                            : const Duration(milliseconds: 300),
                        switchInCurve: const Cubic(0.22, 1.0, 0.36, 1.0),
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder:
                            (Widget child, Animation<double> animation) {
                          if (reduced) return child;
                          final bool isEntering =
                              child.key == ValueKey<int>(_currentIndex);
                          final double dx = _movingForward
                              ? (isEntering ? 0.04 : -0.04)
                              : (isEntering ? -0.04 : 0.04);
                          return FadeTransition(
                            opacity: animation,
                            child: SlideTransition(
                              position: Tween<Offset>(
                                begin: Offset(dx, 0),
                                end: Offset.zero,
                              ).animate(animation),
                              child: ScaleTransition(
                                scale: Tween<double>(begin: 0.96, end: 1.0)
                                    .animate(animation),
                                child: child,
                              ),
                            ),
                          );
                        },
                        child: KeyedSubtree(
                          key: ValueKey<int>(_currentIndex),
                          child: _buildSlideContent(_currentIndex),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
      child: Column(
        children: <Widget>[
          AnimatedBuilder(
            animation: _progressController,
            builder: (BuildContext context, Widget? _) {
              return Row(
                children: List<Widget>.generate(_totalSlides, (int index) {
                  double fill = 0.0;
                  if (index < _currentIndex) {
                    fill = 1.0;
                  } else if (index == _currentIndex) {
                    fill = _currentIndex == _finaleIndex
                        ? 1.0
                        : _progressController.value;
                  }
                  return Expanded(
                    child: Container(
                      height: 2.5,
                      margin: EdgeInsets.only(
                        left: index == 0 ? 0 : 2.5,
                        right: index == _totalSlides - 1 ? 0 : 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: fill,
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              );
            },
          ),
          const SizedBox(height: 11),
          Row(
            children: <Widget>[
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        'KOMA UNFOLD',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.92),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 2.6,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        widget.data.period.shortTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.56),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          fontFeatures: _tabular,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: _isPaused ? 1.0 : 0.0,
                child: Container(
                  margin: EdgeInsets.zero,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.36),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Text(
                    'PAUSED',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                    ),
                  ),
                ),
              ),
              Semantics(
                button: true,
                label: 'Close',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(context).maybePop(),
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Center(
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.11),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.close,
                          color: Colors.white,
                          size: 17,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSlideContent(int index) {
    if (index == _milestonesIndex) {
      return _buildSlideMilestones();
    }
    if (index == _finaleIndex) {
      return _buildSlideFinale();
    }
    switch (index) {
      case 0:
        return _buildSlide0Opening();
      case 1:
        return _buildSlide1Volume();
      case 2:
        return _buildSlide2Obsession();
      case 3:
        return _buildSlide3FreshHorizons();
      case 4:
        return _buildSlide4Top5();
      case 5:
        return _buildSlide5Persona();
      default:
        return const SizedBox.shrink();
    }
  }

  // =========================================================================
  // SLIDE 0 · OPENING — Parallax stacked 20/26 behind centered headline + Begin
  // Solid coral rotating X, cobalt diagonal capsule, cream 4-pt spark, yellow dot.
  // =========================================================================
  Widget _buildSlide0Opening() {
    final bool reduced = KomaMotion.reducedOf(context);
    final String yearStr = widget.data.period.year.toString().padLeft(4, '0');
    final String yrTop = yearStr.substring(0, 2);
    final String yrBot = yearStr.substring(2, 4);
    final String eyebrow = widget.data.period.label;
    final String headlineTop =
        widget.data.period.isMonthly ? 'Your month' : 'Your year';

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool compact = constraints.maxHeight < 520;
        final double yrSize = compact ? 134 : 196;

        return Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: <Widget>[
            // Rotating solid coral X top-right
            Positioned(
              top: compact ? 8 : 24,
              right: -32,
              child: UnfoldRotatingCross(
                size: compact ? 84 : 108,
                color: const Color(0xFFFB7185),
                isPaused: _isPaused,
                clockwise: true,
              ),
            ),
            // Solid cobalt diagonal capsule bottom-left
            Positioned(
              bottom: compact ? 26 : 52,
              left: -52,
              child: Transform.rotate(
                angle: -0.45,
                child: Container(
                  width: compact ? 128 : 156,
                  height: compact ? 44 : 54,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    gradient: const LinearGradient(
                      colors: <Color>[Color(0xFF3B82F6), Color(0xFF4F46E5)],
                    ),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: const Color(0xFF3B82F6).withValues(alpha: 0.36),
                        blurRadius: 30,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Warm cream 4-point spark top-left
            Positioned(
              top: compact ? 64 : 104,
              left: 12,
              child: UnfoldM3GraphicShape(
                kind: UnfoldGraphicShapeKind.spark4Point,
                size: compact ? 26 : 32,
                colorStart: _warmCream,
                colorEnd: _warmCream,
                isPaused: _isPaused,
                spinDuration: const Duration(seconds: 38),
              ),
            ),
            // Breathing yellow orb bottom-right
            Positioned(
              bottom: compact ? 74 : 114,
              right: 22,
              child: AnimatedBuilder(
                animation: _ambientDrift,
                builder: (BuildContext _, Widget? child) {
                  final double dy = reduced
                      ? 0.0
                      : math.sin(_ambientDrift.value * math.pi * 2.0) * 6.0;
                  return Transform.translate(offset: Offset(0, dy), child: child);
                },
                child: Container(
                  width: compact ? 18 : 22,
                  height: compact ? 18 : 22,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFFFDE047),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: const Color(0xFFFDE047).withValues(alpha: 0.42),
                        blurRadius: 18,
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Parallax stacked 20 / 26 directly behind the centered headline
            IgnorePointer(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: AnimatedBuilder(
                  animation: _ambientDrift,
                  builder: (BuildContext _, Widget? _) {
                    final double p = reduced
                        ? 0.0
                        : math.sin(_ambientDrift.value * math.pi * 2.0);
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Transform.translate(
                          offset: Offset(p * 7.0, p * 5.0),
                          child: Text(
                            yrTop,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.11),
                              fontSize: yrSize,
                              fontWeight: FontWeight.w800,
                              height: 0.82,
                              letterSpacing: -10,
                              fontFeatures: _tabular,
                            ),
                          ),
                        ),
                        Transform.translate(
                          offset: Offset(-p * 7.0, -p * 5.0),
                          child: Text(
                            yrBot,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.11),
                              fontSize: yrSize,
                              fontWeight: FontWeight.w800,
                              height: 0.82,
                              letterSpacing: -10,
                              fontFeatures: _tabular,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),

            // Foreground centered lockup: Headline + Summary + Begin (no arrow)
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                UnfoldSlideEntrance(
                  tier: 1,
                  triggerKey: _currentIndex,
                  child: Text(
                    eyebrow,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFFC7D2FE),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 3.0,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                UnfoldSlideEntrance(
                  tier: 1,
                  triggerKey: _currentIndex,
                  child: KomaBlurText(
                    headlineTop,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: compact ? 38 : 46,
                      fontWeight: FontWeight.w800,
                      height: 0.98,
                      letterSpacing: -1.8,
                    ),
                  ),
                ),
                UnfoldSlideEntrance(
                  tier: 1,
                  triggerKey: _currentIndex,
                  child: Text(
                    'in panels.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: compact ? 38 : 46,
                      fontWeight: FontWeight.w800,
                      height: 0.98,
                      letterSpacing: -1.8,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                UnfoldSlideEntrance(
                  tier: 2,
                  triggerKey: _currentIndex,
                  child: Text(
                    '${widget.data.totalChapters} chapters · $_seriesCount series',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.82),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      fontFeatures: _tabular,
                    ),
                  ),
                ),
                SizedBox(height: compact ? 18 : 24),
                UnfoldSlideEntrance(
                  tier: 3,
                  triggerKey: _currentIndex,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _nextSlide,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 38,
                        vertical: 13,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(999),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.48),
                            blurRadius: 28,
                            offset: const Offset(0, 12),
                          ),
                        ],
                      ),
                      child: const Text(
                        'Begin',
                        style: TextStyle(
                          color: _darkInk,
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  // =========================================================================
  // SLIDE 1 · VOLUME — Cobalt M3 Octagon Gem + Sky Disc + White X + Brutalist Slabs
  // =========================================================================
  Widget _buildSlide1Volume() {
    final bool hasStreak = widget.data.longestStreak > 0;
    final bool hasPeakMonth = widget.data.period.isYearly &&
        widget.data.peakMonth != null &&
        widget.data.peakMonthChapters > 0;
    final String peakLeft = hasPeakMonth
        ? widget.data.peakMonth!
            .substring(0, math.min(3, widget.data.peakMonth!.length))
            .toUpperCase()
        : (widget.data.peakDayChapters > 0
            ? '${widget.data.peakDayChapters}'
            : '${widget.data.activeDays}');
    final String peakKicker = hasPeakMonth
        ? 'PEAK MONTH'
        : (widget.data.peakDayChapters > 0 ? 'PEAK DAY' : 'CONSISTENCY');
    final String peakHeadline = hasPeakMonth
        ? '${widget.data.peakMonthChapters} chapters'
        : (widget.data.peakDayChapters > 0
            ? '${widget.data.peakDayChapters} chapters in a day'
            : '${widget.data.activeDays} active days');

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool compact = constraints.maxHeight < 520;
        final double stageH = compact ? 176 : 232;
        final double slabH = compact ? 88 : 114;

        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Upper Hero Stage with M3 Octagon Gem + Sky Disc + White X
            SizedBox(
              height: stageH,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: <Widget>[
                  Positioned(
                    top: compact ? 6 : 14,
                    left: 8,
                    child: UnfoldM3GraphicShape(
                      kind: UnfoldGraphicShapeKind.octagonGem,
                      size: compact ? 156 : 196,
                      colorStart: const Color(0xFF3B82F6),
                      colorEnd: const Color(0xFF1D4ED8),
                      isPaused: _isPaused,
                      spinDuration: const Duration(seconds: 38),
                      shadowColor: const Color(0x702563EB),
                    ),
                  ),
                  Positioned(
                    top: compact ? 12 : 20,
                    right: 16,
                    child: Container(
                      width: compact ? 86 : 108,
                      height: compact ? 86 : 108,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: <Color>[Color(0xFF38BDF8), Color(0xFF0284C7)],
                        ),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: const Color(0xFF38BDF8).withValues(alpha: 0.36),
                            blurRadius: 28,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    top: 4,
                    left: 2,
                    child: UnfoldRotatingCross(
                      size: compact ? 42 : 52,
                      color: _warmCream,
                      isPaused: _isPaused,
                      clockwise: false,
                      duration: const Duration(seconds: 26),
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      UnfoldSlideEntrance(
                        tier: 1,
                        triggerKey: _currentIndex,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: KomaRollingCounter(
                            target: widget.data.totalChapters,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: compact ? 70 : 88,
                              fontWeight: FontWeight.w800,
                              height: 0.86,
                              letterSpacing: -4.0,
                              fontFeatures: _tabular,
                              shadows: <Shadow>[
                                Shadow(
                                  color: Colors.black.withValues(alpha: 0.48),
                                  blurRadius: 28,
                                  offset: const Offset(0, 10),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      UnfoldSlideEntrance(
                        tier: 2,
                        triggerKey: _currentIndex,
                        child: const Text(
                          'CHAPTERS READ',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 3.0,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            SizedBox(height: compact ? 10 : 14),

            // Asymmetric Swiss-Brutalist Stat Slabs (Warm Cream + Electric Indigo)
            UnfoldSlideEntrance(
              tier: 2,
              triggerKey: _currentIndex,
              child: Row(
                children: <Widget>[
                  Expanded(
                    flex: 112,
                    child: Container(
                      height: slabH,
                      padding: EdgeInsets.all(compact ? 13 : 17),
                      decoration: BoxDecoration(
                        color: _warmCream,
                        borderRadius: BorderRadius.circular(22),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.36),
                            blurRadius: 26,
                            offset: const Offset(0, 12),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          Text(
                            'TIME READ',
                            style: TextStyle(
                              color: _darkInk.withValues(alpha: 0.58),
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.8,
                            ),
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              _formatHours(widget.data.estimatedMinutes),
                              style: TextStyle(
                                color: _darkInk,
                                fontSize: compact ? 32 : 40,
                                fontWeight: FontWeight.w800,
                                height: 0.88,
                                letterSpacing: -1.8,
                                fontFeatures: _tabular,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 100,
                    child: Container(
                      height: slabH,
                      padding: EdgeInsets.all(compact ? 13 : 17),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: <Color>[Color(0xFF4F46E5), Color(0xFF3730A3)],
                        ),
                        borderRadius: BorderRadius.circular(22),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: const Color(0xFF3730A3).withValues(alpha: 0.42),
                            blurRadius: 26,
                            offset: const Offset(0, 12),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          Text(
                            hasStreak ? 'BEST STREAK' : 'ACTIVE DAYS',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.70),
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.8,
                            ),
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              hasStreak
                                  ? _formatStreak(widget.data.longestStreak)
                                  : '${widget.data.activeDays}',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: compact ? 32 : 40,
                                fontWeight: FontWeight.w800,
                                height: 0.88,
                                letterSpacing: -1.8,
                                fontFeatures: _tabular,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            // Full-width Brutalist Peak Stamp
            UnfoldSlideEntrance(
              tier: 3,
              triggerKey: _currentIndex,
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 16 : 20,
                  vertical: compact ? 12 : 16,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xD6080B14),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        peakLeft,
                        style: TextStyle(
                          color: const Color(0xFF38BDF8),
                          fontSize: compact ? 34 : 44,
                          fontWeight: FontWeight.w800,
                          height: 0.88,
                          letterSpacing: -2.0,
                          fontFeatures: _tabular,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            peakKicker,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.58),
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.8,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            peakHeadline,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              fontFeatures: _tabular,
                            ),
                          ),
                          Text(
                            '${widget.data.activeDays} active days',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.54),
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              fontFeatures: _tabular,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  // =========================================================================
  // SLIDE 2 · #1 OBSESSION — Vermilion M3 Arch + Rotating Cream X + Tangerine Diamond
  // + Monumental 3D Interactive Tankobon Cover
  // =========================================================================
  Widget _buildSlide2Obsession() {
    final TopMangaEntry top = widget.data.topTitle;
    final int sharePct = widget.data.totalChapters > 0
        ? ((top.chaptersRead / widget.data.totalChapters) * 100)
            .round()
            .clamp(0, 100)
        : 0;
    final String scopeWord = widget.data.period.isMonthly ? 'month' : 'year';

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool compact = constraints.maxHeight < 520;
        final double coverW = compact ? 156 : 204;
        final double coverH = coverW * 1.5;

        return Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: <Widget>[
            // Monumental ghosted #1 top-left
            Positioned(
              top: -8,
              left: -8,
              child: IgnorePointer(
                child: Text(
                  '#1',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.11),
                    fontSize: compact ? 104 : 134,
                    fontWeight: FontWeight.w800,
                    height: 0.82,
                    letterSpacing: -8,
                    fontFeatures: _tabular,
                  ),
                ),
              ),
            ),
            // Tall solid vermilion M3 Arch Portal behind the cover
            Positioned(
              top: compact ? 18 : 44,
              child: Container(
                width: coverW + 38,
                height: coverH + 46,
                decoration: BoxDecoration(
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(140),
                    topRight: Radius.circular(140),
                    bottomLeft: Radius.circular(26),
                    bottomRight: Radius.circular(26),
                  ),
                  gradient: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[Color(0xFFE11D48), Color(0xFF9F1239)],
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: const Color(0xFFE11D48).withValues(alpha: 0.36),
                      blurRadius: 42,
                      offset: const Offset(0, 18),
                    ),
                  ],
                ),
              ),
            ),
            // Rotating warm-cream X peeking top-right
            Positioned(
              top: compact ? 22 : 42,
              right: -10,
              child: UnfoldRotatingCross(
                size: compact ? 62 : 76,
                color: _warmCream,
                isPaused: _isPaused,
                clockwise: true,
              ),
            ),
            // Swaying solid tangerine M3 Puffy Diamond bottom-left
            Positioned(
              bottom: compact ? 68 : 94,
              left: -22,
              child: UnfoldM3GraphicShape(
                kind: UnfoldGraphicShapeKind.puffyDiamond,
                size: compact ? 74 : 92,
                colorStart: const Color(0xFFFB923C),
                colorEnd: const Color(0xFFEA580C),
                isPaused: _isPaused,
                enableSpin: false,
                enableSway: true,
                spinDuration: const Duration(milliseconds: 6200),
                shadowColor: const Color(0x66EA580C),
              ),
            ),

            // Foreground Spotlight Cover + Title + Warm Cream Brutalist Pill
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                UnfoldSpotlightCover3D(
                  coverUrl: top.coverUrl,
                  width: coverW,
                  height: coverH,
                  isPaused: _isPaused,
                ),
                SizedBox(height: compact ? 16 : 22),
                UnfoldSlideEntrance(
                  tier: 2,
                  triggerKey: _currentIndex,
                  child: KomaDecryptedText(
                    target: top.title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: compact ? 26 : 32,
                      fontWeight: FontWeight.w800,
                      height: 1.06,
                      letterSpacing: -1.0,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                UnfoldSlideEntrance(
                  tier: 3,
                  triggerKey: _currentIndex,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: _warmCream,
                        borderRadius: BorderRadius.circular(999),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.42),
                            blurRadius: 24,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            '${top.chaptersRead} chapters',
                            style: const TextStyle(
                              color: _darkInk,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              fontFeatures: _tabular,
                            ),
                          ),
                          if (widget.data.totalChapters > 0) ...<Widget>[
                            Container(
                              width: 4,
                              height: 4,
                              margin: const EdgeInsets.symmetric(horizontal: 9),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _darkInk.withValues(alpha: 0.35),
                              ),
                            ),
                            Text(
                              '$sharePct% of your $scopeWord',
                              style: const TextStyle(
                                color: _darkInk,
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                fontFeatures: _tabular,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  // =========================================================================
  // SLIDE 3 · FRESH HORIZONS — Emerald M3 4-Leaf Clover + Teal Rounded Shard
  // + Rotating Lime-Cream X + Staggered 3-Up Cover Deck (ZERO rectangle!)
  // =========================================================================
  Widget _buildSlide3FreshHorizons() {
    final List<NewMangaEntry> newTitles = widget.data.newlyStarted;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool compact = constraints.maxHeight < 520;

        if (newTitles.isEmpty) {
          return Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: <Widget>[
              Positioned(
                top: 10,
                right: -36,
                child: UnfoldM3GraphicShape(
                  kind: UnfoldGraphicShapeKind.clover4Leaf,
                  size: compact ? 150 : 186,
                  colorStart: const Color(0xFF10B981),
                  colorEnd: const Color(0xFF047857),
                  isPaused: _isPaused,
                ),
              ),
              Positioned(
                bottom: 44,
                left: -18,
                child: UnfoldRotatingCross(
                  size: 56,
                  color: const Color(0xFFD9F99D),
                  isPaused: _isPaused,
                  clockwise: false,
                ),
              ),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  UnfoldSlideEntrance(
                    tier: 1,
                    triggerKey: _currentIndex,
                    child: const Text(
                      'FRESH HORIZONS',
                      style: TextStyle(
                        color: Color(0xFF6EE7B7),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 2.4,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  UnfoldSlideEntrance(
                    tier: 2,
                    triggerKey: _currentIndex,
                    child: Text(
                      'DEEP FOCUS',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: compact ? 36 : 44,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -1.6,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  UnfoldSlideEntrance(
                    tier: 3,
                    triggerKey: _currentIndex,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        'Pure commitment to your ongoing stories — zero distractions.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.78),
                          fontSize: 13.5,
                          height: 1.45,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        }

        final List<NewMangaEntry> featured = newTitles.take(3).toList();
        final int overflow = math.max(0, newTitles.length - featured.length);
        final String extraPreview = newTitles
            .skip(3)
            .take(2)
            .map((NewMangaEntry e) => e.title)
            .join(', ');
        final double cardW = compact ? 78 : 96;
        final double cardH = cardW * 1.5;

        return Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            // Organic Emerald M3 4-Leaf Clover top-right
            Positioned(
              top: -12,
              right: -38,
              child: UnfoldM3GraphicShape(
                kind: UnfoldGraphicShapeKind.clover4Leaf,
                size: compact ? 152 : 186,
                colorStart: const Color(0xFF10B981),
                colorEnd: const Color(0xFF047857),
                isPaused: _isPaused,
                spinDuration: const Duration(seconds: 38),
                shadowColor: const Color(0x5A10B981),
              ),
            ),
            // Swaying Teal M3 Rounded Shard bottom-left
            Positioned(
              bottom: compact ? 52 : 76,
              left: -28,
              child: UnfoldM3GraphicShape(
                kind: UnfoldGraphicShapeKind.roundedShard,
                size: compact ? 84 : 104,
                colorStart: const Color(0xFF2DD4BF),
                colorEnd: const Color(0xFF0D9488),
                isPaused: _isPaused,
                enableSpin: false,
                enableSway: true,
                spinDuration: const Duration(milliseconds: 6200),
              ),
            ),
            // Rotating Lime-Cream X bottom-right
            Positioned(
              bottom: compact ? 70 : 96,
              right: -8,
              child: UnfoldRotatingCross(
                size: compact ? 44 : 54,
                color: const Color(0xFFD9F99D),
                isPaused: _isPaused,
                clockwise: false,
                duration: const Duration(seconds: 26),
              ),
            ),

            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // Brutalist Header: Oversized count left + kicker/sub right
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    UnfoldSlideEntrance(
                      tier: 1,
                      triggerKey: _currentIndex,
                      child: KomaRollingCounter(
                        target: newTitles.length,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: compact ? 70 : 88,
                          fontWeight: FontWeight.w800,
                          height: 0.82,
                          letterSpacing: -4.5,
                          fontFeatures: _tabular,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: UnfoldSlideEntrance(
                        tier: 2,
                        triggerKey: _currentIndex,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            const Text(
                              'FRESH HORIZONS',
                              style: TextStyle(
                                color: Color(0xFF6EE7B7),
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 2.2,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              newTitles.length == 1
                                  ? 'New world\nopened'
                                  : 'New worlds\nopened',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: compact ? 17 : 20,
                                fontWeight: FontWeight.w800,
                                height: 1.1,
                                letterSpacing: -0.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: compact ? 18 : 26),

                // Staggered Card-Dealt Tankobon Deck (up to 3 covers)
                UnfoldSlideEntrance(
                  tier: 2,
                  triggerKey: _currentIndex,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: List<Widget>.generate(featured.length, (int i) {
                      final NewMangaEntry item = featured[i];
                      final double dy = featured.length == 3
                          ? (i == 1 ? 12.0 : -10.0)
                          : (featured.length == 2
                              ? (i == 0 ? -6.0 : 8.0)
                              : 0.0);
                      final double rot = featured.length == 3
                          ? (i == 0 ? -0.035 : (i == 2 ? 0.035 : 0.0))
                          : 0.0;
                      final String dateLabel =
                          '${_kShortMonths[item.startedAt.month - 1]} ${item.startedAt.year}';

                      return Padding(
                        padding: EdgeInsets.only(left: i == 0 ? 0 : 10),
                        child: Transform.translate(
                          offset: Offset(0, dy),
                          child: Transform.rotate(
                            angle: rot,
                            child: SizedBox(
                              width: cardW,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  UnfoldTankobonFrame(
                                    width: cardW,
                                    height: cardH,
                                    borderRadius: 11,
                                    borderColor: Colors.transparent,
                                    borderWidth: 0,
                                    child: _storyCoverImage(item.coverUrl),
                                  ),
                                  const SizedBox(height: 7),
                                  Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    dateLabel,
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.62),
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                ),

                if (overflow > 0) ...<Widget>[
                  SizedBox(height: compact ? 18 : 26),
                  UnfoldSlideEntrance(
                    tier: 3,
                    triggerKey: _currentIndex,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 13,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xC7070B12),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  extraPreview.isNotEmpty
                                      ? '$extraPreview & more'
                                      : 'More new worlds',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'First chapters opened in ${widget.data.period.shortTitle}',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.56),
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF34D399),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '+$overflow',
                              style: const TextStyle(
                                color: Color(0xFF041512),
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                fontFeatures: _tabular,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        );
      },
    );
  }

  // =========================================================================
  // SLIDE 4 · TOP 5 — Slanted Magenta/Violet Capsules + White X
  // + Stark Warm-Cream #1 Hero Row + Gliding Proportional Luminance Rows
  // =========================================================================
  Widget _buildSlide4Top5() {
    final List<TopMangaEntry> list = widget.data.top5;
    if (list.isEmpty) {
      return const Center(
        child: Text(
          'No reading data available',
          style: TextStyle(color: Colors.white70),
        ),
      );
    }

    final int maxChapters = math.max(1, list.first.chaptersRead);
    final int count = math.min(list.length, 5);
    int combined = 0;
    for (int i = 0; i < count; i++) {
      combined += list[i].chaptersRead;
    }

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool compact = constraints.maxHeight < 520;

        return Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Positioned(
              top: 6,
              right: -30,
              child: Transform.rotate(
                angle: -0.35,
                child: Container(
                  width: 110,
                  height: 32,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEC4899),
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: const Color(0xFFEC4899).withValues(alpha: 0.40),
                        blurRadius: 24,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: 10,
              left: -28,
              child: Transform.rotate(
                angle: 0.28,
                child: Container(
                  width: 90,
                  height: 26,
                  decoration: BoxDecoration(
                    color: const Color(0xFF7C3AED),
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: const Color(0xFF7C3AED).withValues(alpha: 0.40),
                        blurRadius: 22,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 22,
              right: 92,
              child: UnfoldRotatingCross(
                size: compact ? 32 : 40,
                color: _warmCream,
                isPaused: _isPaused,
                clockwise: true,
              ),
            ),

            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                UnfoldSlideEntrance(
                  tier: 1,
                  triggerKey: _currentIndex,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Text(
                        'TOP 5',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: compact ? 34 : 44,
                          fontWeight: FontWeight.w800,
                          height: 0.88,
                          letterSpacing: -2.2,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '$combined ch combined',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.66),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              fontFeatures: _tabular,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: compact ? 12 : 16),
                UnfoldSlideEntrance(
                  tier: 2,
                  triggerKey: _currentIndex,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: List<Widget>.generate(count, (int idx) {
                      final TopMangaEntry item = list[idx];
                      final int rank = idx + 1;
                      final bool isFirst = idx == 0;
                      final double ratio =
                          (item.chaptersRead / maxChapters).clamp(0.12, 1.0);
                      final double thumbW = compact ? 28 : 36;
                      final double thumbH = thumbW * 1.5;

                      return Container(
                        margin: EdgeInsets.only(bottom: compact ? 6.5 : 8.5),
                        decoration: BoxDecoration(
                          color: isFirst
                              ? _warmCream
                              : const Color(0xB80A0C14),
                          borderRadius: BorderRadius.circular(18),
                          boxShadow: isFirst
                              ? <BoxShadow>[
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.42),
                                    blurRadius: 28,
                                    offset: const Offset(0, 12),
                                  ),
                                ]
                              : null,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          children: <Widget>[
                            // Properly positioned background proportional fill!
                            if (!isFirst)
                              Positioned.fill(
                                child: TweenAnimationBuilder<double>(
                                  key: ValueKey<String>(
                                    'top5_fill_${_currentIndex}_$rank',
                                  ),
                                  tween: Tween<double>(begin: 0.0, end: ratio),
                                  duration: Duration(
                                    milliseconds: 520 + idx * 80,
                                  ),
                                  curve: const Cubic(0.22, 1.0, 0.36, 1.0),
                                  builder: (BuildContext _, double v, Widget? _) {
                                    return FractionallySizedBox(
                                      alignment: Alignment.centerLeft,
                                      widthFactor: v,
                                      child: const DecoratedBox(
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            colors: <Color>[
                                              Color(0x57A855F7),
                                              Color(0x0DA855F7),
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: compact ? 12 : 14,
                                vertical: compact
                                    ? (isFirst ? 8 : 6.5)
                                    : (isFirst ? 11 : 9.5),
                              ),
                              child: Row(
                                children: <Widget>[
                                  SizedBox(
                                    width: 24,
                                    child: Text(
                                      rank.toString().padLeft(2, '0'),
                                      style: TextStyle(
                                        color: isFirst
                                            ? _darkInk
                                            : Colors.white
                                                .withValues(alpha: 0.52),
                                        fontSize: isFirst ? 15 : 12.5,
                                        fontWeight: FontWeight.w800,
                                        fontFeatures: _tabular,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  UnfoldTankobonFrame(
                                    width: thumbW,
                                    height: thumbH,
                                    borderRadius: 6.5,
                                    borderColor: Colors.transparent,
                                    borderWidth: 0,
                                    showSpineAndSheen: false,
                                    child: _storyCoverImage(
                                      item.coverUrl,
                                      iconSize: 13,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      item.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: isFirst
                                            ? _darkInk
                                            : Colors.white,
                                        fontSize: isFirst ? 14.5 : 13.5,
                                        fontWeight: isFirst
                                            ? FontWeight.w800
                                            : FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text.rich(
                                    TextSpan(
                                      children: <InlineSpan>[
                                        TextSpan(
                                          text: '${item.chaptersRead}',
                                          style: TextStyle(
                                            color: isFirst
                                                ? _darkInk
                                                : Colors.white,
                                            fontSize: isFirst ? 15 : 14,
                                            fontWeight: FontWeight.w800,
                                            fontFeatures: _tabular,
                                          ),
                                        ),
                                        TextSpan(
                                          text: ' ch',
                                          style: TextStyle(
                                            color: isFirst
                                                ? _darkInk.withValues(alpha: 0.54)
                                                : Colors.white
                                                    .withValues(alpha: 0.52),
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  // =========================================================================
  // SLIDE 5 · READER ARCHETYPE — Harmonized Concentric Royal-Violet M3 Puffy
  // Diamond + Bespoke Orbital Crest + Uppercase Brutalist Type + Metric Trio
  // =========================================================================
  Widget _buildSlide5Persona() {
    final ReadingPersona persona = widget.data.persona;
    final double avgPerDay = widget.data.activeDays > 0
        ? widget.data.totalChapters / widget.data.activeDays
        : widget.data.totalChapters.toDouble();

    final String midValue = widget.data.peakReadingWindow ??
        (widget.data.uniqueSeriesRead > 0
            ? '${widget.data.uniqueSeriesRead}'
            : '${widget.data.activeDays}d');
    final String midLabel = widget.data.peakReadingWindow != null
        ? 'PEAK HOUR'
        : (widget.data.uniqueSeriesRead > 0 ? 'SERIES' : 'ACTIVE');

    final String rightValue = widget.data.favoriteWeekday != null
        ? widget.data.favoriteWeekday!
            .substring(0, math.min(3, widget.data.favoriteWeekday!.length))
        : (widget.data.longestStreak >= 2
            ? _formatStreak(widget.data.longestStreak)
            : '${widget.data.peakDayChapters} ch');
    final String rightLabel = widget.data.favoriteWeekday != null
        ? 'TOP DAY'
        : (widget.data.longestStreak >= 2 ? 'STREAK' : 'PEAK DAY');

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool compact = constraints.maxHeight < 520;
        final double stageSize = compact ? 168 : 216;
        final double crestSize = compact ? 136 : 172;

        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            // Concentric Harmonized M3 Puffy Diamond + Orbital Persona Crest
            UnfoldSlideEntrance(
              tier: 1,
              triggerKey: _currentIndex,
              child: SizedBox(
                width: stageSize,
                height: stageSize,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: <Widget>[
                    UnfoldM3GraphicShape(
                      kind: UnfoldGraphicShapeKind.puffyDiamond,
                      size: stageSize - 24,
                      colorStart: const Color(0xFF7C3AED),
                      colorEnd: const Color(0xFF4C1D95),
                      isPaused: _isPaused,
                      spinDuration: const Duration(seconds: 40),
                      shadowColor: const Color(0x786D28D9),
                    ),
                    Positioned(
                      top: 4,
                      right: -4,
                      child: UnfoldM3GraphicShape(
                        kind: UnfoldGraphicShapeKind.octagonGem,
                        size: compact ? 28 : 36,
                        colorStart: const Color(0xFFC4B5FD),
                        colorEnd: const Color(0xFF8B5CF6),
                        isPaused: _isPaused,
                        clockwise: false,
                        spinDuration: const Duration(seconds: 30),
                      ),
                    ),
                    Positioned(
                      bottom: 12,
                      left: 2,
                      child: UnfoldM3GraphicShape(
                        kind: UnfoldGraphicShapeKind.spark4Point,
                        size: compact ? 20 : 25,
                        colorStart: _warmCream,
                        colorEnd: _warmCream,
                        isPaused: _isPaused,
                        spinDuration: const Duration(seconds: 36),
                      ),
                    ),
                    UnfoldPersonaCrest(
                      type: persona.type,
                      accentColor: const Color(0xFFDDD6FE),
                      size: crestSize,
                      isPaused: _isPaused,
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(height: compact ? 14 : 20),

            UnfoldSlideEntrance(
              tier: 2,
              triggerKey: _currentIndex,
              child: const Text(
                'READER ARCHETYPE',
                style: TextStyle(
                  color: Color(0xFFDDD6FE),
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 2.6,
                ),
              ),
            ),
            const SizedBox(height: 6),
            UnfoldSlideEntrance(
              tier: 2,
              triggerKey: _currentIndex,
              child: KomaDecryptedText(
                target: persona.title.toUpperCase(),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: compact ? 30 : 38,
                  fontWeight: FontWeight.w800,
                  height: 0.96,
                  letterSpacing: -1.4,
                ),
              ),
            ),
            const SizedBox(height: 8),
            UnfoldSlideEntrance(
              tier: 2,
              triggerKey: _currentIndex,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  persona.description.isNotEmpty
                      ? persona.description
                      : persona.tagline,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.78),
                    fontSize: compact ? 11.5 : 12.5,
                    height: 1.45,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
            SizedBox(height: compact ? 16 : 22),

            // 3-Column Harmonized Brutalist Metric Trio
            UnfoldSlideEntrance(
              tier: 3,
              triggerKey: _currentIndex,
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: _personaMetricBox(
                      value: avgPerDay.toStringAsFixed(1),
                      label: 'CH / DAY',
                      background: _warmCream,
                      valueColor: _darkInk,
                      labelColor: _darkInk.withValues(alpha: 0.58),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _personaMetricBox(
                      value: midValue,
                      label: midLabel,
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: <Color>[Color(0xFF6D28D9), Color(0xFF4C1D95)],
                      ),
                      valueColor: Colors.white,
                      labelColor: Colors.white.withValues(alpha: 0.70),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _personaMetricBox(
                      value: rightValue,
                      label: rightLabel,
                      background: const Color(0xC20A0C14),
                      valueColor: Colors.white,
                      labelColor: Colors.white.withValues(alpha: 0.58),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _personaMetricBox({
    required String value,
    required String label,
    Color? background,
    Gradient? gradient,
    required Color valueColor,
    required Color labelColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 13),
      decoration: BoxDecoration(
        color: gradient == null ? background : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              maxLines: 1,
              style: TextStyle(
                color: valueColor,
                fontSize: 18,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
                fontFeatures: _tabular,
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: labelColor,
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.8,
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // SLIDE 6 · YEARLY MILESTONES — Sculpted Medallions framed by Amber Gem & White X
  // =========================================================================
  Widget _buildSlideMilestones() {
    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        Positioned(
          top: 12,
          left: -26,
          child: UnfoldM3GraphicShape(
            kind: UnfoldGraphicShapeKind.octagonGem,
            size: 80,
            colorStart: const Color(0xFFFBBF24),
            colorEnd: const Color(0xFFD97706),
            isPaused: _isPaused,
            spinDuration: const Duration(seconds: 38),
          ),
        ),
        Positioned(
          top: 72,
          right: 12,
          child: Container(
            width: 24,
            height: 24,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0xFFF472B6),
            ),
          ),
        ),
        Positioned(
          bottom: 18,
          right: -14,
          child: UnfoldRotatingCross(
            size: 62,
            color: _warmCream,
            isPaused: _isPaused,
            clockwise: true,
          ),
        ),
        Center(
          child: UnfoldStoryMilestonesSlide(
            key: const ValueKey('unfold_story_milestones_slide'),
            year: widget.data.period.year,
            milestones: widget.data.milestones,
            palette: _palette,
            isPaused: _isPaused,
          ),
        ),
      ],
    );
  }

  // =========================================================================
  // SLIDE 7 · FINALE — Redesigned 3-Archetype Poster + Sleek Pill Controls
  // =========================================================================
  Widget _buildSlideFinale() {
    final UnfoldPosterSpec spec = _posterSpec;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        UnfoldSlideEntrance(
          tier: 1,
          triggerKey: _currentIndex,
          child: Text(
            '${widget.data.period.shortTitle} · ${spec.archetypeLabel}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: Center(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 380),
              switchInCurve: const Cubic(0.22, 1.0, 0.36, 1.0),
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (Widget child, Animation<double> animation) {
                return FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(
                    scale: Tween<double>(begin: 0.94, end: 1.0)
                        .animate(animation),
                    child: child,
                  ),
                );
              },
              child: UnfoldShareCard(
                key: ValueKey<int>(_remixIndex),
                data: widget.data,
                palette: _palette,
                repaintKey: _activeShareCardKey,
                remixIndex: _remixIndex,
                spec: spec,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              flex: 5,
              child: ElevatedButton(
                onPressed: () => exportUnfoldToGallery(
                  context,
                  _activeShareCardKey,
                  label: widget.data.period.label,
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: _darkInk,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 11,
                  ),
                  minimumSize: const Size(0, 44),
                  shape: const StadiumBorder(),
                ),
                child: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(Icons.download_rounded, size: 17),
                      SizedBox(width: 5),
                      Text(
                        'Save',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 4,
              child: TextButton(
                onPressed: () => shareUnfoldCard(
                  context,
                  _activeShareCardKey,
                  label: widget.data.period.label,
                ),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor: Colors.white.withValues(alpha: 0.13),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 11,
                  ),
                  minimumSize: const Size(0, 44),
                  shape: const StadiumBorder(),
                ),
                child: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(Icons.share_rounded, size: 16),
                      SizedBox(width: 5),
                      Text(
                        'Share',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 4,
              child: TextButton(
                onPressed: _triggerRemix,
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor: Colors.white.withValues(alpha: 0.13),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 11,
                  ),
                  minimumSize: const Size(0, 44),
                  shape: const StadiumBorder(),
                ),
                child: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(Icons.auto_awesome_rounded, size: 16),
                      SizedBox(width: 5),
                      Text(
                        'Remix',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _storyCoverImage(String url, {double iconSize = 18}) {
    if (url.isEmpty) {
      return Container(
        color: const Color(0xFF141724),
        child: Center(
          child: Icon(
            Icons.menu_book_rounded,
            size: iconSize,
            color: Colors.white30,
          ),
        ),
      );
    }
    return CachedNetworkImage(
      imageUrl: url,
      cacheManager: KomaImageCaches.covers,
      memCacheWidth: 260,
      fit: BoxFit.cover,
      errorWidget: (BuildContext _, String _, Object? _) => Container(
        color: const Color(0xFF141724),
        child: Center(
          child: Icon(
            Icons.menu_book_rounded,
            size: iconSize,
            color: Colors.white30,
          ),
        ),
      ),
    );
  }
}
