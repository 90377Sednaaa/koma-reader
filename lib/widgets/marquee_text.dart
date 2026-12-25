import 'dart:async';
import 'package:material_ui/material_ui.dart';

/// A text widget that renders static text when it fits within available width,
/// and smoothly auto-scrolls back and forth horizontally when text overflows.
class MarqueeText extends StatefulWidget {
  const MarqueeText({
    super.key,
    required this.text,
    required this.style,
    this.velocity = 30.0,
    this.pauseDuration = const Duration(milliseconds: 1500),
    this.textAlign = TextAlign.start,
    this.animate = true,
  });

  final String text;
  final TextStyle style;
  final double velocity;
  final Duration pauseDuration;
  final TextAlign textAlign;
  final bool animate;

  @override
  State<MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<MarqueeText> {
  final ScrollController _scrollController = ScrollController();
  Timer? _pauseTimer;
  bool _isAnimating = false;
  bool _disposed = false;

  @override
  void didUpdateWidget(covariant MarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.style != widget.style ||
        oldWidget.velocity != widget.velocity ||
        oldWidget.animate != widget.animate) {
      _stopAnimation();
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0.0);
      }
      if (widget.animate) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!_disposed && mounted) _checkOverflowAndAnimate();
        });
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stopAnimation();
    _scrollController.dispose();
    super.dispose();
  }

  void _stopAnimation() {
    _isAnimating = false;
    _pauseTimer?.cancel();
    _pauseTimer = null;
  }

  Future<bool> _waitPause(Duration duration) {
    if (_disposed || !mounted) return Future.value(false);
    final completer = Completer<bool>();
    _pauseTimer?.cancel();
    _pauseTimer = Timer(duration, () {
      if (!completer.isCompleted) {
        completer.complete(!_disposed && mounted && _isAnimating);
      }
    });
    return completer.future;
  }

  double _measureTextWidth(BuildContext context) {
    final textPainter = TextPainter(
      text: TextSpan(text: widget.text, style: widget.style),
      maxLines: 1,
      textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
    )..layout(minWidth: 0, maxWidth: double.infinity);
    final width = textPainter.size.width;
    textPainter.dispose();
    return width;
  }

  void _checkOverflowAndAnimate() {
    if (_disposed || !mounted || _isAnimating || !widget.animate) return;
    if (!TickerMode.valuesOf(context).enabled ||
        MediaQuery.disableAnimationsOf(context)) {
      return;
    }
    if (!_scrollController.hasClients) return;

    final maxScroll = _scrollController.position.maxScrollExtent;
    if (maxScroll <= 0) return;

    _isAnimating = true;
    _runMarqueeLoop();
  }

  Future<void> _runMarqueeLoop() async {
    while (_isAnimating && !_disposed && mounted) {
      final shouldContinue = await _waitPause(widget.pauseDuration);
      if (!shouldContinue || !_isAnimating || _disposed || !mounted) break;
      if (!_scrollController.hasClients) break;

      final currentMax = _scrollController.position.maxScrollExtent;
      if (currentMax <= 0) break;

      final scrollDuration = Duration(
        milliseconds: ((currentMax / widget.velocity) * 1000).round().clamp(500, 30000),
      );

      try {
        await _scrollController.animateTo(
          currentMax,
          duration: scrollDuration,
          curve: Curves.easeInOut,
        );
      } catch (_) {
        break;
      }

      if (!_isAnimating || _disposed || !mounted) break;
      final shouldReturn = await _waitPause(widget.pauseDuration);
      if (!shouldReturn || !_isAnimating || _disposed || !mounted) break;
      if (!_scrollController.hasClients) break;

      try {
        await _scrollController.animateTo(
          0.0,
          duration: scrollDuration,
          curve: Curves.easeInOut,
        );
      } catch (_) {
        break;
      }
    }
    _isAnimating = false;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;

        if (availableWidth.isInfinite || availableWidth <= 0) {
          return Text(
            widget.text,
            style: widget.style,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: widget.textAlign,
          );
        }

        final textWidth = _measureTextWidth(context);
        final overflows = textWidth > availableWidth;

        if (!overflows) {
          _stopAnimation();
          return Text(
            widget.text,
            style: widget.style,
            maxLines: 1,
            textAlign: widget.textAlign,
          );
        }

        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!_disposed && mounted) _checkOverflowAndAnimate();
        });

        return SingleChildScrollView(
          controller: _scrollController,
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          child: Padding(
            padding: const EdgeInsets.only(right: 24.0),
            child: Text(
              widget.text,
              style: widget.style,
              maxLines: 1,
            ),
          ),
        );
      },
    );
  }
}
