import 'dart:async';
import 'dart:math';
import 'dart:ui';
import 'package:material_ui/material_ui.dart';

/// Shimmer text animation moving a metallic light gradient smoothly across text.
class KomaShinyText extends StatefulWidget {
  final String text;
  final TextStyle? style;
  final TextAlign textAlign;
  final Duration duration;

  const KomaShinyText(
    this.text, {
    super.key,
    this.style,
    this.textAlign = TextAlign.start,
    this.duration = const Duration(milliseconds: 3500),
  });

  @override
  State<KomaShinyText> createState() => _KomaShinyTextState();
}

class _KomaShinyTextState extends State<KomaShinyText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (bounds) {
            final t = _controller.value;
            return LinearGradient(
              begin: Alignment(-2.5 + t * 4.0, 0),
              end: Alignment(-0.5 + t * 4.0, 0),
              colors: const [
                Colors.white,
                Color(0xFFE2E8F0),
                Colors.white,
                Color(0xFF94A3B8),
                Colors.white,
              ],
              stops: const [0.0, 0.35, 0.5, 0.65, 1.0],
            ).createShader(bounds);
          },
          child: child,
        );
      },
      child: Text(
        widget.text,
        textAlign: widget.textAlign,
        style: widget.style ??
            const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w900,
            ),
      ),
    );
  }
}

/// Staggered blur-in word reveal animation (React Bits Blur Text).
class KomaBlurText extends StatefulWidget {
  final String text;
  final TextStyle? style;
  final TextAlign textAlign;
  final Duration duration;
  final Duration delay;

  const KomaBlurText(
    this.text, {
    super.key,
    this.style,
    this.textAlign = TextAlign.start,
    this.duration = const Duration(milliseconds: 600),
    this.delay = Duration.zero,
  });

  @override
  State<KomaBlurText> createState() => _KomaBlurTextState();
}

class _KomaBlurTextState extends State<KomaBlurText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late List<String> _words;
  late List<Widget> _wordTexts;

  void _rebuildWordTexts() {
    final style = widget.style ??
        const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w900,
        );
    _words = widget.text.split(' ');
    _wordTexts = List<Widget>.generate(
      _words.length,
      (i) => Text('${_words[i]} ', style: style),
      growable: false,
    );
  }

  @override
  void initState() {
    super.initState();
    _rebuildWordTexts();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
    );

    if (widget.delay == Duration.zero) {
      _controller.forward();
    } else {
      Future.delayed(widget.delay, () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void didUpdateWidget(covariant KomaBlurText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != oldWidget.text || widget.style != oldWidget.style) {
      _rebuildWordTexts();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value;
        return Wrap(
          alignment: widget.textAlign == TextAlign.center
              ? WrapAlignment.center
              : widget.textAlign == TextAlign.end
                  ? WrapAlignment.end
                  : WrapAlignment.start,
          children: List.generate(_words.length, (i) {
            final wordStart = (i / (_words.length + 1)).clamp(0.0, 0.7);
            final wordEnd = (wordStart + 0.35).clamp(0.0, 1.0);
            final wordT =
                ((t - wordStart) / (wordEnd - wordStart)).clamp(0.0, 1.0);
            final curved = Curves.easeOutCubic.transform(wordT);

            final blurSigma = (1.0 - curved) * 12.0;
            final translateY = (1.0 - curved) * 16.0;
            final opacity = curved;

            Widget wordWidget = _wordTexts[i];

            if (blurSigma > 0.05) {
              wordWidget = ImageFiltered(
                imageFilter:
                    ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
                child: wordWidget,
              );
            }

            return Opacity(
              opacity: opacity,
              child: Transform.translate(
                offset: Offset(0, translateY),
                child: wordWidget,
              ),
            );
          }),
        );
      },
    );
  }
}

/// Matrix-style glyph scramble decoder (React Bits Decrypted Text).
class KomaDecryptedText extends StatefulWidget {
  final String target;
  final TextStyle? style;
  final TextAlign textAlign;
  final Duration duration;
  final String characters;

  const KomaDecryptedText({
    super.key,
    required this.target,
    this.style,
    this.textAlign = TextAlign.start,
    this.duration = const Duration(milliseconds: 250),
    this.characters = 'アイウエオカキクケコサシスセソタチツテト#@*&!?0123456789',
  });

  @override
  State<KomaDecryptedText> createState() => _KomaDecryptedTextState();
}

class _KomaDecryptedTextState extends State<KomaDecryptedText> {
  Timer? _timer;
  late String _displayed;
  int _frame = 0;
  static const int _maxFrames = 8;

  @override
  void initState() {
    super.initState();
    _displayed = widget.target;
    _startScramble();
  }

  void _startScramble() {
    final rng = Random();
    final interval = Duration(
        milliseconds: max(16, widget.duration.inMilliseconds ~/ _maxFrames));
    _timer = Timer.periodic(interval, (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      _frame++;
      final settledCount =
          ((_frame / _maxFrames) * widget.target.length).floor();
      if (settledCount >= widget.target.length) {
        setState(() {
          _displayed = widget.target;
        });
        timer.cancel();
        _timer = null;
        return;
      }

      final buffer = StringBuffer();
      for (int i = 0; i < widget.target.length; i++) {
        final char = widget.target[i];
        if (i < settledCount || char == ' ' || char == '\n') {
          buffer.write(char);
        } else {
          buffer.write(widget.characters[rng.nextInt(widget.characters.length)]);
        }
      }

      setState(() {
        _displayed = buffer.toString();
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Text(
      _displayed,
      textAlign: widget.textAlign,
      style: widget.style ??
          const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
    );
  }
}

/// Smooth exponential ease-out rolling counter (React Bits Counter).
class KomaRollingCounter extends StatefulWidget {
  final num target;
  final TextStyle? style;
  final Duration duration;
  final int decimalPlaces;
  final String prefix;
  final String suffix;

  const KomaRollingCounter({
    super.key,
    required this.target,
    this.style,
    this.duration = const Duration(milliseconds: 300),
    this.decimalPlaces = 0,
    this.prefix = '',
    this.suffix = '',
  });

  @override
  State<KomaRollingCounter> createState() => _KomaRollingCounterState();
}

class _KomaRollingCounterState extends State<KomaRollingCounter>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
    );
    _animation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutExpo,
    );
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style ??
        const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w900,
        );

    return AnimatedBuilder(
      animation: _animation,
      builder: (context, _) {
        final current = widget.target * _animation.value;
        final formatted = widget.decimalPlaces > 0
            ? current.toStringAsFixed(widget.decimalPlaces)
            : current.round().toString();
        return Text(
          '${widget.prefix}$formatted${widget.suffix}',
          style: style,
        );
      },
    );
  }
}

/// Rolling numeric reveal paired with a Gaussian blur-to-crisp focus entrance.
///
/// Counts smoothly from 0 (or [fromValue]) to [target] on an exponential
/// ease-out curve while dissolving blur from [maxBlurSigma] to 0. Honors
/// [MediaQuery.maybeDisableAnimationsOf] by snapping directly to the crisp
/// final value when reduce-motion is enabled.
class KomaBlurRollingNumber extends StatefulWidget {
  const KomaBlurRollingNumber({
    super.key,
    required this.target,
    this.fromValue = 0,
    this.style,
    this.duration = const Duration(milliseconds: 650),
    this.delay = Duration.zero,
    this.maxBlurSigma = 8.5,
    this.prefix = '',
    this.suffix = '',
    this.formatWithCommas = false,
  });

  final int target;
  final int fromValue;
  final TextStyle? style;
  final Duration duration;
  final Duration delay;
  final double maxBlurSigma;
  final String prefix;
  final String suffix;
  final bool formatWithCommas;

  @override
  State<KomaBlurRollingNumber> createState() => _KomaBlurRollingNumberState();
}

class _KomaBlurRollingNumberState extends State<KomaBlurRollingNumber>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _roll;
  late final Animation<double> _focus;
  Timer? _delayTimer;
  late int _startValue;

  @override
  void initState() {
    super.initState();
    _startValue = widget.fromValue;
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
    );
    _roll = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutExpo,
    );
    _focus = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.85, curve: Curves.easeOutCubic),
    );
    _kickOff();
  }

  void _kickOff() {
    _delayTimer?.cancel();
    if (widget.delay == Duration.zero) {
      _controller.forward(from: 0.0);
    } else {
      _controller.value = 0.0;
      _delayTimer = Timer(widget.delay, () {
        if (mounted) _controller.forward(from: 0.0);
      });
    }
  }

  @override
  void didUpdateWidget(covariant KomaBlurRollingNumber oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.target != widget.target) {
      _startValue = oldWidget.target;
      _kickOff();
    }
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  String _format(int value) {
    final s = value.toString();
    if (!widget.formatWithCommas || s.length <= 3) return s;
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      final remaining = s.length - i;
      if (i > 0 && remaining % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final style = (widget.style ??
            const TextStyle(
              fontFamily: 'Poppins',
              fontWeight: FontWeight.w800,
            ))
        .copyWith(
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );

    if (disableAnimations) {
      return Text(
        '${widget.prefix}${_format(widget.target)}${widget.suffix}',
        style: style,
      );
    }

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final current =
            (_startValue + (widget.target - _startValue) * _roll.value).round();
        final focusT = _focus.value;
        final sigma = (1.0 - focusT) * widget.maxBlurSigma;
        final dy = (1.0 - focusT) * 7.0;
        final opacity = (0.35 + focusT * 0.65).clamp(0.0, 1.0);

        Widget text = Text(
          '${widget.prefix}${_format(current)}${widget.suffix}',
          style: style,
        );
        if (sigma > 0.08) {
          text = ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
            child: text,
          );
        }
        return Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(0, dy),
            child: text,
          ),
        );
      },
    );
  }
}
